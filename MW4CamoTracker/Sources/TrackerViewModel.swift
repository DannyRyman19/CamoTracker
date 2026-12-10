import Foundation
import SwiftUI

/// Deliberately `ObservableObject` + `@Published`, not `@Observable` — the latter
/// is iOS 17+ only, and this app targets iOS 16.
@MainActor
final class TrackerViewModel: ObservableObject {
    @Published private(set) var catalog: WeaponCatalog?
    @Published private(set) var modes: [String: ModeFile] = [:] { didSet { autoMemo = [:] } }
    @Published private(set) var isRefreshing = false
    @Published var refreshError: String?

    /// A transient Gold/Diamond celebration — see `Suggestions.swift`. Not
    /// `private(set)` because the `checkMilestone`/`announce` pair that drives
    /// it lives in an extension in that file.
    @Published var milestoneBanner: MilestoneBanner?

    /// Bumped when a weapon finishing its base camos earns a rating prompt.
    /// `ContentView` owns the presentation, since `requestReview` needs a
    /// SwiftUI environment value.
    @Published private(set) var reviewRequestToken = 0

    /// The one weapon pinned for quick access at the top of every mode tab —
    /// global like weapon level, not per-mode, since you pin a weapon, not a
    /// mode-specific track.
    /// Pinned weapons, newest first: one for free players, up to
    /// `maxPremiumPins` with Premium.
    @Published private(set) var pinnedWeaponIds: [Int] = []
    /// The newest pin: the widget's, and the free tier's only one.
    var pinnedWeaponId: Int? { pinnedWeaponIds.first }
    static let maxPremiumPins = 5
    private var pinnedWeaponKey: String { game.key("mw4_pinned_weapon_v1", "pinned_weapon") }
    private var pinnedWeaponsKey: String { game.key("mw4_pinned_weapons_v2", "pinned_weapons") }

    /// The pending widget refresh (see WidgetSync.swift), so a burst of
    /// ticks writes the snapshot once.
    var widgetTask: Task<Void, Never>?

    private let dataService: DataService

    /// Weapon level is the one thing genuinely global: keyed by `weaponId` alone,
    /// so it reads the same from the Multiplayer tab or the DMZ tab.
    private var weaponLevels: [Int: Int] = [:] { didSet { autoMemo = [:] } }

    /// Weapon Prestige reached, per weapon — global like level. 0 is the
    /// weapon's normal levels; n is `prestigeStages[n - 1]`. `weaponLevels`
    /// is always the level *within* the current stage.
    private var weaponPrestige: [Int: Int] = [:] { didSet { autoMemo = [:] } }

    /// Camo and objective completion, keyed by mode — each mode has its own
    /// camo track for the same weapon.
    private var amounts: [String: Int] = [:] { didSet { autoMemo = [:] } }
    private var completed: Set<String> = [] { didSet { autoMemo = [:] } }
    /// `auto` Completionist steps already worked out, by key: each one counts
    /// a class or the roster, so a list would otherwise redo it per row.
    /// Cleared on any change to progress or data.
    private var autoMemo: [String: Bool] = [:]

    private var storeKey: String { game.key("mw4_progress_v2", "progress") }
    private let defaults: UserDefaults
    /// The game this tracker holds; each game has its own tracker, data
    /// and saved progress.
    let game: Game
    /// iCloud sync of the same progress; only for the real store, never a
    /// test suite.
    private var cloud: CloudSync?

    /// `defaults` is where progress and the pin are kept; tests pass a
    /// throwaway suite (and their own `cloud`, on a stand-in for iCloud).
    init(game: Game = GameRegistry.current, dataService: DataService? = nil, defaults: UserDefaults = .standard,
         cloud injected: CloudSync? = nil) {
        self.game = game
        self.dataService = dataService ?? DataService(game: game)
        self.defaults = defaults
        let cloud = injected ?? (defaults == .standard ? CloudSync(cloudKey: game.key("mw4_progress_sync", "sync"), defaults: defaults) : nil)
        let loadedCleanly = loadProgress(fallback: cloud?.snapshot.values)
        if let cloud {
            // A save that didn't load must never reach iCloud as "all of
            // this was deleted": other devices' changes still come in, but
            // nothing goes out until a save loads cleanly.
            cloud.holdsWrites = !loadedCleanly
            cloud.onRemoteChange = { [weak self] values in self?.applySynced(values) }
            self.cloud = cloud
            cloud.start(current: syncValues())
            wipeIfAsked()
        }
        // The kept download, unless this build bundles newer data
        catalog = self.dataService.loadCatalog()
        var loaded: [String: ModeFile] = [:]
        for mode in game.modes.map(\.id) {
            loaded[mode] = self.dataService.load(mode: mode)
        }
        MasteryOverrides.byMode = loaded.compactMapValues(\.mastery)
        CompletionistOverrides.byMode = loaded.compactMapValues(\.completionist)
        TrackSharing.update(from: loaded)
        SpecialRule.update(from: loaded)
        modes = loaded
        if let ids = defaults.array(forKey: pinnedWeaponsKey) as? [Int] {
            pinnedWeaponIds = ids
        } else if defaults.object(forKey: pinnedWeaponKey) != nil {
            // The single pin from before there could be several
            pinnedWeaponIds = [defaults.integer(forKey: pinnedWeaponKey)]
        }
        liftPrestigeFromTicks()
        // A camo list finished before Gold came by itself (1.0.11 and
        // earlier asked for it to be ticked)
        for mode in game.modes.map(\.id) { earnAutomaticSteps(mode: mode) }
        recordFirstEarned()
    }

    /// Checks the CDN manifest and pulls only the catalog/mode files whose version changed.
    /// Raised from `checkMilestone` (which lives in Suggestions.swift) once a
    /// weapon has actually just finished. The token itself stays
    /// `private(set)` so nothing else can nudge the prompt.
    @MainActor
    func raiseReviewRequest() { reviewRequestToken += 1 }

    func refresh() async {
        #if DEBUG
        // Screenshots of the bundled data, whatever the CDN has right now.
        if ProcessInfo.processInfo.environment["MW4_OFFLINE"] != nil { return }
        #endif
        // Launch and the first trip to the foreground both ask on a cold
        // start (and pull to refresh can land mid-check): a second call
        // joins the check already running instead of downloading again.
        if let runningRefresh { return await runningRefresh.value }
        let check = Task { await performRefresh() }
        runningRefresh = check
        // A game switch cancels the launch check (its screens go away), and
        // that still stops the download, as it did before checks were shared.
        await withTaskCancellationHandler { await check.value } onCancel: { check.cancel() }
        runningRefresh = nil
    }

    private var runningRefresh: Task<Void, Never>?

    /// False once the player has switched to another game (`GameStore`):
    /// this tracker's screens are gone, and its rules are no longer the
    /// ones shown.
    var isShown = true

    private func performRefresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            #if DEBUG
            // MW4_FORCE_FULL_REFRESH pretends nothing is cached, so the whole
            // download/decode/apply path runs against the real CDN even when
            // the bundled seed is already current.
            let forceFull = ProcessInfo.processInfo.environment["MW4_FORCE_FULL_REFRESH"] != nil
            #else
            let forceFull = false
            #endif
            let result = try await dataService.refreshIfNeeded(
                knownCatalogVersion: forceFull ? nil : catalog?.version,
                knownModeVersions: forceFull ? [:] : modes.mapValues { $0.version }
            )
            // What is showing may have changed while this check waited:
            // install only what is at least as new, never an older file.
            if let newCatalog = result.catalog,
               DataService.canReplace(catalog?.version, with: newCatalog.version) {
                catalog = newCatalog
            }
            let fresh = result.modes.filter { DataService.canReplace(modes[$0.key]?.version, with: $0.value.version) }
            if !fresh.isEmpty {
                let merged = modes.merging(fresh) { _, new in new }
                // The Mastery and Completionist rules are global, keyed by
                // mode name alone: a slow check for the game switched away
                // from keeps its own data, but leaves the shown game's rules.
                if isShown {
                    MasteryOverrides.byMode = merged.compactMapValues(\.mastery)
                    CompletionistOverrides.byMode = merged.compactMapValues(\.completionist)
                    TrackSharing.update(from: merged)
                    SpecialRule.update(from: merged)
                }
                modes = merged
            }
            refreshError = nil
            // Every launch passes through here, and new data can rename or
            // add camos, so the widgets get a fresh snapshot.
            refreshWidgets()
            #if DEBUG
            // `refreshError` is only shown after a pull to refresh, so a
            // broken feed is otherwise invisible: Data/MW4 did not exist on
            // the CDN for the app's whole life and every refresh threw
            // without anyone noticing.
            let took = (result.catalog != nil ? ["catalog"] : []) + result.modes.keys.sorted()
            print("MW4DATA refresh ok, updated: \(took.isEmpty ? "nothing (all versions current)" : took.joined(separator: ", "))")
            #endif
        } catch {
            refreshError = error.localizedDescription
            #if DEBUG
            print("MW4DATA refresh FAILED: \(error)")
            #endif
            // Offline, or the game's data isn't online yet: the widgets
            // still get this game's snapshot from what's on the phone
            refreshWidgets()
        }
    }

    // MARK: - Quick tick (no weapon levels)

    /// Quick tick: the player ticks what they've done rather than keeping
    /// weapon levels and counts. Military camos are tick boxes, nothing is
    /// locked, every counter is one tap, and ticking one in a run (Military,
    /// Completionist, Mastery) ticks the ones before it, as unticking clears
    /// the ones after. Anything already earned by level stays earned, and
    /// switching back loses nothing.
    static let quickTickKey = "mw4_quick_tick"

    var quickTick: Bool { defaults.bool(forKey: Self.quickTickKey) }

    func setQuickTick(_ on: Bool) {
        guard on != quickTick else { return }
        defaults.set(on, forKey: Self.quickTickKey)
        objectWillChange.send()
        Haptics.change(wasDone: false, isDone: false)
    }

    /// The indices (0-based, of `count`) a tick at `index` changes: just it,
    /// or in quick tick it and everything before it when ticking, it and
    /// everything after it when unticking.
    private func run(_ index: Int, through count: Int, done: Bool) -> [Int] {
        guard quickTick else { return [index] }
        return done ? Array(0...index) : Array(index..<count)
    }

    /// Ticks or clears one challenge: its count up to the requirement or
    /// back to zero, or the tick for one without a count. Clearing leaves a
    /// count that isn't finished alone, so unticking an earlier step in
    /// quick tick never wipes progress kept in full tracking.
    private func mark(_ key: String, requirement: Requirement?, done: Bool) {
        if let requirement {
            let current = amounts[key] ?? 0
            if done {
                amounts[key] = max(current, requirement.amount)
            } else if current >= requirement.amount {
                amounts[key] = 0
            }
        } else if done {
            completed.insert(key)
        } else {
            completed.remove(key)
        }
    }

    // MARK: - Weapon level (global — same value in every mode)

    func level(for weaponId: Int) -> Int {
        weaponLevels[weaponId] ?? 0
    }

    /// MW4 counts weapon progress in unlocks, not levels: every level after
    /// the first gives one unlock, so a camo the data puts at level 44 needs
    /// 43 unlocks. Levels whose reward is a shared attachment the player
    /// already owns are skipped, so the game's level can run ahead of this.
    /// Stored values stay levels (prestige, max level and the camo gates all
    /// work on them); only what's shown and typed is in unlocks.
    static func unlocks(forLevel level: Int) -> Int { max(0, level - 1) }
    static func level(forUnlocks unlocks: Int) -> Int { unlocks <= 0 ? 0 : unlocks + 1 }

    /// Launchers (7) and melee (8) have no shared attachments, so the game
    /// keeps counting them in levels; so does any weapon in Weapon Prestige.
    func countsUnlocks(weaponId: Int) -> Bool {
        guard game.countsUnlocks == true, prestige(for: weaponId) == 0 else { return false }
        guard let category = category(containingWeaponId: weaponId)?.categoryId else { return true }
        return !(game.levelCategories ?? []).contains(category)
    }

    /// What a level gate reads as for this weapon: "Needs 43 weapon unlocks."
    /// or "Unlocks at weapon level 44." `kind` is locked, reach or earned.
    func levelGateText(_ level: Int, weaponId: Int, kind: String) -> String {
        countsUnlocks(weaponId: weaponId)
            ? String(format: "mw4.ui.camo_unlocks_\(kind)".localized(), Self.unlocks(forLevel: level))
            : String(format: "mw4.ui.camo_level_\(kind)".localized(), level)
    }

    func setLevel(_ level: Int, for weapon: WeaponEntry) {
        guard level != self.level(for: weapon.weaponId) else { return }
        applyLevel(level, for: weapon)
        Haptics.change(wasDone: false, isDone: false)
    }

    private func applyLevel(_ level: Int, for weapon: WeaponEntry) {
        // Military camos are earned by level, so a level change can finish a
        // weapon's camo list in any mode.
        let wasComplete = Dictionary(uniqueKeysWithValues: modes.keys.map { ($0, allCamosComplete(weaponId: weapon.weaponId, mode: $0)) })
        weaponLevels[weapon.weaponId] = max(0, min(level, maxLevel(for: weapon)))
        saveProgress()
        objectWillChange.send()
        for (mode, was) in wasComplete {
            checkMilestone(weaponId: weapon.weaponId, mode: mode, wasGold: was)
        }
    }

    // MARK: - Weapon Prestige (global, like level)

    var prestigeStages: [PrestigeStage] {
        catalog?.weaponPrestige ?? []
    }

    /// Clamped, so a stage dropped from the JSON never indexes past the end.
    func prestige(for weaponId: Int) -> Int {
        min(weaponPrestige[weaponId] ?? 0, prestigeStages.count)
    }

    /// The current stage's name ("Prestige 1"), or `nil` before prestiging.
    func prestigeName(for weaponId: Int) -> String? {
        let stage = prestige(for: weaponId)
        return stage > 0 ? prestigeStages[stage - 1].name.resolved() : nil
    }

    /// The level cap of the stage this weapon is currently in.
    func maxLevel(for weapon: WeaponEntry) -> Int {
        let stage = prestige(for: weapon.weaponId)
        guard stage > 0 else { return weapon.maxLevel }
        return prestigeStages[stage - 1].maxLevel ?? weapon.maxLevel
    }

    /// Prestiging needs the current stage maxed and a stage left to go to.
    func canPrestige(_ weapon: WeaponEntry) -> Bool {
        prestige(for: weapon.weaponId) < prestigeStages.count
            && level(for: weapon.weaponId) >= maxLevel(for: weapon)
    }

    /// Moves to the next stage, back at level 1 the way the game resets it.
    func prestigeUp(_ weapon: WeaponEntry) {
        guard canPrestige(weapon) else { return }
        weaponPrestige[weapon.weaponId] = prestige(for: weapon.weaponId) + 1
        weaponLevels[weapon.weaponId] = 1
        saveProgress()
        objectWillChange.send()
        Haptics.heavy()
    }

    /// Undoes a prestige tapped by mistake, landing on the previous stage
    /// maxed — which it must have been to prestige in the first place.
    func prestigeDown(_ weapon: WeaponEntry) {
        let stage = prestige(for: weapon.weaponId)
        guard stage > 0 else { return }
        weaponPrestige[weapon.weaponId] = stage - 1
        weaponLevels[weapon.weaponId] = maxLevel(for: weapon)
        saveProgress()
        objectWillChange.send()
        Haptics.undone()
    }

    // MARK: - Prestige camos (global, like level and Prestige)

    var prestigeCamos: [PrestigeCamo] { catalog?.prestigeCamos ?? [] }

    /// The stage a Prestige camo sits in, counting from 1 (`nil` in the data
    /// means the last stage). `nil` here when there are no stages at all.
    func prestigeCamoStage(_ camo: PrestigeCamo) -> Int? {
        let count = prestigeStages.count
        guard count > 0 else { return nil }
        return min(camo.stage ?? count, count)
    }

    /// The level within its stage a Prestige camo needs on this weapon:
    /// the weapon's own override, the level after its max when the camo
    /// says so, or
    /// the camo's level. `nil` when reaching the stage is enough.
    func prestigeCamoLevel(_ camo: PrestigeCamo, weaponId: Int) -> Int? {
        if let level = camo.byWeapon?[String(weaponId)]?.level { return level }
        if camo.afterWeaponMaxLevel == true { return weapon(id: weaponId).map { $0.maxLevel + 1 } }
        return camo.level
    }

    /// Earned by the weapon's own Prestige and level, the way a Military
    /// camo is by its level.
    func hasReachedPrestigeCamo(_ camo: PrestigeCamo, weaponId: Int) -> Bool {
        guard let stage = prestigeCamoStage(camo) else { return false }
        let current = prestige(for: weaponId)
        if current != stage { return current > stage }
        return level(for: weaponId) >= (prestigeCamoLevel(camo, weaponId: weaponId) ?? 0)
    }

    func isPrestigeCamoComplete(weaponId: Int, index: Int) -> Bool {
        guard prestigeCamos.indices.contains(index) else { return false }
        let camo = prestigeCamos[index]
        if let needed = camo.weaponsNeeded {
            return prestigeCamoWeaponCount(camo) >= needed || completed.contains(prestigeCamoKey(weaponId, index))
        }
        return hasReachedPrestigeCamo(camo, weaponId: weaponId)
            || completed.contains(prestigeCamoKey(weaponId, index))
    }

    /// Progress read from another tracker's export, merged in: each count
    /// and level only ever goes up, so nothing tracked here is lost.
    func applyImport(_ progress: ProgressImport) {
        for (weaponId, entry) in progress.levels {
            let current = (prestige(for: weaponId), level(for: weaponId))
            let stage = min(entry.prestige, prestigeStages.count)
            // Never past the stage's cap (an old app's list could run past
            // a weapon's max, or a launcher's max is under it)
            let cap = weapon(id: weaponId).map { stage > 0 ? (prestigeStages[stage - 1].maxLevel ?? $0.maxLevel) : $0.maxLevel } ?? entry.level
            let level = min(entry.level, cap)
            if (stage, level) > current {
                weaponPrestige[weaponId] = stage
                weaponLevels[weaponId] = level
            }
        }
        for entry in progress.camos where entry.amount > 0 {
            let key = camoKey(entry.mode, entry.weaponId, entry.itemId)
            amounts[key] = max(amounts[key] ?? 0, entry.amount)
        }
        for entry in progress.steps where entry.amount > 0 {
            let key = completionistKey(entry.mode, entry.weaponId, entry.step)
            amounts[key] = max(amounts[key] ?? 0, entry.amount)
        }
        // A Mastery camo is only earned once the weapon's camo list is done,
        // so one in the file means the list is done, whatever counts the old
        // app kept (BO7's raised Hunter and Sapphire Snake to 25 after
        // players had finished them at 20)
        for entry in progress.steps where entry.amount > 0
        && isCompletionistComplete(mode: entry.mode, weaponId: entry.weaponId, step: entry.step)
        && !allCamosComplete(weaponId: entry.weaponId, mode: entry.mode) {
            completeCamoList(mode: entry.mode, weaponId: entry.weaponId)
        }
        saveProgress()
        objectWillChange.send()
        refreshWidgets()
    }

    /// Each mode with a final camo, and whether it's unlocked: what the
    /// game's capstone camo (BO7's Nexus Horizon) asks for. Every mode the
    /// game has, played or not, since the game counts them all.
    var capstoneModes: [(mode: AppMode, done: Bool)] {
        AppMode.allCases.filter { $0.hasFinalCamo && modes[$0.rawValue] != nil }
            .map { ($0, finalCamoCount(mode: $0.rawValue) > 0) }
    }

    /// MW4's Global Mastery camo (Flashpoint) asks for every Mastery camo
    /// in every mode the game has, played or not: the Mastery tiers earned
    /// out of all of them.
    var globalMasteryProgress: (done: Int, total: Int) {
        let all = AppMode.allCases.filter { modes[$0.rawValue] != nil }
        let done = all.reduce(0) { sum, mode in
            sum + (1...3).filter { isMasteryAchieved(mode: mode.rawValue, tier: $0) }.count
        }
        return (done, all.count * 3)
    }

    /// Flashpoint earned: a game with Mastery and a capstone camo, and
    /// every mode's three Mastery camos.
    var isGlobalMasteryAchieved: Bool {
        guard game.hasMastery != false, game.capstone != nil else { return false }
        let progress = globalMasteryProgress
        return progress.total > 0 && progress.done >= progress.total
    }

    /// A game without account Mastery: its camos earned across the whole
    /// game (BO7's Cold Snap on 50 weapons at Prestige Master 250, Nexus
    /// Horizon from every mode's final camo), for Stats and the share card.
    struct GameCamoProgress {
        let name: String
        let gradient: [Color]
        let done: Int
        let total: Int
        var imageURL: String? = nil
        /// What the count is of ("weapons", "modes").
        var unit: String = ""
    }

    var gameCamoProgress: [GameCamoProgress] {
        var rows = prestigeCamos.enumerated().compactMap { index, camo -> GameCamoProgress? in
            guard let needed = camo.weaponsNeeded else { return nil }
            return GameCamoProgress(name: camo.name.resolved(), gradient: [Color].prestige(camo, index: index),
                                    done: min(prestigeCamoWeaponCount(camo), needed), total: needed,
                                    imageURL: camo.imageURL, unit: "ct.ui.stats.unit_weapons".localized())
        }
        // With account Mastery (MW4) the capstone has its own card; the
        // Prestige camos counted across weapons (Deepfield) still show here
        if game.hasMastery == false, let capstone = game.capstone {
            let parts = capstoneModes
            let colors = (capstone.colors ?? []).compactMap(Color.init(hex:))
            rows.append(GameCamoProgress(name: capstone.name.resolved(), gradient: colors.isEmpty ? .gold : colors,
                                         done: parts.filter(\.done).count, total: parts.count,
                                         imageURL: capstone.imageURL, unit: "ct.ui.stats.unit_modes".localized()))
        }
        return rows
    }

    /// Weapons that have reached this camo's stage and level: what a camo
    /// with `weaponsNeeded` counts.
    func prestigeCamoWeaponCount(_ camo: PrestigeCamo) -> Int {
        allWeapons.filter { hasReachedPrestigeCamo(camo, weaponId: $0.weaponId) }.count
    }

    /// Like a Military camo: tapping one sets the weapon's Prestige and
    /// level to it, tapping an earned one steps back to just below it. In
    /// quick tick it's also ticked, with the ones before it, so the Prestige
    /// and level under the hood match it in every mode.
    func togglePrestigeCamo(weaponId: Int, index: Int) {
        guard prestigeCamos.indices.contains(index), let weapon = weapon(id: weaponId),
              let stage = prestigeCamoStage(prestigeCamos[index]) else { return }
        let camo = prestigeCamos[index]
        let wasDone = isPrestigeCamoComplete(weaponId: weaponId, index: index)
        if camo.weaponsNeeded != nil {
            // Earned across weapons and worked out from them, so only quick
            // tick (which has no levels to count) ticks it by hand
            guard quickTick else { return }
            let key = prestigeCamoKey(weaponId, index)
            if completed.contains(key) { completed.remove(key) } else { completed.insert(key) }
        } else if wasDone {
            for later in index..<prestigeCamos.count { completed.remove(prestigeCamoKey(weaponId, later)) }
            if hasReachedPrestigeCamo(camo, weaponId: weaponId) {
                if let level = prestigeCamoLevel(camo, weaponId: weaponId), level > 1 {
                    weaponPrestige[weaponId] = stage
                    weaponLevels[weaponId] = level - 1
                } else {
                    // Reaching the stage was all it took: back to the one
                    // before it, maxed, as undoing a prestige does.
                    weaponPrestige[weaponId] = stage - 1
                    weaponLevels[weaponId] = maxLevel(for: weapon)
                }
            }
        } else {
            if quickTick {
                for earlier in 0...index { completed.insert(prestigeCamoKey(weaponId, earlier)) }
            }
            reachPrestigeCamo(camo, stage: stage, weaponId: weaponId)
        }
        saveProgress()
        objectWillChange.send()
        Haptics.change(wasDone: wasDone, isDone: isPrestigeCamoComplete(weaponId: weaponId, index: index))
    }

    /// Sets the weapon's Prestige and level up to what the camo needs; never
    /// lowers either.
    private func reachPrestigeCamo(_ camo: PrestigeCamo, stage: Int, weaponId: Int) {
        let current = prestige(for: weaponId)
        guard current <= stage else { return }
        let start = current == stage ? level(for: weaponId) : 1
        weaponPrestige[weaponId] = stage
        weaponLevels[weaponId] = max(start, prestigeCamoLevel(camo, weaponId: weaponId) ?? 1)
    }

    /// Once: Prestige camos quick-ticked before a tick set Prestige and
    /// level (30 Oct 2026 and earlier) set them now, from each weapon's
    /// furthest tick.
    private var prestigeTicksLiftedKey: String { game.key("mw4_prestige_ticks_lifted", "prestige_ticks_lifted") }

    private func liftPrestigeFromTicks() {
        guard !defaults.bool(forKey: prestigeTicksLiftedKey) else { return }
        defaults.set(true, forKey: prestigeTicksLiftedKey)
        var changed = false
        for weapon in allWeapons {
            guard let index = prestigeCamos.indices.last(where: {
                prestigeCamos[$0].weaponsNeeded == nil && completed.contains(prestigeCamoKey(weapon.weaponId, $0))
            }) else { continue }
            let camo = prestigeCamos[index]
            guard let stage = prestigeCamoStage(camo), !hasReachedPrestigeCamo(camo, weaponId: weapon.weaponId) else { continue }
            reachPrestigeCamo(camo, stage: stage, weaponId: weapon.weaponId)
            changed = true
        }
        if changed { saveProgress() }
    }

    /// The camo's name, or the weapon's own when it has one.
    func prestigeCamoName(_ camo: PrestigeCamo, weaponId: Int) -> LocalizedText {
        camo.byWeapon?[String(weaponId)]?.name ?? camo.name
    }

    func prestigeCamoImageURL(_ camo: PrestigeCamo, weaponId: Int) -> String? {
        camo.byWeapon?[String(weaponId)]?.imageURL ?? camo.imageURL
    }

    /// The camo's name colours: the weapon's own, else the camo's.
    func prestigeCamoColors(_ camo: PrestigeCamo, index: Int, weaponId: Int) -> [Color] {
        let own = (camo.byWeapon?[String(weaponId)]?.colors ?? []).compactMap(Color.init(hex:))
        return own.count > 1 ? own : [Color].prestige(camo, index: index)
    }

    // MARK: - Camo challenges (per mode, per weapon)

    /// That mode's camo track for a weapon — empty if the mode file doesn't
    /// cover it.
    func camos(weaponId: Int, mode: String) -> [ChallengeItem] {
        allCamos(weaponId: weaponId, mode: mode).filter { $0.extra != true }
    }

    /// Everything on the weapon's page: the camo chain and its `extra`
    /// challenges after it (BO6's elimination badges).
    func allCamos(weaponId: Int, mode: String) -> [ChallengeItem] {
        modes[trackMode(mode)]?.weaponCamos.first { $0.weaponId == weaponId }?.camos ?? []
    }

    /// Capped at the current requirement on read, not on save: a requirement
    /// lowered over the air (10 → 5) must not show "8/5" or make − jump
    /// straight to 5, but the stored 8 stays, so raising it again later
    /// gives the player their real progress back.
    func camoAmount(mode: String, weaponId: Int, camo: ChallengeItem) -> Int {
        min(amounts[counterKey(mode, weaponId, camo)] ?? 0, camo.requirement?.amount ?? .max)
    }

    /// Where a camo's count is kept: its own, or the `counter` camo's when
    /// several camos share one running count (Black Ops' Military camos:
    /// 5, 10, 15... headshots), each earned once the count reaches its own
    /// requirement.
    private func counterKey(_ mode: String, _ weaponId: Int, _ camo: ChallengeItem) -> String {
        camoKey(mode, weaponId, camo.counter ?? camo.itemId)
    }

    /// The camos sharing this camo's count, itself included, in list order.
    /// For a camo on a running count with more camos after it (BO3's nine
    /// headshot camos): the last one and its number, so typing a total in
    /// earns every camo up to it.
    func sharedCountEnd(mode: String, weaponId: Int, camo: ChallengeItem) -> (name: String, amount: Int)? {
        guard camo.counter != nil, let own = camo.requirement?.amount,
              let last = counterGroup(mode: mode, weaponId: weaponId, camo: camo)
                .max(by: { ($0.requirement?.amount ?? 0) < ($1.requirement?.amount ?? 0) }),
              let end = last.requirement?.amount, end > own else { return nil }
        return (last.name.resolved(), end)
    }

    private func counterGroup(mode: String, weaponId: Int, camo: ChallengeItem) -> [ChallengeItem] {
        guard let counter = camo.counter else { return [camo] }
        return allCamos(weaponId: weaponId, mode: mode).filter { $0.counter == counter }
    }

    func isCamoComplete(mode: String, weaponId: Int, camo: ChallengeItem) -> Bool {
        if let level = militaryLevel(mode: mode, weaponId: weaponId, camo: camo) {
            // By level, or ticked by hand in quick tick, in any mode whose
            // camos count for this one (all of them in MW4), as levels do.
            return hasReached(level, weaponId: weaponId)
                || countingModes(mode).contains { completed.contains(camoKey($0, weaponId, camo.itemId)) }
        }
        // One camo grind per weapon across modes (launch blog, 19 Oct
        // 2026): finished in any mode is unlocked in all. Each mode keeps
        // its own count, read as saved, progress from before this included.
        return countingModes(mode).contains { other in
            let own = trackMode(other) == trackMode(mode) ? camo
                : allCamos(weaponId: weaponId, mode: other).first { $0.itemId == camo.itemId }
            return own.map { isCamoDone(in: other, weaponId: weaponId, camo: $0) } ?? false
        }
    }

    /// Every mode with its own camo track (a mode sharing another's counts
    /// as that one).
    private var camoTrackModes: [String] {
        Array(Set(modes.keys.map(trackMode))).sorted()
    }

    /// The modes whose progress counts for this one: all of them in MW4,
    /// where a camo finished in one mode is unlocked in every mode, else
    /// just its own (Black Ops' Zombies camos are their own grind).
    private func countingModes(_ mode: String) -> [String] {
        game.sharedCamos == true ? camoTrackModes : [trackMode(mode)]
    }

    /// Finished in this mode's own count.
    private func isCamoDone(in mode: String, weaponId: Int, camo: ChallengeItem) -> Bool {
        guard let req = camo.requirement else {
            // A camo that comes with its category (MW 2019's Desert Snake):
            // earned once the category's count has started, or ticked by hand
            if camo.counter != nil, (amounts[counterKey(mode, weaponId, camo)] ?? 0) > 0 { return true }
            return completed.contains(camoKey(mode, weaponId, camo.itemId))
        }
        return (amounts[counterKey(mode, weaponId, camo)] ?? 0) >= req.amount
    }

    /// The weapon level that earns this Military camo, or nil for any other
    /// camo. Military camos have no challenge: reaching the level is the
    /// whole of it. Until the mode file gives the real `unlockLevel`, the
    /// weapon's Military camos are spread evenly up to its max level, so the
    /// last one lands on max.
    func militaryLevel(mode: String, weaponId: Int, camo: ChallengeItem) -> Int? {
        guard camo.group == "military", camo.requirement == nil else { return nil }
        if let level = camo.unlockLevel { return level }
        let military = camos(weaponId: weaponId, mode: mode).filter { $0.group == "military" }
        guard let index = military.firstIndex(where: { $0.itemId == camo.itemId }),
              let weapon = weapon(id: weaponId) else { return nil }
        // The weapon's own normal max, never the current prestige stage's
        // (Prestige Master runs to 250), so the levels don't move on prestige.
        let max = weapon.maxLevel
        return Swift.max(1, Int((Double(max) * Double(index + 1) / Double(military.count)).rounded(.up)))
    }

    /// Every Military camo on this weapon is earned: what opens its Specials.
    func allMilitaryComplete(mode: String, weaponId: Int) -> Bool {
        camos(weaponId: weaponId, mode: mode).filter { $0.group == "military" }
            .allSatisfy { isCamoComplete(mode: mode, weaponId: weaponId, camo: $0) }
    }

    /// Level gates are on the weapon's normal levels, so a prestiged weapon
    /// has passed every one of them even though its level has reset.
    private func hasReached(_ unlockLevel: Int, weaponId: Int) -> Bool {
        // Level 1 is where every weapon starts, set or not
        unlockLevel <= 1 || prestige(for: weaponId) > 0 || level(for: weaponId) >= unlockLevel
    }

    func setCamoAmount(mode: String, weaponId: Int, camo: ChallengeItem, amount newAmount: Int) {
        let wasGold = allCamosComplete(weaponId: weaponId, mode: mode)
        let wasDone = isCamoComplete(mode: mode, weaponId: weaponId, camo: camo)
        // A shared count runs up to the last camo on it
        let req = counterGroup(mode: mode, weaponId: weaponId, camo: camo).compactMap(\.requirement?.amount).max() ?? 1
        amounts[counterKey(mode, weaponId, camo)] = max(0, min(newAmount, req))
        saveProgress()
        objectWillChange.send()
        checkMilestone(weaponId: weaponId, mode: mode, wasGold: wasGold)
        Haptics.change(wasDone: wasDone, isDone: isCamoComplete(mode: mode, weaponId: weaponId, camo: camo))
    }

    func toggleCamo(mode: String, weaponId: Int, camo: ChallengeItem) {
        // A Military camo is the weapon level: tapping one sets the level to
        // it, tapping an earned one steps back to just below it. In quick
        // tick it's a plain tick instead. A prestiged weapon has them all.
        if let level = militaryLevel(mode: mode, weaponId: weaponId, camo: camo) {
            guard prestige(for: weaponId) == 0, let weapon = weapon(id: weaponId) else { return }
            let wasGold = allCamosComplete(weaponId: weaponId, mode: mode)
            let wasDone = isCamoComplete(mode: mode, weaponId: weaponId, camo: camo)
            let military = camos(weaponId: weaponId, mode: mode).filter { $0.group == "military" }
            let index = military.firstIndex { $0.itemId == camo.itemId } ?? 0
            // A level change checks its own milestones, in every mode.
            if wasDone {
                // This one and every one after it, as lowering the level would.
                for later in military[index...] {
                    for other in countingModes(mode) { completed.remove(camoKey(other, weaponId, later.itemId)) }
                }
                if hasReached(level, weaponId: weaponId) { applyLevel(level - 1, for: weapon) }
            } else if !quickTick {
                applyLevel(level, for: weapon)
            } else {
                for earlier in military[...index] { completed.insert(camoKey(mode, weaponId, earlier.itemId)) }
                checkMilestone(weaponId: weaponId, mode: mode, wasGold: wasGold)
            }
            saveProgress()
            objectWillChange.send()
            Haptics.change(wasDone: wasDone, isDone: isCamoComplete(mode: mode, weaponId: weaponId, camo: camo))
            return
        }
        let wasGold = allCamosComplete(weaponId: weaponId, mode: mode)
        let wasDone = isCamoComplete(mode: mode, weaponId: weaponId, camo: camo)
        if camo.counter != nil, let req = camo.requirement {
            // A shared count: ticking runs it up to this camo, unticking
            // back to the camo before it, so earlier ones stay earned
            let below = counterGroup(mode: mode, weaponId: weaponId, camo: camo)
                .compactMap(\.requirement?.amount).filter { $0 < req.amount }.max() ?? 0
            for other in wasDone ? countingModes(mode) : [mode] {
                let k = counterKey(other, weaponId, camo)
                amounts[k] = wasDone ? min(amounts[k] ?? 0, below) : max(amounts[k] ?? 0, req.amount)
            }
        } else if wasDone {
            // Unticking clears it in every mode, or a finish elsewhere would
            // keep it ticked here
            for other in countingModes(mode) {
                let k = camoKey(other, weaponId, camo.itemId)
                amounts[k] = nil
                completed.remove(k)
            }
        } else {
            let k = camoKey(mode, weaponId, camo.itemId)
            if let req = camo.requirement { amounts[k] = req.amount } else { completed.insert(k) }
        }
        saveProgress()
        objectWillChange.send()
        checkMilestone(weaponId: weaponId, mode: mode, wasGold: wasGold)
        Haptics.change(wasDone: wasDone, isDone: isCamoComplete(mode: mode, weaponId: weaponId, camo: camo))
    }

    // MARK: - When things were earned

    /// When this camo was ticked or its count finished, from the time sync
    /// stamps on each saved entry; the earliest mode's when several have it.
    /// Nil when it isn't done, was earned by weapon level (the level's stamp
    /// moves with every later level), shares a running count (Black Ops'
    /// Military), or was saved before stamps existed.
    func camoEarnedDate(mode: String, weaponId: Int, camo: ChallengeItem) -> Date? {
        guard camo.counter == nil, isCamoComplete(mode: mode, weaponId: weaponId, camo: camo) else { return nil }
        let keys: [String] = countingModes(mode).compactMap { other in
            let key = camoKey(other, weaponId, camo.itemId)
            if completed.contains(key) { return "d|\(key)" }
            let own = trackMode(other) == trackMode(mode) ? camo
                : allCamos(weaponId: weaponId, mode: other).first { $0.itemId == camo.itemId }
            if let req = own?.requirement, (amounts[key] ?? 0) >= req.amount { return "a|\(key)" }
            return nil
        }
        return earliestStamp(keys)
    }

    /// When Gold, Platinum or Harmonic Break was finished on this weapon.
    func completionistEarnedDate(mode: String, weaponId: Int, step: Int) -> Date? {
        let keys = countingModes(mode).filter { isCompletionistDone(in: $0, weaponId: weaponId, step: step) }
            .map { completionistKey($0, weaponId, step) }
            .map { completed.contains($0) ? "d|\($0)" : "a|\($0)" }
        return earliestStamp(keys)
    }

    private func earliestStamp(_ keys: [String]) -> Date? {
        keys.compactMap { cloud?.changedAt($0) }.min()
    }

    // First earned: when each camo, Completionist camo and Mastery tier was
    // first done, kept for good (sync's stamps move with every later
    // change). Kept on this device only. What was done before this existed
    // is estimated from sync's stamps (stored negative), or 0 when unknown.
    private var firstEarnedKey: String { game.key("mw4_first_earned", "first_earned") }
    private var firstEarned: [String: Double] = [:]

    /// A tick taken back within this long was a mis-tap: its date goes too,
    /// so the real one is the next tick. Later, the first date stands.
    private static let mistapWindow: Double = 10 * 60

    private func firstEarnedCamoKey(_ mode: String, _ weaponId: Int, _ itemId: Int) -> String { "c|\(trackMode(mode))|\(weaponId)|\(itemId)" }
    private func firstEarnedStepKey(_ mode: String, _ weaponId: Int, _ step: Int) -> String { "s|\(trackMode(mode))|\(weaponId)|\(step)" }

    /// Everything earnable and whether it's done now, by first-earned key,
    /// with sync's stamp for it when `stamped` (progress from another
    /// device keeps that device's time, not when it arrived here).
    private func earnedNow(stamped: Bool) -> [String: (done: Bool, at: Date?)] {
        var out: [String: (done: Bool, at: Date?)] = [:]
        for mode in camoTrackModes {
            for weapon in weapons(mode: mode) {
                let id = weapon.weaponId
                for camo in camos(weaponId: id, mode: mode).flatMap(leafItems) {
                    out[firstEarnedCamoKey(mode, id, camo.itemId)] = (isCamoComplete(mode: mode, weaponId: id, camo: camo),
                        stamped ? camoEarnedDate(mode: mode, weaponId: id, camo: camo) : nil)
                }
                for step in 0..<stepCount(mode: mode) {
                    out[firstEarnedStepKey(mode, id, step)] = (isCompletionistComplete(mode: mode, weaponId: id, step: step),
                        stamped ? completionistEarnedDate(mode: mode, weaponId: id, step: step) : nil)
                }
                if finalEnabled(mode: mode) {
                    out[firstEarnedStepKey(mode, id, Self.completionistStepCount)] = (hasFinalCamo(mode: mode, weaponId: id), nil)
                }
            }
        }
        if game.hasMastery != false {
            for mode in modes.keys {
                for tier in 1...3 { out["m|\(mode)|\(tier)"] = (isMasteryAchieved(mode: mode, tier: tier), nil) }
            }
        }
        return out
    }

    /// Notes the first time each thing is done. The first run on a device
    /// takes what's already done from sync's stamps as estimates (0 where
    /// there's none), and so does a device that ran a build from before
    /// estimates, for what it had marked 0.
    @discardableResult
    private func recordFirstEarned(remote: Bool = false) -> Bool {
        firstEarnedPass?.cancel()
        firstEarnedPass = nil
        guard !modes.isEmpty else { return false }
        let baseline = defaults.object(forKey: firstEarnedKey) == nil
        if !baseline, firstEarned.isEmpty,
           let saved = defaults.dictionary(forKey: firstEarnedKey) as? [String: Double] {
            firstEarned = saved
            bulkWindows = Self.bulkWindows(in: firstEarned)
        }
        let estimatedKey = firstEarnedKey + "_estimated"
        let estimating = baseline || !defaults.bool(forKey: estimatedKey)
        let now = Date().timeIntervalSince1970
        var changed = baseline
        for (key, state) in earnedNow(stamped: remote || estimating) {
            let stamp = state.at.map { min(now, $0.timeIntervalSince1970) }
            if state.done, baseline {
                firstEarned[key] = stamp.map { -$0 } ?? 0
                changed = true
            } else if state.done, estimating, firstEarned[key] == 0, let stamp {
                firstEarned[key] = -stamp
                changed = true
            } else if state.done, firstEarned[key] == nil {
                firstEarned[key] = remote ? (stamp ?? now) : now
                changed = true
            } else if !state.done, let at = firstEarned[key], at > 0, now - at < Self.mistapWindow {
                firstEarned[key] = nil
                changed = true
            }
        }
        if changed {
            defaults.set(firstEarned, forKey: firstEarnedKey)
            bulkWindows = Self.bulkWindows(in: firstEarned)
        }
        if estimating { defaults.set(true, forKey: estimatedKey) }
        return changed
    }

    /// Ten-minute windows holding 15 or more estimates: a restore or an
    /// update re-saving everything, not 15 camos earned, so those read as
    /// "by" that date.
    private var bulkWindows: Set<Int> = []
    private static let bulkWindow: Double = 600
    private static func bulkWindows(in earned: [String: Double]) -> Set<Int> {
        var counts: [Int: Int] = [:]
        for value in earned.values where value < 0 { counts[Int(-value / bulkWindow), default: 0] += 1 }
        return Set(counts.filter { $0.value >= 15 }.keys)
    }

    /// A first-earned entry as a date: > 0 seen happen, < 0 estimated
    /// from sync's stamp, 0 done before there was anything to go on.
    private func unlock(_ key: String) -> UnlockDate? {
        guard let value = firstEarned[key], value != 0 else { return nil }
        if value > 0 { return UnlockDate(date: Date(timeIntervalSince1970: value), kind: .exact) }
        let at = -value
        return UnlockDate(date: Date(timeIntervalSince1970: at),
                          kind: bulkWindows.contains(Int(at / Self.bulkWindow)) ? .onOrBefore : .estimate)
    }

    func camoUnlockedDate(mode: String, weaponId: Int, camo: ChallengeItem) -> UnlockDate? {
        guard isCamoComplete(mode: mode, weaponId: weaponId, camo: camo) else { return nil }
        return unlock(firstEarnedCamoKey(mode, weaponId, camo.itemId))
    }

    /// When Gold, Platinum, Harmonic Break (or, at `completionistStepCount`,
    /// the final camo) was unlocked on this weapon.
    func completionistUnlockedDate(mode: String, weaponId: Int, step: Int) -> UnlockDate? {
        let done = step >= Self.completionistStepCount
            ? hasFinalCamo(mode: mode, weaponId: weaponId)
            : isCompletionistComplete(mode: mode, weaponId: weaponId, step: step)
        return done ? unlock(firstEarnedStepKey(mode, weaponId, step)) : nil
    }

    /// How long a Completionist camo took on this weapon, from its first
    /// camo with a date (a Military camo earned by level before tracking
    /// has none, so it's skipped). Nil when the end or any other camo is
    /// unknown or only "by" a date, or under ten minutes, which is ticks
    /// made in a burst to catch up, not playing. An estimate when either end is one.
    func completionistDuration(mode: String, weaponId: Int, step: Int) -> UnlockDuration? {
        guard let end = unlock(firstEarnedStepKey(mode, weaponId, step)), end.kind != .onOrBefore else { return nil }
        var start = end.date
        var estimate = end.kind == .estimate
        for camo in camos(weaponId: weaponId, mode: mode).flatMap(leafItems) {
            let key = firstEarnedCamoKey(mode, weaponId, camo.itemId)
            guard let value = firstEarned[key] else { continue }
            if value == 0 {
                if militaryLevel(mode: mode, weaponId: weaponId, camo: camo) != nil { continue }
                return nil
            }
            guard let at = unlock(key), at.kind != .onOrBefore else { return nil }
            if at.kind == .estimate { estimate = true }
            start = min(start, at.date)
        }
        let took = end.date.timeIntervalSince(start)
        // Under ten minutes is ticks made in a burst (catching up), not playing
        return took >= 600 ? UnlockDuration(seconds: took, estimate: estimate) : nil
    }

    /// When a mode's Mastery tier was first achieved, for Stats.
    func masteryUnlockedDate(mode: String, tier: Int) -> UnlockDate? {
        unlock("m|\(mode)|\(tier)")
    }

    /// Whether this camo's challenge is open yet. A camo with an
    /// `unlockLevel` opens when the weapon reaches that level, which is how
    /// MW4 gates its base camos; one without falls back to the cascading
    /// chain (first tier open, each later tier needs the one before it).
    /// A camo already earned stays open, so lowering the level afterwards
    /// doesn't lock something the player has. Gates are on the weapon's
    /// normal levels, so a prestiged weapon has passed every one of them
    /// even though its level has reset.
    func isCamoAvailable(mode: String, weaponId: Int, camo: ChallengeItem) -> Bool {
        if quickTick || isCamoComplete(mode: mode, weaponId: weaponId, camo: camo) { return true }
        // An extra that waits for a Completionist camo on the weapon (MW3's
        // "kills with Gilded"), or for another camo (its Prestige camos)
        if let step = camo.afterCompletionist {
            let has = step >= Self.completionistStepCount
                ? hasFinalCamo(mode: mode, weaponId: weaponId)
                : isCompletionistComplete(mode: mode, weaponId: weaponId, step: step)
            guard has else { return false }
        }
        if let after = camo.afterItem,
           let before = allCamos(weaponId: weaponId, mode: mode).first(where: { $0.itemId == after }),
           !isCamoComplete(mode: mode, weaponId: weaponId, camo: before) {
            return false
        }
        // Always tappable: a tap sets the weapon level.
        if militaryLevel(mode: mode, weaponId: weaponId, camo: camo) != nil { return true }
        // Specials open at their own level; with `specialsAfterMilitary`
        // they also wait for every Military camo.
        if camo.group == "special" {
            if specialsWaitForMilitary(mode: mode), !allMilitaryComplete(mode: mode, weaponId: weaponId) { return false }
            return camo.unlockLevel.map { hasReached($0, weaponId: weaponId) } ?? true
        }
        if let unlockLevel = camo.unlockLevel {
            return hasReached(unlockLevel, weaponId: weaponId)
        }
        // The older games' categories: a camo on a running count, under its
        // category's heading or behind another camo, is open with it (ten
        // Spray Paint camos on one kill count; Black Ops II's last five once
        // Kryptek: Typhon is earned)
        if camo.counter != nil, camo.section != nil || camo.afterItem != nil { return true }
        // "Finish the one above" stays inside a category
        let siblings = camos(weaponId: weaponId, mode: mode).filter { $0.section?.values == camo.section?.values }
        guard let index = siblings.firstIndex(where: { $0.itemId == camo.itemId }), index > 0 else { return true }
        return isCamoComplete(mode: mode, weaponId: weaponId, camo: siblings[index - 1])
    }

    /// Same cascading rule for a mode-exclusive objective's sub-tiers (DMZ).
    func isObjectiveAvailable(mode: String, categoryId: Int, siblings: [ChallengeItem], item: ChallengeItem,
                              ordered: Bool = true) -> Bool {
        if item.afterSiblings == true {
            return siblings.allSatisfy { $0.itemId == item.itemId || isObjectiveComplete(mode: mode, categoryId: categoryId, item: $0) }
        }
        guard ordered else { return true }
        guard let index = siblings.firstIndex(where: { $0.itemId == item.itemId }), index > 0 else { return true }
        return isObjectiveComplete(mode: mode, categoryId: categoryId, item: siblings[index - 1])
    }

    /// The time-limited objectives running now in this mode (a BlackCell
    /// season, an event), soonest-ending first, for the tab's Live section.
    /// One the player has finished leaves Live now (it's still under its
    /// category in Objectives): the section is for what's left to do.
    /// Where an objective can be earned, for the tag on its card: every mode
    /// with objectives has it (BlackCell, most events), or only some do
    /// (Warzone's Rally Point). Matched by category and item id, which is also
    /// how shared progress is keyed. Nil when only one mode has objectives.
    func objectiveScope(categoryId: Int, itemId: Int) -> ObjectiveScope? {
        let withObjectives = AppMode.allCases.filter { !(modes[$0.rawValue]?.objectives ?? []).isEmpty }
        guard withObjectives.count > 1 else { return nil }
        let carrying = withObjectives.filter { m in
            modes[m.rawValue]?.objectives.first { $0.categoryId == categoryId }?.items.contains { $0.itemId == itemId } == true
        }
        if carrying.isEmpty { return nil }
        return carrying.count == withObjectives.count ? .allModes : .only(carrying)
    }

    func liveObjectives(mode: String, at now: Date = .appNow) -> [LiveObjective] {
        (modes[mode]?.objectives ?? []).flatMap { category in
            category.items
                .filter { $0.window(at: now) == .live }
                .filter { objectiveProgressFraction(of: $0, mode: mode, categoryId: category.categoryId) < 1 }
                .map { LiveObjective(categoryId: category.categoryId, item: $0) }
        }
        .sorted { ($0.item.endDate ?? .distantFuture) < ($1.item.endDate ?? .distantFuture) }
    }

    /// Whether every camo for this weapon, in this mode, is complete — "Gold."
    func allCamosComplete(weaponId: Int, mode: String) -> Bool {
        let leaves = camos(weaponId: weaponId, mode: mode).flatMap(leafItems)
        return !leaves.isEmpty && leaves.allSatisfy { isCamoComplete(mode: mode, weaponId: weaponId, camo: $0) }
    }

    /// How many camos are left before this weapon goes Gold, in this mode.
    func remainingCamoCount(weaponId: Int, mode: String) -> Int {
        camos(weaponId: weaponId, mode: mode).flatMap(leafItems)
            .filter { !isCamoComplete(mode: mode, weaponId: weaponId, camo: $0) }.count
    }

    /// How many weapons in a category are already Gold, in this mode.
    func goldWeaponCount(in category: WeaponCategory, mode: String) -> Int {
        category.weapons.filter { allCamosComplete(weaponId: $0.weaponId, mode: mode) }.count
    }

    // MARK: - App-wide aggregates (mode-wide stat summary header)

    var totalWeaponCount: Int {
        catalog?.categories.reduce(0) { $0 + $1.weapons.count } ?? 0
    }

    var totalCategoryCount: Int {
        catalog?.categories.count ?? 0
    }

    // MARK: - Each mode's weapons

    /// The weapon classes a mode covers: every class, or the ones its game
    /// lists for it (MW3's MWII tabs have only the MWII guns).
    func categories(mode: String) -> [WeaponCategory] {
        var all = catalog?.categories ?? []
        if let ids = modeCategoryIds(mode) { all = all.filter { ids.contains($0.categoryId) } }
        guard let covered = ownWeaponIds(mode) else { return all }
        return all.compactMap { category in
            var category = category
            category.weapons = category.weapons.filter { covered.contains($0.weaponId) }
            return category.weapons.isEmpty ? nil : category
        }
    }

    /// The weapons a mode with weapons of its own lists (see
    /// `GameMode.ownWeapons`); nil for one that has every weapon.
    private func ownWeaponIds(_ mode: String) -> Set<Int>? {
        guard game.modes.first(where: { $0.id == mode })?.ownWeapons == true,
              let entries = modes[trackMode(mode)]?.weaponCamos else { return nil }
        return Set(entries.map(\.weaponId))
    }

    private func modeCategoryIds(_ mode: String) -> Set<Int>? {
        game.modes.first { $0.id == mode }?.categories.map(Set.init)
    }

    func weapons(mode: String) -> [WeaponEntry] { categories(mode: mode).flatMap(\.weapons) }

    func weaponCount(mode: String) -> Int { weapons(mode: mode).count }

    /// The launch roster of the guns this mode covers (MW3's 36, MWII's 51).
    func launchRoster(mode: String) -> Int {
        guard modeCategoryIds(mode) != nil || ownWeaponIds(mode) != nil else { return launchRoster }
        return max(1, weapons(mode: mode).filter { $0.weaponId < baseWeaponCount }.count)
    }

    /// `launchProgress` out of this mode's own launch roster.
    func launchProgress(_ done: Int, mode: String) -> (done: Int, total: Int) {
        let roster = launchRoster(mode: mode)
        return (min(done, roster), roster)
    }

    /// The launch-day weapon roster size, for the Mastery tier3 capstone gate
    /// (see `WeaponCatalog.baseWeaponCount`) — falls back to the live weapon
    /// count for a catalog that predates this field, which just reproduces
    /// the old (DLC-unaware) behavior rather than under- or over-counting.
    var baseWeaponCount: Int {
        catalog?.baseWeaponCount ?? totalWeaponCount
    }

    /// Weapons whose base camo track is finished in at least one mode.
    /// Counted per weapon rather than per mode, so a gun taken all the way in
    /// both Multiplayer and Warzone is one finished weapon, not two - which
    /// is what "5 weapons done" means to someone playing.
    var weaponsWithBaseCamosComplete: Int {
        guard let catalog else { return 0 }
        return catalog.categories.reduce(0) { running, category in
            running + category.weapons.filter { weapon in
                modes.keys.contains { allCamosComplete(weaponId: weapon.weaponId, mode: $0) }
            }.count
        }
    }

    func totalGoldWeaponCount(mode: String) -> Int {
        categories(mode: mode).reduce(0) { $0 + goldWeaponCount(in: $1, mode: mode) }
    }

    // MARK: - Completionist (per weapon, per mode)
    //
    // Once a weapon's Military and Special camos are done in a mode, its
    // Completionist camos open there, one after another:
    //   Gold → Platinum → Harmonic Break, each with its own challenge (the
    //   mode file can set a different one per weapon category), then
    //   the final camo (Divergence in Multiplayer), which has no challenge:
    //   the weapon earns it once it has its own Harmonic Break and the mode
    //   has `harmonicBreaksNeeded` Harmonic Breaks across all its weapons.

    /// The most steps a track has, and so the final camo's place after them.
    nonisolated static let completionistStepCount = 3

    /// How many steps this mode's track has (see `AppMode.stepCount`).
    func stepCount(mode: String) -> Int {
        let count = CompletionistOverrides.byMode[trackMode(mode)]?.stepCount ?? Self.completionistStepCount
        return min(Self.completionistStepCount, max(0, count))
    }

    /// The last step's index: Harmonic Break, or Diamond in a two-step game.
    func lastStep(mode: String) -> Int { max(0, stepCount(mode: mode) - 1) }

    /// The mode whose camo list and Completionist progress this mode uses:
    /// itself, or the one its file's `trackFrom` names for a grind shared
    /// across modes. Mastery is always the mode's own.
    func trackMode(_ mode: String) -> String { TrackSharing.byMode[mode] ?? mode }

    /// The modes to show: every mode its file doesn't mark `hidden`.
    var visibleModes: [AppMode] {
        // The modes the player picked (Customise > Modes you play), less any
        // the data hides for now (Warzone until Season 1)
        let picked = AppMode.played(UserDefaults.standard.string(forKey: AppMode.playedKey) ?? "")
        let shown = picked.filter { modes[$0.rawValue]?.hidden != true }
        return shown.isEmpty ? [.multiplayer] : shown
    }

    /// Whether this mode's Specials stay shut until every Military camo is
    /// earned, rather than opening at their own level.
    func specialsWaitForMilitary(mode: String) -> Bool {
        SpecialRule.afterMilitary.contains(trackMode(mode))
    }

    /// Whether this mode's track has the final camo after Harmonic Break.
    func finalEnabled(mode: String) -> Bool {
        stepCount(mode: mode) == Self.completionistStepCount
            && (CompletionistOverrides.byMode[trackMode(mode)]?.final?.enabled ?? true)
    }

    private func completionistKey(_ mode: String, _ weaponId: Int, _ step: Int) -> String {
        "comp|\(trackMode(mode))|\(weaponId)|\(step)"
    }

    /// Gold, Platinum or Harmonic Break's challenge for this weapon: its
    /// own, else its category's, else the step's default, else none (a
    /// tick box).
    func completionistRequirement(mode: String, weaponId: Int, step: Int) -> Requirement? {
        guard let steps = CompletionistOverrides.byMode[trackMode(mode)]?.steps, steps.indices.contains(step) else { return nil }
        let config = steps[step]
        return requirement(weaponId: weaponId, own: config.byWeapon, byCategory: config.byCategory, fallback: config.requirement)
    }

    /// The most specific challenge for a weapon: its own, its class's, then
    /// the default.
    private func requirement(weaponId: Int, own: [String: Requirement]?, byCategory: [String: Requirement]?,
                             fallback: Requirement?) -> Requirement? {
        if let mine = own?[String(weaponId)] { return mine }
        if let categoryId = category(containingWeaponId: weaponId)?.categoryId,
           let classs = byCategory?[String(categoryId)] {
            return classs
        }
        return fallback
    }

    /// Capped at the current requirement on read — see `camoAmount`.
    func completionistAmount(mode: String, weaponId: Int, step: Int) -> Int {
        min(amounts[completionistKey(mode, weaponId, step)] ?? 0,
            completionistRequirement(mode: mode, weaponId: weaponId, step: step)?.amount ?? .max)
    }

    /// Like camos, Gold, Platinum and Harmonic Break count in every mode
    /// once done in one ("wholly or partly in Multiplayer or DMZ").
    func isCompletionistComplete(mode: String, weaponId: Int, step: Int) -> Bool {
        countingModes(mode).contains { isCompletionistDone(in: $0, weaponId: weaponId, step: step) }
    }

    private func isCompletionistDone(in mode: String, weaponId: Int, step: Int) -> Bool {
        let key = completionistKey(mode, weaponId, step)
        guard let requirement = completionistRequirement(mode: mode, weaponId: weaponId, step: step) else {
            return completed.contains(key)
        }
        return (amounts[key] ?? 0) >= requirement.amount
    }

    enum CompletionistGate: String { case weapon, category, mode }

    /// How widely the step before has to be done for this step to open:
    /// Gold on the weapon alone, Platinum once its whole class has Gold,
    /// Harmonic Break once every weapon has Platinum. The mode file can
    /// change any of them.
    func completionistGate(mode: String, step: Int) -> CompletionistGate {
        completionistStepConfig(mode: mode, step: step)?.unlock.flatMap(CompletionistGate.init(rawValue:))
            ?? [.weapon, .category, .mode][min(step, 2)]
    }

    private func completionistStepConfig(mode: String, step: Int) -> CompletionistStepConfig? {
        let steps = CompletionistOverrides.byMode[trackMode(mode)]?.steps
        return steps.flatMap { $0.indices.contains(step) ? $0[step] : nil }
    }

    /// A gate's count: `needed` capped at what's there to count, else the
    /// launch count it defaults to.
    private func gateTotal(needed: Int?, available: Int, launch: Int) -> Int {
        needed.map { max(1, min($0, max(1, available))) } ?? max(1, launch)
    }

    /// Whether this weapon has done what opens `step`: its camo list for
    /// Gold, the step before for the rest.
    private func hasPrerequisite(mode: String, weaponId: Int, step: Int) -> Bool {
        step == 0
            ? allCamosComplete(weaponId: weaponId, mode: mode)
            : isCompletionistComplete(mode: mode, weaponId: weaponId, step: step - 1)
    }

    /// For a "mode" gate: weapons with the step before, out of the launch
    /// roster (a finished DLC weapon can stand in for a launch one).
    func completionistModeGateProgress(mode: String, step: Int) -> (done: Int, total: Int) {
        let total = gateTotal(needed: completionistStepConfig(mode: mode, step: step)?.needed,
                              available: weaponCount(mode: mode), launch: launchRoster(mode: mode))
        let done = weapons(mode: mode).filter { hasPrerequisite(mode: mode, weaponId: $0.weaponId, step: step) }.count
        return (min(done, total), total)
    }

    /// For a "category" gate: weapons in the class with the step before, out
    /// of how many the class had at launch. Launch weapons are the ones with
    /// ids below `baseWeaponCount` (ids are handed out in order), so a DLC
    /// weapon added later can stand in for a launch one left unfinished.
    func completionistCategoryGateProgress(_ category: WeaponCategory, mode: String, step: Int) -> (done: Int, total: Int) {
        let launch = category.weapons.filter { $0.weaponId < baseWeaponCount }.count
        let config = completionistStepConfig(mode: mode, step: step)
        let total = gateTotal(needed: config?.neededByCategory?[String(category.categoryId)] ?? config?.needed,
                              available: category.weapons.count, launch: launch)
        let done = category.weapons.filter { hasPrerequisite(mode: mode, weaponId: $0.weaponId, step: step) }.count
        return (min(done, total), total)
    }

    /// The steps with no challenge of their own (the older games' Gold,
    /// Diamond and Dark Matter): the game awards them as soon as they open.
    private func automaticSteps(mode: String) -> [Int] {
        guard let steps = CompletionistOverrides.byMode[trackMode(mode)]?.steps else { return [] }
        return (0..<stepCount(mode: mode)).filter { step in
            steps.indices.contains(step)
                && steps[step].requirement == nil && steps[step].byCategory == nil && steps[step].byWeapon == nil
        }
    }

    func hasAutomaticSteps(mode: String) -> Bool { !automaticSteps(mode: mode).isEmpty }

    func isAutomaticStep(mode: String, step: Int) -> Bool { automaticSteps(mode: mode).contains(step) }

    /// What earns an automatic step, with how far along it is: "Comes
    /// automatically once 6 SMGs have Gold (2/6)." Nil for a step with a
    /// challenge of its own.
    func automaticStepRule(mode: AppMode, weaponId: Int, step: Int) -> String? {
        guard isAutomaticStep(mode: mode.rawValue, step: step) else { return nil }
        guard step > 0 else {
            let camos = camos(weaponId: weaponId, mode: mode.rawValue).flatMap(leafItems)
            let done = camos.filter { isCamoComplete(mode: mode.rawValue, weaponId: weaponId, camo: $0) }.count
            return String(format: "ct.auto.camos".localized(), done, camos.count)
        }
        let before = mode.completionist.steps[step - 1].name
        switch completionistGate(mode: mode.rawValue, step: step) {
        case .weapon:
            return String(format: "ct.auto.previous".localized(), before)
        case .category:
            guard let category = categories(mode: mode.rawValue).first(where: { $0.weapons.contains { $0.weaponId == weaponId } })
            else { return nil }
            let progress = completionistCategoryGateProgress(category, mode: mode.rawValue, step: step)
            return String(format: "ct.auto.class".localized(), progress.total, category.name.resolved(), before, progress.done)
        case .mode:
            let progress = completionistModeGateProgress(mode: mode.rawValue, step: step)
            return String(format: "ct.auto.mode".localized(), progress.total, before, progress.done)
        }
    }

    /// Earns every automatic step that's open, a step at a time so Gold can
    /// open Diamond and Diamond Dark Matter. Whether anything was earned.
    /// Each class's or the mode's gate is counted once per step, not once
    /// per weapon (it only reads the step before, which this doesn't change).
    @discardableResult
    func earnAutomaticSteps(mode: String) -> Bool {
        var earned = false
        for step in automaticSteps(mode: mode) {
            let waiting = weapons(mode: mode).filter {
                !isCompletionistComplete(mode: mode, weaponId: $0.weaponId, step: step)
                    && hasPrerequisite(mode: mode, weaponId: $0.weaponId, step: step)
            }
            guard !waiting.isEmpty else { continue }
            let gate = completionistGate(mode: mode, step: step)
            var classOpen: [Int: Bool] = [:]
            var modeOpen: Bool?
            for weapon in waiting {
                let open: Bool
                switch gate {
                case .weapon:
                    open = true
                case .category:
                    guard let category = category(containingWeaponId: weapon.weaponId) else { open = true; break }
                    if let known = classOpen[category.categoryId] {
                        open = known
                    } else {
                        let progress = completionistCategoryGateProgress(category, mode: mode, step: step)
                        open = progress.done >= progress.total
                        classOpen[category.categoryId] = open
                    }
                case .mode:
                    if modeOpen == nil {
                        let progress = completionistModeGateProgress(mode: mode, step: step)
                        modeOpen = progress.done >= progress.total
                    }
                    open = modeOpen ?? false
                }
                guard open else { continue }
                completed.insert(completionistKey(mode, weapon.weaponId, step))
                earned = true
            }
        }
        if earned {
            saveProgress()
            objectWillChange.send()
        }
        return earned
    }

    /// Open once this weapon has the step before (its camo list for Gold)
    /// and the gate's wider condition holds. Earned stays open.
    func isCompletionistAvailable(mode: String, weaponId: Int, step: Int) -> Bool {
        if quickTick || isCompletionistComplete(mode: mode, weaponId: weaponId, step: step) { return true }
        return isCompletionistOpen(mode: mode, weaponId: weaponId, step: step)
    }

    /// The step before is earned and the gate holds, whatever's ticked.
    private func isCompletionistOpen(mode: String, weaponId: Int, step: Int) -> Bool {
        guard hasPrerequisite(mode: mode, weaponId: weaponId, step: step) else { return false }
        switch completionistGate(mode: mode, step: step) {
        case .weapon:
            return true
        case .category:
            guard let category = category(containingWeaponId: weaponId) else { return true }
            let progress = completionistCategoryGateProgress(category, mode: mode, step: step)
            return progress.done >= progress.total
        case .mode:
            let progress = completionistModeGateProgress(mode: mode, step: step)
            return progress.done >= progress.total
        }
    }

    func setCompletionistAmount(mode: String, weaponId: Int, step: Int, amount newAmount: Int) {
        let before = completionistSnapshot(mode: mode, weaponId: weaponId)
        let wasDone = isCompletionistComplete(mode: mode, weaponId: weaponId, step: step)
        let cap = completionistRequirement(mode: mode, weaponId: weaponId, step: step)?.amount ?? 1
        amounts[completionistKey(mode, weaponId, step)] = max(0, min(newAmount, cap))
        saveProgress()
        objectWillChange.send()
        checkCompletionistMilestone(mode: mode, weaponId: weaponId, before: before)
        Haptics.change(wasDone: wasDone, isDone: isCompletionistComplete(mode: mode, weaponId: weaponId, step: step))
    }

    func toggleCompletionist(mode: String, weaponId: Int, step: Int) {
        let before = completionistSnapshot(mode: mode, weaponId: weaponId)
        let wasDone = isCompletionistComplete(mode: mode, weaponId: weaponId, step: step)
        // Quick tick: the camos it builds on come with it
        if quickTick, !wasDone { completeCamoList(mode: mode, weaponId: weaponId) }
        for each in run(step, through: stepCount(mode: mode), done: !wasDone) {
            // Unticking clears it in every mode; ticking marks this mode
            for other in wasDone ? countingModes(mode) : [mode] {
                mark(completionistKey(other, weaponId, each),
                     requirement: completionistRequirement(mode: other, weaponId: weaponId, step: each), done: !wasDone)
            }
        }
        // Ticking Gold by hand (quick tick) can open the class's Diamond and
        // Dark Matter, which the older games give by themselves
        if !wasDone { earnAutomaticSteps(mode: mode) }
        saveProgress()
        objectWillChange.send()
        checkCompletionistMilestone(mode: mode, weaponId: weaponId, before: before)
        Haptics.change(wasDone: wasDone, isDone: isCompletionistComplete(mode: mode, weaponId: weaponId, step: step))
    }

    /// Quick tick: the weapon's whole camo list in this mode, Military and
    /// Special (not its badges), ticked as a Mastery camo past it is.
    private func completeCamoList(mode: String, weaponId: Int) {
        for camo in camos(weaponId: weaponId, mode: mode) where !isCamoComplete(mode: mode, weaponId: weaponId, camo: camo) {
            if militaryLevel(mode: mode, weaponId: weaponId, camo: camo) != nil {
                completed.insert(camoKey(mode, weaponId, camo.itemId))
            } else if camo.counter != nil, let requirement = camo.requirement {
                let key = counterKey(mode, weaponId, camo)
                amounts[key] = max(amounts[key] ?? 0, requirement.amount)
            } else {
                mark(camoKey(mode, weaponId, camo.itemId), requirement: camo.requirement, done: true)
            }
        }
    }

    /// How many weapons have their Harmonic Break in this mode.
    func harmonicBreakCount(mode: String) -> Int {
        weapons(mode: mode).filter { isCompletionistComplete(mode: mode, weaponId: $0.weaponId, step: lastStep(mode: mode)) }.count
    }

    /// Harmonic Breaks across the mode that open the final camo. Zero (no
    /// number published) means a weapon's own Harmonic Break is enough.
    func harmonicBreaksNeeded(mode: String) -> Int {
        max(0, CompletionistOverrides.byMode[trackMode(mode)]?.final?.harmonicBreaksNeeded ?? 0)
    }

    func hasFinalCamo(mode: String, weaponId: Int) -> Bool {
        finalEnabled(mode: mode)
            && isCompletionistComplete(mode: mode, weaponId: weaponId, step: lastStep(mode: mode))
            && harmonicBreakCount(mode: mode) >= harmonicBreaksNeeded(mode: mode)
    }

    func finalCamoCount(mode: String) -> Int {
        guard finalEnabled(mode: mode), harmonicBreakCount(mode: mode) >= harmonicBreaksNeeded(mode: mode) else { return 0 }
        return harmonicBreakCount(mode: mode)
    }

    /// The end of the Completionist track: the final camo, or Harmonic
    /// Break when the mode has no final camo. What Mastery builds on.
    func hasLastCompletionist(mode: String, weaponId: Int) -> Bool {
        finalEnabled(mode: mode)
            ? hasFinalCamo(mode: mode, weaponId: weaponId)
            : isCompletionistComplete(mode: mode, weaponId: weaponId, step: lastStep(mode: mode))
    }

    func lastCompletionistCount(mode: String) -> Int {
        finalEnabled(mode: mode) ? finalCamoCount(mode: mode) : harmonicBreakCount(mode: mode)
    }

    func categoryLastCompletionistCount(_ category: WeaponCategory, mode: String) -> Int {
        category.weapons.filter { hasLastCompletionist(mode: mode, weaponId: $0.weaponId) }.count
    }

    /// Weapons in a category with this Completionist step (0 Gold, 1
    /// Platinum, 2 Harmonic Break), or with the final camo for `final`.
    func categoryCompletionistCount(_ category: WeaponCategory, mode: String, step: Int) -> Int {
        category.weapons.filter { isCompletionistComplete(mode: mode, weaponId: $0.weaponId, step: step) }.count
    }

    func categoryFinalCount(_ category: WeaponCategory, mode: String) -> Int {
        category.weapons.filter { hasFinalCamo(mode: mode, weaponId: $0.weaponId) }.count
    }

    /// The best Completionist camo this weapon has in this mode: 0 Gold,
    /// 1 Platinum, 2 Harmonic Break, 3 the final camo; nil for none yet.
    func highestCompletionist(mode: String, weaponId: Int) -> Int? {
        if hasFinalCamo(mode: mode, weaponId: weaponId) { return 3 }
        return (0..<stepCount(mode: mode)).last { isCompletionistComplete(mode: mode, weaponId: weaponId, step: $0) }
    }

    var allWeapons: [WeaponEntry] { catalog?.categories.flatMap(\.weapons) ?? [] }

    // MARK: - Where a weapon is on its track (filters)

    enum WeaponStage { case military, special, completionist, finished }

    /// The part of the track this weapon is working through in this mode.
    func stage(mode: String, weaponId: Int) -> WeaponStage {
        if hasLastCompletionist(mode: mode, weaponId: weaponId) { return .finished }
        if allCamosComplete(weaponId: weaponId, mode: mode) { return .completionist }
        let hasMilitary = camos(weaponId: weaponId, mode: mode).contains { $0.group == "military" }
        return hasMilitary && !allMilitaryComplete(mode: mode, weaponId: weaponId) ? .military : .special
    }

    /// A Special camo or Completionist challenge that's unlocked but not
    /// done: something to work on in the next match.
    func hasOpenChallenge(mode: String, weaponId: Int) -> Bool {
        let openSpecial = camos(weaponId: weaponId, mode: mode).contains { camo in
            militaryLevel(mode: mode, weaponId: weaponId, camo: camo) == nil
                && !isCamoComplete(mode: mode, weaponId: weaponId, camo: camo)
                && isCamoAvailable(mode: mode, weaponId: weaponId, camo: camo)
        }
        if openSpecial { return true }
        let openStep = (0..<stepCount(mode: mode)).contains { step in
            !isCompletionistComplete(mode: mode, weaponId: weaponId, step: step)
                && isCompletionistAvailable(mode: mode, weaponId: weaponId, step: step)
        }
        if openStep { return true }
        return (1...3).contains { tier in
            !isWeaponMasteryComplete(mode: mode, weaponId: weaponId, tier: tier)
                && isWeaponMasteryAvailable(mode: mode, weaponId: weaponId, tier: tier)
        }
    }

    /// How far along the closest open challenge on this weapon is (0–1):
    /// the counted camos and Completionist camos it can work on now, and
    /// the Military camos by level. Nil when it has none (all ticks, or done).
    func nextCamoFraction(mode: String, weaponId: Int) -> Double? {
        var best: Double?
        func offer(_ done: Int, _ total: Int) {
            guard total > 1, done < total else { return }
            best = max(best ?? 0, Double(max(done, 0)) / Double(total))
        }
        for camo in camos(weaponId: weaponId, mode: mode).flatMap(leafItems)
        where !isCamoComplete(mode: mode, weaponId: weaponId, camo: camo) && isCamoAvailable(mode: mode, weaponId: weaponId, camo: camo) {
            if let requirement = camo.requirement {
                offer(camoAmount(mode: mode, weaponId: weaponId, camo: camo), requirement.amount)
            } else if let level = militaryLevel(mode: mode, weaponId: weaponId, camo: camo) {
                offer(self.level(for: weaponId), level)
            }
        }
        for step in 0..<stepCount(mode: mode)
        where !isCompletionistComplete(mode: mode, weaponId: weaponId, step: step) && isCompletionistAvailable(mode: mode, weaponId: weaponId, step: step) {
            if let requirement = completionistRequirement(mode: mode, weaponId: weaponId, step: step) {
                offer(completionistAmount(mode: mode, weaponId: weaponId, step: step), requirement.amount)
            }
        }
        return best
    }

    /// Weapons by their closest open challenge, nearest done first; those
    /// with nothing counted to work on go last, in their order.
    func closestFirst(_ weapons: [WeaponEntry], mode: String) -> [WeaponEntry] {
        let fractions = Dictionary(weapons.map { ($0.weaponId, nextCamoFraction(mode: mode, weaponId: $0.weaponId) ?? -1) }, uniquingKeysWith: { a, _ in a })
        return weapons.enumerated().sorted { a, b in
            let x = fractions[a.element.weaponId] ?? -1, y = fractions[b.element.weaponId] ?? -1
            return x != y ? x > y : a.offset < b.offset
        }.map(\.element)
    }

    /// One camo to go in the stage it's on: the last Military camo, or the
    /// last camo of all. Counts for players who tick rather than count.
    func oneCamoLeftInStage(mode: String, weaponId: Int) -> Bool {
        switch stage(mode: mode, weaponId: weaponId) {
        case .military:
            return camos(weaponId: weaponId, mode: mode).flatMap(leafItems)
                .filter { $0.group == "military" && !isCamoComplete(mode: mode, weaponId: weaponId, camo: $0) }.count == 1
        case .special:
            let counts = camoCounts(weaponId: weaponId, mode: mode)
            return counts.total - counts.done == 1
        case .completionist, .finished:
            return false
        }
    }

    /// "Almost there": the closest open challenge is at least this far along.
    static let almostThere = 0.75

    func matches(_ filter: WeaponFilter, mode: String, weaponId: Int) -> Bool {
        switch filter {
        case .all: return true
        case .incomplete: return !allCamosComplete(weaponId: weaponId, mode: mode)
        case .complete: return allCamosComplete(weaponId: weaponId, mode: mode)
        case .notStarted:
            return camoCounts(weaponId: weaponId, mode: mode).done == 0 && highestCompletionist(mode: mode, weaponId: weaponId) == nil
        case .ready: return hasOpenChallenge(mode: mode, weaponId: weaponId)
        case .almostThere:
            return (nextCamoFraction(mode: mode, weaponId: weaponId) ?? 0) >= Self.almostThere
                || oneCamoLeftInStage(mode: mode, weaponId: weaponId)
        case .onMilitary: return stage(mode: mode, weaponId: weaponId) == .military
        case .onSpecial: return stage(mode: mode, weaponId: weaponId) == .special
        case .inCompletionist: return stage(mode: mode, weaponId: weaponId) == .completionist
        case .onStep0, .onStep1, .onStep2:
            let step = filter.step ?? 0
            guard step < stepCount(mode: mode), !isCompletionistComplete(mode: mode, weaponId: weaponId, step: step) else { return false }
            return step == 0 ? allCamosComplete(weaponId: weaponId, mode: mode)
                             : isCompletionistComplete(mode: mode, weaponId: weaponId, step: step - 1)
        case .hasFinal: return stage(mode: mode, weaponId: weaponId) == .finished
        }
    }

    /// The mode's `extra` challenges across its weapons, for Stats: each
    /// section (Badges, Prestige) with each challenge in it, by `itemId`,
    /// and how many of the weapons that have it have earned it.
    struct ExtraStat: Identifiable {
        let itemId: Int
        let name: String
        let done: Int
        let total: Int
        var id: Int { itemId }
    }

    func extraStats(mode: String) -> [(title: String, rows: [ExtraStat])] {
        var sections: [(title: String, rows: [ExtraStat])] = []
        var counts: [String: [Int: (name: String, done: Int, total: Int)]] = [:]
        var order: [String: [Int]] = [:]
        for weapon in weapons(mode: mode) {
            for camo in allCamos(weaponId: weapon.weaponId, mode: mode) where camo.extra == true {
                let title = camo.section?.resolved() ?? "mw4.ui.section.camos".localized()
                if counts[title] == nil {
                    counts[title] = [:]
                    order[title] = []
                    sections.append((title, []))
                }
                if counts[title]?[camo.itemId] == nil {
                    counts[title]?[camo.itemId] = (camo.name.resolved(), 0, 0)
                    order[title]?.append(camo.itemId)
                }
                let done = isCamoComplete(mode: mode, weaponId: weapon.weaponId, camo: camo) ? 1 : 0
                counts[title]?[camo.itemId]?.done += done
                counts[title]?[camo.itemId]?.total += 1
            }
        }
        return sections.map { section in
            (section.title, (order[section.title] ?? []).compactMap { id in
                counts[section.title]?[id].map { ExtraStat(itemId: id, name: $0.name, done: $0.done, total: $0.total) }
            })
        }
    }

    /// Every weapon as one list, for the "All weapons" screen: the mode's
    /// own, for a game whose modes cover different guns.
    func allWeaponsCategory(mode: String? = nil) -> WeaponCategory? {
        guard catalog != nil else { return nil }
        return WeaponCategory(categoryId: Self.allWeaponsCategoryId,
                              name: LocalizedText("mw4.ui.all_weapons".localized()),
                              weapons: mode.map(weapons(mode:)) ?? allWeapons)
    }

    static let allWeaponsCategoryId = -1

    // MARK: - Mastery (per mode)
    //
    // Each mode's trio (Mercurial Drift → Polyatomic Reforged → Orion
    // Reforged in Multiplayer, Parallax → Damascus Reforged → Empyros in
    // Warzone, Chiral → Ripple Tide → Helio in DMZ). Three ways it can
    // unlock, chosen by the mode file's `mastery.unlock`:
    //   "count" (default): one tier at a time for the mode, once
    //   `weaponsNeeded` weapons have the last Completionist camo (a third,
    //   two thirds and all of the launch roster until published).
    //   "challenge": each tier is a per-weapon challenge like Platinum,
    //   opened by its gate (tier 1: the last Completionist camo on the whole
    //   launch roster; later tiers: the tier before on the weapon).
    //   "mode": each tier is one challenge for the whole mode, as the game
    //   shows them (tier 1 after Divergence, then each after the last).
    // A tier's own `kind` beats the mode's `unlock`, so they can be mixed.

    enum MasteryKind: String { case count, challenge, mode }

    func masteryKind(mode: String, tier: Int) -> MasteryKind {
        let raw = masteryTierConfig(mode: mode, tier: tier)?.kind ?? MasteryOverrides.byMode[mode]?.unlock
        return raw.flatMap(MasteryKind.init(rawValue:)) ?? .count
    }

    /// Whether any tier is a per-weapon challenge.
    func masteryUsesChallenges(mode: String) -> Bool {
        (1...3).contains { masteryKind(mode: mode, tier: $0) == .challenge }
    }

    private func masteryTierConfig(mode: String, tier: Int) -> MasteryTierConfig? {
        let config = MasteryOverrides.byMode[mode]
        return [config?.tier1, config?.tier2, config?.tier3][max(0, min(tier, 3) - 1)]
    }

    func masteryWeaponsNeeded(mode: String, tier: Int) -> Int {
        let tiers = AppMode(rawValue: mode)?.masteryCamos
        let configured = [tiers?.tier1, tiers?.tier2, tiers?.tier3][max(0, min(tier, 3) - 1)]?.weaponsNeeded
        return configured ?? max(1, Int((Double(launchRoster(mode: mode)) * Double(tier) / 3).rounded(.up)))
    }

    /// The weapons the game launched with: what the mode-wide counts are
    /// out of until it's done, when 100%+ counts every weapon.
    var launchRoster: Int { max(1, min(totalWeaponCount, baseWeaponCount)) }

    /// A mode-wide count out of the launch roster, a weapon added later
    /// standing in for a launch one, so it never reads past full.
    func launchProgress(_ done: Int) -> (done: Int, total: Int) {
        (min(done, launchRoster), launchRoster)
    }

    /// Count Mastery: weapons with the last Completionist camo out of the
    /// tier's count. Challenge Mastery: weapons with this tier out of the
    /// launch roster.
    func masteryProgress(mode: String, tier: Int) -> (done: Int, total: Int) {
        switch masteryKind(mode: mode, tier: tier) {
        case .mode:
            guard let requirement = modeMasteryRequirement(mode: mode, tier: tier) else {
                return (isModeMasteryComplete(mode: mode, tier: tier) ? 1 : 0, 1)
            }
            return (modeMasteryAmount(mode: mode, tier: tier), max(1, requirement.amount))
        case .challenge:
            let done = weapons(mode: mode).filter { isWeaponMasteryComplete(mode: mode, weaponId: $0.weaponId, tier: tier) }.count
            return launchProgress(done, mode: mode)
        case .count:
            let needed = masteryWeaponsNeeded(mode: mode, tier: tier)
            return (min(lastCompletionistCount(mode: mode), needed), needed)
        }
    }

    /// The tier before is done as far as this weapon is concerned: on the
    /// weapon itself for a per-weapon tier, for the mode otherwise.
    func hasTierBefore(mode: String, weaponId: Int, tier: Int) -> Bool {
        masteryKind(mode: mode, tier: tier - 1) == .challenge
            ? isWeaponMasteryComplete(mode: mode, weaponId: weaponId, tier: tier - 1)
            : isMasteryAchieved(mode: mode, tier: tier - 1)
    }

    func isMasteryAchieved(mode: String, tier: Int) -> Bool {
        guard game.hasMastery != false else { return false }
        guard tier <= 1 || isMasteryAchieved(mode: mode, tier: tier - 1) else { return false }
        let progress = masteryProgress(mode: mode, tier: tier)
        return progress.done >= progress.total
    }

    // Mode Mastery: one challenge per tier for the whole mode.

    private func modeMasteryKey(_ mode: String, _ tier: Int) -> String {
        "modemastery|\(mode)|\(tier)"
    }

    func modeMasteryRequirement(mode: String, tier: Int) -> Requirement? {
        masteryTierConfig(mode: mode, tier: tier)?.requirement
    }

    /// The Completionist camo a unit counts across the mode, for a tier the
    /// app counts by itself: "golds", "platinums", "harmonic_breaks" or
    /// "finals" (the final camo). Nil for a unit the player counts.
    static let selfCountingUnits = ["golds": 0, "platinums": 1, "harmonic_breaks": 2, "finals": 3]

    /// What a self-counting tier counts, for its line ("12/20 Platinum").
    func modeMasteryCountedCamo(mode: String, tier: Int) -> MasteryCamo? {
        guard let unit = modeMasteryRequirement(mode: mode, tier: tier)?.unit,
              let step = Self.selfCountingUnits[unit], let appMode = AppMode(rawValue: mode) else { return nil }
        return appMode.completionistCamos.indices.contains(step) ? appMode.completionistCamos[step] : appMode.lastCompletionist
    }

    func modeMasteryCountsItself(mode: String, tier: Int) -> Bool {
        modeMasteryRequirement(mode: mode, tier: tier).flatMap { Self.selfCountingUnits[$0.unit] } != nil
    }

    /// Capped at the requirement on read, like every other count.
    func modeMasteryAmount(mode: String, tier: Int) -> Int {
        let cap = modeMasteryRequirement(mode: mode, tier: tier)?.amount ?? 1
        let raw: Int
        if let unit = modeMasteryRequirement(mode: mode, tier: tier)?.unit, let step = Self.selfCountingUnits[unit] {
            raw = completionistCount(mode: mode, step: step)
        } else {
            raw = amounts[modeMasteryKey(mode, tier)] ?? (completed.contains(modeMasteryKey(mode, tier)) ? 1 : 0)
        }
        return min(raw, cap)
    }

    func isModeMasteryComplete(mode: String, tier: Int) -> Bool {
        guard masteryKind(mode: mode, tier: tier) == .mode else { return false }
        guard let requirement = modeMasteryRequirement(mode: mode, tier: tier) else {
            return completed.contains(modeMasteryKey(mode, tier))
        }
        return modeMasteryAmount(mode: mode, tier: tier) >= requirement.amount
    }

    /// Weapons with the last Completionist camo this tier waits for: its
    /// `weaponsNeeded`, else one for tier 1 (the game's "Divergence" line)
    /// and none after it.
    func modeMasteryWeaponsNeeded(mode: String, tier: Int) -> Int {
        max(0, masteryTierConfig(mode: mode, tier: tier)?.weaponsNeeded ?? (tier == 1 ? 1 : 0))
    }

    /// Open once the tier before is earned (for the mode) and enough
    /// weapons have the last Completionist camo.
    func isModeMasteryAvailable(mode: String, tier: Int) -> Bool {
        guard masteryKind(mode: mode, tier: tier) == .mode else { return false }
        if quickTick || isModeMasteryComplete(mode: mode, tier: tier) { return true }
        guard tier == 1 || isMasteryAchieved(mode: mode, tier: tier - 1) else { return false }
        return lastCompletionistCount(mode: mode) >= modeMasteryWeaponsNeeded(mode: mode, tier: tier)
    }

    /// `weaponId` is the weapon whose page the change came from, for the
    /// milestone banner.
    func setModeMasteryAmount(mode: String, tier: Int, weaponId: Int, amount newAmount: Int) {
        guard !modeMasteryCountsItself(mode: mode, tier: tier) else { return }
        let before = completionistSnapshot(mode: mode, weaponId: weaponId)
        let wasDone = isModeMasteryComplete(mode: mode, tier: tier)
        let cap = modeMasteryRequirement(mode: mode, tier: tier)?.amount ?? 1
        amounts[modeMasteryKey(mode, tier)] = max(0, min(newAmount, cap))
        saveProgress()
        objectWillChange.send()
        checkCompletionistMilestone(mode: mode, weaponId: weaponId, before: before)
        Haptics.change(wasDone: wasDone, isDone: isModeMasteryComplete(mode: mode, tier: tier))
    }

    func toggleModeMastery(mode: String, tier: Int, weaponId: Int) {
        guard !modeMasteryCountsItself(mode: mode, tier: tier) else { return }
        let before = completionistSnapshot(mode: mode, weaponId: weaponId)
        let wasDone = isModeMasteryComplete(mode: mode, tier: tier)
        for each in run(tier - 1, through: 3, done: !wasDone).map({ $0 + 1 })
        where masteryKind(mode: mode, tier: each) == .mode && !modeMasteryCountsItself(mode: mode, tier: each) {
            mark(modeMasteryKey(mode, each), requirement: modeMasteryRequirement(mode: mode, tier: each), done: !wasDone)
        }
        saveProgress()
        objectWillChange.send()
        checkCompletionistMilestone(mode: mode, weaponId: weaponId, before: before)
        Haptics.change(wasDone: wasDone, isDone: isModeMasteryComplete(mode: mode, tier: tier))
    }

    // Challenge Mastery, per weapon.

    private func masteryKey(_ mode: String, _ weaponId: Int, _ tier: Int) -> String {
        "mastery|\(mode)|\(weaponId)|\(tier)"
    }

    func masteryRequirement(mode: String, weaponId: Int, tier: Int) -> Requirement? {
        guard let config = masteryTierConfig(mode: mode, tier: tier) else { return nil }
        return requirement(weaponId: weaponId, own: config.byWeapon, byCategory: config.byCategory, fallback: config.requirement)
    }

    func weaponMasteryAmount(mode: String, weaponId: Int, tier: Int) -> Int {
        min(amounts[masteryKey(mode, weaponId, tier)] ?? 0,
            masteryRequirement(mode: mode, weaponId: weaponId, tier: tier)?.amount ?? .max)
    }

    func isWeaponMasteryComplete(mode: String, weaponId: Int, tier: Int) -> Bool {
        guard masteryKind(mode: mode, tier: tier) == .challenge else { return false }
        let key = masteryKey(mode, weaponId, tier)
        guard let requirement = masteryRequirement(mode: mode, weaponId: weaponId, tier: tier) else {
            return completed.contains(key)
        }
        return (amounts[key] ?? 0) >= requirement.amount
    }

    func masteryGate(mode: String, tier: Int) -> CompletionistGate {
        masteryTierConfig(mode: mode, tier: tier)?.unlock.flatMap(CompletionistGate.init(rawValue:))
            ?? (tier == 1 ? .mode : .weapon)
    }

    /// Tier 1 builds on the last Completionist camo on the weapon, later
    /// tiers on the tier before (on the weapon when that one is per weapon).
    private func hasMasteryPrerequisite(mode: String, weaponId: Int, tier: Int) -> Bool {
        tier == 1
            ? hasLastCompletionist(mode: mode, weaponId: weaponId)
            : hasTierBefore(mode: mode, weaponId: weaponId, tier: tier)
    }

    /// Weapons with what this tier builds on, out of the launch roster
    /// ("mode" gate) or the class's launch count (pass its category).
    func masteryGateProgress(mode: String, tier: Int, category: WeaponCategory? = nil) -> (done: Int, total: Int) {
        let weapons = category?.weapons ?? weapons(mode: mode)
        let needed = masteryTierConfig(mode: mode, tier: tier)?.needed
        let total = category.map {
            gateTotal(needed: needed, available: $0.weapons.count, launch: $0.weapons.filter { $0.weaponId < baseWeaponCount }.count)
        } ?? gateTotal(needed: needed, available: weaponCount(mode: mode), launch: launchRoster(mode: mode))
        let done = weapons.filter { hasMasteryPrerequisite(mode: mode, weaponId: $0.weaponId, tier: tier) }.count
        return (min(done, total), total)
    }

    func isWeaponMasteryAvailable(mode: String, weaponId: Int, tier: Int) -> Bool {
        guard masteryKind(mode: mode, tier: tier) == .challenge else { return false }
        if quickTick || isWeaponMasteryComplete(mode: mode, weaponId: weaponId, tier: tier) { return true }
        guard hasMasteryPrerequisite(mode: mode, weaponId: weaponId, tier: tier) else { return false }
        switch masteryGate(mode: mode, tier: tier) {
        case .weapon:
            return true
        case .category:
            guard let category = category(containingWeaponId: weaponId) else { return true }
            let progress = masteryGateProgress(mode: mode, tier: tier, category: category)
            return progress.done >= progress.total
        case .mode:
            let progress = masteryGateProgress(mode: mode, tier: tier)
            return progress.done >= progress.total
        }
    }

    func setWeaponMasteryAmount(mode: String, weaponId: Int, tier: Int, amount newAmount: Int) {
        let before = completionistSnapshot(mode: mode, weaponId: weaponId)
        let wasDone = isWeaponMasteryComplete(mode: mode, weaponId: weaponId, tier: tier)
        let cap = masteryRequirement(mode: mode, weaponId: weaponId, tier: tier)?.amount ?? 1
        amounts[masteryKey(mode, weaponId, tier)] = max(0, min(newAmount, cap))
        saveProgress()
        objectWillChange.send()
        checkCompletionistMilestone(mode: mode, weaponId: weaponId, before: before)
        Haptics.change(wasDone: wasDone, isDone: isWeaponMasteryComplete(mode: mode, weaponId: weaponId, tier: tier))
    }

    func toggleWeaponMastery(mode: String, weaponId: Int, tier: Int) {
        let before = completionistSnapshot(mode: mode, weaponId: weaponId)
        let wasDone = isWeaponMasteryComplete(mode: mode, weaponId: weaponId, tier: tier)
        // Quick tick: the camo list and every Completionist camo come with it
        if quickTick, !wasDone {
            completeCamoList(mode: mode, weaponId: weaponId)
            for step in 0..<stepCount(mode: mode) {
                mark(completionistKey(mode, weaponId, step),
                     requirement: completionistRequirement(mode: mode, weaponId: weaponId, step: step), done: true)
            }
        }
        for each in run(tier - 1, through: 3, done: !wasDone).map({ $0 + 1 })
        where masteryKind(mode: mode, tier: each) == .challenge {
            mark(masteryKey(mode, weaponId, each),
                 requirement: masteryRequirement(mode: mode, weaponId: weaponId, tier: each), done: !wasDone)
        }
        saveProgress()
        objectWillChange.send()
        checkCompletionistMilestone(mode: mode, weaponId: weaponId, before: before)
        Haptics.change(wasDone: wasDone, isDone: isWeaponMasteryComplete(mode: mode, weaponId: weaponId, tier: tier))
    }

    /// The last thing on every weapon that currently exists (DLC included):
    /// the "100%+" flex milestone past the third Mastery tier.
    func fullRosterFinalProgress(mode: String) -> (done: Int, total: Int) {
        if masteryKind(mode: mode, tier: 3) == .challenge {
            let done = weapons(mode: mode).filter { isWeaponMasteryComplete(mode: mode, weaponId: $0.weaponId, tier: 3) }.count
            return (done, weaponCount(mode: mode))
        }
        return (lastCompletionistCount(mode: mode), weaponCount(mode: mode))
    }

    func is100PlusAchieved(mode: String) -> Bool {
        let progress = fullRosterFinalProgress(mode: mode)
        return progress.total > 0 && progress.done >= progress.total
    }

    /// What a Completionist change can newly unlock, taken before it.
    struct CompletionistSnapshot {
        let steps: [Bool]
        /// This weapon's challenge Mastery tiers.
        let weaponMastery: [Bool]
        let finalCamoCount: Int
        let mastery: [Bool]
        let is100Plus: Bool
        /// Every mode's Mastery (MW4's Flashpoint)
        var globalMastery = false
    }

    func completionistSnapshot(mode: String, weaponId: Int) -> CompletionistSnapshot {
        CompletionistSnapshot(
            steps: (0..<Self.completionistStepCount).map { isCompletionistComplete(mode: mode, weaponId: weaponId, step: $0) },
            weaponMastery: (1...3).map { isWeaponMasteryComplete(mode: mode, weaponId: weaponId, tier: $0) },
            finalCamoCount: finalCamoCount(mode: mode),
            mastery: (1...3).map { isMasteryAchieved(mode: mode, tier: $0) },
            is100Plus: is100PlusAchieved(mode: mode),
            globalMastery: isGlobalMasteryAchieved
        )
    }

    /// Overall camo completion across every weapon in every category, for this mode.
    func overallProgressFraction(mode: String) -> Double {
        let categories = categories(mode: mode)
        let leaves = categories.flatMap { $0.weapons.flatMap { camos(weaponId: $0.weaponId, mode: mode).flatMap(leafItems) } }
        guard !leaves.isEmpty else { return 0 }
        let done = categories.reduce(0) { partial, category in
            partial + category.weapons.reduce(0) { partial, weaponId in
                partial + camos(weaponId: weaponId.weaponId, mode: mode).flatMap(leafItems)
                    .filter { isCamoComplete(mode: mode, weaponId: weaponId.weaponId, camo: $0) }.count
            }
        }
        return Double(done) / Double(leaves.count)
    }

    /// How far along the mode's whole track is, toward its last Mastery
    /// camo: the camo lists, each Completionist camo and each Mastery tier
    /// (see `fullTrackFraction`). Computed fresh from the current catalog
    /// every call, so new weapons count the moment a content update adds
    /// them.
    func trueCompletionFraction(mode: String) -> Double {
        fullTrackFraction(of: weapons(mode: mode), mode: mode, modeMastery: true)
    }

    /// The same full-track measure for one weapon class, for the Stats
    /// breakdown: its camo lists, its Completionist camos and any Mastery
    /// earned weapon by weapon (a mode-wide Mastery tier isn't the class's).
    func categoryTrueCompletionFraction(_ category: WeaponCategory, mode: String) -> Double {
        fullTrackFraction(of: category.weapons, mode: mode, modeMastery: false)
    }

    /// How many weapons in this mode have this Completionist step, or the
    /// final camo for `step == completionistStepCount`.
    func completionistCount(mode: String, step: Int) -> Int {
        guard step < Self.completionistStepCount else { return finalCamoCount(mode: mode) }
        return weapons(mode: mode).filter { isCompletionistComplete(mode: mode, weaponId: $0.weaponId, step: step) }.count
    }

    /// Each stage of the track counts the same: the camo lists (camos done
    /// of every camo), each Completionist camo and the final camo (weapons
    /// that have it), and each Mastery tier (weapons that have it, or the
    /// mode's progress toward it). Counted camo by camo instead, the lists,
    /// most of the camos, carried the figure: every Gold read 84% with
    /// Divergence and Mastery not started.
    private func fullTrackFraction(of weapons: [WeaponEntry], mode: String, modeMastery: Bool) -> Double {
        guard !weapons.isEmpty else { return 0 }
        let count = Double(weapons.count)
        func share(_ has: (Int) -> Bool) -> Double { Double(weapons.filter { has($0.weaponId) }.count) / count }
        var stages: [Double] = []

        var done = 0
        var total = 0
        for weapon in weapons {
            let leaves = camos(weaponId: weapon.weaponId, mode: mode).flatMap(leafItems)
            total += leaves.count
            done += leaves.filter { isCamoComplete(mode: mode, weaponId: weapon.weaponId, camo: $0) }.count
        }
        if total > 0 { stages.append(Double(done) / Double(total)) }

        for step in 0..<stepCount(mode: mode) {
            stages.append(share { isCompletionistComplete(mode: mode, weaponId: $0, step: step) })
        }
        if finalEnabled(mode: mode) {
            stages.append(share { hasFinalCamo(mode: mode, weaponId: $0) })
        }
        if game.hasMastery != false {
            for tier in 1...3 {
                if masteryKind(mode: mode, tier: tier) == .challenge {
                    stages.append(share { isWeaponMasteryComplete(mode: mode, weaponId: $0, tier: tier) })
                } else if modeMastery {
                    let progress = masteryProgress(mode: mode, tier: tier)
                    stages.append(isMasteryAchieved(mode: mode, tier: tier) ? 1
                                  : progress.total > 0 ? min(Double(progress.done) / Double(progress.total), 1) : 0)
                }
            }
        }
        guard !stages.isEmpty else { return 0 }
        return stages.reduce(0, +) / Double(stages.count)
    }

    // MARK: - Pinned weapon (quick-access card at the top of each mode tab)

    /// The pins that show: all of them with Premium, else the newest.
    var visiblePinnedWeaponIds: [Int] {
        Array(pinnedWeaponIds.prefix(Premium.shared.isPremium ? Self.maxPremiumPins : 1))
    }

    func isPinned(weaponId: Int) -> Bool { visiblePinnedWeaponIds.contains(weaponId) }

    /// Pins a weapon as the newest. Free players have one pin, so it
    /// replaces the last; Premium keeps up to five, dropping the oldest.
    func pin(weaponId: Int) {
        var ids = pinnedWeaponIds.filter { $0 != weaponId }
        ids.insert(weaponId, at: 0)
        savePins(Array(ids.prefix(Premium.shared.isPremium ? Self.maxPremiumPins : 1)))
        Haptics.light()
    }

    func unpin(weaponId: Int) {
        savePins(pinnedWeaponIds.filter { $0 != weaponId })
        Haptics.undone()
    }

    private func savePins(_ ids: [Int]) {
        pinnedWeaponIds = ids
        defaults.set(ids, forKey: pinnedWeaponsKey)
        // Kept for anything still reading the single pin
        if let first = ids.first { defaults.set(first, forKey: pinnedWeaponKey) } else { defaults.removeObject(forKey: pinnedWeaponKey) }
        refreshWidgets()
    }

    func weapon(id: Int) -> WeaponEntry? {
        catalog?.categories.flatMap(\.weapons).first { $0.weaponId == id }
    }

    func category(containingWeaponId weaponId: Int) -> WeaponCategory? {
        catalog?.categories.first { $0.weapons.contains { $0.weaponId == weaponId } }
    }

    func camoProgressFraction(weaponId: Int, mode: String) -> Double {
        let leaves = camos(weaponId: weaponId, mode: mode).flatMap(leafItems)
        guard !leaves.isEmpty else { return 0 }
        let done = leaves.filter { isCamoComplete(mode: mode, weaponId: weaponId, camo: $0) }.count
        return Double(done) / Double(leaves.count)
    }

    /// Raw "x/y camos done" for a weapon — the count `camoProgressFraction`
    /// only expresses as a fraction. Used on rows scoped outside any one
    /// category (search results, the pinned weapon), where "how far along
    /// is this weapon" is more useful at a glance than which category it's in.
    func camoCounts(weaponId: Int, mode: String) -> (done: Int, total: Int) {
        let leaves = camos(weaponId: weaponId, mode: mode).flatMap(leafItems)
        let done = leaves.filter { isCamoComplete(mode: mode, weaponId: weaponId, camo: $0) }.count
        return (done, leaves.count)
    }

    func weaponCategoryProgressFraction(_ category: WeaponCategory, mode: String) -> Double {
        let leaves = category.weapons.flatMap { camos(weaponId: $0.weaponId, mode: mode).flatMap(leafItems) }
        guard !leaves.isEmpty else { return 0 }
        let weaponIds = category.weapons.map(\.weaponId)
        let done = weaponIds.reduce(0) { partial, weaponId in
            partial + camos(weaponId: weaponId, mode: mode).flatMap(leafItems)
                .filter { isCamoComplete(mode: mode, weaponId: weaponId, camo: $0) }.count
        }
        return Double(done) / Double(leaves.count)
    }

    // MARK: - Objectives (mode-exclusive, non-weapon — DMZ extraction goals etc.)

    /// Capped at the current requirement on read — see `camoAmount`.
    func objectiveAmount(mode: String, categoryId: Int, item: ChallengeItem) -> Int {
        min(amounts[objectiveKey(mode, categoryId, item.itemId)] ?? 0, item.requirement?.amount ?? .max)
    }

    func isObjectiveComplete(mode: String, categoryId: Int, item: ChallengeItem) -> Bool {
        let k = objectiveKey(mode, categoryId, item.itemId)
        guard let req = item.requirement else { return completed.contains(k) }
        return (amounts[k] ?? 0) >= req.amount
    }

    func setObjectiveAmount(mode: String, categoryId: Int, item: ChallengeItem, amount newAmount: Int) {
        let req = item.requirement?.amount ?? 1
        amounts[objectiveKey(mode, categoryId, item.itemId)] = max(0, min(newAmount, req))
        saveProgress()
        objectWillChange.send()
    }

    func toggleObjective(mode: String, categoryId: Int, item: ChallengeItem) {
        let k = objectiveKey(mode, categoryId, item.itemId)
        if let req = item.requirement {
            let done = (amounts[k] ?? 0) >= req.amount
            amounts[k] = done ? 0 : req.amount
        } else if completed.contains(k) {
            completed.remove(k)
        } else {
            completed.insert(k)
        }
        saveProgress()
        objectWillChange.send()
    }

    func objectiveProgressFraction(of item: ChallengeItem, mode: String, categoryId: Int) -> Double {
        fraction(of: leafItems(item), mode: mode, categoryId: categoryId)
    }

    func objectiveProgressFraction(of category: Category, mode: String) -> Double {
        fraction(of: category.items.flatMap(leafItems), mode: mode, categoryId: category.categoryId)
    }

    private func fraction(of leaves: [ChallengeItem], mode: String, categoryId: Int) -> Double {
        guard !leaves.isEmpty else { return 0 }
        let done = leaves.filter { isObjectiveComplete(mode: mode, categoryId: categoryId, item: $0) }.count
        return Double(done) / Double(leaves.count)
    }

    func leafItems(_ item: ChallengeItem) -> [ChallengeItem] {
        item.isLeaf ? [item] : item.children.flatMap(leafItems)
    }

    // MARK: - Persistence

    private func prestigeCamoKey(_ weaponId: Int, _ index: Int) -> String {
        "prestigecamo|\(weaponId)|\(index)"
    }

    private func camoKey(_ mode: String, _ weaponId: Int, _ camoId: Int) -> String {
        "camo|\(trackMode(mode))|\(weaponId)|\(camoId)"
    }

    private func objectiveKey(_ mode: String, _ categoryId: Int, _ itemId: Int) -> String {
        let shared = modes[mode]?.objectives.first { $0.categoryId == categoryId }?.shared == true
        return "obj|\(shared ? "shared" : mode)|\(categoryId)|\(itemId)"
    }

    /// Reads the saved progress; false when there is a save and it can't
    /// be read, in which case `fallback` (sync's copy of the last save's
    /// entries) stands in for it.
    private func loadProgress(fallback: [String: Int]?) -> Bool {
        #if DEBUG
        // A save copied onto a device (`devicectl device copy to` into
        // Documents/mw4_seed.json) replaces the stored one once, then goes.
        if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            let seed = docs.appendingPathComponent("mw4_seed.json")
            if let data = try? Data(contentsOf: seed) {
                defaults.set(data, forKey: storeKey)
                try? FileManager.default.removeItem(at: seed)
            }
        }
        #endif
        // Nothing saved yet is a clean start
        guard let data = defaults.data(forKey: storeKey) else { return true }
        guard let store = try? JSONDecoder().decode(ProgressStore.self, from: data) else {
            // Corrupt, or written by a build whose format this one can't
            // read. Starting empty would show zero progress, and the next
            // tick would sync every missing entry as deleted to every
            // device. Keep it aside instead, and pick up from the copy sync
            // keeps of the last save.
            keepUnreadableSave(data)
            if let fallback { restore(from: fallback) }
            return false
        }
        weaponLevels = store.weaponLevels
        weaponPrestige = store.weaponPrestige ?? [:]
        amounts = store.amounts
        completed = Set(store.completed)
        return true
    }

    /// The save as it was, under `<key>_unreadable`, with a timestamped
    /// copy beside it (`<key>_unreadable_20261103-142501`) so a later
    /// failure never replaces the first. A build that can read it can
    /// bring it back; nothing here ever deletes them.
    private func keepUnreadableSave(_ data: Data) {
        let key = "\(storeKey)_unreadable"
        guard defaults.data(forKey: key) != data else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        defaults.set(data, forKey: key)
        defaults.set(data, forKey: "\(key)_\(formatter.string(from: Date()))")
    }

    private func saveProgress() {
        writeProgress()
        cloud?.recordLocal(syncValues())
        scheduleFirstEarned()
    }

    /// Noting first-earned dates reads every camo of every weapon in every
    /// mode: tens of milliseconds, too long to do on each tap. It runs once
    /// the taps stop instead (and when the app leaves the screen), and
    /// redraws so the new "earned" dates show.
    private var firstEarnedPass: Task<Void, Never>?

    private func scheduleFirstEarned() {
        firstEarnedPass?.cancel()
        firstEarnedPass = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.flushFirstEarned()
        }
    }

    /// Notes any first-earned dates still waiting from the last taps.
    func flushFirstEarned() {
        guard firstEarnedPass != nil else { return }
        if recordFirstEarned() { objectWillChange.send() }
    }

    private func writeProgress() {
        let store = ProgressStore(weaponLevels: weaponLevels, weaponPrestige: weaponPrestige, amounts: amounts, completed: Array(completed))
        if let data = try? JSONEncoder().encode(store) {
            defaults.set(data, forKey: storeKey)
        }
        refreshWidgets()
    }

    /// DEBUG: a `Documents/mw4_wipe` file clears all progress once. Saved
    /// as a change, so iCloud carries the deletions to every other device
    /// instead of their old copies coming back.
    private func wipeIfAsked() {
        #if DEBUG
        let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("mw4_wipe")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try? FileManager.default.removeItem(at: file)
        objectWillChange.send()
        weaponLevels = [:]
        weaponPrestige = [:]
        amounts = [:]
        completed = []
        saveProgress()
        #endif
    }

    // MARK: - iCloud sync

    /// Progress as flat entries for `CloudSync`: weapon levels, Prestige,
    /// challenge counts and ticks.
    private func syncValues() -> [String: Int] {
        var values: [String: Int] = [:]
        for (id, level) in weaponLevels { values["l|\(id)"] = level }
        for (id, stage) in weaponPrestige { values["p|\(id)"] = stage }
        for (key, amount) in amounts { values["a|\(key)"] = amount }
        for key in completed { values["d|\(key)"] = 1 }
        return values
    }

    /// The player chose to sync with the iCloud account the device is now
    /// signed in to; every game's sync and the DMZ guide's follow.
    func useCurrentICloudAccount() {
        if let cloud { cloud.useCurrentAccount() } else { CloudSync.syncAll() }
    }

    /// Progress moved from the web tracker (`ProgressTransfer`), merged in
    /// keeping the higher of everything; whether it added anything.
    func importFromWeb(_ values: [String: Int]) -> Bool {
        let local = syncValues()
        let merged = ProgressTransfer.merged(local, values)
        guard merged != local else { return false }
        objectWillChange.send()
        restore(from: merged)
        saveProgress()
        return true
    }

    /// Another device changed something: take the merged progress.
    private func applySynced(_ values: [String: Int]) {
        objectWillChange.send()
        restore(from: values)
        writeProgress()
        recordFirstEarned(remote: true)
    }

    /// Progress from `syncValues`' flat entries.
    private func restore(from values: [String: Int]) {
        var levels: [Int: Int] = [:], prestige: [Int: Int] = [:], counts: [String: Int] = [:], done: Set<String> = []
        for (key, value) in values {
            let kind = key.prefix(2), rest = String(key.dropFirst(2))
            switch kind {
            case "l|": if let id = Int(rest) { levels[id] = value }
            case "p|": if let id = Int(rest) { prestige[id] = value }
            case "a|": counts[rest] = value
            case "d|": done.insert(rest)
            default: break
            }
        }
        weaponLevels = levels
        weaponPrestige = prestige
        amounts = counts
        completed = done
    }
}

/// When something was unlocked, and how sure that is: seen happen,
/// estimated from when its save last changed, or only that it was done by
/// then (a bulk re-save).
struct UnlockDate: Equatable {
    enum Kind { case exact, estimate, onOrBefore }
    let date: Date
    let kind: Kind
}

struct UnlockDuration: Equatable {
    let seconds: TimeInterval
    let estimate: Bool
}

private struct ProgressStore: Codable {
    var weaponLevels: [Int: Int]
    /// Optional so a save from before Weapon Prestige existed still decodes.
    var weaponPrestige: [Int: Int]?
    var amounts: [String: Int]
    var completed: [String]
}

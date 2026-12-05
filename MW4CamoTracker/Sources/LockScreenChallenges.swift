import ActivityKit
import Combine
import SwiftUI

/// Challenges on the Lock Screen: a Live Activity for the pinned weapon (or
/// the last one opened) with the challenge it's on and the next ones. A
/// Premium feature, off until switched on in Customise (and taken down if
/// Premium lapses). Everything happens on the phone: the app
/// starts it, updates it a moment after each change to progress (the same
/// moment the widgets refresh), and starts a fresh one when the app comes
/// back after iOS has ended the old one (it allows 8 hours).
@MainActor
final class LockScreenChallenges: ObservableObject {
    static let shared = LockScreenChallenges()

    /// What it follows.
    enum Source: String, CaseIterable, Identifiable {
        /// The pins in turn (the newest first), then on through that class.
        case pinned
        /// The last weapon opened, then on through its class.
        case lastViewed
        /// Whichever weapon is nearest its next camo.
        case closest
        /// Through a class in the app's order, from the pin (or the last opened).
        case byClass
        /// No weapon: the mode's Mastery camos.
        case mastery
        var id: String { rawValue }
        var title: String { "ct.live.source.\(rawValue)".localized() }
    }

    /// When a weapon reaches the goal: a "done" card first, or straight on.
    enum Switching: String, CaseIterable, Identifiable {
        case card, immediately
        var id: String { rawValue }
        var title: String { "ct.live.switch.\(rawValue)".localized() }
    }

    /// Where the mode's Mastery camo shows beside a weapon.
    enum MasteryPlace: String, CaseIterable, Identifiable {
        /// Under the weapon's name, in place of its class.
        case header
        /// In the challenge rows the weapon leaves empty.
        case rows
        case off
        var id: String { rawValue }
        var title: String { "ct.live.mastery.\(rawValue)".localized() }
    }

    /// The goal per weapon: `camosGoal` for its own camos, else a
    /// Completionist step (0 Gold, 1 Platinum...); past the last step is everything.
    static let camosGoal = -1, everythingGoal = 99

    /// What the app hands over: the activity, what it shows, and (on a
    /// finished card) what Next moves to.
    typealias Built = (ChallengeActivity, ChallengeActivity.ContentState, ChallengeActivity.ContentState?)

    @Published var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: Keys.on)
            if isOn { refresh(immediately: true) } else { endAll() }
        }
    }
    @Published var source: Source { didSet { defaults.set(source.rawValue, forKey: Keys.source); settingsChanged() } }
    @Published var switching: Switching { didSet { defaults.set(switching.rawValue, forKey: Keys.switching); settingsChanged() } }
    @Published var goal: Int { didSet { defaults.set(goal, forKey: Keys.goal); settingsChanged() } }
    @Published var masteryPlace: MasteryPlace { didSet { defaults.set(masteryPlace.rawValue, forKey: Keys.mastery); settingsChanged() } }

    /// Builds what to show: set by the app once the tracker exists.
    var makeState: (() -> Built?)?

    private let defaults: UserDefaults
    private var pending: Task<Void, Never>?
    private var premiumWatch: AnyCancellable?

    private enum Keys {
        static let on = "ct_live_on", source = "ct_live_source", switching = "ct_live_switch"
        static let goal = "ct_live_goal", mastery = "ct_live_mastery"
        static func lastWeapon(_ game: String) -> String { "ct_last_weapon_\(game)" }
        static func lastMode(_ game: String) -> String { "ct_last_weapon_mode_\(game)" }
        static func shown(_ game: String) -> String { "ct_live_shown_\(game)" }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isOn = defaults.bool(forKey: Keys.on)
        source = defaults.string(forKey: Keys.source).flatMap(Source.init) ?? .pinned
        switching = defaults.string(forKey: Keys.switching).flatMap(Switching.init) ?? .card
        goal = defaults.object(forKey: Keys.goal) as? Int ?? Self.everythingGoal
        masteryPlace = defaults.string(forKey: Keys.mastery).flatMap(MasteryPlace.init) ?? .header
        // Premium bought, restored or lapsed: put it up or take it down
        premiumWatch = Premium.shared.$isPremium.dropFirst().removeDuplicates().sink { [weak self] _ in
            self?.refresh(immediately: true)
        }
    }

    /// A different setting: no card held over from the old one.
    private func settingsChanged() {
        ChallengeActions.finishedSeen = true
        refresh(immediately: true)
    }

    /// The app is open again: a finished card has been seen, so move on.
    func appOpened() {
        ChallengeActions.finishedSeen = true
    }

    // MARK: The weapon on show

    /// The last weapon shown with something left to do, for the finished
    /// card: once it reaches the goal, the card holds it until it's seen.
    func shown(game: String) -> (weaponId: Int, mode: String)? {
        guard let raw = defaults.string(forKey: Keys.shown(game)) else { return nil }
        let parts = raw.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let id = Int(parts[1]) else { return nil }
        return (id, parts[0])
    }

    func setShown(_ state: ChallengeActivity.ContentState, game: String) {
        defaults.set("\(state.mode)|\(state.weaponId)", forKey: Keys.shown(game))
    }

    /// Whether the phone allows Live Activities for the app (Settings > Camo Track).
    var allowed: Bool {
        guard #available(iOS 16.2, *) else { return false }
        return ActivityAuthorizationInfo().areActivitiesEnabled
    }

    // MARK: The last weapon opened

    func viewed(weaponId: Int, mode: String, game: String) {
        defaults.set(weaponId, forKey: Keys.lastWeapon(game))
        defaults.set(mode, forKey: Keys.lastMode(game))
        // Opening another weapon is a clear pick: no card holds it back
        if isOn, source == .lastViewed {
            ChallengeActions.finishedSeen = true
            refresh()
        }
    }

    /// The app switched modes: the last weapon opened is followed in the
    /// new one, so it and its Mastery go with the switch.
    func modeSwitched(to mode: String, game: String) {
        guard defaults.object(forKey: Keys.lastWeapon(game)) != nil, defaults.string(forKey: Keys.lastMode(game)) != mode else { return }
        defaults.set(mode, forKey: Keys.lastMode(game))
        refresh(immediately: true)
    }

    func lastViewed(game: String) -> (weaponId: Int, mode: String)? {
        guard let id = defaults.object(forKey: Keys.lastWeapon(game)) as? Int else { return nil }
        return (id, defaults.string(forKey: Keys.lastMode(game)) ?? "")
    }

    // MARK: Starting and updating

    /// Brings the activity in line with the app, after a short settle so a
    /// count stepped up several times is one update.
    func refresh(immediately: Bool = false) {
        guard isOn else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            if !immediately { try? await Task.sleep(nanoseconds: 800_000_000) }
            guard !Task.isCancelled else { return }
            await self?.sync()
        }
    }

    private func sync() async {
        guard #available(iOS 16.2, *), isOn, allowed else { return }
        guard Premium.shared.isPremium else {
            await Self.endEverything()
            return
        }
        guard let (attributes, built, next) = makeState?() else {
            // Nothing to follow (no pin, nothing opened yet): nothing on the Lock Screen
            await Self.endEverything()
            return
        }
        let state = await LiveImages.saved(built)
        // A finished card lines up what Next moves to, pictures and all
        var lined: ChallengeActivity.ContentState?
        if let next { lined = await LiveImages.saved(next) }
        guard !Task.isCancelled else { return }
        ChallengeActions.line(lined, game: attributes.game)
        if !state.finished && !state.isMastery {
            // On a weapon with things to do: the one a card would hold
            setShown(state, game: attributes.game)
            ChallengeActions.finishedSeen = false
        }
        // iOS only lets the app start one while it's open
        await Self.show(attributes, state, canStart: UIApplication.shared.applicationState == .active)
    }

    func endAll() {
        pending?.cancel()
        Task { await Self.endEverything() }
    }

    /// Updates the running one for this game (ending any others), or starts one.
    @available(iOS 16.2, *)
    private nonisolated static func show(_ attributes: ChallengeActivity, _ state: ChallengeActivity.ContentState, canStart: Bool) async {
        let running = Activity<ChallengeActivity>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
        if let current = running.first(where: { $0.attributes.game == attributes.game }) {
            for other in running where other.id != current.id { await other.end(nil, dismissalPolicy: .immediate) }
            if current.content.state != state {
                await current.update(ActivityContent(state: state, staleDate: nil))
            }
            return
        }
        for old in running { await old.end(nil, dismissalPolicy: .immediate) }
        guard canStart else { return }
        do {
            _ = try Activity.request(attributes: attributes, content: ActivityContent(state: state, staleDate: nil))
        } catch {
            print("LockScreenChallenges: couldn't start: \(error)")
        }
    }

    private nonisolated static func endEverything() async {
        guard #available(iOS 16.2, *) else { return }
        for activity in Activity<ChallengeActivity>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}

/// The pictures the Lock Screen shows, saved small into the App Group (the
/// widget extension can't download). Each address is saved once, under a
/// name made from it; files no state has used for a week are cleared out.
enum LiveImages {
    /// `state` with its picture addresses swapped for saved files' names
    /// (nil where a picture couldn't be fetched).
    static func saved(_ state: ChallengeActivity.ContentState) async -> ChallengeActivity.ContentState {
        var state = state
        state.weaponImage = await file(for: state.weaponImage, maxSide: state.isMastery ? 96 : 360)
        for index in state.challenges.indices {
            state.challenges[index].image = await file(for: state.challenges[index].image, maxSide: 96)
        }
        if var mastery = state.mastery {
            mastery.image = await file(for: mastery.image, maxSide: 96)
            state.mastery = mastery
        }
        tidy()
        return state
    }

    private static func file(for address: String?, maxSide: CGFloat) async -> String? {
        guard let address, let url = URL(string: address), let folder = ChallengeActivity.imagesFolder else { return nil }
        let name = String(format: "%08x", UInt32(truncatingIfNeeded: stableHash(address))) + "-\(Int(maxSide)).png"
        let path = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: path.path) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path.path)
            return name
        }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let image = UIImage(data: data) else { return nil }
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).pngData { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? small.write(to: path, options: .atomic)) != nil else { return nil }
        return name
    }

    /// FNV-1a: the same name for the same address on every launch (Swift's hashValue isn't).
    private static func stableHash(_ text: String) -> UInt64 {
        text.utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }

    private static func tidy() {
        guard let folder = ChallengeActivity.imagesFolder,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let weekAgo = Date().addingTimeInterval(-7 * 24 * 3600)
        for file in files {
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if date < weekAgo { try? FileManager.default.removeItem(at: file) }
        }
    }
}

extension TrackerViewModel {
    /// Why a Completionist camo is still locked on this weapon, as the
    /// weapon screen and the Lock Screen say it: this weapon's own step
    /// before first, then the class- or mode-wide gate.
    func completionistLockedReason(mode: AppMode, weaponId: Int, step: Int) -> String {
        let before = step == 0 ? nil : mode.completionist.steps[step - 1].name
        let ownDone = step == 0
            ? allCamosComplete(weaponId: weaponId, mode: mode.rawValue)
            : isCompletionistComplete(mode: mode.rawValue, weaponId: weaponId, step: step - 1)
        guard ownDone else {
            return before.map { String(format: "mw4.ui.completionist.locked_previous".localized(), $0) }
                ?? "mw4.ui.completionist.locked_camos".localized()
        }
        switch completionistGate(mode: mode.rawValue, step: step) {
        case .weapon:
            return "mw4.ui.locked".localized()
        case .category:
            guard let category = category(containingWeaponId: weaponId) else { return "mw4.ui.locked".localized() }
            let progress = completionistCategoryGateProgress(category, mode: mode.rawValue, step: step)
            let className = category.name.resolved()
            return before.map { String(format: "mw4.ui.completionist.locked_class".localized(), $0, progress.total, className, progress.done) }
                ?? String(format: "mw4.ui.completionist.locked_class_camos".localized(), className)
        case .mode:
            let progress = completionistModeGateProgress(mode: mode.rawValue, step: step)
            return String(format: "mw4.ui.completionist.locked_mode".localized(), before ?? "", progress.total, progress.done)
        }
    }

    /// Why a camo is still locked, if the app says why (Specials waiting for
    /// the Military camos, or a level gate).
    func camoLockedReason(mode: String, weaponId: Int, camo: ChallengeItem) -> String? {
        camo.group == "special" && specialsWaitForMilitary(mode: mode) && !allMilitaryComplete(mode: mode, weaponId: weaponId)
            ? "mw4.ui.special_locked".localized()
            : camo.unlockLevel.map { levelGateText($0, weaponId: weaponId, kind: "locked") }
    }

    /// The Lock Screen's Done button: marks that challenge done here, as a
    /// tap in the app would (milestones and all). False when it's for another
    /// game, so it waits for that one.
    func completeFromLockScreen(_ request: ChallengeActions.Request) -> Bool {
        guard catalog != nil, request.game == game.id else { return false }
        let id = request.weaponId, mode = request.mode
        if request.key.hasPrefix("camo:"), let itemId = Int(request.key.dropFirst(5)),
           let camo = camos(weaponId: id, mode: mode).flatMap(leafItems).first(where: { $0.itemId == itemId }) {
            guard !isCamoComplete(mode: mode, weaponId: id, camo: camo) else { return true }
            if let requirement = camo.requirement {
                setCamoAmount(mode: mode, weaponId: id, camo: camo, amount: requirement.amount)
            } else {
                toggleCamo(mode: mode, weaponId: id, camo: camo)
            }
        } else if request.key.hasPrefix("mastery:"), let tier = Int(request.key.dropFirst(8)) {
            guard !isModeMasteryComplete(mode: mode, tier: tier) else { return true }
            if let requirement = modeMasteryRequirement(mode: mode, tier: tier) {
                setModeMasteryAmount(mode: mode, tier: tier, weaponId: max(id, 0), amount: requirement.amount)
            } else {
                toggleModeMastery(mode: mode, tier: tier, weaponId: max(id, 0))
            }
        } else if request.key.hasPrefix("comp:"), let step = Int(request.key.dropFirst(5)) {
            guard !isCompletionistComplete(mode: mode, weaponId: id, step: step) else { return true }
            if let requirement = completionistRequirement(mode: mode, weaponId: id, step: step) {
                setCompletionistAmount(mode: mode, weaponId: id, step: step, amount: requirement.amount)
            } else {
                toggleCompletionist(mode: mode, weaponId: id, step: step)
            }
        }
        refreshWidgets()
        LockScreenChallenges.shared.refresh(immediately: true)
        return true
    }

    /// Done taps saved while the app was closed, applied now.
    func applyPendingLockScreenTaps() {
        let done = ChallengeActions.pending.filter(completeFromLockScreen)
        if !done.isEmpty { ChallengeActions.clear(done) }
    }

    /// What the Lock Screen shows for the player's settings: the weapon the
    /// source picks (skipping ones at the goal), a finished card holding
    /// the last one shown until it's seen, or the mode's Mastery camos.
    /// Nil when there's nothing to follow, or before the catalog has loaded.
    func lockScreenChallenges(_ live: LockScreenChallenges = .shared) -> LockScreenChallenges.Built? {
        guard catalog != nil else { return nil }
        let defaults = UserDefaults.standard
        let start = AppMode.start(defaults.string(forKey: AppMode.startKey) ?? "", played: defaults.string(forKey: AppMode.playedKey) ?? "")
        let last = live.lastViewed(game: game.id).flatMap { pick in
            AppMode(rawValue: pick.mode).flatMap { visibleModes.contains($0) ? $0 : nil }.map { (pick.weaponId, $0) }
        }
        let attributes = ChallengeActivity(game: game.id, gameName: game.shortName, font: Palette.font,
                                           fontScale: Double(Palette.fontScale), fontRegular: Palette.fontIsRegular,
                                           backgroundHex: Palette.background.hexString)

        if live.source == .mastery {
            guard game.hasMastery != false else { return nil }
            // The mode the app is on: switching modes switches the Mastery
            return (attributes, lockScreenMasteryState(mode: start), nil)
        }

        let pins = visiblePinnedWeaponIds.filter { weapon(id: $0) != nil }.map { ($0, start) }
        let anchor = pins.first ?? last
        let pick: (Int, AppMode)?
        switch live.source {
        case .pinned:
            pick = pins.first { !lockGoalReached($0.0, $0.1, goal: live.goal) }
                ?? pins.last.flatMap { nextInClass(from: $0.0, mode: $0.1, goal: live.goal) }
                ?? (pins.isEmpty ? last.flatMap { reachedOr($0, goal: live.goal) } : nil)
        case .lastViewed:
            pick = (last ?? pins.first).flatMap { reachedOr($0, goal: live.goal) }
        case .closest:
            let mode = anchor?.1 ?? start
            pick = closestFirst(weapons(mode: mode.rawValue), mode: mode.rawValue)
                .first { !lockGoalReached($0.weaponId, mode, goal: live.goal) }
                .map { ($0.weaponId, mode) }
        case .byClass:
            let from = anchor ?? weapons(mode: start.rawValue).first.map { ($0.weaponId, start) }
            pick = from.flatMap { nextInClass(from: $0.0, mode: $0.1, goal: live.goal, includingSelf: true) }
        case .mastery:
            pick = nil
        }
        // Everything at the goal: the weapon it was on, with nothing left
        let showing = pick ?? anchor
        let mastery = live.masteryPlace

        // The last one shown reached the goal: its card first, Next lined up
        if live.switching == .card, !ChallengeActions.finishedSeen,
           let held = live.shown(game: game.id), let heldMode = AppMode(rawValue: held.mode),
           weapon(id: held.weaponId) != nil, held.weaponId != showing?.0 || heldMode != showing?.1,
           lockGoalReached(held.weaponId, heldMode, goal: live.goal) {
            var card = lockScreenWeaponState(held.weaponId, mode: heldMode, goal: live.goal, mastery: mastery)
            let next = showing.map { lockScreenWeaponState($0.0, mode: $0.1, goal: live.goal, mastery: mastery) }
            card.finished = true
            card.finishedLabel = lockGoalLabel(heldMode, goal: live.goal)
            card.nextName = next?.weaponName ?? ""
            return (attributes, card, next)
        }
        guard let showing else { return nil }
        return (attributes, lockScreenWeaponState(showing.0, mode: showing.1, goal: live.goal, mastery: mastery), nil)
    }

    /// The goal's Completionist step in `mode`, or nil for the weapon's own camos.
    func lockGoalStep(_ mode: AppMode, goal: Int) -> Int? {
        let steps = mode.completionistCamos.count
        guard goal >= 0, steps > 0 else { return nil }
        return min(goal, steps - 1)
    }

    func lockGoalReached(_ weaponId: Int, _ mode: AppMode, goal: Int) -> Bool {
        guard let step = lockGoalStep(mode, goal: goal) else { return allCamosComplete(weaponId: weaponId, mode: mode.rawValue) }
        return overlayCompletionistDone(mode.rawValue, weaponId: weaponId, step: step)
    }

    /// "Gold earned", "Every camo earned".
    private func lockGoalLabel(_ mode: AppMode, goal: Int) -> String {
        guard let step = lockGoalStep(mode, goal: goal) else { return "ct.live.finished.camos".localized() }
        return String(format: "ct.live.finished.camo".localized(), mode.completionistCamos[step].name)
    }

    /// The weapon itself while it's short of the goal, else the next in its class.
    private func reachedOr(_ pick: (Int, AppMode), goal: Int) -> (Int, AppMode)? {
        lockGoalReached(pick.0, pick.1, goal: goal) ? nextInClass(from: pick.0, mode: pick.1, goal: goal) : pick
    }

    /// The next weapon short of the goal after this one: on through its
    /// class in the app's order, then the classes after it, coming round.
    func nextInClass(from weaponId: Int, mode: AppMode, goal: Int, includingSelf: Bool = false) -> (Int, AppMode)? {
        let all = categories(mode: mode.rawValue).flatMap(\.weapons).map(\.weaponId)
        guard let index = all.firstIndex(of: weaponId) else {
            return all.first { !lockGoalReached($0, mode, goal: goal) }.map { ($0, mode) }
        }
        let order = Array(all[index...]) + Array(all[..<index])
        return order.dropFirst(includingSelf ? 0 : 1).first { !lockGoalReached($0, mode, goal: goal) }.map { ($0, mode) }
    }

    /// One weapon: the camos and Completionist camos it has left, up to
    /// the goal (three rows), with the mode's Mastery where the player wants it.
    func lockScreenWeaponState(_ weaponId: Int, mode: AppMode, goal: Int,
                               mastery: LockScreenChallenges.MasteryPlace) -> ChallengeActivity.ContentState {
        let raw = mode.rawValue
        let counts = camoCounts(weaponId: weaponId, mode: raw)
        let goalStep = lockGoalStep(mode, goal: goal)

        var challenges: [ChallengeActivity.ContentState.Challenge] = []
        for camo in camos(weaponId: weaponId, mode: raw).flatMap(leafItems)
        where !isCamoComplete(mode: raw, weaponId: weaponId, camo: camo) {
            // Locked: shown with why, and no Done
            if !isCamoAvailable(mode: raw, weaponId: weaponId, camo: camo) {
                challenges.append(.init(name: camo.name.resolved(),
                                        detail: camoLockedReason(mode: raw, weaponId: weaponId, camo: camo) ?? "mw4.ui.locked".localized(),
                                        done: 0, total: 1, image: camo.imageURL, locked: true))
            } else if let requirement = camo.requirement {
                let wording = requirement.byMode?.first { $0.mode == raw }?.description.resolved()
                challenges.append(.init(name: camo.name.resolved(), detail: wording ?? requirement.description.resolved(),
                                        done: min(camoAmount(mode: raw, weaponId: weaponId, camo: camo), requirement.amount),
                                        total: max(requirement.amount, 1), image: camo.imageURL, key: "camo:\(camo.itemId)"))
            } else if let level = militaryLevel(mode: raw, weaponId: weaponId, camo: camo) {
                // Counted the way its wording reads: weapon unlocks, or the level
                let unlocks = countsUnlocks(weaponId: weaponId)
                let total = unlocks ? Self.unlocks(forLevel: level) : level
                let now = unlocks ? Self.unlocks(forLevel: self.level(for: weaponId)) : self.level(for: weaponId)
                challenges.append(.init(name: camo.name.resolved(), detail: levelGateText(level, weaponId: weaponId, kind: "reach"),
                                        done: min(now, total), total: max(total, 1), image: camo.imageURL,
                                        key: "camo:\(camo.itemId)"))
            } else {
                challenges.append(.init(name: camo.name.resolved(), detail: "", done: 0, total: 1, image: camo.imageURL, key: "camo:\(camo.itemId)"))
            }
            if challenges.count == 3 { break }
        }
        // Past its camos: the Completionist camos still to earn on it, up to the goal
        if challenges.count < 3, let goalStep {
            for step in 0...goalStep where !overlayCompletionistDone(raw, weaponId: weaponId, step: step) {
                let name = mode.completionistCamos[step].name
                let image = mode.completionistCamos[step].imageURL
                // The final camo (Divergence) comes by itself once the mode
                // has enough Harmonic Breaks: shown with that count, no Done
                if step >= Self.completionistStepCount {
                    let needed = harmonicBreaksNeeded(mode: raw)
                    let lastStep = mode.completionistCamos[Self.completionistStepCount - 1].name
                    challenges.append(.init(name: name, detail: String(format: "ct.lock.needs".localized(), needed, lastStep),
                                            done: min(harmonicBreakCount(mode: raw), needed), total: max(needed, 1), image: image, locked: true))
                    if challenges.count == 3 { break }
                    continue
                }
                if !isCompletionistAvailable(mode: raw, weaponId: weaponId, step: step) {
                    challenges.append(.init(name: name, detail: completionistLockedReason(mode: mode, weaponId: weaponId, step: step),
                                            done: 0, total: 1, image: image, locked: true))
                } else if let requirement = completionistRequirement(mode: raw, weaponId: weaponId, step: step) {
                    challenges.append(.init(name: name, detail: requirement.description.resolved(),
                                            done: min(completionistAmount(mode: raw, weaponId: weaponId, step: step), requirement.amount),
                                            total: max(requirement.amount, 1), image: image, key: "comp:\(step)"))
                } else {
                    challenges.append(.init(name: name, detail: "", done: 0, total: 1, image: image, key: "comp:\(step)"))
                }
                if challenges.count == 3 { break }
            }
        }
        let masteryRows = mastery == .off || game.hasMastery == false ? [] : lockScreenMasteryRows(mode: mode)
        if mastery == .rows, challenges.count < 3 {
            challenges += masteryRows.prefix(3 - challenges.count)
        }

        var state = ChallengeActivity.ContentState(
            weaponId: weaponId, weaponName: weapon(id: weaponId)?.name.resolved() ?? "",
            category: category(containingWeaponId: weaponId)?.name.resolved() ?? "",
            modeName: mode.displayName, mode: raw, accentHex: mode.accent.hexString,
            camosDone: counts.done, camosTotal: counts.total, weaponImage: weapon(id: weaponId)?.imageURL, challenges: challenges,
            link: WidgetSnapshot.link(mode: raw, weaponId: weaponId, game: game.id).absoluteString)
        if mastery == .header { state.mastery = masteryRows.first }
        return state
    }

    /// The mode's Mastery camos still to earn, in order (then the game's
    /// capstone, Flashpoint, once all three are in): the counts the game
    /// keeps, a Done for the ones the player counts, locked until open.
    func lockScreenMasteryRows(mode: AppMode) -> [ChallengeActivity.ContentState.Challenge] {
        let raw = mode.rawValue
        let tiers = mode.masteryCamos
        var rows: [ChallengeActivity.ContentState.Challenge] = []
        for (index, camo) in [tiers.tier1, tiers.tier2, tiers.tier3].enumerated() {
            let tier = index + 1
            guard !isMasteryAchieved(mode: raw, tier: tier) else { continue }
            let progress = masteryProgress(mode: raw, tier: tier)
            switch masteryKind(mode: raw, tier: tier) {
            case .mode:
                let open = isModeMasteryAvailable(mode: raw, tier: tier)
                let counted = !modeMasteryCountsItself(mode: raw, tier: tier)
                // Locked: what it waits for (Divergence, or the tier before)
                let waitsFor = tier == 1 ? mode.lastCompletionist.name : [tiers.tier1, tiers.tier2, tiers.tier3][tier - 2].name
                let detail = open ? modeMasteryRequirement(mode: raw, tier: tier)?.description.resolved() ?? ""
                    : String(format: "ct.lock.needs_camo".localized(), waitsFor)
                rows.append(.init(name: camo.name, detail: detail,
                                  done: min(progress.done, progress.total), total: max(progress.total, 1), image: camo.imageURL,
                                  key: open && counted ? "mastery:\(tier)" : "", locked: !open))
            case .count:
                let last = mode.lastCompletionist.name
                rows.append(.init(name: camo.name, detail: String(format: "ct.lock.needs".localized(), progress.total, last),
                                  done: min(progress.done, progress.total), total: max(progress.total, 1), image: camo.imageURL))
            case .challenge:
                rows.append(.init(name: camo.name, detail: "", done: min(progress.done, progress.total),
                                  total: max(progress.total, 1), image: camo.imageURL))
            }
        }
        if rows.isEmpty, let capstone = game.capstone, !isGlobalMasteryAchieved {
            let progress = globalMasteryProgress
            rows.append(.init(name: capstone.name.resolved(), detail: "", done: progress.done, total: max(progress.total, 1),
                              image: capstone.imageURL))
        }
        return rows
    }

    /// The Mastery view: the mode's Mastery camos, the one it's on first.
    func lockScreenMasteryState(mode: AppMode) -> ChallengeActivity.ContentState {
        let raw = mode.rawValue
        let rows = lockScreenMasteryRows(mode: mode)
        let earned = (1...3).filter { isMasteryAchieved(mode: raw, tier: $0) }.count
        let tiers = mode.masteryCamos
        let picture = rows.first?.image ?? tiers.tier3.imageURL
        return ChallengeActivity.ContentState(
            weaponId: ChallengeActivity.ContentState.masteryWeaponId,
            weaponName: "mw4.ui.section.mastery".localized(), category: "",
            modeName: mode.displayName, mode: raw, accentHex: mode.accent.hexString,
            camosDone: earned, camosTotal: 3, weaponImage: picture, challenges: Array(rows.prefix(3)),
            link: WidgetSnapshot.link(mode: raw, game: game.id).absoluteString)
    }
}

/// Customise: challenges on the Lock Screen, on or off, and which weapon.
struct LockScreenChallengesRows: View {
    let accent: Color
    /// The start mode's Completionist camos, for the goal ("Gold", "Platinum"...).
    var steps: [String] = []
    var hasMastery = true

    /// A weapon's own camos, each Completionist camo, or everything.
    private var goals: [(title: String, value: Int)] {
        var list = [("ct.live.goal.camos".localized(), LockScreenChallenges.camosGoal)]
        for (index, name) in steps.enumerated().dropLast() { list.append((name, index)) }
        list.append(("ct.live.goal.everything".localized(), LockScreenChallenges.everythingGoal))
        return list
    }
    @ObservedObject private var live = LockScreenChallenges.shared
    @ObservedObject private var premium = Premium.shared
    @State private var showsPremium = false

    var body: some View {
        // Premium: without it the switch opens the Premium screen instead
        Toggle(isOn: Binding(get: { live.isOn && premium.isPremium },
                             set: { on in if premium.isPremium { live.isOn = on } else if on { showsPremium = true } })) {
            HStack(spacing: 6) {
                Label("ct.live.title".localized(), systemImage: "lock.rectangle.stack.fill")
                if !premium.isPremium {
                    Image(systemName: "crown.fill").font(.caption).foregroundStyle(accent)
                }
            }
        }
        .tint(accent)
        .sheet(isPresented: $showsPremium) { PremiumView() }
        .accessibilityIdentifier("customise.liveActivity")
        if live.isOn && premium.isPremium {
            Picker("ct.live.follows".localized(), selection: $live.source) {
                ForEach(LockScreenChallenges.Source.allCases) { Text($0.title).tag($0) }
            }
            if live.source != .mastery {
                Picker("ct.live.goal".localized(), selection: $live.goal) {
                    ForEach(goals, id: \.value) { Text($0.title).tag($0.value) }
                }
                Picker("ct.live.switch".localized(), selection: $live.switching) {
                    ForEach(LockScreenChallenges.Switching.allCases) { Text($0.title).tag($0) }
                }
                if hasMastery {
                    Picker("ct.live.mastery".localized(), selection: $live.masteryPlace) {
                        ForEach(LockScreenChallenges.MasteryPlace.allCases) { Text($0.title).tag($0) }
                    }
                }
            }
            if !live.allowed {
                Text("ct.live.not_allowed".localized()).font(.footnote).foregroundStyle(Color.appInkMuted)
            }
        }
    }
}

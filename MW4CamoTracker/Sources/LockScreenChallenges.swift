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

    /// Which weapon it follows.
    enum Source: String, CaseIterable, Identifiable {
        case pinned, lastViewed
        var id: String { rawValue }
    }

    @Published var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: Keys.on)
            if isOn { refresh(immediately: true) } else { endAll() }
        }
    }
    @Published var source: Source { didSet { defaults.set(source.rawValue, forKey: Keys.source); refresh(immediately: true) } }

    /// Builds what to show: set by the app once the tracker exists.
    var makeState: (() -> (ChallengeActivity, ChallengeActivity.ContentState)?)?

    private let defaults: UserDefaults
    private var pending: Task<Void, Never>?
    private var premiumWatch: AnyCancellable?

    private enum Keys {
        static let on = "ct_live_on", source = "ct_live_source"
        static func lastWeapon(_ game: String) -> String { "ct_last_weapon_\(game)" }
        static func lastMode(_ game: String) -> String { "ct_last_weapon_mode_\(game)" }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isOn = defaults.bool(forKey: Keys.on)
        source = defaults.string(forKey: Keys.source).flatMap(Source.init) ?? .pinned
        // Premium bought, restored or lapsed: put it up or take it down
        premiumWatch = Premium.shared.$isPremium.dropFirst().removeDuplicates().sink { [weak self] _ in
            self?.refresh(immediately: true)
        }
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
        if isOn, source == .lastViewed { refresh() }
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
        guard let (attributes, built) = makeState?() else {
            // Nothing to follow (no pin, nothing opened yet): nothing on the Lock Screen
            await Self.endEverything()
            return
        }
        let state = await LiveImages.saved(built)
        guard !Task.isCancelled else { return }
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
        state.weaponImage = await file(for: state.weaponImage, maxSide: 360)
        for index in state.challenges.indices {
            state.challenges[index].image = await file(for: state.challenges[index].image, maxSide: 96)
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

    /// What the Lock Screen shows for `source`: that weapon, else the other
    /// one (no pin yet: the last opened; nothing opened: the pin). Nil when
    /// there's neither, or before the catalog has loaded.
    func lockScreenChallenges(source: LockScreenChallenges.Source) -> (ChallengeActivity, ChallengeActivity.ContentState)? {
        guard catalog != nil else { return nil }
        let defaults = UserDefaults.standard
        let start = AppMode.start(defaults.string(forKey: AppMode.startKey) ?? "", played: defaults.string(forKey: AppMode.playedKey) ?? "")
        let last = LockScreenChallenges.shared.lastViewed(game: game.id)
        let pinned = pinnedWeaponId.map { ($0, start.rawValue) }
        let lastPick = last.map { ($0.weaponId, $0.mode) }
        guard let (weaponId, modeRaw) = source == .pinned ? (pinned ?? lastPick) : (lastPick ?? pinned),
              let weapon = weapon(id: weaponId) else { return nil }
        let mode = AppMode(rawValue: modeRaw).flatMap { visibleModes.contains($0) ? $0 : nil } ?? start
        let raw = mode.rawValue
        let counts = camoCounts(weaponId: weaponId, mode: raw)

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
        // Past its camos: the Completionist camos still to earn on it
        if challenges.count < 3 {
            for step in 0..<mode.completionistCamos.count where !overlayCompletionistDone(raw, weaponId: weaponId, step: step) {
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

        let state = ChallengeActivity.ContentState(
            weaponId: weaponId, weaponName: weapon.name.resolved(),
            category: category(containingWeaponId: weaponId)?.name.resolved() ?? "",
            modeName: mode.displayName, mode: raw, accentHex: mode.accent.hexString,
            camosDone: counts.done, camosTotal: counts.total, weaponImage: weapon.imageURL, challenges: challenges,
            link: WidgetSnapshot.link(mode: raw, weaponId: weaponId, game: game.id).absoluteString)
        let attributes = ChallengeActivity(game: game.id, gameName: game.shortName, font: Palette.font,
                                           fontScale: Double(Palette.fontScale), fontRegular: Palette.fontIsRegular,
                                           backgroundHex: Palette.background.hexString)
        return (attributes, state)
    }
}

/// Customise: challenges on the Lock Screen, on or off, and which weapon.
struct LockScreenChallengesRows: View {
    let accent: Color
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
                Text("ct.live.pinned".localized()).tag(LockScreenChallenges.Source.pinned)
                Text("ct.live.last".localized()).tag(LockScreenChallenges.Source.lastViewed)
            }
            if !live.allowed {
                Text("ct.live.not_allowed".localized()).font(.footnote).foregroundStyle(Color.appInkMuted)
            }
        }
    }
}

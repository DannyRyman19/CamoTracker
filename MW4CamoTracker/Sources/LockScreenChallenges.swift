import ActivityKit
import SwiftUI

/// Challenges on the Lock Screen: a Live Activity for the pinned weapon (or
/// the last one opened) with the challenge it's on and the next ones. Off
/// until switched on in Customise. Everything happens on the phone: the app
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

    private enum Keys {
        static let on = "ct_live_on", source = "ct_live_source"
        static func lastWeapon(_ game: String) -> String { "ct_last_weapon_\(game)" }
        static func lastMode(_ game: String) -> String { "ct_last_weapon_mode_\(game)" }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isOn = defaults.bool(forKey: Keys.on)
        source = defaults.string(forKey: Keys.source).flatMap(Source.init) ?? .pinned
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
        guard let (attributes, state) = makeState?() else {
            // Nothing to follow (no pin, nothing opened yet): nothing on the Lock Screen
            await Self.endEverything()
            return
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

extension TrackerViewModel {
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
            if let requirement = camo.requirement {
                let wording = requirement.byMode?.first { $0.mode == raw }?.description.resolved()
                challenges.append(.init(name: camo.name.resolved(), detail: wording ?? requirement.description.resolved(),
                                        done: min(camoAmount(mode: raw, weaponId: weaponId, camo: camo), requirement.amount),
                                        total: max(requirement.amount, 1)))
            } else if let level = militaryLevel(mode: raw, weaponId: weaponId, camo: camo) {
                challenges.append(.init(name: camo.name.resolved(), detail: levelGateText(level, weaponId: weaponId, kind: "reach"),
                                        done: min(self.level(for: weaponId), level), total: max(level, 1)))
            } else {
                challenges.append(.init(name: camo.name.resolved(), detail: "", done: 0, total: 1))
            }
            if challenges.count == 3 { break }
        }
        // Past its camos: the Completionist camos still to earn on it
        if challenges.count < 3 {
            for step in 0..<mode.completionistCamos.count where !overlayCompletionistDone(raw, weaponId: weaponId, step: step) {
                let name = mode.completionistCamos[step].name
                if let requirement = completionistRequirement(mode: raw, weaponId: weaponId, step: step) {
                    challenges.append(.init(name: name, detail: requirement.description.resolved(),
                                            done: min(completionistAmount(mode: raw, weaponId: weaponId, step: step), requirement.amount),
                                            total: max(requirement.amount, 1)))
                } else {
                    challenges.append(.init(name: name, detail: "", done: 0, total: 1))
                }
                if challenges.count == 3 { break }
            }
        }

        let state = ChallengeActivity.ContentState(
            weaponId: weaponId, weaponName: weapon.name.resolved(),
            category: category(containingWeaponId: weaponId)?.name.resolved() ?? "",
            modeName: mode.displayName, accentHex: mode.accent.hexString,
            camosDone: counts.done, camosTotal: counts.total, challenges: challenges,
            link: WidgetSnapshot.link(mode: raw, weaponId: weaponId, game: game.id).absoluteString)
        return (ChallengeActivity(game: game.id, gameName: game.shortName), state)
    }
}

/// Customise: challenges on the Lock Screen, on or off, and which weapon.
struct LockScreenChallengesRows: View {
    let accent: Color
    @ObservedObject private var live = LockScreenChallenges.shared

    var body: some View {
        Toggle(isOn: $live.isOn) {
            Label("ct.live.title".localized(), systemImage: "lock.rectangle.stack.fill")
        }
        .tint(accent)
        .accessibilityIdentifier("customise.liveActivity")
        if live.isOn {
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

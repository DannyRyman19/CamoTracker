import ActivityKit
import AppIntents
import Foundation

/// The Lock Screen Live Activity (Premium): one weapon (the pinned one, or
/// the last one opened) with the challenge it's on and the next ones, in the
/// app's look. Started and kept up to date by the app (LockScreenChallenges),
/// shown by the widget extension (ChallengeLiveActivity). Compiled into both.
///
/// Widgets can't download, so pictures go through the App Group: the app
/// saves small copies in `ChallengeActivity.imagesFolder` and the state
/// names the files.
struct ChallengeActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        struct Challenge: Codable, Hashable {
            /// The camo it earns ("Military 3", "Gold").
            var name: String
            /// What to do ("Get 25 Player Kills from Behind"), or "" for a tick.
            var detail: String
            var done: Int
            var total: Int
            /// The camo's swatch: its picture's address while the app builds
            /// the state, then the saved file's name.
            var image: String?
            /// What the Done button marks: "camo:<itemId>" or "comp:<step>".
            var key: String = ""
            /// Not open yet (Platinum before the class has its Golds): drawn
            /// with a lock, `detail` says why, and no Done.
            var locked: Bool = false
            var fraction: Double { total > 0 ? min(Double(done) / Double(total), 1) : 0 }
        }

        var weaponId: Int
        var weaponName: String
        var category: String
        /// "Multiplayer", the mode the counts are for, and its id.
        var modeName: String
        var mode: String = ""
        var accentHex: String
        var camosDone: Int
        var camosTotal: Int
        /// The gun's picture, as `Challenge.image`.
        var weaponImage: String?
        /// The one it's on first, then up to two after it. Empty once the weapon has everything.
        var challenges: [Challenge]
        /// Opens this weapon in the app (mw4camo://mode/<mode>/weapon/<id>).
        var link: String
    }

    /// The game's id ("mw4") and short name ("MW4").
    var game: String
    var gameName: String
    /// The game's title face, as the app sets it (Palette.font): its
    /// PostScript name, how much to scale it, and whether it has only one weight.
    var font: String = "Hitmarker Text VF"
    var fontScale: Double = 1
    var fontRegular: Bool = false
    /// The game's page colour (Palette.background).
    var backgroundHex: String = "#141012"

    /// Where the app saves the pictures, in the App Group.
    static var imagesFolder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshot.appGroup)?
            .appendingPathComponent("LiveActivity", isDirectory: true)
    }

    static func imageURL(_ file: String?) -> URL? {
        guard let file, !file.isEmpty, !file.contains("/") else { return nil }
        return imagesFolder?.appendingPathComponent(file)
    }
}

/// The Done button on the Lock Screen: marks the challenge it's on as done.
/// iOS runs it in the app. With the app's tracker up, it's ticked there at
/// once (`handler`), as if tapped in the app; otherwise it's saved
/// (`pending`) for the app to apply when it next opens, and the activity
/// moves on to the next challenge straight away.
@available(iOS 17.0, *)
struct CompleteChallenge: LiveActivityIntent {
    static let title: LocalizedStringResource = "widget.live.done_button"
    static let isDiscoverable = false

    @Parameter(title: "Game") var game: String
    @Parameter(title: "Weapon") var weaponId: Int
    @Parameter(title: "Mode") var mode: String
    @Parameter(title: "Challenge") var key: String

    init() {}
    init(game: String, weaponId: Int, mode: String, key: String) {
        self.game = game
        self.weaponId = weaponId
        self.mode = mode
        self.key = key
    }

    func perform() async throws -> some IntentResult {
        // Move on at once, so one tap visibly does it; the app then puts the
        // real figures up (straight away if it's running, else when it opens)
        for activity in Activity<ChallengeActivity>.activities where activity.attributes.game == game {
            var state = activity.content.state
            guard state.weaponId == weaponId, state.challenges.first?.key == key else { continue }
            state.challenges.removeFirst()
            if key.hasPrefix("camo:") { state.camosDone = min(state.camosDone + 1, state.camosTotal) }
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
        let request = ChallengeActions.Request(game: game, weaponId: weaponId, mode: mode, key: key)
        if await !ChallengeActions.apply(request) { ChallengeActions.save(request) }
        return .result()
    }
}

enum ChallengeActions {
    struct Request: Codable, Equatable {
        var game: String
        var weaponId: Int
        var mode: String
        var key: String
    }

    /// Set by the app once its tracker is up: ticks it, true when done.
    @MainActor static var handler: ((Request) -> Bool)?

    @MainActor static func apply(_ request: Request) -> Bool { handler?(request) ?? false }

    private static let key = "ct_live_pending"

    /// Taps waiting for the app (the last 20).
    static var pending: [Request] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Request].self, from: data)) ?? []
    }

    static func save(_ request: Request) {
        var list = pending
        if !list.contains(request) { list.append(request) }
        UserDefaults.standard.set(try? JSONEncoder().encode(Array(list.suffix(20))), forKey: key)
    }

    static func clear(_ done: [Request]) {
        let left = pending.filter { !done.contains($0) }
        UserDefaults.standard.set(try? JSONEncoder().encode(left), forKey: key)
    }
}

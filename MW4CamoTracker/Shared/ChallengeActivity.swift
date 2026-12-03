import ActivityKit
import Foundation

/// The Lock Screen Live Activity: one weapon (the pinned one, or the last one
/// opened) with the challenge it's on and the next ones after it. Started and
/// kept up to date by the app (LockScreenChallenges), shown by the widget
/// extension (ChallengeLiveActivity). Compiled into both.
struct ChallengeActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        struct Challenge: Codable, Hashable {
            /// The camo it earns ("Military 3", "Gold").
            var name: String
            /// What to do ("Get 25 Player Kills from Behind"), or "" for a tick.
            var detail: String
            var done: Int
            var total: Int
            var fraction: Double { total > 0 ? min(Double(done) / Double(total), 1) : 0 }
        }

        var weaponId: Int
        var weaponName: String
        var category: String
        /// "Multiplayer", the mode the counts are for.
        var modeName: String
        var accentHex: String
        var camosDone: Int
        var camosTotal: Int
        /// The one it's on first, then up to two after it. Empty once the weapon has everything.
        var challenges: [Challenge]
        /// Opens this weapon in the app (mw4camo://mode/<mode>/weapon/<id>).
        var link: String
    }

    /// The game's id ("mw4") and short name ("MW4").
    var game: String
    var gameName: String
}

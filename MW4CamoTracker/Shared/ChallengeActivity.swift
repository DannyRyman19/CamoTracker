import ActivityKit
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

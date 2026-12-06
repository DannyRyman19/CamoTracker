import SwiftUI

/// Modes each carry their own accent so the shared component shell (row, chip, tab)
/// reads as a different mode without any layout changes. See design-system v0.1.
/// A mode of the game being tracked (Multiplayer, Zombies, Warzone, DMZ...).
/// Which modes exist comes from the current game's entry in `games.json`;
/// the usual ones have names, symbols and colours built in, and a game can
/// override any of them.
struct AppMode: Hashable, Identifiable, RawRepresentable {
    let rawValue: String
    var id: String { rawValue }

    /// Only modes the current game has
    init?(rawValue: String) {
        guard GameRegistry.current.modes.contains(where: { $0.id == rawValue }) else { return nil }
        self.rawValue = rawValue
    }

    private init(_ id: String) { rawValue = id }

    static let multiplayer = AppMode("multiplayer")
    static let warzone = AppMode("warzone")
    static let dmz = AppMode("dmz")
    static let zombies = AppMode("zombies")
    static let campaign = AppMode("campaign")

    /// The current game's modes, in its order
    static var allCases: [AppMode] { GameRegistry.current.modes.map { AppMode($0.id) } }

    private var definition: GameMode? { GameRegistry.current.modes.first { $0.id == rawValue } }

    /// The game's own name for the mode, else the built-in one
    var displayName: String { definition?.name?.resolved() ?? displayNameKey.localized() }

    /// The modes the player picked in onboarding or Customise, as a
    /// comma-separated list. Empty means all of them. Each game keeps its own.
    static var playedKey: String { GameRegistry.current.key("mw4_played_modes", "played_modes") }

    /// The modes that get a tab and count in Stats, in their usual order.
    /// Never empty: a list that names none of them means all.
    static func played(_ raw: String) -> [AppMode] {
        let picked = Set(raw.split(separator: ",").map(String.init))
        let modes = allCases.filter { picked.contains($0.rawValue) }
        return modes.isEmpty ? allCases : modes
    }

    /// The mode the app opens on (a raw value; empty means the first one
    /// played). Only offered when more than one mode is played.
    static var startKey: String { GameRegistry.current.key("mw4_start_mode", "start_mode") }

    /// Where the app opens: the picked mode if it's still played, else the
    /// first played one.
    static func start(_ raw: String, played playedRaw: String) -> AppMode {
        let played = played(playedRaw)
        return AppMode(rawValue: raw).flatMap { played.contains($0) ? $0 : nil } ?? played[0]
    }

    /// The same list after switching `mode` on or off; the last one left
    /// can't be switched off.
    static func toggling(_ mode: AppMode, in raw: String) -> String {
        var modes = Set(played(raw))
        if modes.contains(mode) {
            guard modes.count > 1 else { return raw }
            modes.remove(mode)
        } else {
            modes.insert(mode)
        }
        return modes.count == allCases.count ? "" : allCases.filter(modes.contains).map(\.rawValue).joined(separator: ",")
    }

    var displayNameKey: String { "mw4.mode.\(rawValue)" }

    var symbol: String {
        if let symbol = definition?.symbol { return symbol }
        switch self {
        // One idea each, distinct in silhouette at 13pt: team play, the
        // collapsing BR circle, and the loot you exfil with. `scope` is
        // deliberately not reused here — it's `WeaponThumbnail`'s
        // missing-image placeholder, so a mode sharing it read as a
        // broken image rather than a mode.
        case .multiplayer: return "person.3.fill"
        case .warzone:     return "circle.dashed"
        case .dmz:         return "shippingbox.fill"
        // The zombie thing; the filled brain is newer than iOS 16
        case .zombies:     return UIImage(systemName: "brain.fill") != nil ? "brain.fill" : "brain"
        case .campaign:    return "film.fill"
        default:           return "gamecontroller.fill"
        }
    }

    var accent: Color {
        if let hex = definition?.accent, let color = Color(hex: hex) { return color }
        switch self {
        case .multiplayer: return .accentMultiplayer
        case .warzone:     return .accentWarzone
        case .dmz:         return .accentDMZ
        case .zombies:     return Color(hex: "#8CC63F") ?? .accentDMZ
        case .campaign:    return Color(hex: "#C9A24B") ?? .accentWarzone
        default:           return .accentMultiplayer
        }
    }

    /// `accent` for small text (see `Color.accentMultiplayerText`). A
    /// game's own accent from `games.json` is used as it is.
    var textAccent: Color {
        guard definition?.accent == nil else { return accent }
        switch self {
        case .multiplayer: return .accentMultiplayerText
        case .dmz:         return .accentDMZText
        default:           return accent
        }
    }

    /// This mode's own 3-tier Mastery camo progression — the real MW4 names
    /// and colors, not invented (see Theme.swift's `Color` extension for how
    /// each color was sampled). Mastery is mode-wide, not per weapon: the
    /// tiers unlock one after another as more weapons earn this mode's final
    /// Completionist camo (Divergence in Multiplayer), at the counts in
    /// `weaponsNeeded` (see `TrackerViewModel`'s Mastery section).
    var masteryCamos: (tier1: MasteryCamo, tier2: MasteryCamo, tier3: MasteryCamo) {
        let base = builtInMasteryCamos
        guard let config = MasteryOverrides.byMode[rawValue] else { return base }
        return (base.tier1.applying(config.tier1), base.tier2.applying(config.tier2), base.tier3.applying(config.tier3))
    }

    /// The trio as shipped in this build — what `masteryCamos` falls back to
    /// wherever the mode JSON has no `mastery` override.
    private var builtInMasteryCamos: (tier1: MasteryCamo, tier2: MasteryCamo, tier3: MasteryCamo) {
        switch self {
        case .multiplayer:
            return (
                MasteryCamo(nameKey: "mw4.ui.mercurial_drift", color: .camoMercurialDrift, gradient: .mercurialDrift),
                MasteryCamo(nameKey: "mw4.ui.polyatomic_reforged", color: .camoPolyatomicReforged, gradient: .polyatomicReforged),
                MasteryCamo(nameKey: "mw4.ui.orion_reforged", color: .camoOrionReforged, gradient: .orionReforged)
            )
        case .warzone:
            return (
                MasteryCamo(nameKey: "mw4.ui.parallax", color: .camoParallax, gradient: .parallax),
                MasteryCamo(nameKey: "mw4.ui.damascus_reforged", color: .camoDamascusReforged, gradient: .damascusReforged),
                MasteryCamo(nameKey: "mw4.ui.empyros", color: .camoEmpyros, gradient: .empyros)
            )
        case .dmz:
            return (
                MasteryCamo(nameKey: "mw4.ui.chiral", color: .camoChiral, gradient: .chiral),
                MasteryCamo(nameKey: "mw4.ui.ripple_tide", color: .camoRippleTide, gradient: .rippleTide),
                MasteryCamo(nameKey: "mw4.ui.helio", color: .camoHelio, gradient: .helio)
            )
        default:
            // Only MW4 has account Mastery; another game names its own in
            // its mode files
            return (
                MasteryCamo(nameKey: "mw4.ui.mercurial_drift", color: .camoMercurialDrift, gradient: .mercurialDrift),
                MasteryCamo(nameKey: "mw4.ui.polyatomic_reforged", color: .camoPolyatomicReforged, gradient: .polyatomicReforged),
                MasteryCamo(nameKey: "mw4.ui.orion_reforged", color: .camoOrionReforged, gradient: .orionReforged)
            )
        }
    }

    /// This mode's Completionist camos for every weapon: Gold, Platinum and
    /// Harmonic Break, then the final camo. Names and colors come from the
    /// mode file's `completionist` block where it sets them.
    var completionist: (steps: [MasteryCamo], final: MasteryCamo) {
        // A mode sharing another's track shows that track's camos.
        let source = AppMode(rawValue: TrackSharing.byMode[rawValue] ?? rawValue) ?? self
        let config = CompletionistOverrides.byMode[source.rawValue]
        let builtIn = [
            MasteryCamo(nameKey: "mw4.ui.completionist.gold", color: .camoGold, gradient: .gold),
            MasteryCamo(nameKey: "mw4.ui.completionist.platinum", color: .camoPlatinum, gradient: .platinum),
            MasteryCamo(nameKey: "mw4.ui.completionist.harmonic_break", color: .camoHarmonicBreak, gradient: .harmonicBreak),
        ]
        let steps = builtIn.prefix(source.stepCount).enumerated().map { index, camo in
            let step = config?.steps.flatMap { $0.indices.contains(index) ? $0[index] : nil }
            return camo.overriding(name: step?.name, colors: step?.colors, imageURL: step?.imageURL)
        }
        // Multiplayer's is Divergence; the other modes' haven't been shown,
        // so they read "Final camo" until their mode file names them.
        let builtInFinal = MasteryCamo(nameKey: "mw4.ui.completionist.final", color: .camoDivergence, gradient: .divergence,
                                       nameOverride: source == .multiplayer && GameRegistry.current.isMW4 ? LocalizedText("Divergence") : nil)
        let final = builtInFinal.overriding(name: config?.final?.name, colors: config?.final?.colors, imageURL: config?.final?.imageURL)
        return (steps, final)
    }
}

extension AppMode {
    /// Whether the track has the final camo after Harmonic Break.
    var hasFinalCamo: Bool {
        let source = TrackSharing.byMode[rawValue] ?? rawValue
        return stepCount == TrackerViewModel.completionistStepCount && (CompletionistOverrides.byMode[source]?.final?.enabled ?? true)
    }

    /// How many Completionist steps this mode's track has before any final
    /// camo: three, or fewer where the mode file says so (Black Ops II: 2).
    var stepCount: Int {
        let source = TrackSharing.byMode[rawValue] ?? rawValue
        let count = CompletionistOverrides.byMode[source]?.stepCount ?? TrackerViewModel.completionistStepCount
        // 0: no Mastery camos at all (Black Ops III Zombies' kill camos)
        return min(TrackerViewModel.completionistStepCount, max(0, count))
    }

    /// The last step (Harmonic Break; Diamond in a two-step game) and its
    /// place. A mode with no steps reads as Gold, never earned.
    var lastStepIndex: Int { max(0, stepCount - 1) }
    var lastStep: MasteryCamo {
        completionist.steps.last ?? MasteryCamo(nameKey: "mw4.ui.completionist.gold", color: .camoGold, gradient: .gold)
    }

    /// Gold, Platinum, Harmonic Break, and the final camo when there is one.
    var completionistCamos: [MasteryCamo] {
        let track = completionist
        return track.steps + (hasFinalCamo ? [track.final] : [])
    }

    /// The end of the Completionist track: what Mastery builds on.
    var lastCompletionist: MasteryCamo { completionistCamos.last ?? completionist.final }
}

/// One named camo with its colors: a Mastery tier or a Completionist step.
/// A localization key (camo names are proper nouns and aren't translated,
/// same convention as weapon names), the single color-matched swatch used
/// for badges/pips, and a multi-stop `gradient` for the animated title
/// treatment (see `AnimatedGradientText`).
struct MasteryCamo {
    let nameKey: String
    let color: Color
    let gradient: [Color]
    var nameOverride: LocalizedText? = nil
    /// Mastery only: weapons with the final Completionist camo this tier
    /// needs, when the mode file sets it.
    var weaponsNeeded: Int? = nil
    /// The camo's picture, when its mode file gives one.
    var imageURL: String? = nil
    var name: String { nameOverride?.resolved() ?? nameKey.localized() }

    /// This camo with a mode JSON's `MasteryTierConfig` laid over it — only
    /// the fields the config actually sets change.
    func applying(_ config: MasteryTierConfig?) -> MasteryCamo {
        guard let config else { return self }
        var camo = overriding(name: config.name, colors: config.colors, imageURL: config.imageURL)
        camo.weaponsNeeded = config.weaponsNeeded.map { max(1, $0) } ?? weaponsNeeded
        return camo
    }

    func overriding(name: LocalizedText?, colors: [String]?, imageURL: String? = nil) -> MasteryCamo {
        let parsed = (colors ?? []).compactMap(Color.init(hex:))
        return MasteryCamo(
            nameKey: nameKey,
            color: parsed.first ?? color,
            gradient: parsed.isEmpty ? gradient : parsed,
            nameOverride: name ?? nameOverride,
            weaponsNeeded: weaponsNeeded,
            imageURL: imageURL ?? self.imageURL
        )
    }
}

/// The `mastery` block of each loaded mode file, keyed by mode. `AppMode` is a
/// plain enum with no route to the view model, so `TrackerViewModel` pushes
/// the overrides here whenever it (re)loads mode files — always *before* it
/// publishes the new `modes`, so the redraw that follows already sees them.
enum MasteryOverrides {
    nonisolated(unsafe) static var byMode: [String: MasteryConfig] = [:]
}

/// Which modes share another's camo track (`trackFrom`), kept the same way
/// as `MasteryOverrides`. A name that isn't a loaded mode, or a mode that
/// itself shares, is ignored rather than chained.
enum TrackSharing {
    nonisolated(unsafe) static var byMode: [String: String] = [:]

    static func update(from files: [String: ModeFile]) {
        byMode = files.compactMapValues(\.trackFrom).filter { mode, source in
            source != mode && files[source] != nil && files[source]?.trackFrom == nil
        }
    }
}

/// The modes whose Specials wait for every Military camo
/// (`specialsAfterMilitary`), kept the same way as `MasteryOverrides`.
enum SpecialRule {
    nonisolated(unsafe) static var afterMilitary: Set<String> = []

    static func update(from files: [String: ModeFile]) {
        afterMilitary = Set(files.filter { $0.value.specialsAfterMilitary == true }.keys)
    }
}

/// The `completionist` block of each loaded mode file, kept the same way as
/// `MasteryOverrides`.
enum CompletionistOverrides {
    nonisolated(unsafe) static var byMode: [String: CompletionistConfig] = [:]
}

extension Color {
    /// "#RRGGBB" or "RRGGBB"; nil for anything else, so a typo in the mode
    /// JSON falls back to the built-in color instead of rendering black.
    init?(hex: String) {
        let digits = hex.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

extension [Color] {
    /// Each trio is the base sampled swatch (see `Color` extension below)
    /// plus the companion tones actually visible in that camo's art —
    /// Mercurial Drift's orange flame streaks, Orion's brass-gold nebula
    /// glow, Parallax's mint-to-gold color-shift, and so on.
    static let mercurialDrift: [Color]     = [.camoMercurialDrift, Color(red: 1.00, green: 0.70, blue: 0.28), Color(red: 1.00, green: 0.31, blue: 0.64)]
    static let polyatomicReforged: [Color] = [.camoPolyatomicReforged, Color(red: 0.31, green: 0.85, blue: 0.91), Color(red: 0.64, green: 0.36, blue: 0.88)]
    static let orionReforged: [Color]      = [.camoOrionReforged, Color(red: 0.89, green: 0.61, blue: 0.75), Color(red: 0.35, green: 0.13, blue: 0.25)]
    static let parallax: [Color]           = [.camoParallax, Color(red: 0.94, green: 0.87, blue: 0.95), Color(red: 0.55, green: 0.42, blue: 0.56)]
    static let damascusReforged: [Color]   = [.camoDamascusReforged, Color(red: 1.00, green: 0.54, blue: 0.36), Color(red: 0.88, green: 0.28, blue: 0.62)]
    static let empyros: [Color]            = [.camoEmpyros, Color(red: 0.94, green: 0.42, blue: 0.66), Color(red: 0.31, green: 0.88, blue: 0.82)]
    static let chiral: [Color]             = [.camoChiral, Color(red: 1.00, green: 0.25, blue: 0.21), Color(red: 0.48, green: 0.0, blue: 0.0)]
    static let rippleTide: [Color]         = [.camoRippleTide, Color(red: 1.00, green: 0.83, blue: 0.31), Color(red: 0.55, green: 0.27, blue: 0.07)]
    static let helio: [Color]              = [.camoHelio, Color(red: 1.00, green: 0.42, blue: 0.51), Color(red: 0.48, green: 0.06, blue: 0.11)]

    /// Plain weapon Gold — not a Mastery camo, but real CoD Gold is itself a
    /// shifting polished-metal finish, so it earns the same shimmer treatment.
    static let gold: [Color] = [.camoGold, Color(red: 1.00, green: 0.93, blue: 0.66), Color(red: 0.60, green: 0.46, blue: 0.09)]

    /// The "100%+" flex milestone past a mode's real tier3 capstone (every
    /// weapon that currently exists, DLC included, at Mastery tier2) — not
    /// tied to any one mode's own camo art, so it gets a distinct
    /// mode-agnostic platinum/chrome sweep instead of borrowing another
    /// tier's colors.
    static let platinum: [Color] = [.camoPlatinum, Color(red: 0.96, green: 0.98, blue: 1.00), Color(red: 0.62, green: 0.68, blue: 0.74)]

    /// Harmonic Break (coral red over black carbon) and Divergence (dark,
    /// flecked with blue, yellow and orange), from the in-game tiles. A mode
    /// file's `colors` still replaces them.
    static let harmonicBreak: [Color] = [.camoHarmonicBreak, Color(red: 0.95, green: 0.61, blue: 0.60), Color(red: 0.48, green: 0.21, blue: 0.20)]
    static let divergence: [Color] = [.camoDivergence, Color(red: 0.91, green: 0.78, blue: 0.29), Color(red: 0.90, green: 0.51, blue: 0.25)]

    /// The four Weapon Prestige camos, in order: Pyroclast's charcoal and
    /// silver, then more olive and green at each step up to Cascade's lime,
    /// from the in-game tiles. Data `colors` on a prestige camo replaces its
    /// set.
    static let prestige: [[Color]] = [
        [Color(red: 0.61, green: 0.61, blue: 0.59), Color(red: 0.85, green: 0.84, blue: 0.82), Color(red: 0.36, green: 0.36, blue: 0.33)],
        [Color(red: 0.60, green: 0.58, blue: 0.47), Color(red: 0.85, green: 0.82, blue: 0.63), Color(red: 0.37, green: 0.35, blue: 0.28)],
        [Color(red: 0.61, green: 0.59, blue: 0.44), Color(red: 0.78, green: 0.76, blue: 0.49), Color(red: 0.43, green: 0.48, blue: 0.29)],
        [Color(red: 0.61, green: 0.77, blue: 0.42), Color(red: 0.85, green: 0.94, blue: 0.66), Color(red: 0.33, green: 0.45, blue: 0.23)]
    ]

    /// A Prestige camo's colors: the data's `colors`, else the built-in set
    /// for its place.
    static func prestige(_ camo: PrestigeCamo, index: Int) -> [Color] {
        let parsed = (camo.colors ?? []).compactMap(Color.init(hex:))
        if parsed.count > 1 { return parsed }
        return prestige[Swift.min(index, prestige.count - 1)]
    }
}

extension Color {
    /// Each mode's accent is that mode's own ultimate Mastery camo color
    /// (tier3 — Orion Reforged / Empyros / Helio) rather than an arbitrary
    /// brand pick, so the whole mode is visually "about" the camo it's
    /// building toward, not just a generic red/green/gold wash.
    static let accentMultiplayer = Color(red: 0.788, green: 0.271, blue: 0.494) // #C9457E, Orion Reforged's magenta (crimson sat too close to DMZ's red)
    static let accentWarzone     = camoEmpyros        // Empyros — #26A0B5
    static let accentDMZ         = camoHelio          // Helio — #C42437
    /// The same accents lightened for small text, where the brand colours
    /// read at 3.9:1 (Multiplayer) and 3.1:1 (DMZ) on a card: these pass
    /// 4.5:1 on the cards and the page. Fills, rings and tints keep the
    /// brand colours.
    static let accentMultiplayerText = Color(red: 0.878, green: 0.439, blue: 0.627) // #E070A0, 5.9:1 on a card
    static let accentDMZText         = Color(red: 0.918, green: 0.361, blue: 0.439) // #EA5C70, 5.3:1 on a card

    /// Established CoD tier colors — fixed regardless of which mode's accent is active.
    static let camoGold    = Color(red: 0.831, green: 0.686, blue: 0.216) // #D4AF37
    /// The "100%+" flex-milestone color — a cool platinum/chrome, deliberately
    /// distinct from any camo's own palette since it isn't one.
    static let camoPlatinum = Color(red: 0.78, green: 0.82, blue: 0.86) // #C7D1DB
    /// From the in-game tiles; see `[Color].harmonicBreak`.
    static let camoHarmonicBreak = Color(red: 0.82, green: 0.31, blue: 0.30) // #D04F4D coral red
    static let camoDivergence    = Color(red: 0.43, green: 0.61, blue: 0.91) // #6E9BE8 holographic blue

    /// MW4's real Mastery camo tier colors — all 9 of them (3 per mode),
    /// sampled directly from the camo art itself (Destructoid's "All MW4
    /// Mastery camos" gallery), not invented. Each is the most saturated
    /// color pulled from that camo's weapon skin, so the badge actually looks
    /// like the camo it names. Progression within a mode: per-weapon tier1 →
    /// category-gated per-weapon tier2 → mode-wide tier2-on-everything.

    // Multiplayer
    static let camoMercurialDrift     = Color(red: 0.878, green: 0.082, blue: 0.498) // #E0157F — hot magenta/pink liquid-metal
    static let camoPolyatomicReforged = Color(red: 0.357, green: 0.384, blue: 0.878) // #5B62E0 — faceted blue-violet crystal
    static let camoOrionReforged      = Color(red: 0.639, green: 0.251, blue: 0.416) // #A3406A plum-magenta nebula

    // Warzone
    static let camoParallax           = Color(red: 0.761, green: 0.608, blue: 0.769) // #C29BC4 pale lilac
    static let camoDamascusReforged   = Color(red: 0.082, green: 0.255, blue: 0.776) // #1541C6 — blue-violet marbled steel
    static let camoEmpyros            = Color(red: 0.149, green: 0.627, blue: 0.710) // #26A0B5 — teal mosaic

    // DMZ
    static let camoChiral             = Color(red: 0.757, green: 0.004, blue: 0.004) // #C10101 — translucent blood red
    static let camoRippleTide         = Color(red: 0.765, green: 0.584, blue: 0.165) // #C3952A — amber lava marble
    static let camoHelio              = Color(red: 0.769, green: 0.141, blue: 0.216) // #C42437 — crimson-pink translucent

    /// The current game's page and card colours (`Palette`).
    static var appBackground: Color { Palette.background }
    static var appSurface: Color { Palette.surface }
    static var appSurface2: Color { Palette.surface2 }
    static let appInk        = Color(red: 0.929, green: 0.937, blue: 0.918) // #EDEFEA
    static let appInkMuted   = Color(red: 0.545, green: 0.584, blue: 0.553) // #8B958D
}

extension Font {
    /// Hitmarker Text (variable weight) — titles and labels only, never body copy.
    /// Bold, per design-system v0.1: Hitmarker is the identity face and always
    /// reads at 700 there, with Regular reserved for secondary display text.
    /// The current game's title face stands in: Hitmarker for MW4, Teko for
    /// Black Ops (`GameTheme.font`), scaled to read the same size.
    ///
    /// Fixed at `size`, for what's drawn at a set size whatever the reader's
    /// text setting (the share card image). On screen, text uses
    /// `.hitmarkerFont(_:)`, which grows with Dynamic Type up to a cap.
    static func hitmarker(_ size: CGFloat) -> Font {
        let font = Font.custom(Palette.font, fixedSize: size * Palette.fontScale)
        return Palette.fontIsRegular ? font : font.weight(Palette.fontWeight)
    }

    /// The title face at `size` as the reader's text size would scale it
    /// (see `ScaledType`), for a `Font` passed into a view rather than set
    /// on one.
    static func hitmarker(_ size: CGFloat, scaledFor dynamicTypeSize: DynamicTypeSize) -> Font {
        hitmarker(ScaledType.size(size, relativeTo: ScaledType.style(for: size),
                                  maxSize: ScaledType.displayCap(size), in: dynamicTypeSize))
    }

    /// The system font at a set size, as `.scaledFont` would scale it.
    static func scaledSystem(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default,
                             for dynamicTypeSize: DynamicTypeSize) -> Font {
        .system(size: ScaledType.size(size, relativeTo: ScaledType.style(for: size),
                                      maxSize: ScaledType.systemCap(size), in: dynamicTypeSize),
                weight: weight, design: design)
    }
}

/// Text set at a fixed point size that still follows the reader's text
/// size. The app's sizes were picked for the default setting, so at the
/// default they're unchanged; past it they grow like the text style of a
/// similar size does, with a cap: the title face stops at twice its size
/// (one and a half for big titles), so a 15pt weapon name doesn't become a
/// 50pt one that breaks mid-word, and small system text at two and a half
/// times, so "0/33" and the challenge lines grow with everything else.
enum ScaledType {
    static func size(_ size: CGFloat, relativeTo style: Font.TextStyle,
                     maxSize: CGFloat, in dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize))
        let scaled = UIFontMetrics(forTextStyle: uiStyle(style)).scaledValue(for: size, compatibleWith: traits)
        return min(scaled, max(size, maxSize))
    }

    static func displayCap(_ size: CGFloat) -> CGFloat { size >= 24 ? size * 1.5 : size * 2 }
    static func systemCap(_ size: CGFloat) -> CGFloat { size * 2.5 }

    /// The text style nearest `size` at the default setting, so each size
    /// grows at the rate its neighbours in the system ramp do.
    static func style(for size: CGFloat) -> Font.TextStyle {
        switch size {
        case ..<11.5: .caption2
        case ..<12.5: .caption
        case ..<14: .footnote
        case ..<15.5: .subheadline
        case ..<16.5: .callout
        case ..<19: .body
        case ..<21: .title3
        case ..<25: .title2
        case ..<31: .title
        default: .largeTitle
        }
    }

    private static func uiStyle(_ style: Font.TextStyle) -> UIFont.TextStyle {
        switch style {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
}

private struct ScaledFontModifier: ViewModifier {
    let size: CGFloat
    /// nil is the title face; otherwise the system font at this weight.
    var weight: Font.Weight?
    var design: Font.Design = .default
    var maxSize: CGFloat?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        if let weight {
            let scaled = ScaledType.size(size, relativeTo: ScaledType.style(for: size),
                                         maxSize: maxSize ?? ScaledType.systemCap(size), in: dynamicTypeSize)
            content.font(.system(size: scaled, weight: weight, design: design))
        } else {
            let scaled = ScaledType.size(size, relativeTo: ScaledType.style(for: size),
                                         maxSize: maxSize ?? ScaledType.displayCap(size), in: dynamicTypeSize)
            content.font(.hitmarker(scaled))
        }
    }
}

/// A list section's title ("Pinned", "Suggested", "Military"): the list's
/// own 17pt semibold, growing with the reader's text size to 28pt and no
/// further. Past that a one-word title filled the screen, and in the
/// iPad's narrow Mastery column "Multiplayer" broke mid-word.
struct ListHeading<Title: View>: View {
    let title: Title
    /// On the page's background, edge to edge: a plain list pins its
    /// headings under the bar, and with nothing behind them the rows
    /// scrolling under "Weapons" or "Military" printed through. Off in an
    /// inset list, whose headings don't stay.
    var opaque = true
    var body: some View {
        title.scaledFont(17, weight: .semibold, maxSize: 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if opaque {
                    // Out past the heading's own insets, to the screen's edges
                    Color.appBackground.padding(.horizontal, -64).padding(.vertical, -6)
                }
            }
    }
}

extension ListHeading where Title == Text {
    init(_ text: String) { title = Text(text) }
}

extension Section where Parent == ListHeading<Text>, Content: View, Footer == EmptyView {
    /// `Section(title)`, with the title capped as `ListHeading` does.
    init(heading: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { ListHeading(heading) })
    }
}

extension View {
    /// The title face at `size`, scaled with Dynamic Type up to a cap (see
    /// `ScaledType`).
    func hitmarkerFont(_ size: CGFloat, maxSize: CGFloat? = nil) -> some View {
        modifier(ScaledFontModifier(size: size, maxSize: maxSize))
    }

    /// The system font at a set size, scaled with Dynamic Type up to a cap.
    func scaledFont(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default,
                    maxSize: CGFloat? = nil) -> some View {
        modifier(ScaledFontModifier(size: size, weight: weight, design: design, maxSize: maxSize))
    }
}

/// The current game's look, worked out once when the game changes so the
/// colour lookups stay as cheap as the constants they replaced. MW4's values
/// are the defaults.
enum Palette {
    nonisolated(unsafe) static var background = Color(red: 0.043, green: 0.059, blue: 0.051) // #0B0F0D
    nonisolated(unsafe) static var surface = Color(red: 0.082, green: 0.102, blue: 0.090) // #151A17
    nonisolated(unsafe) static var surface2 = Color(red: 0.114, green: 0.141, blue: 0.125) // #1D2420
    nonisolated(unsafe) static var font = "Hitmarker Text VF"
    nonisolated(unsafe) static var fontScale: CGFloat = 1
    nonisolated(unsafe) static var fontWeight: Font.Weight = .bold
    nonisolated(unsafe) static var fontIsRegular = false
    /// The splash nebula's tint; nil keeps the art's own gold
    nonisolated(unsafe) static var tint: Color?
    /// The game's own colour outside a mode; nil keeps MW4's gold
    nonisolated(unsafe) static var accent: Color?

    static func apply(_ theme: GameTheme?) {
        background = theme?.background.flatMap(Color.init(hex:)) ?? Color(red: 0.043, green: 0.059, blue: 0.051)
        surface = theme?.surface.flatMap(Color.init(hex:)) ?? Color(red: 0.082, green: 0.102, blue: 0.090)
        surface2 = theme?.surface2.flatMap(Color.init(hex:)) ?? Color(red: 0.114, green: 0.141, blue: 0.125)
        font = theme?.font ?? "Hitmarker Text VF"
        fontScale = CGFloat(theme?.fontScale ?? 1)
        fontIsRegular = theme?.fontWeight == "regular"
        fontWeight = theme?.fontWeight == "semibold" ? .semibold : .bold
        tint = theme?.tint.flatMap(Color.init(hex:))
        accent = theme?.accent.flatMap(Color.init(hex:))
    }
}

/// Reusable dark gradient background, mode-tinted at the top edge.
struct AppBackground: View {
    var accent: Color = .accentMultiplayer
    var body: some View {
        ZStack(alignment: .top) {
            Color.appBackground.ignoresSafeArea()
            LinearGradient(
                stops: [
                    .init(color: accent.opacity(0.12), location: 0),
                    .init(color: .clear, location: 0.35)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }
}

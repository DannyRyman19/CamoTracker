import CoreImage.CIFilterBuiltins
import SwiftUI

/// Progress and milestone cards to share: a picture of where the player is,
/// with the app's link on it as a QR code and in the message beside it,
/// so every share is also a way in for whoever sees it.
enum ShareCard {
    /// Sends each phone to its own store (Backend/overlay/src/store.js).
    static let appURL = URL(string: "https://camo-track.app/go/app")!
    /// 4:5, the shape Instagram, X and Messages all show whole.
    static let size = CGSize(width: 360, height: 450)

    /// The card drawn at 3x: 1080 x 1350.
    @MainActor
    static func render<V: View>(_ card: V) -> UIImage? {
        let renderer = ImageRenderer(content: card
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark))
        renderer.scale = 3
        return renderer.uiImage
    }

    /// The message that goes with the picture, ending in the link.
    static func message(_ line: String) -> String {
        line + "\n" + String(format: "mw4.ui.share.tracked_with".localized(), appURL.absoluteString)
    }

    /// The app's link as a QR code, square and sharp at any size.
    static let qrCode: UIImage? = {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(appURL.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }()

    // MARK: Progress

    /// Everything the progress card shows, read from the trackers up front
    /// so the card itself is plain values (`ImageRenderer` draws it outside
    /// the app's environment).
    struct Progress {
        struct Camo { let name: String; let gradient: [Color]; let done: Int; let total: Int }
        /// One mode's camo track, or the one shared by every mode (MW4),
        /// which has no name of its own
        struct Track {
            let name: String?; let accent: Color; let fraction: Double; let camos: [Camo]
            /// Each badge section (Badges, Prestige) earned across the
            /// mode's weapons, as Stats counts them
            var extras: [(title: String, done: Int, total: Int)] = []
        }
        struct Mode { let id: String; let name: String; let symbol: String; let accent: Color; let fraction: Double; let tiers: [(name: String, gradient: [Color], achieved: Bool)] }
        let overall: Double
        let tracks: [Track]
        let modes: [Mode]
        let dmz: [DMZStatLine]
        let cash: Int
        /// MW4's Flashpoint: every mode's Mastery camos earned out of all
        var global: Camo? = nil
        /// Black Ops' camos earned across the game (Cold Snap, Nexus Horizon)
        var gameCamos: [Camo] = []

        @MainActor
        init(viewModel: TrackerViewModel, hajin: HajinStore) {
            let visible = viewModel.visibleModes
            modes = visible.map { mode in
                let tiers = mode.masteryCamos
                return Mode(id: mode.rawValue, name: mode.displayName, symbol: mode.symbol, accent: mode.accent,
                            fraction: viewModel.trueCompletionFraction(mode: mode.rawValue),
                            tiers: [tiers.tier1, tiers.tier2, tiers.tier3].enumerated().map { index, camo in
                                (camo.name, camo.gradient, viewModel.isMasteryAchieved(mode: mode.rawValue, tier: index + 1))
                            })
            }
            overall = modes.isEmpty ? 0 : modes.map(\.fraction).reduce(0, +) / Double(modes.count)
            // MW4's camos are one track across modes, read from the first
            // mode as Stats does; Black Ops modes are each their own
            let shared = GameRegistry.current.sharedCamos == true
            tracks = (shared ? Array(visible.prefix(1)) : visible).map { mode in
                Track(name: shared ? nil : mode.displayName, accent: mode.accent,
                      fraction: viewModel.trueCompletionFraction(mode: mode.rawValue),
                      camos: {
                          var camos = mode.completionistCamos.enumerated().map { index, camo in
                              let count = index < TrackerViewModel.completionistStepCount
                                  ? viewModel.completionistCount(mode: mode.rawValue, step: index)
                                  : viewModel.finalCamoCount(mode: mode.rawValue)
                              let progress = viewModel.launchProgress(count, mode: mode.rawValue)
                              return Camo(name: camo.name, gradient: camo.gradient, done: progress.done, total: progress.total)
                          }
                          // 100%+ once the last camo is on the launch roster:
                          // every weapon, new ones too
                          if let last = camos.last, last.done >= last.total {
                              let full = viewModel.fullRosterFinalProgress(mode: mode.rawValue)
                              camos.append(Camo(name: "mw4.ui.stats.100_plus".localized(), gradient: .platinum,
                                                done: full.done, total: full.total))
                          }
                          return camos
                      }(),
                      extras: viewModel.extraStats(mode: mode.rawValue).map { section in
                          (section.title, section.rows.reduce(0) { $0 + $1.done }, section.rows.reduce(0) { $0 + $1.total })
                      })
            }
            let showsDMZ = GameRegistry.current.hasHajin && visible.contains(.dmz) && hajin.guide != nil
            dmz = showsDMZ ? hajin.statLines : []
            cash = showsDMZ ? hajin.cash : 0
            gameCamos = viewModel.gameCamoProgress.map { Camo(name: $0.name, gradient: $0.gradient, done: $0.done, total: $0.total) }
            if GameRegistry.hasMastery, let capstone = GameRegistry.current.capstone {
                let colors = (capstone.colors ?? []).compactMap(Color.init(hex:))
                let progress = viewModel.globalMasteryProgress
                global = Camo(name: capstone.name.resolved(), gradient: colors.isEmpty ? .gold : colors,
                              done: progress.done, total: progress.total)
            }
        }
    }

    static func progressMessage(_ data: Progress) -> String {
        message(String(format: "mw4.ui.share.progress_line".localized(), Int(data.overall * 100))
            .replacingOccurrences(of: "MW4", with: GameRegistry.current.shortName))
    }

    // MARK: Milestone

    /// The milestone card for a banner, with its weapon's picture when it
    /// has one (fetched first: the renderer can't wait on a download).
    @MainActor
    static func milestoneImage(_ banner: MilestoneBanner, viewModel: TrackerViewModel) async -> UIImage? {
        let weapon = banner.weaponId.flatMap(viewModel.weapon(id:))
        var picture: UIImage?
        if let url = weapon?.imageURL.flatMap(URL.init(string:)) {
            picture = await ImageStore.shared.image(for: url)
        }
        // The camo itself: the picture when it isn't about one weapon, a
        // swatch on the weapon when it is
        var camo: UIImage?
        if let url = banner.imageURL.flatMap(URL.init(string:)) {
            camo = await ImageStore.shared.image(for: url)
        }
        return render(MilestoneCardView(banner: banner, weaponName: weapon?.name.resolved(), picture: picture, camo: camo))
    }

    @MainActor
    static func milestoneMessage(_ banner: MilestoneBanner, viewModel: TrackerViewModel) -> String {
        let game = GameRegistry.current
        let context = [game.shortName, banner.mode.flatMap(AppMode.init(rawValue:))?.displayName].compactMap { $0 }.joined(separator: " ")
        return context + ": " + milestoneLine(banner, viewModel: viewModel)
    }

    // MARK: Weapon

    /// Everything one weapon's card shows, its pictures fetched first (the
    /// renderer can't wait on a download).
    struct Weapon {
        struct Camo { let name: String; let swatch: UIImage?; let done: Bool }
        /// An earned Completionist camo, when, and how long it took from the
        /// weapon's first camo
        struct Step { let name: String; let gradient: [Color]; let date: UnlockDate?; let took: String? }
        let name: String
        let className: String?
        /// "Weapon Unlocks" or the Prestige stage's name, and "34/71",
        /// as the weapon page's level line; none in quick tick
        let level: (label: String, value: String)?
        let picture: UIImage?
        /// The mode on the header, where camos are each mode's own (Black Ops)
        let mode: AppMode?
        let accent: Color
        let camos: [Camo]
        /// Gold, Platinum, Harmonic Break, the final camo: as far as it's got
        let steps: [Step]
        var done: Int { camos.filter(\.done).count }
    }

    @MainActor
    static func weaponData(_ weapon: WeaponEntry, mode: AppMode, viewModel: TrackerViewModel) async -> Weapon {
        let id = weapon.weaponId, m = mode.rawValue
        var camos: [Weapon.Camo] = []
        for item in viewModel.camos(weaponId: id, mode: m).flatMap(viewModel.leafItems) {
            camos.append(.init(name: item.name.resolved(), swatch: await fetch(item.imageURL),
                               done: viewModel.isCamoComplete(mode: m, weaponId: id, camo: item)))
        }
        var track = (0..<mode.stepCount).map {
            (camo: mode.completionist.steps[$0], done: viewModel.isCompletionistComplete(mode: m, weaponId: id, step: $0))
        }
        if mode.hasFinalCamo {
            track.append((mode.completionist.final, viewModel.hasFinalCamo(mode: m, weaponId: id)))
        }
        let steps = track.enumerated().filter(\.element.done).map { step, entry in
            Weapon.Step(name: entry.camo.name, gradient: entry.camo.gradient,
                        date: viewModel.completionistUnlockedDate(mode: m, weaponId: id, step: step),
                        took: viewModel.completionistDuration(mode: m, weaponId: id, step: step)?.text)
        }
        return Weapon(name: weapon.name.resolved(),
                      className: viewModel.category(containingWeaponId: id)?.name.resolved(),
                      level: levelLine(weapon, viewModel: viewModel),
                      picture: await fetch(weapon.imageURL),
                      mode: GameRegistry.current.sharedCamos == true ? nil : mode,
                      accent: mode.accent,
                      camos: camos,
                      steps: steps)
    }

    @MainActor
    private static func levelLine(_ weapon: WeaponEntry, viewModel: TrackerViewModel) -> (label: String, value: String)? {
        guard !viewModel.quickTick else { return nil }
        let id = weapon.weaponId
        let unlocks = viewModel.countsUnlocks(weaponId: id)
        let level = viewModel.level(for: id), max = viewModel.maxLevel(for: weapon)
        let shown = unlocks ? TrackerViewModel.unlocks(forLevel: level) : level
        let shownMax = unlocks ? TrackerViewModel.unlocks(forLevel: max) : max
        let label = viewModel.prestigeName(for: id)
            ?? (unlocks ? "mw4.ui.weapon_unlocks" : "mw4.ui.weapon_level").localized()
        return (label, "\(shown)/\(shownMax)")
    }

    private static func fetch(_ urlString: String?) async -> UIImage? {
        guard let url = urlString.flatMap(URL.init(string:)) else { return nil }
        return await ImageStore.shared.image(for: url)
    }

    static func weaponMessage(_ data: Weapon) -> String {
        message(String(format: "mw4.ui.share.weapon_line".localized(), data.name, GameRegistry.current.shortName,
                       data.done, data.camos.count))
    }

    @MainActor
    private static func milestoneLine(_ banner: MilestoneBanner, viewModel: TrackerViewModel) -> String {
        if let name = banner.weaponId.flatMap(viewModel.weapon(id:))?.name.resolved() {
            return message(String(format: "mw4.ui.share.milestone_weapon".localized(), banner.title, name))
        }
        return message("\(banner.title). \(banner.subtitle)")
    }
}

// MARK: - Cards

/// The app's mark and name across the top of a card.
private struct CardHeader: View {
    var trailing: String? = nil
    /// The mode the card is about, after the game's name; none for a card
    /// about the whole game
    var mode: AppMode? = nil

    private var game: Game { GameRegistry.current }

    var body: some View {
        HStack(spacing: 8) {
            Image("AppIcon-Preview")
                .resizable()
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 0) {
                Text("Camo Track")
                    .font(.hitmarker(15))
                    .foregroundStyle(Color.appInk)
                // "BO7 Multiplayer", or the game's full name
                HStack(spacing: 5) {
                    Text(mode == nil ? game.name.resolved() : game.shortName)
                        .foregroundStyle(Palette.accent ?? mode?.accent ?? .camoGold)
                    if let mode {
                        Text(mode.displayName)
                            .foregroundStyle(Color.appInkMuted)
                    }
                }
                .font(.hitmarker(12))
            }
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.appInkMuted)
            }
        }
    }
}

/// The QR code, both stores' badges and the site, along the foot of a card.
private struct CardFooter: View {
    private static let badgeHeight: CGFloat = 23

    var body: some View {
        HStack(spacing: 10) {
            if let qr = ShareCard.qrCode {
                Image(uiImage: qr)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 44, height: 44)
                    .padding(3)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.white))
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("mw4.ui.share.footer_title".localized())
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.appInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                HStack(spacing: 7) {
                    // The stores' own artwork, unaltered. Google's file has
                    // its clear space built in (a 564 x 168 badge in 646 x
                    // 250), so it's drawn larger to match and set back in
                    Image("Badge-AppStore")
                        .resizable()
                        .scaledToFit()
                        .frame(height: Self.badgeHeight)
                    Image("Badge-GooglePlay")
                        .resizable()
                        .frame(width: Self.badgeHeight * 646 / 168, height: Self.badgeHeight * 250 / 168)
                        .padding(-Self.badgeHeight * 41 / 168)
                    Spacer(minLength: 0)
                    Text("mw4.ui.share.footer_subtitle".localized())
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.appInkMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
    }
}

/// Text painted in a camo's colors, held still (the app's shimmer is an
/// animation, and a card is one frame).
private struct CamoText: View {
    let text: String
    let gradient: [Color]
    var font: Font

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(LinearGradient(colors: gradient.count > 1 ? gradient : [gradient.first ?? .appInk, gradient.first ?? .appInk],
                                            startPoint: .leading, endPoint: .trailing))
            .shadow(color: (gradient.first ?? .clear).opacity(0.5), radius: 5)
    }
}

/// A completion ring without the app ring's animation.
private struct StillRing: View {
    let fraction: Double
    let accent: Color
    var lineWidth: CGFloat = 8

    var body: some View {
        ZStack {
            Circle().stroke(Color.appSurface2, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(fraction, 1))
                .stroke(fraction >= 1 ? AnyShapeStyle(AngularGradient(colors: .gold + [.camoGold], center: .center))
                                      : AnyShapeStyle(accent),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .opacity(fraction > 0 ? 1 : 0)
        }
    }
}

private struct CardBackground: View {
    let glow: Color

    var body: some View {
        ZStack {
            Color.appBackground
            RadialGradient(colors: [glow.opacity(0.32), .clear], center: .top, startRadius: 0, endRadius: 320)
        }
    }
}

struct ProgressCardView: View {
    let data: ShareCard.Progress

    var body: some View {
        // Tighter when there's a row more than the card was drawn for: a mode
        // row per track, or MW4's Deepfield above its DMZ block
        VStack(alignment: .leading, spacing: data.tracks.count > 1 || (!data.gameCamos.isEmpty && !data.dmz.isEmpty) ? 8 : 14) {
            CardHeader(trailing: Date.now.formatted(date: .abbreviated, time: .omitted))

            if data.tracks.count > 1 {
                // A row per mode below names each mode, so the ring stands alone
                HStack(spacing: 12) {
                    ZStack {
                        StillRing(fraction: data.overall, accent: .camoGold, lineWidth: 6)
                        Text(data.overall.percentText)
                            .font(.system(size: 14, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color.appInk)
                    }
                    .frame(width: 48, height: 48)
                    Text("mw4.ui.stats.overall".localized())
                        .font(.system(size: 12, weight: .bold))
                        .textCase(.uppercase)
                        .foregroundStyle(Color.appInkMuted)
                    Spacer()
                }
            } else {
            HStack(spacing: 16) {
                ZStack {
                    StillRing(fraction: data.overall, accent: .camoGold, lineWidth: 9)
                    Text(data.overall.percentText)
                        .font(.system(size: 22, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.appInk)
                }
                .frame(width: 92, height: 92)
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(data.modes, id: \.name) { mode in
                        HStack(spacing: 6) {
                            ModeIcon(id: mode.id, symbol: mode.symbol, size: 10, weight: .bold)
                                .foregroundStyle(mode.accent)
                                .frame(width: 14)
                            Text(mode.name)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.appInk)
                            Spacer(minLength: 4)
                            if GameRegistry.hasMastery {
                            HStack(spacing: 2) {
                                ForEach(mode.tiers.indices, id: \.self) { i in
                                    Image(systemName: mode.tiers[i].achieved ? "diamond.fill" : "diamond")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(mode.tiers[i].achieved ? (mode.tiers[i].gradient.first ?? mode.accent)
                                                                                : Color.appInkMuted.opacity(0.5))
                                }
                            }
                            }
                            Text(mode.fraction.percentText)
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(mode.accent)
                                .frame(width: 38, alignment: .trailing)
                        }
                    }
                    if let global = data.global {
                        // Flashpoint: every Mastery camo above
                        HStack(spacing: 6) {
                            Image(systemName: "crown.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(global.gradient.first ?? .camoGold)
                                .frame(width: 14)
                            CamoText(text: global.name, gradient: global.gradient, font: .hitmarker(12))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(global.done)/\(global.total)")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(global.done > 0 ? Color.appInk : Color.appInkMuted)
                        }
                    }
                }
            }
            }

            // Smaller tiles when there's a row per mode
            let compact = data.tracks.count > 1
            VStack(alignment: .leading, spacing: compact ? 8 : 0) {
                ForEach(data.tracks.indices, id: \.self) { t in
                    let track = data.tracks[t]
                    if let name = track.name {
                        HStack(spacing: 8) {
                            Text(name)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(track.accent)
                            Spacer()
                            // Badges and Prestige beside the percentage, so
                            // they cost no line of their own
                            if !track.extras.isEmpty {
                                Text(track.extras.map { "\($0.title) \($0.done)/\($0.total)" }.joined(separator: " · "))
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Color.appInkMuted)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                            Text(track.fraction.percentText)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(track.accent)
                        }
                        .padding(.bottom, -4)
                    }
                    HStack(spacing: 6) {
                        ForEach(track.camos, id: \.name) { camo in
                            VStack(spacing: compact ? 1 : 3) {
                                CamoText(text: camo.name, gradient: camo.gradient, font: .hitmarker(compact ? 9.5 : 11))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.6)
                                Text("\(camo.done)/\(camo.total)")
                                    .font(.system(size: compact ? 11 : 13, weight: .bold, design: .monospaced))
                                    .foregroundStyle(camo.done > 0 ? Color.appInk : Color.appInkMuted)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, data.tracks.count >= 4 ? 3 : compact ? 5 : 8)
                            .padding(.horizontal, 2)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.appSurface))
                            .overlay(RoundedRectangle(cornerRadius: 6)
                                .strokeBorder((camo.gradient.first ?? .appInkMuted).opacity(camo.done > 0 ? 0.55 : 0.15), lineWidth: 1))
                        }
                    }
                }
            }

            if !data.gameCamos.isEmpty {
                // Camos earned across the game: Black Ops' Cold Snap and Nexus Horizon, MW4's Deepfield
                HStack(spacing: 6) {
                    ForEach(data.gameCamos, id: \.name) { camo in
                        HStack(spacing: 6) {
                            CamoText(text: camo.name, gradient: camo.gradient, font: .hitmarker(11))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            Text("\(camo.done)/\(camo.total)")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(camo.done > 0 ? Color.appInk : Color.appInkMuted)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.appSurface))
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .strokeBorder((camo.gradient.first ?? .appInkMuted).opacity(camo.done > 0 ? 0.55 : 0.15), lineWidth: 1))
                    }
                }
            }

            if !data.dmz.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label { Text("mw4.ui.stats.dmz".localized()) } icon: { ModeIcon(.dmz, size: 12, weight: .bold) }
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.accentDMZ)
                        Spacer()
                        if data.cash > 0 {
                            Text("$\(data.cash.formatted())")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.appInkMuted)
                        }
                    }
                    ForEach(data.dmz) { line in
                        HStack(spacing: 8) {
                            Text(line.title)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.appInk)
                                .frame(width: 150, alignment: .leading)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            ProgressBar(fraction: line.fraction, accent: .accentDMZ)
                            Text("\(line.done)/\(line.total)")
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.appInkMuted)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.appSurface))
            }

            Spacer(minLength: 0)
            CardFooter()
        }
        .padding(20)
        .background(CardBackground(glow: data.modes.first?.accent ?? .accentMultiplayer))
    }
}

struct MilestoneCardView: View {
    let banner: MilestoneBanner
    let weaponName: String?
    let picture: UIImage?
    var camo: UIImage? = nil
    private var mode: AppMode? { banner.mode.flatMap(AppMode.init(rawValue:)) }

    private var main: Color { banner.titleGradient.first ?? .camoGold }

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(trailing: Date.now.formatted(date: .abbreviated, time: .omitted), mode: mode)
            Spacer(minLength: 0)
            Group {
                if let picture {
                    Image(uiImage: picture)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 300, maxHeight: 140)
                        .shadow(color: main.opacity(0.55), radius: 18)
                } else if let camo {
                    // The camo's own swatch, as the app shows it
                    Image(uiImage: camo)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 130, height: 130)
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .shadow(color: main.opacity(0.55), radius: 18)
                } else {
                    Image(systemName: banner.icon)
                        .font(.system(size: 64, weight: .bold))
                        .foregroundStyle(LinearGradient(colors: banner.titleGradient, startPoint: .topLeading, endPoint: .bottomTrailing))
                        .shadow(color: main.opacity(0.55), radius: 18)
                }
            }
            .frame(height: 150)
            Spacer(minLength: 0)
            HStack(spacing: 14) {
                // On a weapon's card, which camo it earned, beside its name
                if picture != nil, let camo {
                    Image(uiImage: camo)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 54, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(main.opacity(0.6), lineWidth: 1.5))
                }
                CamoText(text: banner.title, gradient: banner.titleGradient, font: .hitmarker(30))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
            }
            Text(weaponName ?? banner.subtitle)
                .font(weaponName == nil ? .system(size: 14) : .hitmarker(20))
                .foregroundStyle(weaponName == nil ? Color.appInkMuted : Color.appInk)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
                .padding(.horizontal, 10)
            Spacer(minLength: 0)
            CardFooter()
        }
        .padding(20)
        .background(CardBackground(glow: main))
        // Inset and rounded: apps show shared pictures with rounded corners,
        // which cut a frame drawn on the edge
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(LinearGradient(colors: banner.titleGradient, startPoint: .topLeading,
                                         endPoint: .bottomTrailing).opacity(0.45), lineWidth: 2)
            .padding(10))
    }
}

/// One weapon: its picture, every camo as a swatch (dimmed until earned),
/// and the Completionist camos it has, each with when and how long it took.
struct WeaponCardView: View {
    let data: ShareCard.Weapon

    /// Military on one row, Specials on the next, as MW4 has 8 + 3
    private var rows: [[ShareCard.Weapon.Camo]] {
        stride(from: 0, to: data.camos.count, by: 8).map { Array(data.camos[$0..<min($0 + 8, data.camos.count)]) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(trailing: Date.now.formatted(date: .abbreviated, time: .omitted), mode: data.mode)

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(data.name)
                        .font(.hitmarker(24))
                        .foregroundStyle(Color.appInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if let className = data.className {
                        Text(className)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.appInkMuted)
                            .lineLimit(1)
                    }
                    if let level = data.level {
                        HStack(spacing: 5) {
                            Text(level.label)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color.appInkMuted)
                            Text(level.value)
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(data.accent)
                        }
                        .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                ZStack {
                    StillRing(fraction: data.camos.isEmpty ? 0 : Double(data.done) / Double(data.camos.count),
                              accent: data.accent, lineWidth: 5)
                    Text("\(data.done)/\(data.camos.count)")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.appInk)
                }
                .frame(width: 50, height: 50)
            }

            if let picture = data.picture {
                Image(uiImage: picture)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 92)
                    .shadow(color: data.accent.opacity(0.5), radius: 16)
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows.indices, id: \.self) { r in
                    HStack(spacing: 6) {
                        ForEach(rows[r].indices, id: \.self) { i in
                            swatch(rows[r][i])
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)

            if !data.steps.isEmpty {
                VStack(spacing: 7) {
                    ForEach(data.steps.indices, id: \.self) { i in
                        let step = data.steps[i]
                        HStack(spacing: 8) {
                            Image(systemName: "diamond.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(step.gradient.first ?? data.accent)
                            CamoText(text: step.name, gradient: step.gradient, font: .hitmarker(14))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Spacer(minLength: 6)
                            if let date = step.date {
                                Text(date.text)
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Color.appInkMuted)
                            }
                            if let took = step.took {
                                Text(took)
                                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color.appInk)
                                    .frame(minWidth: 58, alignment: .trailing)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.appSurface))
            }

            Spacer(minLength: 0)
            CardFooter()
        }
        .padding(20)
        .background(CardBackground(glow: data.accent))
    }

    @ViewBuilder private func swatch(_ camo: ShareCard.Weapon.Camo) -> some View {
        Group {
            if let image = camo.swatch {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.appSurface2
            }
        }
        .frame(width: 33, height: 33)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .saturation(camo.done ? 1 : 0)
        .opacity(camo.done ? 1 : 0.28)
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(camo.done ? data.accent.opacity(0.7) : Color.clear, lineWidth: 1.2))
    }
}

// MARK: - Preview sheet

/// The card as it will be sent, with the share button under it.
struct ShareCardSheet: View {
    let image: UIImage?
    let message: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
                        .frame(maxWidth: 420)
                    ShareLink(item: Image(uiImage: image), message: Text(message),
                              preview: SharePreview("Camo Track", image: Image(uiImage: image))) {
                        Label("mw4.ui.share.button".localized(), systemImage: "square.and.arrow.up")
                            .font(.headline)
                            .frame(maxWidth: 420)
                            .padding(.vertical, 14)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.camoGold))
                            .foregroundStyle(Color.appBackground)
                    }
                } else {
                    ProgressView()
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("mw4.ui.share.title".localized())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("mw4.ui.done".localized()) { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// A milestone's card, drawn once its weapon picture is in.
struct MilestoneShareSheet: View {
    let banner: MilestoneBanner
    @EnvironmentObject private var viewModel: TrackerViewModel
    @State private var image: UIImage?

    var body: some View {
        ShareCardSheet(image: image, message: ShareCard.milestoneMessage(banner, viewModel: viewModel))
            .task { image = await ShareCard.milestoneImage(banner, viewModel: viewModel) }
    }
}

/// One weapon's card, from its page.
struct WeaponShareSheet: View {
    let weapon: WeaponEntry
    let mode: AppMode
    @EnvironmentObject private var viewModel: TrackerViewModel
    @State private var image: UIImage?
    @State private var message = ""

    var body: some View {
        ShareCardSheet(image: image, message: message)
            .task {
                let data = await ShareCard.weaponData(weapon, mode: mode, viewModel: viewModel)
                message = ShareCard.weaponMessage(data)
                image = ShareCard.render(WeaponCardView(data: data))
            }
    }
}

/// The progress card, from Stats.
struct ProgressShareSheet: View {
    @EnvironmentObject private var viewModel: TrackerViewModel
    @EnvironmentObject private var hajin: HajinStore
    @State private var image: UIImage?
    @State private var message = ""

    var body: some View {
        ShareCardSheet(image: image, message: message)
            .task {
                let data = ShareCard.Progress(viewModel: viewModel, hajin: hajin)
                message = ShareCard.progressMessage(data)
                image = ShareCard.render(ProgressCardView(data: data))
            }
    }
}

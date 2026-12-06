import SwiftUI
import UIKit

extension String {
    /// Looks up static app chrome (tab names, button labels, onboarding copy)
    /// in the bundled `Localizable.strings`. Content that arrives over the air
    /// — weapon names, camo text, DMZ objectives — uses `LocalizedText`
    /// instead (see Models.swift), since a bundle key can't resolve until the
    /// next app update ships a matching entry.
    func localized() -> String {
        NSLocalizedString(self, bundle: AppLanguage.bundle, comment: "")
    }
}

/// The language picked in Customise, over the iPhone's own. `nil` follows
/// the iPhone. Both the bundled strings and the data's `LocalizedText`
/// read it, and the root view rebuilds when it changes, so a switch shows
/// at once without a relaunch.
enum AppLanguage {
    static let key = "mw4_language"
    /// Every language the app is translated into, as shown in its own name.
    static let supported: [(code: String, name: String)] = [
        ("en", "English"), ("de", "Deutsch"), ("es", "Español"),
        ("fr", "Français"), ("it", "Italiano"), ("nl", "Nederlands"),
        ("pt", "Português"),
    ]

    static var override: String? {
        guard let code = UserDefaults.standard.string(forKey: key),
              supported.contains(where: { $0.code == code }) else { return nil }
        return code
    }

    /// One bundle per language, looked up once; strings are read from any
    /// thread, so the cache is behind a lock.
    nonisolated(unsafe) private static var bundles: [String: Bundle] = [:]
    private static let lock = NSLock()

    static var bundle: Bundle {
        guard let code = override else { return .main }
        lock.lock(); defer { lock.unlock() }
        if let cached = bundles[code] { return cached }
        let found = Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        bundles[code] = found
        return found
    }

    /// Language codes to try in order: the picked one, else the iPhone's.
    static var preferred: [String] {
        if let code = override { return [code] }
        return Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode?.identifier }
    }

    /// Numbers formatted for the picked language ("45 %" in French), with
    /// the iPhone's region when no language is picked.
    static var locale: Locale {
        override.map { Locale(identifier: $0) } ?? .current
    }
}

extension Double {
    /// A 0...1 fraction as a whole percentage in the app's language ("45%",
    /// "45 %" in French), rounded down so 99.6% never reads as done.
    var percentText: String {
        let whole = Swift.min(Swift.max((self * 100).rounded(.down), 0), 100) / 100
        return whole.formatted(.percent.precision(.fractionLength(0)).locale(AppLanguage.locale))
    }
}

/// What VoiceOver says for the app's shorthand.
enum Spoken {
    /// "12/33" as "12 of 33", in every count inside `text`.
    static func counts(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"(\d+)\s*/\s*(\d+)"#) else { return text }
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(match.range, in: result),
                  let done = Range(match.range(at: 1), in: text).flatMap({ Int(text[$0]) }),
                  let total = Range(match.range(at: 2), in: text).flatMap({ Int(text[$0]) }) else { continue }
            result.replaceSubrange(whole, with: String(format: "ct.a11y.count".localized(), done, total))
        }
        return result
    }
}

/// Multiplayer, Warzone and DMZ as switches, for picking the modes you
/// play. One always stays on. A picked mode is filled in its colour with a
/// tick; one left out is a dim outline with an empty circle, so the two
/// can't be mistaken for each other. A mode the data hides for now
/// (Warzone until Season 1) gets no switch. Where the app opens is the
/// home title's mode, so there's no separate choice for it here.
struct PlayedModesPicker: View {
    @AppStorage(AppMode.playedKey) private var playedRaw = ""
    @EnvironmentObject private var viewModel: TrackerViewModel

    var body: some View {
        let played = AppMode.played(playedRaw)
        let offered = AppMode.allCases.filter { viewModel.modes[$0.rawValue]?.hidden != true }
        // Side by side while every name fits whole; one under another at
        // the larger text sizes, rather than "Multipl…"
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                ForEach(offered) { mode in
                    chip(mode, on: played.contains(mode), stacked: false)
                }
            }
            VStack(spacing: 8) {
                ForEach(offered) { mode in
                    chip(mode, on: played.contains(mode), stacked: true)
                }
            }
        }
        .animation(.snappy, value: playedRaw)
    }

    private func chip(_ mode: AppMode, on: Bool, stacked: Bool) -> some View {
        Button {
            let next = AppMode.toggling(mode, in: playedRaw)
            if next != playedRaw { Haptics.light(); playedRaw = next }
        } label: {
            let name = Text(mode.displayName)
                .scaledFont(12, weight: .bold)
                .lineLimit(1)
            Group {
                if stacked {
                    HStack(spacing: 10) {
                        ModeIcon(mode, size: 17)
                        name.minimumScaleFactor(0.8)
                    }
                    .padding(.horizontal, 28)
                } else {
                    VStack(spacing: 5) {
                        ModeIcon(mode, size: 17)
                        // Its whole width, clear of the tick in the corner
                        name.fixedSize().padding(.horizontal, 10)
                    }
                }
            }
            .foregroundStyle(on ? mode.accent : Color.appInkMuted.opacity(0.7))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14).fill(on ? mode.accent.opacity(0.18) : Color.clear))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(on ? mode.accent : Color.appInkMuted.opacity(0.3),
                                  style: StrokeStyle(lineWidth: on ? 2 : 1, dash: on ? [] : [4, 3]))
            )
            .overlay(alignment: .topTrailing) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(on ? mode.accent : Color.appInkMuted.opacity(0.5))
                    .padding(6)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("mode.\(mode.rawValue)")
    }
}

/// A camo name rendered in its own shifting multi-color gradient instead of
/// flat text — the in-game Mastery camos are animated metallic/holographic
/// finishes, so a static swatch undersells them.
///
/// Painted directly as the text's `foregroundStyle` (never masked), driven by
/// `TimelineView(.animation)` recomputing the gradient from wall-clock time
/// every frame — not SwiftUI's `withAnimation` interpolation. That sidesteps
/// the bug the mask+offset version had: mask alignment doesn't track an
/// offset view's *painted* position, only its layout frame, so the sliding
/// gradient would drift out from under the mask and the text would flash
/// transparent. Painting the gradient straight onto the text glyphs means
/// there's no separate mask to lose alignment with — some blend of the
/// gradient always covers 100% of the text every frame.
struct AnimatedGradientText: View {
    let text: String
    let colors: [Color]
    /// Set at this size in the title face, or in the system font at
    /// `weight`, scaling with Dynamic Type either way (see `ScaledType`).
    var size: CGFloat = 16
    var weight: Font.Weight? = nil
    var period: Double = 3.2
    /// Glow the text in its own base color — this is the real sibling
    /// trackers' actual technique for a "special" title (BO7 Camo Tracker's
    /// unlock modal uses a solid gold `textShadowColor`/`textShadowRadius`
    /// glow, not a moving gradient), so pairing it with the shimmer here
    /// keeps this aligned with that family's look rather than a from-scratch
    /// invention.
    var glow = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func gradient(phase: Double) -> LinearGradient {
        // Stops slide together by `phase` (‑0.5…0.5, a smooth sine ping-pong)
        // and clamp at the edges rather than wrap, so there's never a seam —
        // worst case the sweep briefly rests on a single edge color, it never
        // has a gap.
        let count = max(colors.count - 1, 1)
        let stops = colors.enumerated().map { index, color in
            Gradient.Stop(color: color, location: min(1, max(0, Double(index) / Double(count) + phase)))
        }
        return LinearGradient(gradient: Gradient(stops: stops), startPoint: .leading, endPoint: .trailing)
    }

    @ViewBuilder
    private func sized(_ text: Text) -> some View {
        if let weight {
            text.scaledFont(size, weight: weight)
        } else {
            text.hitmarkerFont(size)
        }
    }

    private func styled(_ text: Text, phase: Double) -> some View {
        sized(text)
            .foregroundStyle(gradient(phase: phase))
            .shadow(color: glow ? (colors.first ?? .clear).opacity(0.75) : .clear, radius: 6)
    }

    var body: some View {
        if reduceMotion {
            styled(Text(text), phase: 0)
        } else {
            TimelineView(.animation) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let phase = 0.5 * sin(t / period * 2 * .pi)
                styled(Text(text), phase: phase)
            }
        }
    }
}

/// A one-shot confetti burst from the top of its bounds — real, concrete
/// inspiration pulled from the sibling BO7 Camo Tracker app's own unlock
/// celebration (`react-native-confetti-cannon`), reimplemented natively here
/// with `Canvas` + `TimelineView` since there's no equivalent SwiftUI
/// package already in this project. Colored from the camo that was just
/// earned instead of a generic rainbow, so it reads as *that* camo's moment.
struct ConfettiBurst: View {
    let colors: [Color]
    var pieceCount: Int = 28
    var lifespan: Double = 1.5

    private struct Piece {
        let color: Color
        let angle: Double
        let speed: Double
        let rotationSpeed: Double
        let size: CGFloat
        let drift: Double
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pieces: [Piece] = []
    @State private var startDate = Date()

    var body: some View {
        if reduceMotion {
            Color.clear
        } else {
            TimelineView(.animation) { context in
                let elapsed = context.date.timeIntervalSince(startDate)
                Canvas { ctx, size in
                    guard elapsed < lifespan else { return }
                    let origin = CGPoint(x: size.width / 2, y: 0)
                    for piece in pieces {
                        let vx = cos(piece.angle) * piece.speed
                        let vy = sin(piece.angle) * piece.speed
                        let x = origin.x + vx * elapsed + piece.drift * elapsed
                        let y = origin.y + vy * elapsed + 0.5 * 380 * elapsed * elapsed
                        let rect = CGRect(x: -piece.size / 2, y: -piece.size / 4, width: piece.size, height: piece.size / 2)
                        var transform = CGAffineTransform(translationX: x, y: y)
                        transform = transform.rotated(by: piece.rotationSpeed * elapsed)
                        var context2 = ctx
                        context2.opacity = max(0, 1 - elapsed / lifespan)
                        context2.fill(Path(roundedRect: rect, cornerRadius: 1).applying(transform), with: .color(piece.color))
                    }
                }
            }
            .allowsHitTesting(false)
            .onAppear {
                startDate = Date()
                pieces = (0..<pieceCount).map { _ in
                    Piece(
                        color: colors.randomElement() ?? .camoGold,
                        angle: Double.random(in: (.pi * 0.15)...(.pi * 0.85)),
                        speed: Double.random(in: 110...240),
                        rotationSpeed: Double.random(in: -6...6),
                        size: CGFloat.random(in: 5...9),
                        drift: Double.random(in: -40...40)
                    )
                }
            }
        }
    }
}

/// Weapon thumbnails — same `AsyncImage` + graceful-fallback pattern the BO2
/// app already uses, just themed with an app-token background instead of a
/// hardcoded color. A `nil` or unreachable URL falls straight to the
/// placeholder icon rather than showing a broken image.
struct WeaponThumbnail: View {
    let urlString: String?
    let size: CGFloat

    /// The official render art is a wide cutout that runs edge-to-edge in a
    /// square frame — an inset keeps it from touching the tile's rounded
    /// corners, matching `WeaponHeroImage`'s own padding.
    var inset: CGFloat? = nil
    /// The weapon's class, so a gun without its picture shows its class's
    /// silhouette rather than a generic scope.
    var category: WeaponCategory? = nil

    private var url: URL? { urlString.flatMap(URL.init(string:)) }

    var body: some View {
        CachedAsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image.resizable().aspectRatio(contentMode: .fit).padding(inset ?? size * 0.14)
            default:
                WeaponPlaceholder(category: category, height: size * 0.3, maxWidth: size * 0.72, symbolSize: size * 0.4)
            }
        }
        .frame(width: size, height: size)
        .background(Color.appSurface2)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2))
    }
}

/// What a weapon tile shows until (or instead of) its picture: its class's
/// silhouette, or a scope when the class has no drawing.
private struct WeaponPlaceholder: View {
    let category: WeaponCategory?
    let height: CGFloat
    let maxWidth: CGFloat
    let symbolSize: CGFloat

    var body: some View {
        Group {
            if let category, let name = Glyph.className(category),
               let drawn = Glyph.image(name, height: height.rounded(), maxWidth: maxWidth.rounded()) {
                Image(uiImage: drawn)
            } else {
                Image(systemName: "scope").font(.system(size: symbolSize))
            }
        }
        .foregroundStyle(Color.appInkMuted)
    }
}

/// A wide hero banner for the weapon detail screen. The official render art
/// is a wide horizontal cutout (gun lying flat, ~2:1 to ~5:1 aspect ratio) —
/// `WeaponThumbnail`'s square frame either shrinks it to a sliver or crops
/// off the barrel/stock, so the detail screen gets its own container sized
/// to fit the art's actual shape instead.
struct WeaponHeroImage: View {
    let urlString: String?
    var height: CGFloat = 108
    var category: WeaponCategory? = nil

    private var url: URL? { urlString.flatMap(URL.init(string:)) }

    var body: some View {
        CachedAsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image.resizable().aspectRatio(contentMode: .fit).padding(12)
            default:
                WeaponPlaceholder(category: category, height: height * 0.4, maxWidth: height * 1.6, symbolSize: height * 0.32)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(Color.appSurface2)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// Same idea as `WeaponThumbnail`, sized and clipped for a small camo swatch.
/// Press and hold for the picture full size, with its name: a tap still
/// belongs to the row around it.
struct CamoThumbnail: View {
    let urlString: String?
    let size: CGFloat
    var name: String? = nil

    private var url: URL? { urlString.flatMap(URL.init(string:)) }

    var body: some View {
        swatch(size: size)
            .accessibilityElement()
            .accessibilityIdentifier("camo.thumb.\(name ?? "")")
            .pressPeek { CamoPreview(url: url, name: name) }
    }

    private func swatch(size: CGFloat) -> some View {
        CachedAsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image.resizable().aspectRatio(contentMode: .fill)
            default:
                Image(systemName: "paintpalette")
                    .font(.system(size: size * 0.4))
                    .foregroundStyle(Color.appInkMuted)
            }
        }
        .frame(width: size, height: size)
        .background(Color.appSurface2)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.25))
    }
}

/// A camo swatch full size: the press-and-hold preview.
private struct CamoPreview: View {
    let url: URL?
    let name: String?

    var body: some View {
        VStack(spacing: 0) {
            CachedAsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                default:
                    ProgressView()
                }
            }
            .frame(width: 300, height: 300)
            .clipped()
            if let name {
                Text(name)
                    .font(.headline)
                    .foregroundStyle(Color.appInk)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.appSurface)
            }
        }
        .frame(width: 300)
        .accessibilityIdentifier("camo.preview.\(name ?? "")")
    }
}

/// Press and hold for a pop-up anchored to the view: the camo or weapon
/// close up. Not `.contextMenu`: inside a List that attaches to the whole
/// row, so in a row of several (the Prestige camos, an iPad's weapon grid)
/// every one opened the first. A tap still goes to whatever is underneath.
struct PressPeek<Peek: View>: ViewModifier {
    @ViewBuilder let peek: (_ dismiss: @escaping () -> Void) -> Peek
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .onLongPressGesture(minimumDuration: 0.35) {
                Haptics.earned()
                shown = true
            }
            .popover(isPresented: $shown) {
                let view = peek { shown = false }
                if #available(iOS 16.4, *) {
                    view.presentationCompactAdaptation(.popover)
                } else {
                    view
                }
            }
    }
}

extension View {
    func pressPeek<Peek: View>(@ViewBuilder _ peek: @escaping () -> Peek) -> some View {
        modifier(PressPeek { _ in peek() })
    }

    func pressPeek<Peek: View>(@ViewBuilder _ peek: @escaping (_ dismiss: @escaping () -> Void) -> Peek) -> some View {
        modifier(PressPeek(peek: peek))
    }
}

struct ProgressBar: View {
    let fraction: Double
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.appSurface2)
                Capsule().fill(accent).frame(width: max(0, geo.size.width * min(fraction, 1)))
                    .animation(.easeOut(duration: 0.35), value: fraction)
            }
        }
        .frame(height: 4)
    }
}

/// A subtle stroke on top of the existing `appSurface` fill — squared off
/// (tight 8pt radius, not the softer 12pt this used to be) to read as a
/// loadout-menu panel rather than a rounded consumer-app card, matching the
/// in-game Create-a-Class reference. An optional `accent` washes the fill and
/// brightens the border in that color — used for the one card state that's
/// meant to look "equipped" (a weapon that's gone Gold), same idea as that
/// menu's khaki-highlighted selected slot, just in this app's own Gold color
/// instead of inventing a new token for it.
struct BorderedCard: ViewModifier {
    var cornerRadius: CGFloat = 8
    var accent: Color? = nil
    /// A still gradient for the border instead of the flat accent: an
    /// earned camo's own colors on a weapon card. Kept at the accent
    /// border's strength so a list where everything's earned stays calm.
    var borderGradient: [Color]? = nil

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Color.appSurface)
                    .overlay(RoundedRectangle(cornerRadius: cornerRadius).fill(accent?.opacity(0.10) ?? Color.clear))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .strokeBorder(borderStyle, lineWidth: 1)
                    )
            )
    }

    private var borderStyle: AnyShapeStyle {
        if let borderGradient, borderGradient.count > 1 {
            return AnyShapeStyle(LinearGradient(colors: borderGradient, startPoint: .topLeading, endPoint: .bottomTrailing).opacity(0.7))
        }
        return AnyShapeStyle(accent?.opacity(0.55) ?? Color.appInkMuted.opacity(0.25))
    }
}

extension View {
    func borderedCard(cornerRadius: CGFloat = 8, accent: Color? = nil, borderGradient: [Color]? = nil) -> some View {
        modifier(BorderedCard(cornerRadius: cornerRadius, accent: accent, borderGradient: borderGradient))
    }
}

/// A row of small tier pips plus a trailing Mastery diamond per tier — the
/// loadout screen's "○○○○○+◇" ammo-capacity readout, repurposed as a
/// camo-progress glyph: one pip per camo tier for this weapon (filled once
/// that tier is done), then one diamond per Mastery tier this weapon can
/// earn (tier1, tier2 — each lights up in its own tier's color independently
/// once earned, not just the first).
struct CamoPipRow: View {
    struct MasteryTier {
        let achieved: Bool
        let color: Color
    }
    let camos: [ChallengeItem]
    let isComplete: (ChallengeItem) -> Bool
    let filledColor: Color
    let masteryTiers: [MasteryTier]

    /// MW4 has 11 camos a gun before its Completionist diamonds, so a long
    /// row packs tighter to leave the weapon's name its room.
    private var dense: Bool { pips.count > 8 }

    /// One pip a camo, until there are too many for a row (the older games'
    /// hundred a gun): then one a category, or failing that an even share.
    private var pips: [[ChallengeItem]] {
        guard camos.count > 20 else { return camos.map { [$0] } }
        var groups: [[ChallengeItem]] = []
        for camo in camos {
            if let last = groups.indices.last, camo.section != nil,
               groups[last][0].section?.values == camo.section?.values {
                groups[last].append(camo)
            } else {
                groups.append([camo])
            }
        }
        guard groups.count > 20 else { return groups }
        let size = Int((Double(camos.count) / 12).rounded(.up))
        return stride(from: 0, to: camos.count, by: size).map { Array(camos[$0..<min($0 + size, camos.count)]) }
    }

    var body: some View {
        HStack(spacing: dense ? 2 : 3) {
            ForEach(pips.indices, id: \.self) { index in
                let done = pips[index].filter(isComplete).count
                let full = done == pips[index].count
                Circle()
                    // A category part done shows faint
                    .fill(full ? filledColor : done > 0 ? filledColor.opacity(0.35) : Color.clear)
                    .overlay(Circle().strokeBorder(Color.appInkMuted.opacity(0.5), lineWidth: full ? 0 : 1))
                    .frame(width: dense ? 5 : 6, height: dense ? 5 : 6)
                    .scaleEffect(full ? 1 : 0.85)
                    .animation(.spring(response: 0.3, dampingFraction: 0.5), value: done)
            }
            ForEach(masteryTiers.indices, id: \.self) { index in
                let tier = masteryTiers[index]
                Image(systemName: tier.achieved ? "diamond.fill" : "diamond")
                    .font(.system(size: dense ? 7.5 : 9, weight: .bold))
                    .foregroundStyle(tier.achieved ? tier.color : Color.appInkMuted.opacity(0.5))
                    .padding(.leading, index == 0 ? 1 : 0)
                    .animation(.spring(response: 0.3, dampingFraction: 0.5), value: tier.achieved)
            }
        }
    }
}

/// The small circular +/- used by `ChallengeRow`'s inline amount nudges and
/// `WeaponDetailView`'s compact level row. Drawn at `size`, but 44pt to tap
/// (see `hitTarget`), so a thumb on a 22pt circle doesn't miss it.
@MainActor
func stepButton(systemName: String, enabled: Bool, size: CGFloat, accent: Color = .accentMultiplayer, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: systemName)
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(Color.appBackground)
            .frame(width: size, height: size)
            .background(Circle().fill(enabled ? accent : Color.appInkMuted.opacity(0.4)))
            .hitTarget()
    }
    .buttonStyle(.plain)
    .hitTargetSlot(visual: size)
    .disabled(!enabled)
}

extension View {
    /// A 44pt tap target around a small control, taking no more room in the
    /// layout than `visual` did: the extra reaches into the padding and
    /// spacing around it instead of growing the row. Goes on the button's
    /// label; `hitTargetSlot` goes on the button.
    func hitTarget(_ size: CGFloat = 44) -> some View {
        frame(minWidth: size, minHeight: size).contentShape(Rectangle())
    }

    func hitTargetSlot(visual: CGFloat, size: CGFloat = 44) -> some View {
        padding(-max(0, (size - visual) / 2))
    }
}

/// A circular completion meter — the one visual primitive the whole Stats
/// dashboard is built from, so a mode's ring in `StatsView` reads as the
/// same shape as the hero ring on its own tab's `StatSummaryCard`.
struct ProgressRing: View {
    let fraction: Double
    let accent: Color
    var lineWidth: CGFloat = 8
    var size: CGFloat = 64
    var showsPercentage: Bool = true
    /// The ring's stroke once `fraction` reaches (or somehow exceeds) 100% —
    /// a rotating multi-stop sweep instead of a flat stroke, the same
    /// "shimmer means earned" rule every completed camo/badge gets elsewhere
    /// in this app (see `AnimatedGradientText`). Defaults to the generic Gold
    /// trio; pass a specific camo's own `.gradient` when this ring stands for
    /// that particular tier.
    var shimmerColors: [Color] = .gold

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isComplete: Bool { fraction >= 1 }

    private func sweep(angle: Angle) -> AngularGradient {
        AngularGradient(colors: shimmerColors + [shimmerColors[0]], center: .center, angle: angle)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.appSurface2, lineWidth: lineWidth)

            if isComplete {
                if reduceMotion {
                    Circle().stroke(sweep(angle: .zero), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                } else {
                    TimelineView(.animation) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        let angle = Angle.degrees((t / 3.2).truncatingRemainder(dividingBy: 1) * 360)
                        Circle().stroke(sweep(angle: angle), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    }
                }
            } else {
                // `to:` never hits exactly 0 — SwiftUI can render a `trim(to: 0)`
                // stroke as a full circle on some OS versions, so a hair above
                // zero guarantees an empty-looking ring instead of a false-full one.
                Circle()
                    .trim(from: 0, to: max(0.0015, fraction))
                    .stroke(accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.5), value: fraction)
            }

            if showsPercentage {
                Text(fraction.percentText)
                    .font(.system(size: size * 0.22, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.appInk)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(width: size, height: size)
        // A ring is its percentage to VoiceOver; where it sits says what of
        .accessibilityElement(children: .ignore)
        .accessibilityValue(Text(fraction.percentText))
    }
}

/// A bordered stat readout led by a hero completion ring — mirrors the
/// shipped trackers' summary header (e.g. "6/40 Gold · 1/8 Diamond"), now
/// with the overall percentage promoted to the same ring shape `StatsView`
/// uses, instead of just another number in the row.
struct StatSummaryCard: View {
    struct Stat {
        let value: String
        let label: String
        /// When set, `label` renders as a shimmering `AnimatedGradientText`
        /// instead of flat muted text — used for the Mastery-tier-1 stat, so
        /// its camo name reads the same animated way it does everywhere else
        /// that name appears.
        var labelGradient: [Color]? = nil
        /// When set, this column leads with a small percentage ring (and
        /// still shows `value`'s raw "x/y" count underneath) — how close a
        /// tier is to earned, not just the count so far.
        var ringFraction: Double? = nil
        var ringColor: Color? = nil
        /// The ring's own shimmer once it hits 100% — that tier's actual
        /// camo gradient (e.g. Mercurial Drift's pink/orange), not the
        /// generic Gold sweep `ProgressRing` defaults to. Leave `nil` for a
        /// ring that really does mean Gold.
        var ringGradient: [Color]? = nil
        /// Not open yet: a lock in place of the ring, and what it waits for
        /// ("Needs 8 Gold") in place of the count.
        var lockedHint: String? = nil
    }
    /// Omit both (leave `nil`) for a card with no separate leading ring —
    /// used when one of the `stats` columns (e.g. Gold) already carries its
    /// own ring and a second one would just be redundant.
    var heroFraction: Double? = nil
    var heroAccent: Color? = nil
    let stats: [Stat]
    /// Off when embedding this row inside a view that already has its own
    /// `.borderedCard()` — avoids a card nested inside a card.
    var bordered = true
    /// Padding around the row itself — override to 0 when the embedding
    /// view already provides its own outer padding, so this doesn't end up
    /// double-inset relative to that view's other content.
    var horizontalPadding: CGFloat = 12
    var verticalPadding: CGFloat = 14
    /// More than four columns: the row scrolls sideways, four to a screen,
    /// opening with this column in view at the right (the camo being
    /// worked on, past the ones already earned).
    var focus: Int? = nil
    @State private var rowWidth: CGFloat = 0
    private var scrolls: Bool { focus != nil && stats.count > 4 }
    private static let focusAnchor = UnitPoint(x: 0.78, y: 0.5)

    private func spokenValue(_ stat: Stat) -> String {
        if let hint = stat.lockedHint {
            return "\("ct.a11y.locked".localized()), \(Spoken.counts(hint))"
        }
        let count = Spoken.counts(stat.value)
        guard let ring = stat.ringFraction else { return count }
        return "\(ring.percentText), \(count)"
    }

    /// Two lines of a lock hint ("Needs 33" over "Platinum").
    /// Grows with the text, as far as the card's own cap on it, so two
    /// lines still fit at the larger sizes instead of cutting "Platinum".
    private var countHeight: CGFloat {
        ScaledType.size(26, relativeTo: .caption2, maxSize: 26 * 2.5, in: min(dynamicTypeSize, .xxxLarge))
    }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var hasLock: Bool { stats.contains { $0.lockedHint != nil } }
    /// A lock hint's lines: two, or three past the default sizes, where
    /// "Needs 33 Harmonic Break" no longer fits two ("Needs 33 Harmonic Br…").
    private var hintLines: Int { dynamicTypeSize > .large ? 3 : 2 }
    /// The count's slot in every column of a row with a lock, so the labels
    /// under them stay on one line.
    private var hintHeight: CGFloat { countHeight * CGFloat(hintLines) / 2 }

    var body: some View {
        HStack(spacing: 14) {
            if let heroFraction, let heroAccent {
                ProgressRing(fraction: heroFraction, accent: heroAccent, lineWidth: 6, size: 56)
                    .accessibilityLabel(Text("ct.a11y.completion".localized()))

                Rectangle()
                    .fill(Color.appInkMuted.opacity(0.25))
                    .frame(width: 1, height: 34)
            }

            if scrolls {
                // A little under four to a screen, so the next one peeks in
                // at the edge and the row reads as one to swipe
                let width = rowWidth > 0 ? (rowWidth - 3) / 4.4 : 80
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(stats.indices, id: \.self) { index in
                                column(index).frame(width: width).id(index)
                                if index < stats.count - 1 { divider }
                            }
                        }
                        // Inside the scroll view, which clips: the rings
                        // and their shimmer stay whole
                        .padding(.vertical, verticalPadding)
                    }
                    // The camo being worked on towards the right, the one
                    // after it peeking in beyond
                    .onAppear { if let focus { proxy.scrollTo(focus, anchor: Self.focusAnchor) } }
                    .onChange(of: rowWidth) { _ in if let focus { proxy.scrollTo(focus, anchor: Self.focusAnchor) } }
                }
                // Soft edges: there's more either side
                .mask(HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 18)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 18)
                })
                .frame(maxWidth: .infinity)
                .readingWidth($rowWidth)
            } else {
                HStack(spacing: 0) {
                    ForEach(stats.indices, id: \.self) { index in
                        column(index)
                        if index < stats.count - 1 { divider }
                    }
                }
            }
        }
        .padding(.vertical, scrolls ? 0 : verticalPadding)
        .padding(.horizontal, horizontalPadding)
        // Four columns a quarter of the card wide: past the largest
        // standard size "PLATINUM" and "0/33 Harmonic Break" broke
        // mid-word or were cut short. VoiceOver reads each column whole.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .modifier(OptionalBorderedCard(bordered: bordered))
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.appInkMuted.opacity(0.25))
            .frame(width: 1, height: 30)
    }

    private func column(_ index: Int) -> some View {
        VStack(spacing: 4) {
            if let hint = stats[index].lockedHint {
                ZStack {
                    Circle()
                        .stroke(Color.appInkMuted.opacity(0.3), lineWidth: 4)
                    Image(systemName: "lock.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.appInkMuted)
                }
                .frame(width: 40, height: 40)
                // Proportional, not monospaced: "Needs 33 Harmonic
                // Break" then fits a column instead of wrapping cramped
                Text(hint)
                    .scaledFont(10, weight: .semibold)
                    .foregroundStyle(Color.appInkMuted)
                    .multilineTextAlignment(.center)
                    .lineLimit(hintLines)
                    .minimumScaleFactor(0.8)
                    .frame(height: hintHeight)
            } else if let ringFraction = stats[index].ringFraction {
                ProgressRing(
                    fraction: ringFraction,
                    accent: stats[index].ringColor ?? Color.appInk,
                    lineWidth: 4,
                    size: 40,
                    shimmerColors: stats[index].ringGradient ?? .gold
                )
                Text(stats[index].value)
                    .scaledFont(11, weight: .semibold, design: .monospaced)
                    .foregroundStyle(Color.appInk)
                    // Same height as a two-line lock hint, so
                    // every column's label sits on one line
                    .frame(height: hasLock ? hintHeight : nil)
            } else {
                Text(stats[index].value)
                    .scaledFont(17, weight: .bold, design: .monospaced)
                    .foregroundStyle(Color.appInk)
            }
            // Fixed height regardless of wrap ("Gold" vs.
            // "Polyatomic Reforged") so every column's box stays
            // the same size across the row instead of only the
            // tallest label's column looking "right."
            Group {
                if let gradient = stats[index].labelGradient {
                    AnimatedGradientText(text: stats[index].label, colors: gradient, size: 11, weight: .regular)
                } else {
                    Text(stats[index].label)
                        .scaledFont(11)
                        .foregroundStyle(Color.appInkMuted)
                }
            }
            .textCase(.uppercase)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.75)
            .frame(height: countHeight, alignment: .top)
        }
        .frame(maxWidth: .infinity)
        // One stop per column: "Platinum, Locked, Needs 33 Gold" or
        // "Gold, 45%, 15 of 33", not the row's numbers then its names
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(stats[index].label))
        .accessibilityValue(Text(spokenValue(stats[index])))

    }
}

private struct OptionalBorderedCard: ViewModifier {
    let bordered: Bool
    func body(content: Content) -> some View {
        if bordered {
            content.borderedCard()
        } else {
            content
        }
    }
}

/// A 3-node horizontal stepper for a mode's Mastery progression — replaces
/// `StatsView`'s old plain list of Mastery rows with an actual track: nodes
/// connected by a line that lights up as each tier is earned, the same
/// "chain of gates" mental model `TrackerViewModel`'s Mastery logic already
/// enforces (tier2 needs the whole category on tier1, tier3 needs the whole
/// mode on tier2).
struct MasteryTrack: View {
    /// Plain (name, color, gradient) instead of a `MasteryCamo` directly —
    /// the trailing "100%+" node (see `ModeStatsCard`) isn't a real camo at
    /// all, just a flex milestone past the official capstone, so it has no
    /// `MasteryCamo` to point at.
    struct Node {
        let name: String
        let color: Color
        let gradient: [Color]
        let achieved: Bool
        let detail: String
    }
    let nodes: [Node]

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(nodes.indices, id: \.self) { index in
                    nodeCircle(nodes[index])
                        .accessibilityHidden(true)
                    if index < nodes.count - 1 {
                        Rectangle()
                            .fill(nodes[index].achieved ? nodes[index].color.opacity(0.6) : Color.appInkMuted.opacity(0.25))
                            .frame(height: 2)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            HStack(alignment: .top, spacing: 0) {
                ForEach(nodes.indices, id: \.self) { index in
                    nodeLabel(nodes[index])
                        .frame(maxWidth: .infinity)
                }
            }
        }
        // Up to five names side by side: past the largest standard size
        // they broke mid-word ("Platinu / m", "Diverge / nce")
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func nodeCircle(_ node: Node) -> some View {
        ZStack {
            Circle()
                .fill(node.achieved ? node.color : Color.appSurface2)
                .overlay(Circle().strokeBorder(node.color, lineWidth: node.achieved ? 0 : 1.5))
            if node.achieved {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.appBackground)
            }
        }
        .frame(width: 20, height: 20)
    }

    private func nodeLabel(_ node: Node) -> some View {
        VStack(spacing: 2) {
            if node.achieved {
                AnimatedGradientText(text: node.name, colors: node.gradient, size: 10.5, weight: .semibold)
            } else {
                Text(node.name)
                    .scaledFont(10.5, weight: .semibold)
                    .foregroundStyle(Color.appInk)
            }
            Text(node.detail)
                .scaledFont(9.5, design: .monospaced)
                .foregroundStyle(Color.appInkMuted)
        }
        .multilineTextAlignment(.center)
        .lineLimit(2)
        .minimumScaleFactor(0.85)
        // "Platinum, Done, 33 of 33": the node's tick said, not just drawn
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(node.name))
        .accessibilityValue(Text("\((node.achieved ? "ct.a11y.done" : "ct.a11y.not_done").localized()), \(Spoken.counts(node.detail))"))
        .accessibilityAddTraits(node.achieved ? .isSelected : [])
    }
}

/// One row, three ways to log progress — shared by camo challenges and DMZ
/// objectives so both work identically:
/// - tap the circle to instantly mark it done/not done
/// - tap +/- to nudge the amount by one (quick, tactile — matches the
///   shipped trackers' feel)
/// - tap the "N / required" pill itself to type an exact amount in one go
///   (still needed for challenges like "200 kills" — nudging one at a time
///   the whole way there would be painful)
struct ChallengeRow: View {
    let item: ChallengeItem
    let accent: Color
    /// The mode being looked at, whose challenge leads when each mode has
    /// its own (BlackCell).
    var mode: AppMode? = nil
    let amount: Int
    let isDone: Bool
    /// Whether this row is open yet — a base camo opens at its weapon level,
    /// anything else once the tier before it is done (see
    /// `TrackerViewModel.isCamoAvailable`). A locked row shows a lock glyph
    /// instead of a checkbox and can't be toggled or nudged.
    var isAvailable: Bool = true
    /// Overrides the default "Finish the tier above first." locked message —
    /// used by level-gated base camos and by weapon Mastery's tier2 row,
    /// which is gated by a whole category rather than the row above it.
    var lockedReason: String? = nil
    /// When set and `isDone`, the title shimmers through these colors
    /// instead of sitting in flat text — used by weapon Mastery rows, not
    /// the plain per-weapon camo tiers, same "shimmer means earned" rule as
    /// everywhere else this appears.
    var titleGradient: [Color]? = nil
    /// The line under the name for a camo with no challenge sentence, once
    /// it's open ("Earned at weapon level 12.").
    var detail: String? = nil
    /// When it was earned, shown under a done row ("Unlocked 12 Nov").
    var earnedOn: UnlockDate? = nil
    /// How long it took, after the date ("· in 6 days").
    var took: UnlockDuration? = nil
    /// On a running count with camos after this one: the last of them and
    /// its number. Typing a total in earns everything up to it.
    var sharedEnd: (name: String, amount: Int)? = nil
    let onToggle: () -> Void
    let onSetAmount: (Int) -> Void

    private var earnedText: String? {
        guard isDone, let earnedOn else { return nil }
        let day = String(format: "ct.ui.earned_on".localized(), earnedOn.text)
        guard let took = took?.text else { return day }
        return day + " · " + String(format: "ct.ui.took".localized(), took)
    }

    @State private var showAmountEntry = false
    @State private var amountText = ""
    /// Set in Customise: a locked camo shows its challenge as well as what
    /// unlocks it, rather than only what unlocks it.
    @AppStorage(ChallengeRow.showLockedKey) private var showLockedChallenges = false
    static let showLockedKey = "mw4_show_locked_challenges"
    /// Quick tick: every challenge is one tap, no counter.
    @AppStorage(TrackerViewModel.quickTickKey) private var quickTick = false

    private var hasCounter: Bool { !quickTick && (item.requirement?.amount ?? 0) > 1 }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onToggle) {
                Image(systemName: isDone ? "checkmark.circle.fill" : (isAvailable ? "circle" : "lock.fill"))
                    .font(.system(size: isAvailable ? 21 : 17))
                    .foregroundStyle(isDone ? accent : Color.appInkMuted.opacity(isAvailable ? 1 : 0.5))
                    .frame(width: 21, height: 21)
                    // 44pt to tap, so a near miss on a counter camo's tick
                    // still ticks it; laid out at the glyph's size
                    .hitTarget()
            }
            .buttonStyle(.plain)
            .hitTargetSlot(visual: 21)
            .disabled(!isAvailable)

            if item.imageURL != nil {
                CamoThumbnail(urlString: item.imageURL, size: 34, name: item.name.resolved())
                    .opacity(isAvailable ? 1 : 0.4)
            }

            VStack(alignment: .leading, spacing: 4) {
                if isDone, let titleGradient {
                    AnimatedGradientText(text: item.name.resolved(), colors: titleGradient, size: 15)
                } else {
                    Text(item.name.resolved())
                        .hitmarkerFont(15)
                        .foregroundStyle(isAvailable ? Color.appInk : Color.appInkMuted)
                }
                if let requirement = item.requirement {
                    if isAvailable || showLockedChallenges {
                        if let byMode = requirement.byMode, !byMode.isEmpty {
                            ModeChallengeList(lead: requirement.lead, challenges: byMode, current: mode)
                        } else {
                            Text(requirement.description.resolved())
                                .scaledFont(13)
                                .foregroundStyle(Color.appInkMuted)
                        }
                    }
                    if !isAvailable {
                        // With the challenge shown too, what unlocks it sits
                        // under it with a small lock.
                        Group {
                            if showLockedChallenges {
                                Text("\(Image(systemName: "lock.fill")) \(lockedReason ?? "mw4.ui.locked".localized())")
                                    .scaledFont(11.5)
                            } else {
                                Text(lockedReason ?? "mw4.ui.locked".localized())
                                    .scaledFont(13)
                            }
                        }
                        .foregroundStyle(Color.appInkMuted.opacity(showLockedChallenges ? 0.75 : 1))
                    }
                } else if let line = isAvailable ? detail : lockedReason {
                    // No challenge to describe: say what opens it while
                    // locked, and how it was earned once open.
                    Text(line)
                        .scaledFont(13)
                        .foregroundStyle(Color.appInkMuted)
                }
                if let earnedText {
                    Text(earnedText)
                        .scaledFont(11.5, weight: .medium)
                        .foregroundStyle(accent.opacity(0.85))
                }
                // At the accessibility text sizes the −/+ go under the
                // challenge, so a long name keeps the row's width
                if stacksCounter { counter }
            }

            Spacer(minLength: 8)

            if !stacksCounter { counter }
        }
        .padding(.vertical, 5)
        // The whole card ticks a tick-box camo. A camo with a counter is
        // left to its tick box, −/+ and count, so a stray tap on the card
        // can't max it out; those buttons take their own taps first.
        .contentShape(Rectangle())
        .onTapGesture {
            if isAvailable, !hasCounter { onToggle() }
        }
        .alert("mw4.ui.set_amount.title".localized(), isPresented: $showAmountEntry) {
            TextField("mw4.ui.set_amount.field".localized(), text: $amountText)
                .keyboardType(.numberPad)
            Button("mw4.ui.cancel".localized(), role: .cancel) {}
            Button("mw4.ui.save".localized()) {
                if let value = Int(amountText) { onSetAmount(value) }
            }
        } message: {
            if let sharedEnd {
                Text(String(format: "ct.set_amount.shared".localized(), sharedEnd.name, sharedEnd.amount))
            } else if let requirement = item.requirement {
                Text(String(format: "mw4.ui.set_amount.message".localized(), requirement.amount))
            }
        }
        .preference(key: EarnedGradientKey.self, value: isDone ? titleGradient : nil)
        // One VoiceOver stop per camo: its name, then whether it's done, its
        // challenge and its count. Activating it ticks it, swiping up or down
        // nudges a counter, and the exact amount is an action, rather than a
        // row of "circle", "Remove", "12/150", "Add" with no camo named.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(item.name.resolved()))
        .accessibilityValue(Text(accessibilityState))
        .accessibilityAddTraits(isAvailable ? .isButton : [])
        .accessibilityAddTraits(isDone ? .isSelected : [])
        .accessibilityIdentifier("tick.\(item.name.resolved())")
        .accessibilityAction { if isAvailable { onToggle() } }
        .accessibilityCounter(showsCounter, increment: { nudge(by: 1) }, decrement: { nudge(by: -1) })
        .accessibilityActions {
            if showsCounter {
                Button("mw4.ui.set_amount.title".localized()) {
                    amountText = "\(amount)"
                    showAmountEntry = true
                }
            }
        }
    }

    private var stacksCounter: Bool { dynamicTypeSize.isAccessibilitySize }

    @ViewBuilder private var counter: some View {
        // Done is done (here or in another mode): the tick says it, no count
        if let requirement = item.requirement, hasCounter, isAvailable, !isDone {
            HStack(spacing: 6) {
                stepButton(systemName: "minus", enabled: amount > 0, size: 22, accent: accent) {
                    onSetAmount(max(0, amount - 1))
                }
                Button {
                    amountText = "\(amount)"
                    showAmountEntry = true
                } label: {
                    // The pencil says the count can be typed in
                    (Text("\(amount)/\(requirement.amount) ")
                     + Text(Image(systemName: "pencil")).font(.system(size: 9, weight: .semibold)))
                        .scaledFont(12.5, design: .monospaced)
                        .foregroundStyle(Color.appInkMuted)
                        // The count never wraps; the description beside it gives way.
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.appSurface2))
                }
                .buttonStyle(.plain)
                stepButton(systemName: "plus", enabled: amount < requirement.amount, size: 22, accent: accent) {
                    onSetAmount(min(requirement.amount, amount + 1))
                }
            }
        }
    }

    /// Whether the −/+ and count are on screen.
    private var showsCounter: Bool { item.requirement != nil && hasCounter && isAvailable && !isDone }

    private func nudge(by step: Int) {
        guard let required = item.requirement?.amount else { return }
        onSetAmount(min(required, max(0, amount + step)))
    }

    /// "Done", or "Not done, Get 10 kills, 6 of 10", or "Locked, Finish the
    /// tier above first."
    private var accessibilityState: String {
        var parts = [(isDone ? "ct.a11y.done" : isAvailable ? "ct.a11y.not_done" : "ct.a11y.locked").localized()]
        if let requirement = item.requirement {
            if isAvailable || showLockedChallenges { parts.append(requirement.description.resolved()) }
            if !isAvailable { parts.append(lockedReason ?? "mw4.ui.locked".localized()) }
            if showsCounter {
                parts.append(String(format: "ct.a11y.count".localized(), amount, requirement.amount))
            }
        } else if let line = isAvailable ? detail : lockedReason {
            parts.append(line)
        }
        if let earnedText { parts.append(earnedText) }
        return parts.joined(separator: ", ")
    }
}

extension TimeInterval {
    /// "6 days" or "5 hours": how long something took, in its largest unit.
    var tookText: String? {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 1
        formatter.allowedUnits = self >= 86_400 ? [.day] : self >= 3_600 ? [.hour] : [.minute]
        return formatter.string(from: self)
    }
}

extension UnlockDate {
    /// "12 Nov", "~12 Nov" for an estimate, "by 2 Nov" when it was only
    /// known to be done by then.
    var text: String {
        switch kind {
        case .exact: return date.earnedDayText
        case .estimate: return "~" + date.earnedDayText
        case .onOrBefore: return String(format: "ct.ui.by_date".localized(), date.earnedDayText)
        }
    }
}

extension UnlockDuration {
    /// "6 days", or "~6 days" from an estimate.
    var text: String? { seconds.tookText.map { estimate ? "~" + $0 : $0 } }
}

extension Date {
    /// "12 Nov", or "12 Nov 2025" outside this year, in the reader's own
    /// order: when a camo was earned.
    var earnedDayText: String {
        let sameYear = Calendar.current.isDate(self, equalTo: .now, toGranularity: .year)
        return formatted(sameYear ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year())
    }
}

extension View {
    /// Swipe up or down with VoiceOver to step a count, when there is one.
    @ViewBuilder
    func accessibilityCounter(_ enabled: Bool, increment: @escaping () -> Void,
                              decrement: @escaping () -> Void) -> some View {
        if enabled {
            accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: increment()
                case .decrement: decrement()
                @unknown default: break
                }
            }
        } else {
            self
        }
    }
}

/// Customise > Card outlines: which earned camo colors a weapon card's
/// border, Prestige or Completionist first, or no colored borders at all.
enum CardOutline: String, CaseIterable {
    case prestige, completionist, off
    static let key = "mw4_card_outline"
    var titleKey: String { "mw4.ui.card_outline.\(rawValue)" }
}

/// An earned camo's colors, passed up from its row so the tile around it
/// can draw its border in them.
struct EarnedGradientKey: PreferenceKey {
    static let defaultValue: [Color]? = nil
    static func reduce(value: inout [Color]?, nextValue: () -> [Color]?) {
        value = value ?? nextValue()
    }
}

/// "Acquired by: Level 9" (or "Acquired by: Default" for a weapon with no
/// level gate) — the same label+value framing everywhere a weapon's unlock
/// condition shows up, instead of dropping the raw network sentence
/// ("Unlock at level 9.") straight into the UI unlabeled.
struct AcquiredByLabel: View {
    let weapon: WeaponEntry
    var size: CGFloat = 12.5
    var color: Color = .appInkMuted

    var body: some View {
        Text(text)
            .scaledFont(size)
            .foregroundStyle(color)
    }

    private var text: String {
        if let level = weapon.unlockLevel {
            String(format: "mw4.ui.acquired_by_level".localized(), level)
        } else if weapon.acquiredBy == "battlePass" {
            "mw4.ui.acquired_by_battle_pass".localized()
        } else if weapon.acquiredBy == "event" {
            "mw4.ui.acquired_by_event".localized()
        } else if weapon.acquiredBy == "armory" {
            "mw4.ui.acquired_by_armory".localized()
        } else if weapon.acquiredBy == "challenge", let how = weapon.unlockRequirement?.resolved(), !how.isEmpty {
            how
        } else {
            "mw4.ui.acquired_by_default".localized()
        }
    }
}

// MARK: - Filter/Sort

/// Shared sort vocabulary for every list page (categories, weapons,
/// objectives) — not every page offers every case (only `WeaponListView`
/// offers `.level`), each page just passes the subset it supports as
/// `FilterSortMenu.options`.
enum ProgressSort: String, CaseIterable, Hashable {
    case natural, alphabetical, progressDesc, progressAsc, level
    /// Weapons only: the closest open challenge first (see `nextCamoFraction`).
    case closest

    var label: String {
        switch self {
        case .natural: return "mw4.ui.sort.default".localized()
        case .alphabetical: return "mw4.ui.sort.alphabetical".localized()
        case .progressDesc: return "mw4.ui.sort.progress_desc".localized()
        case .progressAsc: return "mw4.ui.sort.progress_asc".localized()
        case .level: return "mw4.ui.sort.level".localized()
        case .closest: return "ct.sort.closest".localized()
        }
    }
}

/// Shared completion-status filter — "Gold" for weapons, "every weapon in
/// the category" for categories, "every leaf" for objectives, but the same
/// three-state idea everywhere, matching the sibling BO7 Camo Tracker app's
/// own tap-to-cycle Type filter.
enum CompletionFilter: String, CaseIterable, Hashable {
    case all, incomplete, complete

    var label: String {
        switch self {
        case .all: return "mw4.ui.filter.all".localized()
        case .incomplete: return "mw4.ui.filter.incomplete".localized()
        case .complete: return "mw4.ui.filter.complete".localized()
        }
    }
}

/// What a weapon list can be narrowed to. A superset of `CompletionFilter`
/// (same raw values for the first three, so a saved choice carries over),
/// with the camo track's stages and "ready to grind" on top.
enum WeaponFilter: String, CaseIterable, Hashable {
    case all, incomplete, complete
    /// No camos and no Completionist camo yet.
    case notStarted
    /// Something open to work on now: a Special camo or Completionist
    /// challenge unlocked but not done. Military camos don't count, since
    /// those are just playing the weapon.
    case ready
    /// The closest open challenge is three-quarters done or more.
    case almostThere
    case onMilitary, onSpecial, inCompletionist
    /// Working towards that Completionist camo: the one before it earned
    /// (its camo list, for the first), this one not yet. "On Harmonic
    /// Break" is every weapon with Platinum still to get Harmonic Break.
    case onStep0, onStep1, onStep2
    case hasFinal

    /// The step an `onStep` filter is for.
    var step: Int? {
        switch self {
        case .onStep0: return 0
        case .onStep1: return 1
        case .onStep2: return 2
        default: return nil
        }
    }

    /// The filters for a mode with `steps` Completionist camos before the final one.
    static func options(steps: Int) -> [WeaponFilter] {
        allCases.filter { $0.step.map { $0 < steps } ?? true }
    }

    func label(mode: AppMode) -> String {
        switch self {
        case .all: return "mw4.ui.filter.all".localized()
        case .incomplete: return "ct.filter.camos_to_earn".localized()
        case .complete: return "ct.filter.all_camos".localized()
        case .notStarted: return "ct.filter.not_started".localized()
        case .ready: return "mw4.ui.filter.ready".localized()
        case .almostThere: return "ct.filter.almost_there".localized()
        case .onMilitary: return "mw4.ui.filter.on_military".localized()
        case .onSpecial: return "mw4.ui.filter.on_special".localized()
        case .inCompletionist: return "mw4.ui.filter.in_completionist".localized()
        case .onStep0, .onStep1, .onStep2:
            let steps = mode.completionist.steps
            let step = self.step ?? 0
            return String(format: "mw4.ui.filter.on_step".localized(), step < steps.count ? steps[step].name : "")
        case .hasFinal: return String(format: "mw4.ui.filter.has_final".localized(), mode.lastCompletionist.name)
        }
    }

    /// The menu's heading this filter sits under.
    var section: String {
        switch self {
        case .all, .incomplete, .complete, .notStarted: return "ct.filter.section.show".localized()
        case .ready, .almostThere: return "ct.filter.section.next".localized()
        case .onMilitary, .onSpecial, .inCompletionist: return "ct.filter.section.stage".localized()
        case .onStep0, .onStep1, .onStep2, .hasFinal: return "ct.filter.section.completionist".localized()
        }
    }

    /// A line under it in the menu saying what it keeps.
    func hint(mode: AppMode) -> String? {
        switch self {
        case .all: return nil
        case .incomplete: return "ct.filter.hint.incomplete".localized()
        case .complete: return "ct.filter.hint.complete".localized()
        case .notStarted: return "ct.filter.hint.not_started".localized()
        case .ready: return "ct.filter.hint.ready".localized()
        case .almostThere: return "ct.filter.hint.almost_there".localized()
        case .onMilitary: return "ct.filter.hint.on_military".localized()
        case .onSpecial: return "ct.filter.hint.on_special".localized()
        case .inCompletionist: return "ct.filter.hint.in_completionist".localized()
        case .onStep0, .onStep1, .onStep2:
            let steps = mode.completionist.steps
            let step = self.step ?? 0
            guard step < steps.count else { return nil }
            return step == 0 ? "ct.filter.hint.on_first_step".localized()
                             : String(format: "ct.filter.hint.on_step".localized(), steps[step - 1].name)
        case .hasFinal: return "ct.filter.hint.has_final".localized()
        }
    }
}

/// A labeled control that opens the standard iOS menu of choices on tap —
/// a `Picker` inside a `Menu` gets the system's own checkmarked dropdown
/// list for free (the same furniture Files/Photos use for their Sort menus),
/// styled to match this app's bordered-capsule pills. Picking a new option
/// is a single tap from the label, not a cycle through every other option
/// first.
struct FilterSortMenu<T: Hashable>: View {
    let title: String
    let options: [T]
    let label: (T) -> String
    var accent: Color = .appInk
    @Binding var selection: T
    /// Headings: options in a row with the same one are grouped under it.
    var section: ((T) -> String)? = nil
    /// A line under an option saying what it does.
    var hint: ((T) -> String?)? = nil

    private var groups: [(title: String, options: [T])] {
        guard let section else { return [("", options)] }
        var out: [(title: String, options: [T])] = []
        for option in options {
            let title = section(option)
            if out.last?.title == title { out[out.count - 1].options.append(option) } else { out.append((title, [option])) }
        }
        return out
    }

    var body: some View {
        // What it is and what it's set to in the one pill ("Sort  Default"),
        // not a capitals label over it
        Menu {
            // Toggles rather than a Picker: a menu's Picker drops section
            // headings and subtitles; a Toggle keeps both, ticked on the left
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                Section {
                    ForEach(group.options, id: \.self) { option in
                        Toggle(isOn: Binding(get: { selection == option }, set: { on in
                            guard on, option != selection else { return }
                            Haptics.step()
                            selection = option
                        })) {
                            Text(label(option))
                            if let line = hint?(option) { Text(line) }
                        }
                    }
                } header: {
                    if !group.title.isEmpty { Text(group.title) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .foregroundStyle(Color.appInkMuted)
                Text(label(selection))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(accent)
            }
            .scaledFont(13, weight: .semibold)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(Capsule().fill(Color.appSurface))
            .overlay(Capsule().strokeBorder(Color.appSurface2, lineWidth: 1))
        }
        .accessibilityLabel("\(title): \(label(selection))")
    }
}

/// Centered placeholder row for when a filter leaves nothing to show.
struct FilterEmptyRow: View {
    var text = "mw4.ui.filter.empty".localized()
    var body: some View {
        Text(text)
            .scaledFont(13)
            .foregroundStyle(Color.appInkMuted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
    }
}

/// A transient top banner for a Gold/Diamond crossing (see `Suggestions.swift`).
struct MilestoneBannerView: View {
    let banner: MilestoneBanner
    /// Shows a Share button, which opens the milestone's share card.
    var onShare: (() -> Void)? = nil
    /// A camo app icon this milestone earned, with a button to use it.
    var icon: AppIconChoice? = nil
    /// "In use" once picked from here.
    var iconInUse = false
    var onIcon: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: banner.icon)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(banner.titleGradient.first ?? .camoGold)
                .accessibilityHidden(true)
            AnimatedGradientText(text: banner.title, colors: banner.titleGradient, size: 16)
            Text(banner.subtitle)
                .scaledFont(12.5)
                .foregroundStyle(Color.appInkMuted)
            if onShare != nil || icon != nil {
                HStack(spacing: 8) {
                    if let onShare {
                        Button(action: onShare) {
                            pill(Label("mw4.ui.share.button".localized(), systemImage: "square.and.arrow.up"))
                        }
                        .buttonStyle(.plain)
                    }
                    // The camo's app icon, earned with it: one tap to use it
                    if let icon, let onIcon {
                        Button(action: onIcon) {
                            pill(HStack(spacing: 6) {
                                Image(icon.previewName)
                                    .resizable()
                                    .frame(width: 18, height: 18)
                                    .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                                Text((iconInUse ? "mw4.ui.app_icon.in_use" : "ct.icon_unlock.use").localized())
                            })
                        }
                        .buttonStyle(.plain)
                        .disabled(iconInUse)
                        .accessibilityLabel(String(format: "ct.icon_unlock.use_named".localized(), icon.title))
                    }
                }
                .padding(.top, 6)
            }
        }
        .foregroundStyle(Color.appInk)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.appSurface2))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(
                    LinearGradient(colors: banner.titleGradient, startPoint: .leading, endPoint: .trailing).opacity(0.6),
                    lineWidth: 1.5
                )
        )
        .padding(.horizontal, 24)
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        // Earning Gold or a milestone is said as well as shown
        .onAppear {
            UIAccessibility.post(notification: .announcement, argument: "\(banner.title). \(banner.subtitle)")
        }
    }

    private func pill(_ content: some View) -> some View {
        content
            .scaledFont(12.5, weight: .semibold)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Capsule().fill((banner.titleGradient.first ?? .camoGold).opacity(0.22)))
            .overlay(Capsule().strokeBorder((banner.titleGradient.first ?? .camoGold).opacity(0.6), lineWidth: 1))
    }
}


// MARK: - Wide layouts (iPad)

/// How many cards sit side by side at a given width: one on a phone, two on
/// an iPad in portrait or an unfolded iPhone Duo (about 670pt upright), three
/// once there is room (an iPad in landscape).
enum WideLayout {
    static func columns(for width: CGFloat) -> Int {
        width >= 1150 ? 3 : (width >= 600 ? 2 : 1)
    }
}

extension View {
    /// Keeps `width` in step with the width this view is given, so a screen
    /// can pick its column count without wrapping itself in a GeometryReader.
    func readingWidth(_ width: Binding<CGFloat>) -> some View {
        background(GeometryReader { proxy in
            Color.clear
                .onAppear { width.wrappedValue = proxy.size.width }
                .onChange(of: proxy.size.width) { width.wrappedValue = $0 }
        })
    }
}

/// Pushes a route onto the current tab's navigation stack. `ContentView`
/// supplies it; grid cards use it because several `NavigationLink`s sharing
/// one List row all fire on a single tap.
private struct PushRouteKey: EnvironmentKey {
    static let defaultValue: (@MainActor (Route) -> Void)? = nil
}

extension EnvironmentValues {
    var pushRoute: (@MainActor (Route) -> Void)? {
        get { self[PushRouteKey.self] }
        set { self[PushRouteKey.self] = newValue }
    }
}

/// A run of cards inside a `List`. With one column it is exactly the phone
/// layout: a `NavigationLink` row per card. With more, each row holds
/// `columns` cards side by side, each its own button, so an iPad shows a
/// grid instead of one card stretched edge to edge.
struct CardGrid<Item: Identifiable, Card: View>: View {
    let items: [Item]
    let columns: Int
    /// One card to a row even in a grid, for a card that stands alone (the
    /// pinned weapon). It still gets the grid's plain look, with no
    /// disclosure chevron, so its edge lines up with the cards below it.
    var fillsRow = false
    let route: (Item) -> Route
    @ViewBuilder let card: (Item) -> Card
    @Environment(\.pushRoute) private var pushRoute

    private static var insets: EdgeInsets { EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12) }

    var body: some View {
        let perRow = fillsRow ? 1 : columns
        if let pushRoute, columns <= 1 {
            // A button rather than a hidden link behind the card: the card's
            // press-and-hold quick look would otherwise swallow the tap
            ForEach(items) { item in
                Button {
                    pushRoute(route(item))
                } label: {
                    card(item)
                }
                .buttonStyle(.plain)
                .listRowInsets(Self.insets)
                .listRowBackground(Color.clear)
            }
        } else if columns <= 1 || pushRoute == nil {
            ForEach(items) { item in
                // The link sits behind the card, hidden: a visible one gets
                // the system chevron, outside the card's own border
                card(item)
                    .background { NavigationLink(value: route(item)) { EmptyView() }.opacity(0) }
                    .listRowInsets(Self.insets)
                    .listRowBackground(Color.clear)
            }
        } else {
            ForEach(Array(stride(from: 0, to: items.count, by: perRow)), id: \.self) { start in
                HStack(alignment: .top, spacing: 12) {
                    ForEach(0..<perRow, id: \.self) { offset in
                        if start + offset < items.count {
                            let item = items[start + offset]
                            Button {
                                pushRoute?(route(item))
                            } label: {
                                card(item)
                            }
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity, alignment: .top)
                        } else {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
                .listRowInsets(Self.insets)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
    }
}

extension View {
    /// Screenshot harness: `SS_WIDTH=<points>` lays the whole app out at that
    /// width, centred, so a layout for a width no simulator can be put into
    /// from the command line (an unfolded iPhone Duo) can still be looked at
    /// on an iPad. DEBUG-only; a normal launch never reads it.
    @ViewBuilder func screenshotWidth() -> some View {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["SS_WIDTH"], let width = Double(raw) {
            frame(width: width).frame(maxWidth: .infinity).background(Color.black)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

/// Taps under the finger as progress changes: a firm one for earning
/// something, a soft one for undoing it, a click for a counter or level
/// step, a heavy one for prestige and the success buzz with a milestone
/// banner. iOS's own System Haptics switch turns them all off.
enum Haptics {
    nonisolated(unsafe) private static var lastSuccess = Date.distantPast

    static func earned() { impact(.medium) }
    static func undone() { impact(.soft) }
    static func heavy() { impact(.heavy) }
    static func light() { impact(.light) }

    static func step() {
        onMain { UISelectionFeedbackGenerator().selectionChanged() }
    }

    static func milestone() {
        lastSuccess = Date()
        onMain { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }

    /// Earned or undone, or a step when the change finished nothing. Says
    /// nothing right after a milestone, which has had its own buzz.
    static func change(wasDone: Bool, isDone: Bool) {
        guard Date().timeIntervalSince(lastSuccess) > 0.3 else { return }
        if isDone, !wasDone { earned() } else if wasDone, !isDone { undone() } else { step() }
    }

    private static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        onMain { UIImpactFeedbackGenerator(style: style).impactOccurred() }
    }

    /// Feedback generators are main-thread only; progress changes come from
    /// taps, so anything else is skipped rather than hopped.
    private static func onMain(_ body: @MainActor () -> Void) {
        guard Thread.isMainThread else { return }
        MainActor.assumeIsolated(body)
    }
}

/// The app's tab switcher, in place of a plain segmented picker: a
/// loadout-menu bar where the picked tab is lit in the accent, with a bar
/// along its foot, and the light slides across when you switch.
struct SegmentTabs<T: Hashable>: View {
    @Binding var selection: T
    let items: [(value: T, title: String)]
    var accent: Color = .accentMultiplayer
    @Namespace private var light

    var body: some View {
        // Every title at one size, the largest at which they all fit whole,
        // rather than each shrinking on its own ("Completionist" smaller
        // than "Camos" and "Mastery" beside it at the larger text sizes)
        ViewThatFits(in: .horizontal) {
            tabs(maxSize: nil)
            tabs(maxSize: 24)
            tabs(maxSize: 19)
            tabs(maxSize: 15, fits: false)
        }
    }

    /// `fits` false: the last resort, where a title may still shrink.
    private func tabs(maxSize: CGFloat?, fits: Bool = true) -> some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.value) { item in
                let on = item.value == selection
                Button {
                    guard !on else { return }
                    Haptics.step()
                    withAnimation(.snappy(duration: 0.28)) { selection = item.value }
                } label: {
                    Text(item.title)
                        .hitmarkerFont(15, maxSize: maxSize)
                        .foregroundStyle(on ? Color.appInk : Color.appInkMuted)
                        .lineLimit(1)
                        .fixedSize(horizontal: fits, vertical: false)
                        .minimumScaleFactor(fits ? 1 : 0.5)
                        .padding(.horizontal, fits ? 6 : 0)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(accent.opacity(0.18))
                                    .overlay(alignment: .bottom) {
                                        Capsule().fill(accent).frame(height: 2.5).padding(.horizontal, 14)
                                    }
                                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(accent.opacity(0.45), lineWidth: 1))
                                    .matchedGeometryEffect(id: "light", in: light)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.appSurface))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.appSurface2, lineWidth: 1))
    }
}


/// The small tag on an objective's card saying where it can be earned:
/// muted for "All modes", the mode's accent when it's only in some.
struct ObjectiveScopeTag: View {
    let scope: ObjectiveScope
    let accent: Color

    var body: some View {
        let tint = scope == .allModes ? Color.appInkMuted : accent
        Text(scope.label)
            .scaledFont(10, weight: .bold)
            .textCase(.uppercase)
            .lineLimit(1)
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(tint.opacity(0.5), lineWidth: 1))
            .accessibilityLabel(scope.label)
    }
}


/// A challenge that each mode earns its own way (BlackCell's "any one of"):
/// the lead line, then a row per mode with its icon and colour, the mode
/// being played first and in full ink, the others after it, dimmer.
struct ModeChallengeList: View {
    let lead: LocalizedText?
    let challenges: [ModeChallenge]
    let current: AppMode?

    private var ordered: [(AppMode, ModeChallenge)] {
        let known = challenges.compactMap { c in AppMode(rawValue: c.mode).map { ($0, c) } }
        let order = AppMode.allCases
        return known.sorted { a, b in
            if (a.0 == current) != (b.0 == current) { return a.0 == current }
            return (order.firstIndex(of: a.0) ?? 99) < (order.firstIndex(of: b.0) ?? 99)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let lead {
                Text(lead.resolved())
                    .scaledFont(12)
                    .foregroundStyle(Color.appInkMuted)
            }
            ForEach(ordered, id: \.0) { mode, challenge in
                let isCurrent = mode == current
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: mode.symbol)
                        .scaledFont(11, weight: .semibold)
                        .foregroundStyle(mode.accent)
                        .frame(width: 16)
                    (Text(mode.displayName).bold().foregroundColor(isCurrent ? mode.accent : Color.appInkMuted)
                        + Text("  ") + Text(challenge.description.resolved()))
                        .scaledFont(13)
                        .foregroundStyle(isCurrent ? Color.appInk : Color.appInkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .opacity(isCurrent || current == nil ? 1 : 0.8)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

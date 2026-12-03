import ActivityKit
import SwiftUI
import WidgetKit

/// Challenges on the Lock Screen and in the Dynamic Island (the app's
/// LockScreenChallenges starts and updates it), in the app's look: the
/// game's title face, the mode's colour, the gun's picture and each camo's
/// swatch. The weapon, the challenge it's on with its count, and the next two.
struct ChallengeLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ChallengeActivity.self) { context in
            ChallengeLockScreen(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(Color(widgetHex: context.attributes.backgroundHex) ?? .widgetBackground)
                .activitySystemActionForegroundColor(.white)
                .widgetURL(URL(string: context.state.link))
        } dynamicIsland: { context in
            let s = context.state
            let a = context.attributes
            let accent = Color(widgetHex: s.accentHex) ?? .widgetGold
            let current = s.challenges.first
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    GunPicture(file: s.weaponImage)
                        .frame(width: 92, height: 46)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    CamoCount(done: s.camosDone, total: s.camosTotal, accent: accent, size: 44)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 0) {
                        Text("\(a.gameName) \(s.modeName)".uppercased())
                            .font(.system(size: 10, weight: .heavy)).foregroundStyle(accent).lineLimit(1)
                        Text(s.weaponName).font(a.title(22)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let current {
                        CurrentChallenge(challenge: current, accent: accent, titleFont: a.title(17), done: s.doneIntent(game: a.game))
                            .padding(.horizontal, 4)
                    }
                }
            } compactLeading: {
                if let file = current?.image, let image = ChallengeActivity.uiImage(file) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: 5))
                } else {
                    Image(systemName: "scope").foregroundStyle(accent)
                }
            } compactTrailing: {
                if let current {
                    Text(current.total > 1 ? "\(current.done)/\(current.total)" : current.name)
                        .font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(accent).lineLimit(1)
                } else {
                    Image(systemName: "checkmark").foregroundStyle(accent)
                }
            } minimal: {
                if let current, current.total > 1 {
                    ProgressView(value: current.fraction).progressViewStyle(.circular).tint(accent)
                } else {
                    Image(systemName: "scope").foregroundStyle(accent)
                }
            }
            .widgetURL(URL(string: s.link))
            .keylineTint(accent)
        }
    }
}

extension ChallengeActivity {
    /// The game's title face at `size`, as the app draws its titles.
    func title(_ size: CGFloat) -> Font {
        let face = Font.custom(font, fixedSize: size * fontScale)
        return fontRegular ? face : face.weight(.bold)
    }

    static func uiImage(_ file: String?) -> UIImage? {
        imageURL(file).flatMap { UIImage(contentsOfFile: $0.path) }
    }
}

/// The gun's picture, or nothing if it couldn't be saved.
private struct GunPicture: View {
    let file: String?
    var body: some View {
        if let image = ChallengeActivity.uiImage(file) {
            Image(uiImage: image).resizable().scaledToFit()
                .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
        }
    }
}

/// A camo's swatch, like the app's camo tiles; a plain tile if it has no picture.
private struct Swatch: View {
    let file: String?
    let accent: Color
    var size: CGFloat = 30
    var body: some View {
        Group {
            if let image = ChallengeActivity.uiImage(file) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                accent.opacity(0.35)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).stroke(.white.opacity(0.18), lineWidth: 1))
    }
}

/// Camos earned on the weapon, as a ring with the count inside.
private struct CamoCount: View {
    let done: Int
    let total: Int
    let accent: Color
    var size: CGFloat = 50
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.12), lineWidth: size * 0.1)
            Circle().trim(from: 0, to: total > 0 ? Double(done) / Double(total) : 0)
                .stroke(accent, style: StrokeStyle(lineWidth: size * 0.1, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -2) {
                Text("\(done)").font(.system(size: size * 0.32, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                Text("/\(total)").font(.system(size: size * 0.18, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.55))
            }
        }
        .frame(width: size, height: size)
    }
}

/// The challenge it's on: swatch, camo name, count, what to do and a bar,
/// with a Done button that marks it earned and moves on to the next.
private struct CurrentChallenge: View {
    let challenge: ChallengeActivity.ContentState.Challenge
    let accent: Color
    let titleFont: Font
    var done: CompleteChallenge?

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Swatch(file: challenge.image, accent: accent, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(challenge.name).font(titleFont).foregroundStyle(.white).lineLimit(1)
                    Spacer(minLength: 6)
                    if challenge.total > 1 {
                        Text("\(challenge.done)/\(challenge.total)")
                            .font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(accent)
                    }
                }
                if !challenge.detail.isEmpty {
                    Text(challenge.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                }
                if challenge.total > 1 { WidgetBar(fraction: challenge.fraction, color: accent) }
            }
            if let done {
                Button(intent: done) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .heavy))
                        .foregroundStyle(.black)
                        .frame(width: 34, height: 34)
                        .background(accent, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("widget.live.done_button"))
            }
        }
    }
}

extension ChallengeActivity.ContentState {
    /// The Done button for the challenge it's on.
    func doneIntent(game: String) -> CompleteChallenge? {
        guard let first = challenges.first, !first.key.isEmpty, !mode.isEmpty else { return nil }
        return CompleteChallenge(game: game, weaponId: weaponId, mode: mode, key: first.key)
    }
}

/// One of the next ones: a small swatch, its name and count.
private struct UpNext: View {
    let challenge: ChallengeActivity.ContentState.Challenge
    let accent: Color
    var body: some View {
        HStack(spacing: 6) {
            Swatch(file: challenge.image, accent: accent, size: 18)
            Text(challenge.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
            if challenge.total > 1 {
                Text("\(challenge.done)/\(challenge.total)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ChallengeLockScreen: View {
    let attributes: ChallengeActivity
    let state: ChallengeActivity.ContentState

    var body: some View {
        let accent = Color(widgetHex: state.accentHex) ?? .widgetGold
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(attributes.gameName) \(state.modeName)".uppercased())
                        .font(.system(size: 10, weight: .heavy)).tracking(0.5).foregroundStyle(accent).lineLimit(1)
                    Text(state.weaponName).font(attributes.title(26)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                    if !state.category.isEmpty {
                        Text(state.category).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                GunPicture(file: state.weaponImage).frame(width: 112, height: 50)
                CamoCount(done: state.camosDone, total: state.camosTotal, accent: accent, size: 48)
            }
            if let current = state.challenges.first {
                CurrentChallenge(challenge: current, accent: accent, titleFont: attributes.title(18), done: state.doneIntent(game: attributes.game))
                if state.challenges.count > 1 {
                    HStack(spacing: 10) {
                        Text("widget.live.next").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white.opacity(0.45))
                        ForEach(Array(state.challenges.dropFirst().enumerated()), id: \.offset) { _, next in
                            UpNext(challenge: next, accent: accent)
                        }
                    }
                }
            } else {
                Label("widget.live.done", systemImage: "checkmark.seal.fill")
                    .font(attributes.title(18)).foregroundStyle(accent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}

#Preview("Lock Screen", as: .content, using: ChallengeActivity(game: "mw4", gameName: "MW4")) {
    ChallengeLiveActivity()
} contentStates: {
    ChallengeActivity.ContentState(
        weaponId: 35, weaponName: "JAK 12", category: "Shotguns", modeName: "Multiplayer", accentHex: "#E0457B",
        camosDone: 9, camosTotal: 15, weaponImage: nil,
        challenges: [.init(name: "LowTac", detail: "Get 40 Player Kills while Sliding", done: 12, total: 40),
                     .init(name: "Gold", detail: "Get 15 Player Kills in a single match", done: 0, total: 1),
                     .init(name: "Platinum", detail: "Get 25 Player Kills from Behind", done: 0, total: 25)],
        link: "mw4camo://mode/multiplayer/weapon/35")
}

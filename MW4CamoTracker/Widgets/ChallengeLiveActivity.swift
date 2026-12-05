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
            ChallengeLockScreen(attributes: context.attributes, state: context.state,
                                doneButton: context.state.doneButton(game: context.attributes.game,
                                                                     accent: Color(widgetHex: context.state.accentHex) ?? .widgetGold),
                                nextButton: context.state.nextButton(game: context.attributes.game,
                                                                     accent: Color(widgetHex: context.state.accentHex) ?? .widgetGold))
                .activityBackgroundTint(Color(widgetHex: context.attributes.backgroundHex) ?? .widgetBackground)
                .activitySystemActionForegroundColor(.white)
                .widgetURL(URL(string: context.state.link))
        } dynamicIsland: { context in
            let s = context.state
            let a = context.attributes
            let accent = Color(widgetHex: s.accentHex) ?? .widgetGold
            let current = s.finished ? nil : s.challenges.first
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Group {
                        if s.isMastery {
                            Swatch(file: s.weaponImage, accent: accent, size: 42)
                        } else {
                            GunPicture(file: s.weaponImage)
                        }
                    }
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
                    if s.finished {
                        HStack(spacing: 10) {
                            Label(s.finishedLabel, systemImage: "checkmark.seal.fill")
                                .font(a.title(17)).foregroundStyle(accent).lineLimit(1).minimumScaleFactor(0.7)
                            Spacer(minLength: 6)
                            if let next = s.nextButton(game: a.game, accent: accent) { next }
                        }
                        .padding(.horizontal, 4)
                    } else if let current {
                        CurrentChallenge(challenge: current, accent: accent, titleFont: a.title(17), doneButton: s.doneButton(game: a.game, accent: accent))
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
                if !s.finished, let current {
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

extension ChallengeActivity.ContentState {
    /// The Done button for the challenge it's on.
    func doneButton(game: String, accent: Color) -> AnyView? {
        guard !finished, let first = challenges.first, !first.key.isEmpty, !first.locked, !mode.isEmpty else { return nil }
        return AnyView(Button(intent: CompleteChallenge(game: game, weaponId: weaponId, mode: mode, key: first.key)) {
            DoneTick(accent: accent)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("widget.live.done_button")))
    }

    /// The finished card's Next button, when there's a weapon to move to.
    func nextButton(game: String, accent: Color) -> AnyView? {
        guard finished, !nextName.isEmpty else { return nil }
        return AnyView(Button(intent: NextWeapon(game: game)) {
            NextPill(name: nextName, accent: accent)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("widget.live.next_button")))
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

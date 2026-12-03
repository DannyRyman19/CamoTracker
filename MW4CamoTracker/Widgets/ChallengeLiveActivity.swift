import ActivityKit
import SwiftUI
import WidgetKit

/// Challenges on the Lock Screen and in the Dynamic Island (the app's
/// LockScreenChallenges starts and updates it): the weapon, the challenge
/// it's on with its count, and the next two.
struct ChallengeLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ChallengeActivity.self) { context in
            ChallengeLockScreen(game: context.attributes.gameName, state: context.state)
                .activityBackgroundTint(Color.widgetBackground)
                .activitySystemActionForegroundColor(.white)
                .widgetURL(URL(string: context.state.link))
        } dynamicIsland: { context in
            let s = context.state
            let accent = Color(widgetHex: s.accentHex) ?? .widgetGold
            let current = s.challenges.first
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.weaponName).font(.headline).lineLimit(1)
                        Text(s.modeName).font(.caption2).foregroundStyle(accent)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(s.camosDone)/\(s.camosTotal)")
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .foregroundStyle(accent)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let current { ChallengeRow(challenge: current, accent: accent, large: true).padding(.horizontal, 4) }
                }
            } compactLeading: {
                Image(systemName: "scope").foregroundStyle(accent)
            } compactTrailing: {
                if let current {
                    Text(current.total > 1 ? "\(current.done)/\(current.total)" : current.name)
                        .font(.caption.weight(.semibold)).foregroundStyle(accent).lineLimit(1)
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

/// One challenge: the camo, the count, what to do and a bar.
private struct ChallengeRow: View {
    let challenge: ChallengeActivity.ContentState.Challenge
    let accent: Color
    var large = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(challenge.name).font(large ? .subheadline.weight(.semibold) : .caption.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 6)
                if challenge.total > 1 {
                    Text("\(challenge.done)/\(challenge.total)")
                        .font(.system(large ? .subheadline : .caption, design: .rounded).weight(.semibold))
                        .foregroundStyle(large ? accent : .white.opacity(0.7))
                        .monospacedDigit()
                }
            }
            if !challenge.detail.isEmpty {
                Text(challenge.detail).font(large ? .caption : .caption2).foregroundStyle(.white.opacity(0.65)).lineLimit(large ? 2 : 1)
            }
            if large && challenge.total > 1 { WidgetBar(fraction: challenge.fraction, color: accent) }
        }
    }
}

private struct ChallengeLockScreen: View {
    let game: String
    let state: ChallengeActivity.ContentState

    var body: some View {
        let accent = Color(widgetHex: state.accentHex) ?? .widgetGold
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(game) · \(state.modeName)").font(.caption2.weight(.semibold)).foregroundStyle(accent)
                    Text(state.weaponName).font(.headline).foregroundStyle(.white).lineLimit(1)
                }
                Spacer()
                Text("\(state.camosDone)/\(state.camosTotal)")
                    .font(.system(.title3, design: .rounded).weight(.bold)).foregroundStyle(.white)
                    .monospacedDigit()
            }
            if let current = state.challenges.first {
                ChallengeRow(challenge: current, accent: accent, large: true)
                ForEach(Array(state.challenges.dropFirst().enumerated()), id: \.offset) { _, next in
                    ChallengeRow(challenge: next, accent: accent)
                        .opacity(0.8)
                }
            } else {
                Label("widget.live.done", systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(accent)
            }
        }
        .padding(14)
    }
}

#Preview("Lock Screen", as: .content, using: ChallengeActivity(game: "mw4", gameName: "MW4")) {
    ChallengeLiveActivity()
} contentStates: {
    ChallengeActivity.ContentState(
        weaponId: 35, weaponName: "JAK 12", category: "Shotguns", modeName: "Multiplayer", accentHex: "#E05A2B",
        camosDone: 9, camosTotal: 15,
        challenges: [.init(name: "LowTac", detail: "Get 40 Player Kills while Sliding", done: 12, total: 40),
                     .init(name: "Gold", detail: "Get 15 Player Kills in a single match", done: 0, total: 1),
                     .init(name: "Platinum", detail: "Get 25 Player Kills from Behind", done: 0, total: 25)],
        link: "mw4camo://mode/multiplayer/weapon/35")
}

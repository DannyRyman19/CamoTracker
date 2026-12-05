import SwiftUI

// The Lock Screen challenges' look, shared by the widget extension (the Live
// Activity itself) and the app (the Premium screen shows it with the
// player's own weapon).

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
struct GunPicture: View {
    let file: String?
    var body: some View {
        if let image = ChallengeActivity.uiImage(file) {
            Image(uiImage: image).resizable().scaledToFit()
                .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
        }
    }
}

/// A camo's swatch, like the app's camo tiles; a plain tile if it has no picture.
struct Swatch: View {
    let file: String?
    let accent: Color
    var size: CGFloat = 30
    var locked = false
    var body: some View {
        Group {
            if let image = ChallengeActivity.uiImage(file) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                accent.opacity(0.35)
            }
        }
        .frame(width: size, height: size)
        .saturation(locked ? 0 : 1)
        .opacity(locked ? 0.45 : 1)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).stroke(.white.opacity(0.18), lineWidth: 1))
        .overlay {
            if locked {
                Image(systemName: "lock.fill")
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
    }
}

/// Camos earned on the weapon, as a ring with the count inside.
struct CamoCount: View {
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
struct CurrentChallenge: View {
    let challenge: ChallengeActivity.ContentState.Challenge
    let accent: Color
    let titleFont: Font
    /// The Done button (the widget's; a look-alike in the app's previews).
    var doneButton: AnyView?

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Swatch(file: challenge.image, accent: accent, size: 36, locked: challenge.locked)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(challenge.name).font(titleFont).foregroundStyle(.white.opacity(challenge.locked ? 0.7 : 1)).lineLimit(1)
                    Spacer(minLength: 6)
                    if challenge.locked && challenge.total <= 1 {
                        Image(systemName: "lock.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.55))
                    } else if challenge.total > 1 {
                        Text("\(challenge.done)/\(challenge.total)")
                            .font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(accent)
                    }
                }
                if !challenge.detail.isEmpty {
                    Text(challenge.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                }
                if challenge.total > 1 { WidgetBar(fraction: challenge.fraction, color: accent) }
            }
            if let doneButton { doneButton }
        }
    }
}


/// One of the next ones: a small swatch, its name and count.
struct UpNext: View {
    let challenge: ChallengeActivity.ContentState.Challenge
    let accent: Color
    var body: some View {
        HStack(spacing: 6) {
            Swatch(file: challenge.image, accent: accent, size: 18, locked: challenge.locked)
            Text(challenge.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
            if challenge.locked && challenge.total <= 1 {
                Image(systemName: "lock.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.45))
            } else if challenge.total > 1 {
                Text("\(challenge.done)/\(challenge.total)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ChallengeLockScreen: View {
    let attributes: ChallengeActivity
    let state: ChallengeActivity.ContentState
    var doneButton: AnyView?
    /// The finished card's Next button.
    var nextButton: AnyView?

    var body: some View {
        let accent = Color(widgetHex: state.accentHex) ?? .widgetGold
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(attributes.gameName) \(state.modeName)".uppercased())
                        .font(.system(size: 10, weight: .heavy)).tracking(0.5).foregroundStyle(accent)
                        .lineLimit(1).minimumScaleFactor(0.7).fixedSize()
                    Text(state.weaponName).font(attributes.title(26)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                    // The mode's Mastery camo takes the class's line
                    if let mastery = state.mastery {
                        MasteryLine(challenge: mastery, accent: accent)
                    } else if !state.category.isEmpty {
                        Text(state.category).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if state.isMastery {
                    Swatch(file: state.weaponImage, accent: accent, size: 46)
                } else {
                    GunPicture(file: state.weaponImage).frame(maxWidth: 112, maxHeight: 50)
                }
                CamoCount(done: state.camosDone, total: state.camosTotal, accent: accent, size: 48)
            }
            if state.finished {
                HStack(spacing: 10) {
                    Label(state.finishedLabel, systemImage: "checkmark.seal.fill")
                        .font(attributes.title(18)).foregroundStyle(accent).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 6)
                    if let nextButton { nextButton }
                }
            } else if let current = state.challenges.first {
                CurrentChallenge(challenge: current, accent: accent, titleFont: attributes.title(18), doneButton: doneButton)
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

/// The mode's Mastery camo under the weapon's name: a small swatch, its
/// name and count.
struct MasteryLine: View {
    let challenge: ChallengeActivity.ContentState.Challenge
    let accent: Color
    var body: some View {
        HStack(spacing: 5) {
            Swatch(file: challenge.image, accent: accent, size: 13, locked: challenge.locked)
            Text(challenge.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            if challenge.total > 1 {
                Text("\(challenge.done)/\(challenge.total)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(accent.opacity(0.9))
            }
        }
    }
}

/// The Next button's look: the weapon it moves to, in the mode's colour.
struct NextPill: View {
    let name: String
    let accent: Color
    var body: some View {
        HStack(spacing: 4) {
            Text(name).lineLimit(1)
            Image(systemName: "chevron.right")
        }
        .font(.system(size: 13, weight: .heavy))
        .foregroundStyle(.black)
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(accent, in: Capsule())
    }
}

/// The Done button's look: a tick in the mode's colour.
struct DoneTick: View {
    let accent: Color
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 15, weight: .heavy))
            .foregroundStyle(.black)
            .frame(width: 34, height: 34)
            .background(accent, in: Circle())
    }
}

import SwiftUI

/// The Premium screen's pictures of what Premium gets (beside the Lock
/// Screen one, LockScreenPromo): the camo app icons, and up to five pinned
/// guns with their next camo, using the player's own weapons. The Premium
/// screen can open without the tracker in reach (in an ad's place), so the
/// app hands the figures over through `pins`.
enum PremiumShowcase {
    struct Pin: Identifiable {
        let id: Int
        let name: String
        let image: String?
        let next: String?
        let done: Int
        let total: Int
        let accent: Color
    }

    /// Set by the app once the tracker is up.
    @MainActor static var pins: (() -> [Pin])?
}

extension TrackerViewModel {
    /// The pinned guns (padded out with the first in the list, so it's five),
    /// each with its camos earned and the next camo, in the mode the app opens on.
    func premiumShowcasePins() -> [PremiumShowcase.Pin] {
        guard catalog != nil else { return [] }
        let defaults = UserDefaults.standard
        let mode = AppMode.start(defaults.string(forKey: AppMode.startKey) ?? "", played: defaults.string(forKey: AppMode.playedKey) ?? "")
        var ids = Array(pinnedWeaponIds.prefix(5))
        for weapon in allWeapons where ids.count < 5 && !ids.contains(weapon.weaponId) { ids.append(weapon.weaponId) }
        return ids.compactMap { id in
            guard let weapon = weapon(id: id) else { return nil }
            let counts = camoCounts(weaponId: id, mode: mode.rawValue)
            let next = camos(weaponId: id, mode: mode.rawValue).flatMap(leafItems)
                .first { !isCamoComplete(mode: mode.rawValue, weaponId: id, camo: $0) }?.name.resolved()
            return .init(id: id, name: weapon.name.resolved(), image: weapon.imageURL, next: next,
                         done: counts.done, total: counts.total, accent: mode.accent)
        }
    }
}

/// "Camo app icons": every unlockable icon in a row.
struct AppIconsPromo: View {
    var body: some View {
        PromoCard(title: "ct.premium.icons.title".localized(), body: "ct.premium.icons.body".localized(),
                  symbol: "app.badge.fill", accent: .camoGold) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(AppIconChoice.allCases.filter { $0 != .standard }) { choice in
                        VStack(spacing: 5) {
                            Image(choice.previewName)
                                .resizable()
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                            Text(choice.title)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.appInkMuted)
                                .lineLimit(1)
                                .frame(width: 64)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .accessibilityHidden(true)
        }
    }
}

/// "Pin up to 5 guns": five weapon rows, each with its camos and next camo.
struct PinsPromo: View {
    @State private var pins: [PremiumShowcase.Pin] = []

    var body: some View {
        PromoCard(title: "ct.premium.pins.title".localized(), body: "ct.premium.pins.body".localized(),
                  symbol: "pin.fill", accent: pins.first?.accent ?? .accentMultiplayer) {
            VStack(spacing: 8) {
                ForEach(pins) { pin in
                    HStack(spacing: 10) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(pin.accent)
                        CachedAsyncImage(url: pin.image.flatMap(URL.init(string:))) { phase in
                            if let image = phase.image { image.resizable().scaledToFit() } else { Color.clear }
                        }
                        .frame(width: 64, height: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pin.name).hitmarkerFont(14).foregroundStyle(Color.appInk).lineLimit(1)
                            if let next = pin.next {
                                Text(next).font(.caption2).foregroundStyle(Color.appInkMuted).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 6)
                        Text("\(pin.done)/\(pin.total)")
                            .scaledFont(12, weight: .bold, design: .monospaced)
                            .foregroundStyle(pin.accent)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .accessibilityHidden(true)
        }
        .onAppear { pins = PremiumShowcase.pins?() ?? [] }
    }
}

/// A showcase card: a title with its symbol, a line on what it is, then the picture.
struct PromoCard<Picture: View>: View {
    let title: String
    let body_: String
    let symbol: String
    let accent: Color
    @ViewBuilder let picture: () -> Picture

    init(title: String, body: String, symbol: String, accent: Color, @ViewBuilder picture: @escaping () -> Picture) {
        self.title = title
        self.body_ = body
        self.symbol = symbol
        self.accent = accent
        self.picture = picture
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(title).hitmarkerFont(20).foregroundStyle(Color.appInk)
            } icon: {
                Image(systemName: symbol).foregroundStyle(accent)
            }
            Text(body_)
                .font(.subheadline)
                .foregroundStyle(Color.appInkMuted)
                .fixedSize(horizontal: false, vertical: true)
            picture()
        }
        .padding(14)
        .borderedCard(cornerRadius: 16, accent: accent)
    }
}

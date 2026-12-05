import StoreKit
import SwiftUI

/// The Premium sheet: what it gets you, the yearly and lifetime options,
/// restore, and the links the App Store asks for beside a subscription.
/// A Premium player gets their plan, the thanks and Manage Subscription
/// instead of the pitch. `embedded` is the same screen as a page of the
/// first-run walkthrough: no sheet parts (the walkthrough's Next and Skip
/// move on), so no bottom bar or "Not now".
struct PremiumView: View {
    var embedded = false
    @ObservedObject private var premium = Premium.shared
    @Environment(\.dismiss) private var dismiss
    @State private var restoring = false
    @State private var width: CGFloat = 0
    /// How a purchase or restore went (see `Premium.Notice`).
    @State private var notice: Premium.Notice?
    @State private var showsManage = false
    /// The sticky button has brought the options up: from then on it buys
    /// the yearly plan (the highlighted one) rather than scrolling again.
    @State private var atOptions = false
    /// The plan being bought, from which button: a spinner shows on it
    /// until the App Store's sheet is up (and while it's open).
    @State private var buying: (id: String, sticky: Bool)?

    private func buy(_ product: Product, sticky: Bool) {
        guard buying == nil else { return }
        buying = (product.id, sticky)
        Task {
            notice = await premium.buy(product)
            buying = nil
        }
    }

    var body: some View {
        if embedded {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) { header; perks; purchase }
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
            }
            .task { await premium.loadProducts() }
            .premiumNotice($notice) {}
        } else {
            sheet
        }
    }

    private var sheet: some View {
        NavigationStack {
            ScrollViewReader { scroller in
            ScrollView {
                Group {
                    // iPad: what you get on the left, the options on the right
                    if width >= 600 {
                        HStack(alignment: .top, spacing: 32) {
                            VStack(alignment: .leading, spacing: 20) { header; perks }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .leading, spacing: 20) { purchase }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(Self.purchaseAnchor)
                        }
                        .frame(maxWidth: 820)
                        .padding(.vertical, 12)
                    } else {
                        VStack(alignment: .leading, spacing: 20) {
                            header
                            perks
                            VStack(alignment: .leading, spacing: 20) { purchase }.id(Self.purchaseAnchor)
                                // Scrolled into view by hand counts as reached too
                                .background(GeometryReader { g in
                                    Color.clear.preference(key: OptionsTopKey.self, value: g.frame(in: .global).minY)
                                })
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(20)
            }
            .readingWidth($width)
            .onPreferenceChange(OptionsTopKey.self) { top in
                // The options' top is on screen above the sticky button
                if top < UIScreen.main.bounds.height - 140 { atOptions = true }
            }
            .background(Color.appBackground.ignoresSafeArea())
            #if DEBUG
            // Screenshots: SS_PREMIUM_AT=icons|pins|purchase scrolls there
            .task {
                guard let at = ProcessInfo.processInfo.environment["SS_PREMIUM_AT"] else { return }
                try? await Task.sleep(for: .seconds(1.5))
                scroller.scrollTo(at, anchor: .top)
            }
            #endif
            // Not yet Premium: the way to buy stays in view, down to the options
            .safeAreaInset(edge: .bottom) {
                if !premium.isPremium {
                    Button {
                        if atOptions, let yearly = premium.products.first(where: { $0.id == Premium.yearlyID }) {
                            buy(yearly, sticky: true)
                        } else {
                            withAnimation { scroller.scrollTo(Self.purchaseAnchor, anchor: .top) }
                            atOptions = true
                        }
                    } label: {
                        VStack(spacing: 2) {
                            if buying?.sticky == true {
                                ProgressView().tint(.white).frame(height: 20)
                            } else {
                                Text("ct.premium.get".localized()).font(.headline)
                            }
                            if let price = yearlyPrice {
                                // Once it buys: which plan, at what price
                                Text(atOptions
                                     ? "mw4.ui.premium.yearly".localized() + " · " + price + "mw4.ui.premium.per_year".localized()
                                     : String(format: "ct.premium.from".localized(), price))
                                    .font(.caption).opacity(0.85)
                            }
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.accentDMZ))
                    }
                    .buttonStyle(.plain)
                    .disabled(premium.purchasing || buying != nil)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity)
                    .background(alignment: .top) {
                        Color.appBackground.ignoresSafeArea(edges: .bottom)
                            .shadow(color: .black.opacity(0.35), radius: 8, y: -4)
                    }
                    .accessibilityIdentifier("premium.get")
                }
            }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Premium: a plain Done. Not yet: "Not now" sits under the options
                if premium.isPremium {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("mw4.ui.done".localized()) { dismiss() }
                    }
                }
            }
            .task { await premium.loadProducts() }
            // Premium's on: OK closes the sheet behind the message
            .premiumNotice($notice) { dismiss() }
            .manageSubscriptionsSheet(isPresented: $showsManage)
        }
        .presentationDetents([.large])
        .wideSheetOnPad()
        .appSheetBackground()
    }

    @ViewBuilder private var header: some View {
        if premium.isPremium {
            // Thanked and told their plan, not sold to
            VStack(alignment: .leading, spacing: 8) {
                Text("ct.premium.you_have".localized())
                    .hitmarkerFont(26)
                    .foregroundStyle(Color.appInk)
                Label(PremiumPlan.line(for: premium.plan), systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .foregroundStyle(Color.accentDMZText)
                Text("ct.premium.thanks".localized())
                    .font(.subheadline)
                    .foregroundStyle(Color.appInkMuted)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("mw4.ui.premium.title".localized())
                    .hitmarkerFont(26)
                    .foregroundStyle(Color.appInk)
                Text("mw4.ui.premium.subtitle".localized())
                    .font(.subheadline)
                    .foregroundStyle(Color.appInkMuted)
            }
        }
    }

    private var perks: some View {
        VStack(alignment: .leading, spacing: 12) {
            LockScreenPromo()
            AppIconsPromo().id("icons")
            PinsPromo().id("pins")
                .padding(.bottom, 4)
            perk("nosign", "mw4.ui.premium.perk_ads")
            perk("camera.viewfinder", "mw4.ui.premium.perk_scans")
            perk("slider.horizontal.3", "mw4.ui.premium.perk_customise")
            perk("icloud.fill", "mw4.ui.premium.perk_sync")
            // Lock Screen challenges, icons and pins are pictured above; their
            // perk lines would only repeat them
            perk("lightbulb.fill", "ct.premium.perk_suggestions")
            perk("heart.fill", "mw4.ui.premium.perk_support")
        }
    }

    /// The options (or Premium's on), restore and the legal links.
    @ViewBuilder private var purchase: some View {
        if premium.isPremium {
            // Lifetime never renews, so there's nothing to manage
            if premium.isSubscriber {
                Button { showsManage = true } label: {
                    Text("ct.premium.manage".localized())
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .borderedCard()
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentDMZText)
                .accessibilityIdentifier("premium.manage")
            }
            #if DEBUG
            if premium.hasFakePurchase {
                Button("Reset test purchase (debug)") { Task { await premium.resetFakePurchase() } }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentDMZText)
                    .frame(maxWidth: .infinity)
            }
            #endif
        } else if (premium.products.isEmpty && premium.loadProblem != nil && fakeStore) || reviewShot {
            #if DEBUG
            fakeButton(yearly: true)
            fakeButton(yearly: false)
            if !Self.reviewShot {
                Text(verbatim: "Debug build: test purchases, nothing is charged.")
                    .font(.caption2)
                    .foregroundStyle(Color.appInkMuted)
                    .frame(maxWidth: .infinity)
            }
            #endif
        } else if premium.products.isEmpty, let problem = premium.loadProblem {
            VStack(spacing: 10) {
                // Offline, or the App Store answered without them: only the
                // first is the player's connection
                Text((problem == .unreachable ? "mw4.ui.premium.load_failed" : "ct.premium.unavailable").localized())
                    .font(.subheadline)
                    .foregroundStyle(Color.appInkMuted)
                    .multilineTextAlignment(.center)
                Button("mw4.ui.premium.retry".localized()) {
                    Task { await premium.loadProducts() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentDMZText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .borderedCard()
        } else if premium.products.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
        } else {
            ForEach(premium.products, id: \.id) { product in
                productButton(product)
            }
        }

        if !premium.isPremium && !embedded {
            Button("ct.premium.not_now".localized()) { dismiss() }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.appInkMuted)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("premium.notNow")
        }

        Button {
            restoring = true
            Task { notice = await premium.restore(); restoring = false }
        } label: {
            HStack(spacing: 6) {
                if restoring { ProgressView() }
                Text("mw4.ui.premium.restore".localized())
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Color.accentDMZText)
        .disabled(restoring)

        if !premium.isPremium {
            legal
        }
    }

    private static let purchaseAnchor = "purchase"

    /// "£1.99/year", for the bar at the bottom.
    private var yearlyPrice: String? {
        if let yearly = premium.products.first(where: { $0.id == Premium.yearlyID }) {
            return yearly.displayPrice + "mw4.ui.premium.per_year".localized()
        }
        #if DEBUG
        if Self.reviewShot || premium.loadProblem != nil { return "£1.99" + "mw4.ui.premium.per_year".localized() }
        #endif
        return nil
    }

    /// The renewal terms and links the App Store asks for beside a
    /// subscription on sale.
    private var legal: some View {
        VStack(spacing: 6) {
            Text("mw4.ui.premium.legal".localized())
                .font(.caption2)
                .foregroundStyle(Color.appInkMuted)
                .multilineTextAlignment(.center)
            HStack(spacing: 16) {
                Link("mw4.ui.premium.terms".localized(), destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                Link("mw4.ui.premium.privacy".localized(), destination: URL(string: "https://camo-track.app/privacy-policy")!)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.appInkMuted)
        }
        .frame(maxWidth: .infinity)
    }

    /// SS_REVIEW_SHOT=1 (DEBUG): both purchases at the UK prices, whatever
    /// the App Store returned, for App Review's purchase screenshot.
    private var reviewShot: Bool {
        #if DEBUG
        Self.reviewShot
        #else
        false
        #endif
    }

    private var fakeStore: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    #if DEBUG
    /// `SS_REVIEW_SHOT=1`: the test prices without "(test)", for App Review's
    /// purchase screenshot.
    static let reviewShot = ProcessInfo.processInfo.environment["SS_REVIEW_SHOT"] == "1"

    /// A stand-in for a product the App Store didn't return, in the same look.
    private func fakeButton(yearly: Bool) -> some View {
        Button {
            Task { await premium.fakeBuy(); if !embedded { dismiss() } }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text((yearly ? "mw4.ui.premium.yearly" : "mw4.ui.premium.lifetime").localized()).font(.headline)
                    Text((yearly ? "mw4.ui.premium.yearly_hint" : "mw4.ui.premium.lifetime_hint").localized()).font(.caption).opacity(0.8)
                }
                Spacer()
                Text((yearly ? "£1.99" + "mw4.ui.premium.per_year".localized() : "£7.99") + (Self.reviewShot ? "" : " (test)"))
                    .scaledFont(16, weight: .bold, design: .monospaced)
            }
            .foregroundStyle(yearly ? Color.white : Color.appInk)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(yearly ? Color.accentDMZ : Color.appSurface))
        }
        .buttonStyle(.plain)
        .disabled(premium.purchasing)
    }
    #endif

    private func perk(_ symbol: String, _ key: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.accentDMZ))
            Text(key.localized())
                .font(.subheadline)
                .foregroundStyle(Color.appInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func productButton(_ product: Product) -> some View {
        let yearly = product.id == Premium.yearlyID
        return Button {
            buy(product, sticky: false)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text((yearly ? "mw4.ui.premium.yearly" : "mw4.ui.premium.lifetime").localized())
                        .font(.headline)
                    Text((yearly ? "mw4.ui.premium.yearly_hint" : "mw4.ui.premium.lifetime_hint").localized())
                        .font(.caption)
                        .opacity(0.8)
                }
                Spacer()
                if buying.map({ $0.id == product.id && !$0.sticky }) == true {
                    ProgressView().tint(yearly ? .white : .appInk)
                } else {
                    // A subscription's price always says what it's per
                    Text(yearly ? product.displayPrice + "mw4.ui.premium.per_year".localized() : product.displayPrice)
                        .scaledFont(16, weight: .bold, design: .monospaced)
                }
            }
            .foregroundStyle(yearly ? Color.white : Color.appInk)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(yearly ? Color.accentDMZ : Color.appSurface)
            )
        }
        .buttonStyle(.plain)
        .disabled(premium.purchasing || buying != nil)
    }
}

extension View {
    /// iPad: a page-sized sheet, with room for two columns, where the OS
    /// can (18 and up); a form sheet before that.
    @ViewBuilder func wideSheetOnPad() -> some View {
        if #available(iOS 18, *) {
            presentationSizing(.page)
        } else {
            self
        }
    }

    /// The whole sheet in the app's background rather than iOS's glass,
    /// where the OS can (16.4 and up).
    @ViewBuilder func appSheetBackground() -> some View {
        if #available(iOS 16.4, *) {
            presentationBackground(Color.appBackground)
        } else {
            self
        }
    }
}

/// The Premium screen's showcase: what "Challenges on your Lock Screen"
/// looks like, drawn with the player's own weapon (the pinned one, or the
/// last opened) as the real thing would show it, on a stand-in Lock Screen.
/// A made-up weapon until they have one.
struct LockScreenPromo: View {
    @State private var shown: (ChallengeActivity, ChallengeActivity.ContentState)?

    var body: some View {
        let (attributes, state) = shown ?? Self.sample
        let accent = Color(widgetHex: state.accentHex) ?? .camoGold
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text("ct.premium.live.title".localized()).hitmarkerFont(20).foregroundStyle(Color.appInk)
            } icon: {
                Image(systemName: "lock.rectangle.stack.fill").foregroundStyle(accent)
            }
            Text("ct.premium.live.body".localized())
                .font(.subheadline)
                .foregroundStyle(Color.appInkMuted)
                .fixedSize(horizontal: false, vertical: true)
            // A slice of a Lock Screen: the clock, then the activity
            VStack(spacing: 10) {
                Text(Date.now, format: .dateTime.hour().minute())
                    .font(.system(size: 54, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.top, 14)
                ChallengeLockScreen(attributes: attributes, state: state,
                                    doneButton: state.challenges.first?.locked == true ? nil : AnyView(DoneTick(accent: accent)))
                    .environment(\.colorScheme, .dark)
                    .background(Color(widgetHex: attributes.backgroundHex) ?? .widgetBackground,
                                in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.horizontal, 10)
                    .padding(.bottom, 12)
            }
            .frame(maxWidth: .infinity)
            .background(
                LinearGradient(colors: [accent.opacity(0.55), Color(red: 0.08, green: 0.07, blue: 0.12), .black],
                               startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .accessibilityHidden(true)
        }
        .padding(14)
        .borderedCard(cornerRadius: 16, accent: accent)
        .task {
            guard let made = LockScreenChallenges.shared.makeState?() else { return }
            shown = (made.0, await LiveImages.saved(made.1))
        }
    }

    static let sample: (ChallengeActivity, ChallengeActivity.ContentState) = (
        ChallengeActivity(game: "mw4", gameName: "MW4", font: Palette.font, fontScale: Double(Palette.fontScale),
                          fontRegular: Palette.fontIsRegular, backgroundHex: Palette.background.hexString),
        ChallengeActivity.ContentState(
            weaponId: 0, weaponName: "JAK 12", category: "Shotguns", modeName: "Multiplayer", mode: "multiplayer",
            accentHex: "#E0457B", camosDone: 9, camosTotal: 15, weaponImage: nil,
            challenges: [.init(name: "LowTac", detail: "Get 40 Player Kills while Sliding", done: 26, total: 40),
                         .init(name: "Gold", detail: "", done: 0, total: 1),
                         .init(name: "Platinum", detail: "", done: 0, total: 25)],
            link: ""))
}

/// Where the Premium options start on screen, for the sticky button.
private struct OptionsTopKey: PreferenceKey {
    static let defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

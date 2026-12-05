import SwiftUI
import StoreKit

struct ContentView: View {
    @EnvironmentObject private var viewModel: TrackerViewModel
    @EnvironmentObject private var hajin: HajinStore
    @EnvironmentObject private var gameStore: GameStore
    @Environment(\.requestReview) private var requestReview
    @State private var selectedTab = 0
    /// "I mostly play": the mode the Weapons tab opens in.
    @AppStorage("mw4.primaryMode") private var primaryModeRaw = AppMode.multiplayer.rawValue
    private var primaryMode: AppMode {
        let m = AppMode(rawValue: primaryModeRaw) ?? .multiplayer
        return viewModel.visibleModes.contains(m) ? m : viewModel.visibleModes.first ?? .multiplayer
    }
    @State private var showOnboarding = false
    @AppStorage("mw4_has_onboarded") private var hasOnboarded = false
    @State private var splashFinishing = false
    @State private var splashDone = false
    /// What's new in this version, once after an update (see WhatsNew).
    @State private var showWhatsNew = false
    @Environment(\.scenePhase) private var scenePhase
    /// A camo icon just earned, to say it can be switched to
    @State private var iconUnlock: AppIconChoice?
    @State private var showIconPicker = false
    @ObservedObject private var premium = Premium.shared
    /// The milestone whose share card is open.
    @State private var sharingBanner: MilestoneBanner?

    /// Screenshot harness: `SS_SCREEN` picks a tab and suppresses the splash
    /// and onboarding so `Tools/screenshots/make.sh` can capture one screen per
    /// launch. DEBUG-only; a normal launch never reads any of this.
    private static var screenshotScreen: String? {
        #if DEBUG
        let v = ProcessInfo.processInfo.environment["SS_SCREEN"]
        return (v?.isEmpty == false) ? v : nil
        #else
        return nil
        #endif
    }

    /// `SS_CAT` / `SS_WEAPON` deep-link one level past the tab root, so the
    /// category list and weapon detail can be captured too. DEBUG-only.
    private static var screenshotRoute: Route? {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if let raw = env["SS_WEAPON"], let id = Int(raw) { return .weapon(id) }
        // SS_OBJ=<categoryId>:<itemId>, an objective's page (BlackCell is 0:100)
        if let parts = env["SS_OBJ"]?.split(separator: ":").compactMap({ Int($0) }), parts.count == 2 {
            return .objectiveItem(categoryId: parts[0], itemId: parts[1])
        }
        if env["SS_CAT"] == "all" { return .allWeapons }
        if let raw = env["SS_CAT"], let id = Int(raw) { return .weaponCategory(id) }
        return nil
        #else
        return nil
        #endif
    }

    /// Preview-video harness: `SS_DEMO=<take>` plays that take's scripted run
    /// for `Tools/preview/make.sh`. DEBUG-only, like the screenshot harness it
    /// sits on top of.
    private static var demoTake: String? {
        #if DEBUG
        let v = ProcessInfo.processInfo.environment["SS_DEMO"]
        return (v?.isEmpty == false) ? v : nil
        #else
        return nil
        #endif
    }

    /// The weapon the `grind` take finishes on camera: Kastov 762, which
    /// `seed.py --preview` leaves one camo short in Warzone and which is the
    /// pinned weapon, so the Suggested card points at it too.
    private static let demoWeaponId = 3

    /// One navigation path per mode tab. Only ever non-empty under the
    /// screenshot harness; normal navigation pushes onto it as usual.
    @AppStorage(AppMode.playedKey) private var playedRaw = ""
    @AppStorage(AppLanguage.key) private var languageRaw = ""
    @AppStorage(AppMode.startKey) private var startRaw = ""
    @AppStorage(StartTab.key) private var startTabRaw = StartTab.weapons.rawValue
    @State private var paths: [Int: NavigationPath] = [:]

    /// Outside the mode and Stats indices, so adding it moved no other tab.
    static let hajinTab = 100
    @State private var hajinPath = NavigationPath()

    private func pathBinding(_ index: Int) -> Binding<NavigationPath> {
        Binding(get: { paths[index] ?? NavigationPath() }, set: { paths[index] = $0 })
    }

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var rootWidth: CGFloat = 0

    /// Room for Mastery beside the weapons: an iPad, or an unfolded iPhone
    /// Duo held sideways. Upright the Duo (about 670pt) keeps the tab.
    private var hasMasteryColumn: Bool { sizeClass == .regular && rootWidth >= 800 }

    /// iPad: Mastery in a column beside the weapons, shown or hidden from
    /// the toolbar. It stands in for the Mastery tab, which iPad drops.
    @AppStorage("mw4.masteryColumn") private var showsMasteryColumn = true

    @ViewBuilder private func homeRoot(mode: AppMode) -> some View {
        if hasMasteryColumn {
            HStack(spacing: 0) {
                CategoryListView(mode: mode)
                    .frame(maxWidth: .infinity)
                if showsMasteryColumn {
                    MasteryTabView(embedded: true)
                        .frame(width: 300)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(Color.appInkMuted.opacity(0.12)).frame(width: 1).ignoresSafeArea()
                        }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        } else {
            CategoryListView(mode: mode)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear.readingWidth($rootWidth)
            TabView(selection: $selectedTab) {
                // Weapons first: one list, in the mode you mostly play;
                // each weapon switches modes for its own counts
                let index = 0, mode = primaryMode
                NavigationStack(path: pathBinding(index)) {
                    homeRoot(mode: mode)
                        .navigationDestination(for: Route.self) { route in
                            RouteDestinationView(mode: mode, route: route)
                        }
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            // The title is the mode, with a ▾ to change it
                            ToolbarItem(placement: .principal) {
                                Menu {
                                    Picker("mw4.ui.mostly_play".localized(), selection: $primaryModeRaw) {
                                        ForEach(viewModel.visibleModes) { m in
                                            Label { Text(m.displayName) } icon: { m.menuIcon }.tag(m.rawValue)
                                        }
                                    }
                                    Picker("ct.ui.game".localized(), selection: Binding(
                                        get: { gameStore.game.id },
                                        set: { id in if let game = GameRegistry.game(id) { gameStore.select(game) } })) {
                                        ForEach(GameRegistry.games) { game in
                                            Text(game.name.resolved()).tag(game.id)
                                        }
                                    }
                                    .pickerStyle(.menu)
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(gameStore.game.shortName)
                                            .hitmarkerFont(22)
                                            .foregroundStyle(mode.accent)
                                        Text(mode.displayName)
                                            .hitmarkerFont(22)
                                            .foregroundStyle(Color.appInk)
                                        Image(systemName: "chevron.down.circle.fill")
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(mode.accent)
                                    }
                                }
                                .accessibilityLabel("mw4.ui.mostly_play".localized())
                            }
                            ToolbarItem(placement: .navigationBarTrailing) {
                                Button {
                                    showOnboarding = true
                                } label: {
                                    Image(systemName: "questionmark.circle")
                                }
                            }
                            if hasMasteryColumn {
                                ToolbarItem(placement: .navigationBarTrailing) {
                                    Button {
                                        Haptics.step()
                                        withAnimation(.snappy) { showsMasteryColumn.toggle() }
                                    } label: {
                                        Image(systemName: showsMasteryColumn ? "sidebar.trailing" : "sidebar.right")
                                    }
                                    .accessibilityLabel("mw4.ui.section.mastery".localized())
                                }
                            }
                        }
                }
                .id(mode)
                .environment(\.pushRoute) { route in
                    var path = paths[index] ?? NavigationPath()
                    path.append(route)
                    paths[index] = path
                }
                .tabItem { Label { Text("mw4.ui.section.weapons".localized()) } icon: { Glyph.tab("weapons", fallback: "scope") } }
                .tag(index)

                // iPad has Mastery beside the weapons instead
                if !hasMasteryColumn {
                    NavigationStack { MasteryTabView() }
                        .tabItem { Label { Text("mw4.ui.section.mastery".localized()) } icon: { Glyph.tab("mastery", fallback: "star.circle.fill") } }
                        .tag(2)
                }

                // Item links push here, so a chain of items keeps its back stack
                // and links inside lists don't get the system's disclosure arrows
                if gameStore.game.hasHajin {
                NavigationStack(path: $hajinPath) {
                    HajinView()
                        .navigationDestination(for: HajinItemRoute.self) { route in HajinItemView(id: route.id) }
                        .navigationDestination(for: HajinOrderRoute.self) { route in HajinOrderView(check: route.check) }
                        .navigationDestination(for: HajinScreen.self) { screen in HajinScreenView(screen: screen) }
                }
                .environment(\.hajinOpenItem) { id in hajinPath.append(HajinItemRoute(id: id)) }
                .environment(\.hajinOpenOrder) { check in hajinPath.append(HajinOrderRoute(check: check)) }
                .environment(\.hajinPush) { screen in hajinPath.append(screen) }
                .overlay(alignment: .bottom) { HajinUndoOverlay().padding(.bottom, 70) }
                    .tabItem { Label { Text("mw4.ui.hajin.title".localized()) } icon: { Glyph.tab("map", fallback: "map.fill") } }
                    .tag(Self.hajinTab)
                }

                NavigationStack { StatsView() }
                    .tabItem { Label { Text("mw4.ui.tab.stats".localized()) } icon: { Glyph.tab("stats", fallback: "chart.bar.fill") } }
                    .tag(1)
            }
            .tint(currentAccent)
            // A language switch redraws every screen in the new language.
            .id(languageRaw)
            // A widget tap: mw4camo://mode/<mode>[/weapon/<id>] opens that
            // mode's tab, and the weapon on it when there is one.
            .onOpenURL { url in openLink(url) }
            // A tapped notification's link (see DeepLink.pending)
            .onReceive(NotificationCenter.default.publisher(for: DeepLink.arrived)) { _ in takePendingLink() }
            .onAppear { takePendingLink() }
            .onChange(of: languageRaw) { _ in viewModel.refreshWidgets() }
            .onChange(of: hasMasteryColumn) { column in
                if column, selectedTab == 2 { selectedTab = 0 }
            }
            .onChange(of: startRaw) { _ in viewModel.refreshWidgets() }
            // The title's mode is where the app opens next time, and what
            // the widgets follow
            .onChange(of: primaryModeRaw) { raw in
                if startRaw != raw { startRaw = raw }
            }
            // A mode no longer played falls back in `primaryMode` itself
            .onChange(of: playedRaw) { _ in viewModel.refreshWidgets() }

            #if DEBUG
            if Self.screenshotScreen == "widgets" { WidgetScreenshotView() }
            #endif

            if let banner = viewModel.milestoneBanner {
                ConfettiBurst(colors: banner.titleGradient)
                    .frame(height: 260)
                    .allowsHitTesting(false)
                MilestoneBannerView(banner: banner) {
                    sharingBanner = banner
                    viewModel.milestoneBanner = nil
                }
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .animation(.spring(response: 0.4, dampingFraction: 0.8), value: viewModel.milestoneBanner)
            }
        }
        .onAppear {
            if let screen = Self.screenshotScreen {
                if let m = AppMode(rawValue: screen) { primaryModeRaw = m.rawValue }
                let index = screen == "stats" ? 1 : screen == "hajin" ? Self.hajinTab : screen == "mastery" ? 2 : 0
                selectedTab = index
                if let route = Self.screenshotRoute {
                    var path = NavigationPath()
                    path.append(route)
                    paths[index] = path
                }
                splashDone = true
                // The store shot of the game picker: onboarding's first page
                if screen == "games" { showOnboarding = true }
                return
            }
            // Weapons opens in the mode last picked in its title
            if !startRaw.isEmpty {
                primaryModeRaw = AppMode.start(startRaw, played: playedRaw).rawValue
            }
            // The tab picked in Customise; Mastery is beside the weapons on
            // an iPad, so that opens on Weapons
            switch StartTab(rawValue: startTabRaw) ?? .weapons {
            case .weapons: selectedTab = 0
            case .mastery: selectedTab = hasMasteryColumn ? 0 : 2
            case .dmz: selectedTab = gameStore.game.hasHajin ? Self.hajinTab : 0
            case .stats: selectedTab = 1
            }
            if !hasOnboarded { showOnboarding = true }
            // A widget's link that switched game: open it now
            if let link = GameStore.pendingLink {
                GameStore.pendingLink = nil
                openLink(link)
            }
        }
        .overlay {
            if !splashDone, Self.screenshotScreen == nil {
                SplashView(isFinishing: splashFinishing)
                    .transition(.identity)
                    .task {
                        // Long enough to read the mark, short enough not to be
                        // in the way on every cold start.
                        try? await Task.sleep(nanoseconds: 1_600_000_000)
                        withAnimation(.easeOut(duration: 0.55)) { splashFinishing = true }
                        try? await Task.sleep(nanoseconds: 600_000_000)
                        splashDone = true
                    }
            }
        }
        #if DEBUG
        // Completes a weapon's remaining base camos through the real
        // toggleCamo path, so the whole rating chain (checkMilestone ->
        // shouldAsk -> token -> guard -> requestReview) can be driven from
        // the command line. Seed a save a weapon short of a milestone, then
        // launch with MW4_FORCE_COMPLETE=<weaponId>.
        .task {
            guard let raw = ProcessInfo.processInfo.environment["MW4_FORCE_COMPLETE"],
                  let weaponId = Int(raw) else { return }
            var waited = 0
            while viewModel.catalog == nil, waited < 200 {
                try? await Task.sleep(for: .milliseconds(50)); waited += 1
            }
            try? await Task.sleep(for: .seconds(1))
            let mode = ProcessInfo.processInfo.environment["MW4_FORCE_MODE"] ?? AppMode.multiplayer.rawValue
            let before = viewModel.weaponsWithBaseCamosComplete
            for camo in viewModel.camos(weaponId: weaponId, mode: mode)
            where !viewModel.isCamoComplete(mode: mode, weaponId: weaponId, camo: camo) {
                viewModel.toggleCamo(mode: mode, weaponId: weaponId, camo: camo)
            }
            print("MW4REVIEW forced weapon \(weaponId): complete \(before) -> \(viewModel.weaponsWithBaseCamosComplete), token \(viewModel.reviewRequestToken)")
        }
        // MW4_IMPORT=<file> runs Customise's import on an old app's export
        // and prints what it brought in.
        .task {
            guard let path = ProcessInfo.processInfo.environment["MW4_IMPORT"] else { return }
            var waited = 0
            while viewModel.catalog == nil, waited < 200 {
                try? await Task.sleep(for: .milliseconds(50)); waited += 1
            }
            do {
                let progress = try LegacyImport.read(try Data(contentsOf: URL(fileURLWithPath: path)), into: viewModel)
                viewModel.applyImport(progress)
                let mode = viewModel.visibleModes.first?.rawValue ?? ""
                let camos = viewModel.camos(weaponId: 0, mode: mode)
                print("MW4IMPORT weapons=\(progress.weapons.count) level=\(viewModel.level(for: 0)) "
                      + camos.map { "\($0.name.resolved())=\(viewModel.camoAmount(mode: mode, weaponId: 0, camo: $0))" }.joined(separator: ",")
                      + " gold=\(viewModel.completionistAmount(mode: mode, weaponId: 0, step: 0))"
                      + " badges=" + viewModel.allCamos(weaponId: 0, mode: mode).filter { $0.extra == true }
                        .map { "\(viewModel.camoAmount(mode: mode, weaponId: 0, camo: $0))" }.joined(separator: "/"))
            } catch {
                print("MW4IMPORT failed \(error)")
            }
        }
        // MW4_SHARE_CARDS=1 writes the progress card and a Gold milestone
        // card to the app's tmp folder, to look at without tapping through.
        .task {
            guard ProcessInfo.processInfo.environment["MW4_SHARE_CARDS"] != nil else { return }
            var waited = 0
            while viewModel.catalog == nil || hajin.guide == nil, waited < 200 {
                try? await Task.sleep(for: .milliseconds(50)); waited += 1
            }
            let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            let progress = ShareCard.render(ProgressCardView(data: ShareCard.Progress(viewModel: viewModel, hajin: hajin)))
            try? progress?.pngData()?.write(to: dir.appendingPathComponent("share_progress.png"))
            let weaponId = viewModel.allWeapons.first?.weaponId
            let banner = MilestoneBanner(id: UUID(), title: String(format: "mw4.ui.milestone.unlocked_title".localized(), "Gold"),
                                         subtitle: "", titleGradient: .gold, icon: "medal.fill", weaponId: weaponId,
                                         mode: viewModel.visibleModes.first?.rawValue,
                                         imageURL: viewModel.visibleModes.first?.completionist.steps.first?.imageURL)
            let milestone = await ShareCard.milestoneImage(banner, viewModel: viewModel)
            try? milestone?.pngData()?.write(to: dir.appendingPathComponent("share_milestone.png"))
            print("MW4SHARE \(dir.path) \(ShareCard.milestoneMessage(banner, viewModel: viewModel))")
        }
        // Preview video: wait for make.sh to start recording (it drops `ss_go`
        // in the app's tmp dir), then play the take. Every change goes through
        // the real setCamoAmount / toggleCamo path, so the progress bars, the
        // milestone banner and its confetti are the app's own behaviour and not
        // a mock-up. `suggest` and `stats` are stills: the harness only has to
        // leave them alone on a settled screen.
        .task {
            guard let take = Self.demoTake else { return }
            var waited = 0
            while viewModel.catalog == nil, waited < 200 {
                try? await Task.sleep(for: .milliseconds(50)); waited += 1
            }
            let go = (NSTemporaryDirectory() as NSString).appendingPathComponent("ss_go")
            while !FileManager.default.fileExists(atPath: go) {
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard take == "grind" else { return }
            let mode = AppMode.warzone.rawValue
            // Its Special camos: the Military ones come with its level
            let camos = viewModel.camos(weaponId: Self.demoWeaponId, mode: mode)
                .filter { viewModel.militaryLevel(mode: mode, weaponId: Self.demoWeaponId, camo: $0) == nil }
            guard camos.count >= 2 else { return }
            let filling = camos[camos.count - 2], last = camos[camos.count - 1]
            // The times here and the segment times in
            // Tools/preview/assemble.py describe the same clock: recording
            // time = this time + 1.0s. Change one, change the other.
            try? await Task.sleep(for: .seconds(2.5))
            viewModel.setCamoAmount(mode: mode, weaponId: Self.demoWeaponId, camo: filling,
                                    amount: filling.requirement?.amount ?? 1)
            try? await Task.sleep(for: .seconds(3))
            viewModel.toggleCamo(mode: mode, weaponId: Self.demoWeaponId, camo: last)
        }
        #endif
        .onChange(of: viewModel.reviewRequestToken) { token in
            // 0 is the initial value, not a request; the token only ever
            // counts up from a weapon actually being finished.
            guard token > 0 else { return }
            // A system rating sheet in the middle of a take would end up in
            // the App Store preview.
            guard Self.demoTake == nil else { return }
            Task {
                // Let the celebration land first: the milestone banner and
                // its confetti are up for 6s, and a system rating sheet on
                // top of that is both ugly and a worse moment to ask.
                try? await Task.sleep(nanoseconds: TrackerViewModel.bannerNanoseconds + 500_000_000)
                guard viewModel.milestoneBanner == nil, sharingBanner == nil, !showOnboarding, splashDone else { return }
                // Only spend the milestone once the prompt is really handed
                // over, so a suppressed one is retried on the next weapon.
                ReviewPrompt.markPrompted(weaponsComplete: viewModel.weaponsWithBaseCamosComplete)
                requestReview()
            }
        }
        // A camo icon earned: say so once the celebration has finished. It
        // also looks again whenever whatever was in the way closes (the share
        // sheet, What's New) and when the app comes back, so an icon earned
        // while something else was showing is still announced.
        .onChange(of: viewModel.milestoneBanner == nil) { cleared in
            if cleared { announceNewIcon() }
        }
        .onChange(of: sharingBanner == nil) { closed in
            if closed { announceNewIcon() }
        }
        .onChange(of: showWhatsNew) { open in
            if !open { announceNewIcon() }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { announceNewIcon() }
        }
        .alert("ct.icon_unlock.title".localized(), isPresented: Binding(get: { iconUnlock != nil }, set: { if !$0 { iconUnlock = nil } }),
               presenting: iconUnlock) { _ in
            Button("ct.icon_unlock.choose".localized()) { showIconPicker = true }
            Button("ct.icon_unlock.later".localized(), role: .cancel) {}
        } message: { choice in
            Text(choice.needsPremium && !premium.isPremium
                 ? String(format: "ct.icon_unlock.premium".localized(), choice.title)
                 : String(format: "ct.icon_unlock.body".localized(), choice.title))
        }
        .sheet(isPresented: $showIconPicker) {
            NavigationStack { AppIconPicker(accent: currentAccent) }
                .environmentObject(viewModel)
        }
        // After the splash, once per update, never over onboarding
        .onChange(of: splashDone) { done in
            // The ad questions wait for this, and then for What's New
            if done { Task { try? await Task.sleep(nanoseconds: 1_000_000_000); Ads.screenReady = true } }
            if done, Self.screenshotScreen == nil, !showOnboarding, WhatsNew.shouldShow(hasOnboarded: hasOnboarded) {
                showWhatsNew = true
            }
            // Note the icons already earned before this version, so only
            // ones earned from here on are announced
            if done, UserDefaults.standard.stringArray(forKey: IconUnlocks.key) == nil {
                _ = IconUnlocks.newlyEarned(viewModel)
            }
            #if DEBUG
            // Screenshots: Premium in an ad's place, as when no ad loaded
            if done, ProcessInfo.processInfo.environment["SS_HOUSE_AD"] == "1" {
                Task { try? await Task.sleep(for: .seconds(1)); Interstitials.shared.debugOfferPremium() }
            }
            // Screenshots: the unlock notice for an icon, e.g. SS_ICON_UNLOCK=platinum
            if done, let raw = ProcessInfo.processInfo.environment["SS_ICON_UNLOCK"] {
                iconUnlock = AppIconChoice(rawValue: raw)
            }
            #endif
        }
        .sheet(isPresented: $showWhatsNew) {
            WhatsNewSheet(accent: currentAccent).environmentObject(viewModel)
        }
        .sheet(item: $sharingBanner) { banner in
            MilestoneShareSheet(banner: banner)
                .environmentObject(viewModel)
        }
        .fullScreenCover(isPresented: $showOnboarding) {
            OnboardingView(asksForNotifications: !hasOnboarded) {
                if !hasOnboarded {
                    BackgroundRefreshCoordinator.requestNotificationPermission()
                }
                // A fresh install starts on this version: nothing is "new"
                if !hasOnboarded { WhatsNew.markSeen() }
                hasOnboarded = true
                showOnboarding = false
                // The game picked in the walkthrough gets its tracker now
                let picked = GameRegistry.current
                if picked != gameStore.game {
                    gameStore.select(picked)
                }
            }
            .environmentObject(viewModel)
        }
    }

    /// A widget tap: mw4camo://mode/<mode>[/weapon/<id>][?game=<game>]
    /// opens the mode's tab, and the weapon on it when there is one, in the
    /// widget's game (switching to it first).
    private func takePendingLink() {
        guard let url = DeepLink.pending else { return }
        DeepLink.pending = nil
        openLink(url)
    }

    private func openLink(_ url: URL) {
        guard let target = DeepLink.parse(url) else { return }
        if let gameID = target.game, gameID != gameStore.game.id, let game = GameRegistry.game(gameID) {
            // The screens rebuild for the new game and open it on appearing
            GameStore.pendingLink = url
            gameStore.select(game)
            return
        }
        // The named mode if the player plays it, else the one they're on
        let mode = target.mode.flatMap(AppMode.init(rawValue:)).flatMap { viewModel.visibleModes.contains($0) ? $0 : nil }
            ?? primaryMode
        // The Weapons tab, in that mode
        primaryModeRaw = mode.rawValue
        selectedTab = 0
        var path = NavigationPath()
        if let route = target.route { path.append(route) }
        paths[0] = path
    }

    private var currentAccent: Color {
        primaryMode.accent
    }
}

extension ContentView {
    /// Shows the unlock notice for an icon earned since last time, once
    /// nothing else is on screen; an icon is only marked as announced when
    /// its notice is shown.
    func announceNewIcon() {
        guard Self.screenshotScreen == nil, Self.demoTake == nil else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard iconUnlock == nil, viewModel.milestoneBanner == nil, sharingBanner == nil,
                  !showOnboarding, !showWhatsNew, !showIconPicker, splashDone else { return }
            iconUnlock = IconUnlocks.newlyEarned(viewModel)
        }
    }
}

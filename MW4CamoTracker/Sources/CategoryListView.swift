import StoreKit
import SwiftUI
import UniformTypeIdentifiers

/// Top of each mode tab: a Suggested section (what to grind next), the shared
/// weapon categories (from the catalog), and that mode's own mode-exclusive
/// objectives, if it has any (DMZ only, for now).
struct CategoryListView: View {
    let mode: AppMode
    @EnvironmentObject private var viewModel: TrackerViewModel
    @State private var searchQuery = ""
    @State private var width: CGFloat = 0
    private var columns: Int { WideLayout.columns(for: width) }

    /// Shared across every mode tab (same idea as the sibling BO7 Camo
    /// Tracker app's `FilterContext`, minus the cross-screen sync it needs
    /// for its separate Home/Weapon-Detail screens — this app's filter only
    /// ever drives the one list it sits above).
    @AppStorage("mw4_category_sort") private var sortRaw = ProgressSort.natural.rawValue
    @AppStorage("mw4_category_filter") private var filterRaw = CompletionFilter.all.rawValue
    private static let sortOptions: [ProgressSort] = [.natural, .alphabetical, .progressDesc, .progressAsc]

    private var sort: ProgressSort { ProgressSort(rawValue: sortRaw) ?? .natural }
    private var filter: CompletionFilter { CompletionFilter(rawValue: filterRaw) ?? .all }
    private var sortBinding: Binding<ProgressSort> {
        Binding(get: { sort }, set: { sortRaw = $0.rawValue })
    }
    private var filterBinding: Binding<CompletionFilter> {
        Binding(get: { filter }, set: { filterRaw = $0.rawValue })
    }

    private var weaponCategories: [WeaponCategory] { viewModel.categories(mode: mode.rawValue) }
    private var objectiveCategories: [Category] { viewModel.modes[mode.rawValue]?.objectives ?? [] }
    /// Ranked across every weapon, so worked out once per redraw.
    private var allSuggestions: [Suggestion] { viewModel.suggestions(mode: mode.rawValue) }
    /// Free players see the top suggestion; Premium, all of them.
    private func shown(_ all: [Suggestion]) -> [Suggestion] { premium.isPremium ? all : Array(all.prefix(1)) }
    @ObservedObject private var premium = Premium.shared
    @ObservedObject private var syncState = CloudSyncState.shared
    @State private var showsPremium = false
    /// A pull to refresh that couldn't check: said only then, never for
    /// the quiet checks at launch and on coming back to the app.
    @State private var refreshFailed = false

    /// `weaponCategories` after the Filter/Sort pills are applied — everything
    /// else (Suggested, Pinned, Objectives) is untouched, since those aren't
    /// the flat browsable list this control is for.
    /// The class the weapon list shows (-1: every weapon), and the list's
    /// filter and sort, shared with a class's own weapon list.
    @AppStorage("mw4_home_class") private var classId = -1
    @AppStorage("mw4_weapon_sort") private var weaponSortRaw = ProgressSort.natural.rawValue
    @AppStorage("mw4_weapon_filter") private var weaponFilterRaw = WeaponFilter.all.rawValue
    private var weaponSortOptions: [ProgressSort] {
        let all: [ProgressSort] = [.natural, .alphabetical, .progressDesc, .progressAsc, .closest, .level]
        return viewModel.quickTick ? all.filter { $0 != .level } : all
    }
    private var weaponSort: ProgressSort {
        let saved = ProgressSort(rawValue: weaponSortRaw) ?? .natural
        return weaponSortOptions.contains(saved) ? saved : .natural
    }
    private var weaponFilterBinding: Binding<WeaponFilter> {
        Binding(get: { WeaponFilter(rawValue: weaponFilterRaw) ?? .all }, set: { weaponFilterRaw = $0.rawValue })
    }
    private var weaponSortBinding: Binding<ProgressSort> {
        Binding(get: { weaponSort }, set: { weaponSortRaw = $0.rawValue })
    }

    private var displayedWeapons: [WeaponEntry] {
        let filter = WeaponFilter(rawValue: weaponFilterRaw) ?? .all
        var weapons = (weaponCategories.first { $0.categoryId == classId }.map { [$0] } ?? weaponCategories)
            .flatMap(\.weapons)
            .filter { viewModel.matches(filter, mode: mode.rawValue, weaponId: $0.weaponId) }
        func progress(_ w: WeaponEntry) -> Double { viewModel.camoProgressFraction(weaponId: w.weaponId, mode: mode.rawValue) }
        func level(_ w: WeaponEntry) -> Double {
            Double(viewModel.prestige(for: w.weaponId)) + Double(viewModel.level(for: w.weaponId)) / Double(max(viewModel.maxLevel(for: w), 1))
        }
        switch weaponSort {
        case .natural: break
        case .alphabetical: weapons.sort { $0.name.resolved().localizedCaseInsensitiveCompare($1.name.resolved()) == .orderedAscending }
        case .progressDesc: weapons.sort { progress($0) > progress($1) }
        case .progressAsc: weapons.sort { progress($0) < progress($1) }
        case .level: weapons.sort { level($0) > level($1) }
        case .closest: weapons = viewModel.closestFirst(weapons, mode: mode.rawValue)
        }
        return weapons
    }

    /// All, then each class: tap one to narrow the list to it.
    private var classChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("mw4.ui.filter.all".localized(), id: -1)
                ForEach(weaponCategories) { category in
                    chip(category.name.resolved(), id: category.categoryId)
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private func chip(_ title: String, id: Int) -> some View {
        let on = classId == id
        return Button { classId = id } label: {
            // Lit like the tab switchers: a tint of the accent and its edge
            Text(title)
                .hitmarkerFont(14)
                .foregroundStyle(on ? Color.appInk : Color.appInkMuted)
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(on ? mode.accent.opacity(0.18) : Color.appSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(on ? mode.accent.opacity(0.7) : Color.appSurface2, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("classChip.\(id)")
    }

    private var displayedCategories: [WeaponCategory] {
        var categories = weaponCategories
        switch filter {
        case .all:
            break
        case .incomplete:
            categories = categories.filter {
                !$0.weapons.isEmpty && viewModel.goldWeaponCount(in: $0, mode: mode.rawValue) < $0.weapons.count
            }
        case .complete:
            categories = categories.filter {
                !$0.weapons.isEmpty && viewModel.goldWeaponCount(in: $0, mode: mode.rawValue) == $0.weapons.count
            }
        }
        switch sort {
        case .natural, .level, .closest:
            break
        case .alphabetical:
            categories.sort { $0.name.resolved().localizedCaseInsensitiveCompare($1.name.resolved()) == .orderedAscending }
        case .progressDesc:
            categories.sort { viewModel.weaponCategoryProgressFraction($0, mode: mode.rawValue) > viewModel.weaponCategoryProgressFraction($1, mode: mode.rawValue) }
        case .progressAsc:
            categories.sort { viewModel.weaponCategoryProgressFraction($0, mode: mode.rawValue) < viewModel.weaponCategoryProgressFraction($1, mode: mode.rawValue) }
        }
        return categories
    }

    /// Every weapon across every category, flattened — the search results are
    /// a single flat list (matching the shipped trackers' weapon search),
    /// not scoped to whichever category you happened to be browsing.
    private var searchResults: [WeaponEntry] {
        guard !searchQuery.isEmpty else { return [] }
        return weaponCategories.flatMap(\.weapons).filter {
            $0.name.resolved().localizedCaseInsensitiveContains(searchQuery)
        }
    }

    private var pinnedWeapons: [WeaponEntry] {
        viewModel.visiblePinnedWeaponIds.compactMap { viewModel.weapon(id: $0) }
    }


    /// The tab's sections in the order and with the visibility the player
    /// chose in Customise.
    @AppStorage(HomeLayout.orderKey) private var layoutOrder = ""
    @AppStorage(HomeLayout.hiddenKey) private var layoutHidden = ""
    @State private var isCustomising = false
    private var layout: HomeLayout { HomeLayout(order: layoutOrder, hidden: layoutHidden) }

    @ViewBuilder
    private func sectionView(_ section: HomeSection) -> some View {
        switch section {
        case .summary:
            // No separate leading hero ring — with Gold/tier1/tier2/
            // tier3 (and, once earned, 100%+) all shown as their own
            // labeled rings below, an extra unlabeled blended ring
            // next to them read as redundant clutter rather than a
            // distinct number worth acting on.
            StatSummaryCard(
                stats: {
                    // Out of the launch roster until it's done; 100%+
                    // then counts every weapon
                    let total = viewModel.launchRoster(mode: mode.rawValue)
                    let capped: (Int) -> Int = { viewModel.launchProgress($0, mode: mode.rawValue).done }
                    let fraction: (Int, Int) -> Double = { done, of in of > 0 ? Double(done) / Double(of) : 0 }
                    let completeCount = capped(viewModel.totalGoldWeaponCount(mode: mode.rawValue))
                    let harmonicCount = capped(viewModel.harmonicBreakCount(mode: mode.rawValue))
                    let final = mode.completionist.final
                    let finalCount = capped(viewModel.finalCamoCount(mode: mode.rawValue))
                    let tiers = mode.masteryCamos
                    // The camos in order: Gold, Platinum, Harmonic Break,
                    // Divergence; once Divergence is on every weapon, the
                    // Mastery camo being worked on takes its place
                    let locks = CategoryStats.Locks(viewModel: viewModel, mode: mode)
                    let steps = mode.completionist.steps
                    // A mode with no Mastery camos counts weapons with every camo
                    let gold = steps.first
                    var stats: [StatSummaryCard.Stat] = [
                        .init(value: "\(completeCount)/\(total)", label: gold?.name ?? "ct.filter.all_camos".localized(), labelGradient: total > 0 && completeCount == total ? (gold?.gradient ?? .gold) : nil, ringFraction: fraction(completeCount, total), ringColor: .camoGold)
                    ]
                    // Platinum, then Harmonic Break (a two-step game has just the one)
                    for step in steps.indices.dropFirst() {
                        let camo = steps[step]
                        let count = capped(viewModel.completionistCount(mode: mode.rawValue, step: step))
                        stats.append(.init(value: "\(count)/\(total)", label: camo.name, labelGradient: total > 0 && count == total ? camo.gradient : nil, ringFraction: fraction(count, total), ringColor: camo.color, ringGradient: camo.gradient, lockedHint: step == 2 && count == 0 ? locks.harmonic : nil))
                    }
                    let divergenceDone = !mode.hasFinalCamo || (total > 0 && finalCount >= total)
                    if divergenceDone {
                        if GameRegistry.hasMastery {
                            // The whole ladder, scrolled to the Mastery camo
                            // being worked on (see `summaryFocus`): Divergence
                            // stays, then each Mastery camo
                            if mode.hasFinalCamo {
                                stats.append(.init(value: "\(finalCount)/\(total)", label: final.name, labelGradient: final.gradient, ringFraction: fraction(finalCount, total), ringColor: final.color, ringGradient: final.gradient))
                            }
                            for (index, camo) in [tiers.tier1, tiers.tier2, tiers.tier3].enumerated() {
                                let each = index + 1
                                let progress = viewModel.masteryProgress(mode: mode.rawValue, tier: each)
                                let done = viewModel.isMasteryAchieved(mode: mode.rawValue, tier: each)
                                stats.append(.init(value: "\(done ? max(progress.total, progress.done) : progress.done)/\(progress.total)", label: camo.name,
                                                   labelGradient: done ? camo.gradient : nil,
                                                   ringFraction: done ? 1 : fraction(progress.done, progress.total), ringColor: camo.color, ringGradient: camo.gradient,
                                                   lockedHint: !done && progress.done == 0 ? locks.mastery(tier: each) : nil))
                            }
                        }
                    } else {
                        stats.append(.init(value: "\(finalCount)/\(total)", label: final.name, labelGradient: nil, ringFraction: fraction(finalCount, total), ringColor: final.color, ringGradient: final.gradient, lockedHint: finalCount == 0 ? locks.final : nil))
                    }
                    // Only worth showing once the last Mastery camo is
                    // earned (or, in a game without Mastery, the last
                    // Completionist camo on the launch roster); before
                    // then "100%+" is a goal past one not reached yet.
                    if GameRegistry.hasMastery ? viewModel.isMasteryAchieved(mode: mode.rawValue, tier: 3)
                        : (mode.hasFinalCamo ? finalCount : harmonicCount) >= total {
                        let fullRoster = viewModel.fullRosterFinalProgress(mode: mode.rawValue)
                        stats.append(.init(value: "\(fullRoster.done)/\(fullRoster.total)", label: "mw4.ui.stats.100_plus".localized(), labelGradient: viewModel.is100PlusAchieved(mode: mode.rawValue) ? .platinum : nil, ringFraction: fraction(fullRoster.done, fullRoster.total), ringColor: .camoPlatinum, ringGradient: .platinum))
                    }
                    return stats
                }(),
                focus: summaryFocus
            )
            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            .listRowBackground(Color.clear)

        case .pinned:
            if !pinnedWeapons.isEmpty {
                Section(heading: "mw4.ui.section.pinned".localized()) {
                    // Always the full row, even in a grid: a pin is its own
                    // card, and half a row beside a gap looks lost.
                    CardGrid(items: pinnedWeapons, columns: columns, fillsRow: true, route: { .weapon($0.weaponId) }) { weapon in
                        WeaponRow(mode: mode, weapon: weapon)
                    }
                }
            }

        case .suggested:
            let all = allSuggestions
            let suggestions = shown(all)
            if !suggestions.isEmpty {
                Section(heading: "mw4.ui.section.suggested".localized()) {
                    CardGrid(items: suggestions, columns: columns, route: { .weapon($0.weaponId) }) { suggestion in
                        SuggestionRow(mode: mode, suggestion: suggestion)
                    }
                    // Free: the rest of the list is Premium's
                    if all.count > suggestions.count {
                        Button { showsPremium = true } label: {
                            Label(String(format: "mw4.ui.premium.more_suggestions".localized(), all.count - suggestions.count),
                                  systemImage: "sparkles")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(mode.accent)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderless)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                }
            }

        case .weapons:
            if !weaponCategories.isEmpty {
                Section {
                    classChips
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    // A class picked: its Gold, Platinum, Harmonic Break
                    // and Divergence, as on the class's own page
                    if let picked = weaponCategories.first(where: { $0.categoryId == classId }) {
                        StatSummaryCard(stats: CategoryStats.stats(viewModel: viewModel, category: picked, mode: mode))
                            .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 34))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    // Lined up with the cards below (whose chevron sits
                    // outside the card), no rules either side
                    HStack(spacing: 8) {
                        FilterSortMenu(title: "mw4.ui.filter".localized(), options: WeaponFilter.options(steps: viewModel.stepCount(mode: mode.rawValue)), label: { $0.label(mode: mode) }, accent: mode.textAccent, selection: weaponFilterBinding, section: { $0.section }, hint: { $0.hint(mode: mode) })
                        FilterSortMenu(title: "mw4.ui.sort".localized(), options: weaponSortOptions, label: { $0.label }, accent: mode.textAccent, selection: weaponSortBinding)
                    }
                    .padding(.trailing, 22)
                    .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 6, trailing: 12))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                    if displayedWeapons.isEmpty {
                        FilterEmptyRow()
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    } else {
                        // Weapons first: every gun, or one class, straight to its camos
                        CardGrid(items: displayedWeapons, columns: columns, route: { .weapon($0.weaponId) }) { weapon in
                            WeaponRow(mode: mode, weapon: weapon)
                        }
                    }
                } header: {
                    ListHeading("mw4.ui.section.weapons".localized())
                }
            }

        case .live:
            let live = viewModel.liveObjectives(mode: mode.rawValue)
            if !live.isEmpty {
                Section(heading: "mw4.ui.section.live".localized()) {
                    CardGrid(items: live, columns: columns, route: { .objectiveItem(categoryId: $0.categoryId, itemId: $0.item.itemId) }) { entry in
                        LiveObjectiveRow(mode: mode, entry: entry, category: objectiveCategories.first { $0.categoryId == entry.categoryId })
                    }
                }
            }

        case .objectives:
            if !objectiveCategories.isEmpty {
                Section(heading: "mw4.ui.section.objectives".localized()) {
                    CardGrid(items: objectiveCategories, columns: columns, route: { .objectiveCategory($0.categoryId) }) { category in
                        ObjectiveCategoryRow(mode: mode, category: category)
                    }
                }
            }
        }
    }

    /// The header's column to open on once it scrolls (past Divergence
    /// with Mastery): the Mastery camo being worked on, or the last.
    private var summaryFocus: Int? {
        guard GameRegistry.hasMastery else { return nil }
        let total = viewModel.launchRoster(mode: mode.rawValue)
        guard !mode.hasFinalCamo || (total > 0 && viewModel.launchProgress(viewModel.finalCamoCount(mode: mode.rawValue), mode: mode.rawValue).done >= total) else { return nil }
        // All three earned: 100%+ comes after them
        let tier = (1...3).first { !viewModel.isMasteryAchieved(mode: mode.rawValue, tier: $0) } ?? 4
        // Gold and the steps after it, Divergence, then the tiers
        return mode.completionist.steps.count + (mode.hasFinalCamo ? 1 : 0) + tier - 1
    }

    var body: some View {
        ZStack {
            AppBackground(accent: mode.accent)
            List {
                if !searchQuery.isEmpty {
                    if searchResults.isEmpty {
                        FilterEmptyRow(text: String(format: "ct.ui.search.none".localized(), searchQuery))
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    } else {
                        CardGrid(items: searchResults, columns: columns, route: { .weapon($0.weaponId) }) { weapon in
                            WeaponRow(mode: mode, weapon: weapon)
                        }
                    }
                } else {
                    NoticeCard(accent: mode.accent)
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    WidgetTipCard(accent: mode.accent)
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    ForEach(layout.visible) { section in
                        sectionView(section)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .listStyle(.plain)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { AdBanner(placement: "weapons") }
        // Back from a weapon: now and then a full-screen ad (see `Interstitials`)
        .onAppear { Interstitials.shared.weaponClosed() }
        .readingWidth($width)
        .searchable(text: $searchQuery, prompt: "mw4.ui.search_weapons".localized())
        .navigationTitle(mode.displayName)
        .refreshable {
            await viewModel.refresh()
            refreshFailed = viewModel.refreshError != nil
        }
        .alert("ct.ui.refresh.failed".localized(), isPresented: $refreshFailed) {
            Button("mw4.ui.done".localized(), role: .cancel) {}
        } message: {
            Text("ct.ui.refresh.failed_message".localized())
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { isCustomising = true } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .accessibilityLabel("mw4.ui.customise".localized())
                .accessibilityIdentifier("customiseHome")
            }
        }
        .onAppear {
            #if DEBUG
            // `SS_CUSTOMISE=1` opens Customise for a screenshot.
            if ProcessInfo.processInfo.environment["SS_CUSTOMISE"] == "1" { isCustomising = true }
            #endif
        }
        .sheet(isPresented: $showsPremium) { PremiumView() }
        .sheet(isPresented: $isCustomising) {
            CustomiseHomeSheet(
                order: $layoutOrder, hidden: $layoutHidden, accent: mode.accent,
                // Objectives only when some mode has any (none at launch).
                offered: HomeSection.allCases.filter {
                    switch $0 {
                    case .objectives, .live: return viewModel.modes.values.contains { !$0.objectives.isEmpty }
                    default: return true
                    }
                }
            )
            .environmentObject(viewModel)
        }
    }

}

private struct SuggestionRow: View {
    let mode: AppMode
    let suggestion: Suggestion

    private var fraction: Double { suggestion.progress }

    /// The camo's own gradient when it has one, else its color.
    private var badgeFill: AnyShapeStyle {
        if let colors = suggestion.gradient, colors.count > 1 {
            return AnyShapeStyle(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        return AnyShapeStyle(suggestion.highlight ?? mode.accent)
    }

    private var subtitleStyle: AnyShapeStyle {
        if let colors = suggestion.gradient, colors.count > 1 {
            return AnyShapeStyle(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
        }
        return AnyShapeStyle(Color.appInkMuted)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: suggestion.highlight != nil ? "diamond.fill" : "arrow.up.forward")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.appBackground)
                .frame(width: 30, height: 30)
                .background(Circle().fill(badgeFill))

            VStack(alignment: .leading, spacing: 4) {
                Text(suggestion.title)
                    .scaledFont(15, weight: .semibold)
                    .foregroundStyle(Color.appInk)
                Text(suggestion.subtitle)
                    .scaledFont(12.5, weight: suggestion.gradient != nil ? .semibold : .regular)
                    .foregroundStyle(subtitleStyle)
                ProgressBar(fraction: fraction, accent: mode.accent)
            }

            Spacer(minLength: 8)
            Text(fraction.percentText)
                .scaledFont(13, weight: .semibold, design: .monospaced)
                .foregroundStyle(mode.textAccent)
        }
        .padding(12)
        .borderedCard()
    }
}

private struct WeaponCategoryRow: View {
    let mode: AppMode
    let category: WeaponCategory
    @EnvironmentObject private var viewModel: TrackerViewModel


    /// The best Completionist camo every weapon in this category has, for
    /// the card's border: the final camo, else Harmonic Break, else none.
    private var categoryAccent: Color? {
        guard !category.weapons.isEmpty else { return nil }
        let count = category.weapons.count
        if mode.hasFinalCamo, viewModel.categoryFinalCount(category, mode: mode.rawValue) == count { return mode.completionist.final.color }
        if mode.stepCount > 0, viewModel.categoryCompletionistCount(category, mode: mode.rawValue, step: mode.lastStepIndex) == count { return mode.lastStep.color }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                Text("\(category.weapons.count) \("mw4.ui.section.weapons".localized())")
                    .scaledFont(11, weight: .bold)
                    .textCase(.uppercase)
                    .foregroundStyle(Color.appInkMuted)
                Spacer(minLength: 8)
                ClassIcon(category: category, height: 14, maxWidth: 44)
                    .foregroundStyle(categoryAccent ?? Color.appInkMuted)
            }

            Text(category.name.resolved())
                .hitmarkerFont(16)
                .foregroundStyle(Color.appInk)

            // The same rings as this category's own weapon-list header.
            StatSummaryCard(
                stats: CategoryStats.stats(viewModel: viewModel, category: category, mode: mode),
                bordered: false,
                horizontalPadding: 0,
                verticalPadding: 4
            )
        }
        .padding(12)
        .borderedCard(accent: categoryAccent)
    }
}

/// A live BlackCell season or event on the mode tab: what it is, when it
/// ends and how far along it is.
private struct LiveObjectiveRow: View {
    let mode: AppMode
    let entry: LiveObjective
    let category: Category?
    @EnvironmentObject private var viewModel: TrackerViewModel

    private var fraction: Double {
        viewModel.objectiveProgressFraction(of: entry.item, mode: mode.rawValue, categoryId: entry.categoryId)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(category?.name.resolved() ?? "")
                    .scaledFont(11, weight: .bold)
                    .textCase(.uppercase)
                    .foregroundStyle(Color.appInkMuted)
                if let scope = viewModel.objectiveScope(categoryId: entry.categoryId, itemId: entry.item.itemId) {
                    ObjectiveScopeTag(scope: scope, accent: mode.accent)
                }
                Spacer()
                if let end = entry.item.endDate {
                    Text(String(format: "mw4.ui.objective.ends".localized(), end.formatted(.dateTime.day().month(.abbreviated))))
                        .scaledFont(11, weight: .semibold)
                        .foregroundStyle(Color.appInkMuted)
                }
            }
            Text(entry.item.name.resolved())
                .hitmarkerFont(16)
                .foregroundStyle(Color.appInk)
            ProgressBar(fraction: fraction, accent: mode.accent)
        }
        .padding(12)
        .borderedCard(accent: fraction >= 1 ? mode.accent : nil)
    }
}

private struct ObjectiveCategoryRow: View {
    let mode: AppMode
    let category: Category
    @EnvironmentObject private var viewModel: TrackerViewModel

    private var fraction: Double { viewModel.objectiveProgressFraction(of: category, mode: mode.rawValue) }
    private var isComplete: Bool { fraction >= 1 && !category.items.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(format: "mw4.ui.objective.count".localized(), category.items.count))
                .scaledFont(11, weight: .bold)
                .textCase(.uppercase)
                .foregroundStyle(Color.appInkMuted)
            Text(category.name.resolved())
                .hitmarkerFont(16)
                .foregroundStyle(Color.appInk)
            ProgressBar(fraction: fraction, accent: mode.accent)
        }
        .padding(12)
        .borderedCard(accent: isComplete ? mode.accent : nil)
    }
}


/// A weapon category's three rings, on its card here and atop its own weapon
/// list: camo lists complete, Harmonic Break, and the final camo.
enum CategoryStats {
    /// What a mode-wide step still waits for, nil once it's open: Harmonic
    /// Break on every Platinum, the final camo on enough Harmonic Breaks,
    /// Mastery on the final camo (or the tier before). Worded as a need
    /// ("Needs 33 Platinum"): in the count's place, "0/33 Platinum" read as
    /// a count. How many there are so far is in the column beside it.
    @MainActor
    struct Locks {
        let viewModel: TrackerViewModel
        let mode: AppMode

        static func needs(_ count: Int, _ camo: String) -> String {
            String(format: "ct.lock.needs".localized(), count, camo)
        }

        var harmonic: String? {
            guard mode.stepCount > 2 else { return nil }
            let gate = viewModel.completionistModeGateProgress(mode: mode.rawValue, step: 2)
            guard gate.done < gate.total else { return nil }
            return Self.needs(gate.total, mode.completionist.steps[1].name)
        }

        var final: String? {
            let needed = viewModel.harmonicBreaksNeeded(mode: mode.rawValue)
            let have = viewModel.harmonicBreakCount(mode: mode.rawValue)
            guard needed > 0, have < needed else { return nil }
            return Self.needs(needed, mode.lastStep.name)
        }

        func mastery(tier: Int) -> String? {
            guard viewModel.masteryKind(mode: mode.rawValue, tier: tier) == .mode,
                  !viewModel.isModeMasteryAvailable(mode: mode.rawValue, tier: tier) else { return nil }
            if tier == 1 {
                return Self.needs(viewModel.weaponCount(mode: mode.rawValue), mode.lastCompletionist.name)
            }
            let tiers = mode.masteryCamos
            return String(format: "ct.lock.needs_camo".localized(), [tiers.tier1, tiers.tier2, tiers.tier3][tier - 2].name)
        }
    }

    @MainActor
    static func stats(viewModel: TrackerViewModel, category: WeaponCategory, mode: AppMode) -> [StatSummaryCard.Stat] {
        let count = category.weapons.count
        let fraction: (Int) -> Double = { count > 0 ? Double($0) / Double(count) : 0 }
        let gold = viewModel.goldWeaponCount(in: category, mode: mode.rawValue)
        let locks = Locks(viewModel: viewModel, mode: mode)
        let final = mode.completionist.final
        let finalCount = viewModel.categoryFinalCount(category, mode: mode.rawValue)
        var stats: [StatSummaryCard.Stat] = [
            .init(value: "\(gold)/\(count)", label: mode.completionist.steps.first?.name ?? "ct.filter.all_camos".localized(), labelGradient: count > 0 && gold == count ? (mode.completionist.steps.first?.gradient ?? .gold) : nil, ringFraction: viewModel.weaponCategoryProgressFraction(category, mode: mode.rawValue), ringColor: .camoGold),
        ]
        for step in mode.completionist.steps.indices.dropFirst() {
            let camo = mode.completionist.steps[step]
            let has = viewModel.categoryCompletionistCount(category, mode: mode.rawValue, step: step)
            // Platinum opens when every weapon in the class has Gold
            let hint = step == 1 ? (has == 0 && gold < count ? Locks.needs(count, mode.completionist.steps[0].name) : nil)
                : (has == 0 ? locks.harmonic : nil)
            stats.append(.init(value: "\(has)/\(count)", label: camo.name, labelGradient: count > 0 && has == count ? camo.gradient : nil, ringFraction: fraction(has), ringColor: camo.color, ringGradient: camo.gradient, lockedHint: hint))
        }
        // The final camo's ring, when the track has one.
        if mode.hasFinalCamo {
            stats.append(.init(value: "\(finalCount)/\(count)", label: final.name, labelGradient: count > 0 && finalCount == count ? final.gradient : nil, ringFraction: fraction(finalCount), ringColor: final.color, ringGradient: final.gradient, lockedHint: finalCount == 0 ? locks.final : nil))
        }
        return stats
    }
}

// MARK: - Customise

/// The tab the app opens on, picked in Customise.
enum StartTab: String, CaseIterable, Identifiable {
    case weapons, mastery, dmz, stats
    static let key = "mw4_start_tab"
    var id: String { rawValue }

    /// The current game has this tab
    var isAvailable: Bool {
        switch self {
        case .dmz: return GameRegistry.current.hasHajin
        default: return true
        }
    }

    var titleKey: String {
        switch self {
        case .weapons: return "mw4.ui.section.weapons"
        case .mastery: return "mw4.ui.section.mastery"
        case .dmz: return "mw4.ui.hajin.title"
        case .stats: return "mw4.ui.tab.stats"
        }
    }
}

/// A section of a mode tab, in the order Customise lists them by default.
enum HomeSection: String, CaseIterable, Identifiable {
    case summary, live, pinned, suggested, weapons, objectives

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .summary: return "mw4.ui.section.summary"
        case .live: return "mw4.ui.section.live"
        case .pinned: return "mw4.ui.section.pinned"
        case .suggested: return "mw4.ui.section.suggested"
        case .weapons: return "mw4.ui.section.weapons"
        case .objectives: return "mw4.ui.section.objectives"
        }
    }

    var symbol: String {
        switch self {
        case .summary: return "chart.pie"
        case .live: return "clock.badge"
        case .pinned: return "pin"
        case .suggested: return "arrow.up.right.circle"
        case .weapons: return "square.grid.2x2"
        case .objectives: return "checklist"
        }
    }

    /// Weapons is what the tab is for, so it can move but not go.
    var canHide: Bool { self != .weapons }
}

/// The order and visibility of a mode tab's sections, stored as two
/// comma-separated strings so `@AppStorage` can hold them. The same layout
/// applies on every mode tab; a section a tab has nothing for (Objectives
/// outside DMZ, Pinned with nothing pinned) simply doesn't draw.
struct HomeLayout {
    static let orderKey = "mw4_home_order"
    static let hiddenKey = "mw4_home_hidden"

    let order: [HomeSection]
    let hidden: Set<HomeSection>

    init(order: String, hidden: String) {
        let saved = order.split(separator: ",").compactMap { HomeSection(rawValue: String($0)) }
        var seen = Set<HomeSection>()
        let unique = saved.filter { seen.insert($0).inserted }
        // Anything new since the order was saved goes in its default place.
        var full = unique
        for section in HomeSection.allCases where !full.contains(section) {
            let before = HomeSection.allCases.prefix { $0 != section }.last { full.contains($0) }
            let at = before.flatMap { full.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            full.insert(section, at: at)
        }
        self.order = full
        self.hidden = Set(hidden.split(separator: ",").compactMap { HomeSection(rawValue: String($0)) }.filter(\.canHide))
    }

    var visible: [HomeSection] { order.filter { !hidden.contains($0) } }

    static func encode(_ sections: [HomeSection]) -> String { sections.map(\.rawValue).joined(separator: ",") }
    static func encode(_ sections: Set<HomeSection>) -> String { encode(HomeSection.allCases.filter(sections.contains)) }
}

/// Show, hide and reorder a mode tab's sections.
struct CustomiseHomeSheet: View {
    @Binding var order: String
    @Binding var hidden: String
    let accent: Color
    /// The sections worth listing; the rest keep their saved place unseen.
    var offered: [HomeSection] = HomeSection.allCases
    @AppStorage(ChallengeRow.showLockedKey) private var showLockedChallenges = false
    @AppStorage(MilitarySummaryPlacement.specialsFirstKey) private var specialsFirst = false
    @AppStorage(CardOutline.key) private var cardOutline = CardOutline.prestige.rawValue
    @AppStorage(CloudSync.enabledKey) private var iCloudSync = true
    @AppStorage(AppLanguage.key) private var languageRaw = ""
    @AppStorage(StartTab.key) private var startTab = StartTab.weapons.rawValue
    @State private var importing = false
    @State private var importMessage: String?
    @EnvironmentObject private var viewModel: TrackerViewModel
    @AppStorage(AdConsent.key) private var adConsent = false
    @ObservedObject private var premium = Premium.shared
    @ObservedObject private var syncState = CloudSyncState.shared
    @State private var showsPremium = false
    @State private var showsIcons = false
    @State private var showsOverlay = false
    @State private var showsWhatsNew = false
    @State private var showsWidgetGuide = false
    /// How a restore went (see `Premium.Notice`).
    @State private var premiumNotice: Premium.Notice?
    @State private var showsManage = false
    @Environment(\.dismiss) private var dismiss

    /// `SS_APP_ICONS=1` (DEBUG): open full height for the screenshot.
    private static var fullHeight: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["SS_APP_ICONS"] == "1"
        #else
        false
        #endif
    }

    /// Reads the old app's export and merges it in, then says how it went.
    private func importFile(_ result: Result<URL, Error>) {
        let legacy = GameRegistry.current.legacyApp ?? ""
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let progress = try LegacyImport.read(try Data(contentsOf: url), into: viewModel)
            viewModel.applyImport(progress)
            Haptics.milestone()
            importMessage = String(format: "ct.import.done".localized(), progress.weapons.count)
        } catch LegacyImport.Failure.otherGame(let other) {
            importMessage = String(format: "ct.import.other_game".localized(), other.legacyApp ?? other.shortName, other.shortName)
        } catch {
            importMessage = String(format: "ct.import.failed".localized(), legacy)
        }
    }

    private func syncProblemText(_ problem: CloudSync.Status) -> String {
        switch problem {
        case .accountChanged: return "mw4.ui.icloud.account_changed".localized()
        case .needsUpdate: return "mw4.ui.icloud.needs_update".localized()
        default: return "mw4.ui.icloud.full".localized()
        }
    }

    private var layout: HomeLayout { HomeLayout(order: order, hidden: hidden) }
    private var rows: [HomeSection] { layout.order.filter(offered.contains) }

    var body: some View {
        NavigationStack {
            List {
                if locked {
                    Section {
                        Button { showsPremium = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 30, height: 30)
                                    .background(Circle().fill(accent))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("mw4.ui.premium.customise_title".localized()).font(.headline).foregroundStyle(Color.appInk)
                                    Text("mw4.ui.premium.customise_body".localized()).font(.caption).foregroundStyle(Color.appInkMuted)
                                }
                            }
                            // Past the third accessibility size "Customising"
                            // broke mid-word beside the symbol; whole words
                            // still wrap up to here
                            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                        }
                        .accessibilityIdentifier("customise.premiumCard")
                    }
                }
                Section {
                    // Inset from the row's edges: flush, the List clipped the
                    // chips' rounded borders at the corners.
                    PlayedModesPicker()
                        .padding(.vertical, 4)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                } header: {
                    Text("mw4.ui.modes".localized())
                } footer: {
                    Text("mw4.ui.modes.footer".localized())
                }

                Section {
                    Picker("mw4.ui.language".localized(), selection: $languageRaw) {
                        Text("mw4.ui.language.system".localized()).tag("")
                        ForEach(AppLanguage.supported, id: \.code) { language in
                            Text(verbatim: language.name).tag(language.code)
                        }
                    }
                    .tint(accent)
                    .accessibilityIdentifier("customise.language")
                    Picker("mw4.ui.start_tab".localized(), selection: $startTab) {
                        ForEach(StartTab.allCases.filter(\.isAvailable)) { tab in
                            Text(tab.titleKey.localized()).tag(tab.rawValue)
                        }
                    }
                    .tint(accent)
                    .accessibilityIdentifier("customise.startTab")
                }

                Section {
                    ForEach(rows) { section in
                        HStack(spacing: 12) {
                            Image(systemName: section.symbol)
                                .foregroundStyle(accent)
                                .frame(width: 24)
                            Toggle(section.titleKey.localized(), isOn: binding(for: section))
                                .tint(accent)
                                .disabled(!section.canHide || locked)
                        }
                        .moveDisabled(locked)
                        .accessibilityIdentifier("customise.\(section.rawValue)")
                    }
                    .onMove { from, to in
                        var sections = rows
                        sections.move(fromOffsets: from, toOffset: to)
                        // Unlisted sections go back where they were.
                        for (index, section) in layout.order.enumerated() where !offered.contains(section) {
                            sections.insert(section, at: min(index, sections.count))
                        }
                        order = HomeLayout.encode(sections)
                    }
                } header: {
                    premiumHeader(nil)
                } footer: {
                    Text("mw4.ui.customise.footer".localized())
                }

                Section {
                    Toggle("mw4.ui.quick_tick.title".localized(), isOn: Binding(
                        get: { viewModel.quickTick },
                        set: { viewModel.setQuickTick($0) }))
                        .tint(accent)
                        .accessibilityIdentifier("customise.quickTick")
                    Toggle("mw4.ui.specials_first.title".localized(), isOn: $specialsFirst)
                        .tint(accent)
                        .accessibilityIdentifier("customise.specialsFirst")
                } header: {
                    // Free: it's how you track, and onboarding asks it
                    Text("mw4.ui.tracking".localized())
                } footer: {
                    Text("mw4.ui.quick_tick.footer".localized() + " " + "mw4.ui.specials_first.footer".localized())
                }

                Section {
                    Toggle("mw4.ui.customise.locked_title".localized(), isOn: $showLockedChallenges)
                        .tint(accent)
                        .disabled(locked)
                        .accessibilityIdentifier("customise.showLocked")
                } header: {
                    premiumHeader(nil)
                } footer: {
                    Text("mw4.ui.customise.locked_footer".localized())
                }

                Section {
                    Picker("mw4.ui.card_outline.title".localized(), selection: $cardOutline) {
                        ForEach(CardOutline.allCases, id: \.rawValue) { option in
                            Text(option.titleKey.localized()).tag(option.rawValue)
                        }
                    }
                    .tint(accent)
                    .disabled(locked)
                    .accessibilityIdentifier("customise.cardOutline")
                } header: {
                    premiumHeader(nil)
                } footer: {
                    Text("mw4.ui.card_outline.footer".localized())
                }

                if let legacy = GameRegistry.current.legacyApp {
                    Section {
                        Button {
                            importing = true
                        } label: {
                            Label(String(format: "ct.import.button".localized(), legacy), systemImage: "square.and.arrow.down")
                                .foregroundStyle(accent)
                        }
                        .accessibilityIdentifier("customise.import")
                    } footer: {
                        Text(String(format: "ct.import.footer".localized(), legacy))
                    }
                }

                Section {
                    // Free players see it off: sync is a Premium feature
                    Toggle("mw4.ui.icloud.title".localized(), isOn: locked ? .constant(false) : $iCloudSync)
                        .tint(accent)
                        .disabled(locked)
                        .accessibilityIdentifier("customise.iCloudSync")
                        // Switched on: merge with iCloud before anything is written
                        .onChange(of: iCloudSync) { _ in CloudSync.syncAll() }
                    if !locked, iCloudSync, let problem = syncState.problem {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(syncProblemText(problem))
                                .font(.footnote)
                                .foregroundStyle(Color.appInkMuted)
                                .fixedSize(horizontal: false, vertical: true)
                            if problem == .accountChanged {
                                // Merging only once the player says so: this
                                // device's progress then joins that account's,
                                // nothing deleted
                                Button("mw4.ui.icloud.use_account".localized()) { viewModel.useCurrentICloudAccount() }
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(accent)
                                    .accessibilityIdentifier("customise.iCloudUseAccount")
                            }
                        }
                    }
                } header: {
                    premiumHeader(nil)
                } footer: {
                    Text("mw4.ui.icloud.footer".localized())
                }

                if AdConsent.applies && !premium.isPremium {
                    Section {
                        Toggle("ct.ads.consent.toggle".localized(), isOn: $adConsent)
                            .tint(accent)
                            .onChange(of: adConsent) { _ in AdConsent.apply() }
                            .accessibilityIdentifier("customise.adConsent")
                    } footer: {
                        Text("ct.ads.consent.footer".localized())
                    }
                }

                Section {
                    // A button, not a NavigationLink: the list is in edit mode
                    Button { showsIcons = true } label: {
                        HStack {
                            Label("mw4.ui.app_icon.title".localized(), systemImage: "app.badge.fill")
                            Spacer()
                            Image(AppIconChoice.current.previewName)
                                .resizable()
                                .frame(width: 28, height: 28)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                    .foregroundStyle(accent)
                    .accessibilityIdentifier("customise.appIcon")
                    if !WhatsNew.items.isEmpty {
                        Button { showsWhatsNew = true } label: {
                            Label("ct.whatsnew.title".localized(), systemImage: "sparkle")
                        }
                        .foregroundStyle(accent)
                        .accessibilityIdentifier("customise.whatsNew")
                    }
                    Button { showsOverlay = true } label: {
                        Label("ct.overlay.title".localized(), systemImage: "dot.radiowaves.left.and.right")
                    }
                    .foregroundStyle(accent)
                    .accessibilityIdentifier("customise.overlay")
                    LockScreenChallengesRows(accent: accent,
                                             steps: AppMode.start(UserDefaults.standard.string(forKey: AppMode.startKey) ?? "",
                                                                  played: UserDefaults.standard.string(forKey: AppMode.playedKey) ?? "")
                                                 .completionistCamos.map(\.name),
                                             hasMastery: viewModel.game.hasMastery != false)
                    // The home tab's widget card goes once it's opened or
                    // closed; the guide stays here
                    if #available(iOS 17, *) {
                        Button { showsWidgetGuide = true } label: {
                            Label("mw4.widget.tip.title".localized(), systemImage: "square.grid.2x2.fill")
                        }
                        .foregroundStyle(accent)
                        .accessibilityIdentifier("customise.widgets")
                    }
                    // Any time the player wants, unlike the automatic prompt
                    // (ReviewPrompt), which Apple caps at 3 a year
                    Link(destination: Self.writeReviewURL) {
                        Label("ct.rate.row".localized(), systemImage: "star.fill")
                    }
                    .foregroundStyle(accent)
                    .accessibilityIdentifier("customise.rate")
                }

                Section {
                    if premium.isPremium {
                        // The plan and the thanks, not the pitch; the sheet
                        // lists what it includes
                        Button { showsPremium = true } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundStyle(accent)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(PremiumPlan.line(for: premium.plan))
                                        .font(.headline)
                                        .foregroundStyle(Color.appInk)
                                    Text("ct.premium.thanks_short".localized())
                                        .font(.footnote)
                                        .foregroundStyle(Color.appInkMuted)
                                }
                            }
                        }
                        .accessibilityIdentifier("customise.premium")
                    } else {
                        Button { showsPremium = true } label: {
                            Label("mw4.ui.premium.title".localized(), systemImage: "sparkles")
                        }
                        .foregroundStyle(accent)
                        .accessibilityIdentifier("customise.premium")
                    }
                    premiumLinks
                } footer: {
                    if !premium.isPremium {
                        Text("mw4.ui.premium.subtitle".localized())
                    }
                }

                if !locked {
                    Section {
                        Button("mw4.ui.customise.reset".localized()) {
                            order = ""
                            hidden = ""
                        }
                        .foregroundStyle(accent)
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationDestination(isPresented: $showsIcons) { AppIconPicker(accent: accent) }
            .navigationDestination(isPresented: $showsOverlay) { StreamOverlayView(accent: accent).environmentObject(viewModel) }
            .sheet(isPresented: $showsWhatsNew) { WhatsNewSheet(accent: accent).environmentObject(viewModel) }
            .sheet(isPresented: $showsWidgetGuide) {
                WidgetGuideSheet(accent: accent).environmentObject(viewModel)
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .plainText, .data]) { result in
                importFile(result)
            }
            .alert(importMessage ?? "", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
                Button("mw4.ui.done".localized(), role: .cancel) {}
            }
            #if DEBUG
            // `SS_APP_ICONS=1` (with SS_CUSTOMISE=1) opens App icon too.
            .onAppear { if ProcessInfo.processInfo.environment["SS_APP_ICONS"] == "1" { showsIcons = true } }
            #endif
            .navigationTitle("mw4.ui.customise".localized())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("mw4.ui.done".localized()) { dismiss() }
                        .foregroundStyle(accent)
                }
            }
        }
        .presentationDetents(Self.fullHeight ? [.large] : [.medium, .large])
        .sheet(isPresented: $showsPremium) { PremiumView() }
        .premiumNotice($premiumNotice)
        .manageSubscriptionsSheet(isPresented: $showsManage)
    }

    /// Camo Track's App Store page, opened straight to writing a review.
    static let writeReviewURL = URL(string: "https://apps.apple.com/app/id6775247927?action=write-review")!

    /// Manage Subscription (the yearly plan only: Lifetime never renews)
    /// and Restore purchases as one row of small links, one under the
    /// other when a large text size can't fit them side by side.
    private var premiumLinks: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 24) {
                premiumLinkButtons
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 12) { premiumLinkButtons }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(accent)
        // Each its own target, not the row's
        .buttonStyle(.borderless)
    }

    @ViewBuilder private var premiumLinkButtons: some View {
        if premium.isSubscriber {
            Button("ct.premium.manage".localized()) { showsManage = true }
                .accessibilityIdentifier("customise.manageSubscription")
        }
        Button("mw4.ui.premium.restore".localized()) {
            Task { premiumNotice = await premium.restore() }
        }
        .accessibilityIdentifier("customise.restore")
    }

    /// Free players: the layout and look settings show, locked, and open
    /// Premium; modes, language and quick tick stay free.
    private var locked: Bool { !premium.isPremium }

    /// A section header with a Premium lock for free players; tapping it
    /// opens Premium.
    @ViewBuilder private func premiumHeader(_ title: String?) -> some View {
        if locked {
            Button { showsPremium = true } label: {
                HStack(spacing: 6) {
                    if let title { Text(title) }
                    Spacer(minLength: 0)
                    Label("mw4.ui.app_icon.premium".localized(), systemImage: "lock.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                }
            }
            .buttonStyle(.plain)
        } else if let title {
            Text(title)
        }
    }

    private func binding(for section: HomeSection) -> Binding<Bool> {
        Binding(
            get: { !layout.hidden.contains(section) },
            set: { shown in
                var set = layout.hidden
                if shown { set.remove(section) } else { set.insert(section) }
                hidden = HomeLayout.encode(set)
            }
        )
    }
}

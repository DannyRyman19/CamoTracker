import SwiftUI

/// The order and visibility of the Stats and Mastery tabs' sections
/// (Premium), one layout for every game: a section a game hasn't got
/// (Global Mastery in Black Ops, DMZ without DMZ) just isn't listed or
/// drawn. Sections are named by id ("overall", "mastery.dmz"); until the
/// player moves one, the tab's own default order stands.
struct TabLayout {
    enum Tab: String { case stats, mastery }

    /// A section the tab can show: its id, name and symbol.
    struct Item: Identifiable {
        let id: String
        let title: String
        let symbol: String
    }

    static func orderKey(_ tab: Tab) -> String { "ct_layout_\(tab.rawValue)_order" }
    static func hiddenKey(_ tab: Tab) -> String { "ct_layout_\(tab.rawValue)_hidden" }

    let order: [String]
    let hidden: Set<String>

    init(order: String, hidden: String) {
        self.order = order.split(separator: ",").map(String.init)
        self.hidden = Set(hidden.split(separator: ",").map(String.init))
    }

    /// `ids` (the tab's sections now, in its default order) in the saved
    /// order: one not placed yet goes after the section it follows by default.
    func arranged(_ ids: [String]) -> [String] {
        var full = order.filter(ids.contains)
        for (index, id) in ids.enumerated() where !full.contains(id) {
            let before = ids[..<index].last { full.contains($0) }
            let at = before.flatMap { full.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            full.insert(id, at: at)
        }
        return full
    }

    /// What draws, in order. Premium only: without it, the defaults.
    func visible(_ ids: [String], premium: Bool) -> [String] {
        guard premium else { return ids }
        return arranged(ids).filter { !hidden.contains($0) }
    }

    func shows(_ id: String, premium: Bool) -> Bool { !premium || !hidden.contains(id) }
}

/// Show, hide and reorder a tab's sections, as Customise does for the
/// Weapons tab. Free players see it locked, with a way into Premium.
struct TabLayoutSheet: View {
    let tab: TabLayout.Tab
    let items: [TabLayout.Item]
    let accent: Color
    @AppStorage private var order: String
    @AppStorage private var hidden: String
    @ObservedObject private var premium = Premium.shared
    @State private var showsPremium = false
    @Environment(\.dismiss) private var dismiss

    init(tab: TabLayout.Tab, items: [TabLayout.Item], accent: Color) {
        self.tab = tab
        self.items = items
        self.accent = accent
        _order = AppStorage(wrappedValue: "", TabLayout.orderKey(tab))
        _hidden = AppStorage(wrappedValue: "", TabLayout.hiddenKey(tab))
    }

    private var layout: TabLayout { TabLayout(order: order, hidden: hidden) }
    private var rows: [TabLayout.Item] {
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return layout.arranged(items.map(\.id)).compactMap { byId[$0] }
    }
    private var locked: Bool { !premium.isPremium }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(rows) { item in
                        HStack(spacing: 12) {
                            Image(systemName: item.symbol)
                                .foregroundStyle(accent)
                                .frame(width: 24)
                            Toggle(item.title, isOn: binding(for: item.id))
                                .tint(accent)
                                .disabled(locked)
                        }
                        .moveDisabled(locked)
                    }
                    .onMove { from, to in
                        var ids = rows.map(\.id)
                        ids.move(fromOffsets: from, toOffset: to)
                        // Sections this game hasn't got keep their saved place
                        for (index, id) in layout.order.enumerated() where !ids.contains(id) {
                            ids.insert(id, at: min(index, ids.count))
                        }
                        order = ids.joined(separator: ",")
                    }
                } header: {
                    if locked {
                        Button { showsPremium = true } label: {
                            HStack {
                                Spacer(minLength: 0)
                                Label("mw4.ui.app_icon.premium".localized(), systemImage: "lock.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(accent)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text("ct.layout.footer".localized())
                }
                if !order.isEmpty || !hidden.isEmpty {
                    Button("ct.layout.reset".localized()) {
                        order = ""
                        hidden = ""
                    }
                    .foregroundStyle(accent)
                    .disabled(locked)
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Color.appBackground.ignoresSafeArea())
            .navigationTitle("ct.layout.title".localized())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("mw4.ui.done".localized()) { dismiss() }
                        .foregroundStyle(accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .sheet(isPresented: $showsPremium) { PremiumView() }
    }

    private func binding(for id: String) -> Binding<Bool> {
        Binding(
            get: { !layout.hidden.contains(id) },
            set: { shown in
                var set = layout.hidden
                if shown { set.remove(id) } else { set.insert(id) }
                // Always something on the tab
                guard rows.contains(where: { !set.contains($0.id) }) else { return }
                hidden = set.sorted().joined(separator: ",")
            }
        )
    }
}

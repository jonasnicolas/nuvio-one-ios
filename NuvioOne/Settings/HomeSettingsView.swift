import SwiftUI

/// Settings > Home: the This Week switch and the Home catalogs list
/// (ui/screens/addon/CatalogOrderScreen.kt "Reorder Home Catalogs"): every
/// catalog Home can show from the enabled addons, in Home order, each with
/// a switch (toggleCatalogEnabled, "Disabled on Home"); Edit to drag rows
/// into a new order (enterMoveMode / confirmMove). Saved on the device and
/// synced to the account (HomeLayoutSettings, CloudSync). The source's
/// "Follow addons order" switch and collections are not ported: a reset
/// puts the rows back in addon order.
struct HomeSettingsView: View {
    @ObservedObject private var store = AddonStore.shared
    @ObservedObject private var layout = HomeLayoutSettings.shared
    @State private var confirmReset = false

    private var catalogs: [AddonCatalog] {
        layout.ordered(HomeLayoutSettings.eligibleCatalogs(from: store.enabledAddons))
    }

    var body: some View {
        let list = catalogs
        Form {
            Section {
                Toggle("This Week", isOn: Binding(
                    get: { layout.showThisWeek },
                    set: { layout.setShowThisWeek($0) }
                ))
            } header: {
                Text("Sections")
            } footer: {
                Text("A row of episodes from the series you follow (Library, Continue Watching, watched episodes) that aired in the last 7 days or air in the next 7.")
            }

            Section {
                if list.isEmpty {
                    Text("No home catalogs available yet.")
                        .foregroundStyle(NuvioTheme.textSecondary)
                }
                ForEach(list, id: \.key) { catalog in
                    Toggle(isOn: Binding(
                        get: { layout.isEnabled(catalog) },
                        set: { layout.setEnabled(catalog, $0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(HomeViewModel.title(for: catalog))
                                .foregroundStyle(layout.isEnabled(catalog) ? NuvioTheme.textPrimary : NuvioTheme.textSecondary)
                            Text(subtitle(for: catalog))
                                .font(.footnote)
                                .foregroundStyle(NuvioTheme.textSecondary)
                        }
                    }
                }
                .onMove { source, destination in
                    layout.move(list, from: source, to: destination)
                }
            } header: {
                Text("Home Catalogs")
            } footer: {
                Text("This controls catalog row order on Home. Tap Edit to drag rows; switch a catalog off to hide its row.")
            }

            if !list.isEmpty {
                Section {
                    Button("Reset order and show all", role: .destructive) { confirmReset = true }
                }
            }
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .navigationTitle("Home")
        .toolbar { EditButton() }
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task { await store.load() }
        .confirmationDialog("Put every catalog back in addon order and show them all on Home?",
                            isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { layout.reset() }
        }
    }

    /// Addon name, plus "Disabled on Home" while switched off.
    private func subtitle(for catalog: AddonCatalog) -> String {
        let addon = store.addon(withID: catalog.addonURL)?.displayName ?? catalog.addonURL
        return layout.isEnabled(catalog) ? addon : "\(addon) · Disabled on Home"
    }
}

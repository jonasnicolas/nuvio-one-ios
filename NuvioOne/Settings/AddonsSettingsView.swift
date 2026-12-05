import SwiftUI

/// Settings > Addons: installed addons in order (the order Home rows and
/// stream groups follow), each with an enable switch; add by manifest URL
/// (paste a configured Torrentio / MediaFusion URL, stremio:// accepted);
/// swipe to remove; drag to reorder; "Refresh Addons" (or pull down)
/// fetches every manifest again (AddonManagerScreen.kt addon_refresh_action).
struct AddonsSettingsView: View {
    @ObservedObject private var store = AddonStore.shared
    @State private var newURL = ""
    @State private var isAdding = false
    @State private var errorText: String?
    @State private var isRefreshing = false
    @State private var refreshFailures = 0

    var body: some View {
        Form {
            Section {
                ForEach(store.addons) { addon in
                    VStack(alignment: .leading, spacing: 2) {
                        Toggle(isOn: Binding(
                            get: { addon.enabled },
                            set: { store.setEnabled(addon, $0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(addon.displayName)
                                if let manifest = addon.manifest {
                                    Text("v\(manifest.version) · \(manifest.resources.map(\.name).joined(separator: ", "))")
                                        .font(.footnote)
                                        .foregroundStyle(NuvioTheme.textSecondary)
                                } else {
                                    Text("Couldn't load this addon")
                                        .font(.footnote)
                                        .foregroundStyle(NuvioTheme.error)
                                }
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    for index in offsets { store.remove(store.addons[index]) }
                }
                .onMove { store.move(from: $0, to: $1) }
            } header: {
                Text("Installed")
            } footer: {
                Text("Order here is the order of Home rows and stream groups. Swipe to remove.")
            }

            Section {
                Button {
                    Task { await refresh() }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Refresh Addons")
                            Text(refreshSubtitle)
                                .font(.footnote)
                                .foregroundStyle(refreshFailures > 0 ? NuvioTheme.error : NuvioTheme.textSecondary)
                        }
                        Spacer()
                        if isRefreshing {
                            ProgressView().tint(NuvioTheme.textSecondary)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .foregroundStyle(NuvioTheme.accent)
                        }
                    }
                }
                .disabled(isRefreshing)
            }

            Section {
                NavigationLink {
                    CommunityAddonsView()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Browse community addons")
                        Text("Popular public addons you can install with one tap")
                            .font(.footnote)
                            .foregroundStyle(NuvioTheme.textSecondary)
                    }
                }
            }

            Section {
                TextField("https://…/manifest.json", text: $newURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Button(isAdding ? "Adding…" : "Add addon") {
                    Task { await add() }
                }
                .disabled(isAdding || newURL.trimmingCharacters(in: .whitespaces).isEmpty)
                if let errorText {
                    Text(errorText).foregroundStyle(NuvioTheme.error)
                }
            } header: {
                Text("Add an addon")
            } footer: {
                Text("Paste the manifest URL from the addon's configure page, for example a Torrentio link set up with your TorBox key.")
            }
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .navigationTitle("Addons")
        .toolbar { EditButton() }
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task { await store.load() }
        .refreshable { await Task { await refresh() }.value }
    }

    /// addon_refresh_default_subtitle / addon_refresh_done_subtitle.
    private var refreshSubtitle: String {
        if isRefreshing { return "Refreshing…" }
        if refreshFailures == 1 { return "1 addon couldn't be reached; its saved copy is kept." }
        if refreshFailures > 1 { return "\(refreshFailures) addons couldn't be reached; their saved copies are kept." }
        if let last = store.lastRefresh, Date().timeIntervalSince(last) < 60 { return "Addons refreshed just now" }
        return "Pull latest addon changes (names, catalogs, streams)"
    }

    private func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        refreshFailures = await store.refresh()
        isRefreshing = false
    }

    private func add() async {
        isAdding = true
        errorText = nil
        do {
            try await store.add(urlString: newURL)
            newURL = ""
        } catch {
            errorText = error.localizedDescription
        }
        isAdding = false
    }
}

import SwiftUI

/// Settings > Addons: installed addons in order (the order Home rows and
/// stream groups follow), each with an enable switch; add by manifest URL
/// (paste a configured Torrentio / MediaFusion URL, stremio:// accepted);
/// swipe to remove; drag to reorder.
struct AddonsSettingsView: View {
    @ObservedObject private var store = AddonStore.shared
    @State private var newURL = ""
    @State private var isAdding = false
    @State private var errorText: String?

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

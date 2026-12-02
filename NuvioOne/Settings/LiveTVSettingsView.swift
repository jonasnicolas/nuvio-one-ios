import SwiftUI

/// Settings > Live TV: sources in order with enable switches, status and
/// account notes; "Add Xtream Codes Login" and "Add M3U Playlist" with the
/// source's fields (LiveTvSettingsContent.kt). Logins live in the Keychain.
struct LiveTVSettingsView: View {
    @ObservedObject private var store = LiveTVStore.shared

    var body: some View {
        Form {
            Section {
                if store.sources.isEmpty {
                    Text("No sources yet.").foregroundStyle(NuvioTheme.textSecondary)
                }
                ForEach(store.sources) { source in
                    Toggle(isOn: Binding(get: { source.enabled }, set: { store.setEnabled(source, $0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.name)
                            Text(source.kind == .xtream ? "Xtream Codes · \(source.url)" : "M3U playlist")
                                .font(.footnote)
                                .foregroundStyle(NuvioTheme.textSecondary)
                                .lineLimit(1)
                            if let error = store.errors[source.id] {
                                Text(error).font(.footnote).foregroundStyle(NuvioTheme.error)
                            } else if let note = store.accountNotes[source.id] {
                                Text(note).font(.footnote).foregroundStyle(NuvioTheme.textTertiary)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    for index in offsets { store.remove(store.sources[index]) }
                }
                .onMove { store.move(from: $0, to: $1) }
                Button(store.isLoading ? "Refreshing…" : "Refresh channels") {
                    Task { await store.refresh(force: true) }
                }
                .disabled(store.isLoading)
            } header: {
                Text("Sources")
            } footer: {
                Text("Channels refresh every 24 hours. Swipe to remove; Edit to reorder.")
            }

            Section {
                NavigationLink {
                    XtreamFormView()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Add Xtream Codes Login")
                        Text("Sign in with the server, username and password from your provider. Its TV guide comes with it.")
                            .font(.footnote).foregroundStyle(NuvioTheme.textSecondary)
                    }
                }
                NavigationLink {
                    M3UFormView()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Add M3U Playlist")
                        Text("A playlist link from your provider, with an optional guide link.")
                            .font(.footnote).foregroundStyle(NuvioTheme.textSecondary)
                    }
                }
            }
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .navigationTitle("Live TV")
        .toolbar { EditButton() }
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

private struct XtreamFormView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var guide = ""
    @State private var saving = false

    var body: some View {
        Form {
            Section {
                TextField("My provider", text: $name)
                TextField("host:port", text: $server)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Username", text: $username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Password", text: $password)
                TextField("http://…/epg.xml.gz (optional)", text: $guide)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            } footer: {
                Text("Name, server, username and password from your provider. The guide link is optional: the provider's own guide is used when it's empty.")
            }
            Button(saving ? "Adding…" : "Add") {
                saving = true
                Task {
                    await LiveTVStore.shared.addXtream(name: name, server: server, username: username,
                                                       password: password, guideURL: guide)
                    saving = false
                    dismiss()
                }
            }
            .disabled(saving || server.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .navigationTitle("Add Xtream Codes login")
    }
}

private struct M3UFormView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var guide = ""
    @State private var userAgent = ""
    @State private var saving = false

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                TextField("Playlist URL", text: $url)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Guide link (optional)", text: $guide)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("User agent (optional)", text: $userAgent)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Button(saving ? "Adding…" : "Add") {
                saving = true
                Task {
                    await LiveTVStore.shared.addM3U(name: name, url: url, guideURL: guide, userAgent: userAgent)
                    saving = false
                    dismiss()
                }
            }
            .disabled(saving || url.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .navigationTitle("Add M3U playlist")
    }
}

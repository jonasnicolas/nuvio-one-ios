import SwiftUI

/// Settings > Plugins (the source's PluginScreen, strings.xml): global
/// switch, group-by-repository, add a repository by URL or short code,
/// repositories with refresh / delete, providers with switches, toggle-all
/// and Test (TMDB 603, The Matrix). CloudStream repos are refused with an
/// explanation (their providers are Android code).
struct PluginsSettingsView: View {
    @ObservedObject private var store = PluginStore.shared
    /// The shared TMDB key (Settings > TMDB).
    @ObservedObject private var tmdb = TMDBSettings.shared
    @State private var input = ""
    @State private var working = false
    @State private var message: String?
    @State private var confirmDelete: PluginRepo?
    @State private var confirmEnable: PluginScraper?
    @State private var testing: String?
    @State private var testResults: [String: String] = [:]

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $store.enabled) { label("Enable plugin providers globally", "Use plugin providers during stream discovery") }
                Toggle(isOn: $store.groupByRepo) { label("Group plugin providers by repository", "In Streams, show one provider per repository instead of one per source") }
            }

            Section {
                TextField("URL or short code", text: $input)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                Button(working ? "Adding…" : "Add") { Task { await add() } }
                    .disabled(working || input.trimmingCharacters(in: .whitespaces).isEmpty)
                if let message { Text(message.localized).foregroundStyle(NuvioTheme.textSecondary) }
            } header: {
                Text("Add Repository")
            } footer: {
                Text("Nuvio plugin repositories (for example Yoru's, Michat88's, All-in-One).")
            }

            Section {
                if store.repos.isEmpty {
                    Text("No repositories added yet.\nAdd a repository to get started.").foregroundStyle(NuvioTheme.textSecondary)
                }
                ForEach(store.repos) { repo in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(repo.name)
                        Text("\(repo.scraperCount) providers · Updated: \(repo.lastUpdated.formatted(date: .abbreviated, time: .shortened))")
                            .font(.footnote).foregroundStyle(NuvioTheme.textSecondary)
                        HStack(spacing: 16) {
                            Button("Refresh") { Task { await refresh(repo) } }
                            Button("All on") { store.setAll(in: repo, true) }
                            Button("All off") { store.setAll(in: repo, false) }
                            Spacer()
                            Button("Delete", role: .destructive) { confirmDelete = repo }
                        }
                        .buttonStyle(.borderless)
                        .font(.footnote)
                    }
                }
            } header: {
                Text("Repositories (\(store.repos.count))")
            }

            Section {
                ForEach(store.scrapers) { scraper in
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(isOn: Binding(get: { scraper.enabled }, set: { on in
                            if on && PluginStore.isKnownUnsafe(scraper.id, scraper.name, scraper.filename) {
                                confirmEnable = scraper
                            } else {
                                store.setEnabled(scraper, on)
                            }
                        })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(scraper.name)
                                Text("Version \(scraper.version) · \(scraper.supportedTypes.joined(separator: ", "))")
                                    .font(.footnote).foregroundStyle(NuvioTheme.textSecondary)
                            }
                        }
                        HStack {
                            Button(testing == scraper.id ? "Testing…" : "Test") { Task { await test(scraper) } }
                                .buttonStyle(.borderless).font(.footnote)
                                .disabled(testing != nil)
                            if let result = testResults[scraper.id] {
                                Text(result).font(.footnote).foregroundStyle(NuvioTheme.textSecondary)
                            }
                        }
                    }
                }
            } header: {
                Text("Providers (\(store.scrapers.count))")
            }

            Section {
                SecureField("TMDB API key (optional)", text: $tmdb.apiKey)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                NavigationLink("TMDB settings") { TMDBSettingsView() }
            } footer: {
                Text("Most providers work without it: the TMDB id comes from the title's metadata. Some providers ask for a TMDB key; it's given to them as TMDB_API_KEY. This is the same key as in Settings > TMDB.")
            }
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .navigationTitle("Plugins")
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .alert("Delete repository?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Yes", role: .destructive) {
                if let repo = confirmDelete { store.remove(repo); message = "Repository removed" }
            }
            Button("No", role: .cancel) {}
        } message: {
            Text("Are you sure you want to delete it?")
        }
        .alert("Enable provider?", isPresented: Binding(get: { confirmEnable != nil }, set: { if !$0 { confirmEnable = nil } })) {
            Button("Enable") { if let scraper = confirmEnable { store.setEnabled(scraper, true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(confirmEnable?.name ?? "This provider") is known to cause crashes on some content. Enable anyway?")
        }
    }

    private func label(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.localized)
            Text(subtitle.localized).font(.footnote).foregroundStyle(NuvioTheme.textSecondary)
        }
    }

    private func add() async {
        working = true
        defer { working = false }
        do {
            let result = try await store.addRepository(input)
            message = "Added \(result.name) with \(result.count) providers"
            input = ""
        } catch {
            message = "Failed to add repository: \(error.localizedDescription)"
        }
    }

    private func refresh(_ repo: PluginRepo) async {
        do {
            try await store.refresh(repo)
            message = "Repository refreshed"
        } catch {
            message = "Failed to refresh: \(error.localizedDescription)"
        }
    }

    /// Test: TMDB 603 (The Matrix) as a movie, or S1E1 for series-only providers.
    private func test(_ scraper: PluginScraper) async {
        testing = scraper.id
        defer { testing = nil }
        let movie = scraper.supports("movie")
        var count = 0
        await PluginStore.shared.runSingle(scraper, tmdbId: movie ? "603" : "1399",
                                           type: movie ? "movie" : "series",
                                           season: movie ? nil : 1, episode: movie ? nil : 1) { found in
            count = found
        }
        testResults[scraper.id] = count > 0 ? "Found \(count) streams" : "No results found"
    }
}

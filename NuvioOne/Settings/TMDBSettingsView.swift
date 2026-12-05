import SwiftUI

/// Settings > TMDB (ui/screens/settings/TmdbSettingsScreen.kt,
/// TmdbSettingsViewModel.kt; strings tmdb_*): the user's own TMDB key
/// (the source builds one in; this port has none), "Enable TMDB
/// Enrichment", "Enable on Modern Home" (the Home hero), the metadata
/// language and the per-field groups. The field switches are greyed out
/// while enrichment is off, as in the source. Not ported: "Enrich Continue
/// Watching" and "Season Posters" (the season chips here have no posters).
struct TMDBSettingsView: View {
    @ObservedObject private var settings = TMDBSettings.shared
    @State private var checking = false
    @State private var checkResult: String?

    var body: some View {
        Form {
            Section {
                SecureField("API key or read access token", text: $settings.apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: settings.apiKey) { checkResult = nil }
                HStack {
                    Button(checking ? "Checking…" : "Check key") { Task { await check() } }
                        .disabled(checking || !settings.hasKey)
                    if let checkResult {
                        Text(checkResult)
                            .font(.footnote)
                            .foregroundStyle(NuvioTheme.textSecondary)
                    }
                }
            } header: {
                Text("TMDB key")
            } footer: {
                Text("Enrichment uses your own free TMDB key: on themoviedb.org open Settings > API, then paste the API Key or the API Read Access Token. Plugins use the same key.")
            }

            Section {
                Toggle(isOn: $settings.enabled) {
                    row("Enable TMDB Enrichment", "Use TMDB as a metadata source to enhance addon data")
                }
                Toggle(isOn: $settings.modernHomeEnabled) {
                    row("Enable on Modern Home", "Also apply TMDB enrichment to the Home hero")
                }
                .disabled(!settings.enabled)
                Picker(selection: $settings.language) {
                    ForEach(languages) { language in
                        Text(language.name).tag(language.code)
                    }
                } label: {
                    row("Language", "TMDB metadata language for title, logo, and enabled fields")
                }
                .pickerStyle(.navigationLink)
                .disabled(!settings.enabled)
            } footer: {
                if settings.enabled && !settings.hasKey {
                    Text("Add a TMDB key above; enrichment stays off without one.")
                }
            }

            Section {
                Toggle(isOn: $settings.useArtwork) { row("Artwork", "Logo and backdrop images from TMDB") }
                Toggle(isOn: $settings.useBasicInfo) { row("Basic Info", "Description, genres, and rating from TMDB") }
                Toggle(isOn: $settings.useDetails) { row("Details", "Runtime, status, country, and language from TMDB") }
                Toggle(isOn: $settings.useCredits) { row("Credits", "Cast with photos, director, and writer from TMDB") }
                Toggle(isOn: $settings.useProductions) { row("Productions", "Production companies from TMDB") }
                Toggle(isOn: $settings.useNetworks) { row("Networks", "Networks with logos from TMDB") }
                Toggle(isOn: $settings.useEpisodes) { row("Episodes", "Episode titles, overviews, thumbnails, and runtime from TMDB") }
                Toggle(isOn: $settings.useTrailers) { row("Trailers", "Trailer candidates from TMDB videos for the detail trailer section") }
                Toggle(isOn: $settings.useMoreLikeThis) { row("More Like This", "TMDB recommendations on the details screen") }
                Toggle(isOn: $settings.useCollections) { row("Collections", "TMDB movie collections in release order") }
            } header: {
                Text("Fields")
            } footer: {
                Text("Choose which metadata fields should come from TMDB")
            }
            .disabled(!settings.enabled)
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .navigationTitle("TMDB Enrichment")
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    /// The source's list, plus the saved code if it isn't in it.
    private var languages: [TMDBLanguage] {
        let all = TMDBLanguage.all
        if all.contains(where: { $0.code == settings.language }) { return all }
        return [TMDBLanguage(code: settings.language, name: settings.language.uppercased())] + all
    }

    private func row(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.localized)
            Text(subtitle.localized)
                .font(.footnote)
                .foregroundStyle(NuvioTheme.textSecondary)
        }
    }

    private func check() async {
        checking = true
        defer { checking = false }
        switch await TMDBClient.check(key: settings.apiKey) {
        case .valid: checkResult = "Key works"
        case .rejected: checkResult = "TMDB didn't accept this key"
        case .unreachable: checkResult = "Couldn't reach TMDB"
        }
    }
}

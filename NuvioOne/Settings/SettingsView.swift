import SwiftUI

/// Settings, restyled with the app theme: Background canvas, Surface rows.
struct SettingsView: View {
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var settings: SettingsStore
    /// Redraws this screen (tint, backgrounds) when the theme changes.
    @ObservedObject private var themeStore = ThemeStore.shared
    @State private var showSignIn = false

    /// The real bundle version + build number, so a tester can always
    /// say exactly which build is installed.
    static var versionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Account") {
                    switch auth.state {
                    case .signedIn(let email):
                        LabeledContent("Signed in as", value: email)
                        Button("Sign Out", role: .destructive) {
                            auth.signOut()
                        }
                    case .signedOut, .loading:
                        Text("Not signed in")
                            .foregroundStyle(NuvioTheme.textSecondary)
                        Button("Sign in or create account") { showSignIn = true }
                            .disabled(!NuvioConfig.isConfigured)
                    }
                    LabeledContent("Profile", value: settings.profileName)
                }

                Section("Sections") {
                    NavigationLink("Appearance") { AppearanceSettingsView() }
                    // iOS keeps the per-app language in the system Settings app.
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack {
                            Text("Language").foregroundStyle(NuvioTheme.textPrimary)
                            Spacer()
                            Text(Locale.current.localizedString(forLanguageCode: Locale.current.language.languageCode?.identifier ?? "en") ?? "")
                                .foregroundStyle(NuvioTheme.textSecondary)
                            Image(systemName: "arrow.up.forward.app")
                                .foregroundStyle(NuvioTheme.textSecondary)
                        }
                    }
                    NavigationLink("Home") { HomeSettingsView() }
                    NavigationLink("Player") { PlayerSettingsView() }
                    NavigationLink("Addons") { AddonsSettingsView() }
                    NavigationLink("TMDB") { TMDBSettingsView() }
                    NavigationLink("TorBox") { TorBoxSettingsView() }
                    NavigationLink("Trakt") { TraktSettingsView() }
                    NavigationLink("Plugins") { PluginsSettingsView() }
                    NavigationLink("Live TV") { LiveTVSettingsView() }
                    NavigationLink("Sports") { SportsSettingsView() }
                    NavigationLink("OneTube") { OneTubeSettingsView() }
                }

                Section {
                    Toggle("Include sensitive info in exports", isOn: $settings.includeSensitiveInfo)
                } footer: {
                    Text("Off by default. When off, exports never contain API keys, debrid keys, addons, or Live TV credentials.")
                }

                Section("About") {
                    LabeledContent("Version", value: Self.versionText)
                    LabeledContent("Backend configured", value: NuvioConfig.isConfigured ? "Yes" : "No")
                    // GPL-3.0 attribution to the upstream project (kept
                    // regardless of the Homeyo branding).
                    Link(destination: URL(string: "https://github.com/zoga2o3-ops/Nuvio-One")!) {
                        LabeledContent("Based on", value: "Nuvio One (GPL-3.0)")
                    }
                    NavigationLink("Licenses & Attribution") { LicensesView() }
                    NavigationLink("Developer options") { DeveloperOptionsView() }
                }
            }
            .foregroundStyle(NuvioTheme.textPrimary)
            .scrollContentBackground(.hidden)
            .background(NuvioTheme.background)
            .tint(NuvioTheme.accent)
            .navigationTitle("Settings")
            .sheet(isPresented: $showSignIn) {
                SignInView(onSkip: { showSignIn = false })
                    .environmentObject(auth)
                    .onChange(of: auth.state) { _, state in
                        if case .signedIn = state { showSignIn = false }
                    }
            }
            .toolbarBackground(NuvioTheme.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }
}

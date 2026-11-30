import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var settings: SettingsStore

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
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Profile", value: settings.profileName)
                }

                Section {
                    Toggle("Include sensitive info in exports", isOn: $settings.includeSensitiveInfo)
                } footer: {
                    Text("Off by default. When off, exports never contain API keys, debrid keys, addons, or Live TV credentials.")
                }

                Section("About") {
                    LabeledContent("Version", value: "0.1.0 (P0 scaffold)")
                    LabeledContent("Backend configured", value: NuvioConfig.isConfigured ? "Yes" : "No")
                }
            }
            .navigationTitle("Settings")
        }
    }
}

import SwiftUI
import UIKit

/// Settings > About > Developer options. Ports what applies on iOS from
/// the source's Debug screen (ui/screens/settings/DebugSettingsScreen.kt,
/// DebugSettingsViewModel.kt; strings debug_*) and its debug report
/// (AboutScreen.kt "Send debug report", DebugReportDialog.kt,
/// core/diagnostics/DebugReport.kt): the report (shown and shared here,
/// since there is no upload endpoint), a network log switch (the iOS analog
/// of "Enable BUFFER Logs"), and cache tools. The source only shows Debug
/// in debug builds and has no unlock gesture, so this is a plain entry.
/// Not ported: the source's member tier, account tab, sync code and
/// Compose highlighter flags, fake library generation and manual sign-in
/// (Android or Nuvio-account specific).
struct DeveloperOptionsView: View {
    @AppStorage(DebugLog.networkLoggingKey) private var networkLogging = false
    @State private var status: String?
    @State private var working = false
    @State private var sizes: [DeveloperCaches.SizeEntry] = []
    @State private var logCount = 0
    @State private var introDBStatus = IntroDBDiagnostics.shared.lastOutcome

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    DebugReportView()
                } label: {
                    row("Debug report", "App, device, addon and network details to share with the developer")
                }
            } footer: {
                Text("Sign-in tokens, addon links, emails and IP addresses are removed from the report.")
            }

            Section {
                Toggle(isOn: $networkLogging) {
                    row("Network logging", "Record the host, status and time of addon and TMDB requests (disabled by default)")
                }
                LabeledContent("Logged requests", value: "\(logCount)")
                Button("Clear network log") {
                    DebugLog.shared.clear()
                    refreshInfo()
                }
                .disabled(logCount == 0)
            } header: {
                Text("Logging")
            } footer: {
                Text("The log stays in memory (last 300 requests) and is included in the debug report.")
            }

            Section {
                cacheButton("Clear addon manifest cache", "Fetches every addon's manifest again") {
                    let failed = await AddonStore.shared.clearManifestCache()
                    return failed == 0 ? "Addon manifests reloaded" : "Reloaded; \(failed) addon(s) could not be reached"
                }
                cacheButton("Clear TMDB cache", sizeText("tmdb")) {
                    await TMDBCache.shared.clear()
                    return "TMDB cache cleared"
                }
                cacheButton("Clear image cache", sizeText("urlCache")) {
                    DeveloperCaches.clearImages()
                    return "Image cache cleared"
                }
                cacheButton("Clear Live TV caches", sizeText("liveTV")) {
                    DeveloperCaches.clearLiveTV()
                    return "Live TV channel and guide caches cleared; they reload on the next refresh"
                }
                cacheButton("Re-download plugin code", sizeText("pluginCode")) {
                    let failed = await PluginStore.shared.redownloadAllCode()
                    return failed == 0 ? "Plugin code downloaded again" : "Done; \(failed) repository(s) could not be reached"
                }
            } header: {
                Text("Caches")
            } footer: {
                if let status {
                    Text(status)
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Last IntroDB lookup")
                    Text(introDBStatus)
                        .font(.footnote.monospaced())
                        .foregroundStyle(NuvioTheme.textSecondary)
                        .textSelection(.enabled)
                }
            } header: {
                Text("Skip Intro")
            } footer: {
                Text("Each IntroDB address tried for the last title played, with its HTTP status and how many segments came back.")
            }

            Section("Info") {
                LabeledContent("Version", value: SettingsView.versionText)
                LabeledContent("Bundle", value: Bundle.main.bundleIdentifier ?? "unknown")
                LabeledContent("System", value: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                LabeledContent("Device", value: UIDevice.current.model)
                #if DEBUG
                LabeledContent("Build type", value: "Debug")
                #else
                LabeledContent("Build type", value: "Release")
                #endif
            }
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .disabled(working)
        .navigationTitle("Developer options")
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .onAppear { refreshInfo() }
    }

    private func refreshInfo() {
        sizes = DeveloperCaches.sizes()
        logCount = DebugLog.shared.snapshot().count
        introDBStatus = IntroDBDiagnostics.shared.lastOutcome
    }

    private func sizeText(_ name: String) -> String {
        guard let entry = sizes.first(where: { $0.name == name }) else { return "" }
        return "Using \(entry.size)"
    }

    private func cacheButton(_ title: String, _ subtitle: String, action: @escaping () async -> String) -> some View {
        Button {
            working = true
            status = nil
            Task {
                let message = await action()
                status = message
                working = false
                refreshInfo()
            }
        } label: {
            row(title, subtitle)
        }
    }

    private func row(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.localized)
            if !subtitle.isEmpty {
                Text(subtitle.localized)
                    .font(.footnote)
                    .foregroundStyle(NuvioTheme.textSecondary)
            }
        }
    }
}

/// The redacted debug report with Share and Copy (DebugReportDialog.kt;
/// strings debug_report_*).
struct DebugReportView: View {
    @EnvironmentObject private var auth: AuthService
    @State private var reportId = ""
    @State private var text = ""
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NuvioSpacing.md) {
                Text("The report includes your app version, device model, addon names, Live TV and plugin counts, and the network log. Sign-in tokens, addon links and personal information are removed.")
                    .font(.footnote)
                    .foregroundStyle(NuvioTheme.textSecondary)
                if !reportId.isEmpty {
                    Text("Report ID: \(reportId)")
                        .font(.headline)
                        .foregroundStyle(NuvioTheme.textPrimary)
                }
                Text(text.localized)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(NuvioTheme.textSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(NuvioSpacing.xl)
        }
        .background(NuvioTheme.background)
        .navigationTitle("Debug report")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(copied ? "Copied" : "Copy") {
                    UIPasteboard.general.string = text
                    copied = true
                }
                .disabled(text.isEmpty)
                ShareLink(item: text, subject: Text("Homeyo debug report \(reportId)")) {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(text.isEmpty)
            }
        }
        .tint(NuvioTheme.accent)
        .onAppear { build() }
    }

    private func build() {
        let account: String
        switch auth.state {
        case .signedIn: account = "signed in"
        case .signedOut: account = "signed out"
        case .loading: account = "loading"
        }
        let report = DebugReportBuilder.build(accountState: account)
        reportId = report.id
        text = report.text
        copied = false
    }
}

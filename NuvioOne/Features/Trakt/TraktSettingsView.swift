import SwiftUI

/// Settings > Trakt (the source's TrackingSettingsScreen.kt Trakt card +
/// TraktViewModel.kt): Connect (PKCE sign-in), the connected username,
/// sync options, Sync now / Import / Send, Watchlist and Collection, and
/// Disconnect. Errors read "Trakt said: ..." so a photo shows the cause.
struct TraktSettingsView: View {
    @ObservedObject private var auth = TraktAuth.shared
    @ObservedObject private var sync = TraktSync.shared
    @AppStorage("trakt.scrobble") private var scrobble = true
    @AppStorage("trakt.pushMarks") private var pushMarks = true
    @State private var disconnecting = false
    @State private var confirmDisconnect = false

    var body: some View {
        Form {
            if auth.isConnected {
                connectedSections
            } else {
                Section {
                    Button {
                        auth.signIn()
                    } label: {
                        HStack(spacing: NuvioSpacing.sm) {
                            if auth.isSigningIn { ProgressView() }
                            Text(auth.isSigningIn ? "Connecting…" : "Connect Trakt")
                        }
                    }
                    .disabled(auth.isSigningIn)
                } header: {
                    Text("Account")
                } footer: {
                    Text("Sign in on trakt.tv and allow Homeyo. Your watched history, scrobbles, watchlist and collection then sync with Trakt.")
                }
            }

            if let error = auth.lastError {
                Section {
                    Text(error)
                        .foregroundStyle(NuvioTheme.error)
                        .textSelection(.enabled)
                }
            }
            if let error = sync.lastError {
                Section {
                    Text(error)
                        .foregroundStyle(NuvioTheme.error)
                        .textSelection(.enabled)
                    Button("Dismiss") { sync.lastError = nil }
                }
            }
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .navigationTitle("Trakt")
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task {
            if auth.isConnected { await auth.refreshProfile() }
        }
        .confirmationDialog("Disconnect Trakt?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                Task { await disconnect() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Homeyo stops syncing with Trakt. Your watched marks on this device stay.")
        }
    }

    @ViewBuilder
    private var connectedSections: some View {
        Section("Account") {
            LabeledContent("Connected as", value: auth.username ?? "…")
        }

        Section {
            Toggle("Scrobble while watching", isOn: $scrobble)
            Toggle("Send watched marks to Trakt", isOn: $pushMarks)
        } header: {
            Text("Sync options")
        } footer: {
            Text("Scrobbling shows what you're watching on trakt.tv and adds it to your history at 80% or more. Marks you make in Homeyo (and unmarks) go to Trakt right away.")
        }

        Section {
            Button {
                Task { await sync.syncNow() }
            } label: {
                HStack(spacing: NuvioSpacing.sm) {
                    if sync.isSyncing { ProgressView() }
                    Text("Sync now")
                }
            }
            .disabled(sync.isSyncing)
            Button("Import watch history from Trakt") { Task { await sync.importOnly() } }
                .disabled(sync.isSyncing)
            Button("Send watch history to Trakt") { Task { await sync.pushOnly() } }
                .disabled(sync.isSyncing)
            if let status = sync.status {
                Text(status)
                    .foregroundStyle(NuvioTheme.textSecondary)
            }
            if let last = sync.lastSyncedAt {
                LabeledContent("Last sync", value: last.formatted(date: .abbreviated, time: .shortened))
            }
        } header: {
            Text("Watch history")
        } footer: {
            Text("Sync imports Trakt's watched movies and episodes (nothing on this device is removed), then sends the ones Trakt doesn't have.")
        }

        Section("Lists") {
            NavigationLink("Watchlist") { TraktListView(initialKind: .watchlist) }
            NavigationLink("Collection") { TraktListView(initialKind: .collection) }
        }

        Section {
            Button(role: .destructive) {
                confirmDisconnect = true
            } label: {
                HStack(spacing: NuvioSpacing.sm) {
                    if disconnecting { ProgressView() }
                    Text("Disconnect Trakt")
                }
            }
            .disabled(disconnecting)
        }
    }

    private func disconnect() async {
        disconnecting = true
        await auth.disconnect()
        disconnecting = false
    }
}

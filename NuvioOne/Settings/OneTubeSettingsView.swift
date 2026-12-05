import SwiftUI

/// Settings > OneTube, with the source's titles, subtitles and defaults
/// (ui/screens/settings/YouTubeSettingsContent.kt). Covers the settings the
/// iOS player implements today: subtitles, autoplay, default quality and
/// SponsorBlock, and the YouTube account (youtube.com/activate). Ask-before-
/// skipping, DeArrow, feed filters and region are follow-up work.
struct OneTubeSettingsView: View {
    @State private var autoSubtitles = YouTubeSettings.autoSubtitles
    @State private var autoplay = YouTubeSettings.autoplayNext
    @State private var quality = YouTubeSettings.preferredHeight
    @State private var sponsorOn = YouTubeSettings.sponsorBlockEnabled
    @State private var sponsorNotice = YouTubeSettings.sponsorBlockNotice
    @State private var categories = Set(YouTubeSettings.sponsorCategories)
    @State private var signedIn = YouTubeAuth.shared.isSignedIn
    @State private var accountName = YouTubeAuth.shared.accountName
    @State private var deviceCode: YouTubeAuth.DeviceCode?
    @State private var signInTask: Task<Void, Never>?
    @State private var accountMessage: String?
    @State private var starting = false

    var body: some View {
        Form {
            accountSection

            Section("Playback") {
                toggle("Automatically select subtitles",
                       "Start OneTube videos with your preferred subtitles when available",
                       isOn: $autoSubtitles)
                    .onChange(of: autoSubtitles) { _, value in YouTubeSettings.set("auto_subtitles", value) }
                toggle("Autoplay next video",
                       "When a video ends, play a related video, or the next one in the list",
                       isOn: $autoplay)
                    .onChange(of: autoplay) { _, value in YouTubeSettings.set("autoplay_next", value) }
                Picker(selection: $quality) {
                    ForEach(YouTubeSettings.heightChoices, id: \.self) { height in
                        Text(YouTubeSettings.heightLabel(height)).tag(height)
                    }
                } label: {
                    rowLabel("Default quality", "The video size to start at. You can still change it in the player.")
                }
                .onChange(of: quality) { _, value in YouTubeSettings.preferredHeight = value }
            }

            Section {
                toggle("Skip marked segments", "Jumps past them and shows what was skipped", isOn: $sponsorOn)
                    .onChange(of: sponsorOn) { _, value in YouTubeSettings.set("sponsorblock_enabled", value) }
                if sponsorOn {
                    toggle("Show a notice when skipping", "A short message such as \"Skipped: Sponsor\"",
                           isOn: $sponsorNotice)
                        .onChange(of: sponsorNotice) { _, value in YouTubeSettings.set("sponsorblock_notice", value) }
                    ForEach(YouTubeSettings.sponsorCategoryLabels, id: \.self) { category in
                        Toggle(category.label, isOn: Binding(
                            get: { categories.contains(category.key) },
                            set: { on in
                                if on { categories.insert(category.key) } else { categories.remove(category.key) }
                                // Keep the source's category order when saving.
                                YouTubeSettings.setSponsorCategories(
                                    YouTubeSettings.sponsorCategoryLabels.map { $0.key }.filter { categories.contains($0) })
                            }
                        ))
                    }
                }
            } header: {
                Text("SponsorBlock")
            } footer: {
                Text("Skips parts of videos that viewers have marked, such as sponsor reads")
            }
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .navigationTitle("OneTube")
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .onDisappear { signInTask?.cancel() }
    }

    // MARK: - Account (youtube.com/activate)

    private var accountSection: some View {
        Section {
            if signedIn {
                rowLabel("Signed in", accountName ?? "Your OneTube account is connected")
                Button(role: .destructive) {
                    Task {
                        await YouTubeAuth.shared.signOut()
                        signedIn = false
                        accountName = nil
                    }
                } label: {
                    rowLabel("Sign out", "Removes the account from this device")
                }
            } else if let deviceCode {
                VStack(spacing: NuvioSpacing.md) {
                    Text("Go to \(deviceCode.verificationURL.replacingOccurrences(of: "https://", with: "")) on your phone or computer and enter this code:")
                        .multilineTextAlignment(.center)
                    Text(deviceCode.userCode)
                        .font(.system(size: 34, weight: .bold, design: .monospaced))
                        .textSelection(.enabled)
                    if let link = URL(string: deviceCode.verificationURL) {
                        Link("Open \(link.host ?? "youtube.com")/activate", destination: link)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, NuvioSpacing.sm)
                Button {
                    signInTask?.cancel()
                    self.deviceCode = nil
                } label: {
                    rowLabel("Cancel", "Waiting for you to approve on your other device")
                }
            } else {
                Button {
                    Task { await startSignIn() }
                } label: {
                    rowLabel(starting ? "Getting a code…" : "Sign in", "Get a code to enter at youtube.com/activate")
                }
                .disabled(starting)
            }
            if let accountMessage {
                Text(accountMessage).foregroundStyle(NuvioTheme.error)
            }
        } header: {
            Text("Account")
        } footer: {
            if !signedIn {
                Text("Sign in to see your subscriptions and watch history in the OneTube section")
            }
        }
    }

    private func startSignIn() async {
        starting = true
        accountMessage = nil
        defer { starting = false }
        guard let code = await YouTubeAuth.shared.startSignIn() else {
            accountMessage = "Couldn't get a sign-in code from YouTube. Try again in a moment."
            return
        }
        deviceCode = code
        signInTask?.cancel()
        signInTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(code.interval) * 1_000_000_000)
                guard !Task.isCancelled else { return }
                switch await YouTubeAuth.shared.poll(code) {
                case .pending:
                    continue
                case .signedIn:
                    deviceCode = nil
                    signedIn = true
                    accountName = YouTubeAuth.shared.accountName
                    return
                case .failed(let reason):
                    deviceCode = nil
                    accountMessage = reason
                    return
                }
            }
        }
    }

    private func toggle(_ title: String, _ subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { rowLabel(title, subtitle) }
    }

    private func rowLabel(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.localized)
            Text(subtitle.localized)
                .font(.footnote)
                .foregroundStyle(NuvioTheme.textSecondary)
        }
    }
}

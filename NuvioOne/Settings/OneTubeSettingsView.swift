import SwiftUI

/// Settings > OneTube, with the source's titles, subtitles and defaults
/// (ui/screens/settings/YouTubeSettingsContent.kt). Covers the settings the
/// iOS player implements today: subtitles, autoplay, default quality and
/// SponsorBlock. Ask-before-skipping, DeArrow, feed filters, region and the
/// YouTube account sign-in are follow-up work.
struct OneTubeSettingsView: View {
    @State private var autoSubtitles = YouTubeSettings.autoSubtitles
    @State private var autoplay = YouTubeSettings.autoplayNext
    @State private var quality = YouTubeSettings.preferredHeight
    @State private var sponsorOn = YouTubeSettings.sponsorBlockEnabled
    @State private var sponsorNotice = YouTubeSettings.sponsorBlockNotice
    @State private var categories = Set(YouTubeSettings.sponsorCategories)

    var body: some View {
        Form {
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
    }

    private func toggle(_ title: String, _ subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { rowLabel(title, subtitle) }
    }

    private func rowLabel(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(subtitle)
                .font(.footnote)
                .foregroundStyle(NuvioTheme.textSecondary)
        }
    }
}

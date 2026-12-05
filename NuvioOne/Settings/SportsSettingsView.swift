import SwiftUI

/// Settings > Sports (ui/screens/settings/SportsSettingsContent.kt), with
/// the source's titles and subtitles for the settings the iOS port has:
/// Watching (Hide Scores, Score Delay) and Reminders (Remind Me About My
/// Teams, How Early). Reminders arrive as iPad notifications.
struct SportsSettingsView: View {
    @ObservedObject private var settings = SportsSettings.shared

    var body: some View {
        Form {
            Section("Watching") {
                Toggle(isOn: $settings.hideScores) {
                    rowLabel("Hide Scores",
                             "For when you're watching on catch-up or later. Games show who's playing and when, but not the score")
                }
                if !settings.hideScores {
                    Picker(selection: $settings.scoreDelaySeconds) {
                        ForEach(SportsScoreDelay.choices, id: \.self) { seconds in
                            Text(SportsScoreDelay.label(seconds)).tag(seconds)
                        }
                    } label: {
                        rowLabel("Score Delay",
                                 "IPTV runs behind the live game. Scores, game clocks and results wait this long so they don't show before you see it")
                    }
                }
            }

            Section {
                Toggle(isOn: $settings.remindMyTeams) {
                    rowLabel("Remind Me About My Teams",
                             "A notification before your teams play. Games you set a reminder on are always reminded")
                }
                Picker(selection: $settings.remindMinutes) {
                    ForEach(SportsSettings.remindChoices, id: \.self) { minutes in
                        Text(SportsSettings.remindLabel(minutes)).tag(minutes)
                    }
                } label: {
                    rowLabel("How Early", "When the reminder comes up")
                }
            } header: {
                Text("Reminders")
            } footer: {
                Text("Tap a game's bell to be reminded before it starts. Reminders come as notifications, even when Homeyo is closed; tapping one opens the game in Sports.")
            }
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .navigationTitle("Sports")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func rowLabel(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.localized)
            Text(subtitle.localized).font(.footnote).foregroundStyle(NuvioTheme.textSecondary)
        }
    }
}

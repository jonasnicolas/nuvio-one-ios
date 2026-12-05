import Combine
import Foundation

/// The Sports settings the iOS port implements (SportsModels.kt
/// SportsSettings; Settings > Sports in SportsSettingsContent.kt): Hide
/// Scores, Score Delay, Remind Me About My Teams and How Early. Stored in
/// UserDefaults with the source's defaults (scores shown, a 30 s delay,
/// team reminders on, 15 minutes before).
@MainActor
final class SportsSettings: ObservableObject {
    static let shared = SportsSettings()

    /// REMIND_TIMES (SportsSettingsContent.kt), in minutes.
    static let remindChoices = [0, 5, 10, 15, 30, 60]

    /// remindLabel (SportsSettingsContent.kt).
    static func remindLabel(_ minutes: Int) -> String {
        minutes <= 0 ? "When it starts" : "\(minutes) minutes before"
    }

    private enum Key {
        static let hideScores = "sports.settings.hide_scores"
        static let scoreDelay = "sports.settings.score_delay_seconds"
        static let remindMyTeams = "sports.settings.remind_my_teams"
        static let remindMinutes = "sports.settings.remind_minutes"
    }

    /// For catch-up viewing: games show who plays and when, never the score.
    @Published var hideScores: Bool {
        didSet { UserDefaults.standard.set(hideScores, forKey: Key.hideScores) }
    }

    /// Score Delay in seconds (0 = off); see SportsScoreDelay.
    @Published var scoreDelaySeconds: Int {
        didSet {
            UserDefaults.standard.set(scoreDelaySeconds, forKey: Key.scoreDelay)
            SportsStore.shared.reapplyScoreDelay()
        }
    }

    /// A reminder before every game of a team or league you follow.
    @Published var remindMyTeams: Bool {
        didSet {
            UserDefaults.standard.set(remindMyTeams, forKey: Key.remindMyTeams)
            SportsReminders.shared.settingsChanged(askPermission: remindMyTeams)
        }
    }

    /// Minutes before the start (0 = at the start).
    @Published var remindMinutes: Int {
        didSet {
            UserDefaults.standard.set(remindMinutes, forKey: Key.remindMinutes)
            SportsReminders.shared.settingsChanged(askPermission: false)
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        hideScores = defaults.bool(forKey: Key.hideScores)
        scoreDelaySeconds = max(0, (defaults.object(forKey: Key.scoreDelay) as? Int) ?? 30)
        remindMyTeams = (defaults.object(forKey: Key.remindMyTeams) as? Bool) ?? true
        remindMinutes = (defaults.object(forKey: Key.remindMinutes) as? Int) ?? 15
    }
}

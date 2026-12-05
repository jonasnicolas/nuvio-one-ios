import Combine
import Foundation
import UserNotifications

/// "Remind me" on a game (SportsModels.kt SportsReminder): the game, its
/// readable title, when it starts and a short line for the notification.
struct SportsReminder: Codable, Hashable {
    let eventId: String
    let title: String
    let start: Date
    let detail: String
}

/// Game reminders (SportsRepository.toggleReminder / dropReminder and the
/// reminder loop in SportsHost.kt). The source shows its own "Starting in
/// 15 minutes" message while the TV app is open; iOS hands the same
/// message to local notifications (UNUserNotificationCenter), so it comes
/// even when Homeyo is closed. Permission is asked the first time a
/// reminder is set (or Remind Me About My Teams is turned on). Tapping the
/// notification opens the game in Sports (SportsLaunch).
///
/// Two kinds, as in the source: games you picked ("sports.remind.<id>",
/// stored here) and, with Remind Me About My Teams, every upcoming game of
/// a followed team or league on the days Sports has loaded
/// ("sports.auto.<id>", not stored: the scoreboard decides).
@MainActor
final class SportsReminders: ObservableObject {
    static let shared = SportsReminders()

    @Published private(set) var reminders: [SportsReminder] = []

    private let storeKey = "sports.reminders"
    private static let manualPrefix = "sports.remind."
    private static let autoPrefix = "sports.auto."
    /// iOS keeps at most 64 pending notifications per app; leave room for
    /// the games you picked.
    private static let autoLimit = 40

    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    private init() {
        if let data = UserDefaults.standard.data(forKey: storeKey),
           let decoded = try? JSONDecoder().decode([SportsReminder].self, from: data) {
            reminders = decoded
        }
        prune()
    }

    func isReminded(_ event: SportsEvent) -> Bool { reminders.contains { $0.eventId == event.id } }

    /// Sets or cancels this game's reminder (toggleReminder). Returns the
    /// short message to show (the source's LiveTvNotice).
    func toggle(_ event: SportsEvent) async -> String {
        if isReminded(event) {
            reminders.removeAll { $0.eventId == event.id }
            save()
            center.removePendingNotificationRequests(withIdentifiers: [Self.manualPrefix + event.id])
            return "Reminder cancelled"
        }
        guard await authorize(ask: true) else {
            return "Notifications are off for Homeyo. Turn them on in the iPad's Settings to get reminders."
        }
        prune()
        let reminder = SportsReminder(eventId: event.id, title: Self.title(for: event), start: event.start,
                                      detail: Self.detail(for: event))
        reminders.append(reminder)
        save()
        // A picked game doesn't also need its automatic reminder.
        center.removePendingNotificationRequests(withIdentifiers: [Self.autoPrefix + event.id])
        await schedule(reminder, identifier: Self.manualPrefix + event.id)
        return "We'll remind you before it starts"
    }

    /// How Early or Remind Me About My Teams changed: picked games and the
    /// shown day's automatic ones are scheduled again with the new lead
    /// time (automatic ones are dropped when turned off).
    func settingsChanged(askPermission: Bool) {
        Task {
            if askPermission { _ = await authorize(ask: true) }
            guard await authorize(ask: false) else { return }
            for reminder in reminders {
                await schedule(reminder, identifier: Self.manualPrefix + reminder.eventId)
            }
            // Adding a request under the same identifier replaces it.
            syncAuto(with: SportsStore.shared.events, replace: true)
        }
    }

    /// Remind Me About My Teams (SportsHost.kt's `auto`): upcoming games of
    /// followed teams and leagues among `events` get a notification; games
    /// of this list that no longer qualify lose theirs. Never asks for
    /// permission by itself.
    func syncAuto(with events: [SportsEvent], replace: Bool = false) {
        let now = Date()
        let wanted: [SportsEvent]
        if SportsSettings.shared.remindMyTeams {
            let follows = SportsFollows.shared
            wanted = Array(events
                .filter { $0.state == .pre && $0.start > now && follows.involves($0) && !isReminded($0) }
                .sorted { $0.start < $1.start }
                .prefix(Self.autoLimit))
        } else {
            wanted = []
        }
        let listed = Set(events.map(\.id))
        let wantedIds = Set(wanted.map(\.id))
        Task {
            guard await authorize(ask: false) else { return }
            let pending = await center.pendingNotificationRequests()
            let pendingIds = Set(pending.map(\.identifier))
            var stale: [String] = []
            for identifier in pendingIds where identifier.hasPrefix(Self.autoPrefix) {
                let eventId = String(identifier.dropFirst(Self.autoPrefix.count))
                if !SportsSettings.shared.remindMyTeams || (listed.contains(eventId) && !wantedIds.contains(eventId)) {
                    stale.append(identifier)
                }
            }
            if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
            for event in wanted where replace || !pendingIds.contains(Self.autoPrefix + event.id) {
                let reminder = SportsReminder(eventId: event.id, title: Self.title(for: event), start: event.start,
                                              detail: Self.detail(for: event))
                await schedule(reminder, identifier: Self.autoPrefix + event.id)
            }
        }
    }

    // MARK: - Notifications

    /// Permission: asked once (when `ask`), otherwise only checked.
    private func authorize(ask: Bool) async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            guard ask else { return false }
            let granted = try? await center.requestAuthorization(options: [.alert, .sound])
            return granted ?? false
        default:
            return false
        }
    }

    /// "Starting in 15 minutes" (SportsHost.kt), at the start minus How
    /// Early; a game already that close is reminded in a few seconds, and
    /// one that started more than 10 minutes ago not at all.
    private func schedule(_ reminder: SportsReminder, identifier: String) async {
        let lead = TimeInterval(max(0, SportsSettings.shared.remindMinutes) * 60)
        let now = Date()
        var fire = reminder.start.addingTimeInterval(-lead)
        if fire <= now {
            guard reminder.start.addingTimeInterval(10 * 60) > now else { return }
            fire = now.addingTimeInterval(5)
        }
        let minutes = Int((reminder.start.timeIntervalSince(fire) / 60).rounded())
        let heading: String
        if minutes <= 0 {
            heading = "Starting now"
        } else if minutes == 1 {
            heading = "Starting in a minute"
        } else {
            heading = "Starting in \(minutes) minutes"
        }
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.detail.isEmpty ? heading : "\(heading) · \(reminder.detail)"
        content.sound = .default
        content.userInfo = [
            SportsNotificationDelegate.eventKey: reminder.eventId,
            SportsNotificationDelegate.startKey: reminder.start.timeIntervalSince1970,
        ]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, fire.timeIntervalSince(now)), repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        try? await center.add(request)
    }

    // MARK: - Storage

    /// Reminders for games that started more than 3 hours ago go.
    private func prune() {
        let cutoff = Date().addingTimeInterval(-3 * 60 * 60)
        let kept = reminders.filter { $0.start >= cutoff }
        if kept.count != reminders.count {
            reminders = kept
            save()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(reminders) {
            UserDefaults.standard.set(data, forKey: storeKey)
        }
    }

    /// "Bills at Chiefs", or "Arsenal v Chelsea" where the home side comes
    /// first; ESPN's own name otherwise.
    static func title(for event: SportsEvent) -> String {
        guard let away = event.away?.team.name, let home = event.home?.team.name else { return event.title }
        return event.league.homeFirst ? "\(home) v \(away)" : "\(away) at \(home)"
    }

    /// "8:20 PM · NFL · ESPN".
    static func detail(for event: SportsEvent) -> String {
        var parts = [event.start.formatted(date: .omitted, time: .shortened), event.league.short]
        if let network = event.broadcasts.first { parts.append(network) }
        return parts.joined(separator: " · ")
    }
}

/// Opens a game in Sports from outside the page (SportsLaunch.openEvent in
/// SportsScreen.kt): set by a tapped reminder; RootView switches to
/// Sports and SportsView opens the game.
@MainActor
final class SportsLaunch: ObservableObject {
    static let shared = SportsLaunch()

    struct Request: Equatable {
        let eventId: String
        let start: Date?
        let token = UUID()
    }

    @Published var request: Request?

    func open(eventId: String, start: Date?) {
        request = Request(eventId: eventId, start: start)
    }
}

/// Shows reminders while Homeyo is open (as banners) and sends a tapped
/// one to its game. Set as the notification center's delegate at launch
/// (NuvioOneApp), so a tap that launches the app is handled too.
final class SportsNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = SportsNotificationDelegate()
    static let eventKey = "sportsEventId"
    static let startKey = "sportsStart"

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if let eventId = info[Self.eventKey] as? String {
            let start = (info[Self.startKey] as? Double).map { Date(timeIntervalSince1970: $0) }
            Task { @MainActor in
                SportsLaunch.shared.open(eventId: eventId, start: start)
            }
        }
        completionHandler()
    }
}

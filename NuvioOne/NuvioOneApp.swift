import AVFoundation
import SwiftUI
import UserNotifications

@main
struct NuvioOneApp: App {
    @StateObject private var auth = AuthService()
    @StateObject private var settings = SettingsStore()

    init() {
        // Register the bundled Inter variable font before any view reads
        // Font.custom("Inter") (the app default per the source theme).
        BundledFont.registerInter()
        // A media app: playback audio must ignore the ring/silent switch
        // (device report, build 20: silent mode muted every video). The
        // default soloAmbient category obeys the switch; .playback does not.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        // Sports game reminders: shown while the app is open, and a tapped
        // one opens its game (set before launch finishes so a reminder that
        // launches the app is handled too).
        UNUserNotificationCenter.current().delegate = SportsNotificationDelegate.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(auth)
                .environmentObject(settings)
                .task {
                    auth.restoreSession()
                    CloudSync.shared.attach(auth)
                }
        }
    }
}

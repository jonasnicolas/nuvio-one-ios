import AVFoundation
import SwiftUI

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

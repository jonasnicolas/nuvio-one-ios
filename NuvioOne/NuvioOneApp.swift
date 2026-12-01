import SwiftUI

@main
struct NuvioOneApp: App {
    @StateObject private var auth = AuthService()
    @StateObject private var settings = SettingsStore()

    init() {
        // Register the bundled Inter variable font before any view reads
        // Font.custom("Inter") (the app default per the source theme).
        BundledFont.registerInter()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(auth)
                .environmentObject(settings)
                .task {
                    auth.restoreSession()
                }
        }
    }
}

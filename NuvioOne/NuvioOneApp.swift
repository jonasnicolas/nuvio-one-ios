import SwiftUI

@main
struct NuvioOneApp: App {
    @StateObject private var auth = AuthService()
    @StateObject private var settings = SettingsStore()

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

import SwiftUI

/// App shell. Mirrors the Android app's section structure; each section is a
/// placeholder until its port phase lands (see PORT-PLAN in the goal docs).
struct RootView: View {
    @EnvironmentObject private var auth: AuthService
    @State private var continuedWithoutAccount = false

    private var isSignedIn: Bool {
        if case .signedIn = auth.state { return true }
        return false
    }

    var body: some View {
        if isSignedIn || continuedWithoutAccount {
            TabView {
                PlaceholderSectionView(section: .home)
                    .tabItem { Label("Home", systemImage: "house") }
                PlaceholderSectionView(section: .search)
                    .tabItem { Label("Search", systemImage: "magnifyingglass") }
                PlaceholderSectionView(section: .liveTV)
                    .tabItem { Label("Live TV", systemImage: "tv") }
                PlaceholderSectionView(section: .oneTube)
                    .tabItem { Label("OneTube", systemImage: "play.rectangle") }
                PlaceholderSectionView(section: .music)
                    .tabItem { Label("Music", systemImage: "music.note") }
                PlaceholderSectionView(section: .sports)
                    .tabItem { Label("Sports", systemImage: "trophy") }
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape") }
            }
        } else {
            SignInView(onSkip: { continuedWithoutAccount = true })
        }
    }
}

enum AppSection {
    case home, search, liveTV, oneTube, music, sports

    var title: String {
        switch self {
        case .home: return "Home"
        case .search: return "Search"
        case .liveTV: return "Live TV"
        case .oneTube: return "OneTube"
        case .music: return "Music"
        case .sports: return "Sports"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house"
        case .search: return "magnifyingglass"
        case .liveTV: return "tv"
        case .oneTube: return "play.rectangle"
        case .music: return "music.note"
        case .sports: return "trophy"
        }
    }

    /// Port phase that delivers this section (PORT-PLAN.md).
    var phase: String {
        switch self {
        case .home, .search: return "P2"
        case .liveTV: return "P3"
        case .oneTube: return "P1"
        case .music: return "P4"
        case .sports: return "P5"
        }
    }
}

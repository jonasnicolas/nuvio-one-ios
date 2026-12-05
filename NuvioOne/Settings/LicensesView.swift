import SwiftUI

/// One entry on the Licenses & Attribution screen. `licenseFile` names a
/// bundled .txt (NuvioOne/Resources/Licenses, or crypto-js's own file in
/// Resources/Plugins) shown in full on the entry's page.
struct LicenseEntry: Identifiable {
    let id: String
    let title: String
    let body: String
    let url: String
    var licenseName: String? = nil
    var licenseFile: String? = nil
}

/// Settings > About > Licenses & Attribution
/// (ui/screens/settings/LicensesAttributionsScreen.kt; strings
/// licenses_attributions_*): the app license, the third-party code bundled
/// in this build with its license text, and the data services it talks to.
/// The source lists its Android playback libraries; this lists what the iOS
/// build ships instead (MobileVLCKit, the YouTube solver scripts,
/// crypto-js, Inter).
struct LicensesView: View {
    var body: some View {
        Form {
            Section {
                Text("Licenses of the code bundled in this app, and credits for the data providers and services it uses.")
                    .font(.footnote)
                    .foregroundStyle(NuvioTheme.textSecondary)
            }
            section("App license", LicenseCatalog.app)
            section("Bundled code", LicenseCatalog.bundled)
            section("Data and services", LicenseCatalog.services)
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .navigationTitle("Licenses & Attribution")
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private func section(_ title: String, _ entries: [LicenseEntry]) -> some View {
        Section(title.localized) {
            ForEach(entries) { entry in
                NavigationLink {
                    LicenseDetailView(entry: entry)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title)
                        if let name = entry.licenseName {
                            Text(name)
                                .font(.footnote)
                                .foregroundStyle(NuvioTheme.textSecondary)
                        }
                    }
                }
            }
        }
    }
}

/// One entry: what it is, its link, and the full license text when bundled.
struct LicenseDetailView: View {
    let entry: LicenseEntry
    @State private var paragraphs: [String] = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: NuvioSpacing.md) {
                Text(entry.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(NuvioTheme.textPrimary)
                Text(entry.body)
                    .font(.body)
                    .foregroundStyle(NuvioTheme.textSecondary)
                if let url = URL(string: entry.url) {
                    Link(destination: url) {
                        Label(entry.url, systemImage: "arrow.up.right.square")
                            .font(.footnote)
                    }
                    .tint(NuvioTheme.accent)
                }
                if let name = entry.licenseName {
                    Text(name)
                        .font(.headline)
                        .foregroundStyle(NuvioTheme.textPrimary)
                        .padding(.top, NuvioSpacing.md)
                }
                ForEach(paragraphs.indices, id: \.self) { index in
                    Text(paragraphs[index])
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(NuvioTheme.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(NuvioSpacing.xl)
        }
        .background(NuvioTheme.background)
        .navigationTitle(entry.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task {
            guard paragraphs.isEmpty, let file = entry.licenseFile else { return }
            let text = LicenseCatalog.text(named: file) ?? "The license text is missing from this build."
            paragraphs = text.components(separatedBy: "\n\n")
                .map { $0.trimmingCharacters(in: .newlines) }
                .filter { !$0.isEmpty }
        }
    }
}

/// The entries, with texts adapted from the source's
/// licenses_attributions_* strings where the same service is used.
enum LicenseCatalog {
    static let app: [LicenseEntry] = [
        LicenseEntry(
            id: "app",
            title: "Homeyo (Nuvio One for iPad)",
            body: "This app is a port of Nuvio One by zoga2o3-ops, which is based on Nuvio TV. Source code and license terms are available in the project repository. Licensed under the GNU General Public License v3.0.",
            url: "https://github.com/zoga2o3-ops/Nuvio-One",
            licenseName: "GNU General Public License v3.0",
            licenseFile: "license-gpl-3.0"
        ),
    ]

    static let bundled: [LicenseEntry] = [
        LicenseEntry(
            id: "vlckit",
            title: "MobileVLCKit 3.7.5 (libVLC)",
            body: "Plays addon streams and Live TV. Made by VideoLAN and the VLC authors. Licensed under the GNU Lesser General Public License v2.1; it ships as a separate dynamic framework, and its source code is available from VideoLAN.",
            url: "https://code.videolan.org/videolan/VLCKit",
            licenseName: "GNU Lesser General Public License v2.1",
            licenseFile: "license-lgpl-2.1"
        ),
        LicenseEntry(
            id: "mediaservicecore",
            title: "SmartTube and MediaServiceCore",
            body: "The OneTube section follows MediaServiceCore, the YouTube engine from SmartTube by yuliskov (liskovsoft), used under the MIT licence. This app is not affiliated with or endorsed by SmartTube, Google or YouTube. YouTube is a trademark of Google LLC.",
            url: "https://github.com/yuliskov/SmartTube",
            licenseName: "MIT License",
            licenseFile: "license-mit-mediaservicecore"
        ),
        LicenseEntry(
            id: "ejs",
            title: "yt-dlp ejs solver",
            body: "The YouTube signature solver script bundled with OneTube is generated by yt-dlp/ejs and released into the public domain.",
            url: "https://github.com/yt-dlp/ejs",
            licenseName: "The Unlicense",
            licenseFile: "license-unlicense-ejs"
        ),
        LicenseEntry(
            id: "meriyah",
            title: "meriyah 6.1.4",
            body: "JavaScript parser used by the YouTube signature solver.",
            url: "https://github.com/meriyah/meriyah",
            licenseName: "ISC License",
            licenseFile: "license-isc-meriyah"
        ),
        LicenseEntry(
            id: "astring",
            title: "astring 1.9.0",
            body: "JavaScript code generator used by the YouTube signature solver.",
            url: "https://github.com/davidbonnet/astring",
            licenseName: "MIT License",
            licenseFile: "license-mit-astring"
        ),
        LicenseEntry(
            id: "cryptojs",
            title: "crypto-js",
            body: "Cryptography library made available to plugin scrapers.",
            url: "https://github.com/brix/crypto-js",
            licenseName: "MIT License",
            licenseFile: "crypto-js-LICENSE"
        ),
        LicenseEntry(
            id: "inter",
            title: "Inter",
            body: "The app's typeface, by Rasmus Andersson and the Inter Project Authors.",
            url: "https://github.com/rsms/inter",
            licenseName: "SIL Open Font License 1.1",
            licenseFile: "license-ofl-1.1-inter"
        ),
    ]

    static let services: [LicenseEntry] = [
        LicenseEntry(
            id: "tmdb",
            title: "The Movie Database (TMDB)",
            body: "With your own key, this app uses the TMDB API for movie and TV metadata, artwork, trailers, cast, production details, collections, and recommendations. This product uses the TMDB API but is not endorsed or certified by TMDB.",
            url: "https://www.themoviedb.org"
        ),
        LicenseEntry(
            id: "torbox",
            title: "TorBox",
            body: "This app connects to TorBox for cache checks and cloud playback with your API key. It is not affiliated with or endorsed by TorBox.",
            url: "https://torbox.app"
        ),
        LicenseEntry(
            id: "stremio",
            title: "Stremio addons",
            body: "Cinemeta and OpenSubtitles v3 are public Stremio addons installed by default. This app is not affiliated with or endorsed by Stremio.",
            url: "https://www.stremio.com"
        ),
        LicenseEntry(
            id: "sponsorblock",
            title: "SponsorBlock",
            body: "Skippable parts of YouTube videos come from the SponsorBlock community database (sponsor.ajay.app), used under CC BY-NC-SA 4.0. Not affiliated with or endorsed by SponsorBlock.",
            url: "https://sponsor.ajay.app"
        ),
        LicenseEntry(
            id: "aniskip",
            title: "AniSkip and ARM",
            body: "Skip Intro times for anime come from the AniSkip community API, with anime ids mapped by ARM (arm.haglund.dev). Not affiliated with or endorsed by either project.",
            url: "https://aniskip.com"
        ),
        LicenseEntry(
            id: "introdb",
            title: "IntroDB",
            body: "Skip Intro, Recap and Credits times for movies and shows come from the IntroDB community database. Not affiliated with or endorsed by IntroDB.",
            url: "https://introdb.app"
        ),
        LicenseEntry(
            id: "lrclib",
            title: "LRCLIB",
            body: "Synced lyrics in Music come from LRCLIB. Not affiliated with or endorsed by LRCLIB.",
            url: "https://lrclib.net"
        ),
        LicenseEntry(
            id: "sports",
            title: "Sports data",
            body: "Scores, schedules and game details come from the public ESPN, MLB Stats and NHL web APIs. Team names and logos are trademarks of their owners. Not affiliated with or endorsed by ESPN, MLB or the NHL.",
            url: "https://www.espn.com"
        ),
    ]

    /// A bundled license text. XcodeGen copies resource folders flat to
    /// the bundle root; the subfolders are tried as a fallback.
    static func text(named name: String) -> String? {
        let folders: [String?] = [nil, "Licenses", "Plugins"]
        for folder in folders {
            if let url = Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: folder),
               let text = try? String(contentsOf: url, encoding: .utf8) {
                return text
            }
        }
        return nil
    }
}

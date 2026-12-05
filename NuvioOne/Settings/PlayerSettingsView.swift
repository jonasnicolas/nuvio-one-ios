import Combine
import SwiftUI

/// Settings for the addon (libVLC) player: the part of the source's
/// PlayerSettings (data/local/PlayerSettingsDataStore.kt) this player
/// implements. Defaults follow the source: auto-play next episode off
/// (streamAutoPlayNextEpisodeEnabled), stream selection manual
/// (StreamAutoPlayMode.MANUAL), normal speed. Double-tap seek and the touch
/// gestures are iOS-only (the TV source has no touch input).
final class PlayerSettings: ObservableObject {
    static let shared = PlayerSettings()

    /// 0.5x to 2x (the source's PLAYBACK_SPEEDS in PlayerUiState.kt, minus 0.25x).
    static let speeds: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    static let seekChoices: [Int] = [5, 10, 15, 30]

    /// "Auto-play Next Episode": start the next episode when the Up Next
    /// card's countdown ends (or when the episode ends).
    @Published var autoPlayNextEpisode: Bool {
        didSet { UserDefaults.standard.set(autoPlayNextEpisode, forKey: Keys.autoPlayNextEpisode) }
    }

    /// "Auto-play first source" (StreamAutoPlayMode.FIRST_STREAM): the stream
    /// list plays its first playable stream by itself, preferring the binge
    /// group / addon of the episode before it.
    @Published var autoSelectFirstStream: Bool {
        didSet { UserDefaults.standard.set(autoSelectFirstStream, forKey: Keys.autoSelectFirstStream) }
    }

    @Published var defaultSpeed: Double {
        didSet { UserDefaults.standard.set(defaultSpeed, forKey: Keys.defaultSpeed) }
    }

    @Published var doubleTapSeekSeconds: Int {
        didSet { UserDefaults.standard.set(doubleTapSeekSeconds, forKey: Keys.doubleTapSeekSeconds) }
    }

    /// Double tap to seek, swipes for brightness / volume / seeking.
    @Published var gesturesEnabled: Bool {
        didSet { UserDefaults.standard.set(gesturesEnabled, forKey: Keys.gesturesEnabled) }
    }

    /// "Skip Intro" (skip_intro_enabled, default on): Skip Intro / Recap /
    /// Ending buttons from AniSkip during anime episodes.
    @Published var skipIntroEnabled: Bool {
        didSet { UserDefaults.standard.set(skipIntroEnabled, forKey: Keys.skipIntroEnabled) }
    }

    /// "Automatic Skipping" (auto_skip_segment_types, default none): these
    /// segments skip without a tap.
    @Published var autoSkipSegments: Set<AutoSkipSegment> {
        didSet {
            UserDefaults.standard.set(autoSkipSegments.map(\.rawValue).sorted(), forKey: Keys.autoSkipSegments)
        }
    }

    func setAutoSkip(_ segment: AutoSkipSegment, _ enabled: Bool) {
        if enabled { autoSkipSegments.insert(segment) } else { autoSkipSegments.remove(segment) }
    }

    private enum Keys {
        static let skipIntroEnabled = "player.skipIntroEnabled"
        static let autoSkipSegments = "player.autoSkipSegments"
        static let autoPlayNextEpisode = "player.autoPlayNextEpisode"
        static let autoSelectFirstStream = "player.autoSelectFirstStream"
        static let defaultSpeed = "player.defaultSpeed"
        static let doubleTapSeekSeconds = "player.doubleTapSeekSeconds"
        static let gesturesEnabled = "player.gesturesEnabled"
    }

    private init() {
        let defaults = UserDefaults.standard
        autoPlayNextEpisode = defaults.bool(forKey: Keys.autoPlayNextEpisode)
        autoSelectFirstStream = defaults.bool(forKey: Keys.autoSelectFirstStream)
        let speed = defaults.double(forKey: Keys.defaultSpeed)
        defaultSpeed = Self.speeds.contains(speed) ? speed : 1
        let seek = defaults.integer(forKey: Keys.doubleTapSeekSeconds)
        doubleTapSeekSeconds = Self.seekChoices.contains(seek) ? seek : 10
        gesturesEnabled = (defaults.object(forKey: Keys.gesturesEnabled) as? Bool) ?? true
        skipIntroEnabled = (defaults.object(forKey: Keys.skipIntroEnabled) as? Bool) ?? true
        let storedSegments = defaults.stringArray(forKey: Keys.autoSkipSegments) ?? []
        autoSkipSegments = Set(storedSegments.compactMap { AutoSkipSegment(rawValue: $0) })
    }

    /// "Normal" for 1x (player_speed_normal), else "1.25x".
    static func speedLabel(_ speed: Double) -> String {
        speed == 1 ? "Normal" : String(format: "%gx", speed)
    }
}

/// Settings > Player (ui/screens/settings/PlaybackSettingsScreen.kt,
/// PlaybackAutoPlaySettings.kt, PlaybackPlayerSettings.kt
/// PlaybackSkipSegmentsSection; titles from res/values/strings.xml). The
/// source's End Credits auto-skip is left out: only IntroDB reports movie
/// credits, and its endpoint is still unverified (see Developer options).
struct PlayerSettingsView: View {
    @ObservedObject private var settings = PlayerSettings.shared

    var body: some View {
        Form {
            Section {
                toggle("Auto-play Next Episode",
                       "Start the next episode automatically when the Up Next card's countdown ends.",
                       isOn: $settings.autoPlayNextEpisode)
                toggle("Auto-play first source",
                       "Play the first available source automatically. For the next episode, the same addon and quality group is tried first. If it can't be played, the source list shows.",
                       isOn: $settings.autoSelectFirstStream)
            } header: {
                Text("Up Next")
            } footer: {
                Text("Near the end of an episode, a Next Episode card offers the following episode.")
            }

            Section("Playback") {
                Picker(selection: $settings.defaultSpeed) {
                    ForEach(PlayerSettings.speeds, id: \.self) { speed in
                        Text(PlayerSettings.speedLabel(speed)).tag(speed)
                    }
                } label: {
                    rowLabel("Default speed", "The speed every video starts at. You can still change it in the player.")
                }
            }

            Section {
                toggle("Skip Intro",
                       "Show Skip Intro, Skip Recap and Skip Ending buttons, with timestamps from IntroDB (movies and shows) and AniSkip (anime).",
                       isOn: $settings.skipIntroEnabled)
            } header: {
                Text("Skip Segments")
            }

            Section {
                autoSkipToggle(.intro, "Intro / Opening", "Skip intros and anime openings automatically.")
                autoSkipToggle(.recap, "Recap", "Skip recap segments automatically.")
                autoSkipToggle(.outro, "Outro / Ending", "Skip outros and anime endings automatically.")
            } header: {
                Text("Automatic Skipping")
            } footer: {
                Text("Choose which segments skip automatically.")
            }
            .disabled(!settings.skipIntroEnabled)

            Section {
                toggle("Touch gestures",
                       "Double tap the sides to skip, swipe up or down on the left for brightness and on the right for volume, swipe sideways to seek.",
                       isOn: $settings.gesturesEnabled)
                Picker(selection: $settings.doubleTapSeekSeconds) {
                    ForEach(PlayerSettings.seekChoices, id: \.self) { seconds in
                        Text("\(seconds) seconds").tag(seconds)
                    }
                } label: {
                    rowLabel("Double tap skips", "How far a double tap on the left or right side jumps.")
                }
                .disabled(!settings.gesturesEnabled)
            } header: {
                Text("Gestures")
            }
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .navigationTitle("Player")
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    /// PlaybackPlayerSettings.kt AutoSkipToggle.
    private func autoSkipToggle(_ segment: AutoSkipSegment, _ title: String, _ subtitle: String) -> some View {
        toggle(title, subtitle, isOn: Binding(
            get: { settings.autoSkipSegments.contains(segment) },
            set: { settings.setAutoSkip(segment, $0) }
        ))
    }

    private func toggle(_ title: String, _ subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { rowLabel(title, subtitle) }
    }

    private func rowLabel(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.localized)
            Text(subtitle.localized)
                .font(.footnote)
                .foregroundStyle(NuvioTheme.textSecondary)
        }
    }
}

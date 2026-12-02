import Foundation

/// OneTube settings with the source's keys and defaults
/// (app/.../youtube/YouTubeSettings.kt), stored in UserDefaults and edited
/// in Settings > OneTube (OneTubeSettingsView).
enum YouTubeSettings {
    private static var defaults: UserDefaults { .standard }

    private static func bool(_ key: String, _ fallback: Bool) -> Bool {
        defaults.object(forKey: "onetube.\(key)") as? Bool ?? fallback
    }

    static func set(_ key: String, _ value: Bool) {
        defaults.set(value, forKey: "onetube.\(key)")
    }

    static func setSponsorCategories(_ keys: [String]) {
        defaults.set(keys, forKey: "onetube.sponsorblock_categories")
    }

    /// `autoplay_next` = true.
    static var autoplayNext: Bool { bool("autoplay_next", true) }
    /// `auto_subtitles` = true: pick captions in the preferred language.
    static var autoSubtitles: Bool { bool("auto_subtitles", true) }
    /// `sponsorblock_enabled` = true.
    static var sponsorBlockEnabled: Bool { bool("sponsorblock_enabled", true) }
    /// `sponsorblock_notice` = true: brief "Skipped: <label>" notice.
    static var sponsorBlockNotice: Bool { bool("sponsorblock_notice", true) }

    /// SponsorBlock categories, key -> label, in the source's order.
    struct SponsorCategory: Hashable {
        let key: String
        let label: String
    }

    static let sponsorCategoryLabels: [SponsorCategory] = [
        SponsorCategory(key: "sponsor", label: "Sponsor"),
        SponsorCategory(key: "selfpromo", label: "Self-promotion"),
        SponsorCategory(key: "interaction", label: "Like and subscribe reminders"),
        SponsorCategory(key: "intro", label: "Intros"),
        SponsorCategory(key: "outro", label: "Outros and end cards"),
        SponsorCategory(key: "preview", label: "Previews and recaps"),
        SponsorCategory(key: "music_offtopic", label: "Non-music parts"),
        SponsorCategory(key: "filler", label: "Filler"),
    ]

    /// `sponsorblock_categories`, default sponsor + selfpromo + interaction.
    static var sponsorCategories: [String] {
        defaults.stringArray(forKey: "onetube.sponsorblock_categories")
            ?? ["sponsor", "selfpromo", "interaction"]
    }

    static func sponsorLabel(_ category: String) -> String {
        sponsorCategoryLabels.first { $0.key == category }?.label ?? "segment"
    }

    /// `preferred_height`: 0 = Auto (choices 0, 2160, 1440, 1080, 720, 480, 360).
    static let heightChoices = [0, 2160, 1440, 1080, 720, 480, 360]
    static var preferredHeight: Int {
        get { defaults.integer(forKey: "onetube.preferred_height") }
        set { defaults.set(newValue, forKey: "onetube.preferred_height") }
    }

    static func heightLabel(_ height: Int) -> String {
        height == 0 ? "Auto" : "\(height)p"
    }
}

import Foundation

/// Backend configuration, read from Info.plist keys that the build fills
/// from Config.xcconfig / Config.local.xcconfig. Mirrors the Android
/// source, which injects the same three values as BuildConfig fields.
enum NuvioConfig {
    static var supabaseURL: String? {
        value(forKey: "SUPABASE_URL")
    }

    static var supabaseAnonKey: String? {
        value(forKey: "SUPABASE_ANON_KEY")
    }

    static var supabaseFallbackURL: String? {
        value(forKey: "SUPABASE_FALLBACK_URL")
    }

    static var isConfigured: Bool {
        supabaseURL != nil && supabaseAnonKey != nil
    }

    private static func value(forKey key: String) -> String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

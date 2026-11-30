import Combine
import Foundation

/// UserDefaults-backed settings. Keys grow phase by phase toward parity
/// with the Android app's settings; P0 carries the account-facing basics.
final class SettingsStore: ObservableObject {
    @Published var profileName: String {
        didSet { defaults.set(profileName, forKey: Keys.profileName) }
    }

    /// Mirrors the Android "Include Sensitive Info" export toggle: off by
    /// default, and exports stay free of keys and credentials while off.
    @Published var includeSensitiveInfo: Bool {
        didSet { defaults.set(includeSensitiveInfo, forKey: Keys.includeSensitiveInfo) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let profileName = "profileName"
        static let includeSensitiveInfo = "includeSensitiveInfo"
    }

    init() {
        profileName = defaults.string(forKey: Keys.profileName) ?? "Adults"
        includeSensitiveInfo = defaults.bool(forKey: Keys.includeSensitiveInfo)
    }
}

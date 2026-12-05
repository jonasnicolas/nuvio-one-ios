import Foundation

extension String {
    /// Looks the string up in Localizable.strings (generated from the Android
    /// translations). A miss returns the string unchanged, so it is safe on
    /// runtime text such as titles or server messages.
    var localized: String {
        Bundle.main.localizedString(forKey: self, value: self, table: nil)
    }
}

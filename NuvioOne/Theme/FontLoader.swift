import CoreText
import Foundation
import UIKit

/// Runtime loading of assets that cannot be committed as binaries through
/// the GitHub connector (it stores base64 as literal file text). Assets ship
/// as split base64 text parts and are joined and decoded at runtime — the
/// same pattern NSigSolver uses for the split meriyah script.
enum BundledAsset {
    /// Joins `<baseName>.part1`, `.part2`, ... from the app bundle and
    /// base64-decodes them. Parts are looked up at the bundle root first
    /// (XcodeGen flattens resource folders), then in `subdirectory`.
    static func data(baseName: String, subdirectory: String? = nil) -> Data? {
        var combined = ""
        var index = 1
        while let part = partString(baseName: baseName, subdirectory: subdirectory, index: index) {
            combined += part
            index += 1
        }
        guard !combined.isEmpty else { return nil }
        return Data(base64Encoded: combined, options: [.ignoreUnknownCharacters])
    }

    private static func partString(baseName: String, subdirectory: String?, index: Int) -> String? {
        let ext = "part\(index)"
        if let url = Bundle.main.url(forResource: baseName, withExtension: ext),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        if let subdirectory,
           let url = Bundle.main.url(forResource: baseName, withExtension: ext, subdirectory: subdirectory),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        return nil
    }
}

/// Decoded brand images from the Android source's drawable-nodpi assets
/// (app_logo_wordmark.png for the White theme, onetube_mark_red.png).
enum BundledImage {
    private static var cache: [String: UIImage] = [:]

    static func image(baseName: String, subdirectory: String) -> UIImage? {
        if let cached = cache[baseName] { return cached }
        guard let data = BundledAsset.data(baseName: baseName, subdirectory: subdirectory),
              let image = UIImage(data: data) else {
            return nil
        }
        cache[baseName] = image
        return image
    }

    /// Sidebar/header wordmark (White theme -> app_logo_wordmark.png,
    /// ui/theme/ThemeBranding.kt).
    static var wordmark: UIImage? {
        image(baseName: "app_logo_wordmark.png.b64", subdirectory: "Images")
    }

    /// OneTube header mark (res/drawable/onetube_mark_red.png).
    static var oneTubeMark: UIImage? {
        image(baseName: "onetube_mark_red.png.b64", subdirectory: "Images")
    }
}

/// Registers the bundled Inter variable font (res/font/inter_variable.ttf
/// in the source) with CoreText so Font.custom("Inter") works app-wide.
/// The font is the app default per ThemeDataStore/AppFont.INTER.
enum BundledFont {
    private static var didRegister = false

    static func registerInter() {
        guard !didRegister else { return }
        didRegister = true
        guard let data = BundledAsset.data(baseName: "inter_variable.ttf.b64", subdirectory: "Fonts") else {
            return
        }
        var error: Unmanaged<CFError>?
        let registered = CTFontManagerRegisterFontWithData(data as CFData, .process, &error)
        if !registered {
            // Already-registered is the only benign failure; either way the
            // app falls back to the system font if Inter stays unavailable.
            _ = error?.takeRetainedValue()
        }
    }
}

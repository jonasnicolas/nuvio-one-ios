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
    static func data(baseName: String, subdirectory: String?) -> Data? {
        var combined = ""
        var index = 1
        while true {
            guard let part = partString(baseName: baseName, subdirectory: subdirectory, index: index) else {
                break
            }
            combined += part
            index += 1
        }
        if combined.isEmpty {
            return nil
        }
        return Data(base64Encoded: combined, options: [NSData.Base64DecodingOptions.ignoreUnknownCharacters])
    }

    private static func partString(baseName: String, subdirectory: String?, index: Int) -> String? {
        let ext = "part\(index)"
        if let url = Bundle.main.url(forResource: baseName, withExtension: ext) {
            if let text = try? String(contentsOf: url, encoding: String.Encoding.utf8) {
                return text
            }
        }
        if let sub = subdirectory {
            if let url = Bundle.main.url(forResource: baseName, withExtension: ext, subdirectory: sub) {
                if let text = try? String(contentsOf: url, encoding: String.Encoding.utf8) {
                    return text
                }
            }
        }
        return nil
    }
}

/// Small cache for decoded brand images (kept out of the enum so no static
/// stored properties are involved).
final class BundledImageCache {
    static let shared = BundledImageCache()
    var images: [String: UIImage] = [:]
}

/// Decoded brand images: the Homeyo logo (iOS-only branding, cut from the
/// owner's artwork; the upstream wordmark app_logo_wordmark.png is
/// replaced) and the source's onetube_mark_red.png.
enum BundledImage {
    static func image(baseName: String, subdirectory: String) -> UIImage? {
        if let cached = BundledImageCache.shared.images[baseName] {
            return cached
        }
        guard let data = BundledAsset.data(baseName: baseName, subdirectory: subdirectory) else {
            return nil
        }
        guard let image = UIImage(data: data) else {
            return nil
        }
        BundledImageCache.shared.images[baseName] = image
        return image
    }

    /// Horizontal Homeyo lockup (mark + name) for the sign-in header and
    /// the open sidebar, in the slots the source gives its wordmark.
    static var wordmark: UIImage? {
        return image(baseName: "homeyo_lockup.png.b64", subdirectory: "Images")
    }

    /// The Homeyo cloud-and-house mark alone, for the 72 pt closed rail.
    static var brandMark: UIImage? {
        return image(baseName: "homeyo_mark.png.b64", subdirectory: "Images")
    }

    /// OneTube header mark (res/drawable/onetube_mark_red.png).
    static var oneTubeMark: UIImage? {
        return image(baseName: "onetube_mark_red.png.b64", subdirectory: "Images")
    }
}

/// Registers the bundled Inter variable font (res/font/inter_variable.ttf
/// in the source) with CoreText so Font.custom("Inter") works app-wide.
/// The font is the app default per ThemeDataStore/AppFont.INTER.
/// Registration is NOT done in code: the iOS 26 SDK no longer exposes
/// CTFontManagerRegisterFontWithData to Swift (compile error, TestFlight
/// run 2026-12-01). Instead the TestFlight workflow assembles
/// inter_variable.ttf from the base64 parts before xcodegen runs, and the
/// font loads through the UIAppFonts entry in the generated Info.plist.
/// This function stays as a documented no-op so the launch call site and
/// the explanation live in one place; in builds without the assembled
/// font (unsigned CI), Font.custom("Inter") falls back to the system font.
enum BundledFont {
    static func registerInter() {
        // Intentionally empty: see the note above.
    }
}

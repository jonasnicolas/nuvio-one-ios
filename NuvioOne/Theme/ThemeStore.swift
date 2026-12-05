import Combine
import SwiftUI
import UIKit

/// The color themes the source offers a non-supporter, in its picker order
/// (domain/model/AppTheme.kt, domain/model/ThemeAccess.kt
/// availableAppThemes: CUSTOM, then WHITE, then the standard themes). The
/// supporter themes (Gold, Jade, Rose Gold, Arctic Blue, Graphite) need a
/// Nuvio membership and are not offered here.
enum NuvioAppTheme: String, CaseIterable, Identifiable {
    case custom, white, crimson, ocean, violet, emerald, amber, rose

    var id: String { rawValue }

    /// res/values/strings.xml theme_color_*.
    var displayName: String {
        switch self {
        case .custom: return "Custom"
        case .white: return "White"
        case .crimson: return "Crimson"
        case .ocean: return "Ocean"
        case .violet: return "Violet"
        case .emerald: return "Emerald"
        case .amber: return "Amber"
        case .rose: return "Rose"
        }
    }
}

/// One theme palette as 0xRRGGBB values. Source: ui/theme/ThemeColors.kt
/// ThemeColorPalette (defaults are the NuvioPrimitives neutrals it uses).
/// The overlay and player overlay alphas are the same in every theme and
/// stay fixed in NuvioTheme.
struct NuvioPalette {
    var secondary: UInt32
    var secondaryVariant: UInt32
    var onSecondary: UInt32 = 0xFFFFFF
    var focusRing: UInt32
    var focusBackground: UInt32
    var background: UInt32 = 0x0D0D0D
    var backgroundElevated: UInt32 = 0x1A1A1A
    var backgroundCard: UInt32 = 0x242424
    var surface: UInt32 = 0x1E1E1E
    var surfaceVariant: UInt32 = 0x2D2D2D
    var panel: UInt32 = 0x1A1A1A
    var field: UInt32 = 0x222222
    var menu: UInt32 = 0x1E1E1E
    var modal: UInt32 = 0x1A1A1A

    // ThemeColors.kt (primitives from ui/theme/PrimitiveTokens.kt).
    static let white = NuvioPalette(
        secondary: 0xF5F5F5, secondaryVariant: 0xE0E0E0, onSecondary: 0x111111,
        focusRing: 0xFFFFFF, focusBackground: 0x303030, backgroundCard: 0x222222
    )
    static let crimson = NuvioPalette(
        secondary: 0xE53935, secondaryVariant: 0xC62828,
        focusRing: 0xFF5252, focusBackground: 0x3D1A1A, backgroundCard: 0x241A1A
    )
    static let ocean = NuvioPalette(
        secondary: 0x1E88E5, secondaryVariant: 0x1565C0,
        focusRing: 0x42A5F5, focusBackground: 0x1A2D3D,
        background: 0x0D0D0F, backgroundElevated: 0x1A1A1E, backgroundCard: 0x1A1F24
    )
    static let violet = NuvioPalette(
        secondary: 0x8E24AA, secondaryVariant: 0x6A1B9A,
        focusRing: 0xAB47BC, focusBackground: 0x2D1A3D,
        background: 0x0D0D0F, backgroundElevated: 0x1A1A1E, backgroundCard: 0x1F1A24
    )
    static let emerald = NuvioPalette(
        secondary: 0x43A047, secondaryVariant: 0x2E7D32,
        focusRing: 0x66BB6A, focusBackground: 0x1A3D1E, backgroundCard: 0x1A241A
    )
    static let amber = NuvioPalette(
        secondary: 0xFB8C00, secondaryVariant: 0xEF6C00,
        focusRing: 0xFFA726, focusBackground: 0x3D2D1A,
        background: 0x0F0D0D, backgroundElevated: 0x1E1A1A, backgroundCard: 0x24201A
    )
    static let rose = NuvioPalette(
        secondary: 0xD81B60, secondaryVariant: 0xC2185B,
        focusRing: 0xEC407A, focusBackground: 0x3D1A2D, backgroundCard: 0x241A1F
    )

    /// ui/theme/CustomThemePalette.kt CustomThemeColors.toColorPalette for a
    /// single color (non-supporters get a solid custom color:
    /// ThemeAccess.kt resolveCustomThemeColors). Surfaces are the source's
    /// cool neutrals tinted toward the accent. The source mixes in Oklab;
    /// this mixes sRGB components, which is visibly the same at these small
    /// tint amounts.
    static func custom(_ color: UInt32) -> NuvioPalette {
        let foreground: UInt32 = ThemeColorMath.luminance(color) > 0.179 ? 0x000000 : 0xFFFFFF
        return NuvioPalette(
            secondary: color,
            secondaryVariant: color,
            onSecondary: foreground,
            focusRing: color,
            focusBackground: ThemeColorMath.mix(0x242424, color, 0.18),
            background: ThemeColorMath.mix(0x0C0D0F, color, 0.025),
            backgroundElevated: ThemeColorMath.mix(0x17191D, color, 0.045),
            backgroundCard: ThemeColorMath.mix(0x20242A, color, 0.06),
            surface: ThemeColorMath.mix(0x1C1F23, color, 0.05),
            surfaceVariant: ThemeColorMath.mix(0x292E35, color, 0.06),
            panel: ThemeColorMath.mix(0x17191D, color, 0.045),
            field: ThemeColorMath.mix(0x24282E, color, 0.055),
            menu: ThemeColorMath.mix(0x1C1F23, color, 0.05),
            modal: ThemeColorMath.mix(0x17191D, color, 0.045)
        )
    }

    /// ThemeColors.getColorPalette.
    static func forTheme(_ theme: NuvioAppTheme, customColor: UInt32) -> NuvioPalette {
        switch theme {
        case .custom: return custom(customColor)
        case .white: return white
        case .crimson: return crimson
        case .ocean: return ocean
        case .violet: return violet
        case .emerald: return emerald
        case .amber: return amber
        case .rose: return rose
        }
    }
}

/// The resolved theme-dependent colors NuvioTheme reads. Source:
/// ui/theme/Color.kt NuvioColorScheme (AMOLED mode makes the background
/// pure black; "Pure Black Surfaces" also blackens cards, panels, fields).
struct NuvioColorSet {
    let background: Color
    let backgroundElevated: Color
    let backgroundCard: Color
    let surface: Color
    let surfaceVariant: Color
    let panel: Color
    let field: Color
    let menu: Color
    let modal: Color
    let accent: Color
    let accentVariant: Color
    let onAccent: Color
    let focusRing: Color
    let focusBackground: Color
    let glow: Color
    let disabledContainer: Color

    init(palette: NuvioPalette, amoledMode: Bool, amoledSurfacesMode: Bool) {
        let pureBlackSurfaces = amoledMode && amoledSurfacesMode
        func surfaceColor(_ hex: UInt32) -> Color {
            pureBlackSurfaces ? Color(hex: 0x000000) : Color(hex: hex)
        }
        background = amoledMode ? Color(hex: 0x000000) : Color(hex: palette.background)
        backgroundElevated = surfaceColor(palette.backgroundElevated)
        backgroundCard = surfaceColor(palette.backgroundCard)
        surface = surfaceColor(palette.surface)
        surfaceVariant = surfaceColor(palette.surfaceVariant)
        panel = surfaceColor(palette.panel)
        field = surfaceColor(palette.field)
        menu = surfaceColor(palette.menu)
        modal = surfaceColor(palette.modal)
        accent = Color(hex: palette.secondary)
        accentVariant = Color(hex: palette.secondaryVariant)
        onAccent = Color(hex: palette.onSecondary)
        focusRing = Color(hex: palette.focusRing)
        focusBackground = Color(hex: palette.focusBackground)
        glow = Color(hex: palette.focusRing, alpha: 0.32)
        disabledContainer = pureBlackSurfaces
            ? Color(hex: 0x000000, alpha: 0.42)
            : Color(hex: palette.surfaceVariant, alpha: 0.42)
    }
}

/// Small color helpers for the custom theme.
enum ThemeColorMath {
    /// Per-component linear mix of two 0xRRGGBB colors.
    static func mix(_ base: UInt32, _ tint: UInt32, _ amount: Double) -> UInt32 {
        func channel(_ value: UInt32, _ shift: UInt32) -> Double {
            Double((value >> shift) & 0xFF)
        }
        var result: UInt32 = 0
        for shift: UInt32 in [16, 8, 0] {
            let from = channel(base, shift)
            let to = channel(tint, shift)
            let mixed = (from + (to - from) * amount).rounded()
            let clamped = UInt32(max(0, min(255, mixed)))
            result |= clamped << shift
        }
        return result
    }

    /// Relative luminance (WCAG / Compose Color.luminance()).
    static func luminance(_ color: UInt32) -> Double {
        func linear(_ shift: UInt32) -> Double {
            let value = Double((color >> shift) & 0xFF) / 255.0
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }

    /// 0xRRGGBB from a SwiftUI color (sRGB, clamped).
    static func hex(from color: Color) -> UInt32 {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func byte(_ value: CGFloat) -> UInt32 {
            UInt32(max(0, min(255, (value * 255).rounded())))
        }
        return (byte(red) << 16) | (byte(green) << 8) | byte(blue)
    }

    /// "#RRGGBB" (domain/model/CustomThemeColors.kt formatHexColor).
    static func format(_ color: UInt32) -> String {
        String(format: "#%06X", color & 0xFFFFFF)
    }

    /// Six hex digits, "#" optional (CustomThemeColors.kt parseHexColor).
    static func parse(_ text: String) -> UInt32? {
        var hex = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return UInt32(hex, radix: 16)
    }
}

/// The selected theme, persisted locally (the source's
/// data/local/ThemeDataStore.kt: selected theme, custom colors, AMOLED mode,
/// AMOLED surfaces mode). NuvioTheme's computed colors read `activeColors`;
/// RootView observes `shared` so a change redraws the app.
final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()

    private enum Keys {
        static let theme = "theme.selected"
        static let customColor = "theme.custom_color"
        static let amoledMode = "theme.amoled_mode"
        static let amoledSurfacesMode = "theme.amoled_surfaces_mode"
    }

    /// CustomThemeColors.Default.second, the source's default solid color.
    static let defaultCustomColor: UInt32 = 0xEC70A9

    /// What NuvioTheme reads. Written on the main thread when the
    /// selection changes; starts from the saved selection.
    private(set) static var activeColors: NuvioColorSet = ThemeStore.resolveSaved()

    @Published var theme: NuvioAppTheme {
        didSet { save(); apply() }
    }
    @Published var customColor: UInt32 {
        didSet { save(); apply() }
    }
    @Published var amoledMode: Bool {
        didSet { save(); apply() }
    }
    @Published var amoledSurfacesMode: Bool {
        didSet { save(); apply() }
    }
    /// Bumped on every change; RootView keys its chrome on it.
    @Published private(set) var revision = 0

    private init() {
        let defaults = UserDefaults.standard
        theme = NuvioAppTheme(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .white
        customColor = (defaults.object(forKey: Keys.customColor) as? Int).map { UInt32(truncatingIfNeeded: $0) & 0xFFFFFF }
            ?? ThemeStore.defaultCustomColor
        amoledMode = defaults.bool(forKey: Keys.amoledMode)
        amoledSurfacesMode = defaults.bool(forKey: Keys.amoledSurfacesMode)
    }

    /// Palette for a theme swatch (custom uses the saved color).
    func palette(for theme: NuvioAppTheme) -> NuvioPalette {
        NuvioPalette.forTheme(theme, customColor: customColor)
    }

    /// Back to White, AMOLED off, default custom color.
    func reset() {
        theme = .white
        customColor = ThemeStore.defaultCustomColor
        amoledMode = false
        amoledSurfacesMode = false
    }

    private func save() {
        let defaults = UserDefaults.standard
        defaults.set(theme.rawValue, forKey: Keys.theme)
        defaults.set(Int(customColor), forKey: Keys.customColor)
        defaults.set(amoledMode, forKey: Keys.amoledMode)
        defaults.set(amoledSurfacesMode, forKey: Keys.amoledSurfacesMode)
    }

    private func apply() {
        ThemeStore.activeColors = NuvioColorSet(
            palette: NuvioPalette.forTheme(theme, customColor: customColor),
            amoledMode: amoledMode,
            amoledSurfacesMode: amoledSurfacesMode
        )
        revision += 1
    }

    private static func resolveSaved() -> NuvioColorSet {
        let defaults = UserDefaults.standard
        let theme = NuvioAppTheme(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .white
        let custom = (defaults.object(forKey: Keys.customColor) as? Int).map { UInt32(truncatingIfNeeded: $0) & 0xFFFFFF }
            ?? defaultCustomColor
        return NuvioColorSet(
            palette: NuvioPalette.forTheme(theme, customColor: custom),
            amoledMode: defaults.bool(forKey: Keys.amoledMode),
            amoledSurfacesMode: defaults.bool(forKey: Keys.amoledSurfacesMode)
        )
    }
}

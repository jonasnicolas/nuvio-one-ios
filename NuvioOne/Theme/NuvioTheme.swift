import SwiftUI

extension Color {
    /// Color from a 0xRRGGBB value (the Android tokens are 0xAARRGGBB with
    /// alpha FF unless a separate alpha is noted in DESIGN-SPEC.md).
    init(hex: UInt32, alpha: Double = 1.0) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

/// App colors. Theme-dependent tokens (surfaces, accent, focus, selection)
/// are computed and read the active palette chosen in Settings > Appearance
/// (ThemeStore.swift); the rest are fixed, as in the source's
/// NuvioColorScheme. Sources: ui/theme/Color.kt (NuvioColorScheme),
/// ui/theme/ThemeColors.kt (palettes), ui/theme/PrimitiveTokens.kt.
/// Full citation trail for the default "White" values in DESIGN-SPEC.md
/// sections 1-2. A theme change re-renders the shell through RootView,
/// which observes ThemeStore.shared.
enum NuvioTheme {
    private static var colors: NuvioColorSet { ThemeStore.activeColors }

    // Surfaces (palette; AMOLED mode turns them pure black)
    static var background: Color { colors.background }
    static var backgroundElevated: Color { colors.backgroundElevated }
    static var backgroundCard: Color { colors.backgroundCard }
    static var surface: Color { colors.surface }
    static var surfaceVariant: Color { colors.surfaceVariant }
    static var panel: Color { colors.panel }
    static let overlay = Color(hex: 0x000000, alpha: 0.85)
    static var field: Color { colors.field }
    static var menu: Color { colors.menu }
    static var modal: Color { colors.modal }
    static let playerOverlay = Color(hex: 0x000000, alpha: 0.80)

    // Brand / primary (theme-independent)
    static let primary = Color(hex: 0x9E9E9E)
    static let primaryVariant = Color(hex: 0x6F6F6F)
    static let onPrimary = Color(hex: 0xFFFFFF)

    // Accent (the theme's "secondary")
    static var accent: Color { colors.accent }
    static var accentVariant: Color { colors.accentVariant }
    static var onAccent: Color { colors.onAccent }

    // Text
    static let textPrimary = Color(hex: 0xFFFFFF)
    static let textSecondary = Color(hex: 0xB3B3B3)
    static let textTertiary = Color(hex: 0x808080)
    static let textDisabled = Color(hex: 0x4D4D4D)
    static let textInverse = Color(hex: 0x111111)
    static let textOnOverlay = Color(hex: 0xFFFFFF)

    // Borders and dividers
    static let border = Color(hex: 0x333333)
    static var borderFocused: Color { colors.focusRing }
    static let borderMuted = Color(hex: 0x333333, alpha: 0.58)
    static let divider = Color(hex: 0x333333)

    // Focus and selection
    static var focusRing: Color { colors.focusRing }
    static var focusBackground: Color { colors.focusBackground }
    static let focusContent = Color(hex: 0xFFFFFF)
    static let focusScrim = Color(hex: 0x000000, alpha: 0.32)
    static var selectionBackground: Color { colors.accent }
    static var selectionForeground: Color { colors.onAccent }
    static var selectionBorder: Color { colors.accentVariant }
    static var selectionMutedBackground: Color { colors.focusBackground }
    static let selectionMutedForeground = Color(hex: 0xFFFFFF)

    // Scrims and media
    static let scrim = Color(hex: 0x000000, alpha: 0.62)
    static let imageScrim = Color(hex: 0x000000, alpha: 0.58)
    static let videoControlsScrim = Color(hex: 0x000000, alpha: 0.72)
    static var posterFallback: Color { colors.backgroundCard }
    static let glassPanelTop = Color(hex: 0x4A4F59, alpha: 0.84)
    static let glassPanelMiddle = Color(hex: 0x3F454F, alpha: 0.80)
    static let glassPanelBottom = Color(hex: 0x40474F, alpha: 0.78)
    static var glow: Color { colors.glow }

    // Disabled
    static var disabledContainer: Color { colors.disabledContainer }
    static let disabledContent = Color(hex: 0x4D4D4D)
    static let disabledBorder = Color(hex: 0x333333, alpha: 0.48)
    static let disabledOverlay = Color(hex: 0x000000, alpha: 0.42)

    // Status and sources
    static let rating = Color(hex: 0xFFD700)
    static let error = Color(hex: 0xCF6679)
    static let warning = Color(hex: 0xFFB74D)
    static let success = Color(hex: 0x4CAF50)
    static let info = Color(hex: 0x29B6F6)
    static let unwatched = Color(hex: 0x808080)
    static let cached = Color(hex: 0x42A5F5)
    static let torrent = Color(hex: 0x7E57C2)
    static let premium = Color(hex: 0xFFD54F)
    static let sourceTrakt = Color(hex: 0xED1C24)
    static let sourceTmdb = Color(hex: 0x01B4E4)
    static let sourceImdb = Color(hex: 0xF5C518)
    static let sourceMdblist = Color(hex: 0x7DD3FC)
}

/// Spacing scale and panel groups. Source: ui/theme/SpacingTokens.kt.
/// dp map 1:1 to points (DESIGN-SPEC.md section 4a).
enum NuvioSpacing {
    static let none: CGFloat = 0
    static let hairline: CGFloat = 1
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 48
    static let huge: CGFloat = 56

    enum Screen {
        static let horizontal: CGFloat = 48
        static let vertical: CGFloat = 24
        static let compactHorizontal: CGFloat = 32
        static let compactVertical: CGFloat = 16
    }

    enum Rail {
        static let horizontalPadding: CGFloat = 48
        static let verticalPadding: CGFloat = 6
        static let rowGap: CGFloat = 24
        static let itemGap: CGFloat = 12
        static let headerBottom: CGFloat = 14
    }

    enum Card {
        static let outer: CGFloat = 12
        static let inner: CGFloat = 16
        static let gap: CGFloat = 12
        static let compactGap: CGFloat = 8
    }

    enum Dialog {
        static let outer: CGFloat = 32
        static let inner: CGFloat = 24
        static let gap: CGFloat = 16
        static let compactGap: CGFloat = 12
    }
}

/// Icon/button/card geometry. Source: ui/theme/SizeTokens.kt and
/// ui/theme/ComponentTokens.kt (DESIGN-SPEC.md sections 4b, 4e).
enum NuvioSize {
    enum Icon {
        static let xs: CGFloat = 14
        static let sm: CGFloat = 18
        static let md: CGFloat = 22
        static let lg: CGFloat = 28
        static let xl: CGFloat = 36
    }

    enum Button {
        static let compactHeight: CGFloat = 40
        static let defaultHeight: CGFloat = 52
        static let largeHeight: CGFloat = 64
        static let minWidth: CGFloat = 96
    }

    enum Card {
        static let posterWidth: CGFloat = 126
        static let posterHeight: CGFloat = 189
        static let posterCompactWidth: CGFloat = 112
        static let posterCompactHeight: CGFloat = 168
        static let backdropWidth: CGFloat = 320
        static let backdropHeight: CGFloat = 180
        static let continueWatchingWidth: CGFloat = 260
        static let continueWatchingHeight: CGFloat = 146
    }

    enum Sidebar {
        // ComponentTokens values: the ones the MainActivity scaffolds use.
        static let legacyCollapsedWidth: CGFloat = 72
        static let legacyExpandedWidth: CGFloat = 196
        static let collapsedWidth: CGFloat = 184
        static let expandedWidth: CGFloat = 230
        static let itemWidth: CGFloat = 148
        static let iconSize: CGFloat = 22
        static let leadingVisual: CGFloat = 34
        static let panelRadius: CGFloat = 30
        static let contentGap: CGFloat = 14
        /// The shipped legacy button hard-codes 42 (token says 52).
        static let itemHeight: CGFloat = 42
        /// Item width while the drawer is closed (sizes.avatars.md).
        static let closedItemWidth: CGFloat = 48
        /// Content left inset while the rail is present.
        static let contentOffset: CGFloat = 54
    }

    enum Logo {
        static let width: CGFloat = 190
        static let height: CGFloat = 44
    }
}

/// Corner radii. Source: ui/theme/ShapeTokens.kt (DESIGN-SPEC.md 4c).
enum NuvioRadius {
    static let none: CGFloat = 0
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 14
    static let xl: CGFloat = 16
    static let xxl: CGFloat = 20
    static let panel: CGFloat = 28
    static let full: CGFloat = 999

    static let posterCard: CGFloat = 12
    static let backdropCard: CGFloat = 16
    static let button: CGFloat = 12
    static let badge: CGFloat = 4
    static let dialog: CGFloat = 16
    static let field: CGFloat = 12
    static let menu: CGFloat = 14
    static let sidebar: CGFloat = 30
}

/// Stroke widths. Source: ui/theme/StrokeElevationEffectTokens.kt.
enum NuvioStroke {
    static let hairline: CGFloat = 1
    static let thin: CGFloat = 1.5
    static let medium: CGFloat = 2
    static let focus: CGFloat = 2
    static let heavy: CGFloat = 3
    static let divider: CGFloat = 1
}

/// Motion tokens. Source: ui/theme/MotionFocusTokens.kt (DESIGN-SPEC 4g).
enum NuvioMotion {
    static let quick: Double = 0.125
    static let fast: Double = 0.180
    static let medium: Double = 0.350
    static let slow: Double = 0.450
    static let overlay: Double = 0.400
    static let focusScale: CGFloat = 1.02
    static let selectedScale: CGFloat = 1.01
    static let pressedScale: CGFloat = 0.98
    static let focusAnimation = Animation.easeInOut(duration: fast)
    static let sidebarAnimation = Animation.easeInOut(duration: medium)
}

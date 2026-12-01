import SwiftUI

/// Inter access. The variable font ships as base64 parts and is registered
/// at launch by BundledFont (see FontLoader.swift), so Font.custom("Inter")
/// resolves process-wide. Sizes/weights mirror ui/theme/Type.kt.
enum NuvioFont {
    static let familyName = "Inter"

    static func inter(size: CGFloat, weight: Font.Weight) -> Font {
        Font.custom(familyName, size: size).weight(weight)
    }

    static func inter(size: CGFloat) -> Font {
        Font.custom(familyName, size: size)
    }
}

/// One text style from the Material TV type scale in ui/theme/Type.kt
/// (buildNuvioTypography) plus the semantic aliases from
/// buildNuvioTextStyles. sp map 1:1 to points at default font scale.
struct NuvioTextStyle {
    let size: CGFloat
    let weight: Font.Weight
    let lineHeight: CGFloat
    let tracking: CGFloat

    init(size: CGFloat, weight: Font.Weight, lineHeight: CGFloat, tracking: CGFloat) {
        self.size = size
        self.weight = weight
        self.lineHeight = lineHeight
        self.tracking = tracking
    }

    init(size: CGFloat, weight: Font.Weight, lineHeight: CGFloat) {
        self.size = size
        self.weight = weight
        self.lineHeight = lineHeight
        self.tracking = 0
    }

    // Material TV scale (Type.kt)
    static let displayLarge = NuvioTextStyle(size: 48, weight: .bold, lineHeight: 56, tracking: -0.5)
    static let displayMedium = NuvioTextStyle(size: 36, weight: .bold, lineHeight: 44)
    static let headlineLarge = NuvioTextStyle(size: 28, weight: .semibold, lineHeight: 36)
    static let headlineMedium = NuvioTextStyle(size: 24, weight: .semibold, lineHeight: 32)
    static let titleLarge = NuvioTextStyle(size: 20, weight: .medium, lineHeight: 28)
    static let titleMedium = NuvioTextStyle(size: 16, weight: .medium, lineHeight: 24, tracking: 0.15)
    static let titleSmall = NuvioTextStyle(size: 14, weight: .medium, lineHeight: 20, tracking: 0.1)
    static let bodyLarge = NuvioTextStyle(size: 16, weight: .regular, lineHeight: 24, tracking: 0.5)
    static let bodyMedium = NuvioTextStyle(size: 14, weight: .regular, lineHeight: 20, tracking: 0.25)
    static let bodySmall = NuvioTextStyle(size: 12, weight: .regular, lineHeight: 16, tracking: 0.4)
    static let labelLarge = NuvioTextStyle(size: 14, weight: .medium, lineHeight: 20, tracking: 0.1)
    static let labelMedium = NuvioTextStyle(size: 12, weight: .medium, lineHeight: 16, tracking: 0.5)
    static let labelSmall = NuvioTextStyle(size: 10, weight: .medium, lineHeight: 14, tracking: 0.5)

    // Semantic aliases (buildNuvioTextStyles), spelled out in full so no
    // style depends on another static's initialization.
    static let display = NuvioTextStyle(size: 48, weight: .bold, lineHeight: 56, tracking: -0.5)
    static let displayCompact = NuvioTextStyle(size: 36, weight: .bold, lineHeight: 44)
    static let headline = NuvioTextStyle(size: 28, weight: .semibold, lineHeight: 36)
    static let sectionTitle = NuvioTextStyle(size: 24, weight: .semibold, lineHeight: 32)
    static let cardTitle = NuvioTextStyle(size: 16, weight: .medium, lineHeight: 24, tracking: 0.15)
    static let body = NuvioTextStyle(size: 16, weight: .regular, lineHeight: 24, tracking: 0.5)
    static let bodyCompact = NuvioTextStyle(size: 14, weight: .regular, lineHeight: 20, tracking: 0.25)
    static let metadata = NuvioTextStyle(size: 12, weight: .medium, lineHeight: 16, tracking: 0.5)
    static let badge = NuvioTextStyle(size: 10, weight: .semibold, lineHeight: 14, tracking: 0.8)
    static let button = NuvioTextStyle(size: 14, weight: .semibold, lineHeight: 20, tracking: 0.1)
    static let tab = NuvioTextStyle(size: 14, weight: .semibold, lineHeight: 20, tracking: 0.1)
    static let nav = NuvioTextStyle(size: 16, weight: .medium, lineHeight: 24, tracking: 0.15)
    static let playerControl = NuvioTextStyle(size: 20, weight: .semibold, lineHeight: 28)
}

extension View {
    /// Applies a Nuvio text style: Inter at the style's size/weight, its
    /// letter spacing, and leading derived from the style's line height.
    func nuvioText(_ style: NuvioTextStyle) -> some View {
        let extraLeading = style.lineHeight - style.size
        return self.font(NuvioFont.inter(size: style.size, weight: style.weight))
            .tracking(style.tracking)
            .lineSpacing(extraLeading > 0 ? extraLeading : 0)
    }
}

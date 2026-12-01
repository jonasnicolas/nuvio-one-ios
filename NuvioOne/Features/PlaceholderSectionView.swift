import SwiftUI

/// Stand-in screen for a section whose port phase has not landed yet,
/// styled with the app theme (DESIGN-SPEC.md section 2 colors/type).
struct PlaceholderSectionView: View {
    let section: AppSection

    var body: some View {
        NavigationStack {
            VStack(spacing: NuvioSpacing.lg) {
                Image(systemName: section.icon)
                    .font(.system(size: NuvioSize.Icon.xl))
                    .foregroundStyle(NuvioTheme.textTertiary)
                Text(section.title)
                    .nuvioText(.sectionTitle)
                    .foregroundStyle(NuvioTheme.textPrimary)
                Text("This section arrives in phase \(section.phase) of the port.")
                    .nuvioText(.bodyCompact)
                    .foregroundStyle(NuvioTheme.textSecondary)
                    .multilineTextAlignment(.center)
                Text("PHASE \(section.phase)")
                    .nuvioText(.badge)
                    .foregroundStyle(NuvioTheme.textSecondary)
                    .padding(.horizontal, NuvioSpacing.md)
                    .padding(.vertical, NuvioSpacing.xs)
                    .overlay {
                        Capsule()
                            .stroke(NuvioTheme.border, lineWidth: NuvioStroke.hairline)
                    }
            }
            .padding(NuvioSpacing.xxl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NuvioTheme.background)
            .navigationTitle(section.title)
            .toolbarBackground(NuvioTheme.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }
}

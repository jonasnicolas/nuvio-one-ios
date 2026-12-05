import SwiftUI
import UIKit

/// App shell mirroring the Android app's Legacy sidebar scaffold
/// (MainActivity.kt LegacySidebarScaffold; DESIGN-SPEC.md section 6):
/// a 72 pt rail on regular widths that expands to a 196 pt drawer, and a
/// bottom bar with the same colors/labels on compact widths (the source is
/// TV-only, so the compact bar is the touch adaptation of the same rail).
struct RootView: View {
    @EnvironmentObject private var auth: AuthService
    /// Settings > Appearance: a theme change re-runs this body (NuvioTheme
    /// colors are computed from ThemeStore), and the chrome below is keyed
    /// on the revision so it redraws too. Sections are rebuilt whenever they
    /// are switched to, so they pick the new colors up on their own.
    @ObservedObject private var themeStore = ThemeStore.shared
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var continuedWithoutAccount = false
    @State private var selection: AppSection = .home
    @State private var sidebarExpanded = false

    private var isSignedIn: Bool {
        if case .signedIn = auth.state { return true }
        return false
    }

    var body: some View {
        Group {
            if isSignedIn || continuedWithoutAccount {
                shell
            } else {
                SignInView(onSkip: { continuedWithoutAccount = true })
            }
        }
        .preferredColorScheme(.dark)
        .background(NuvioTheme.background)
        // A tapped game reminder (SportsReminders) lands in Sports.
        .onReceive(SportsLaunch.shared.$request) { request in
            if request != nil { selection = .sports }
        }
    }

    @ViewBuilder
    private var shell: some View {
        if horizontalSizeClass == .regular {
            regularShell
        } else {
            compactShell
        }
    }

    // MARK: - Regular width: sidebar rail + drawer

    private var regularShell: some View {
        ZStack(alignment: .leading) {
            sectionContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.leading, NuvioSize.Sidebar.legacyCollapsedWidth)

            SidebarRail(selection: $selection, onExpand: {
                withAnimation(NuvioMotion.sidebarAnimation) { sidebarExpanded = true }
            })
            .id(themeStore.revision)

            if sidebarExpanded {
                NuvioTheme.focusScrim
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(NuvioMotion.sidebarAnimation) { sidebarExpanded = false }
                    }
                SidebarDrawer(selection: $selection, onClose: {
                    withAnimation(NuvioMotion.sidebarAnimation) { sidebarExpanded = false }
                })
                .id(themeStore.revision)
                .transition(.move(edge: .leading))
            }
        }
        .background(NuvioTheme.background)
    }

    // MARK: - Compact width: bottom bar

    private var compactShell: some View {
        VStack(spacing: 0) {
            sectionContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            BottomBar(selection: $selection)
                .id(themeStore.revision)
        }
        .background(NuvioTheme.background)
    }

    // MARK: - Sections

    @ViewBuilder
    private var sectionContent: some View {
        switch selection {
        case .home:
            HomeView()
        case .search:
            SearchView()
        case .library:
            LibraryView()
        case .liveTV:
            LiveTVView()
        case .music:
            MusicView()
        case .sports:
            SportsView()
        case .oneTube:
            OneTubeView(onOpenSettings: { selection = .settings })
        case .settings:
            SettingsView()
        }
    }
}

/// The sections in sidebar order (DESIGN-SPEC.md 6c, adapted to the port's
/// section set). OneTube starts a new section (divider above it); Settings
/// is pinned to the bottom.
enum AppSection: Hashable {
    case home, search, library, liveTV, oneTube, music, sports, settings

    static let mainItems: [AppSection] = [.home, .search, .library, .liveTV, .oneTube, .music, .sports]

    var title: String {
        switch self {
        case .home: return "Home"
        case .search: return "Search"
        case .library: return "Library"
        case .liveTV: return "Live TV"
        case .oneTube: return "OneTube"
        case .music: return "Music"
        case .sports: return "Sports"
        case .settings: return "Settings"
        }
    }

    /// SF Symbol stand-ins for the source's Material/custom icons (6c).
    var icon: String {
        switch self {
        case .home: return "house"
        case .search: return "magnifyingglass"
        case .library: return "books.vertical"
        case .liveTV: return "tv"
        case .oneTube: return "play.circle"
        case .music: return "music.note"
        case .sports: return "trophy"
        case .settings: return "gearshape"
        }
    }

    /// Port phase that delivers this section (PORT-PLAN.md).
    var phase: String {
        switch self {
        case .home, .search, .library: return "P2"
        case .liveTV: return "P3"
        case .oneTube: return "P1"
        case .music: return "P4"
        case .sports: return "P5"
        case .settings: return "P0"
        }
    }
}

// MARK: - Sidebar rail (closed, 72 pt)

private struct SidebarRail: View {
    @Binding var selection: AppSection
    let onExpand: () -> Void

    var body: some View {
        VStack(spacing: NuvioSpacing.xs) {
            Button(action: onExpand) {
                wordmark
                    .frame(width: NuvioSize.Sidebar.closedItemWidth, height: 42)
            }
            .buttonStyle(.plain)
            .padding(.top, 42)

            ForEach(AppSection.mainItems, id: \.self) { item in
                if item == .oneTube {
                    railDivider
                }
                railItem(item)
            }

            Spacer()

            railItem(.settings)
                .padding(.bottom, NuvioSpacing.md)
        }
        .frame(width: NuvioSize.Sidebar.legacyCollapsedWidth)
        .frame(maxHeight: .infinity)
        .background(NuvioTheme.background)
    }

    @ViewBuilder
    private var wordmark: some View {
        if let image = BundledImage.brandMark {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
        } else {
            Text("HOMEYO")
                .nuvioText(.labelMedium)
                .foregroundStyle(NuvioTheme.textPrimary)
        }
    }

    private var railDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: NuvioSize.Sidebar.closedItemWidth, height: NuvioStroke.divider)
            .padding(.vertical, 5)
    }

    private func railItem(_ item: AppSection) -> some View {
        let isSelected = selection == item
        return Button {
            selection = item
        } label: {
            Image(systemName: item.icon)
                .font(.system(size: NuvioSize.Sidebar.iconSize))
                // Collapsed + selected: accent icon; unselected: tertiary.
                .foregroundStyle(isSelected ? NuvioTheme.accent : NuvioTheme.textTertiary)
                .frame(width: NuvioSize.Sidebar.closedItemWidth,
                       height: NuvioSize.Sidebar.itemHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Sidebar drawer (open, 196 pt)

private struct SidebarDrawer: View {
    @Binding var selection: AppSection
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.top, 30)
            itemList
                .padding(.top, 50)
            Spacer()
            divider
            item(.settings)
        }
        .padding(NuvioSpacing.md)
        .frame(width: NuvioSize.Sidebar.legacyExpandedWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(NuvioTheme.background)
    }

    @ViewBuilder
    private var header: some View {
        if let image = BundledImage.wordmark {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
        } else {
            Text("HOMEYO")
                .nuvioText(.headline)
                .foregroundStyle(NuvioTheme.textPrimary)
                .frame(height: 42, alignment: .leading)
        }
    }

    private var itemList: some View {
        VStack(alignment: .leading, spacing: NuvioSpacing.xs) {
            ForEach(AppSection.mainItems, id: \.self) { entry in
                if entry == .oneTube {
                    divider
                }
                item(entry)
            }
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: NuvioSize.Sidebar.itemWidth, height: NuvioStroke.divider)
            .padding(.leading, NuvioSpacing.md)
            .padding(.horizontal, NuvioSpacing.md)
            .padding(.vertical, 5)
    }

    private func item(_ entry: AppSection) -> some View {
        let isSelected = selection == entry
        let background: Color = isSelected ? NuvioTheme.selectionBackground : Color.clear
        let foreground: Color = isSelected ? NuvioTheme.selectionForeground : NuvioTheme.textSecondary
        return Button {
            selection = entry
            onClose()
        } label: {
            HStack(spacing: 0) {
                Image(systemName: entry.icon)
                    .font(.system(size: NuvioSize.Sidebar.iconSize))
                    .frame(width: NuvioSize.Sidebar.iconSize)
                    .padding(.leading, 13)
                Text(entry.title)
                    .nuvioText(labelStyle)
                    .lineLimit(1)
                    // Label starts at x = 54 (13 icon inset + 22 icon + 19 gap).
                    .padding(.leading, 19)
                    .padding(.trailing, 14)
                Spacer(minLength: 0)
            }
            .foregroundStyle(foreground)
            .frame(width: NuvioSize.Sidebar.itemWidth, height: NuvioSize.Sidebar.itemHeight)
            .background(background, in: RoundedRectangle(cornerRadius: NuvioRadius.full))
            .contentShape(RoundedRectangle(cornerRadius: NuvioRadius.full))
        }
        .buttonStyle(.plain)
        .padding(.leading, NuvioSpacing.md)
    }

    /// SidebarLabels.kt: every label shares one size — the largest size at
    /// or below the 16 sp nominal (0.5 sp steps, 11 sp floor) at which all
    /// labels fit the item's label width (148 − 54 − 14).
    private var labelStyle: NuvioTextStyle {
        let available = NuvioSize.Sidebar.itemWidth - 54 - 14
        var size: CGFloat = 16
        while size > 11 {
            let fits = AppSection.mainItems.appending(.settings).allSatisfy { entry in
                (entry.title as NSString).size(withAttributes: [
                    .font: UIFont.systemFont(ofSize: size, weight: .medium)
                ]).width <= available
            }
            if fits { break }
            size -= 0.5
        }
        return NuvioTextStyle(size: size, weight: .medium, lineHeight: size * 1.5, tracking: 0.15)
    }
}

// MARK: - Bottom bar (compact width)

private struct BottomBar: View {
    @Binding var selection: AppSection

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppSection.mainItems.appending(.settings), id: \.self) { item in
                let isSelected = selection == item
                Button {
                    selection = item
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.icon)
                            .font(.system(size: NuvioSize.Sidebar.iconSize))
                        Text(item.title)
                            .font(NuvioFont.inter(size: 9, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? NuvioTheme.accent : NuvioTheme.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(NuvioTheme.backgroundElevated)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(NuvioTheme.divider)
                .frame(height: NuvioStroke.divider)
        }
    }
}

private extension Array {
    /// Non-mutating append used when composing sidebar item lists.
    func appending(_ element: Element) -> [Element] {
        self + [element]
    }
}

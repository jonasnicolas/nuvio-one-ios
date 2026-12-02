import Combine
import SwiftUI

@MainActor
final class HomeViewModel: ObservableObject {
    @Published var shelves: [VideoShelf] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let client = InnerTubeClient.shared

    /// The hero item: the first video of the first row.
    var heroItem: VideoItem? { shelves.first?.items.first }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        do {
            shelves = try await client.homeShelves()
            if shelves.isEmpty { errorMessage = "No videos came back." }
        } catch let error as InnerTubeError {
            errorMessage = error.message
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

/// Home in the source's default Modern layout (DESIGN-SPEC.md section 7):
/// a hero backdrop (media 0.72x width, text block 0.42x, the spec's exact
/// gradient stops) over catalog rails with Modern card geometry. Until P2
/// lands a catalog backend, the hero and the first rail are fed by the only
/// live data source, the OneTube home feed. The source keeps the hero fixed
/// behind a scrolling rows viewport; on touch the page scrolls as one.
struct HomeView: View {
    @StateObject private var model = HomeViewModel()
    @State private var playing: VideoItem?

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        hero(width: geo.size.width, height: geo.size.height)
                        rails(width: geo.size.width)
                        Spacer(minLength: 36)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(NuvioTheme.background)
            .toolbar(.hidden, for: .navigationBar)
            .fullScreenCover(item: $playing) { item in
                PlaybackScreen(item: item)
            }
            .task { await model.load() }
        }
    }

    // MARK: - Hero (ModernHomeHero)

    private func hero(width: CGFloat, height: CGFloat) -> some View {
        // rowsViewportHeight = 0.52 x height (portrait posters);
        // media height = height - rowsViewport + rowTitleHeight (24) + 14.
        let mediaHeight = height - height * 0.52 + 24 + 14
        let compact = width < 700
        let mediaWidth = compact ? width : width * 0.72
        let textWidth = compact ? width * 0.82 : width * 0.42
        let startPadding: CGFloat = compact ? 20 : 52
        let item = model.heroItem

        return ZStack(alignment: .bottomLeading) {
            // Backdrop media, top-end aligned, bleeding 56 pt off the
            // right edge on regular widths.
            Group {
                if let item {
                    AsyncImage(url: URL(string: "https://i.ytimg.com/vi/\(item.id)/hqdefault.jpg")) { image in
                        image.resizable().aspectRatio(contentMode: .fill)
                    } placeholder: {
                        NuvioTheme.backgroundCard
                    }
                } else {
                    NuvioTheme.backgroundCard
                }
            }
            .frame(width: mediaWidth, height: mediaHeight)
            .clipped()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .offset(x: compact ? 0 : NuvioSpacing.huge)

            // Horizontal scrim over the left 45% (ModernHeroGradientLayer).
            LinearGradient(
                stops: [
                    Gradient.Stop(color: NuvioTheme.background, location: 0),
                    Gradient.Stop(color: NuvioTheme.background.opacity(0.86), location: 0.22),
                    Gradient.Stop(color: NuvioTheme.background.opacity(0.56), location: 0.46),
                    Gradient.Stop(color: NuvioTheme.background.opacity(0.16), location: 0.76),
                    Gradient.Stop(color: NuvioTheme.background.opacity(0), location: 1)
                ],
                startPoint: .leading, endPoint: .trailing
            )
            .frame(width: width * 0.45, height: mediaHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            // Vertical scrim: bottom strip starting at 82% of the height.
            LinearGradient(
                stops: [
                    Gradient.Stop(color: NuvioTheme.background.opacity(0), location: 0),
                    Gradient.Stop(color: NuvioTheme.background.opacity(0.25), location: 0.40),
                    Gradient.Stop(color: NuvioTheme.background.opacity(0.65), location: 0.75),
                    Gradient.Stop(color: NuvioTheme.background, location: 1)
                ],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: mediaHeight * 0.18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)

            // Text block: bottom-start, 0.42x width, start 52, bottom 16
            // above the rows region.
            if let item {
                VStack(alignment: .leading, spacing: NuvioSpacing.sm) {
                    Text(item.title)
                        // headlineLarge x 0.92 (portrait-poster mode scale).
                        .font(NuvioFont.inter(size: 28 * 0.92, weight: .semibold))
                        .foregroundStyle(NuvioTheme.textPrimary)
                        .lineLimit(2)
                    metaRow(for: item)
                }
                .frame(width: textWidth, alignment: .leading)
                .padding(.leading, startPadding)
                .padding(.bottom, NuvioSpacing.lg)
            }
        }
        .frame(height: mediaHeight)
        .clipped()
    }

    private func metaRow(for item: VideoItem) -> some View {
        HStack(spacing: NuvioSpacing.sm) {
            if item.isLive {
                metaChip("LIVE")
            }
            if let channel = item.channel {
                metaChip(channel)
            }
            if let views = item.viewCountText {
                metaChip(views)
            }
        }
    }

    private func metaChip(_ text: String) -> some View {
        Text(text)
            .font(NuvioFont.inter(size: 12, weight: .medium))
            .foregroundStyle(NuvioTheme.textPrimary)
            .lineLimit(1)
            .padding(.horizontal, NuvioSpacing.sm)
            .padding(.vertical, NuvioSpacing.xs)
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.white.opacity(0.55), lineWidth: NuvioStroke.hairline)
            }
    }

    // MARK: - Rails (ModernHomeRows)

    private func rails(width: CGFloat) -> some View {
        let railPadding: CGFloat = width < 700 ? 20 : 52
        return VStack(alignment: .leading, spacing: 0) {
            if model.isLoading && model.shelves.isEmpty {
                railHeader("OneTube", padding: railPadding)
                skeletonRow(padding: railPadding)
            } else if let error = model.errorMessage, model.shelves.isEmpty {
                errorState(error, padding: railPadding)
            } else {
                // One rail per YouTube shelf, titled as YouTube titles it
                // (the source's ShelfSectionMediaGroup rows).
                ForEach(model.shelves) { shelf in
                    railHeader(shelf.title.isEmpty ? "OneTube" : shelf.title, padding: railPadding)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: NuvioSpacing.md) {
                            ForEach(shelf.items) { item in
                                Button {
                                    playing = item
                                } label: {
                                    ModernPosterCard(item: item,
                                                     isHeroItem: item.id == model.heroItem?.id)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, railPadding)
                    }
                    .padding(.bottom, NuvioSpacing.Rail.rowGap)
                }
            }
        }
        .padding(.top, NuvioSpacing.xl)
    }

    private func railHeader(_ title: String, padding: CGFloat) -> some View {
        Text(title)
            // Row headers are titleMedium SemiBold (ModernHomeRows.kt).
            .nuvioText(NuvioTextStyle(size: 16, weight: .semibold, lineHeight: 24, tracking: 0.15))
            .foregroundStyle(NuvioTheme.textPrimary)
            .padding(.leading, padding)
            .padding(.bottom, NuvioSpacing.Rail.headerBottom)
    }

    private func skeletonRow(padding: CGFloat) -> some View {
        HStack(alignment: .top, spacing: NuvioSpacing.md) {
            ForEach(0..<5, id: \.self) { _ in
                RoundedRectangle(cornerRadius: NuvioRadius.posterCard)
                    .fill(NuvioTheme.backgroundCard)
                    .frame(width: 114.3, height: 171.5)
            }
        }
        .padding(.horizontal, padding)
    }

    private func errorState(_ error: String, padding: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: NuvioSpacing.md) {
            Text("Couldn't load the feed")
                .nuvioText(.sectionTitle)
                .foregroundStyle(NuvioTheme.textPrimary)
            Text(error)
                .nuvioText(.bodyCompact)
                .foregroundStyle(NuvioTheme.error)
            Button {
                Task { await model.load() }
            } label: {
                Text("Retry")
                    .nuvioText(.button)
                    .foregroundStyle(NuvioTheme.onAccent)
                    .padding(.horizontal, NuvioSpacing.xl)
                    .frame(height: NuvioSize.Button.defaultHeight)
                    .background(NuvioTheme.accent, in: RoundedRectangle(cornerRadius: NuvioRadius.button))
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, padding)
        .padding(.top, NuvioSpacing.md)
    }
}

/// Modern catalog poster card (ModernCarouselCard): 126x189 base resolved
/// to 114.3x171.5 at default settings, radius 12, BackgroundCard container,
/// no title inside the image; title (titleMedium Medium) below with an 8 pt
/// gap and 4 pt horizontal padding, subtitle (labelMedium) under it.
/// Focus chrome on touch = the hero-linked card carries the 2 pt white
/// ring; Modern cards never scale.
private struct ModernPosterCard: View {
    let item: VideoItem
    let isHeroItem: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                NuvioTheme.backgroundCard
                AsyncImage(url: item.thumbnailURL) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Color.clear
                }
            }
            .frame(width: 114.3, height: 171.5)
            .clipShape(RoundedRectangle(cornerRadius: NuvioRadius.posterCard))
            .overlay {
                if isHeroItem {
                    RoundedRectangle(cornerRadius: NuvioRadius.posterCard)
                        .stroke(NuvioTheme.focusRing, lineWidth: NuvioStroke.focus)
                }
            }

            Text(item.title)
                .nuvioText(.cardTitle)
                .foregroundStyle(NuvioTheme.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, NuvioSpacing.xs)
                .padding(.top, NuvioSpacing.sm)

            Text(item.channel ?? " ")
                .nuvioText(.metadata)
                .foregroundStyle(NuvioTheme.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, NuvioSpacing.xs)
                .padding(.top, NuvioSpacing.xxs)
        }
        .frame(width: 114.3)
    }
}

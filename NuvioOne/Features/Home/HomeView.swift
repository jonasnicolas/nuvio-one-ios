import Combine
import SwiftUI

/// One Home rail: a catalog from an installed addon (the source's
/// HomeViewModelCatalogPipeline rows).
struct CatalogRow: Identifiable {
    let catalog: AddonCatalog
    let title: String
    var items: [MetaPreview] = []
    var isLoading = true
    var nextSkip = 0
    var hasMore = false

    var id: String { catalog.key }
}

@MainActor
final class HomeViewModel: ObservableObject {
    @Published var rows: [CatalogRow] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let store = AddonStore.shared
    private let layout = HomeLayoutSettings.shared
    private var needsRelayout = false

    /// Hero: without a hero-catalog selection the source falls back to the
    /// Home rows; first item that has a backdrop.
    var heroItem: MetaPreview? {
        for row in rows {
            if let item = row.items.first(where: { $0.background != nil }) { return item }
        }
        return rows.first?.items.first
    }

    /// Pull to refresh (HomeViewModel.kt refreshHomeCatalogsIfStale, forced):
    /// fetches every addon manifest again, then reloads the rows. The rows on
    /// screen stay until the new ones are in, so the page doesn't blank out.
    func refresh() async {
        guard !isLoading else { return }
        await store.refresh()
        await load(keepingRows: true)
    }

    func load(keepingRows: Bool = false) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        await store.load()
        // Settings > Home: saved order, switched-off catalogs left out
        // (CatalogOrderViewModel.kt, disabledHomeCatalogKeys).
        let eligible = HomeLayoutSettings.eligibleCatalogs(from: store.enabledAddons)
        let catalogs = layout.homeCatalogs(eligible)
        if catalogs.isEmpty {
            errorMessage = eligible.isEmpty
                ? "No catalog addons are installed. Add one in Settings > Addons."
                : "Every Home catalog is switched off. Turn some on in Settings > Home."
            rows = []
            isLoading = false
            return
        }
        let keep = keepingRows && !rows.isEmpty
        var fresh = catalogs.map { CatalogRow(catalog: $0, title: Self.title(for: $0)) }
        if !keep { rows = fresh }
        // MAX_CATALOG_LOAD_CONCURRENCY = 3: load in batches of three, in order.
        var index = 0
        while index < catalogs.count {
            let batch = Array(catalogs[index..<min(index + 3, catalogs.count)])
            var loaded: [String: [MetaPreview]] = [:]
            await withTaskGroup(of: (String, [MetaPreview]).self) { group in
                for catalog in batch {
                    guard let addon = store.addon(withID: catalog.addonURL) else { continue }
                    group.addTask { (catalog.key, await AddonClient.catalog(catalog, addon: addon)) }
                }
                for await result in group {
                    loaded[result.0] = result.1
                    if !keep { apply(key: result.0, items: result.1, append: false) }
                }
            }
            for position in fresh.indices {
                if let items = loaded[fresh[position].id] {
                    fresh[position] = Self.applied(items, to: fresh[position], append: false)
                }
            }
            index += 3
        }
        if keep {
            // Catalogs that never answered stay as they were on screen.
            for position in fresh.indices where fresh[position].isLoading {
                if let old = rows.first(where: { $0.id == fresh[position].id }), !old.items.isEmpty {
                    fresh[position] = old
                }
            }
            rows = fresh
        }
        rows.removeAll { !$0.isLoading && $0.items.isEmpty }
        if rows.isEmpty { errorMessage = "The installed addons returned no titles." }
        isLoading = false
        if needsRelayout {
            needsRelayout = false
            await relayout()
        }
    }

    /// After a change in Settings > Home: reorders / drops the rows already
    /// loaded at once, and reloads (keeping the rows on screen) only when a
    /// switched-on catalog isn't loaded yet.
    func relayout() async {
        guard !isLoading else {
            needsRelayout = true
            return
        }
        let catalogs = layout.homeCatalogs(HomeLayoutSettings.eligibleCatalogs(from: store.enabledAddons))
        var byKey: [String: CatalogRow] = [:]
        for row in rows { byKey[row.id] = row }
        if !catalogs.isEmpty && catalogs.allSatisfy({ byKey[$0.key] != nil }) {
            rows = catalogs.compactMap { byKey[$0.key] }
            errorMessage = nil
        } else {
            await load(keepingRows: true)
        }
    }

    /// Loads the next page when a row scrolls to its end (skip paging).
    func loadMore(_ row: CatalogRow) async {
        guard row.hasMore, !row.isLoading, let addon = store.addon(withID: row.catalog.addonURL),
              let index = rows.firstIndex(where: { $0.id == row.id }) else { return }
        rows[index].isLoading = true
        let items = await AddonClient.catalog(row.catalog, addon: addon, skip: row.nextSkip)
        apply(key: row.id, items: items, append: true)
    }

    private func apply(key: String, items: [MetaPreview], append: Bool) {
        guard let index = rows.firstIndex(where: { $0.id == key }) else { return }
        rows[index] = Self.applied(items, to: rows[index], append: append)
    }

    private static func applied(_ items: [MetaPreview], to original: CatalogRow, append: Bool) -> CatalogRow {
        var row = original
        let known = Set(row.items.map(\.id))
        let fresh = items.filter { !known.contains($0.id) }
        row.items = append ? row.items + fresh : items
        row.isLoading = false
        // hasMore = supportsSkip && rawCount > 0; nextSkip = skip + rawCount.
        row.hasMore = row.catalog.supportsSkip && !items.isEmpty && (!append || !fresh.isEmpty)
        row.nextSkip += items.count
        return row
    }

    /// Catalog name, first letter capitalised, with the type suffix
    /// (catalogTypeSuffixEnabled defaults to true).
    static func title(for catalog: AddonCatalog) -> String {
        let name = catalog.name.prefix(1).uppercased() + catalog.name.dropFirst()
        let type: String
        switch catalog.type.lowercased() {
        case "movie": type = "Movie"
        case "series": type = "Series"
        default: type = catalog.type.prefix(1).uppercased() + catalog.type.dropFirst()
        }
        return "\(name) - \(type)"
    }
}

/// Home in the source's default Modern layout (DESIGN-SPEC.md section 7):
/// a hero backdrop (media 0.72x width, text block 0.42x, the spec's exact
/// gradient stops) over one rail per addon catalog with Modern card
/// geometry. The source keeps the hero fixed behind a scrolling rows
/// viewport; on touch the page scrolls as one.
struct HomeView: View {
    @StateObject private var model = HomeViewModel()
    @ObservedObject private var progress = WatchProgressStore.shared
    @ObservedObject private var watched = WatchedStore.shared
    @ObservedObject private var library = LibraryStore.shared
    @ObservedObject private var layout = HomeLayoutSettings.shared
    @StateObject private var thisWeek = ThisWeekModel()
    @State private var path: [MetaPreview] = []
    @ObservedObject private var tmdb = TMDBSettings.shared
    @State private var heroEnrichment: TMDBEnrichment?
    @State private var heroEnrichmentId: String?

    /// The hero with TMDB fields over it when Settings > TMDB > "Enable on
    /// Modern Home" is on (MetaPreviewEnricher.kt: artwork incl. poster,
    /// title, description, genres).
    private var heroItem: MetaPreview? {
        guard let item = model.heroItem else { return nil }
        guard tmdb.isActive, tmdb.modernHomeEnabled, heroEnrichmentId == item.id,
              let heroEnrichment else { return item }
        return heroEnrichment.applied(to: item, config: tmdb.config, includePoster: true)
    }

    /// Reloads the hero's enrichment when the hero or the TMDB settings change.
    private var heroEnrichmentKey: String {
        guard tmdb.isActive, tmdb.modernHomeEnabled, let id = model.heroItem?.id else { return "" }
        return "\(id)|\(tmdb.language)"
    }

    /// Reloads This Week when the followed series change (sorted, so
    /// progress saves that only reorder them don't trigger a reload).
    private var thisWeekKey: String {
        guard layout.showThisWeek else { return "" }
        return ThisWeekModel.trackedSeriesIds().sorted().joined(separator: ",")
    }

    var body: some View {
        NavigationStack(path: $path) {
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
            .refreshable {
                await Task {
                    await model.refresh()
                    await loadThisWeek(force: true)
                }.value
            }
            .background(NuvioTheme.background)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: MetaPreview.self) { item in
                MetaDetailsView(preview: item)
            }
            .task { await model.load() }
            .task(id: thisWeekKey) { await loadThisWeek() }
            .task(id: heroEnrichmentKey) { await loadHeroEnrichment() }
            .onChange(of: layout.orderKeys) { Task { await model.relayout() } }
            .onChange(of: layout.disabledKeys) { Task { await model.relayout() } }
        }
    }

    /// MetaPreviewEnricher.enrichItem for the hero. Never blocks Home: the
    /// addon hero shows until (and unless) TMDB answers.
    private func loadHeroEnrichment() async {
        let config = TMDBConfig.current()
        guard config.isActive, config.modernHomeEnabled, let hero = model.heroItem else { return }
        let series = hero.type != "movie"
        guard let tmdbId = await TMDBService.tmdbId(for: hero.id, series: series, key: config.apiKey),
              let fetched = await TMDBService.enrichment(tmdbId: tmdbId, series: series, config: config),
              !Task.isCancelled
        else { return }
        heroEnrichment = fetched
        heroEnrichmentId = hero.id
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
        let item = heroItem

        return ZStack(alignment: .bottomLeading) {
            // Backdrop media, top-end aligned, bleeding 56 pt off the
            // right edge on regular widths.
            Group {
                if let item, let backdrop = item.background ?? item.poster {
                    AsyncImage(url: backdrop) { image in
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
                Button {
                    path.append(item)
                } label: {
                    VStack(alignment: .leading, spacing: NuvioSpacing.sm * 0.92) {
                        heroTitle(item)
                        metaRow(for: item)
                        if let description = item.description {
                            // bodyMedium x 0.90 (portrait-poster mode), max 4 lines.
                            Text(description)
                                .font(NuvioFont.inter(size: 14 * 0.90))
                                .foregroundStyle(NuvioTheme.textPrimary)
                                .lineLimit(4)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .frame(width: textWidth, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(.leading, startPadding)
                .padding(.bottom, NuvioSpacing.lg)
            }
        }
        .frame(height: mediaHeight)
        .clipped()
    }

    /// Clearlogo: height 100, width 100...220, fit, start-aligned; falls
    /// back to the title (headlineLarge x 0.92, 2 lines).
    @ViewBuilder
    private func heroTitle(_ item: MetaPreview) -> some View {
        let fallback = Text(item.name)
            .font(NuvioFont.inter(size: 28 * 0.92, weight: .semibold))
            .foregroundStyle(NuvioTheme.textPrimary)
            .lineLimit(2)
        if let logo = item.logo {
            AsyncImage(url: logo) { phase in
                if let image = phase.image {
                    image.resizable().aspectRatio(contentMode: .fit)
                        .frame(minWidth: 100, maxWidth: 220, maxHeight: 100, alignment: .leading)
                } else if phase.error != nil {
                    fallback
                } else {
                    Color.clear.frame(width: 220, height: 100)
                }
            }
        } else {
            fallback
        }
    }

    private func metaRow(for item: MetaPreview) -> some View {
        HStack(spacing: NuvioSpacing.sm) {
            if let year = item.releaseInfo { metaChip(year) }
            if let rating = item.imdbRating { metaChip("IMDb \(rating)") }
            ForEach(item.genres.prefix(2), id: \.self) { metaChip($0) }
        }
    }

    private func metaChip(_ text: String) -> some View {
        Text(text.localized)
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
            continueWatching(padding: railPadding)
            if layout.showThisWeek {
                thisWeekRail(padding: railPadding)
            }
            if let error = model.errorMessage, model.rows.isEmpty {
                errorState(error, padding: railPadding)
            } else if model.rows.isEmpty {
                railHeader("Loading", padding: railPadding)
                skeletonRow(padding: railPadding)
            } else {
                ForEach(model.rows) { row in
                    railHeader(row.title, padding: railPadding)
                    if row.items.isEmpty {
                        skeletonRow(padding: railPadding)
                            .padding(.bottom, NuvioSpacing.Rail.rowGap)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: NuvioSpacing.md) {
                                ForEach(row.items) { item in
                                    NavigationLink(value: item) {
                                        ModernPosterCard(title: item.name,
                                                         subtitle: item.releaseInfo ?? item.type.capitalized,
                                                         imageURL: item.poster,
                                                         isHeroItem: item.id == model.heroItem?.id)
                                    }
                                    .buttonStyle(.plain)
                                    .onAppear {
                                        if item.id == row.items.last?.id {
                                            Task { await model.loadMore(row) }
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, railPadding)
                        }
                        .padding(.bottom, NuvioSpacing.Rail.rowGap)
                    }
                }
            }
        }
        .padding(.top, NuvioSpacing.xl)
    }

    // MARK: - Continue Watching (first rail; CARD style 209.4 x 118.3)

    @ViewBuilder
    private func continueWatching(padding: CGFloat) -> some View {
        // Capped at 30 cards (release test case 47; the source keeps up to
        // 300 recent entries, HomeViewModelContinueWatching.kt CW_MAX_RECENT_PROGRESS_ITEMS).
        let entries = Array(progress.continueWatching.prefix(30))
        if !entries.isEmpty {
            railHeader("Continue Watching", padding: padding)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: NuvioSpacing.md) {
                    ForEach(entries) { entry in
                        NavigationLink {
                            StreamsView(type: entry.contentType, videoId: entry.videoId,
                                        title: entry.episodeLabel.map { "\(entry.name) \($0)" } ?? entry.name,
                                        context: ProgressContext(
                                            contentId: entry.contentId, contentType: entry.contentType,
                                            name: entry.name, poster: entry.poster, background: entry.background,
                                            logo: entry.logo, videoId: entry.videoId,
                                            season: entry.season, episode: entry.episode))
                        } label: {
                            continueCard(entry)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Remove from Continue Watching", role: .destructive) {
                                progress.remove(entry)
                            }
                        }
                    }
                }
                .padding(.horizontal, padding)
            }
            .padding(.bottom, NuvioSpacing.Rail.rowGap)
        }
    }

    // MARK: - This Week (same CARD geometry as Continue Watching)

    private func loadThisWeek(force: Bool = false) async {
        guard layout.showThisWeek else { return }
        await thisWeek.load(force: force)
    }

    @ViewBuilder
    private func thisWeekRail(padding: CGFloat) -> some View {
        if !thisWeek.episodes.isEmpty {
            railHeader("This Week", padding: padding)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: NuvioSpacing.md) {
                    ForEach(thisWeek.episodes) { item in
                        if item.hasAired {
                            NavigationLink {
                                StreamsView(type: "series", videoId: item.video.id,
                                            title: "\(item.show.name) S\(item.video.season) E\(item.video.episode ?? 0)",
                                            context: item.context)
                            } label: {
                                thisWeekCard(item)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { thisWeekMenu(item) }
                        } else {
                            NavigationLink(value: item.show) {
                                thisWeekCard(item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, padding)
            }
            .padding(.bottom, NuvioSpacing.Rail.rowGap)
        }
    }

    @ViewBuilder
    private func thisWeekMenu(_ item: ThisWeekEpisode) -> some View {
        let key = WatchedItem.key(contentId: item.show.id, season: item.video.season, episode: item.video.episode)
        if watched.items[key] != nil {
            Button("Mark as unwatched") { _ = watched.unmark(keys: [key]) }
        } else {
            Button("Mark as watched") {
                _ = watched.mark([WatchedItem(contentId: item.show.id, contentType: "series", title: item.show.name,
                                              season: item.video.season, episode: item.video.episode,
                                              watchedAt: Date())])
            }
        }
        Button("Show details") { path.append(item.show) }
    }

    private func thisWeekCard(_ item: ThisWeekEpisode) -> some View {
        let isWatched = watched.isWatched(contentId: item.show.id, season: item.video.season,
                                          episode: item.video.episode)
        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                NuvioTheme.backgroundCard
                AsyncImage(url: item.video.thumbnail ?? item.show.background ?? item.show.poster) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Color.clear
                }
                .frame(width: 209.4, height: 118.3)
                .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                if let logo = item.show.logo {
                    AsyncImage(url: logo) { image in
                        image.resizable().aspectRatio(contentMode: .fit)
                    } placeholder: {
                        Color.clear
                    }
                    .frame(maxWidth: 209.4 * 0.62, maxHeight: 118.3 * 0.34, alignment: .leading)
                    .padding(.leading, 10)
                    .padding(.bottom, 12)
                }
                if !item.hasAired {
                    Text("Upcoming")
                        .nuvioText(.badge)
                        .foregroundStyle(NuvioTheme.onAccent)
                        .padding(.horizontal, NuvioSpacing.sm)
                        .padding(.vertical, NuvioSpacing.xxs)
                        .background(NuvioTheme.accent, in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(NuvioSpacing.sm)
                }
                if isWatched {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(NuvioTheme.textPrimary)
                        .shadow(radius: 2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(NuvioSpacing.sm)
                        .accessibilityLabel("Watched")
                }
            }
            .frame(width: 209.4, height: 118.3)
            .clipShape(RoundedRectangle(cornerRadius: NuvioRadius.posterCard))

            Text(item.show.name)
                .nuvioText(.cardTitle)
                .foregroundStyle(NuvioTheme.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, NuvioSpacing.xs)
                .padding(.top, NuvioSpacing.sm)
            Text(item.subtitle)
                .nuvioText(.metadata)
                .foregroundStyle(NuvioTheme.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, NuvioSpacing.xs)
                .padding(.top, NuvioSpacing.xxs)
        }
        .frame(width: 209.4)
    }

    private func continueCard(_ entry: WatchProgress) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                NuvioTheme.backgroundCard
                AsyncImage(url: entry.background ?? entry.poster) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Color.clear
                }
                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                if let logo = entry.logo {
                    AsyncImage(url: logo) { image in
                        image.resizable().aspectRatio(contentMode: .fit)
                    } placeholder: {
                        Color.clear
                    }
                    .frame(maxWidth: 209.4 * 0.62, maxHeight: 118.3 * 0.34, alignment: .leading)
                    .padding(.leading, 10)
                    .padding(.bottom, 12)
                }
                GeometryReader { geo in
                    VStack {
                        Spacer()
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.25))
                            Rectangle().fill(NuvioTheme.accent)
                                .frame(width: geo.size.width * entry.fraction)
                        }
                        .frame(height: 3)
                    }
                }
            }
            .frame(width: 209.4, height: 118.3)
            .clipShape(RoundedRectangle(cornerRadius: NuvioRadius.posterCard))

            Text(entry.name)
                .nuvioText(.cardTitle)
                .foregroundStyle(NuvioTheme.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, NuvioSpacing.xs)
                .padding(.top, NuvioSpacing.sm)
            Text(entry.episodeLabel ?? "Resume from \(WatchProgressStore.format(entry.positionMs))")
                .nuvioText(.metadata)
                .foregroundStyle(NuvioTheme.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, NuvioSpacing.xs)
                .padding(.top, NuvioSpacing.xxs)
        }
        .frame(width: 209.4)
    }

    private func railHeader(_ title: String, padding: CGFloat) -> some View {
        Text(title.localized)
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
struct ModernPosterCard: View {
    let title: String
    let subtitle: String?
    let imageURL: URL?
    var isHeroItem: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                NuvioTheme.backgroundCard
                AsyncImage(url: imageURL) { image in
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

            Text(title)
                .nuvioText(.cardTitle)
                .foregroundStyle(NuvioTheme.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, NuvioSpacing.xs)
                .padding(.top, NuvioSpacing.sm)

            Text(subtitle ?? " ")
                .nuvioText(.metadata)
                .foregroundStyle(NuvioTheme.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, NuvioSpacing.xs)
                .padding(.top, NuvioSpacing.xxs)
        }
        .frame(width: 114.3)
    }
}

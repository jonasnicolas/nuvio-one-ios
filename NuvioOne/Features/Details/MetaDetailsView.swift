import SwiftUI

/// Movie / show details (the source's MetaDetailsScreen: HeroSection, then
/// SeasonTabs + episode list). Meta comes from the first addon whose `meta`
/// resource matches (Cinemeta by default). "Play" opens the stream list for
/// the movie, or for the default episode of a series. Watched state
/// (MetaDetailsViewModel.kt toggleMovieWatched / toggleEpisodeWatched /
/// markSeasonWatched / markPreviousEpisodesWatched): a "Mark as watched"
/// button for a movie, a check on watched episodes, a long press menu per
/// episode and a season menu, all in WatchedStore.
///
/// TMDB enrichment (MetaDetailsViewModel.kt enrichMeta, TmdbMetadataService.kt):
/// with Settings > TMDB on and a key set, the addon meta shows first, then
/// TMDB fills in the logo and backdrop, title, description, genres, TMDB
/// rating, runtime, age rating, status / country / language, cast with
/// photos (CastSection.kt), production companies and networks
/// (CompanyLogosSection.kt), trailers, the movie's collection, "More like
/// this" and episode titles / overviews / stills, each per its field switch.
/// Nothing waits on TMDB, and a failed or missing TMDB answer leaves the
/// addon data as it is. Recommendations open as "tmdb:<id>": their IMDb id
/// is looked up first so the addons can answer (resolveMetaLookupId), and
/// TMDB's own data shows if no addon knows the title
/// (tryApplyTmdbFallbackMeta).
struct MetaDetailsView: View {
    let preview: MetaPreview

    @State private var detail: MetaDetail?
    @State private var loadFailed = false
    @State private var season: Int?
    @ObservedObject private var library = LibraryStore.shared
    @ObservedObject private var watched = WatchedStore.shared
    @State private var libraryNotice: String?
    @State private var noticeTask: Task<Void, Never>?
    @ObservedObject private var tmdb = TMDBSettings.shared
    @State private var enrichment: TMDBEnrichment?
    @State private var tmdbEpisodes: [String: TMDBEpisode] = [:]
    @State private var collection: TMDBCollection?

    /// The addon's preview, or the navigation preview until it loads.
    private var baseItem: MetaPreview { detail?.preview ?? preview }
    /// What the screen shows: the addon data with the enabled TMDB fields over it.
    private var item: MetaPreview {
        guard let shownEnrichment else { return baseItem }
        return shownEnrichment.applied(to: baseItem, config: tmdb.config, includePoster: false)
    }
    /// The enrichment while Settings > TMDB is on (switches apply live).
    private var shownEnrichment: TMDBEnrichment? { tmdb.isActive ? enrichment : nil }
    private var isSeries: Bool { item.type == "series" || !(detail?.videos.isEmpty ?? true) }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: NuvioSpacing.lg) {
                    hero(width: geo.size.width)
                    VStack(alignment: .leading, spacing: NuvioSpacing.lg) {
                        HStack(spacing: NuvioSpacing.md) {
                            playButton
                            libraryButton
                            if !isSeries { movieWatchedButton }
                        }
                        if let libraryNotice {
                            Text(libraryNotice)
                                .nuvioText(.metadata)
                                .foregroundStyle(NuvioTheme.textSecondary)
                                .transition(.opacity)
                        }
                        if let description = item.description {
                            Text(description)
                                .nuvioText(.bodyCompact)
                                .foregroundStyle(NuvioTheme.textSecondary)
                        }
                        if let infoLine = tmdbInfoLine {
                            Text(infoLine)
                                .nuvioText(.metadata)
                                .foregroundStyle(NuvioTheme.textSecondary)
                        }
                        if let crewLine = tmdbCrewLine {
                            Text(crewLine)
                                .nuvioText(.metadata)
                                .foregroundStyle(NuvioTheme.textSecondary)
                        }
                        if !tmdbPeople.isEmpty {
                            castSection(tmdbPeople)
                        } else if let cast = detail?.cast, !cast.isEmpty {
                            Text("Cast: " + cast.prefix(6).joined(separator: ", "))
                                .nuvioText(.metadata)
                                .foregroundStyle(NuvioTheme.textTertiary)
                        }
                        if let detail, !detail.seasons.isEmpty {
                            episodes(detail)
                        }
                        tmdbSections
                        if loadFailed && shownEnrichment == nil {
                            Text("Couldn't load details from the installed addons.")
                                .nuvioText(.bodyCompact)
                                .foregroundStyle(NuvioTheme.error)
                        }
                    }
                    .padding(.horizontal, geo.size.width < 700 ? 20 : 52)
                    .padding(.bottom, 48)
                }
            }
        }
        .background(NuvioTheme.background)
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task { await load() }
    }

    private func load() async {
        guard detail == nil else { return }
        await AddonStore.shared.load()
        let config = TMDBConfig.current()
        // A "tmdb:<id>" card (More like this, collections): ask the addons
        // by its IMDb id (resolveMetaLookupId).
        let tmdbNumber = TMDBService.tmdbNumber(fromTmdbId: preview.id)
        var lookupId = preview.id
        if let tmdbNumber, config.hasKey,
           let imdb = await TMDBService.imdbId(tmdbId: tmdbNumber, series: preview.type != "movie", key: config.apiKey) {
            lookupId = imdb
        }
        let loaded = await AddonClient.meta(type: preview.type, id: lookupId,
                                            addons: AddonStore.shared.enabledAddons)
        detail = loaded
        loadFailed = loaded == nil
        if season == nil { season = loaded?.defaultSeason }
        await loadEnrichment(config: config, knownTmdbId: tmdbNumber)
    }

    /// enrichMeta: details (with credits, images, videos, ratings and
    /// recommendations), the seasons' episodes, then the collection. Runs
    /// after the addon meta is on screen.
    private func loadEnrichment(config: TMDBConfig, knownTmdbId: Int?) async {
        guard config.isActive, enrichment == nil else { return }
        let series = isSeries
        var tmdbId = knownTmdbId
        if tmdbId == nil, let fromMeta = detail?.tmdbId { tmdbId = Int(fromMeta) }
        if tmdbId == nil {
            tmdbId = await TMDBService.tmdbId(for: baseItem.id, series: series, key: config.apiKey)
        }
        guard let resolvedId = tmdbId else { return }
        let seasons = series && config.useEpisodes ? (detail?.seasons ?? []) : []
        async let mainResult = TMDBService.enrichment(tmdbId: resolvedId, series: series, config: config)
        async let episodeResult = TMDBService.episodes(tmdbId: resolvedId, seasons: seasons, config: config)
        let fetched = await mainResult
        let fetchedEpisodes = await episodeResult
        guard !Task.isCancelled else { return }
        enrichment = fetched
        tmdbEpisodes = fetchedEpisodes
        if let collectionId = fetched?.collectionId, config.useCollections {
            let loadedCollection = await TMDBService.collection(id: collectionId, config: config)
            guard !Task.isCancelled else { return }
            collection = loadedCollection
        }
    }

    // MARK: - Hero

    private func hero(width: CGFloat) -> some View {
        let height = min(width * 0.5, 460)
        return ZStack(alignment: .bottomLeading) {
            AsyncImage(url: item.background ?? item.poster) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                NuvioTheme.backgroundCard
            }
            .frame(width: width, height: height)
            .clipped()

            LinearGradient(
                stops: [
                    Gradient.Stop(color: NuvioTheme.background.opacity(0), location: 0),
                    Gradient.Stop(color: NuvioTheme.background.opacity(0.25), location: 0.40),
                    Gradient.Stop(color: NuvioTheme.background.opacity(0.65), location: 0.75),
                    Gradient.Stop(color: NuvioTheme.background, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: NuvioSpacing.sm) {
                if let logo = item.logo {
                    AsyncImage(url: logo) { image in
                        image.resizable().aspectRatio(contentMode: .fit)
                    } placeholder: {
                        titleText
                    }
                    .frame(maxWidth: 260, maxHeight: 100, alignment: .leading)
                } else {
                    titleText
                }
                HStack(spacing: NuvioSpacing.sm) {
                    if let year = item.releaseInfo { chip(year) }
                    if let runtime = runtimeText { chip(runtime) }
                    if let age = tmdbAgeRating { chip(age) }
                    if let rating = item.imdbRating { chip("IMDb \(rating)") }
                    if let tmdbRating { chip(String(format: "TMDB %.1f", tmdbRating)) }
                    ForEach(item.genres.prefix(3), id: \.self) { chip($0) }
                }
            }
            .padding(.leading, width < 700 ? 20 : 52)
            .padding(.bottom, NuvioSpacing.lg)
        }
        .frame(height: height)
    }

    private var titleText: some View {
        Text(item.name)
            .font(NuvioFont.inter(size: 28, weight: .semibold))
            .foregroundStyle(NuvioTheme.textPrimary)
            .lineLimit(2)
    }

    private func chip(_ text: String) -> some View {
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

    // MARK: - Play

    @ViewBuilder
    private var playButton: some View {
        if isSeries {
            if let detail, let video = defaultEpisode(detail) {
                NavigationLink {
                    StreamsView(type: "series", videoId: video.id,
                                title: "\(item.name) S\(video.season) E\(video.episode ?? 0)",
                                context: context(for: video))
                } label: {
                    playLabel("Play S\(video.season) E\(video.episode ?? 0)")
                }
                .buttonStyle(.plain)
            }
        } else {
            NavigationLink {
                StreamsView(type: item.type, videoId: item.id, title: item.name,
                            context: context(for: nil))
            } label: {
                playLabel("Play")
            }
            .buttonStyle(.plain)
        }
    }

    private func context(for video: MetaVideo?) -> ProgressContext {
        ProgressContext(contentId: item.id, contentType: isSeries ? "series" : item.type, name: item.name,
                        poster: item.poster, background: item.background, logo: item.logo,
                        videoId: video?.id ?? item.id, season: video?.season, episode: video?.episode)
    }

    private func defaultEpisode(_ detail: MetaDetail) -> MetaVideo? {
        if let id = detail.defaultVideoId, let video = detail.videos.first(where: { $0.id == id }) { return video }
        guard let first = detail.seasons.first else { return nil }
        return detail.episodes(in: first).first
    }

    private func playLabel(_ text: String) -> some View {
        Label(text.localized, systemImage: "play.fill")
            .nuvioText(.button)
            .foregroundStyle(NuvioTheme.onAccent)
            .padding(.horizontal, NuvioSpacing.xl)
            .frame(height: NuvioSize.Button.defaultHeight)
            .background(NuvioTheme.accent, in: RoundedRectangle(cornerRadius: NuvioRadius.button))
    }

    // MARK: - Library

    /// The hero's library toggle ("Add to library" / "Remove from library";
    /// "Added to library" / "Removed from library" confirmation).
    private var libraryButton: some View {
        let saved = library.contains(id: item.id, type: item.type)
        return Button {
            let added = library.toggle(item)
            showNotice(added ? "Added to library" : "Removed from library")
        } label: {
            Label(saved ? "Remove from library" : "Add to library",
                  systemImage: saved ? "bookmark.fill" : "bookmark")
                .nuvioText(.button)
                .foregroundStyle(NuvioTheme.textPrimary)
                .padding(.horizontal, NuvioSpacing.lg)
                .frame(height: NuvioSize.Button.defaultHeight)
                .background(NuvioTheme.backgroundCard, in: RoundedRectangle(cornerRadius: NuvioRadius.button))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(saved ? "Remove from library" : "Add to library")
    }

    /// The confirmation line under the buttons, for 2 s.
    private func showNotice(_ text: String) {
        withAnimation { libraryNotice = text }
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation { libraryNotice = nil }
        }
    }

    // MARK: - Watched

    /// hero_mark_watched / hero_mark_unwatched (movies and other one-item
    /// titles; detail_movie_marked_watched / _unwatched confirmation).
    private var movieWatchedButton: some View {
        let done = watched.isWatched(contentId: item.id)
        return Button {
            if done {
                watched.unmark(keys: [WatchedItem.key(contentId: item.id, season: nil, episode: nil)])
                showNotice("Marked as unwatched")
            } else {
                watched.mark([WatchedItem(contentId: item.id, contentType: item.type, title: item.name,
                                          season: nil, episode: nil, watchedAt: Date())])
                showNotice("Marked as watched")
            }
        } label: {
            Label(done ? "Mark as unwatched" : "Mark as watched",
                  systemImage: done ? "checkmark.circle.fill" : "checkmark.circle")
                .nuvioText(.button)
                .foregroundStyle(NuvioTheme.textPrimary)
                .padding(.horizontal, NuvioSpacing.lg)
                .frame(height: NuvioSize.Button.defaultHeight)
                .background(NuvioTheme.backgroundCard, in: RoundedRectangle(cornerRadius: NuvioRadius.button))
        }
        .buttonStyle(.plain)
    }

    private func isWatched(_ video: MetaVideo) -> Bool {
        watched.isWatched(contentId: item.id, season: video.season, episode: video.episode)
    }

    private func watchedKey(_ video: MetaVideo) -> String {
        WatchedItem.key(contentId: item.id, season: video.season, episode: video.episode)
    }

    private func watchedItem(_ video: MetaVideo) -> WatchedItem {
        WatchedItem(contentId: item.id, contentType: "series", title: item.name,
                    season: video.season, episode: video.episode, watchedAt: Date())
    }

    /// Only episodes that have aired can be marked in bulk (an unknown
    /// release date counts as aired).
    private func hasAired(_ video: MetaVideo) -> Bool {
        guard let released = video.released, let date = ThisWeekModel.parseDate(released) else { return true }
        return date <= Date()
    }

    /// toggleEpisodeWatched.
    private func toggleWatched(_ video: MetaVideo) {
        guard video.episode != nil else { return }
        if isWatched(video) {
            watched.unmark(keys: [watchedKey(video)])
            showNotice("Episode marked as unwatched")
        } else {
            watched.mark([watchedItem(video)])
            showNotice("Episode marked as watched")
        }
    }

    /// markPreviousEpisodesWatched: every aired episode before this one in
    /// its season.
    private func markPrevious(_ video: MetaVideo, in detail: MetaDetail) {
        let previous = detail.episodes(in: video.season).filter { other in
            guard let number = other.episode, let target = video.episode else { return false }
            return number < target && hasAired(other)
        }
        let marked = watched.mark(previous.map { watchedItem($0) })
        showNotice(marked == 0 ? "All previous episodes already watched"
                               : "Previous episodes marked as watched: \(marked)")
    }

    /// markSeasonWatched / markSeasonUnwatched.
    private func markSeason(_ number: Int, watchedState: Bool, in detail: MetaDetail) {
        let numbered = detail.episodes(in: number).filter { $0.episode != nil }
        if watchedState {
            let marked = watched.mark(numbered.filter { hasAired($0) }.map { watchedItem($0) })
            showNotice(marked == 0 ? "All episodes already watched" : "Episodes marked as watched: \(marked)")
        } else {
            let removed = watched.unmark(keys: numbered.map { watchedKey($0) })
            showNotice(removed == 0 ? "No watched episodes in this season" : "Episodes marked as unwatched: \(removed)")
        }
    }

    /// markPreviousSeasonsWatched: every aired episode of the seasons
    /// before this one (Specials left out).
    private func markPreviousSeasons(before number: Int, in detail: MetaDetail) {
        let earlier = detail.videos.filter { $0.season > 0 && $0.season < number && $0.episode != nil && hasAired($0) }
        let marked = watched.mark(earlier.map { watchedItem($0) })
        showNotice(marked == 0 ? "All previous seasons already watched" : "Episodes marked as watched: \(marked)")
    }

    // MARK: - Seasons + episodes

    private func episodes(_ detail: MetaDetail) -> some View {
        VStack(alignment: .leading, spacing: NuvioSpacing.md) {
            let current = season ?? detail.defaultSeason ?? 1
            HStack(spacing: NuvioSpacing.sm) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: NuvioSpacing.sm) {
                        ForEach(detail.seasons, id: \.self) { number in
                            let selected = number == (season ?? detail.defaultSeason)
                            Button {
                                season = number
                            } label: {
                                Text(number == 0 ? "Specials" : "Season \(number)")
                                    .nuvioText(.button)
                                    .foregroundStyle(selected ? NuvioTheme.onAccent : NuvioTheme.textPrimary)
                                    .padding(.horizontal, NuvioSpacing.lg)
                                    .padding(.vertical, NuvioSpacing.sm)
                                    .background(selected ? NuvioTheme.accent : NuvioTheme.backgroundCard,
                                                in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                seasonMenu(current, in: detail)
            }
            ForEach(detail.episodes(in: current)) { video in
                NavigationLink {
                    StreamsView(type: "series", videoId: video.id,
                                title: "\(item.name) S\(video.season) E\(video.episode ?? 0)",
                                context: context(for: video))
                } label: {
                    episodeRow(video)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if video.episode != nil {
                        Button {
                            toggleWatched(video)
                        } label: {
                            Label(isWatched(video) ? "Mark as unwatched" : "Mark as watched",
                                  systemImage: isWatched(video) ? "eye.slash" : "checkmark.circle")
                        }
                        if (video.episode ?? 0) > 1 {
                            Button {
                                markPrevious(video, in: detail)
                            } label: {
                                Label("Mark previous in this season as watched", systemImage: "checkmark.circle")
                            }
                        }
                    }
                }
            }
        }
    }

    /// The season's watched actions (EpisodeOptionsOverlay.kt season items).
    private func seasonMenu(_ number: Int, in detail: MetaDetail) -> some View {
        let numbered = detail.episodes(in: number).filter { $0.episode != nil }
        let allWatched = !numbered.isEmpty && numbered.allSatisfy { isWatched($0) }
        return Menu {
            Button {
                markSeason(number, watchedState: !allWatched, in: detail)
            } label: {
                Label(allWatched ? "Mark season as unwatched" : "Mark season as watched",
                      systemImage: allWatched ? "eye.slash" : "checkmark.circle")
            }
            if number > 1 {
                Button {
                    markPreviousSeasons(before: number, in: detail)
                } label: {
                    Label("Mark previous seasons as watched", systemImage: "checkmark.circle")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(NuvioTheme.textPrimary)
                .frame(width: 36, height: 36)
                .background(NuvioTheme.backgroundCard, in: Circle())
        }
        .accessibilityLabel("Season options")
    }

    /// The episode's TMDB data while the Episodes field is on
    /// (fetchEpisodeEnrichment; the addon's release date is kept).
    private func tmdbEpisode(_ video: MetaVideo) -> TMDBEpisode? {
        guard shownEnrichment != nil, tmdb.useEpisodes, let number = video.episode else { return nil }
        return tmdbEpisodes[TMDBEpisode.key(season: video.season, episode: number)]
    }

    private func episodeRow(_ video: MetaVideo) -> some View {
        let info = tmdbEpisode(video)
        let title = info?.title ?? video.title
        let overview = info?.overview ?? video.overview
        let released = video.released ?? info?.airDate
        return HStack(alignment: .top, spacing: NuvioSpacing.md) {
            AsyncImage(url: info?.thumbnail ?? video.thumbnail) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                NuvioTheme.backgroundCard
            }
            .frame(width: 160, height: 90)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .topTrailing) {
                if isWatched(video) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(NuvioTheme.textPrimary)
                        .shadow(radius: 2)
                        .padding(NuvioSpacing.xs)
                        .accessibilityLabel("Watched")
                }
            }

            VStack(alignment: .leading, spacing: NuvioSpacing.xs) {
                Text("E\(video.episode ?? 0) · \(title)")
                    .nuvioText(.cardTitle)
                    .foregroundStyle(NuvioTheme.textPrimary)
                    .lineLimit(1)
                if let overview {
                    Text(overview)
                        .nuvioText(.metadata)
                        .foregroundStyle(NuvioTheme.textSecondary)
                        .lineLimit(2)
                }
                if let released {
                    Text(String(released.prefix(10)))
                        .nuvioText(.metadata)
                        .foregroundStyle(NuvioTheme.textTertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - TMDB enrichment

extension MetaDetailsView {
    /// Runtime: TMDB minutes with Details on (enrichMeta useDetails), else
    /// the addon's runtime text.
    fileprivate var runtimeText: String? {
        if let minutes = shownEnrichment?.runtimeMinutes, minutes > 0, tmdb.useDetails { return "\(minutes) min" }
        return detail?.runtime
    }

    fileprivate var tmdbAgeRating: String? {
        guard tmdb.useDetails else { return nil }
        return shownEnrichment?.ageRating
    }

    /// The TMDB score, shown next to IMDb (MetaDetailsUiState.tmdbRating).
    fileprivate var tmdbRating: Double? {
        guard tmdb.useBasicInfo else { return nil }
        return shownEnrichment?.rating
    }

    /// Status, countries and original language (Details group).
    fileprivate var tmdbInfoLine: String? {
        guard tmdb.useDetails, let enrichment = shownEnrichment else { return nil }
        var parts: [String] = []
        if let status = enrichment.status { parts.append(status) }
        if !enrichment.countries.isEmpty { parts.append(enrichment.countries.joined(separator: ", ")) }
        if let language = enrichment.language { parts.append(language.uppercased()) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "Director: ..." for movies, "Creator: ..." for series, else
    /// "Writer: ..." (Credits group).
    fileprivate var tmdbCrewLine: String? {
        guard tmdb.useCredits, let enrichment = shownEnrichment else { return nil }
        if enrichment.isSeries, !enrichment.creators.isEmpty {
            return "Creator: " + enrichment.creators.prefix(3).joined(separator: ", ")
        }
        if !enrichment.isSeries, !enrichment.directors.isEmpty {
            return "Director: " + enrichment.directors.prefix(3).joined(separator: ", ")
        }
        if !enrichment.writers.isEmpty {
            return "Writer: " + enrichment.writers.prefix(3).joined(separator: ", ")
        }
        return nil
    }

    fileprivate var tmdbPeople: [TMDBPerson] {
        guard tmdb.useCredits, let enrichment = shownEnrichment else { return [] }
        return Array(enrichment.people.prefix(30))
    }

    /// Trailer, Production, Network, the collection and More like this.
    @ViewBuilder
    fileprivate var tmdbSections: some View {
        if let enrichment = shownEnrichment {
            if tmdb.useTrailers, !enrichment.trailers.isEmpty {
                trailerSection(Array(enrichment.trailers.prefix(8)))
            }
            if tmdb.useProductions, !enrichment.productionCompanies.isEmpty {
                companySection("Production", enrichment.productionCompanies)
            }
            if tmdb.useNetworks, !enrichment.networks.isEmpty {
                companySection("Network", enrichment.networks)
            }
            if tmdb.useCollections, let collection, !collection.items.isEmpty {
                cardRail(collection.name ?? "Collection", caption: nil, items: collection.items)
            }
            if tmdb.useMoreLikeThis, !enrichment.recommendations.isEmpty {
                cardRail("More like this", caption: "Powered by TMDB", items: enrichment.recommendations)
            }
        }
    }

    fileprivate func sectionTitle(_ text: String) -> some View {
        Text(text.localized)
            .font(NuvioFont.inter(size: 20, weight: .semibold))
            .foregroundStyle(NuvioTheme.textPrimary)
    }

    /// CastSection.kt: round photos with name and role ("Creator and Cast").
    fileprivate func castSection(_ people: [TMDBPerson]) -> some View {
        VStack(alignment: .leading, spacing: NuvioSpacing.md) {
            sectionTitle("Creator and Cast")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: NuvioSpacing.lg) {
                    ForEach(people) { person in
                        VStack(spacing: NuvioSpacing.xs) {
                            AsyncImage(url: person.photo) { image in
                                image.resizable().aspectRatio(contentMode: .fill)
                            } placeholder: {
                                ZStack {
                                    NuvioTheme.backgroundCard
                                    Image(systemName: "person.fill")
                                        .font(.system(size: 26))
                                        .foregroundStyle(NuvioTheme.textTertiary)
                                }
                            }
                            .frame(width: 76, height: 76)
                            .clipShape(Circle())
                            Text(person.name)
                                .nuvioText(.metadata)
                                .foregroundStyle(NuvioTheme.textPrimary)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                            if let role = person.role {
                                Text(role)
                                    .font(NuvioFont.inter(size: 11))
                                    .foregroundStyle(NuvioTheme.textTertiary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(width: 92)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    /// TMDB trailers; a tap opens the video on YouTube.
    fileprivate func trailerSection(_ trailers: [TMDBTrailer]) -> some View {
        VStack(alignment: .leading, spacing: NuvioSpacing.md) {
            sectionTitle("Trailer")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: NuvioSpacing.md) {
                    ForEach(trailers) { trailer in
                        if let url = trailer.url {
                            Link(destination: url) {
                                VStack(alignment: .leading, spacing: NuvioSpacing.xs) {
                                    AsyncImage(url: trailer.thumbnail) { image in
                                        image.resizable().aspectRatio(contentMode: .fill)
                                    } placeholder: {
                                        NuvioTheme.backgroundCard
                                    }
                                    .frame(width: 240, height: 135)
                                    .clipShape(RoundedRectangle(cornerRadius: NuvioRadius.md))
                                    .overlay {
                                        Image(systemName: "play.circle.fill")
                                            .font(.system(size: 36))
                                            .foregroundStyle(NuvioTheme.textPrimary)
                                            .shadow(radius: 3)
                                    }
                                    Text(trailer.name ?? trailer.type ?? "Trailer")
                                        .nuvioText(.metadata)
                                        .foregroundStyle(NuvioTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                .frame(width: 240, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    /// CompanyLogosSection.kt: logos on a light tile, the name when there
    /// is no logo.
    fileprivate func companySection(_ title: String, _ companies: [TMDBCompany]) -> some View {
        VStack(alignment: .leading, spacing: NuvioSpacing.md) {
            sectionTitle(title)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: NuvioSpacing.md) {
                    ForEach(companies) { company in
                        companyTile(company)
                    }
                }
            }
        }
    }

    @ViewBuilder
    fileprivate func companyTile(_ company: TMDBCompany) -> some View {
        if let logo = company.logo {
            AsyncImage(url: logo) { image in
                image.resizable().aspectRatio(contentMode: .fit)
            } placeholder: {
                Text(company.name)
                    .nuvioText(.metadata)
                    .foregroundStyle(NuvioTheme.onAccent)
                    .lineLimit(2)
            }
            .padding(NuvioSpacing.sm)
            .frame(width: 128, height: 60)
            .background(NuvioTheme.accent, in: RoundedRectangle(cornerRadius: NuvioRadius.sm))
            .accessibilityLabel(company.name)
        } else {
            Text(company.name)
                .nuvioText(.metadata)
                .foregroundStyle(NuvioTheme.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(NuvioSpacing.sm)
                .frame(width: 128, height: 60)
                .background(NuvioTheme.backgroundCard, in: RoundedRectangle(cornerRadius: NuvioRadius.sm))
        }
    }

    /// Landscape backdrop cards (fetchMoreLikeThis / fetchMovieCollection
    /// use PosterShape.LANDSCAPE); each opens its details.
    fileprivate func cardRail(_ title: String, caption: String?, items: [MetaPreview]) -> some View {
        VStack(alignment: .leading, spacing: NuvioSpacing.md) {
            HStack(alignment: .firstTextBaseline, spacing: NuvioSpacing.sm) {
                sectionTitle(title)
                if let caption {
                    Text(caption.localized)
                        .nuvioText(.metadata)
                        .foregroundStyle(NuvioTheme.textTertiary)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: NuvioSpacing.md) {
                    ForEach(items) { card in
                        NavigationLink {
                            MetaDetailsView(preview: card)
                        } label: {
                            VStack(alignment: .leading, spacing: NuvioSpacing.xs) {
                                AsyncImage(url: card.background ?? card.poster) { image in
                                    image.resizable().aspectRatio(contentMode: .fill)
                                } placeholder: {
                                    NuvioTheme.backgroundCard
                                }
                                .frame(width: 240, height: 135)
                                .clipShape(RoundedRectangle(cornerRadius: NuvioRadius.md))
                                Text(card.name)
                                    .nuvioText(.metadata)
                                    .foregroundStyle(NuvioTheme.textPrimary)
                                    .lineLimit(1)
                                if let year = card.releaseInfo {
                                    Text(year)
                                        .font(NuvioFont.inter(size: 11))
                                        .foregroundStyle(NuvioTheme.textTertiary)
                                }
                            }
                            .frame(width: 240, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

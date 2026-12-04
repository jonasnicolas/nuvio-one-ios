import SwiftUI

/// Movie / show details (the source's MetaDetailsScreen: HeroSection, then
/// SeasonTabs + episode list). Meta comes from the first addon whose `meta`
/// resource matches (Cinemeta by default). "Play" opens the stream list for
/// the movie, or for the default episode of a series.
struct MetaDetailsView: View {
    let preview: MetaPreview

    @State private var detail: MetaDetail?
    @State private var loadFailed = false
    @State private var season: Int?
    @ObservedObject private var library = LibraryStore.shared
    @State private var libraryNotice: String?

    private var item: MetaPreview { detail?.preview ?? preview }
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
                        if let cast = detail?.cast, !cast.isEmpty {
                            Text("Cast: " + cast.prefix(6).joined(separator: ", "))
                                .nuvioText(.metadata)
                                .foregroundStyle(NuvioTheme.textTertiary)
                        }
                        if let detail, !detail.seasons.isEmpty {
                            episodes(detail)
                        }
                        if loadFailed {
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
        let loaded = await AddonClient.meta(type: preview.type, id: preview.id,
                                            addons: AddonStore.shared.enabledAddons)
        detail = loaded
        loadFailed = loaded == nil
        if season == nil { season = loaded?.defaultSeason }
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
                    if let runtime = detail?.runtime { chip(runtime) }
                    if let rating = item.imdbRating { chip("IMDb \(rating)") }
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
        Label(text, systemImage: "play.fill")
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
            withAnimation { libraryNotice = added ? "Added to library" : "Removed from library" }
            Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                withAnimation { libraryNotice = nil }
            }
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

    // MARK: - Seasons + episodes

    private func episodes(_ detail: MetaDetail) -> some View {
        VStack(alignment: .leading, spacing: NuvioSpacing.md) {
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
            ForEach(detail.episodes(in: season ?? detail.defaultSeason ?? 1)) { video in
                NavigationLink {
                    StreamsView(type: "series", videoId: video.id,
                                title: "\(item.name) S\(video.season) E\(video.episode ?? 0)",
                                context: context(for: video))
                } label: {
                    episodeRow(video)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func episodeRow(_ video: MetaVideo) -> some View {
        HStack(alignment: .top, spacing: NuvioSpacing.md) {
            AsyncImage(url: video.thumbnail) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                NuvioTheme.backgroundCard
            }
            .frame(width: 160, height: 90)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: NuvioSpacing.xs) {
                Text("E\(video.episode ?? 0) · \(video.title)")
                    .nuvioText(.cardTitle)
                    .foregroundStyle(NuvioTheme.textPrimary)
                    .lineLimit(1)
                if let overview = video.overview {
                    Text(overview)
                        .nuvioText(.metadata)
                        .foregroundStyle(NuvioTheme.textSecondary)
                        .lineLimit(2)
                }
                if let released = video.released {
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

import Combine
import SwiftUI

/// Stream list for one movie or episode (the source's StreamScreen): every
/// enabled addon whose `stream` resource matches is queried in parallel,
/// results appear per addon as they arrive, grouped in addon order, with a
/// source chip row ("All" + one per addon). Streams are de-duplicated by
/// infoHash:fileIdx / url.
@MainActor
final class StreamsViewModel: ObservableObject {
    struct StreamGroup: Identifiable {
        let addonID: String
        let addonName: String
        let order: Int
        var streams: [AddonStream]
        var id: String { addonID }
    }

    @Published var groups: [StreamGroup] = []
    @Published var pending = 0
    @Published var filter: String?
    /// Info hashes TorBox reports as cached (checked once streams arrive).
    @Published var cached = Set<String>()
    @Published var cacheChecked = false
    /// Every addon has answered and the TorBox cache check is done (plugins
    /// may still be running); auto-select picks from here.
    @Published var addonsDone = false
    /// Addons and plugins have all answered.
    @Published var finished = false

    private var seen = Set<String>()
    /// Bumped by `reset()`, so answers for the previous episode are dropped.
    private var generation = 0

    /// Clears the list before loading another episode (Up Next).
    func reset() {
        generation += 1
        groups = []
        pending = 0
        filter = nil
        cached = []
        cacheChecked = false
        addonsDone = false
        finished = false
        seen = []
    }

    /// Auto-select (StreamAutoPlaySelector.kt selectAutoPlayStream,
    /// FIRST_STREAM, and selectBingeGroupMatch): the same binge group first,
    /// then the first stream of the same addon, then the first stream in
    /// list order. Playable: a direct link, or a torrent TorBox has cached
    /// (not-cached / unchecked torrents are skipped, as in isPlayable).
    func autoPlayCandidate(preferredBingeGroup: String?, preferredAddon: String?) -> AddonStream? {
        let playable = groups.flatMap { group in group.streams }.filter { stream in isAutoPlayable(stream) }
        if let group = preferredBingeGroup?.trimmingCharacters(in: .whitespaces), !group.isEmpty,
           let match = playable.first(where: { $0.bingeGroup == group }) {
            return match
        }
        if let addon = preferredAddon, let match = playable.first(where: { $0.addonName == addon }) {
            return match
        }
        return playable.first
    }

    private func isAutoPlayable(_ stream: AddonStream) -> Bool {
        if stream.url != nil { return true }
        if let hash = stream.infoHash { return TorBox.isLinked && cached.contains(hash) }
        return false
    }

    var visibleGroups: [StreamGroup] {
        guard let filter else { return groups }
        return groups.filter { $0.addonID == filter }
    }

    func load(type: String, videoId: String) async {
        guard groups.isEmpty, pending == 0, !finished else { return }
        let generation = self.generation
        await AddonStore.shared.load()
        guard generation == self.generation else { return }
        let addons = AddonStore.shared.enabledAddons.enumerated().filter {
            $0.element.manifest?.supports(resource: "stream", type: type, id: videoId) == true
        }
        pending = addons.count
        await withTaskGroup(of: (Int, String, String, [AddonStream]).self) { group in
            for (order, addon) in addons {
                group.addTask {
                    (order, addon.id, addon.displayName,
                     await AddonClient.streams(type: type, videoId: videoId, addon: addon))
                }
            }
            for await (order, id, name, streams) in group {
                guard generation == self.generation else { continue }
                pending -= 1
                let fresh = streams.filter { seen.insert($0.dedupeKey).inserted }
                guard !fresh.isEmpty else { continue }
                groups.append(StreamGroup(addonID: id, addonName: name, order: order, streams: fresh))
                groups.sort { $0.order < $1.order }
            }
        }
        guard generation == self.generation else { return }
        await checkTorBoxCache()
        guard generation == self.generation else { return }
        addonsDone = true
        await runPlugins(type: type, videoId: videoId, generation: generation)
        guard generation == self.generation else { return }
        finished = true
    }

    /// Plugin providers after the addons (the source's group order: addons
    /// in install order, then plugin groups as they arrive). getStreams
    /// takes a TMDB id: from the metadata (Cinemeta's moviedb_id), else a
    /// TMDB lookup when a key is set in Settings > TMDB (or Plugins).
    private func runPlugins(type: String, videoId: String, generation: Int) async {
        let plugins = PluginStore.shared
        guard plugins.enabled, !plugins.scrapers.filter(\.enabled).isEmpty else { return }
        let parts = videoId.split(separator: ":").map(String.init)
        var contentId = parts.first ?? videoId
        var season: Int?, episode: Int?
        if parts.count >= 3, let s = Int(parts[parts.count - 2]), let e = Int(parts[parts.count - 1]) {
            season = s; episode = e
            contentId = parts.dropLast(2).joined(separator: ":")
        }
        for prefix in ["tmdb:", "movie:", "series:"] where contentId.hasPrefix(prefix) {
            contentId = String(contentId.dropFirst(prefix.count))
        }
        var tmdbId: String? = !contentId.isEmpty && contentId.allSatisfy(\.isNumber) ? contentId : nil
        if tmdbId == nil, contentId.hasPrefix("tt") {
            tmdbId = await AddonClient.meta(type: type, id: contentId, addons: AddonStore.shared.enabledAddons)?.tmdbId
            if tmdbId == nil { tmdbId = await TMDB.find(imdbId: contentId, key: plugins.tmdbKey, series: type != "movie") }
        }
        guard let tmdbId, generation == self.generation else { return }
        pending += 1
        var arrival = 0
        await plugins.run(tmdbId: tmdbId, type: type, season: season, episode: episode) { [weak self] label, streams in
            guard let self, generation == self.generation else { return }
            let fresh = streams.filter { self.seen.insert($0.dedupeKey).inserted }
            guard !fresh.isEmpty else { return }
            arrival += 1
            if let index = self.groups.firstIndex(where: { $0.addonID == "plugin:" + label }) {
                self.groups[index].streams += fresh
            } else {
                self.groups.append(StreamGroup(addonID: "plugin:" + label, addonName: label,
                                               order: 10_000 + arrival, streams: fresh))
                self.groups.sort { $0.order < $1.order }
            }
        }
        if generation == self.generation { pending -= 1 }
    }

    /// TorBox cache check for every torrent stream; cached ones sort first
    /// in each group and get a "Cached" badge.
    private func checkTorBoxCache() async {
        guard TorBox.isLinked else { return }
        let hashes = Array(Set(groups.flatMap { $0.streams.compactMap(\.infoHash) }))
        guard !hashes.isEmpty else { return }
        cached = await TorBox.cachedHashes(hashes)
        cacheChecked = true
        for index in groups.indices {
            let streams = groups[index].streams
            let first = streams.filter { $0.url != nil || ($0.infoHash.map { cached.contains($0) } ?? false) }
            let rest = streams.filter { !($0.url != nil || ($0.infoHash.map { cached.contains($0) } ?? false)) }
            groups[index].streams = first + rest
        }
    }
}

struct StreamsView: View {
    let type: String
    let videoId: String
    let title: String
    var context: ProgressContext? = nil

    /// The episode shown after Up Next moved on from the one opened
    /// (replaces videoId / title / context, so Back still returns to details).
    private struct EpisodeTarget: Equatable {
        let videoId: String
        let title: String
        let context: ProgressContext
        /// The source of the episode before, for auto-select
        /// (StreamAutoPlaySelector.kt preferredBingeGroup).
        let preferredAddon: String?
        let preferredBingeGroup: String?
    }

    private struct NextRequest {
        let episode: NextEpisodeInfo
        let addonName: String?
        let bingeGroup: String?
    }

    @StateObject private var model = StreamsViewModel()
    @ObservedObject private var playerSettings = PlayerSettings.shared
    @State private var playing: PlayableStream?
    @State private var notice: String?
    @State private var target: EpisodeTarget?
    @State private var pendingNext: NextRequest?
    @State private var pendingNotice: String?
    /// Auto-select runs once per episode; after that (Sources, close) the
    /// list stays put.
    @State private var autoPlayHandled = false
    @Environment(\.openURL) private var openURL

    private var activeVideoId: String { target?.videoId ?? videoId }
    private var activeTitle: String { target?.title ?? title }
    private var activeContext: ProgressContext? { target?.context ?? context }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NuvioSpacing.md) {
                if let resume = WatchProgressStore.shared.resumePosition(videoId: activeVideoId) {
                    Label("Resume from \(WatchProgressStore.format(resume))", systemImage: "clock.arrow.circlepath")
                        .nuvioText(.bodyCompact)
                        .foregroundStyle(NuvioTheme.textSecondary)
                }
                chips
                if model.groups.isEmpty {
                    if model.pending > 0 {
                        HStack(spacing: NuvioSpacing.sm) {
                            ProgressView().tint(NuvioTheme.textSecondary)
                            Text("Finding streams…")
                                .nuvioText(.bodyCompact)
                                .foregroundStyle(NuvioTheme.textSecondary)
                        }
                    } else {
                        Text("No streams found. Install a stream addon (for example Torrentio, configured with TorBox) in Settings > Addons.")
                            .nuvioText(.bodyCompact)
                            .foregroundStyle(NuvioTheme.textSecondary)
                    }
                }
                ForEach(model.visibleGroups) { group in
                    Text(group.addonName)
                        .nuvioText(NuvioTextStyle(size: 16, weight: .semibold, lineHeight: 24, tracking: 0.15))
                        .foregroundStyle(NuvioTheme.textPrimary)
                        .padding(.top, NuvioSpacing.sm)
                    ForEach(group.streams) { stream in
                        Button { open(stream) } label: { streamCard(stream) }
                            .buttonStyle(.plain)
                    }
                }
                if model.pending > 0 && !model.groups.isEmpty {
                    ProgressView().tint(NuvioTheme.textSecondary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, NuvioSpacing.lg)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(NuvioTheme.background)
        .navigationTitle(activeTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task(id: activeVideoId) { await model.load(type: type, videoId: activeVideoId) }
        .onChange(of: model.addonsDone) { _, done in
            if done { autoPlayIfWanted(final: false) }
        }
        .onChange(of: model.finished) { _, done in
            if done { autoPlayIfWanted(final: true) }
        }
        .fullScreenCover(item: $playing, onDismiss: { playerClosed() }) { stream in
            StreamPlayerView(
                stream: stream,
                onNextEpisode: { episode in
                    pendingNext = NextRequest(episode: episode, addonName: stream.addonName,
                                              bingeGroup: stream.bingeGroup)
                    playing = nil
                },
                onAutoPlayFailed: { message in
                    pendingNotice = message
                    playing = nil
                }
            )
        }
        .alert("Can't play this stream", isPresented: Binding(
            get: { notice != nil }, set: { if !$0 { notice = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(notice ?? "")
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: NuvioSpacing.sm) {
                chip("All", selected: model.filter == nil) { model.filter = nil }
                ForEach(model.groups) { group in
                    chip(group.addonName, selected: model.filter == group.addonID) { model.filter = group.addonID }
                }
            }
        }
    }

    private func chip(_ text: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text.localized)
                .nuvioText(.button)
                .foregroundStyle(selected ? NuvioTheme.onAccent : NuvioTheme.textPrimary)
                .padding(.horizontal, NuvioSpacing.lg)
                .padding(.vertical, NuvioSpacing.sm)
                .background(selected ? NuvioTheme.accent : NuvioTheme.backgroundCard, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func streamCard(_ stream: AddonStream) -> some View {
        HStack(alignment: .top, spacing: NuvioSpacing.md) {
            VStack(alignment: .leading, spacing: NuvioSpacing.xs) {
                Text(stream.displayTitle)
                    .nuvioText(.cardTitle)
                    .foregroundStyle(NuvioTheme.textPrimary)
                    .lineLimit(3)
                if let subtitle = stream.displaySubtitle {
                    Text(subtitle.localized)
                        .nuvioText(.metadata)
                        .foregroundStyle(NuvioTheme.textSecondary)
                        .lineLimit(6)
                }
                HStack(spacing: NuvioSpacing.sm) {
                    if let size = stream.videoSize {
                        badge(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                    }
                    if stream.url == nil, let hash = stream.infoHash {
                        if model.cached.contains(hash) {
                            badge("Cached")
                        } else if model.cacheChecked {
                            badge("Not cached")
                        } else {
                            badge("Torrent")
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            Text(stream.addonName)
                .nuvioText(.metadata)
                .foregroundStyle(NuvioTheme.textTertiary)
        }
        .padding(NuvioSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NuvioTheme.backgroundCard, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }

    private func badge(_ text: String) -> some View {
        Text(text.localized)
            .font(NuvioFont.inter(size: 11, weight: .semibold))
            .foregroundStyle(NuvioTheme.textPrimary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay { RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.4), lineWidth: 1) }
    }

    // MARK: - Up Next and auto-select

    /// After the player closes: move to the next episode (Up Next), or show
    /// why an auto-selected stream failed (the list is the fallback).
    private func playerClosed() {
        if let request = pendingNext {
            pendingNext = nil
            let video = request.episode.video
            let base = activeContext
            let next = ProgressContext(
                contentId: base?.contentId ?? video.id, contentType: base?.contentType ?? type,
                name: request.episode.seriesName, poster: base?.poster, background: base?.background,
                logo: base?.logo, videoId: video.id, season: video.season, episode: video.episode)
            model.reset()
            autoPlayHandled = false
            target = EpisodeTarget(videoId: video.id,
                                   title: "\(request.episode.seriesName) S\(video.season) E\(video.episode ?? 0)",
                                   context: next, preferredAddon: request.addonName,
                                   preferredBingeGroup: request.bingeGroup)
        }
        if let message = pendingNotice {
            pendingNotice = nil
            notice = message
        }
    }

    /// "Auto-play first source": once the addons have answered, play the
    /// best candidate. With none yet, try again when plugins finish; with none
    /// then, the list stays for a manual pick.
    private func autoPlayIfWanted(final: Bool) {
        guard playerSettings.autoSelectFirstStream, !autoPlayHandled, playing == nil else { return }
        if let pick = model.autoPlayCandidate(preferredBingeGroup: target?.preferredBingeGroup,
                                              preferredAddon: target?.preferredAddon) {
            autoPlayHandled = true
            open(pick, autoSelected: true)
        } else if final {
            autoPlayHandled = true
        }
    }

    private func open(_ stream: AddonStream, autoSelected: Bool = false) {
        let videoId = activeVideoId
        let title = activeTitle
        let context = activeContext
        let resume = WatchProgressStore.shared.resumePosition(videoId: videoId)
        let source = [stream.addonName, stream.displayTitle.replacingOccurrences(of: "\n", with: " ")]
            .joined(separator: " · ")
        if let url = stream.url {
            playing = PlayableStream(url: url, headers: stream.requestHeaders, title: title,
                                     contentType: type, videoId: videoId, progress: context,
                                     resumeMs: resume, sourceName: source,
                                     addonName: stream.addonName, bingeGroup: stream.bingeGroup,
                                     autoSelected: autoSelected)
        } else if stream.infoHash != nil {
            guard TorBox.isLinked else {
                notice = "Torrent streams play through TorBox. Link your TorBox account in Settings > TorBox, then try again."
                return
            }
            let parts = videoId.split(separator: ":")
            let season = parts.count >= 3 ? Int(parts[parts.count - 2]) : nil
            let episode = parts.count >= 3 ? Int(parts[parts.count - 1]) : nil
            // The player opens at once and shows progress while TorBox
            // prepares the link (the longest wait).
            playing = PlayableStream(url: nil, headers: [:], title: title,
                                     contentType: type, videoId: videoId, progress: context,
                                     resumeMs: resume, sourceName: source,
                                     addonName: stream.addonName, bingeGroup: stream.bingeGroup,
                                     autoSelected: autoSelected,
                                     resolve: { try await TorBox.resolve(stream, season: season, episode: episode) })
        } else if let external = stream.externalUrl {
            openURL(external)
        }
    }
}

struct PlayableStream: Identifiable {
    let id = UUID()
    /// Nil when the link is resolved in the player (`resolve`).
    let url: URL?
    let headers: [String: String]
    let title: String
    var contentType: String? = nil
    var videoId: String? = nil
    var progress: ProgressContext? = nil
    var resumeMs: Int64? = nil
    /// Addon and stream name, shown while loading.
    var sourceName: String? = nil
    /// The addon and binge group it came from: Up Next prefers them for the
    /// next episode (StreamAutoPlaySelector.kt selectBingeGroupMatch).
    var addonName: String? = nil
    var bingeGroup: String? = nil
    /// Picked by "Auto-play first source": on failure the list shows again.
    var autoSelected = false
    var resolve: (() async throws -> URL)? = nil
}

/// The episode after the one playing, for the Up Next card.
struct NextEpisodeInfo: Equatable {
    let video: MetaVideo
    let seriesName: String

    /// "S1 E3 - Title" (season_episode_format, then " - " and the title, as
    /// NextEpisodeEndPromptOverlay.kt nextEpisodeEndPromptLabel).
    var label: String {
        "S\(video.season) E\(video.episode ?? 0) - \(video.title)"
    }
}

/// Port of ui/screens/player/PlayerNextEpisodeRules.kt for the addon player.
enum NextEpisodeRules {
    /// resolveNextEpisode: episodes sorted by season then episode, the one
    /// after the current; with no season (absolute numbering), by episode
    /// alone. An episode that has not aired yet is not offered (hasEpisodeAired).
    static func next(after season: Int?, episode: Int, in videos: [MetaVideo]) -> MetaVideo? {
        let sorted = videos.filter { $0.episode != nil }.sorted { lhs, rhs in
            if lhs.season != rhs.season { return lhs.season < rhs.season }
            return (lhs.episode ?? 0) < (rhs.episode ?? 0)
        }
        let index: Int?
        if let season {
            index = sorted.firstIndex { $0.season == season && $0.episode == episode }
        } else {
            index = sorted.firstIndex { $0.episode == episode }
        }
        guard let index, index + 1 < sorted.count else { return nil }
        let candidate = sorted[index + 1]
        return hasAired(candidate.released) ? candidate : nil
    }

    /// shouldShowNextEpisodeCard without outro data: the source's default
    /// threshold (99% of the duration), or the last 30 s, whichever comes
    /// first, so short credits still get the card. Not for clips under a minute.
    static func shouldShowCard(positionMs: Int64, durationMs: Int64) -> Bool {
        guard durationMs >= 60_000, positionMs > 0, positionMs <= durationMs + 1_000 else { return false }
        let remaining = durationMs - positionMs
        return Double(positionMs) / Double(durationMs) >= 0.99 || remaining <= 30_000
    }

    /// Release dates are ISO 8601 ("2024-05-01T00:00:00.000Z") or a plain
    /// date; unreadable or missing dates count as aired, as in the source.
    static func hasAired(_ raw: String?, now: Date = Date()) -> Bool {
        guard let raw, !raw.isEmpty else { return true }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = formatter.date(from: raw)
        if date == nil {
            formatter.formatOptions = [.withInternetDateTime]
            date = formatter.date(from: raw)
        }
        if date == nil {
            formatter.formatOptions = [.withFullDate]
            date = formatter.date(from: String(raw.prefix(10)))
        }
        guard let date else { return true }
        return Calendar.current.startOfDay(for: date) <= now
    }
}

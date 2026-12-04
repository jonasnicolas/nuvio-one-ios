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

    private var seen = Set<String>()

    var visibleGroups: [StreamGroup] {
        guard let filter else { return groups }
        return groups.filter { $0.addonID == filter }
    }

    func load(type: String, videoId: String) async {
        guard groups.isEmpty, pending == 0 else { return }
        await AddonStore.shared.load()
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
                pending -= 1
                let fresh = streams.filter { seen.insert($0.dedupeKey).inserted }
                guard !fresh.isEmpty else { continue }
                groups.append(StreamGroup(addonID: id, addonName: name, order: order, streams: fresh))
                groups.sort { $0.order < $1.order }
            }
        }
        await checkTorBoxCache()
        await runPlugins(type: type, videoId: videoId)
    }

    /// Plugin providers after the addons (the source's group order: addons
    /// in install order, then plugin groups as they arrive). getStreams
    /// takes a TMDB id: from the metadata (Cinemeta's moviedb_id), else a
    /// TMDB lookup when a key is set in Settings > Plugins.
    private func runPlugins(type: String, videoId: String) async {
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
        guard let tmdbId else { return }
        pending += 1
        var arrival = 0
        await plugins.run(tmdbId: tmdbId, type: type, season: season, episode: episode) { [weak self] label, streams in
            guard let self else { return }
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
        pending -= 1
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

    @StateObject private var model = StreamsViewModel()
    @State private var playing: PlayableStream?
    @State private var notice: String?
    @State private var resolving = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NuvioSpacing.md) {
                if let resume = WatchProgressStore.shared.resumePosition(videoId: videoId) {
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
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task { await model.load(type: type, videoId: videoId) }
        .overlay {
            if resolving {
                ZStack {
                    Color.black.opacity(0.6).ignoresSafeArea()
                    VStack(spacing: NuvioSpacing.md) {
                        ProgressView().controlSize(.large).tint(.white)
                        Text("Getting the link from TorBox…")
                            .nuvioText(.bodyCompact)
                            .foregroundStyle(.white)
                    }
                }
            }
        }
        .fullScreenCover(item: $playing) { stream in
            StreamPlayerView(stream: stream)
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
            Text(text)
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
                    Text(subtitle)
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
        Text(text)
            .font(NuvioFont.inter(size: 11, weight: .semibold))
            .foregroundStyle(NuvioTheme.textPrimary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay { RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.4), lineWidth: 1) }
    }

    private func open(_ stream: AddonStream) {
        if let url = stream.url {
            playing = PlayableStream(url: url, headers: stream.requestHeaders, title: title,
                                     contentType: type, videoId: videoId, progress: context,
                                     resumeMs: WatchProgressStore.shared.resumePosition(videoId: videoId))
        } else if stream.infoHash != nil {
            guard TorBox.isLinked else {
                notice = "Torrent streams play through TorBox. Link your TorBox account in Settings > TorBox, then try again."
                return
            }
            let parts = videoId.split(separator: ":")
            let season = parts.count >= 3 ? Int(parts[parts.count - 2]) : nil
            let episode = parts.count >= 3 ? Int(parts[parts.count - 1]) : nil
            resolving = true
            Task {
                do {
                    let url = try await TorBox.resolve(stream, season: season, episode: episode)
                    playing = PlayableStream(url: url, headers: [:], title: title,
                                             contentType: type, videoId: videoId, progress: context,
                                             resumeMs: WatchProgressStore.shared.resumePosition(videoId: videoId))
                } catch {
                    notice = error.localizedDescription
                }
                resolving = false
            }
        } else if let external = stream.externalUrl {
            openURL(external)
        }
    }
}

struct PlayableStream: Identifiable {
    let id = UUID()
    let url: URL
    let headers: [String: String]
    let title: String
    var contentType: String? = nil
    var videoId: String? = nil
    var progress: ProgressContext? = nil
    var resumeMs: Int64? = nil
}

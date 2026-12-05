import Combine
import SwiftUI

/// Music's "Aurora" look (music/MusicComponents.kt). Music ignores the app
/// theme, like OneTube. Font: the source uses Schibsted Grotesk; the port
/// uses the bundled Inter until that font is added.
enum Aurora {
    static let background = Color(hex: 0x08070B)
    static let backgroundTop = Color(hex: 0x0E0C14)
    static let surface = Color(hex: 0x14111C)
    static let surfaceRaised = Color(hex: 0x1C1826)
    static let border = Color(hex: 0x2A2436)
    static let text = Color(hex: 0xF8F6FF)
    static let textSecondary = Color(hex: 0xA9A4B8)
    static let textMuted = Color(hex: 0x6D677E)
    static let accent = Color(hex: 0xA78BFA)
    static let accentPurple = Color(hex: 0x7C3AED)
    static let accentTeal = Color(hex: 0x5EEAD4)
    static let accentCoral = Color(hex: 0xFB7185)

    /// Gradient pairs, chosen by abs(hash(seed)) % 6.
    static let pairs: [(UInt32, UInt32)] = [
        (0x7C3AED, 0x22D3EE), (0xFB7185, 0xF59E0B), (0x5EEAD4, 0x3B82F6),
        (0xA78BFA, 0xF472B6), (0xF59E0B, 0xEF4444), (0xA3E635, 0x06B6D4),
    ]

    static func pair(_ seed: String) -> (Color, Color) {
        let hash = seed.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }
        let pair = pairs[hash % pairs.count]
        return (Color(hex: pair.0), Color(hex: pair.1))
    }

    /// Background wash: first@0.20 -> background -> second@0.13.
    static func wash(_ seed: String) -> LinearGradient {
        let (a, b) = pair(seed)
        return LinearGradient(colors: [a.opacity(0.20), background, b.opacity(0.13)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        NuvioFont.inter(size: size, weight: weight)
    }
}

/// Square artwork with the Aurora placeholder (first@0.62 -> second@0.40
/// -> #101015, 1 pt white@0.07 border).
struct MusicArtwork: View {
    let url: URL?
    let seed: String
    var corner: CGFloat = 12

    var body: some View {
        let (a, b) = Aurora.pair(seed)
        ZStack {
            LinearGradient(colors: [a.opacity(0.62), b.opacity(0.40), Color(hex: 0x101015)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            AsyncImage(url: url) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Image(systemName: "music.note").font(.title).foregroundStyle(.white.opacity(0.5))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner))
        .overlay(RoundedRectangle(cornerRadius: corner).stroke(Color.white.opacity(0.07), lineWidth: 1))
    }
}

@MainActor
final class MusicHomeModel: ObservableObject {
    @Published var shelves: [MusicShelf] = []
    @Published var isLoading = false
    @Published var results: [MusicItem] = []
    @Published var query = ""
    @Published var searching = false
    private var searchTask: Task<Void, Never>?

    func load() async {
        guard shelves.isEmpty, !isLoading else { return }
        isLoading = true
        shelves = await MusicClient.home()
        isLoading = false
    }

    /// 220 ms debounce (MusicViewModel).
    func queryChanged() {
        searchTask?.cancel()
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else { results = []; searching = false; return }
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            self?.searching = true
            let found = await MusicClient.search(text)
            guard !Task.isCancelled else { return }
            self?.results = found
            self?.searching = false
        }
    }
}

/// Music section: Home / Search / Library tabs, the sources (Local files,
/// WebDAV and Navidrome, in the source's MusicSidebar order, then Spotify
/// import), browse
/// pages, a mini player and the Now Playing screen.
struct MusicView: View {
    enum Tab: String, CaseIterable {
        case home = "Home", search = "Search", library = "Library", local = "Local", webdav = "WebDAV", navidrome = "Navidrome", spotify = "Spotify"

        /// Spotify import is parked (Jonas, no Premium: the Web API stays
        /// blocked). The code stays; flip this to bring the tab back.
        static let spotifyEnabled = false

        /// The tabs the strip shows.
        static var visible: [Tab] { allCases.filter { $0 != .spotify || spotifyEnabled } }
    }

    @StateObject private var model = MusicHomeModel()
    @ObservedObject private var player = MusicPlayer.shared
    @State private var tab: Tab = .home
    @State private var showNowPlaying = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Aurora.background.ignoresSafeArea()
                Aurora.wash("music").ignoresSafeArea()
                VStack(spacing: 0) {
                    tabStrip
                    switch tab {
                    case .home: home
                    case .search: search
                    case .library: MusicLibraryView()
                    case .local: LocalMusicView()
                    case .webdav: WebDavView()
                    case .navidrome: NavidromeView()
                    case .spotify: SpotifyView()
                    }
                }
                if player.current != nil {
                    MiniPlayer { showNowPlaying = true }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: MusicItem.self) { item in
                MusicPageView(item: item)
            }
            .navigationDestination(for: SavedPlaylistRoute.self) { route in
                SavedPlaylistView(playlistId: route.id)
            }
            .fullScreenCover(isPresented: $showNowPlaying) { NowPlayingView() }
            .task { await model.load() }
        }
    }

    private var tabStrip: some View {
        HStack(spacing: 8) {
            Text("Music")
                .font(Aurora.font(26, .bold))
                .foregroundStyle(Aurora.text)
                .padding(.trailing, 12)
            // Scrolls when the tabs don't fit (portrait iPhone).
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Tab.visible, id: \.self) { item in
                        Button {
                            tab = item
                        } label: {
                            Text(item.rawValue)
                                .font(Aurora.font(14, tab == item ? .semibold : .regular))
                                .foregroundStyle(tab == item ? Aurora.background : Aurora.text)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(tab == item ? Aurora.accent : Aurora.surfaceRaised, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 14)
    }

    private var home: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if model.isLoading && model.shelves.isEmpty {
                    ProgressView().tint(Aurora.textSecondary).frame(maxWidth: .infinity).padding(40)
                } else if model.shelves.isEmpty {
                    Text("Couldn't load music right now.")
                        .font(Aurora.font(14)).foregroundStyle(Aurora.textSecondary).padding(26)
                }
                ForEach(model.shelves) { shelf in
                    MusicShelfRow(shelf: shelf)
                }
            }
            .padding(.bottom, 110)
        }
    }

    private var search: some View {
        VStack(spacing: 0) {
            TextField("", text: $model.query, prompt: Text("Songs, artists, albums, playlists").foregroundStyle(Aurora.textMuted))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(Aurora.text)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(Aurora.surfaceRaised, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 26)
                .onChange(of: model.query) { _, _ in model.queryChanged() }
            if model.searching && model.results.isEmpty {
                ProgressView().tint(Aurora.textSecondary).padding()
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.results) { item in
                        MusicRow(item: item, queue: model.results.filter(\.isPlayable), source: "Search")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 110)
            }
        }
    }
}

/// A titled carousel of 154 pt cards (MusicComponents card: padding 6,
/// card corner 14, art corner 12, title 14 SemiBold, subtitle 10.5).
struct MusicShelfRow: View {
    let shelf: MusicShelf

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(shelf.title)
                .font(Aurora.font(18, .bold))
                .foregroundStyle(Aurora.text)
                .padding(.horizontal, 26)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(shelf.items) { item in
                        MusicCard(item: item, queue: shelf.items.filter(\.isPlayable), source: shelf.title)
                    }
                }
                .padding(.horizontal, 26)
            }
        }
    }
}

struct MusicCard: View {
    let item: MusicItem
    let queue: [MusicItem]
    let source: String

    var body: some View {
        MusicItemLink(item: item, queue: queue, source: source) {
            VStack(alignment: .leading, spacing: 6) {
                MusicArtwork(url: item.thumbnail, seed: item.title, corner: item.kind == .artist ? 71 : 12)
                    .frame(width: 142, height: item.kind == .video ? 80 : 142)
                Text(item.title)
                    .font(Aurora.font(14, .semibold))
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
                Text(item.subtitle ?? " ")
                    .font(Aurora.font(10.5))
                    .foregroundStyle(Aurora.textSecondary)
                    .lineLimit(1)
            }
            .padding(6)
            .frame(width: 154, alignment: .leading)
            .background(Aurora.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

/// A song / video row: thumbnail, title, subtitle, duration; context menu
/// Play next / Start radio / Like.
struct MusicRow: View {
    let item: MusicItem
    let queue: [MusicItem]
    let source: String
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var library = MusicLibrary.shared

    var body: some View {
        MusicItemLink(item: item, queue: queue, source: source) {
            HStack(spacing: 12) {
                MusicArtwork(url: item.thumbnail, seed: item.title, corner: item.kind == .artist ? 24 : 8)
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(Aurora.font(15, .medium))
                        .foregroundStyle(player.current?.id == item.id ? Aurora.accent : Aurora.text)
                        .lineLimit(1)
                    Text(item.subtitle ?? "")
                        .font(Aurora.font(12))
                        .foregroundStyle(Aurora.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                if library.isLiked(item) {
                    Image(systemName: "heart.fill").font(.caption).foregroundStyle(Aurora.accentCoral)
                }
                DownloadMark(item: item)
                if let duration = item.duration {
                    Text(duration).font(Aurora.font(12)).foregroundStyle(Aurora.textMuted)
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .contextMenu {
            if item.isPlayable {
                Button("Play next") { player.playNext(item) }
                // WebDAV and local files have no YouTube radio.
                if !item.isWebDav && !item.isLocalFile {
                    Button("Start radio") { player.startRadio(from: item) }
                }
                Button(library.isLiked(item) ? "Remove from Liked" : "Like") { library.toggleLike(item) }
                // Local files are already on the device.
                if !item.isLocalFile {
                    if MusicDownloads.shared.isDownloaded(item) {
                        Button("Remove download", role: .destructive) { MusicDownloads.shared.remove(item) }
                    } else {
                        Button("Download") { MusicDownloads.shared.download([item]) }
                    }
                }
            }
        }
    }
}

/// Plays a track (with its list as the queue) or opens an album / artist /
/// playlist page.
struct MusicItemLink<Content: View>: View {
    let item: MusicItem
    let queue: [MusicItem]
    let source: String
    @ViewBuilder let label: () -> Content

    var body: some View {
        if item.isPlayable {
            Button {
                let list = queue.isEmpty ? [item] : queue
                MusicPlayer.shared.play(list, startAt: list.firstIndex { $0.id == item.id } ?? 0, from: source)
            } label: { label() }
            .buttonStyle(.plain)
        } else {
            NavigationLink(value: item) { label() }
                .buttonStyle(.plain)
        }
    }
}

/// Album / playlist / artist page.
struct MusicPageView: View {
    let item: MusicItem
    @State private var page: MusicPage?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Aurora.background.ignoresSafeArea()
            Aurora.wash(item.title).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left").font(.title3.weight(.semibold)).foregroundStyle(Aurora.text)
                    }
                    .buttonStyle(.plain)
                    header
                    if let page {
                        ForEach(page.tracks) { track in
                            MusicRow(item: track, queue: page.tracks, source: page.title)
                        }
                        ForEach(page.shelves) { shelf in
                            MusicShelfRow(shelf: shelf).padding(.horizontal, -26)
                        }
                    } else if failed {
                        Text("Couldn't load this page.").font(Aurora.font(14)).foregroundStyle(Aurora.textSecondary)
                    } else {
                        ProgressView().tint(Aurora.textSecondary)
                    }
                }
                .padding(.horizontal, 26)
                .padding(.top, 12)
                .padding(.bottom, 110)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            guard page == nil, let browseId = item.browseId else { failed = item.browseId == nil; return }
            page = await MusicClient.page(browseId: browseId)
            failed = page == nil
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 20) {
            MusicArtwork(url: MusicClient.resized(page?.thumbnail ?? item.thumbnail, 600), seed: item.title,
                         corner: item.kind == .artist ? 106 : 14)
                .frame(width: 212, height: 212)
            VStack(alignment: .leading, spacing: 8) {
                Text(item.kind.rawValue.uppercased())
                    .font(Aurora.font(10, .semibold)).tracking(1.8).foregroundStyle(Aurora.accentTeal)
                Text(page?.title ?? item.title)
                    .font(Aurora.font(30, .bold)).foregroundStyle(Aurora.text).lineLimit(2)
                if let subtitle = page?.subtitle ?? item.subtitle {
                    Text(subtitle.localized).font(Aurora.font(13)).foregroundStyle(Aurora.textSecondary).lineLimit(2)
                }
                if let tracks = page?.tracks, !tracks.isEmpty {
                    HStack(spacing: 10) {
                        pill("Play", "play.fill", filled: true) {
                            MusicPlayer.shared.play(tracks, from: page?.title)
                        }
                        pill("Shuffle", "shuffle", filled: false) {
                            MusicPlayer.shared.play(tracks.shuffled(), from: page?.title)
                        }
                        pill("Download all", "arrow.down.circle", filled: false) {
                            MusicDownloads.shared.download(tracks)
                        }
                    }
                }
            }
        }
    }

    private func pill(_ title: String, _ icon: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title.localized, systemImage: icon)
                .font(Aurora.font(14, .semibold))
                .foregroundStyle(filled ? Aurora.background : Aurora.text)
                .padding(.horizontal, 18)
                .frame(height: 38)
                .background(filled ? Aurora.text : Aurora.surfaceRaised, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct MusicLibraryView: View {
    @ObservedObject private var library = MusicLibrary.shared

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                DownloadsSection()
                if !library.playlists.isEmpty {
                    SavedPlaylistsSection().padding(.top, 14)
                }
                section("Liked songs", library.liked)
                section("Recently played", Array(library.recent.prefix(100)))
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 110)
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [MusicItem]) -> some View {
        HStack {
            Text(title.localized).font(Aurora.font(18, .bold)).foregroundStyle(Aurora.text)
            Spacer()
            if !items.isEmpty {
                Button("Play all") { MusicPlayer.shared.play(items, from: title) }
                    .font(Aurora.font(13, .semibold)).foregroundStyle(Aurora.accent)
            }
        }
        .padding(.top, 14)
        if items.isEmpty {
            Text(title == "Liked songs" ? "Long-press a song and tap Like." : "Songs you play show up here.")
                .font(Aurora.font(13)).foregroundStyle(Aurora.textMuted)
        }
        ForEach(items) { item in
            MusicRow(item: item, queue: items, source: title)
        }
    }
}

/// Mini player bar (art, title, artist, play/pause, next); tap opens Now
/// Playing.
struct MiniPlayer: View {
    let open: () -> Void
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        if let item = player.current {
            HStack(spacing: 12) {
                MusicArtwork(url: item.thumbnail, seed: item.title, corner: 8).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(Aurora.font(14, .semibold)).foregroundStyle(Aurora.text).lineLimit(1)
                    Text(item.artist ?? "").font(Aurora.font(12)).foregroundStyle(Aurora.textSecondary).lineLimit(1)
                }
                Spacer()
                if player.isLoading {
                    ProgressView().tint(Aurora.text)
                } else {
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3).foregroundStyle(Aurora.text).frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain)
                }
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").font(.title3).foregroundStyle(Aurora.text).frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
            }
            .padding(10)
            .background(Aurora.surfaceRaised.opacity(0.96), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Aurora.border, lineWidth: 1))
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
        }
    }
}

/// Now Playing (MusicNowPlayingScreen.kt): aurora wash, "NOW PLAYING"
/// header, art (corner 20), "PLAYING FROM" in teal, title, artist, chips
/// (Like, Radio, Shuffle, Repeat), seek bar, transport (42 / 50 / 42),
/// Up next.
struct NowPlayingView: View {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var library = MusicLibrary.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var scrub: Double?
    /// Tabs under the controls (the source's Lyrics / Up next / Info).
    @State private var panel: Panel = .upNext
    @State private var lyrics: Lyrics?
    @State private var lyricsLoading = false

    enum Panel { case lyrics, upNext }

    var body: some View {
        ZStack {
            Aurora.background.ignoresSafeArea()
            Aurora.wash(player.current?.title ?? "music").ignoresSafeArea()
            LinearGradient(colors: [Aurora.background.opacity(0.33), Aurora.background.opacity(0.8), Aurora.background],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 14) {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.down").font(.title3.weight(.semibold)).foregroundStyle(Aurora.text)
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Text("NOW PLAYING").font(Aurora.font(11, .semibold)).tracking(2.4).foregroundStyle(Aurora.textSecondary)
                    Spacer()
                    Color.clear.frame(width: 34, height: 34)
                }
                if sizeClass == .compact {
                    ScrollView { VStack(spacing: 20) { art; controls; panels } }
                } else {
                    HStack(alignment: .top, spacing: 36) {
                        art.frame(maxWidth: .infinity)
                        ScrollView { VStack(alignment: .leading, spacing: 18) { controls; panels } }
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.horizontal, sizeClass == .compact ? 20 : 40)
            .padding(.vertical, 14)
        }
    }

    private var art: some View {
        MusicArtwork(url: MusicClient.resized(player.current?.thumbnail, 1200), seed: player.current?.title ?? "", corner: 20)
            .frame(width: 300, height: 300)
            .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let from = player.playingFrom {
                Text("PLAYING FROM \(from.uppercased())")
                    .font(Aurora.font(10, .semibold)).tracking(1.8).foregroundStyle(Aurora.accentTeal).lineLimit(1)
            }
            Text(player.current?.title ?? "")
                .font(Aurora.font(32, .bold)).foregroundStyle(Aurora.text).lineLimit(2)
            Text(player.current?.artist ?? "")
                .font(Aurora.font(16)).foregroundStyle(Aurora.textSecondary)
            if let error = player.errorMessage {
                Text(error).font(Aurora.font(12)).foregroundStyle(Aurora.accentCoral)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let item = player.current {
                        chip(library.isLiked(item) ? "Liked" : "Like", library.isLiked(item) ? "heart.fill" : "heart",
                             on: library.isLiked(item)) { library.toggleLike(item) }
                        if !item.isWebDav && !item.isLocalFile {
                            chip("Radio", "dot.radiowaves.left.and.right", on: false) { player.startRadio(from: item) }
                        }
                    }
                    chip(player.shuffle ? "Shuffle on" : "Shuffle", "shuffle", on: player.shuffle) { player.toggleShuffle() }
                    chip(player.repeatMode == .off ? "Repeat" : player.repeatMode == .all ? "Repeat all" : "Repeat one",
                         player.repeatMode == .one ? "repeat.1" : "repeat", on: player.repeatMode != .off) { player.cycleRepeat() }
                }
            }
            VStack(spacing: 4) {
                Slider(value: Binding(get: { scrub ?? player.elapsed }, set: { scrub = $0 }),
                       in: 0...max(player.duration, 1)) { editing in
                    if !editing, let value = scrub { player.seek(to: value); scrub = nil }
                }
                .tint(Aurora.text)
                HStack {
                    Text(Self.time(scrub ?? player.elapsed))
                    Spacer()
                    Text(Self.time(player.duration))
                }
                .font(Aurora.font(10)).foregroundStyle(Color.white.opacity(0.42))
            }
            HStack(spacing: 36) {
                Spacer()
                transport("backward.fill", 42) { player.previous() }
                Button { player.toggle() } label: {
                    ZStack {
                        Circle().fill(Aurora.text).frame(width: 64, height: 64)
                        if player.isLoading {
                            ProgressView().tint(Aurora.background)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 26)).foregroundStyle(Aurora.background)
                        }
                    }
                }
                .buttonStyle(.plain)
                transport("forward.fill", 42) { player.next() }
                Spacer()
            }
        }
    }

    private var panels: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                chip("Lyrics", "quote.bubble", on: panel == .lyrics) { panel = .lyrics }
                chip("Up next", "list.bullet", on: panel == .upNext) { panel = .upNext }
            }
            if panel == .lyrics { lyricsPanel } else { upNext }
        }
        .task(id: player.current?.id) {
            lyrics = nil
            guard let item = player.current else { return }
            lyricsLoading = true
            // Wait briefly for the duration (LRCLIB matches on it).
            for _ in 0..<10 where player.duration == 0 { try? await Task.sleep(nanoseconds: 300_000_000) }
            let loaded = await MusicLyrics.lyrics(for: item, durationSeconds: player.duration)
            if player.current?.id == item.id { lyrics = loaded }
            lyricsLoading = false
        }
    }

    @ViewBuilder
    private var lyricsPanel: some View {
        if let lyrics {
            let active = lyrics.synced ? lyrics.lines.lastIndex { ($0.time ?? 0) <= player.elapsed + 0.3 } : nil
            ScrollViewReader { proxy in
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(lyrics.lines) { line in
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(Aurora.font(lyrics.synced ? 20 : 16, lyrics.synced ? .bold : .regular))
                            .foregroundStyle(!lyrics.synced || line.index == active ? Aurora.text : Aurora.textMuted)
                            .id(line.index)
                            .onTapGesture { if let time = line.time { player.seek(to: time) } }
                    }
                    Text(lyrics.source).font(Aurora.font(11)).foregroundStyle(Aurora.textMuted).padding(.top, 6)
                }
                .onChange(of: active) { _, value in
                    if let value { withAnimation { proxy.scrollTo(value, anchor: .center) } }
                }
            }
        } else if lyricsLoading {
            ProgressView().tint(Aurora.textSecondary)
        } else {
            Text("No lyrics for this song.").font(Aurora.font(13)).foregroundStyle(Aurora.textMuted)
        }
    }

    private var upNext: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !player.upNext.isEmpty {
                Text("Up next").font(Aurora.font(16, .bold)).foregroundStyle(Aurora.text).padding(.top, 6)
            }
            ForEach(player.upNext) { item in
                Button { player.jump(to: item) } label: {
                    HStack(spacing: 12) {
                        MusicArtwork(url: item.thumbnail, seed: item.title, corner: 6).frame(width: 40, height: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(Aurora.font(14, .medium)).foregroundStyle(Aurora.text).lineLimit(1)
                            Text(item.artist ?? "").font(Aurora.font(11.5)).foregroundStyle(Aurora.textSecondary).lineLimit(1)
                        }
                        Spacer()
                        Text(item.duration ?? "").font(Aurora.font(11)).foregroundStyle(Aurora.textMuted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func chip(_ title: String, _ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title.localized, systemImage: icon)
                .font(Aurora.font(12, .semibold))
                .foregroundStyle(on ? Aurora.background : Aurora.text)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(on ? Aurora.accent : Aurora.surfaceRaised, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func transport(_ icon: String, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size * 0.5)).foregroundStyle(Aurora.text)
                .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
    }

    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Music > Navidrome: connect form, then newest albums and playlists.
struct NavidromeView: View {
    @ObservedObject private var server = Navidrome.shared
    @State private var url = ""
    @State private var username = ""
    @State private var password = ""
    @State private var error: String?
    @State private var connecting = false
    @State private var albums: [Navidrome.Album] = []
    @State private var playlists: [Navidrome.Album] = []
    @State private var loading = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if server.isConnected { library } else { form }
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 110)
        }
        .task(id: server.config?.url) { await load() }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect your Navidrome server").font(Aurora.font(18, .bold)).foregroundStyle(Aurora.text)
            Text("Your password isn't stored: only a Subsonic token made from it.")
                .font(Aurora.font(12)).foregroundStyle(Aurora.textSecondary)
            field("https://music.example.com", text: $url, secure: false)
            field("Username", text: $username, secure: false)
            field("Password", text: $password, secure: true)
            if let error { Text(error).font(Aurora.font(12)).foregroundStyle(Aurora.accentCoral) }
            Button {
                connecting = true
                Task {
                    error = await server.connect(url: url, username: username, password: password)
                    if error == nil { password = "" }
                    connecting = false
                }
            } label: {
                Text(connecting ? "Connecting…" : "Connect")
                    .font(Aurora.font(14, .semibold)).foregroundStyle(Aurora.background)
                    .padding(.horizontal, 20).frame(height: 40)
                    .background(Aurora.text, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(connecting || url.isEmpty || username.isEmpty || password.isEmpty)
        }
        .frame(maxWidth: 520, alignment: .leading)
    }

    private func field(_ prompt: String, text: Binding<String>, secure: Bool) -> some View {
        Group {
            if secure {
                SecureField("", text: text, prompt: Text(prompt).foregroundStyle(Aurora.textMuted))
            } else {
                TextField("", text: text, prompt: Text(prompt).foregroundStyle(Aurora.textMuted))
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            }
        }
        .foregroundStyle(Aurora.text)
        .padding(.horizontal, 14).frame(height: 44)
        .background(Aurora.surfaceRaised, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var library: some View {
        HStack {
            Text(server.config?.url ?? "").font(Aurora.font(12)).foregroundStyle(Aurora.textSecondary).lineLimit(1)
            Spacer()
            Button("Disconnect") { server.disconnect() }
                .font(Aurora.font(12, .semibold)).foregroundStyle(Aurora.accentCoral)
        }
        if loading && albums.isEmpty { ProgressView().tint(Aurora.textSecondary) }
        if !albums.isEmpty {
            Text("Newest albums").font(Aurora.font(18, .bold)).foregroundStyle(Aurora.text)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(albums) { album in
                        NavigationLink { NavidromeAlbumView(album: album) } label: { card(album) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
        if !playlists.isEmpty {
            Text("Playlists").font(Aurora.font(18, .bold)).foregroundStyle(Aurora.text)
            ForEach(playlists) { playlist in
                NavigationLink { NavidromeAlbumView(album: playlist) } label: {
                    HStack(spacing: 12) {
                        MusicArtwork(url: playlist.cover, seed: playlist.name, corner: 8).frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(playlist.name).font(Aurora.font(15, .medium)).foregroundStyle(Aurora.text)
                            Text("\(playlist.songCount) songs").font(Aurora.font(12)).foregroundStyle(Aurora.textSecondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func card(_ album: Navidrome.Album) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            MusicArtwork(url: album.cover, seed: album.name, corner: 12).frame(width: 142, height: 142)
            Text(album.name).font(Aurora.font(14, .semibold)).foregroundStyle(Aurora.text).lineLimit(1)
            Text(album.artist).font(Aurora.font(10.5)).foregroundStyle(Aurora.textSecondary).lineLimit(1)
        }
        .padding(6)
        .frame(width: 154, alignment: .leading)
        .background(Aurora.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
    }

    private func load() async {
        guard server.isConnected else { albums = []; playlists = []; return }
        loading = true
        async let newest = server.newestAlbums()
        async let lists = server.playlists()
        albums = await newest
        playlists = await lists
        loading = false
    }
}

struct NavidromeAlbumView: View {
    let album: Navidrome.Album
    @State private var songs: [MusicItem] = []
    @State private var loaded = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Aurora.background.ignoresSafeArea()
            Aurora.wash(album.name).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left").font(.title3.weight(.semibold)).foregroundStyle(Aurora.text)
                    }
                    .buttonStyle(.plain)
                    HStack(alignment: .bottom, spacing: 20) {
                        MusicArtwork(url: album.cover, seed: album.name, corner: 14).frame(width: 180, height: 180)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(album.isPlaylist ? "PLAYLIST" : "ALBUM").font(Aurora.font(10, .semibold)).tracking(1.8)
                                .foregroundStyle(Aurora.accentTeal)
                            Text(album.name).font(Aurora.font(28, .bold)).foregroundStyle(Aurora.text).lineLimit(2)
                            Text(album.artist).font(Aurora.font(13)).foregroundStyle(Aurora.textSecondary)
                            if !songs.isEmpty {
                                HStack(spacing: 10) {
                                    Button("Play") { MusicPlayer.shared.play(songs, from: album.name) }
                                    Button("Shuffle") { MusicPlayer.shared.play(songs.shuffled(), from: album.name) }
                                }
                                .font(Aurora.font(14, .semibold))
                                .foregroundStyle(Aurora.accent)
                            }
                        }
                    }
                    if !loaded { ProgressView().tint(Aurora.textSecondary) }
                    ForEach(songs) { song in
                        MusicRow(item: song, queue: songs, source: album.name)
                    }
                }
                .padding(.horizontal, 26)
                .padding(.top, 12)
                .padding(.bottom, 110)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            guard !loaded else { return }
            songs = await Navidrome.shared.songs(of: album)
            loaded = true
        }
    }
}

/// A row's download state: progress ring while downloading, a check when
/// saved, a warning when it failed.
struct DownloadMark: View {
    let item: MusicItem
    @ObservedObject private var downloads = MusicDownloads.shared

    var body: some View {
        switch downloads.states[item.id] {
        case .done:
            Image(systemName: "arrow.down.circle.fill").font(.caption).foregroundStyle(Aurora.accentTeal)
        case .downloading:
            ProgressView().controlSize(.mini).tint(Aurora.accentTeal)
        case .waiting:
            Image(systemName: "clock").font(.caption).foregroundStyle(Aurora.textMuted)
        case .failed:
            Image(systemName: "exclamationmark.circle").font(.caption).foregroundStyle(Aurora.accentCoral)
        case nil:
            EmptyView()
        }
    }
}

/// Library > Downloaded tracks, with the Wi-Fi-only switch.
struct DownloadsSection: View {
    @ObservedObject private var downloads = MusicDownloads.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Downloaded tracks").font(Aurora.font(18, .bold)).foregroundStyle(Aurora.text)
                Spacer()
                if !downloads.downloaded.isEmpty {
                    Button("Play all") { MusicPlayer.shared.play(downloads.downloaded, from: "Downloads") }
                        .font(Aurora.font(13, .semibold)).foregroundStyle(Aurora.accent)
                }
            }
            .padding(.top, 14)
            Toggle(isOn: $downloads.wifiOnly) {
                Text(downloads.wifiOnly ? "Downloads wait for an unmetered network." : "Downloads can use mobile data.")
                    .font(Aurora.font(12)).foregroundStyle(Aurora.textSecondary)
            }
            .tint(Aurora.accent)
            if downloads.downloaded.isEmpty {
                Text("Long-press a song and tap Download, or use Download all on an album.")
                    .font(Aurora.font(13)).foregroundStyle(Aurora.textMuted)
            } else {
                Text("Downloaded · plays offline").font(Aurora.font(11)).foregroundStyle(Aurora.accentTeal)
            }
            ForEach(downloads.downloaded) { item in
                MusicRow(item: item, queue: downloads.downloaded, source: "Downloads")
            }
        }
    }
}

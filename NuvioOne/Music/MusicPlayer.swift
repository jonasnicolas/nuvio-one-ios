import AVFoundation
import Combine
import MediaPlayer
import UIKit

/// The Music player (the source's MusicPlayer.kt): a queue with shuffle
/// (current track first, original order restored when turned off), repeat
/// off / all / one (one only when a track ends by itself), "previous"
/// restarts after 3 s, and radio autoplay (next RDAMVM) when the queue
/// ends. Background audio with lock-screen / Control Center controls.
///
/// Audio: the source plays a DASH manifest in ExoPlayer with video off.
/// AVPlayer can't read DASH, so the port takes the VISIONOS client's
/// audio-only AAC format (itag 140, a direct URL) and falls back to the
/// HLS manifest.
@MainActor
final class MusicPlayer: ObservableObject {
    static let shared = MusicPlayer()

    enum Repeat: String { case off, all, one }

    @Published private(set) var queue: [MusicItem] = []
    @Published private(set) var index = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var shuffle = false
    @Published private(set) var repeatMode: Repeat = .off
    @Published private(set) var playingFrom: String?
    @Published private(set) var errorMessage: String?

    var current: MusicItem? { queue.indices.contains(index) ? queue[index] : nil }
    var upNext: [MusicItem] { Array(queue.dropFirst(index + 1).prefix(40)) }

    private let player = AVPlayer()
    private var originalQueue: [MusicItem]?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var loadTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var radioSeed: String?
    private var scrobbled = false

    private init() {
        player.automaticallyWaitsToMinimizeStalling = true
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                                                      queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                             object: nil, queue: .main) { [weak self] note in
            let ended = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, let ended, ended === self.player.currentItem else { return }
                self.next(auto: true)
            }
        }
        setupRemoteCommands()
    }

    // MARK: - Queue

    func play(_ items: [MusicItem], startAt: Int = 0, from source: String? = nil) {
        let playable = items.filter(\.isPlayable)
        guard !playable.isEmpty else { return }
        let start = items.indices.contains(startAt)
            ? (playable.firstIndex { $0.id == items[startAt].id } ?? 0) : 0
        queue = playable
        originalQueue = nil
        shuffle = false
        index = start
        playingFrom = source
        radioSeed = nil
        loadCurrent()
    }

    /// Start a radio from one track (RDAMVM + videoId).
    func startRadio(from item: MusicItem) {
        // WebDAV and local files have no YouTube radio.
        guard let videoId = item.videoId, !item.isWebDav, !item.isLocalFile else { return }
        play([item], from: "Radio")
        Task {
            let radio = await MusicClient.radio(videoId: videoId)
            appendUnique(radio)
        }
    }

    func playNext(_ item: MusicItem) {
        guard item.isPlayable else { return }
        if queue.isEmpty { play([item]); return }
        queue.insert(item, at: index + 1)
    }

    func jump(to item: MusicItem) {
        guard let position = queue.firstIndex(where: { $0.id == item.id }) else { return }
        index = position
        loadCurrent()
    }

    func toggle() {
        if player.timeControlStatus == .playing { player.pause() } else { player.play() }
        refreshPlaying()
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        elapsed = seconds
        updateNowPlaying()
    }

    /// next(auto): repeat-one only when the track ended by itself; at the
    /// end, repeat-all wraps, else radio autoplay continues from the track.
    func next(auto: Bool = false) {
        if auto && repeatMode == .one {
            seek(to: 0)
            player.play()
            return
        }
        if index + 1 < queue.count {
            index += 1
            loadCurrent()
        } else if repeatMode == .all, !queue.isEmpty {
            index = 0
            loadCurrent()
        } else if let seed = current?.videoId, radioSeed != seed, current?.isNavidrome == false,
                  current?.isWebDav == false, current?.isLocalFile == false {
            radioSeed = seed
            Task {
                let radio = await MusicClient.radio(videoId: seed)
                appendUnique(radio)
                if index + 1 < queue.count {
                    index += 1
                    playingFrom = "Radio"
                    loadCurrent()
                }
            }
        }
    }

    /// More than 3 s in: back to the start; otherwise the previous track.
    func previous() {
        if elapsed > 3 || index == 0 {
            seek(to: 0)
        } else {
            index -= 1
            loadCurrent()
        }
    }

    func toggleShuffle() {
        guard let current else { return }
        if shuffle {
            if let original = originalQueue {
                queue = original
                index = original.firstIndex { $0.id == current.id } ?? 0
            }
            originalQueue = nil
            shuffle = false
        } else {
            originalQueue = queue
            var rest = queue
            rest.remove(at: index)
            queue = [current] + rest.shuffled()
            index = 0
            shuffle = true
        }
    }

    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    private func appendUnique(_ items: [MusicItem]) {
        let known = Set(queue.map(\.id))
        queue += items.filter { $0.isPlayable && !known.contains($0.id) }
    }

    // MARK: - Loading

    private func loadCurrent() {
        guard let item = current, let videoId = item.videoId else { return }
        loadTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        elapsed = 0
        duration = 0
        isLoading = true
        errorMessage = nil
        MusicLibrary.shared.recordPlay(item)
        scrobbled = false
        if item.isNavidrome { Navidrome.shared.scrobble(item, submission: false) }
        updateNowPlaying()
        // Play order (the source's): a completed download first, then
        // a direct stream, then resolve.
        if item.isLocalFile, LocalMusic.shared.fileURL(for: item) == nil {
            isLoading = false
            errorMessage = "This file is no longer in your music folder."
            return
        }
        if let direct = MusicDownloads.shared.localURL(for: item) ?? LocalMusic.shared.fileURL(for: item) ?? item.streamURL {
            // WebDAV streams carry the server's Basic auth header
            // (MusicWebDav.headersFor in the source).
            let headers = direct.isFileURL ? [:] : MusicWebDav.shared.headers(for: direct)
            if headers.isEmpty {
                player.replaceCurrentItem(with: AVPlayerItem(url: direct))
            } else {
                let asset = AVURLAsset(url: direct, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
                player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            }
            try? AVAudioSession.sharedInstance().setActive(true)
            player.play()
            isLoading = false
            refreshPlaying()
            return
        }
        loadTask = Task {
            let response = try? await InnerTubeClient.shared.player(videoId: videoId)
            guard !Task.isCancelled, current?.id == item.id else { return }
            guard let response, let url = Self.audioURL(response) else {
                isLoading = false
                errorMessage = response?.playabilityStatus?.reason ?? "This track can't be played here."
                // Skip ahead like the source does after an unplayable track.
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if current?.id == item.id { next() }
                return
            }
            var options: [String: Any] = [:]
            if let ua = response.servedByUserAgent { options["AVURLAssetHTTPHeaderFieldsKey"] = ["User-Agent": ua] }
            player.replaceCurrentItem(with: AVPlayerItem(asset: AVURLAsset(url: url, options: options)))
            try? AVAudioSession.sharedInstance().setActive(true)
            player.play()
            isLoading = false
            refreshPlaying()
        }
    }

    /// Audio-only AAC (itag 140) when it has a direct URL, else the HLS
    /// manifest, else the best progressive format.
    static func audioURL(_ response: PlayerResponse) -> URL? {
        guard let data = response.streamingData else { return nil }
        if let aac = (data.adaptiveFormats ?? []).first(where: { $0.itag == 140 && $0.url != nil }),
           let url = aac.url.flatMap({ URL(string: $0) }) {
            return url
        }
        if let audio = (data.adaptiveFormats ?? []).first(where: { ($0.mimeType ?? "").hasPrefix("audio/mp4") && $0.url != nil }),
           let url = audio.url.flatMap({ URL(string: $0) }) {
            return url
        }
        if let hls = data.hlsManifestUrl { return URL(string: hls) }
        return (data.formats ?? []).first { $0.url != nil }?.url.flatMap { URL(string: $0) }
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite else { return }
        elapsed = seconds
        // Navidrome scrobble once past min(30 s, half the track).
        if !scrobbled, let item = current, item.isNavidrome, duration > 0, seconds >= min(30, duration / 2) {
            scrobbled = true
            Navidrome.shared.scrobble(item, submission: true)
        }
        if let itemDuration = player.currentItem?.duration.seconds, itemDuration.isFinite, itemDuration > 0,
           itemDuration != duration {
            duration = itemDuration
            updateNowPlaying()
        }
        refreshPlaying()
    }

    private func refreshPlaying() {
        let playing = player.timeControlStatus != .paused
        if playing != isPlaying {
            isPlaying = playing
            updateNowPlaying()
        }
    }

    // MARK: - Lock screen / Control Center

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        // While the addon (VLC) player is up it owns these commands
        // (NowPlayingOwner); the Music handlers stand aside.
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                guard !NowPlayingOwner.videoPlayerActive else { return MPRemoteCommandHandlerStatus.success }
                self?.player.play(); self?.refreshPlaying()
                return MPRemoteCommandHandlerStatus.success
            }
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                guard !NowPlayingOwner.videoPlayerActive else { return MPRemoteCommandHandlerStatus.success }
                self?.player.pause(); self?.refreshPlaying()
                return MPRemoteCommandHandlerStatus.success
            }
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                guard !NowPlayingOwner.videoPlayerActive else { return MPRemoteCommandHandlerStatus.success }
                self?.toggle()
                return MPRemoteCommandHandlerStatus.success
            }
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            return MainActor.assumeIsolated {
                guard !NowPlayingOwner.videoPlayerActive else { return MPRemoteCommandHandlerStatus.success }
                self?.seek(to: position)
                return MPRemoteCommandHandlerStatus.success
            }
        }
    }

    private func updateNowPlaying() {
        // The addon player owns Now Playing while it is up.
        guard !NowPlayingOwner.videoPlayerActive else { return }
        guard let item = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let artist = item.artist { info[MPMediaItemPropertyArtist] = artist }
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let existing = MPNowPlayingInfoCenter.default().nowPlayingInfo,
           existing[MPMediaItemPropertyTitle] as? String == item.title,
           let artwork = existing[MPMediaItemPropertyArtwork] {
            info[MPMediaItemPropertyArtwork] = artwork
        } else {
            loadArtwork(for: item)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Built outside the main actor: MediaPlayer calls the request handler
    /// on a background queue.
    nonisolated private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func loadArtwork(for item: MusicItem) {
        artworkTask?.cancel()
        guard let url = MusicClient.resized(item.thumbnail, 1080) else { return }
        artworkTask = Task {
            guard let result = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: result.0), !Task.isCancelled, current?.id == item.id else { return }
            let artwork = Self.makeArtwork(image)
            var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
            info[MPMediaItemPropertyArtwork] = artwork
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }
}

/// A saved playlist (imported from Spotify for now). Decoding tolerates
/// missing keys so older or newer saves never wipe the list.
struct MusicPlaylist: Identifiable, Hashable, Codable {
    let id: String
    var name: String
    var source: String
    var items: [MusicItem]
    var created: Date

    enum CodingKeys: String, CodingKey { case id, name, source, items, created }

    init(id: String, name: String, source: String, items: [MusicItem], created: Date) {
        self.id = id
        self.name = name
        self.source = source
        self.items = items
        self.created = created
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? "Playlist"
        source = (try? container.decodeIfPresent(String.self, forKey: .source)) ?? ""
        items = (try? container.decodeIfPresent([MusicItem].self, forKey: .items)) ?? []
        created = (try? container.decodeIfPresent(Date.self, forKey: .created)) ?? Date()
    }
}

/// Local library (the source's MusicLibrary.kt, nuvio_music_library):
/// liked songs and recent songs (up to 500), newest first, and saved
/// playlists (newest first).
@MainActor
final class MusicLibrary: ObservableObject {
    static let shared = MusicLibrary()

    @Published private(set) var liked: [MusicItem] = []
    @Published private(set) var recent: [MusicItem] = []
    @Published private(set) var playlists: [MusicPlaylist] = []

    private let likedKey = "music.liked_songs"
    private let recentKey = "music.recent_songs"
    private let playlistsKey = "music.playlists"

    private init() {
        liked = Self.load(likedKey)
        recent = Self.load(recentKey)
        playlists = Self.loadPlaylists(playlistsKey)
    }

    func playlist(id: String) -> MusicPlaylist? { playlists.first { $0.id == id } }

    /// Adds a playlist at the top; one with the same id (a re-import) is replaced.
    func addPlaylist(_ playlist: MusicPlaylist) {
        playlists.removeAll { $0.id == playlist.id }
        playlists.insert(playlist, at: 0)
        Self.savePlaylists(playlists, playlistsKey)
    }

    func removePlaylist(id: String) {
        playlists.removeAll { $0.id == id }
        Self.savePlaylists(playlists, playlistsKey)
    }

    func isLiked(_ item: MusicItem) -> Bool { liked.contains { $0.id == item.id } }

    func toggleLike(_ item: MusicItem) {
        let liking = !isLiked(item)
        if liking { liked.insert(item, at: 0) } else { liked.removeAll { $0.id == item.id } }
        // Navidrome tracks star / unstar on the server too.
        if item.isNavidrome { Navidrome.shared.setStarred(item, liking) }
        Self.save(liked, likedKey)
    }

    func recordPlay(_ item: MusicItem) {
        recent.removeAll { $0.id == item.id }
        recent.insert(item, at: 0)
        if recent.count > 500 { recent.removeLast(recent.count - 500) }
        Self.save(recent, recentKey)
    }

    private static func load(_ key: String) -> [MusicItem] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([MusicItem].self, from: data)) ?? []
    }

    private static func save(_ items: [MusicItem], _ key: String) {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: key) }
    }

    private static func loadPlaylists(_ key: String) -> [MusicPlaylist] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([MusicPlaylist].self, from: data)) ?? []
    }

    private static func savePlaylists(_ playlists: [MusicPlaylist], _ key: String) {
        if let data = try? JSONEncoder().encode(playlists) { UserDefaults.standard.set(data, forKey: key) }
    }
}

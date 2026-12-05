import AVFoundation
import Combine
import SwiftUI

/// One Multiview pane's player (MultiviewPlaybackSession.kt
/// AndroidMultiviewPanePlayer): its own libVLC player and drawable, started
/// silent, with a small buffer and a 720p cap on adaptive streams. Addon and
/// Stalker channels are resolved per play like the single player; a stream
/// that drops after playing reconnects (6 tries, attempt x 2 s apart, at most
/// 10 s); one that never shows a picture gets one more try, then fails with a
/// reason and a Retry.
@MainActor
final class MultiviewTile: ObservableObject, Identifiable {
    enum Status: Equatable {
        case empty
        case loading
        case playing
        /// Dropped after playing: reconnecting behind the last picture.
        case reconnecting
        case failed(String)
    }

    let id = UUID()
    @Published private(set) var channel: LiveChannel?
    @Published private(set) var status: Status = .empty
    /// A new view for every connection, so an old libVLC player never shares one.
    @Published private(set) var surface = UIView()
    @Published private(set) var isBuffering = false
    /// Reconnecting for longer than the quiet period (MultiviewDesign.kt "Reconnecting...").
    @Published private(set) var showReconnecting = false

    private(set) var controller: VLCPlayerController?
    private var generation = 0
    private var openedAt = Date()
    private var playingSince: Date?
    private var reconnectAttempt = 0
    private var reconnectTask: Task<Void, Never>?
    private var reconnectingSince: Date?
    private var ticker: AnyCancellable?
    private var audible = false
    private var playing = true

    init() {
        ticker = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.tick() }
    }

    /// Has a live (or connecting) player.
    var isActive: Bool { controller != nil || reconnectTask != nil }

    /// Holds `channel` without starting it (Multiview in the background).
    func hold(_ channel: LiveChannel) {
        release()
        self.channel = channel
        status = .loading
    }

    func prepare(_ channel: LiveChannel) {
        release()
        self.channel = channel
        reconnectAttempt = 0
        status = .loading
        connect()
    }

    /// Plays the held channel again (back in the foreground, or Retry).
    func resume() {
        guard channel != nil else { return }
        release()
        reconnectAttempt = 0
        status = .loading
        connect()
    }

    /// Stops the player and forgets the channel (the pane is empty again).
    func clear() {
        release()
        channel = nil
        status = .empty
    }

    /// Stops the player but keeps the channel (background, or before a new one).
    func release() {
        generation += 1
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectingSince = nil
        showReconnecting = false
        playingSince = nil
        isBuffering = false
        controller?.setAudible(false)
        controller?.stop()
        controller = nil
    }

    /// MultiviewPanePlayer.setAudible: only one pane is ever unmuted.
    func setAudible(_ value: Bool) {
        audible = value
        controller?.setAudible(value)
    }

    /// MultiviewPanePlayer.setPlaying: every pane pauses while the sound is
    /// interrupted (a call, Siri) and plays again on a tap.
    func setPlaying(_ value: Bool) {
        guard playing != value else { return }
        playing = value
        // Not started yet (still resolving): connect() applies `playing` once it starts.
        guard let controller, controller.player.media != nil else { return }
        if value {
            openedAt = Date()
            controller.player.play()
        } else {
            controller.player.pause()
        }
    }

    private func connect() {
        guard let channel else { return }
        generation += 1
        let expected = generation
        controller?.stop()
        let player = VLCPlayerController()
        player.setAudible(audible)
        controller = player
        surface = UIView()
        openedAt = Date()
        Task { [weak self] in
            let resolved = await Self.resolve(channel)
            guard let self, self.generation == expected, let current = self.controller else { return }
            switch resolved {
            case .stream(let url, let headers):
                current.start(url: url, headers: headers, drawable: self.surface,
                              networkCachingMs: MultiviewSessionLimits.networkCachingMs,
                              extraOptions: MultiviewSessionLimits.mediaOptions)
                current.setAudible(self.audible)
                self.openedAt = Date()
                if !self.playing { current.player.pause() }
            case .failed(let message):
                self.fail(message)
            }
        }
    }

    private enum Resolved {
        case stream(URL, [String: String])
        case failed(String)
    }

    /// The single player's resolution (LiveTVPlayerView.play): a fresh portal
    /// link for Stalker, the addon's first http(s) stream, or the channel's URL.
    private static func resolve(_ channel: LiveChannel) async -> Resolved {
        let store = LiveTVStore.shared
        if channel.stalkerRef != nil {
            do {
                let resolved = try await store.resolveStalkerStream(channel)
                return .stream(resolved.0, resolved.1)
            } catch {
                return .failed((error as? StalkerError)?.errorDescription
                               ?? "The provider couldn't open this stream. Try again.")
            }
        }
        if channel.url.isEmpty {
            if let resolved = await store.resolveAddonStream(channel) {
                return .stream(resolved.0, resolved.1)
            }
            return .failed("This stream is unavailable. Try another channel.")
        }
        guard let url = URL(string: channel.url.trimmingCharacters(in: .whitespaces)) else {
            return .failed("This stream format is unavailable in Multiview")
        }
        return .stream(url, channel.headers)
    }

    private func tick() {
        if let since = reconnectingSince {
            let show = Date().timeIntervalSince(since) >= MultiviewSessionLimits.reconnectMarkAfter
            if show != showReconnecting { showReconnecting = show }
        }
        guard let controller, reconnectTask == nil else { return }
        if controller.isBuffering != isBuffering { isBuffering = controller.isBuffering }
        if controller.failed || controller.endedAfterPlaying {
            dropped(hadPlayed: controller.started)
        } else if controller.started {
            if status != .playing {
                status = .playing
                reconnectingSince = nil
                showReconnecting = false
            }
            if playingSince == nil { playingSince = Date() }
        } else if playing, Date().timeIntervalSince(openedAt) >= MultiviewSessionLimits.openTimeout {
            dropped(hadPlayed: false)
        }
    }

    /// MultiviewPlaybackSession.kt scheduleReconnect / fail.
    private func dropped(hadPlayed: Bool) {
        // Playing for a while since the last drop counts as recovered: start the tries over.
        if let since = playingSince, Date().timeIntervalSince(since) >= MultiviewSessionLimits.recoveredAfter {
            reconnectAttempt = 0
        }
        playingSince = nil
        // A stream that played (or is already reconnecting) gets the full run of tries;
        // one that never showed a picture gets one more.
        let wasLive = hadPlayed || status == .reconnecting
        let limit = wasLive ? MultiviewSessionLimits.maxReconnects : 1
        guard reconnectAttempt < limit else {
            fail(wasLive ? "Lost the connection to this stream. Retry or choose another channel."
                           : "This stream couldn't play. Retry or choose another channel.")
            return
        }
        reconnectAttempt += 1
        let attempt = reconnectAttempt
        controller?.stop()
        if wasLive {
            status = .reconnecting
            if reconnectingSince == nil { reconnectingSince = Date() }
        }
        let expected = generation
        reconnectTask = Task { [weak self] in
            let seconds = min(UInt64(attempt) * 2, 10)
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard let self, !Task.isCancelled, self.generation == expected else { return }
            self.reconnectTask = nil
            self.connect()
        }
    }

    private func fail(_ message: String) {
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectingSince = nil
        showReconnecting = false
        isBuffering = false
        controller?.setAudible(false)
        controller?.stop()
        controller = nil
        status = .failed(message)
    }
}

/// The session (MultiviewSessionCore.kt): the layout, which pane has the sound,
/// and the panes' players. Only the focused pane is ever audible; every pane is
/// silenced before another one gets the sound. Players exist only while the
/// screen is in the foreground; going to the background releases them and
/// keeps the channels. An audio interruption pauses every pane until a pane is
/// tapped (iptv_mv_playback_paused), like the source's lost audio focus.
@MainActor
final class MultiviewSession: ObservableObject {
    @Published private(set) var layout: MultiviewLayout
    @Published private(set) var focusedPane = 0
    /// Always four tiles; the first `layout.paneCount` are on screen.
    @Published private(set) var tiles: [MultiviewTile]
    @Published private(set) var soundPaused = false
    /// The channel keys set aside with "Add to Multiview" when the screen opened.
    let queuedKeys: [String]

    private var isForeground = false
    private var released = false
    private var interruption: AnyCancellable?

    init() {
        layout = MultiviewLayoutMemory.load() ?? .two
        tiles = (0..<MultiviewSessionLimits.maxPanes).map { _ in MultiviewTile() }
        queuedKeys = MultiviewQueue.take()
        interruption = NotificationCenter.default
            .publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                let raw = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
                if let raw, AVAudioSession.InterruptionType(rawValue: raw) == .began {
                    self?.interrupted()
                }
            }
    }

    var visibleTiles: [MultiviewTile] { Array(tiles.prefix(layout.paneCount)) }

    func tile(_ pane: Int) -> MultiviewTile? { tiles.indices.contains(pane) ? tiles[pane] : nil }

    func setLayout(_ value: MultiviewLayout) {
        guard !released, value != layout else { return }
        muteAll()
        if value.paneCount < layout.paneCount {
            for pane in value.paneCount..<layout.paneCount { tiles[pane].clear() }
        }
        layout = value
        focusedPane = min(focusedPane, value.paneCount - 1)
        applyPlaybackAndSound()
    }

    func assign(_ channel: LiveChannel, to pane: Int) {
        guard !released, isVisible(pane), Self.mayPlay(channel) else { return }
        let tile = tiles[pane]
        if tile.channel == channel && tile.isActive { return }
        muteAll()
        if isForeground { tile.prepare(channel) } else { tile.hold(channel) }
        applyPlaybackAndSound()
    }

    func clear(_ pane: Int) {
        guard !released, isVisible(pane) else { return }
        muteAll()
        tiles[pane].clear()
        applyPlaybackAndSound()
    }

    /// removePane: drops this slot and moves the later panes up, keeping their players.
    func remove(_ pane: Int) {
        guard !released, isVisible(pane), layout.paneCount > 1 else { return }
        muteAll()
        let last = layout.paneCount - 1
        var list = tiles
        let removed = list.remove(at: pane)
        removed.clear()
        list.append(MultiviewTile())
        tiles = list
        layout = MultiviewLayout.with(paneCount: last)
        if focusedPane > pane {
            focusedPane -= 1
        } else if focusedPane == pane {
            focusedPane = min(pane, last - 1)
        }
        applyPlaybackAndSound()
    }

    /// Tapping a pane: it gets the sound. Also the explicit "play again" after
    /// an interruption.
    func focus(_ pane: Int) {
        guard !released, isVisible(pane) else { return }
        muteAll()
        focusedPane = pane
        if soundPaused {
            soundPaused = false
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        applyPlaybackAndSound()
    }

    func retry(_ pane: Int) {
        guard !released, isVisible(pane), tiles[pane].channel != nil else { return }
        muteAll()
        if isForeground { tiles[pane].resume() }
        applyPlaybackAndSound()
    }

    /// validateAllowedChannels: a pane whose channel is gone or now locked is
    /// emptied; one whose details changed (a refreshed playlist) restarts.
    func validate() {
        guard !released else { return }
        let store = LiveTVStore.shared
        var changed = false
        for pane in 0..<layout.paneCount {
            let tile = tiles[pane]
            guard let selected = tile.channel else { continue }
            let refreshed = store.channels.first { $0.key == selected.key }
            if let refreshed, !store.isLocked(refreshed) {
                if refreshed != selected {
                    if !changed { muteAll() }
                    changed = true
                    if isForeground { tile.prepare(refreshed) } else { tile.hold(refreshed) }
                }
            } else {
                if !changed { muteAll() }
                changed = true
                tile.clear()
            }
        }
        if changed { applyPlaybackAndSound() }
    }

    func onForeground() {
        guard !released, !isForeground else { return }
        isForeground = true
        for pane in 0..<layout.paneCount where tiles[pane].channel != nil && !tiles[pane].isActive {
            tiles[pane].resume()
        }
        applyPlaybackAndSound()
    }

    /// No background player keeps loading or holds a decoder.
    func onBackground() {
        guard !released, isForeground else { return }
        isForeground = false
        muteAll()
        for tile in tiles { tile.release() }
    }

    func release() {
        guard !released else { return }
        released = true
        isForeground = false
        interruption = nil
        muteAll()
        for tile in tiles { tile.clear() }
    }

    /// The channels on screen, in pane order (for opening the single player).
    var filledChannels: [LiveChannel] { visibleTiles.compactMap(\.channel) }

    private func interrupted() {
        guard !released, isForeground else { return }
        soundPaused = true
        applyPlaybackAndSound()
    }

    private func isVisible(_ pane: Int) -> Bool { pane >= 0 && pane < layout.paneCount }

    private func muteAll() {
        for tile in tiles { tile.setAudible(false) }
    }

    private static func mayPlay(_ channel: LiveChannel) -> Bool {
        let store = LiveTVStore.shared
        return !store.isLocked(channel)
    }

    /// Two passes on purpose: every pane is silent before the focused one is audible.
    private func applyPlaybackAndSound() {
        // A pane's channel lives on its tile; the screen's bar reads it too.
        objectWillChange.send()
        muteAll()
        let playing = isForeground && !soundPaused && !released
        for tile in tiles { tile.setPlaying(playing) }
        if playing, isVisible(focusedPane) { tiles[focusedPane].setAudible(true) }
    }
}

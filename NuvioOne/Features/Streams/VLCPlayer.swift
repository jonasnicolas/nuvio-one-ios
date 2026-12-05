import AVFoundation
import Combine
import MediaPlayer
import MobileVLCKit
import SwiftUI

/// Addon-stream playback on libVLC (VideoLAN's MobileVLCKit). The source
/// plays addon streams on an FFmpeg-backed ExoPlayer / mpv because the
/// addon ecosystem serves MKV, HEVC, Dolby Vision and AC3/EAC3/DTS audio,
/// none of which AVPlayer reliably handles; libVLC is the iOS equivalent.
/// OneTube keeps AVPlayer (YouTube HLS plays natively there).
@MainActor
final class VLCPlayerController: NSObject, ObservableObject {
    struct Track: Identifiable, Hashable {
        let id: Int32
        let name: String
    }

    struct ExternalSubtitle: Identifiable, Hashable {
        let id: String
        let url: URL
        let label: String
    }

    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = true
    @Published private(set) var timeMs: Int32 = 0
    @Published private(set) var lengthMs: Int32 = 0
    @Published private(set) var failed = false
    /// True once the first frame is on screen (time has advanced).
    @Published private(set) var started = false
    /// The stream ended after it had been playing (a live stream that dropped).
    /// Multiview reconnects on it (MultiviewPlaybackSession.kt scheduleReconnect).
    @Published private(set) var endedAfterPlaying = false
    @Published private(set) var phase = "Opening stream…"
    @Published private(set) var audioTracks: [Track] = []
    @Published private(set) var subtitleTracks: [Track] = []
    @Published private(set) var currentAudio: Int32 = -1
    @Published private(set) var currentSubtitle: Int32 = -1
    @Published private(set) var externalSubtitles: [ExternalSubtitle] = []
    /// Playback speed (the source's speed dialog in PlayerScreen.kt).
    @Published private(set) var rate: Float = 1
    @Published private(set) var aspect: AspectMode = .fit

    /// The source's aspect modes (PlayerAspectScaleUtils.kt AspectMode: Fit
    /// (Original), Crop, Stretch) plus the fixed 16:9 / 4:3 ratios libVLC
    /// offers. Fill crops the picture to the screen's shape; Stretch forces the
    /// screen's shape onto it.
    enum AspectMode: CaseIterable {
        case fit, fill, stretch, wide, standard

        var label: String {
            switch self {
            case .fit: return "Fit (Original)"
            case .fill: return "Fill (Crop)"
            case .stretch: return "Stretch"
            case .wide: return "16:9"
            case .standard: return "4:3"
            }
        }
    }

    let player = VLCMediaPlayer()
    private var timer: AnyCancellable?
    private var progress: ProgressContext?
    private var pendingResumeMs: Int64?
    private var lastSave = Date()
    private var loadedExternal = Set<String>()
    private var sawPlayback = false
    /// Multiview's sound arbitration (MultiviewPlaybackSession.kt setAudible): nil
    /// leaves the audio alone (every other player); true / false keeps this player
    /// unmuted / muted, re-applied on every poll.
    private var wantsAudio: Bool?
    // Lock screen / Control Center (only while the addon player is up).
    private var remoteTargets: [(MPRemoteCommand, Any)] = []
    private var remoteActive = false
    private var trackCommandsWereEnabled = (next: false, previous: false)
    private var nowPlayingTitle = ""
    private var nowPlayingSubtitle: String?
    private var nowPlayingArtwork: MPMediaItemArtwork?
    private var artworkTask: Task<Void, Never>?
    private var lastNowPlayingPush = Date.distantPast
    private var reportedPlaying = false
    private var reportedLength: Int32 = 0
    /// Trakt scrobble start / pause / stop (no-op unless Trakt is connected).
    private let traktScrobbler = TraktScrobbler()

    /// `networkCachingMs` and `extraOptions` let Multiview ask for a smaller
    /// buffer and a capped adaptive resolution per tile (MultiviewPlaybackSession.kt:
    /// setBufferDurationsMs(1_500, ...) and setMaxVideoSize(1280, 720)).
    func start(url: URL, headers: [String: String], drawable: UIView,
               progress: ProgressContext? = nil, resumeMs: Int64? = nil,
               networkCachingMs: Int = 3000, extraOptions: [String] = []) {
        self.progress = progress
        pendingResumeMs = resumeMs
        failed = false
        endedAfterPlaying = false
        sawPlayback = false
        started = false
        phase = "Opening stream…"
        isBuffering = true
        timeMs = 0
        let media = VLCMedia(url: url)
        if let userAgent = headers.first(where: { $0.key.lowercased() == "user-agent" })?.value {
            media.addOption(":http-user-agent=\(userAgent)")
        }
        if let referer = headers.first(where: { $0.key.lowercased() == "referer" })?.value {
            media.addOption(":http-referrer=\(referer)")
        }
        media.addOption(":network-caching=\(networkCachingMs)")
        for option in extraOptions { media.addOption(option) }
        player.media = media
        player.drawable = drawable
        if let wantsAudio { applyAudio(wantsAudio) }
        player.play()
        timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.poll() }
    }

    func stop() {
        traktScrobbler.stop(timeMs: timeMs, lengthMs: lengthMs)
        saveProgress()
        timer = nil
        player.stop()
        deactivateRemoteControls()
    }

    /// Saved every 90 s while playing and on stop (the source's cadence).
    private func saveProgress() {
        guard let progress, lengthMs > 0, timeMs > 0 else { return }
        WatchProgressStore.shared.record(progress, positionMs: Int64(timeMs), durationMs: Int64(lengthMs))
        lastSave = Date()
    }

    /// Mutes or unmutes this player and keeps it that way (Multiview: only the
    /// tile with the sound is audible).
    func setAudible(_ audible: Bool) {
        wantsAudio = audible
        applyAudio(audible)
    }

    private func applyAudio(_ audible: Bool) {
        // Typed as an optional so this compiles whichever way the header's
        // nullability imports `audio`.
        let audio: VLCAudio? = player.audio
        if let audio, audio.isMuted == audible { audio.isMuted = !audible }
    }

    func togglePlay() {
        if player.isPlaying { player.pause() } else { player.play() }
        poll()
        updateNowPlaying()
    }

    func play() {
        if !player.isPlaying { player.play() }
        poll()
        updateNowPlaying()
    }

    func pause() {
        if player.isPlaying { player.pause() }
        poll()
        updateNowPlaying()
    }

    func seek(toFraction fraction: Double) {
        guard lengthMs > 0 else { return }
        player.position = Float(max(0, min(1, fraction)))
        poll()
        updateNowPlaying()
    }

    /// Moves to an absolute time (Live TV catch-up skips the lead-in of a whole-minute
    /// replay link once it plays). Ignored by streams libVLC can't seek.
    func seek(toMs ms: Int64) {
        player.time = VLCTime(int: Int32(clamping: ms))
        poll()
        updateNowPlaying()
    }

    func jump(seconds: Int32) {
        if seconds >= 0 { player.jumpForward(seconds) } else { player.jumpBackward(-seconds) }
        // Show the new time at once (libVLC reports it on the next poll).
        if lengthMs > 0 {
            timeMs = max(0, min(lengthMs, timeMs + seconds * 1000))
        }
        updateNowPlaying()
    }

    /// 0.5x to 2x (VLCMediaPlayer.rate). Re-applied once the first frame is
    /// up, since a rate set while the stream opens may not stick.
    func setRate(_ value: Float) {
        rate = value
        player.rate = value
        updateNowPlaying()
    }

    /// Applies an aspect mode. `viewSize` is the player's size on screen
    /// (Fill and Stretch take its shape); call `applyAspect` again when it
    /// changes (rotation).
    func setAspect(_ mode: AspectMode, viewSize: CGSize) {
        aspect = mode
        applyAspect(viewSize: viewSize)
    }

    func applyAspect(viewSize: CGSize) {
        let screen: String? = viewSize.width >= 1 && viewSize.height >= 1
            ? "\(Int(viewSize.width.rounded())):\(Int(viewSize.height.rounded()))" : nil
        switch aspect {
        case .fit:
            setCropGeometry(nil)
            setAspectRatio(nil)
        case .fill:
            setAspectRatio(nil)
            setCropGeometry(screen)
        case .stretch:
            setCropGeometry(nil)
            setAspectRatio(screen)
        case .wide:
            setCropGeometry(nil)
            setAspectRatio("16:9")
        case .standard:
            setCropGeometry(nil)
            setAspectRatio("4:3")
        }
        // 0 = scale to fit the view (libVLC's default).
        player.scaleFactor = 0
    }

    /// libVLC copies the string (libvlc_video_set_aspect_ratio), so the
    /// buffer is freed right after.
    private func setAspectRatio(_ value: String?) {
        guard let value, let buffer = strdup(value) else {
            player.videoAspectRatio = nil
            return
        }
        player.videoAspectRatio = buffer
        free(buffer)
    }

    private func setCropGeometry(_ value: String?) {
        guard let value, let buffer = strdup(value) else {
            player.videoCropGeometry = nil
            return
        }
        player.videoCropGeometry = buffer
        free(buffer)
    }

    func selectAudio(_ track: Track) {
        player.currentAudioTrackIndex = track.id
        currentAudio = track.id
    }

    func selectSubtitle(_ track: Track?) {
        player.currentVideoSubTitleIndex = track?.id ?? -1
        currentSubtitle = track?.id ?? -1
    }

    /// Adds an addon subtitle (OpenSubtitles etc.) as a libVLC slave and
    /// selects it once libVLC lists it.
    func selectExternal(_ subtitle: ExternalSubtitle) {
        if !loadedExternal.contains(subtitle.id) {
            loadedExternal.insert(subtitle.id)
            player.addPlaybackSlave(subtitle.url, type: .subtitle, enforce: true)
        }
    }

    func loadExternalSubtitles(type: String, videoId: String) async {
        let found = await SubtitleFetcher.subtitles(type: type, videoId: videoId)
        externalSubtitles = found
    }

    private func poll() {
        let state = player.state
        isPlaying = player.isPlaying
        isBuffering = state == .opening || state == .buffering
        if player.isPlaying { sawPlayback = true }
        if state == .error || (state == .ended && !sawPlayback) { failed = true }
        if state == .ended && sawPlayback && !endedAfterPlaying { endedAfterPlaying = true }
        if let wantsAudio { applyAudio(wantsAudio) }
        timeMs = player.time.intValue
        if !started {
            if timeMs > 0 {
                started = true
                if rate != 1 { player.rate = rate }
            }
            else if state == .buffering { phase = "Buffering…" }
        }
        lengthMs = player.media?.length.intValue ?? 0
        audioTracks = Self.tracks(names: player.audioTrackNames, indexes: player.audioTrackIndexes)
        subtitleTracks = Self.tracks(names: player.videoSubTitlesNames, indexes: player.videoSubTitlesIndexes)
            .filter { $0.id >= 0 }
        currentAudio = player.currentAudioTrackIndex
        currentSubtitle = player.currentVideoSubTitleIndex

        // Resume once the length is known and playback has started.
        if let resume = pendingResumeMs, lengthMs > 0, player.isPlaying {
            pendingResumeMs = nil
            if resume < Int64(lengthMs) - 10_000 {
                player.time = VLCTime(int: Int32(clamping: resume))
            }
        }
        if player.isPlaying, Date().timeIntervalSince(lastSave) >= 90 {
            saveProgress()
        }
        traktScrobbler.update(progress: progress, playing: player.isPlaying, ended: player.state == .ended,
                              timeMs: timeMs, lengthMs: lengthMs)
        if remoteActive,
           isPlaying != reportedPlaying || lengthMs != reportedLength
            || Date().timeIntervalSince(lastNowPlayingPush) >= 10 {
            updateNowPlaying()
        }
    }

    // MARK: - Lock screen / Control Center

    /// Now Playing and the remote commands (play, pause, toggle, skip 10 s,
    /// scrubbing) while the addon player is up; the iOS analog of the source's
    /// media session (PlayerMediaSessionMetadata.kt, MpvMediaSessionPlayer.kt).
    /// The audio session is already .playback (NuvioOneApp.init).
    func activateRemoteControls(title: String, subtitle: String?, artworkURL: URL?) {
        guard !remoteActive else { return }
        remoteActive = true
        NowPlayingOwner.videoPlayerActive = true
        nowPlayingTitle = title
        nowPlayingSubtitle = subtitle
        try? AVAudioSession.sharedInstance().setActive(true)

        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.preferredIntervals = [10]
        // The Music player's next / previous would win over the skip buttons.
        trackCommandsWereEnabled = (center.nextTrackCommand.isEnabled, center.previousTrackCommand.isEnabled)
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
        let commands: [MPRemoteCommand] = [
            center.playCommand, center.pauseCommand, center.togglePlayPauseCommand,
            center.skipForwardCommand, center.skipBackwardCommand, center.changePlaybackPositionCommand,
        ]
        for command in commands { command.isEnabled = true }

        addRemoteTarget(center.playCommand) { [weak self] _ in
            MainActor.assumeIsolated { self?.play() }
            return .success
        }
        addRemoteTarget(center.pauseCommand) { [weak self] _ in
            MainActor.assumeIsolated { self?.pause() }
            return .success
        }
        addRemoteTarget(center.togglePlayPauseCommand) { [weak self] _ in
            MainActor.assumeIsolated { self?.togglePlay() }
            return .success
        }
        addRemoteTarget(center.skipForwardCommand) { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 10
            MainActor.assumeIsolated { self?.jump(seconds: Int32(interval)) }
            return .success
        }
        addRemoteTarget(center.skipBackwardCommand) { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 10
            MainActor.assumeIsolated { self?.jump(seconds: -Int32(interval)) }
            return .success
        }
        addRemoteTarget(center.changePlaybackPositionCommand) { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let ms = Int64(event.positionTime * 1000)
            MainActor.assumeIsolated { self?.seek(toMs: ms) }
            return .success
        }

        updateNowPlaying()
        if let artworkURL {
            artworkTask = Task { [weak self] in
                guard let result = try? await URLSession.shared.data(from: artworkURL),
                      let image = UIImage(data: result.0), !Task.isCancelled else { return }
                let artwork = Self.makeArtwork(image)
                self?.nowPlayingArtwork = artwork
                self?.updateNowPlaying()
            }
        }
    }

    private func addRemoteTarget(_ command: MPRemoteCommand,
                                 _ handler: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
        let target = command.addTarget(handler: handler)
        remoteTargets.append((command, target))
    }

    /// Clears Now Playing and removes this player's command handlers.
    func deactivateRemoteControls() {
        guard remoteActive else { return }
        remoteActive = false
        artworkTask?.cancel()
        artworkTask = nil
        let center = MPRemoteCommandCenter.shared()
        for (command, target) in remoteTargets {
            command.removeTarget(target)
        }
        remoteTargets = []
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
        center.nextTrackCommand.isEnabled = trackCommandsWereEnabled.next
        center.previousTrackCommand.isEnabled = trackCommandsWereEnabled.previous
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        nowPlayingArtwork = nil
        NowPlayingOwner.videoPlayerActive = false
    }

    private func updateNowPlaying() {
        guard remoteActive else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: nowPlayingTitle,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(timeMs) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(rate),
            MPNowPlayingInfoPropertyMediaType: NSNumber(value: MPNowPlayingInfoMediaType.video.rawValue),
        ]
        if lengthMs > 0 { info[MPMediaItemPropertyPlaybackDuration] = Double(lengthMs) / 1000 }
        if let subtitle = nowPlayingSubtitle { info[MPMediaItemPropertyArtist] = subtitle }
        if let artwork = nowPlayingArtwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        lastNowPlayingPush = Date()
        reportedPlaying = isPlaying
        reportedLength = lengthMs
    }

    /// Built outside the main actor: MediaPlayer calls the request handler
    /// on a background queue (as MusicPlayer does).
    nonisolated private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private static func tracks(names: [Any]?, indexes: [Any]?) -> [Track] {
        let names = names ?? []
        let indexes = indexes ?? []
        return zip(names, indexes).compactMap { name, index in
            guard let number = index as? NSNumber else { return nil }
            return Track(id: number.int32Value, name: (name as? String) ?? "Track \(number)")
        }
    }
}

/// Who has the lock screen / Control Center controls: the Music player's
/// command handlers stand aside while the addon player is up.
enum NowPlayingOwner {
    @MainActor static var videoPlayerActive = false
}

/// External subtitles from every addon with a `subtitles` resource
/// (SubtitleRepositoryImpl.kt): /subtitles/{type}/{videoId}.json, fields
/// id, url, lang (missing lang = "und").
enum SubtitleFetcher {
    static func subtitles(type: String, videoId: String) async -> [VLCPlayerController.ExternalSubtitle] {
        let addons = await MainActor.run { AddonStore.shared.enabledAddons }
        var result: [VLCPlayerController.ExternalSubtitle] = []
        for addon in addons where addon.manifest?.supports(resource: "subtitles", type: type, id: videoId) == true {
            let encoded = videoId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? videoId
            guard let url = addon.url(path: "subtitles/\(type)/\(encoded)"),
                  let json = await AddonClient.fetchJSON(url) as? [String: Any],
                  let list = json["subtitles"] as? [[String: Any]]
            else { continue }
            for entry in list {
                guard let link = AddonJSON.url(entry["url"]) else { continue }
                let lang = (entry["lang"] as? String) ?? "und"
                let id = (entry["id"] as? String) ?? link.absoluteString
                result.append(.init(id: id, url: link,
                                    label: "\(Locale.current.localizedString(forLanguageCode: lang) ?? lang) · \(addon.displayName)"))
            }
        }
        // Device language first, then the rest.
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        return result.sorted { lhs, rhs in
            lhs.label.lowercased().hasPrefix((Locale.current.localizedString(forLanguageCode: language) ?? language).lowercased())
                && !rhs.label.lowercased().hasPrefix((Locale.current.localizedString(forLanguageCode: language) ?? language).lowercased())
        }
    }
}

/// The UIView libVLC draws into.
struct VLCVideoSurface: UIViewRepresentable {
    let view: UIView

    func makeUIView(context: Context) -> UIView {
        view.backgroundColor = .black
        // Touches go to the SwiftUI tap layer above, never to libVLC's views.
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// Full-screen addon-stream player with its own controls (libVLC has none):
/// tap to show/hide, play/pause, -10/+10 s, scrubber with times, audio and
/// subtitle menus (embedded tracks + addon subtitles), speed, aspect, close.
/// Touch gestures (iOS only; the TV source has none): double tap the left /
/// right third to skip, vertical swipes for brightness (left) and volume
/// (right), horizontal swipe to seek, pull down from the top edge to close.
/// Series get an Up Next card near the end (NextEpisodeEndPromptOverlay.kt).
/// Anime episodes get Skip Intro / Recap / Ending from AniSkip
/// (SkipIntroButton.kt, PlayerRuntimeControllerMetadata.kt updateActiveSkipInterval).
struct StreamPlayerView: View {
    let stream: PlayableStream
    /// Set by the stream list: plays the next episode (opens its streams).
    var onNextEpisode: ((NextEpisodeInfo) -> Void)? = nil
    /// Set by the stream list for an auto-selected stream: it failed, so the
    /// list shows again with the reason.
    var onAutoPlayFailed: ((String) -> Void)? = nil

    @StateObject private var controller = VLCPlayerController()
    @ObservedObject private var settings = PlayerSettings.shared
    @State private var surface = UIView()
    @State private var controlsVisible = true
    @State private var scrubbing: Double?
    @State private var hideTask: Task<Void, Never>?
    @State private var resolvingLink = false
    @State private var resolveError: String?
    @State private var viewSize: CGSize = .zero
    // Gestures
    @State private var ripple: SeekRipple?
    @State private var rippleTask: Task<Void, Never>?
    @State private var adjust: AdjustIndicator?
    @State private var adjustTask: Task<Void, Never>?
    @State private var swipeSeekMs: Int32?
    @State private var swipeSeekStartMs: Int32 = 0
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    // Up Next
    @State private var nextEpisode: NextEpisodeInfo?
    @State private var upNextDismissed = false
    @State private var upNextCountdown: Int?
    @State private var advancing = false
    @State private var autoFailureReported = false
    // Skip intro
    @State private var skipIntervals: [SkipInterval] = []
    @State private var skipAutoHidden = false
    @State private var autoSkippedKeys: Set<String> = []
    @Environment(\.dismiss) private var dismiss

    struct SeekRipple: Equatable {
        let forward: Bool
        let seconds: Int
        let tap: Int
    }

    struct AdjustIndicator: Equatable {
        let kind: PlayerGestureView.Adjust
        let level: Float
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VLCVideoSurface(view: surface)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            // Touch layer above the video: libVLC's drawable and its subviews
            // swallow touches, so gestures live on this layer instead.
            PlayerGestureLayer(
                gesturesEnabled: settings.gesturesEnabled,
                onTap: { toggleControls() },
                onSeekTap: { forward in seekTap(forward: forward) },
                onAdjust: { kind, level in showAdjust(kind, level) },
                onAdjustEnded: { hideAdjustSoon() },
                onSwipeSeek: { fraction in swipeSeekChanged(fraction) },
                onSwipeSeekEnded: { commit in swipeSeekEnded(commit) },
                onClose: { dismiss() }
            )
            .ignoresSafeArea()

            if let ripple {
                SeekRippleView(ripple: ripple)
                    .ignoresSafeArea()
                    .transition(.opacity)
            }

            stateLayer
            hudLayer
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { viewSize = proxy.size }
                    .onChange(of: proxy.size) { _, size in
                        viewSize = size
                        controller.applyAspect(viewSize: size)
                    }
            }
            .ignoresSafeArea()
        )
        .animation(.easeInOut(duration: 0.2), value: controlsVisible)
        .animation(.easeInOut(duration: 0.2), value: upNextVisible)
        .animation(.easeInOut(duration: 0.2), value: skipButtonVisible)
        .animation(.easeInOut(duration: 0.15), value: ripple)
        .animation(.easeInOut(duration: 0.15), value: adjust)
        .animation(.easeInOut(duration: 0.15), value: toast)
        .statusBarHidden(controller.started && !controlsVisible)
        .persistentSystemOverlays(controller.started && !controlsVisible ? .hidden : .automatic)
        .task { await begin() }
        .task { await loadNextEpisode() }
        .task(id: upNextVisible) { await runUpNextCountdown() }
        .task { await loadSkipIntervals() }
        .task(id: activeSkip?.key) { await runSkipAutoHide() }
        .onChange(of: activeSkip) { _, interval in autoSkipIfWanted(interval) }
        .onChange(of: controller.started) { _, started in
            if started {
                controlsVisible = true
                scheduleHide()
            }
        }
        .onChange(of: nearEnd) { _, near in
            // Seeking back out of the end window brings the card back next time.
            if !near { upNextDismissed = false }
        }
        .onChange(of: controller.endedAfterPlaying) { _, ended in
            if ended, upNextVisible, settings.autoPlayNextEpisode { playNext() }
        }
        .onChange(of: failureText) { _, message in
            guard let message, stream.autoSelected, let onAutoPlayFailed, !autoFailureReported else { return }
            autoFailureReported = true
            onAutoPlayFailed(message)
        }
        .onDisappear {
            hideTask?.cancel()
            rippleTask?.cancel()
            adjustTask?.cancel()
            toastTask?.cancel()
            controller.stop()
        }
    }

    /// Loading, failure, or the playing state (controls, Up Next card).
    @ViewBuilder
    private var stateLayer: some View {
        if let message = failureText {
            failureMessage(message)
        } else if !controller.started {
            loadingView
        } else {
            if controller.isBuffering {
                ProgressView().controlSize(.large).tint(.white).allowsHitTesting(false)
            }
            if controlsVisible {
                controls.transition(.opacity)
            }
            if upNextVisible, let nextEpisode {
                upNextCard(nextEpisode)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            if skipButtonVisible, let activeSkip {
                skipButton(activeSkip)
                    .transition(.opacity)
            }
        }
    }

    /// Gesture feedback: brightness / volume bar, swipe-seek preview, toast.
    @ViewBuilder
    private var hudLayer: some View {
        if let adjust {
            adjustView(adjust).transition(.opacity)
        }
        if let swipeSeekMs {
            swipeSeekView(swipeSeekMs).transition(.opacity)
        }
        if let toast {
            VStack {
                Text(toast)
                    .font(NuvioFont.inter(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(.top, 72)
                Spacer()
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    /// Resolves the link first when the stream needs it (TorBox), so the
    /// player is up at once with the title and a progress state.
    @MainActor private func begin() async {
        var url = stream.url
        if url == nil, let resolve = stream.resolve {
            resolvingLink = true
            do {
                url = try await resolve()
            } catch is CancellationError {
                return
            } catch {
                resolveError = error.localizedDescription
            }
            resolvingLink = false
        }
        guard let url, !Task.isCancelled else { return }
        controller.start(url: url, headers: stream.headers, drawable: surface,
                         progress: stream.progress, resumeMs: stream.resumeMs)
        if settings.defaultSpeed != 1 { controller.setRate(Float(settings.defaultSpeed)) }
        controller.activateRemoteControls(title: stream.title, subtitle: stream.progress?.name,
                                          artworkURL: stream.progress?.poster ?? stream.progress?.background)
        if let type = stream.contentType, let videoId = stream.videoId {
            await controller.loadExternalSubtitles(type: type, videoId: videoId)
        }
    }

    // MARK: - Up Next (PlayerNextEpisodeRules.kt, NextEpisodeEndPromptOverlay.kt)

    /// The next episode from the series' meta (only when the stream list can
    /// open it).
    @MainActor private func loadNextEpisode() async {
        guard onNextEpisode != nil,
              let type = stream.contentType, type == "series" || type == "tv",
              let progress = stream.progress, let episode = progress.episode
        else { return }
        let addons = AddonStore.shared.enabledAddons
        guard let detail = await AddonClient.meta(type: "series", id: progress.contentId, addons: addons),
              let video = NextEpisodeRules.next(after: progress.season, episode: episode, in: detail.videos),
              !Task.isCancelled
        else { return }
        nextEpisode = NextEpisodeInfo(video: video, seriesName: progress.name)
    }

    private var nearEnd: Bool {
        NextEpisodeRules.shouldShowCard(positionMs: Int64(controller.timeMs), durationMs: Int64(controller.lengthMs))
            || controller.endedAfterPlaying
    }

    private var upNextVisible: Bool {
        nextEpisode != nil && onNextEpisode != nil && controller.started && !upNextDismissed && !advancing
            && failureText == nil && nearEnd
    }

    /// With "Auto-play Next Episode" on, a 10 s countdown, then the next
    /// episode (autoplay_next_episode_sub: "Start next episode automatically
    /// when prompt appears").
    @MainActor private func runUpNextCountdown() async {
        guard upNextVisible, settings.autoPlayNextEpisode else {
            upNextCountdown = nil
            return
        }
        var remaining = 10
        upNextCountdown = remaining
        while remaining > 0 {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if Task.isCancelled { return }
            remaining -= 1
            upNextCountdown = remaining
        }
        playNext()
    }

    private func playNext() {
        guard let nextEpisode, let onNextEpisode, !advancing else { return }
        advancing = true
        onNextEpisode(nextEpisode)
    }

    private func upNextCard(_ next: NextEpisodeInfo) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Next Episode")
                                .font(NuvioFont.inter(size: 12, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.6))
                            Text(next.label)
                                .font(NuvioFont.inter(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        Button { upNextDismissed = true } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white.opacity(0.8))
                                .frame(width: 30, height: 30)
                                .background(.white.opacity(0.15), in: Circle())
                        }
                        .accessibilityLabel("Hide next episode")
                    }
                    Button { playNext() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill")
                            Text(upNextCountdown.map { "Playing in \($0) s" } ?? "Play next episode")
                        }
                        .font(NuvioFont.inter(size: 15, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(.white, in: Capsule())
                    }
                }
                .padding(16)
                .frame(width: 340)
                .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.15), lineWidth: 1) }
            }
        }
        .padding(.trailing, 24)
        // Above the scrubber when the controls are up.
        .padding(.bottom, controlsVisible ? 96 : 32)
    }

    // MARK: - Skip intro (SkipIntroButton.kt, SkipIntroVisibilityRules.kt)

    /// Segments for this episode (PlayerRuntimeControllerObservers.kt
    /// fetchSkipIntervals), when "Skip Intro" is on.
    @MainActor private func loadSkipIntervals() async {
        guard settings.skipIntroEnabled, let type = stream.contentType, let videoId = stream.videoId else { return }
        let lookup = SkipLookup(contentType: type,
                                contentId: stream.progress?.contentId ?? videoId,
                                videoId: videoId,
                                season: stream.progress?.season,
                                episode: stream.progress?.episode)
        let found = await SkipIntroService.shared.intervals(for: lookup)
        guard !Task.isCancelled else { return }
        skipIntervals = found
    }

    /// The segment playback is in (findActiveSkipInterval).
    private var activeSkip: SkipInterval? {
        guard controller.started, failureText == nil, !skipIntervals.isEmpty else { return nil }
        return SkipIntroRules.active(in: skipIntervals, positionMs: Int64(controller.timeMs))
    }

    /// isSkipIntroButtonVisible: shown while in a segment; after 10 s it
    /// hides and only comes back with the controls.
    private var skipButtonVisible: Bool {
        activeSkip != nil && !advancing && (!skipAutoHidden || controlsVisible)
    }

    /// The 10 s auto-hide, restarted for every new segment.
    @MainActor private func runSkipAutoHide() async {
        skipAutoHidden = false
        guard activeSkip != nil else { return }
        try? await Task.sleep(nanoseconds: SkipIntroRules.autoHideSeconds * 1_000_000_000)
        guard !Task.isCancelled else { return }
        skipAutoHidden = true
    }

    /// Automatic Skipping: once per segment, so seeking back into a skipped
    /// intro shows the button instead of skipping again.
    private func autoSkipIfWanted(_ interval: SkipInterval?) {
        guard let interval, let segment = AutoSkipSegment(intervalType: interval.type),
              settings.autoSkipSegments.contains(segment),
              !autoSkippedKeys.contains(interval.key)
        else { return }
        autoSkippedKeys.insert(interval.key)
        skip(interval)
        showToast(interval.buttonLabel.replacingOccurrences(of: "Skip ", with: "Skipped "))
    }

    /// skipInterval: seek to the segment's end, capped to the video.
    private func skip(_ interval: SkipInterval) {
        let lengthMs = Int64(controller.lengthMs)
        var target: Int64 = interval.endTime.isFinite && interval.endTime < 1_000_000
            ? Int64(interval.endTime * 1000) : lengthMs
        if lengthMs > 0 { target = min(target, lengthMs) }
        controller.seek(toMs: target)
        if controlsVisible { scheduleHide() }
    }

    private func skipButton(_ interval: SkipInterval) -> some View {
        VStack {
            Spacer()
            HStack {
                Button { skip(interval) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 15, weight: .semibold))
                        Text(interval.buttonLabel)
                            .font(NuvioFont.inter(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.2), lineWidth: 1) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(interval.buttonLabel)
                Spacer()
            }
        }
        .padding(.leading, 24)
        // Above the scrubber when the controls are up, like the Up Next card.
        .padding(.bottom, controlsVisible ? 96 : 32)
    }

    // MARK: - Gestures

    private func seekTap(forward: Bool) {
        guard controller.started, failureText == nil else { return }
        let step = settings.doubleTapSeekSeconds
        controller.jump(seconds: Int32(forward ? step : -step))
        let previous = ripple.flatMap { $0.forward == forward ? $0 : nil }
        ripple = SeekRipple(forward: forward, seconds: (previous?.seconds ?? 0) + step, tap: (previous?.tap ?? 0) + 1)
        rippleTask?.cancel()
        rippleTask = Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            ripple = nil
        }
    }

    private func showAdjust(_ kind: PlayerGestureView.Adjust, _ level: Float) {
        adjustTask?.cancel()
        adjust = AdjustIndicator(kind: kind, level: level)
    }

    private func hideAdjustSoon() {
        adjustTask?.cancel()
        adjustTask = Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            adjust = nil
        }
    }

    /// A full-width swipe moves two minutes, capped to the video.
    private func swipeSeekChanged(_ fraction: CGFloat) {
        guard controller.started, controller.lengthMs > 0 else { return }
        if swipeSeekMs == nil {
            swipeSeekStartMs = controller.timeMs
            hideTask?.cancel()
        }
        let target = Double(swipeSeekStartMs) + Double(fraction) * 120_000
        swipeSeekMs = Int32(min(max(target, 0), Double(controller.lengthMs)))
    }

    private func swipeSeekEnded(_ commit: Bool) {
        if commit, let target = swipeSeekMs {
            controller.seek(toMs: Int64(target))
        }
        swipeSeekMs = nil
        if controlsVisible { scheduleHide() }
    }

    private func cycleAspect() {
        let modes = VLCPlayerController.AspectMode.allCases
        let index = modes.firstIndex(of: controller.aspect) ?? 0
        let next = modes[(index + 1) % modes.count]
        controller.setAspect(next, viewSize: viewSize)
        showToast(next.label)
        scheduleHide()
    }

    private func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }

    private func adjustView(_ indicator: AdjustIndicator) -> some View {
        let level = CGFloat(max(0, min(1, indicator.level)))
        let symbol: String
        switch indicator.kind {
        case .brightness: symbol = "sun.max.fill"
        case .volume: symbol = level <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill"
        }
        return VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
            ZStack(alignment: .bottom) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(.white).frame(height: 150 * level)
            }
            .frame(width: 6, height: 150)
            Text("\(Int((level * 100).rounded()))%")
                .font(NuvioFont.inter(size: 12, weight: .semibold))
                .monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.vertical, 14)
        .padding(.horizontal, 12)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: indicator.kind == .brightness ? .leading : .trailing)
        .padding(.horizontal, 48)
        .allowsHitTesting(false)
    }

    private func swipeSeekView(_ target: Int32) -> some View {
        let delta = Int(target) - Int(swipeSeekStartMs)
        let sign = delta >= 0 ? "+" : "-"
        return VStack(spacing: 4) {
            Text("\(Self.format(target)) / \(Self.format(controller.lengthMs))")
                .font(NuvioFont.inter(size: 22, weight: .semibold))
                .monospacedDigit()
            Text(sign + Self.format(Int32(clamping: abs(delta))))
                .font(NuvioFont.inter(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
        .allowsHitTesting(false)
    }

    // MARK: - States

    private var failureText: String? {
        if let resolveError { return resolveError }
        if controller.failed {
            return "This stream couldn't be played. The link may have expired or the server refused it; try another stream."
        }
        return nil
    }

    /// Between the source tap and the first frame: title, what is
    /// happening, a spinner, and the ways out.
    private var loadingView: some View {
        ZStack {
            VStack(spacing: 18) {
                Text(stream.title)
                    .font(NuvioFont.inter(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                if let source = stream.sourceName {
                    Text(source)
                        .font(NuvioFont.inter(size: 13))
                        .foregroundStyle(NuvioTheme.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                ProgressView().controlSize(.large).tint(.white)
                Text(resolvingLink ? "Getting the link from TorBox…" : controller.phase)
                    .font(NuvioFont.inter(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(32)
            .frame(maxWidth: 640)
            .allowsHitTesting(false)
            VStack {
                exitBar(showTitle: false)
                Spacer()
            }
        }
    }

    private func failureMessage(_ message: String) -> some View {
        ZStack {
            VStack(spacing: 14) {
                Text(stream.title)
                    .font(NuvioFont.inter(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                Text(message.localized)
                    .font(NuvioFont.inter(size: 14))
                    .foregroundStyle(NuvioTheme.textSecondary)
                    .multilineTextAlignment(.center)
                Button { dismiss() } label: {
                    Text("Choose another source")
                        .font(NuvioFont.inter(size: 15, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                        .background(.white, in: Capsule())
                }
                .padding(.top, 6)
            }
            .padding(32)
            .frame(maxWidth: 560)
            VStack {
                exitBar(showTitle: false)
                Spacer()
            }
        }
    }

    /// Close and "Sources" (back to the stream list, staying on the title).
    private func exitBar(showTitle: Bool) -> some View {
        HStack(spacing: 4) {
            Button { dismiss() } label: { icon("xmark.circle.fill") }
                .accessibilityLabel("Close player")
            if showTitle {
                Text(stream.title)
                    .font(NuvioFont.inter(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            Spacer()
            Button { dismiss() } label: {
                Label("Sources", systemImage: "list.bullet")
                    .font(NuvioFont.inter(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.white.opacity(0.15), in: Capsule())
            }
            .padding(.trailing, 8)
            .accessibilityLabel("Change source")
        }
        .padding(.top, 4)
    }

    // MARK: - Controls

    private var controls: some View {
        VStack {
            HStack(spacing: 4) {
                Button { dismiss() } label: { icon("xmark.circle.fill") }
                    .accessibilityLabel("Close player")
                Text(stream.title)
                    .font(NuvioFont.inter(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer()
                IntroMarkMenu(stream: stream,
                              currentMs: { Int64(controller.timeMs) },
                              onMessage: { showToast($0) }) {
                    icon("flag")
                }
                speedMenu
                Button { cycleAspect() } label: { icon("aspectratio") }
                    .accessibilityLabel("Aspect ratio, \(controller.aspect.label)")
                if !controller.audioTracks.isEmpty {
                    Menu {
                        ForEach(controller.audioTracks) { track in
                            Button { controller.selectAudio(track) } label: {
                                menuRow(track.name, checked: track.id == controller.currentAudio)
                            }
                        }
                    } label: { icon("speaker.wave.2.fill") }
                }
                Menu {
                    Button { controller.selectSubtitle(nil) } label: {
                        menuRow("Off", checked: controller.currentSubtitle < 0)
                    }
                    ForEach(controller.subtitleTracks) { track in
                        Button { controller.selectSubtitle(track) } label: {
                            menuRow(track.name, checked: track.id == controller.currentSubtitle)
                        }
                    }
                    if !controller.externalSubtitles.isEmpty {
                        Section("From addons") {
                            ForEach(controller.externalSubtitles.prefix(30)) { subtitle in
                                Button(subtitle.label) { controller.selectExternal(subtitle) }
                            }
                        }
                    }
                } label: { icon("captions.bubble") }
                Button { dismiss() } label: {
                    Label("Sources", systemImage: "list.bullet")
                        .font(NuvioFont.inter(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.15), in: Capsule())
                }
                .padding(.trailing, 8)
                .accessibilityLabel("Change source")
            }
            .padding(.top, 4)
            .background(LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))

            Spacer()

            HStack(spacing: 48) {
                Button { controller.jump(seconds: -10); scheduleHide() } label: { bigIcon("gobackward.10") }
                Button { controller.togglePlay(); scheduleHide() } label: {
                    bigIcon(controller.isPlaying ? "pause.fill" : "play.fill")
                }
                Button { controller.jump(seconds: 10); scheduleHide() } label: { bigIcon("goforward.10") }
            }

            Spacer()

            VStack(spacing: 6) {
                Slider(value: Binding(
                    get: { scrubbing ?? fraction },
                    set: { scrubbing = $0 }
                ), in: 0...1) { editing in
                    if !editing, let value = scrubbing {
                        controller.seek(toFraction: value)
                        scrubbing = nil
                        scheduleHide()
                    } else {
                        hideTask?.cancel()
                    }
                }
                .tint(.white)
                HStack {
                    Text(Self.format(displayedMs))
                    Spacer()
                    Text(Self.format(controller.lengthMs))
                }
                .font(NuvioFont.inter(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
        }
    }

    /// Playback Speed (player_speed_title), 0.5x to 2x.
    private var speedMenu: some View {
        Menu {
            Section("Playback Speed") {
                ForEach(PlayerSettings.speeds, id: \.self) { speed in
                    Button {
                        controller.setRate(Float(speed))
                        scheduleHide()
                    } label: {
                        menuRow(PlayerSettings.speedLabel(speed), checked: abs(Double(controller.rate) - speed) < 0.01)
                    }
                }
            }
        } label: {
            if abs(controller.rate - 1) < 0.01 {
                icon("speedometer")
            } else {
                Text(PlayerSettings.speedLabel(Double(controller.rate)))
                    .font(NuvioFont.inter(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 14)
            }
        }
        .accessibilityLabel("Playback speed")
    }

    private var fraction: Double {
        controller.lengthMs > 0 ? Double(controller.timeMs) / Double(controller.lengthMs) : 0
    }

    private var displayedMs: Int32 {
        if let scrubbing { return Int32(scrubbing * Double(controller.lengthMs)) }
        if let swipeSeekMs { return swipeSeekMs }
        return controller.timeMs
    }

    private func toggleControls() {
        controlsVisible.toggle()
        if controlsVisible { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, controller.isPlaying, scrubbing == nil, swipeSeekMs == nil else { return }
            controlsVisible = false
        }
    }

    @ViewBuilder
    private func menuRow(_ title: String, checked: Bool) -> some View {
        if checked { Label(title.localized, systemImage: "checkmark") } else { Text(title.localized) }
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.title2)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.white)
            .padding(14)
    }

    private func bigIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 40, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 72, height: 72)
            .contentShape(Rectangle())
    }

    static func format(_ ms: Int32) -> String {
        let total = max(0, Int(ms) / 1000)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }
}

/// The double-tap ripple: a soft panel over the tapped third with an
/// expanding circle and the total skipped ("20 seconds").
private struct SeekRippleView: View {
    let ripple: StreamPlayerView.SeekRipple

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                RippleCircle(diameter: proxy.size.height * 0.45)
                    .id(ripple.tap)
                VStack(spacing: 6) {
                    Image(systemName: ripple.forward ? "forward.fill" : "backward.fill")
                        .font(.system(size: 26, weight: .semibold))
                    Text("\(ripple.seconds) seconds")
                        .font(NuvioFont.inter(size: 14, weight: .semibold))
                }
                .foregroundStyle(.white)
            }
            .frame(width: proxy.size.width / 3, height: proxy.size.height)
            .background(Color.white.opacity(0.08))
            .clipped()
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: ripple.forward ? .trailing : .leading)
        }
        .allowsHitTesting(false)
    }
}

private struct RippleCircle: View {
    let diameter: CGFloat
    @State private var expanded = false

    var body: some View {
        Circle()
            .fill(Color.white.opacity(expanded ? 0 : 0.3))
            .frame(width: diameter, height: diameter)
            .scaleEffect(expanded ? 2.2 : 0.4)
            .onAppear {
                withAnimation(.easeOut(duration: 0.55)) { expanded = true }
            }
    }
}

/// Bridges `PlayerGestureView` into SwiftUI; the closures are refreshed on
/// every update so they always see the current view state.
struct PlayerGestureLayer: UIViewRepresentable {
    var gesturesEnabled: Bool
    var onTap: () -> Void
    var onSeekTap: (Bool) -> Void
    var onAdjust: (PlayerGestureView.Adjust, Float) -> Void
    var onAdjustEnded: () -> Void
    var onSwipeSeek: (CGFloat) -> Void
    var onSwipeSeekEnded: (Bool) -> Void
    var onClose: () -> Void

    func makeUIView(context: Context) -> PlayerGestureView {
        PlayerGestureView(frame: .zero)
    }

    func updateUIView(_ view: PlayerGestureView, context: Context) {
        view.gesturesEnabled = gesturesEnabled
        view.onTap = onTap
        view.onSeekTap = onSeekTap
        view.onAdjust = onAdjust
        view.onAdjustEnded = onAdjustEnded
        view.onSwipeSeek = onSwipeSeek
        view.onSwipeSeekEnded = onSwipeSeekEnded
        view.onClose = onClose
    }
}

/// The player's touch layer (iOS only; the TV source has no touch input).
/// - Single tap: toggles the controls. In the middle third at once; in the
///   left / right thirds after a short wait for a second tap (double tap).
/// - Double tap left / right third: skip back / forward. More taps on the
///   same side right after keep skipping (each adds another step).
/// - Vertical swipe: brightness on the left half, volume on the right half
///   (the system volume, set through MPVolumeView's slider).
/// - Horizontal swipe: seek with a preview, applied on release.
/// - Swipe down that starts at the top edge (or anywhere, with gestures
///   off): closes the player.
final class PlayerGestureView: UIView {
    enum Adjust: Equatable {
        case brightness, volume
    }

    private enum PanMode {
        case idle, adjust(Adjust), seek, close
    }

    var gesturesEnabled = true
    var onTap: () -> Void = {}
    var onSeekTap: (Bool) -> Void = { _ in }
    var onAdjust: (Adjust, Float) -> Void = { _, _ in }
    var onAdjustEnded: () -> Void = {}
    var onSwipeSeek: (CGFloat) -> Void = { _ in }
    var onSwipeSeekEnded: (Bool) -> Void = { _ in }
    var onClose: () -> Void = {}

    /// How long a tap on a side waits for a second tap.
    private let doubleTapWindow: TimeInterval = 0.28
    private var pendingTap: Task<Void, Never>?
    private var pendingTapSide = 0
    private var seekStreakSide = 0
    private var seekStreakTime: CFTimeInterval = 0
    private var panMode: PanMode = .idle
    private var lastPanY: CGFloat = 0
    private var level: Float = 0
    private var originalBrightness: CGFloat?
    /// Off screen; it carries the system volume slider and keeps the system
    /// volume HUD away while the player shows its own indicator.
    private let volumeView: MPVolumeView

    override init(frame: CGRect) {
        volumeView = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 10, height: 10))
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = false
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        volumeView.alpha = 0.01
        volumeView.isUserInteractionEnabled = false
        addSubview(volumeView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        // Leaving the screen (player closed): give the screen its brightness back.
        if newWindow == nil {
            pendingTap?.cancel()
            pendingTap = nil
            if let originalBrightness, let screen = window?.windowScene?.screen {
                screen.brightness = originalBrightness
            }
            originalBrightness = nil
        }
    }

    // MARK: Taps

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        let width = max(bounds.width, 1)
        let x = recognizer.location(in: self).x
        let side = x < width / 3 ? -1 : (x > width * 2 / 3 ? 1 : 0)
        guard gesturesEnabled, side != 0 else {
            flushPendingTap()
            onTap()
            return
        }
        let now = CACurrentMediaTime()
        if seekStreakSide == side, now - seekStreakTime < 0.7 {
            seekStreakTime = now
            onSeekTap(side > 0)
            return
        }
        if let pending = pendingTap, pendingTapSide == side {
            pending.cancel()
            pendingTap = nil
            seekStreakSide = side
            seekStreakTime = now
            onSeekTap(side > 0)
            return
        }
        flushPendingTap()
        seekStreakSide = 0
        pendingTapSide = side
        let wait = UInt64(doubleTapWindow * 1_000_000_000)
        pendingTap = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: wait)
            guard !Task.isCancelled, let self else { return }
            self.pendingTap = nil
            self.onTap()
        }
    }

    /// Runs a waiting single tap now (another touch started elsewhere).
    private func flushPendingTap() {
        guard let pending = pendingTap else { return }
        pending.cancel()
        pendingTap = nil
        onTap()
    }

    // MARK: Swipes

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: self)
        switch recognizer.state {
        case .began:
            let location = recognizer.location(in: self)
            let origin = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
            lastPanY = translation.y
            if abs(translation.y) >= abs(translation.x) {
                if translation.y > 0, !gesturesEnabled || origin.y < bounds.height * 0.15 {
                    panMode = .close
                } else if gesturesEnabled {
                    let kind: Adjust = origin.x < bounds.width / 2 ? .brightness : .volume
                    panMode = .adjust(kind)
                    level = currentLevel(kind)
                    onAdjust(kind, level)
                } else {
                    panMode = .idle
                }
            } else {
                panMode = gesturesEnabled ? .seek : .idle
            }
        case .changed:
            switch panMode {
            case .adjust(let kind):
                // Upward raises; about 80% of the height covers the whole range.
                let delta = Float((lastPanY - translation.y) / max(bounds.height * 0.8, 1))
                lastPanY = translation.y
                level = min(max(level + delta, 0), 1)
                apply(kind, level)
                onAdjust(kind, level)
            case .seek:
                onSwipeSeek(translation.x / max(bounds.width, 1))
            case .idle, .close:
                break
            }
        case .ended, .cancelled, .failed:
            let finished = recognizer.state == .ended
            switch panMode {
            case .adjust:
                onAdjustEnded()
            case .seek:
                onSwipeSeekEnded(finished)
            case .close:
                if finished, translation.y > 140, abs(translation.x) < translation.y { onClose() }
            case .idle:
                break
            }
            panMode = .idle
        default:
            break
        }
    }

    private func currentLevel(_ kind: Adjust) -> Float {
        switch kind {
        case .brightness:
            return Float(window?.windowScene?.screen.brightness ?? 0.5)
        case .volume:
            return AVAudioSession.sharedInstance().outputVolume
        }
    }

    private func apply(_ kind: Adjust, _ value: Float) {
        switch kind {
        case .brightness:
            guard let screen = window?.windowScene?.screen else { return }
            if originalBrightness == nil { originalBrightness = screen.brightness }
            screen.brightness = CGFloat(value)
        case .volume:
            // MPVolumeView's slider is the public way to set the system volume.
            guard let slider = volumeView.subviews.compactMap({ $0 as? UISlider }).first else { return }
            slider.setValue(value, animated: false)
            slider.sendActions(for: .valueChanged)
        }
    }
}

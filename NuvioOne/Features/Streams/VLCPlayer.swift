import Combine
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
        saveProgress()
        timer = nil
        player.stop()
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
    }

    func seek(toFraction fraction: Double) {
        guard lengthMs > 0 else { return }
        player.position = Float(max(0, min(1, fraction)))
        poll()
    }

    /// Moves to an absolute time (Live TV catch-up skips the lead-in of a whole-minute
    /// replay link once it plays). Ignored by streams libVLC can't seek.
    func seek(toMs ms: Int64) {
        player.time = VLCTime(int: Int32(clamping: ms))
        poll()
    }

    func jump(seconds: Int32) {
        if seconds >= 0 { player.jumpForward(seconds) } else { player.jumpBackward(-seconds) }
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
            if timeMs > 0 { started = true }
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
/// subtitle menus (embedded tracks + addon subtitles), close.
struct StreamPlayerView: View {
    let stream: PlayableStream

    @StateObject private var controller = VLCPlayerController()
    @State private var surface = UIView()
    @State private var controlsVisible = true
    @State private var scrubbing: Double?
    @State private var hideTask: Task<Void, Never>?
    @State private var resolvingLink = false
    @State private var resolveError: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VLCVideoSurface(view: surface)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            // Tap layer above the video: libVLC's drawable and its subviews
            // swallow touches, so taps never reached a gesture on the surface.
            Color.clear
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { toggleControls() }
                .gesture(DragGesture(minimumDistance: 40).onEnded { value in
                    // Swipe down to close, a second way out.
                    if value.translation.height > 140,
                       abs(value.translation.width) < value.translation.height { dismiss() }
                })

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
            }
        }
        .animation(.easeInOut(duration: 0.2), value: controlsVisible)
        .statusBarHidden(controller.started && !controlsVisible)
        .persistentSystemOverlays(controller.started && !controlsVisible ? .hidden : .automatic)
        .task { await begin() }
        .onChange(of: controller.started) { _, started in
            if started {
                controlsVisible = true
                scheduleHide()
            }
        }
        .onDisappear {
            hideTask?.cancel()
            controller.stop()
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
        if let type = stream.contentType, let videoId = stream.videoId {
            await controller.loadExternalSubtitles(type: type, videoId: videoId)
        }
    }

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
                Text(message)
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

    private var fraction: Double {
        controller.lengthMs > 0 ? Double(controller.timeMs) / Double(controller.lengthMs) : 0
    }

    private var displayedMs: Int32 {
        if let scrubbing { return Int32(scrubbing * Double(controller.lengthMs)) }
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
            guard !Task.isCancelled, controller.isPlaying, scrubbing == nil else { return }
            controlsVisible = false
        }
    }

    @ViewBuilder
    private func menuRow(_ title: String, checked: Bool) -> some View {
        if checked { Label(title, systemImage: "checkmark") } else { Text(title) }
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

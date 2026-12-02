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

    func start(url: URL, headers: [String: String], drawable: UIView,
               progress: ProgressContext? = nil, resumeMs: Int64? = nil) {
        self.progress = progress
        pendingResumeMs = resumeMs
        failed = false
        sawPlayback = false
        isBuffering = true
        timeMs = 0
        let media = VLCMedia(url: url)
        if let userAgent = headers.first(where: { $0.key.lowercased() == "user-agent" })?.value {
            media.addOption(":http-user-agent=\(userAgent)")
        }
        if let referer = headers.first(where: { $0.key.lowercased() == "referer" })?.value {
            media.addOption(":http-referrer=\(referer)")
        }
        media.addOption(":network-caching=3000")
        player.media = media
        player.drawable = drawable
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

    func togglePlay() {
        if player.isPlaying { player.pause() } else { player.play() }
        poll()
    }

    func seek(toFraction fraction: Double) {
        guard lengthMs > 0 else { return }
        player.position = Float(max(0, min(1, fraction)))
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
        timeMs = player.time.intValue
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
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VLCVideoSurface(view: surface)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { toggleControls() }

            if controller.failed {
                failureMessage
            } else if controller.isBuffering && controller.timeMs == 0 {
                ProgressView().controlSize(.large).tint(.white)
            }

            if controlsVisible || controller.failed {
                controls
            }
        }
        .statusBarHidden(!controlsVisible)
        .onAppear {
            controller.start(url: stream.url, headers: stream.headers, drawable: surface,
                             progress: stream.progress, resumeMs: stream.resumeMs)
            scheduleHide()
            if let type = stream.contentType, let videoId = stream.videoId {
                Task { await controller.loadExternalSubtitles(type: type, videoId: videoId) }
            }
        }
        .onDisappear {
            hideTask?.cancel()
            controller.stop()
        }
    }

    private var failureMessage: some View {
        VStack(spacing: 12) {
            Text(stream.title)
                .font(NuvioFont.inter(size: 18, weight: .semibold))
                .foregroundStyle(.white)
            Text("This stream couldn't be played. The link may have expired or the server refused it; try another stream.")
                .font(NuvioFont.inter(size: 14))
                .foregroundStyle(NuvioTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: 560)
    }

    private var controls: some View {
        VStack {
            HStack(spacing: 4) {
                Text(stream.title)
                    .font(NuvioFont.inter(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.leading, 20)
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
                Button { dismiss() } label: { icon("xmark.circle.fill") }
            }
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

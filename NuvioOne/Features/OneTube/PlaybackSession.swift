import AVFoundation
import Combine
import Foundation

/// One OneTube playback: resolves the stream, owns the AVPlayer, and drives
/// the source's player features off a 250 ms time observer:
/// - SponsorBlock auto-skip (YouTubeSponsorBlock.kt): a segment matches
///   when start <= pos < end - 400 ms, each is skipped once, seek to its
///   end, notice "Skipped: <label>" for about 2 s. Not for live videos.
/// - Up Next (YouTubeUpNext.kt): card when 12 s or less remain, countdown
///   = ceil(remaining), next video plays at the natural end. Candidates are
///   YouTube's autoplay pick, then suggestions; live and already played
///   videos are skipped. Off for live videos or with autoplay off.
/// - Captions: cues for the selected track, shown in the video overlay.
@MainActor
final class PlaybackSession: ObservableObject {
    enum Phase {
        case loading
        case playing
        case failed(String)
    }

    @Published private(set) var item: VideoItem
    @Published private(set) var phase: Phase = .loading
    @Published private(set) var skipNotice: String?
    @Published private(set) var upNext: VideoItem?
    @Published private(set) var upNextSeconds = 0
    @Published private(set) var caption: String?
    @Published private(set) var captionTracks: [CaptionTrack] = []
    @Published private(set) var selectedCaption: CaptionTrack?
    @Published private(set) var maxHeight = YouTubeSettings.preferredHeight

    let player = AVPlayer()

    var isPlaying: Bool {
        if case .playing = phase { return true }
        return false
    }

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var loadTask: Task<Void, Never>?
    private var captionTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var segments: [SponsorBlock.Segment] = []
    private var skippedStarts = Set<Double>()
    private var cues: [CaptionCue] = []
    private var candidates: [VideoItem] = []
    private var played = Set<String>()

    init(item: VideoItem) {
        self.item = item
    }

    func start() {
        guard timeObserver == nil else { return }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
        ) { [weak self] note in
            let ended = note.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.itemEnded(ended) }
        }
        play(item)
    }

    func stop() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        loadTask?.cancel()
        captionTask?.cancel()
        noticeTask?.cancel()
    }

    func playNextNow() {
        if let next = candidates.first { play(next) }
    }

    func selectCaption(_ track: CaptionTrack?) {
        captionTask?.cancel()
        selectedCaption = track
        cues = []
        caption = nil
        guard let track else { return }
        captionTask = Task { [weak self] in
            let loaded = await CaptionLoader.cues(for: track)
            guard !Task.isCancelled, let self, self.selectedCaption == track else { return }
            self.cues = loaded
        }
    }

    func setMaxHeight(_ height: Int) {
        maxHeight = height
        YouTubeSettings.preferredHeight = height
        applyQuality()
    }

    // MARK: - Loading

    private func play(_ video: VideoItem) {
        loadTask?.cancel()
        captionTask?.cancel()
        item = video
        phase = .loading
        upNext = nil
        segments = []
        skippedStarts = []
        cues = []
        caption = nil
        captionTracks = []
        selectedCaption = nil
        candidates = []
        played.insert(video.id)
        player.replaceCurrentItem(with: nil)
        loadTask = Task { [weak self] in await self?.load(video) }
    }

    private func load(_ video: VideoItem) async {
        let client = InnerTubeClient.shared
        do {
            let response = try await client.player(videoId: video.id)
            guard !Task.isCancelled else { return }
            if let playability = response.playabilityStatus, playability.status != "OK" {
                phase = .failed(playability.reason ?? "YouTube marked this video \(playability.status).")
                return
            }
            guard let stream = await StreamResolver().resolve(response) else {
                phase = .failed("No client returned an HLS or direct stream for this video.")
                return
            }
            guard !Task.isCancelled else { return }

            var options: [String: Any] = [:]
            if let userAgent = stream.userAgent {
                options["AVURLAssetHTTPHeaderFieldsKey"] = ["User-Agent": userAgent]
            }
            player.replaceCurrentItem(with: AVPlayerItem(asset: AVURLAsset(url: stream.url, options: options)))
            applyQuality()
            player.play()
            phase = .playing

            captionTracks = response.captionTracks
            if YouTubeSettings.autoSubtitles, let track = CaptionLoader.defaultTrack(in: captionTracks) {
                selectCaption(track)
            }

            let isLive = video.isLive
            async let fetchedSegments: [SponsorBlock.Segment] =
                (YouTubeSettings.sponsorBlockEnabled && !isLive)
                ? await SponsorBlock.segments(videoId: video.id, categories: YouTubeSettings.sponsorCategories)
                : []
            async let fetchedNext: UpNextInfo? = try? await client.next(videoId: video.id)
            let (newSegments, info) = await (fetchedSegments, fetchedNext)
            guard !Task.isCancelled else { return }
            segments = newSegments
            if let info {
                var seen = Set<String>()
                candidates = ([info.autoplay].compactMap { $0 } + info.suggestions).filter {
                    !$0.isLive && !played.contains($0.id) && seen.insert($0.id).inserted
                }
            }
        } catch let error as InnerTubeError {
            if !Task.isCancelled { phase = .failed(error.message) }
        } catch {
            if !Task.isCancelled { phase = .failed(error.localizedDescription) }
        }
    }

    private func applyQuality() {
        let height = CGFloat(maxHeight)
        player.currentItem?.preferredMaximumResolution =
            maxHeight == 0 ? .zero : CGSize(width: height * 16 / 9, height: height)
    }

    // MARK: - Ticks

    private func tick(_ time: Double) {
        guard case .playing = phase, time.isFinite else { return }

        if !item.isLive, let segment = segments.first(where: {
            $0.start <= time && time < $0.end - 0.4 && !skippedStarts.contains($0.start)
        }) {
            skippedStarts.insert(segment.start)
            player.seek(to: CMTime(seconds: segment.end, preferredTimescale: 600))
            if YouTubeSettings.sponsorBlockNotice {
                showNotice("Skipped: \(YouTubeSettings.sponsorLabel(segment.category))")
            }
        }

        let text = cues.first { $0.start <= time && time < $0.end }?.text
        if text != caption { caption = text }

        var nextCard: VideoItem?
        var seconds = 0
        if YouTubeSettings.autoplayNext, !item.isLive,
           let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0 {
            let remaining = duration - time
            if remaining <= 12, remaining > 0, let next = candidates.first {
                nextCard = next
                seconds = Int(remaining.rounded(.up))
            }
        }
        if nextCard?.id != upNext?.id { upNext = nextCard }
        if seconds != upNextSeconds { upNextSeconds = seconds }
    }

    private func itemEnded(_ ended: AVPlayerItem?) {
        guard let ended, ended === player.currentItem else { return }
        guard YouTubeSettings.autoplayNext, !item.isLive, let next = candidates.first else { return }
        play(next)
    }

    private func showNotice(_ text: String) {
        noticeTask?.cancel()
        skipNotice = text
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.skipNotice = nil
        }
    }
}

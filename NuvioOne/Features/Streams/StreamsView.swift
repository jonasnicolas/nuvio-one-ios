import AVKit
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
    }
}

struct StreamsView: View {
    let type: String
    let videoId: String
    let title: String

    @StateObject private var model = StreamsViewModel()
    @State private var playing: PlayableStream?
    @State private var notice: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NuvioSpacing.md) {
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
        .fullScreenCover(item: $playing) { stream in
            StreamPlayerView(stream: stream)
        }
        .alert("Can't play this stream yet", isPresented: Binding(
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
                    if stream.url == nil && stream.infoHash != nil { badge("Torrent") }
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
            playing = PlayableStream(url: url, headers: stream.requestHeaders, title: title)
        } else if stream.infoHash != nil {
            notice = "This is a torrent stream. Torrent streams play through a debrid service (TorBox), which is the next part being built. Streams with a direct link play now."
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
}

/// AVPlayer playback for addon streams. AVPlayer handles MP4/MOV/HLS with
/// H.264/HEVC and AAC; many addon files are MKV or carry AC3/DTS audio,
/// which need the VLC engine planned next. When AVPlayer fails, the screen
/// says so instead of sitting on a black frame.
struct StreamPlayerView: View {
    let stream: PlayableStream

    @State private var player: AVPlayer?
    @State private var failure: String?
    @State private var statusCancellable: AnyCancellable?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let failure {
                VStack(spacing: 12) {
                    Text(stream.title)
                        .font(NuvioFont.inter(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(failure)
                        .font(NuvioFont.inter(size: 14))
                        .foregroundStyle(NuvioTheme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(32)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VideoPlayer(player: player).ignoresSafeArea()
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)
                    .padding()
            }
        }
        .onAppear(perform: start)
        .onDisappear {
            player?.pause()
            player = nil
            statusCancellable = nil
        }
    }

    private func start() {
        var options: [String: Any] = [:]
        if !stream.headers.isEmpty { options["AVURLAssetHTTPHeaderFieldsKey"] = stream.headers }
        let item = AVPlayerItem(asset: AVURLAsset(url: stream.url, options: options))
        statusCancellable = item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { status in
                if status == .failed {
                    failure = "This file's format isn't supported by the built-in player (often MKV, or AC3/DTS audio). Support comes with the VLC player engine, the next part being built."
                }
            }
        let player = AVPlayer(playerItem: item)
        self.player = player
        player.play()
    }
}

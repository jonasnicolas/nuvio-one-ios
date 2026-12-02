import SwiftUI

/// Video detail page in OneTube's own chrome (DESIGN-SPEC.md section 8
/// palette and 0.90 density; the source's watch page reuses the same
/// hard-coded colors). Error/status text is YtRed, as in the source.
struct WatchView: View {
    let videoId: String
    var isLive: Bool = false
    /// Tapping a card plays at once, like the source (YouTubeScreen ItemCard
    /// -> viewModel.activate -> onPlay): the player opens as soon as the
    /// stream resolves, and closing it returns to the feed. This page only
    /// stays up while loading or when the video cannot play.
    var autoPlay: Bool = true

    @State private var details: PlayerResponse.VideoDetails?
    @State private var stream: ResolvedStream?
    @State private var statusText: String?
    @State private var showPlayer = false
    @State private var didAutoPlay = false
    @Environment(\.dismiss) private var dismiss

    private let client = InnerTubeClient.shared
    private let resolver = StreamResolver()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: YTStyle.d(12)) {
                ZStack {
                    Rectangle()
                        .fill(Color.black)
                    AsyncImage(url: URL(string: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg")) { image in
                        image.resizable().aspectRatio(contentMode: .fill)
                    } placeholder: {
                        Color.clear
                    }
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipped()

                if let details {
                    Text(details.title)
                        .font(YTStyle.font(20, .semibold))
                        .foregroundStyle(.white)
                    if let author = details.author {
                        Text(author)
                            .font(YTStyle.font(14))
                            .foregroundStyle(YTStyle.gray)
                    }
                    if let description = details.shortDescription {
                        Text(description)
                            .font(YTStyle.font(14))
                            .foregroundStyle(YTStyle.detailGray)
                            .lineLimit(6)
                    }
                }

                if let statusText {
                    Text(statusText)
                        .font(YTStyle.font(14))
                        .foregroundStyle(YTStyle.red)
                }

                Button {
                    showPlayer = true
                } label: {
                    Label(stream.map { "Play (\($0.label))" } ?? "Play",
                          systemImage: "play.fill")
                        .font(YTStyle.font(16, .semibold))
                        .foregroundStyle(stream == nil ? YTStyle.detailGray : .white)
                        .frame(maxWidth: .infinity)
                        .frame(height: YTStyle.d(52))
                        .background(stream == nil ? YTStyle.cardBackground : YTStyle.red,
                                    in: RoundedRectangle(cornerRadius: YTStyle.d(24)))
                }
                .buttonStyle(.plain)
                .disabled(stream == nil)
            }
            .padding(YTStyle.d(16))
        }
        .background(NuvioTheme.background)
        .navigationTitle("Watch")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task { await load() }
        .fullScreenCover(isPresented: $showPlayer, onDismiss: {
            if didAutoPlay { dismiss() }
        }) {
            if let stream {
                PlayerView(url: stream.url, userAgent: stream.userAgent, isLive: isLive)
            }
        }
    }

    private func load() async {
        do {
            let response = try await client.player(videoId: videoId)
            details = response.videoDetails
            if let playability = response.playabilityStatus, playability.status != "OK" {
                statusText = playability.reason ?? "YouTube marked this video \(playability.status)."
                return
            }
            stream = await resolver.resolve(response)
            if stream != nil, autoPlay, !didAutoPlay {
                didAutoPlay = true
                showPlayer = true
            }
            if stream == nil {
                statusText = "No client returned an HLS or direct stream for this video. Adaptive-only playback needs the DASH-capable player (VLCKit), the planned follow-up."
            }
        } catch let error as InnerTubeError {
            statusText = error.message
        } catch {
            statusText = error.localizedDescription
        }
    }
}

import SwiftUI

/// Full-screen playback for one video, presented straight from a feed card
/// (the source's ItemCard -> viewModel.activate -> onPlay: a tap plays, no
/// detail page in between). Resolution happens in here, behind the video's
/// thumbnail and a spinner, so a card tap always lands in this one screen.
/// The earlier design (push a Watch page, then present the player once the
/// stream resolved) needed repeated taps on device (build 20): a fast
/// resolve fired the presentation while the push animation was still
/// running, and UIKit dropped it.
struct PlaybackScreen: View {
    let item: VideoItem

    private enum Phase {
        case loading
        case ready(ResolvedStream)
        case failed(String)
    }

    @State private var phase: Phase = .loading
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch phase {
        case .ready(let stream):
            PlayerView(url: stream.url, userAgent: stream.userAgent, isLive: item.isLive)
        case .loading, .failed:
            placeholder
                .task { await resolve() }
        }
    }

    private var placeholder: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            AsyncImage(url: URL(string: "https://i.ytimg.com/vi/\(item.id)/hqdefault.jpg")) { image in
                image.resizable().aspectRatio(contentMode: .fit)
            } placeholder: {
                Color.clear
            }
            .opacity(0.35)
            .ignoresSafeArea()

            VStack(spacing: YTStyle.d(16)) {
                if case .failed(let message) = phase {
                    Text(item.title)
                        .font(YTStyle.font(18, .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    Text(message)
                        .font(YTStyle.font(14))
                        .foregroundStyle(YTStyle.red)
                        .multilineTextAlignment(.center)
                } else {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                }
            }
            .padding(YTStyle.d(32))
            .frame(maxWidth: 560)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)
                    .padding()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
    }

    private func resolve() async {
        guard case .loading = phase else { return }
        do {
            let response = try await InnerTubeClient.shared.player(videoId: item.id)
            if let playability = response.playabilityStatus, playability.status != "OK" {
                phase = .failed(playability.reason ?? "YouTube marked this video \(playability.status).")
                return
            }
            if let stream = await StreamResolver().resolve(response) {
                phase = .ready(stream)
            } else {
                phase = .failed("No client returned an HLS or direct stream for this video.")
            }
        } catch let error as InnerTubeError {
            phase = .failed(error.message)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

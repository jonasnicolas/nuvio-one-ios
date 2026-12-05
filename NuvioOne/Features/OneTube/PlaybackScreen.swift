import AVKit
import SwiftUI

/// Full-screen playback for one video, presented straight from a feed card
/// (the source's ItemCard -> viewModel.activate -> onPlay: a tap plays, no
/// detail page in between). Resolution happens in here, behind the video's
/// thumbnail and a spinner. Pushing a Watch page first and presenting the
/// player after the stream resolved needed repeated taps on device
/// (build 20): UIKit dropped presentations that fired mid-push.
struct PlaybackScreen: View {
    @StateObject private var session: PlaybackSession
    @Environment(\.dismiss) private var dismiss

    init(item: VideoItem) {
        _session = StateObject(wrappedValue: PlaybackSession(item: item))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch session.phase {
            case .playing:
                VideoPlayer(player: session.player) {
                    captionOverlay
                }
                .ignoresSafeArea()
            case .loading:
                placeholder(message: nil)
            case .failed(let message):
                placeholder(message: message)
            }

            if let notice = session.skipNotice {
                Text(notice)
                    .font(YTStyle.font(15, .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color(hex: 0x111114, alpha: 0.9), in: RoundedRectangle(cornerRadius: 10))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 110)
                    .allowsHitTesting(false)
            }

            if let next = session.upNext {
                upNextCard(next)
            }

            topBar
        }
        .onAppear { session.start() }
        .onDisappear { session.stop() }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(alignment: .top, spacing: 4) {
            // Player LIVE badge (YouTubeLiveBadge.kt, DESIGN-SPEC 8g):
            // #E50914 fill, radius 4, inner padding h8/v3, 12 pt Bold white.
            if session.item.isLive && session.isPlaying {
                Text("LIVE")
                    .font(NuvioFont.inter(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(YTStyle.playerLiveRed, in: RoundedRectangle(cornerRadius: 4))
                    .padding(20)
                    .allowsHitTesting(false)
            }
            Spacer()
            if !session.captionTracks.isEmpty {
                Menu {
                    Button {
                        session.selectCaption(nil)
                    } label: {
                        menuRow("Off", checked: session.selectedCaption == nil)
                    }
                    ForEach(session.captionTracks, id: \.self) { track in
                        Button {
                            session.selectCaption(track)
                        } label: {
                            menuRow(track.label, checked: session.selectedCaption == track)
                        }
                    }
                } label: {
                    barIcon(session.selectedCaption == nil ? "captions.bubble" : "captions.bubble.fill")
                }
            }
            if !session.item.isLive {
                Menu {
                    ForEach(YouTubeSettings.heightChoices, id: \.self) { height in
                        Button {
                            session.setMaxHeight(height)
                        } label: {
                            menuRow(YouTubeSettings.heightLabel(height), checked: session.maxHeight == height)
                        }
                    }
                } label: {
                    barIcon("gearshape.fill")
                }
            }
            Button {
                dismiss()
            } label: {
                barIcon("xmark.circle.fill")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func menuRow(_ title: String, checked: Bool) -> some View {
        if checked {
            Label(title.localized, systemImage: "checkmark")
        } else {
            Text(title.localized)
        }
    }

    private func barIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.title)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.white)
            .padding()
    }

    // MARK: - Captions

    /// The source's default subtitle style: white text, no background,
    /// black outline (width 2), size 120%, 5% up from the bottom.
    private var captionOverlay: some View {
        GeometryReader { geo in
            if let caption = session.caption {
                Text(caption.localized)
                    .font(.system(size: max(18, geo.size.height * 0.035) * 1.2, weight: .medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .shadow(color: .black, radius: 0, x: 1, y: 1)
                    .shadow(color: .black, radius: 0, x: -1, y: -1)
                    .shadow(color: .black, radius: 0, x: 1, y: -1)
                    .shadow(color: .black, radius: 0, x: -1, y: 1)
                    .shadow(color: .black.opacity(0.75), radius: 2)
                    .padding(.horizontal, geo.size.width * 0.08)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, geo.size.height * 0.05)
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: - Up Next card (YouTubeUpNext.kt)

    /// Bottom-end, end 28 / bottom 100, width 140, radius 8, #E6111114,
    /// 16:9 thumbnail, "Up next in N" 9 pt semibold #BBBBBB, title 10 pt
    /// white, 2 lines. Tapping it plays the next video now.
    private func upNextCard(_ next: VideoItem) -> some View {
        Button {
            session.playNextNow()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                AsyncImage(url: next.thumbnailURL ?? URL(string: "https://i.ytimg.com/vi/\(next.id)/hqdefault.jpg")) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Color.white.opacity(0.08)
                }
                .frame(width: 128, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                Text("Up next in \(session.upNextSeconds)")
                    .font(NuvioFont.inter(size: 9, weight: .semibold))
                    .foregroundStyle(Color(hex: 0xBBBBBB))
                Text(next.title)
                    .font(NuvioFont.inter(size: 10))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(6)
            .frame(width: 140, alignment: .leading)
            .background(Color(hex: 0x111114, alpha: 0.9), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .padding(.trailing, 28)
        .padding(.bottom, 100)
    }

    // MARK: - Loading / failure

    private func placeholder(message: String?) -> some View {
        ZStack {
            AsyncImage(url: URL(string: "https://i.ytimg.com/vi/\(session.item.id)/hqdefault.jpg")) { image in
                image.resizable().aspectRatio(contentMode: .fit)
            } placeholder: {
                Color.clear
            }
            .opacity(0.35)
            .ignoresSafeArea()

            VStack(spacing: YTStyle.d(16)) {
                if let message {
                    Text(session.item.title)
                        .font(YTStyle.font(18, .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    Text(message.localized)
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
        }
    }
}

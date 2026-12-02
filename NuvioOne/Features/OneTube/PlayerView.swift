import AVKit
import SwiftUI

struct PlayerView: View {
    let url: URL
    var userAgent: String? = nil
    var isLive: Bool = false

    @State private var player: AVPlayer?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VideoPlayer(player: player)
                .ignoresSafeArea()

            // Player LIVE badge (YouTubeLiveBadge.kt, DESIGN-SPEC 8g):
            // #E50914 fill, radius 4, inner padding h8/v3, 12 pt Bold white,
            // 20 pt from the corner. The source shows it while the player
            // controls are up; AVKit does not expose control visibility, so
            // it stays visible during live playback.
            if isLive {
                Text("LIVE")
                    .font(NuvioFont.inter(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(YTStyle.playerLiveRed, in: RoundedRectangle(cornerRadius: 4))
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .allowsHitTesting(false)
            }

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)
                    .padding()
            }
        }
        .onAppear {
            // Stream requests carry the minting client's user agent
            // (AVURLAssetHTTPHeaderFieldsKey is honored by AVFoundation
            // though not in its public headers).
            var options: [String: Any] = [:]
            if let userAgent {
                options["AVURLAssetHTTPHeaderFieldsKey"] = ["User-Agent": userAgent]
            }
            let asset = AVURLAsset(url: url, options: options)
            let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            self.player = player
            player.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}

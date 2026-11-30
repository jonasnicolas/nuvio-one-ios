import SwiftUI

struct WatchView: View {
    let videoId: String

    @State private var details: PlayerResponse.VideoDetails?
    @State private var stream: ResolvedStream?
    @State private var statusText: String?
    @State private var showPlayer = false

    private let client = InnerTubeClient.shared
    private let resolver = StreamResolver()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AsyncImage(url: URL(string: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg")) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Rectangle().fill(.quaternary)
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipped()

                if let details {
                    Text(details.title)
                        .font(.title3.weight(.semibold))
                    if let author = details.author {
                        Text(author).foregroundStyle(.secondary)
                    }
                    if let description = details.shortDescription {
                        Text(description)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(6)
                    }
                }

                if let statusText {
                    Text(statusText)
                        .font(.callout)
                        .foregroundStyle(.orange)
                }

                Button {
                    showPlayer = true
                } label: {
                    Label(stream.map { "Play (\($0.label))" } ?? "Play",
                          systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(stream == nil)
            }
            .padding()
        }
        .navigationTitle("Watch")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .fullScreenCover(isPresented: $showPlayer) {
            if let stream {
                PlayerView(url: stream.url)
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
            if stream == nil {
                statusText = "No directly playable stream in this response. Adaptive-only videos need the DASH manifest builder, which is the next P1 step."
            }
        } catch let error as InnerTubeError {
            statusText = error.message
        } catch {
            statusText = error.localizedDescription
        }
    }
}

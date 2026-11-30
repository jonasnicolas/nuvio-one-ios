import Combine
import SwiftUI

@MainActor
final class OneTubeViewModel: ObservableObject {
    @Published var items: [VideoItem] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let client = InnerTubeClient.shared

    func loadHome() async {
        guard items.isEmpty else { return }
        await run { try await self.client.homeFeed() }
    }

    func search(_ query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await run { try await self.client.search(query: trimmed) }
    }

    private func run(_ fetch: () async throws -> [VideoItem]) async {
        isLoading = true
        errorMessage = nil
        do {
            items = try await fetch()
            if items.isEmpty { errorMessage = "No videos came back." }
        } catch let error as InnerTubeError {
            errorMessage = error.message
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

struct OneTubeView: View {
    @StateObject private var model = OneTubeViewModel()
    @State private var query = ""

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("OneTube")
                .searchable(text: $query, prompt: "Search YouTube")
                .onSubmit(of: .search) {
                    Task { await model.search(query) }
                }
                .task { await model.loadHome() }
                .navigationDestination(for: VideoItem.self) { item in
                    WatchView(videoId: item.id)
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoading && model.items.isEmpty {
            ProgressView("Loading OneTube")
        } else if let error = model.errorMessage, model.items.isEmpty {
            ContentUnavailableView {
                Label("OneTube unavailable", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Retry") { Task { await model.loadHome() } }
            }
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 16) {
                    ForEach(model.items) { item in
                        NavigationLink(value: item) {
                            VideoCard(item: item)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
        }
    }
}

private struct VideoCard: View {
    let item: VideoItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                AsyncImage(url: item.thumbnailURL) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Rectangle().fill(.quaternary)
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipped()

                if item.isLive {
                    Text("LIVE")
                        .font(.caption2.bold())
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.red, in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(.white)
                        .padding(6)
                } else if let duration = item.durationText {
                    Text(duration)
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(.white)
                        .padding(6)
                }
            }

            Text(item.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if let channel = item.channel {
                Text(channel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let views = item.viewCountText {
                Text(views)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

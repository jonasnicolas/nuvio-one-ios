import Combine
import Foundation

/// What is being played, carried from the details page to the player so
/// progress can be recorded (the source's WatchProgress fields).
struct ProgressContext: Hashable {
    let contentId: String
    let contentType: String
    let name: String
    let poster: URL?
    let background: URL?
    let logo: URL?
    let videoId: String
    let season: Int?
    let episode: Int?
}

/// One saved position (domain/model/WatchProgress.kt): contentId,
/// contentType, name, poster, backdrop, logo, videoId, season, episode,
/// position, duration, lastWatched.
struct WatchProgress: Codable, Identifiable, Hashable {
    let contentId: String
    let contentType: String
    let name: String
    let poster: URL?
    let background: URL?
    let logo: URL?
    let videoId: String
    let season: Int?
    let episode: Int?
    var positionMs: Int64
    var durationMs: Int64
    var lastWatched: Date

    var id: String { contentId }
    var fraction: Double { durationMs > 0 ? Double(positionMs) / Double(durationMs) : 0 }
    /// Completed at 90% (WatchProgress.kt).
    var isCompleted: Bool { fraction >= 0.9 }
    var episodeLabel: String? {
        guard let season, let episode else { return nil }
        return "S\(season) E\(episode)"
    }
}

/// Local watch progress, latest entry per title. Saved every 90 s while
/// playing and on stop (PlayerRuntimeControllerPlaybackEvents.kt). The
/// source also syncs to Supabase; that waits for the backend values
/// (defect 3). Continue Watching = unfinished entries from the last
/// 30 days, newest first (HomeViewModel.kt), minus the movies and episodes
/// marked watched after they were last played (WatchedStore).
@MainActor
final class WatchProgressStore: ObservableObject {
    static let shared = WatchProgressStore()

    @Published private(set) var entries: [String: WatchProgress] = [:]

    private let key = "watch_progress_v1"
    private static let window: TimeInterval = 30 * 24 * 60 * 60

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: WatchProgress].self, from: data) {
            entries = decoded
        }
    }

    var continueWatching: [WatchProgress] {
        let cutoff = Date().addingTimeInterval(-Self.window)
        let watched = WatchedStore.shared
        return entries.values
            .filter { !$0.isCompleted && $0.lastWatched > cutoff && $0.positionMs > 5_000 }
            .filter { !watched.hides($0) }
            .sorted { $0.lastWatched > $1.lastWatched }
    }

    /// Saved position for one movie or episode, when unfinished.
    func resumePosition(videoId: String) -> Int64? {
        guard let entry = entries.values.first(where: { $0.videoId == videoId }),
              !entry.isCompleted, entry.positionMs > 5_000 else { return nil }
        return entry.positionMs
    }

    func record(_ context: ProgressContext, positionMs: Int64, durationMs: Int64) {
        guard durationMs > 0 else { return }
        entries[context.contentId] = WatchProgress(
            contentId: context.contentId, contentType: context.contentType, name: context.name,
            poster: context.poster, background: context.background, logo: context.logo,
            videoId: context.videoId, season: context.season, episode: context.episode,
            positionMs: positionMs, durationMs: durationMs, lastWatched: Date())
        save()
        if let entry = entries[context.contentId] {
            CloudSync.shared.pushProgress(entry)
            // Finished (90%): into the watched history, as markAsCompleted does.
            if entry.isCompleted { WatchedStore.shared.markCompleted(context) }
        }
    }

    func remove(_ entry: WatchProgress) {
        entries[entry.contentId] = nil
        save()
        CloudSync.shared.deleteProgress(entry)
    }

    /// Merges the account's entries (newest lastWatched wins) and returns
    /// the local entries that are newer than, or missing from, the account,
    /// so they can be pushed.
    func merge(_ remote: [WatchProgress]) -> [WatchProgress] {
        let remoteById = Dictionary(remote.map { ($0.contentId, $0) }, uniquingKeysWith: { a, b in a.lastWatched > b.lastWatched ? a : b })
        var toPush: [WatchProgress] = []
        for (id, local) in entries {
            if let theirs = remoteById[id], theirs.lastWatched >= local.lastWatched { continue }
            toPush.append(local)
        }
        for (id, theirs) in remoteById where (entries[id]?.lastWatched ?? .distantPast) < theirs.lastWatched {
            entries[id] = theirs
        }
        save()
        return toPush
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func format(_ ms: Int64) -> String {
        let total = max(0, Int(ms / 1000))
        let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
                         : String(format: "%d:%02d", minutes, seconds)
    }
}

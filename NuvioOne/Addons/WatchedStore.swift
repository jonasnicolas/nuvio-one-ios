import Combine
import Foundation

/// One title or episode marked as watched (domain/model/WatchedItem.kt:
/// contentId, contentType, title, season, episode, watchedAt). A movie has
/// no season / episode; an episode carries its show's contentId plus its
/// season and episode numbers (WatchedMutationKey).
struct WatchedItem: Codable, Identifiable, Hashable {
    let contentId: String
    let contentType: String
    let title: String
    let season: Int?
    let episode: Int?
    let watchedAt: Date

    var id: String { Self.key(contentId: contentId, season: season, episode: episode) }

    /// "tt123" for a movie, "tt123:1:5" for an episode (the same shape as a
    /// Stremio series video id, so it reads naturally in the account table).
    static func key(contentId: String, season: Int?, episode: Int?) -> String {
        guard let season, let episode else { return contentId }
        return "\(contentId):\(season):\(episode)"
    }
}

/// Local watched history (data/local/WatchedItemsPreferences.kt, local
/// mode): "Mark as watched" / "Mark as unwatched" on a movie's details, per
/// episode and per season (MetaDetailsViewModel.kt toggleMovieWatched,
/// toggleEpisodeWatched, markSeasonWatched, markPreviousEpisodesWatched).
/// Finishing a movie or episode in the player (90%) marks it too, as the
/// source's markAsCompleted does. Follows the Homeyo account through
/// CloudSync (watched_items, migration 20261206000000).
@MainActor
final class WatchedStore: ObservableObject {
    static let shared = WatchedStore()

    @Published private(set) var items: [String: WatchedItem] = [:]

    private let defaults = UserDefaults.standard
    private let storeKey = "watched_items.v1"

    private init() {
        if let data = defaults.data(forKey: storeKey),
           let decoded = try? JSONDecoder().decode([String: WatchedItem].self, from: data) {
            items = decoded
        }
    }

    func item(contentId: String, season: Int? = nil, episode: Int? = nil) -> WatchedItem? {
        items[WatchedItem.key(contentId: contentId, season: season, episode: episode)]
    }

    func isWatched(contentId: String, season: Int? = nil, episode: Int? = nil) -> Bool {
        item(contentId: contentId, season: season, episode: episode) != nil
    }

    /// Marks every item given (already-watched ones keep their time).
    /// Returns how many were newly marked. While Trakt is connected the new
    /// marks also go to Trakt's history (unless `pushToTrakt` is false).
    @discardableResult
    func mark(_ marks: [WatchedItem], pushToTrakt: Bool = true) -> Int {
        var added: [WatchedItem] = []
        for mark in marks where items[mark.id] == nil {
            items[mark.id] = mark
            added.append(mark)
        }
        guard !added.isEmpty else { return 0 }
        save()
        CloudSync.shared.pushWatched(added)
        if pushToTrakt { TraktSync.shared.pushAdded(added) }
        return added.count
    }

    /// Trakt import: adds the marks this device doesn't have (union; local
    /// marks are never removed or re-dated) without sending them back to
    /// Trakt. Returns how many were added.
    @discardableResult
    func importMarks(_ marks: [WatchedItem]) -> Int {
        var added: [WatchedItem] = []
        for mark in marks where items[mark.id] == nil {
            items[mark.id] = mark
            added.append(mark)
        }
        guard !added.isEmpty else { return 0 }
        save()
        CloudSync.shared.pushWatched(added)
        return added.count
    }

    /// Removes the marks with these keys; returns how many were removed.
    @discardableResult
    func unmark(keys: [String]) -> Int {
        var removed: [WatchedItem] = []
        for key in keys {
            if let item = items.removeValue(forKey: key) { removed.append(item) }
        }
        guard !removed.isEmpty else { return 0 }
        save()
        CloudSync.shared.deleteWatched(removed)
        TraktSync.shared.pushRemoved(removed)
        return removed.count
    }

    /// Player completion (WatchProgress.isCompleted, 90%): marks the movie
    /// or episode once.
    func markCompleted(_ context: ProgressContext) {
        let key = WatchedItem.key(contentId: context.contentId, season: context.season, episode: context.episode)
        guard items[key] == nil else { return }
        // The Trakt scrobble stop already adds this play to Trakt's history.
        mark([WatchedItem(contentId: context.contentId, contentType: context.contentType, title: context.name,
                          season: context.season, episode: context.episode, watchedAt: Date())],
             pushToTrakt: !TraktSync.scrobbleCovers(contentId: context.contentId))
    }

    /// Continue Watching drops an entry whose movie / episode was marked
    /// watched after it was last played.
    func hides(_ entry: WatchProgress) -> Bool {
        guard let mark = item(contentId: entry.contentId, season: entry.season, episode: entry.episode) else { return false }
        return mark.watchedAt >= entry.lastWatched
    }

    /// Show ids with at least one watched episode, with the show's title
    /// (This Week tracks these series too).
    var watchedSeries: [(id: String, title: String)] {
        var seen = Set<String>()
        var result: [(id: String, title: String)] = []
        for item in items.values.sorted(by: { $0.watchedAt > $1.watchedAt })
        where item.season != nil && seen.insert(item.contentId).inserted {
            result.append((id: item.contentId, title: item.title))
        }
        return result
    }

    /// Merges the account's marks (union by key, the earlier watchedAt
    /// kept); returns the local marks the account doesn't have.
    func merge(_ remote: [WatchedItem]) -> [WatchedItem] {
        let remoteKeys = Set(remote.map(\.id))
        for item in remote {
            if let local = items[item.id], local.watchedAt <= item.watchedAt { continue }
            items[item.id] = item
        }
        save()
        return items.values.filter { !remoteKeys.contains($0.id) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { defaults.set(data, forKey: storeKey) }
    }
}

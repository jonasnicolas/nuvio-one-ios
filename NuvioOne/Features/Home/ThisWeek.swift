import Combine
import Foundation

/// One episode for the This Week row: the show, the episode and when it
/// airs.
struct ThisWeekEpisode: Identifiable, Hashable {
    let show: MetaPreview
    let video: MetaVideo
    let releaseDate: Date

    var id: String { video.id }
    var hasAired: Bool { releaseDate <= Date() }

    var context: ProgressContext {
        ProgressContext(contentId: show.id, contentType: "series", name: show.name,
                        poster: show.poster, background: show.background, logo: show.logo,
                        videoId: video.id, season: video.season, episode: video.episode)
    }

    /// "S2 E5 · Aired Tue", "S2 E6 · Airs tomorrow".
    var subtitle: String {
        let calendar = Calendar.current
        let day: String
        if calendar.isDateInToday(releaseDate) {
            day = "today"
        } else if calendar.isDateInYesterday(releaseDate) {
            day = "yesterday"
        } else if calendar.isDateInTomorrow(releaseDate) {
            day = "tomorrow"
        } else {
            let formatter = DateFormatter()
            formatter.setLocalizedDateFormatFromTemplate("EEE")
            day = formatter.string(from: releaseDate)
        }
        return "S\(video.season) E\(video.episode ?? 0) · \(hasAired ? "Aired" : "Airs") \(day)"
    }
}

/// Home's "This Week" row (release test cases 52, 53): episodes of the
/// series the user follows that aired in the last 7 days or air in the
/// next 7. The TV source has no such row (its nearest equivalent is the
/// airing / release logic of Continue Watching:
/// ui/screens/home/ContinueWatchingAiringRules.kt,
/// ContinueWatchingReleaseRefresh.kt), so this follows the CSV: followed
/// series = series in the Library, in watch progress, or with a watched
/// episode; episodes come from each show's addon meta `videos[].released`.
/// Aired episodes come first (newest first), then upcoming ones (soonest
/// first). Shown when Settings > Home > This Week is on.
@MainActor
final class ThisWeekModel: ObservableObject {
    @Published private(set) var episodes: [ThisWeekEpisode] = []
    @Published private(set) var isLoading = false

    private var loadedIds: [String]?
    /// Only the latest load applies its result (a newer one, or a
    /// cancelled task, leaves the row as it was).
    private var generation = 0
    /// Meta requests for at most this many shows, the most recently
    /// played / added first.
    static let maxShows = 40
    static let window: TimeInterval = 7 * 24 * 60 * 60

    /// Followed series ids: watch progress (newest first), then Library,
    /// then shows with watched episodes.
    static func trackedSeriesIds() -> [String] {
        var seen = Set<String>()
        var ids: [String] = []
        let progress = WatchProgressStore.shared.entries.values
            .filter { $0.contentType == "series" }
            .sorted { $0.lastWatched > $1.lastWatched }
        for entry in progress where seen.insert(entry.contentId).inserted { ids.append(entry.contentId) }
        let library = LibraryStore.shared.items
            .filter { $0.type == "series" }
            .sorted { $0.addedAt > $1.addedAt }
        for item in library where seen.insert(item.id).inserted { ids.append(item.id) }
        for show in WatchedStore.shared.watchedSeries where seen.insert(show.id).inserted { ids.append(show.id) }
        return Array(ids.prefix(maxShows))
    }

    /// Loads unless the followed set is the one already loaded (`force`
    /// for pull to refresh).
    func load(force: Bool = false) async {
        let ids = Self.trackedSeriesIds()
        if !force, let loadedIds, loadedIds.sorted() == ids.sorted() { return }
        generation += 1
        let current = generation
        if ids.isEmpty {
            episodes = []
            loadedIds = ids
            isLoading = false
            return
        }
        isLoading = true
        await AddonStore.shared.load()
        let addons = AddonStore.shared.enabledAddons
        var details: [MetaDetail] = []
        // Four meta requests at a time.
        var index = 0
        while index < ids.count {
            let batch = Array(ids[index..<min(index + 4, ids.count)])
            await withTaskGroup(of: MetaDetail?.self) { group in
                for id in batch {
                    group.addTask { await AddonClient.meta(type: "series", id: id, addons: addons) }
                }
                for await detail in group {
                    if let detail { details.append(detail) }
                }
            }
            index += 4
        }
        guard current == generation else { return }
        isLoading = false
        // A cancelled load got no answers; keep what is on screen.
        guard !Task.isCancelled else { return }
        let now = Date()
        let start = now.addingTimeInterval(-Self.window)
        let end = now.addingTimeInterval(Self.window)
        var found: [ThisWeekEpisode] = []
        for detail in details {
            for video in detail.videos where video.season > 0 {
                guard let released = video.released, let date = Self.parseDate(released),
                      date >= start, date <= end else { continue }
                found.append(ThisWeekEpisode(show: detail.preview, video: video, releaseDate: date))
            }
        }
        let aired = found.filter(\.hasAired).sorted { $0.releaseDate > $1.releaseDate }
        let upcoming = found.filter { !$0.hasAired }.sorted { $0.releaseDate < $1.releaseDate }
        episodes = aired + upcoming
        loadedIds = ids
    }

    /// Addon `released` values: ISO 8601 with or without fractional
    /// seconds, or a bare yyyy-MM-dd.
    nonisolated static func parseDate(_ value: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: value) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: value) { return date }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = TimeZone(identifier: "UTC")
        day.dateFormat = "yyyy-MM-dd"
        return day.date(from: String(value.prefix(10)))
    }
}

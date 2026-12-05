import Combine
import Foundation

/// Account sync over Supabase PostgREST (tables in
/// supabase/migrations/20261204000000_homeyo_init.sql, row-level security
/// limits every call to the signed-in user's rows). The source syncs the
/// same things through RPCs (sync_push_watch_progress, sync_push_addons…);
/// Homeyo's own project uses plain tables.
/// - watch_progress: pulled on sign-in and merged (newest lastWatched
///   wins), each save / removal pushed.
/// - addons: on sign-in, the account's list is adopted when this device
///   still has only the defaults; otherwise the device's list is pushed.
///   Every change is pushed.
/// - plugin_repos / plugin_providers (migration 20261205000000): the same
///   rule as addons. Providers are keyed by repository URL + manifest id.
///   Pushes are debounced (1 s) so a run of switch taps sends one update.
/// - library_items (migration 20261205010000): union on sign-in.
/// - watched_items (migration 20261206000000): union on sign-in, each mark
///   and unmark pushed.
/// - home_catalog_settings (migration 20261206000000): one row per account;
///   the newer of the device's and the account's copy wins on sign-in,
///   changes pushed (debounced 1 s).
@MainActor
final class CloudSync {
    static let shared = CloudSync()

    private weak var auth: AuthService?
    private var stateWatch: AnyCancellable?
    private var syncing = false

    func attach(_ auth: AuthService) {
        self.auth = auth
        stateWatch = auth.$state
            .removeDuplicates()
            .sink { [weak self] state in
                if case .signedIn = state { Task { await self?.syncNow() } }
            }
    }

    func syncNow() async {
        guard !syncing, let credentials = await auth?.credentials() else { return }
        syncing = true
        defer { syncing = false }
        await pullProgress(credentials)
        await syncAddons(credentials)
        await syncPlugins(credentials)
        await syncLibrary(credentials)
        await syncWatched(credentials)
        await syncHomeLayout(credentials)
    }

    // MARK: - Watch progress

    private func pullProgress(_ credentials: (token: String, userId: String)) async {
        guard let rows = await request("GET", "watch_progress?select=*", credentials: credentials) as? [[String: Any]] else { return }
        let remote = rows.compactMap(Self.progress(from:))
        let merged = WatchProgressStore.shared.merge(remote)
        if !merged.isEmpty { await pushProgress(merged, credentials) }
    }

    func pushProgress(_ entry: WatchProgress) {
        Task {
            guard let credentials = await auth?.credentials() else { return }
            await pushProgress([entry], credentials)
        }
    }

    func deleteProgress(_ entry: WatchProgress) {
        Task {
            guard let credentials = await auth?.credentials() else { return }
            let id = entry.contentId.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? entry.contentId
            _ = await request("DELETE", "watch_progress?content_id=eq.\(id)", credentials: credentials)
        }
    }

    private func pushProgress(_ entries: [WatchProgress], _ credentials: (token: String, userId: String)) async {
        let iso = ISO8601DateFormatter()
        // nil must become NSNull: an Optional inside Any isn't valid JSON.
        func value(_ optional: Any?) -> Any { optional ?? NSNull() }
        let rows: [[String: Any]] = entries.map { entry in
            [
                "user_id": credentials.userId,
                "content_id": entry.contentId,
                "content_type": entry.contentType,
                "name": entry.name,
                "poster": value(entry.poster?.absoluteString),
                "background": value(entry.background?.absoluteString),
                "logo": value(entry.logo?.absoluteString),
                "video_id": entry.videoId,
                "season": value(entry.season),
                "episode": value(entry.episode),
                "position_ms": NSNumber(value: entry.positionMs),
                "duration_ms": NSNumber(value: entry.durationMs),
                "last_watched": iso.string(from: entry.lastWatched),
                "updated_at": iso.string(from: Date()),
            ]
        }
        _ = await request("POST", "watch_progress?on_conflict=user_id,content_id", credentials: credentials,
                          body: rows, upsert: true)
    }

    private static func progress(from row: [String: Any]) -> WatchProgress? {
        guard let contentId = row["content_id"] as? String,
              let videoId = row["video_id"] as? String,
              let name = row["name"] as? String else { return nil }
        let date = (row["last_watched"] as? String).flatMap(Self.parseDate) ?? Date.distantPast
        return WatchProgress(contentId: contentId, contentType: (row["content_type"] as? String) ?? "movie", name: name,
                             poster: AddonJSON.url(row["poster"]), background: AddonJSON.url(row["background"]),
                             logo: AddonJSON.url(row["logo"]), videoId: videoId,
                             season: AddonJSON.int(row["season"]), episode: AddonJSON.int(row["episode"]),
                             positionMs: Int64(AddonJSON.int(row["position_ms"]) ?? 0),
                             durationMs: Int64(AddonJSON.int(row["duration_ms"]) ?? 0),
                             lastWatched: date)
    }

    private static func parseDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }

    // MARK: - Addons

    private func syncAddons(_ credentials: (token: String, userId: String)) async {
        let store = AddonStore.shared
        await store.load()
        guard let rows = await request("GET", "addons?select=url,position,enabled&order=position",
                                       credentials: credentials) as? [[String: Any]] else { return }
        let remote = rows.compactMap { row -> (String, Bool)? in
            guard let url = row["url"] as? String else { return nil }
            return (url, (row["enabled"] as? Bool) ?? true)
        }
        if !remote.isEmpty && store.hasOnlyDefaults {
            await store.adopt(remote)
        } else {
            pushAddons(store.addons)
        }
    }

    func pushAddons(_ addons: [InstalledAddon]) {
        Task {
            guard let credentials = await auth?.credentials() else { return }
            // Replace the account's list with this device's.
            _ = await request("DELETE", "addons?user_id=eq.\(credentials.userId)", credentials: credentials)
            guard !addons.isEmpty else { return }
            let rows: [[String: Any]] = addons.enumerated().map { index, addon in
                ["user_id": credentials.userId, "url": addon.id, "position": index, "enabled": addon.enabled]
            }
            _ = await request("POST", "addons?on_conflict=user_id,url", credentials: credentials, body: rows, upsert: true)
        }
    }

    // MARK: - Plugins

    private var pluginPush: Task<Void, Never>?

    private func syncPlugins(_ credentials: (token: String, userId: String)) async {
        let store = PluginStore.shared
        guard let repoRows = await request("GET", "plugin_repos?select=url,position&order=position",
                                           credentials: credentials) as? [[String: Any]],
              let providerRows = await request("GET", "plugin_providers?select=repo_url,provider_id,enabled",
                                               credentials: credentials) as? [[String: Any]]
        else { return }
        var toggles: [String: [String: Bool]] = [:]
        for row in providerRows {
            guard let repo = row["repo_url"] as? String, let provider = row["provider_id"] as? String else { continue }
            toggles[repo, default: [:]][provider] = (row["enabled"] as? Bool) ?? true
        }
        let remote = repoRows.compactMap { row -> (url: String, toggles: [String: Bool])? in
            guard let url = row["url"] as? String else { return nil }
            return (url, toggles[url] ?? [:])
        }
        if !remote.isEmpty && store.repos.isEmpty {
            await store.adopt(remote)
        } else {
            pushPlugins(repos: store.repos, scrapers: store.scrapers)
        }
    }

    func pushPlugins(repos: [PluginRepo], scrapers: [PluginScraper]) {
        pluginPush?.cancel()
        pluginPush = Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, let credentials = await auth?.credentials() else { return }
            // Replace the account's list with this device's (providers go
            // with their repository: on delete cascade).
            _ = await request("DELETE", "plugin_repos?user_id=eq.\(credentials.userId)", credentials: credentials)
            guard !repos.isEmpty else { return }
            let repoRows: [[String: Any]] = repos.enumerated().map { index, repo in
                ["user_id": credentials.userId, "url": repo.url, "position": index, "name": repo.name]
            }
            _ = await request("POST", "plugin_repos?on_conflict=user_id,url", credentials: credentials,
                              body: repoRows, upsert: true)
            let urls = Dictionary(repos.map { ($0.id, $0.url) }, uniquingKeysWith: { first, _ in first })
            var seen = Set<String>()
            let providerRows: [[String: Any]] = scrapers.compactMap { scraper in
                guard let url = urls[scraper.repoId] else { return nil }
                let manifestId = PluginStore.manifestId(of: scraper)
                guard seen.insert(url + "|" + manifestId).inserted else { return nil }
                return ["user_id": credentials.userId, "repo_url": url,
                        "provider_id": manifestId, "enabled": scraper.enabled]
            }
            guard !providerRows.isEmpty else { return }
            _ = await request("POST", "plugin_providers?on_conflict=user_id,repo_url,provider_id",
                              credentials: credentials, body: providerRows, upsert: true)
        }
    }

    // MARK: - Library (migration 20261205010000)

    /// Union on sign-in (each title once, the earliest added time kept);
    /// adds and removals are pushed one by one like watch progress.
    private func syncLibrary(_ credentials: (token: String, userId: String)) async {
        guard let rows = await request("GET", "library_items?select=*", credentials: credentials) as? [[String: Any]] else { return }
        let remote = rows.compactMap(Self.libraryItem(from:))
        let missing = LibraryStore.shared.merge(remote)
        if !missing.isEmpty { await pushLibrary(missing, credentials) }
    }

    func pushLibrary(_ items: [LibraryItem]) {
        Task {
            guard let credentials = await auth?.credentials() else { return }
            await pushLibrary(items, credentials)
        }
    }

    func deleteLibrary(_ item: LibraryItem) {
        Task {
            guard let credentials = await auth?.credentials() else { return }
            let id = item.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? item.id
            let type = item.type.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? item.type
            _ = await request("DELETE", "library_items?content_id=eq.\(id)&content_type=eq.\(type)", credentials: credentials)
        }
    }

    private func pushLibrary(_ items: [LibraryItem], _ credentials: (token: String, userId: String)) async {
        let iso = ISO8601DateFormatter()
        func value(_ optional: Any?) -> Any { optional ?? NSNull() }
        let rows: [[String: Any]] = items.map { item in
            [
                "user_id": credentials.userId,
                "content_id": item.id,
                "content_type": item.type,
                "name": item.name,
                "poster": value(item.poster),
                "background": value(item.background),
                "logo": value(item.logo),
                "description": value(item.description),
                "release_info": value(item.releaseInfo),
                "imdb_rating": value(item.imdbRating),
                "genres": item.genres,
                "added_at": iso.string(from: item.addedAt),
            ]
        }
        _ = await request("POST", "library_items?on_conflict=user_id,content_type,content_id", credentials: credentials,
                          body: rows, upsert: true)
    }

    private static func libraryItem(from row: [String: Any]) -> LibraryItem? {
        guard let id = row["content_id"] as? String, let type = row["content_type"] as? String,
              let name = row["name"] as? String else { return nil }
        return LibraryItem(id: id, type: type, name: name,
                           poster: row["poster"] as? String, background: row["background"] as? String,
                           logo: row["logo"] as? String, description: row["description"] as? String,
                           releaseInfo: row["release_info"] as? String, imdbRating: AddonJSON.string(row["imdb_rating"]),
                           genres: row["genres"] as? [String] ?? [],
                           addedAt: (row["added_at"] as? String).flatMap(Self.parseDate) ?? Date())
    }

    // MARK: - Watched (migration 20261206000000)

    /// Union on sign-in (each mark once, the earliest time kept); marks and
    /// unmarks are pushed as they happen.
    private func syncWatched(_ credentials: (token: String, userId: String)) async {
        guard let rows = await request("GET", "watched_items?select=*", credentials: credentials) as? [[String: Any]] else { return }
        let remote = rows.compactMap(Self.watchedItem(from:))
        let missing = WatchedStore.shared.merge(remote)
        if !missing.isEmpty { await pushWatched(missing, credentials) }
    }

    func pushWatched(_ items: [WatchedItem]) {
        Task {
            guard let credentials = await auth?.credentials() else { return }
            await pushWatched(items, credentials)
        }
    }

    func deleteWatched(_ items: [WatchedItem]) {
        Task {
            guard let credentials = await auth?.credentials() else { return }
            for item in items {
                let key = item.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? item.id
                _ = await request("DELETE", "watched_items?item_key=eq.\(key)", credentials: credentials)
            }
        }
    }

    private func pushWatched(_ items: [WatchedItem], _ credentials: (token: String, userId: String)) async {
        let iso = ISO8601DateFormatter()
        // nil must become NSNull: an Optional inside Any isn't valid JSON.
        func value(_ optional: Int?) -> Any {
            if let optional { return NSNumber(value: optional) }
            return NSNull()
        }
        let rows: [[String: Any]] = items.map { item in
            [
                "user_id": credentials.userId,
                "item_key": item.id,
                "content_id": item.contentId,
                "content_type": item.contentType,
                "title": item.title,
                "season": value(item.season),
                "episode": value(item.episode),
                "watched_at": iso.string(from: item.watchedAt),
            ]
        }
        _ = await request("POST", "watched_items?on_conflict=user_id,item_key", credentials: credentials,
                          body: rows, upsert: true)
    }

    private static func watchedItem(from row: [String: Any]) -> WatchedItem? {
        guard let contentId = row["content_id"] as? String else { return nil }
        return WatchedItem(contentId: contentId, contentType: (row["content_type"] as? String) ?? "movie",
                           title: (row["title"] as? String) ?? "",
                           season: AddonJSON.int(row["season"]), episode: AddonJSON.int(row["episode"]),
                           watchedAt: (row["watched_at"] as? String).flatMap(Self.parseDate) ?? Date())
    }

    // MARK: - Home catalogs (migration 20261206000000)

    private var homeLayoutPush: Task<Void, Never>?

    /// The newer copy wins: the account's row is adopted when this device
    /// never changed its Home layout or changed it earlier; otherwise the
    /// device's copy is pushed.
    private func syncHomeLayout(_ credentials: (token: String, userId: String)) async {
        guard let rows = await request("GET", "home_catalog_settings?select=*", credentials: credentials) as? [[String: Any]] else { return }
        let settings = HomeLayoutSettings.shared
        if let row = rows.first,
           let remoteDate = (row["updated_at"] as? String).flatMap(Self.parseDate),
           settings.updatedAt.map({ $0 < remoteDate }) ?? true {
            settings.adopt(order: row["order_keys"] as? [String] ?? [],
                           disabled: row["disabled_keys"] as? [String] ?? [],
                           showThisWeek: (row["show_this_week"] as? Bool) ?? true,
                           updatedAt: remoteDate)
        } else if let local = settings.updatedAt {
            pushHomeLayout(order: settings.orderKeys, disabled: settings.disabledKeys.sorted(),
                           showThisWeek: settings.showThisWeek, updatedAt: local)
        }
    }

    func pushHomeLayout(order: [String], disabled: [String], showThisWeek: Bool, updatedAt: Date) {
        homeLayoutPush?.cancel()
        homeLayoutPush = Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, let credentials = await auth?.credentials() else { return }
            let row: [String: Any] = [
                "user_id": credentials.userId,
                "order_keys": order,
                "disabled_keys": disabled,
                "show_this_week": showThisWeek,
                "updated_at": ISO8601DateFormatter().string(from: updatedAt),
            ]
            _ = await request("POST", "home_catalog_settings?on_conflict=user_id", credentials: credentials,
                              body: [row], upsert: true)
        }
    }

    // MARK: - HTTP

    private func request(_ method: String, _ path: String, credentials: (token: String, userId: String),
                         body: Any? = nil, upsert: Bool = false) async -> Any? {
        guard let base = NuvioConfig.supabaseURL, let anonKey = NuvioConfig.supabaseAnonKey,
              let url = URL(string: "\(base)/rest/v1/\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(credentials.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if upsert { request.setValue("resolution=merge-duplicates,return=minimal", forHTTPHeaderField: "Prefer") }
        if let body {
            guard JSONSerialization.isValidJSONObject(body) else { return nil }
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        guard let result = try? await URLSession.shared.data(for: request),
              let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return result.0.isEmpty ? [:] : try? JSONSerialization.jsonObject(with: result.0)
    }
}

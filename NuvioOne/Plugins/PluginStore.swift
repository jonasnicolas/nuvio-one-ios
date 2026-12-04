import Combine
import Foundation

/// A plugin repository (the source's PluginRepository, NUVIO_JS only).
struct PluginRepo: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    let url: String              // canonical manifest URL
    var description: String?
    var lastUpdated: Date
    var scraperCount: Int
}

/// One provider (ScraperInfo): id "<repo id>:<manifest id>".
struct PluginScraper: Codable, Identifiable, Hashable {
    let id: String
    let repoId: String
    let name: String
    let version: String
    let filename: String
    let supportedTypes: [String]
    var enabled: Bool
    let logo: String?
    let description: String?

    func supports(_ type: String) -> Bool {
        let normalized = ["series", "show", "other"].contains(type) ? "tv" : type
        return supportedTypes.map { ["series", "show", "other"].contains($0) ? "tv" : $0 }.contains(normalized)
    }
}

enum PluginError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

/// Plugins (the source's core/plugin/PluginManager.kt, full flavour):
/// Nuvio JS repositories of scrapers run in JavaScriptCore. Settings >
/// Plugins manages them; the stream list runs every enabled provider that
/// supports the type, in parallel (10 at a time, 60 ms stagger, 120 s each)
/// and shows each provider's results as they arrive, after the addons.
@MainActor
final class PluginStore: ObservableObject {
    static let shared = PluginStore()

    @Published private(set) var repos: [PluginRepo] = []
    @Published private(set) var scrapers: [PluginScraper] = []
    /// "Enable plugin providers globally" (default on).
    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: "plugins.enabled") } }
    /// "Group plugin providers by repository" (default off).
    @Published var groupByRepo: Bool { didSet { defaults.set(groupByRepo, forKey: "plugins.group_by_repo") } }
    /// Optional TMDB key: exposed to scripts as TMDB_API_KEY, and used for
    /// IMDb -> TMDB when the metadata has no TMDB id.
    @Published var tmdbKey: String { didSet { defaults.set(tmdbKey, forKey: "plugins.tmdb_key") } }

    private let defaults = UserDefaults.standard
    private static let agent = "NuvioTV/1.0"
    private static let maxCode = 5 * 1024 * 1024
    static let maxConcurrent = 10
    static let scraperTimeout: TimeInterval = 120

    private init() {
        enabled = defaults.object(forKey: "plugins.enabled") as? Bool ?? true
        groupByRepo = defaults.object(forKey: "plugins.group_by_repo") as? Bool ?? false
        tmdbKey = defaults.string(forKey: "plugins.tmdb_key") ?? ""
        if let data = defaults.data(forKey: "plugins.repos"), let decoded = try? JSONDecoder().decode([PluginRepo].self, from: data) {
            repos = decoded
        }
        if let data = defaults.data(forKey: "plugins.scrapers"), let decoded = try? JSONDecoder().decode([PluginScraper].self, from: data) {
            scrapers = decoded
        }
    }

    func scrapers(in repo: PluginRepo) -> [PluginScraper] { scrapers.filter { $0.repoId == repo.id } }

    // MARK: - Repositories

    /// URL or short code (addRepository): short codes resolve through
    /// cutt.ly; other schemes become https; "/manifest.json" is appended.
    func addRepository(_ input: String) async throws -> (name: String, count: Int) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PluginError.message("Please enter a valid URL") }
        var url = trimmed
        if Self.isShortCode(trimmed) {
            guard let resolved = await Self.resolveShortCode(trimmed) else {
                throw PluginError.message("Couldn't resolve the short code \(trimmed)")
            }
            url = resolved
        }
        url = Self.canonicalManifestURL(Self.sanitizeScheme(url))
        if let existing = repos.first(where: { $0.url.lowercased() == url.lowercased() }) {
            return (existing.name, existing.scraperCount)
        }
        let repo = try await download(manifestURL: url, repoId: UUID().uuidString, keepToggles: [:])
        return (repo.name, repo.scraperCount)
    }

    func refresh(_ repo: PluginRepo) async throws {
        var toggles: [String: Bool] = [:]
        for scraper in scrapers(in: repo) { toggles[scraper.id] = scraper.enabled }
        _ = try await download(manifestURL: repo.url, repoId: repo.id, keepToggles: toggles)
    }

    func remove(_ repo: PluginRepo) {
        for scraper in scrapers(in: repo) { try? FileManager.default.removeItem(at: Self.codeURL(scraper.id)) }
        scrapers.removeAll { $0.repoId == repo.id }
        repos.removeAll { $0.id == repo.id }
        save()
    }

    func setEnabled(_ scraper: PluginScraper, _ on: Bool) {
        guard let index = scrapers.firstIndex(where: { $0.id == scraper.id }) else { return }
        scrapers[index].enabled = on
        save()
    }

    func setAll(in repo: PluginRepo, _ on: Bool) {
        for index in scrapers.indices where scrapers[index].repoId == repo.id { scrapers[index].enabled = on }
        save()
    }

    // MARK: - Account sync

    /// The provider's id in its repository manifest (device-independent;
    /// the local id is "<repo id>:<manifest id>").
    static func manifestId(of scraper: PluginScraper) -> String {
        String(scraper.id.dropFirst(scraper.repoId.count + 1))
    }

    /// Takes the account's repositories (manifest URL + provider switches
    /// by manifest id), downloading each. Used on sign-in by CloudSync when
    /// this device has no plugin repositories yet.
    func adopt(_ list: [(url: String, toggles: [String: Bool])]) async {
        adopting = true
        defer {
            adopting = false
            save()
        }
        for entry in list where !repos.contains(where: { $0.url.lowercased() == entry.url.lowercased() }) {
            let repoId = UUID().uuidString
            var toggles: [String: Bool] = [:]
            for (manifestId, on) in entry.toggles { toggles["\(repoId):\(manifestId)"] = on }
            _ = try? await download(manifestURL: entry.url, repoId: repoId, keepToggles: toggles)
        }
    }

    /// Known to crash on some content (PluginSafety.kt): off by default.
    static func isKnownUnsafe(_ id: String, _ name: String, _ filename: String) -> Bool {
        [id, name, filename].contains { $0.lowercased().contains("videasy") }
    }

    private func download(manifestURL: String, repoId: String, keepToggles: [String: Bool]) async throws -> PluginRepo {
        guard let url = URL(string: manifestURL), let data = await Self.get(url) else {
            throw PluginError.message("Couldn't download the repository")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PluginError.message("unrecognized format")
        }
        if json["pluginLists"] != nil || json["pluginList"] != nil {
            throw PluginError.message("This is a CloudStream repository. Its providers are Android code and can't run on iPhone or iPad.")
        }
        guard let name = json["name"] as? String, let list = json["scrapers"] as? [[String: Any]] else {
            throw PluginError.message("unrecognized format")
        }
        let base = manifestURL.components(separatedBy: "/").dropLast().joined(separator: "/")
        var downloaded: [PluginScraper] = []
        for entry in list {
            guard let manifestId = entry["id"] as? String, let filename = entry["filename"] as? String,
                  let scraperName = entry["name"] as? String else { continue }
            let codeURL = filename.hasPrefix("http") ? filename : "\(base)/\(filename)"
            guard let target = URL(string: codeURL), let code = await Self.get(target), code.count <= Self.maxCode else { continue }
            let id = "\(repoId):\(manifestId)"
            try? FileManager.default.createDirectory(at: Self.codeDirectory, withIntermediateDirectories: true)
            guard (try? code.write(to: Self.codeURL(id))) != nil else { continue }
            let defaultOn = (entry["enabled"] as? Bool ?? true) && !Self.isKnownUnsafe(manifestId, scraperName, filename)
            downloaded.append(PluginScraper(
                id: id, repoId: repoId, name: scraperName, version: AddonJSON.string(entry["version"]) ?? "",
                filename: filename, supportedTypes: entry["supportedTypes"] as? [String] ?? ["movie", "tv"],
                enabled: keepToggles[id] ?? defaultOn, logo: entry["logo"] as? String,
                description: entry["description"] as? String))
        }
        if downloaded.isEmpty { throw PluginError.message("The repository has no providers this app can load") }
        let repo = PluginRepo(id: repoId, name: name, url: manifestURL, description: json["description"] as? String,
                              lastUpdated: Date(), scraperCount: downloaded.count)
        repos.removeAll { $0.id == repoId }
        repos.append(repo)
        scrapers.removeAll { $0.repoId == repoId }
        scrapers += downloaded
        save()
        return repo
    }

    /// Set while adopting the account's list, so partial lists aren't pushed.
    private var adopting = false

    private func save() {
        if !adopting { CloudSync.shared.pushPlugins(repos: repos, scrapers: scrapers) }
        if let data = try? JSONEncoder().encode(repos) { defaults.set(data, forKey: "plugins.repos") }
        if let data = try? JSONEncoder().encode(scrapers) { defaults.set(data, forKey: "plugins.scrapers") }
    }

    // MARK: - Running

    /// Runs every enabled provider for one title; `onResult` gets each
    /// provider's streams as soon as it finishes.
    func run(tmdbId: String, type: String, season: Int?, episode: Int?,
             onResult: @escaping @MainActor (String, [AddonStream]) -> Void) async {
        guard enabled else { return }
        let mediaType = type == "movie" ? "movie" : "tv"
        let active = scrapers.filter { $0.enabled && $0.supports(mediaType) }
        guard !active.isEmpty else { return }
        let key = tmdbKey.isEmpty ? nil : tmdbKey
        let repoNames = Dictionary(repos.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let group = groupByRepo
        var index = 0
        while index < active.count {
            let batch = Array(active[index..<min(index + Self.maxConcurrent, active.count)])
            await withTaskGroup(of: Void.self) { tasks in
                for (offset, scraper) in batch.enumerated() {
                    guard let code = try? String(contentsOf: Self.codeURL(scraper.id), encoding: .utf8) else { continue }
                    // The source's mediaType: "series" only for scrapers that declare it, with S/E set.
                    let argType = mediaType == "tv" && scraper.supportedTypes.contains("series") && season != nil && episode != nil
                        ? "series" : mediaType
                    let label = group ? (repoNames[scraper.repoId] ?? scraper.name) : scraper.name
                    tasks.addTask {
                        try? await Task.sleep(nanoseconds: UInt64(offset) * 60_000_000)
                        let items = await PluginRuntime.shared.run(code: code, scraperId: scraper.id, tmdbId: tmdbId,
                                                                   mediaType: argType, season: season, episode: episode,
                                                                   tmdbKey: key)
                        let streams = Self.streams(from: items, scraperName: scraper.name, label: label)
                        await onResult(label, streams)
                    }
                }
            }
            index += Self.maxConcurrent
        }
    }

    /// One provider, ignoring its switch (Settings > Plugins > Test).
    func runSingle(_ scraper: PluginScraper, tmdbId: String, type: String, season: Int?, episode: Int?,
                   completion: @MainActor (Int) -> Void) async {
        guard let code = try? String(contentsOf: Self.codeURL(scraper.id), encoding: .utf8) else { completion(0); return }
        let argType = type == "movie" ? "movie" : (scraper.supportedTypes.contains("series") ? "series" : "tv")
        let items = await PluginRuntime.shared.run(code: code, scraperId: scraper.id, tmdbId: tmdbId, mediaType: argType,
                                                   season: season, episode: episode,
                                                   tmdbKey: tmdbKey.isEmpty ? nil : tmdbKey)
        completion(Self.streams(from: items, scraperName: scraper.name, label: scraper.name).count)
    }

    /// parseJsonResults + toPluginStream: name "(name ?: title ?: scraper)
    /// - quality", title, "size • language", headers, infoHash.
    nonisolated static func streams(from items: [[String: Any]], scraperName: String, label: String) -> [AddonStream] {
        var seen = Set<String>()
        return items.prefix(150).compactMap { item in
            let urlValue = (item["url"] as? String) ?? ((item["url"] as? [String: Any])?["url"] as? String)
            guard let url = urlValue, !url.contains("[object"), seen.insert(url).inserted else { return nil }
            let quality = item["quality"] as? String
            var name = (item["name"] as? String) ?? (item["title"] as? String) ?? scraperName
            if !name.contains(quality ?? "Unknown") { name += " - " + (quality ?? "Unknown") }
            let description = [item["size"] as? String, item["language"] as? String].compactMap { $0 }.joined(separator: " • ")
            var json: [String: Any] = ["name": name, "title": (item["title"] as? String) ?? name, "url": url]
            if !description.isEmpty { json["description"] = description }
            if let headers = item["headers"] as? [String: Any] {
                let strings = headers.compactMapValues { $0 as? String }
                if !strings.isEmpty { json["behaviorHints"] = ["proxyHeaders": ["request": strings]] }
            }
            if let hash = item["infoHash"] as? String { json["infoHash"] = hash }
            return AddonStream(json: json, addonName: label)
        }
    }

    // MARK: - Helpers

    private static var codeDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("plugin_code")
    }

    private static func codeURL(_ id: String) -> URL {
        codeDirectory.appendingPathComponent(id.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression) + ".js")
    }

    static func isShortCode(_ text: String) -> Bool {
        !text.contains("/") && !text.contains(".") && !text.contains("://")
            && text.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil
    }

    static func sanitizeScheme(_ text: String) -> String {
        guard let range = text.range(of: "://") else { return "https://" + text }
        let scheme = text[..<range.lowerBound].lowercased()
        return scheme == "http" || scheme == "https" ? text : "https://" + text[range.upperBound...]
    }

    static func canonicalManifestURL(_ text: String) -> String {
        var url = text
        while url.hasSuffix("/") { url.removeLast() }
        return url.hasSuffix("/manifest.json") || url.hasSuffix(".json") ? url : url + "/manifest.json"
    }

    /// cutt.ly/<code>: the redirect's Location (not followed).
    static func resolveShortCode(_ code: String) async -> String? {
        guard let url = URL(string: "https://cutt.ly/\(code)") else { return nil }
        let delegate = NoRedirect()
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        guard let result = try? await session.data(from: url),
              let http = result.1 as? HTTPURLResponse else { return nil }
        if let location = http.value(forHTTPHeaderField: "Location"), !location.isEmpty { return location }
        return http.url?.absoluteString == url.absoluteString ? nil : http.url?.absoluteString
    }

    private static func get(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else { return nil }
        return result.0
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// IMDb -> TMDB (TmdbService.ensureTmdbId): GET /3/find/{imdbId}
/// ?external_source=imdb_id, movie_results[0] or tv_results[0]. Needs a key.
enum TMDB {
    static func find(imdbId: String, key: String, series: Bool) async -> String? {
        guard !key.isEmpty,
              let url = URL(string: "https://api.themoviedb.org/3/find/\(imdbId)?external_source=imdb_id&api_key=\(key)"),
              let json = await AddonClient.fetchJSON(url) as? [String: Any] else { return nil }
        let first = series ? ["tv_results", "movie_results"] : ["movie_results", "tv_results"]
        for key in first {
            if let item = (json[key] as? [[String: Any]])?.first, let id = AddonJSON.string(item["id"]) { return id }
        }
        return nil
    }
}

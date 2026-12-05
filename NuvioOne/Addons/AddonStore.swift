import Combine
import Foundation

/// One installed addon: its canonical base URL (no /manifest.json, no
/// trailing slash), the query string it was configured with, and its
/// manifest once fetched.
struct InstalledAddon: Identifiable, Hashable {
    let baseURL: String
    let query: String
    var manifest: AddonManifest?
    var enabled: Bool

    var id: String { baseURL + query }
    var displayName: String { manifest?.name ?? URL(string: baseURL)?.host ?? baseURL }

    /// Every request re-appends the configured query after `.json`
    /// (AddonRepositoryImpl.kt).
    func url(path: String) -> URL? {
        URL(string: "\(baseURL)/\(path).json\(query)")
    }

    static func == (lhs: InstalledAddon, rhs: InstalledAddon) -> Bool { lhs.id == rhs.id && lhs.enabled == rhs.enabled }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Installed addons, in order, as the source keeps them (AddonPreferences.kt):
/// an ordered URL list (order is the addon order everywhere), per-URL enabled
/// states (default on), and a manifest cache with a 6 h TTL. A fresh install
/// gets Cinemeta and OpenSubtitles.
@MainActor
final class AddonStore: ObservableObject {
    static let shared = AddonStore()

    static let defaultURLs = [
        "https://v3-cinemeta.strem.io",
        "https://opensubtitles-v3.strem.io",
    ]

    @Published private(set) var addons: [InstalledAddon] = []
    @Published private(set) var isLoaded = false

    private let defaults = UserDefaults.standard
    private let urlsKey = "installed_addon_urls_ordered"
    private let enabledKey = "installed_addon_enabled_states"
    private let cacheKey = "addon_manifest_cache_v1"
    private let cacheTTL: TimeInterval = 6 * 60 * 60
    private var loadTask: Task<Void, Never>?
    private var refreshTask: Task<Int, Never>?
    /// When the last forced refresh finished (addon_refresh_done_subtitle).
    @Published private(set) var lastRefresh: Date?

    var enabledAddons: [InstalledAddon] { addons.filter { $0.enabled && $0.manifest != nil } }

    /// Loads installed addons, serving cached manifests at once and
    /// refreshing stale or missing ones from the network.
    func load() async {
        if let loadTask { return await loadTask.value }
        let task = Task { _ = await performLoad() }
        loadTask = task
        await task.value
    }

    /// Fetches every installed addon's manifest again, whatever its age
    /// (AddonManagerViewModel.kt requestAddonSyncNow; Home pull to refresh).
    /// An addon that can't be reached keeps its cached manifest. Returns how
    /// many addons could not be refreshed.
    @discardableResult
    func refresh() async -> Int {
        if let refreshTask { return await refreshTask.value }
        if let loadTask { await loadTask.value }
        let task = Task { await performLoad(force: true) }
        refreshTask = task
        let failed = await task.value
        refreshTask = nil
        loadTask = Task {}
        lastRefresh = Date()
        return failed
    }

    @discardableResult
    private func performLoad(force: Bool = false) async -> Int {
        let urls = (defaults.stringArray(forKey: urlsKey)) ?? Self.defaultURLs
        let enabled = defaults.dictionary(forKey: enabledKey) as? [String: Bool] ?? [:]
        let cache = defaults.dictionary(forKey: cacheKey) as? [String: [String: Any]] ?? [:]
        addons = urls.map { raw in
            let (base, query) = Self.canonical(raw)
            var addon = InstalledAddon(baseURL: base, query: query, manifest: nil,
                                       enabled: enabled[base + query] ?? true)
            if let entry = cache[base + query], let json = entry["json"] as? [String: Any] {
                addon.manifest = AddonManifest(json: json, addonURL: addon.id)
            }
            return addon
        }
        let now = Date().timeIntervalSince1970
        var failed = 0
        await withTaskGroup(of: (String, Data?).self) { group in
            for addon in addons {
                let fetchedAt = (cache[addon.id]?["fetchedAt"] as? Double) ?? 0
                guard force || addon.manifest == nil || now - fetchedAt > cacheTTL else { continue }
                let id = addon.id
                let url = addon.url(path: "manifest")
                group.addTask { (id, url == nil ? nil : await AddonClient.fetchData(url!)) }
            }
            for await (id, data) in group {
                guard let data, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let manifest = AddonManifest(json: json, addonURL: id),
                      let index = addons.firstIndex(where: { $0.id == id }) else {
                    failed += 1
                    continue
                }
                addons[index].manifest = manifest
                storeCache(id: id, json: json)
            }
        }
        isLoaded = true
        return failed
    }

    /// Installs an addon by its manifest URL (stremio:// accepted).
    /// Duplicates compare case-insensitively on the canonical URL.
    func add(urlString: String) async throws {
        let (base, query) = Self.canonical(urlString)
        guard URL(string: base)?.host != nil else { throw AddonError.badURL }
        if addons.contains(where: { $0.id.lowercased() == (base + query).lowercased() }) {
            throw AddonError.duplicate
        }
        var addon = InstalledAddon(baseURL: base, query: query, manifest: nil, enabled: true)
        guard let url = addon.url(path: "manifest"),
              let json = await AddonClient.fetchJSON(url) as? [String: Any] else { throw AddonError.manifest }
        // A Nuvio plugin repository (scrapers list), not a Stremio addon.
        if json["scrapers"] != nil { throw AddonError.pluginRepository }
        guard let manifest = AddonManifest(json: json, addonURL: addon.id) else { throw AddonError.manifest }
        addon.manifest = manifest
        storeCache(id: addon.id, json: json)
        addons.append(addon)
        save()
    }

    func remove(_ addon: InstalledAddon) {
        addons.removeAll { $0.id == addon.id }
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        addons.move(fromOffsets: source, toOffset: destination)
        save()
    }

    func setEnabled(_ addon: InstalledAddon, _ enabled: Bool) {
        guard let index = addons.firstIndex(where: { $0.id == addon.id }) else { return }
        addons[index].enabled = enabled
        save()
    }

    func addon(withID id: String) -> InstalledAddon? {
        addons.first { $0.id == id }
    }

    /// True while this device still has the fresh-install list.
    var hasOnlyDefaults: Bool {
        addons.map(\.id) == Self.defaultURLs && addons.allSatisfy(\.enabled)
    }

    /// Takes the account's list (URL with query, enabled), fetching
    /// manifests as needed. Used once on sign-in by CloudSync.
    func adopt(_ list: [(String, Bool)]) async {
        defaults.set(list.map { $0.0 }, forKey: urlsKey)
        var states: [String: Bool] = [:]
        for (url, enabled) in list { states[url] = enabled }
        defaults.set(states, forKey: enabledKey)
        loadTask = nil
        await load()
    }

    private func save() {
        CloudSync.shared.pushAddons(addons)
        defaults.set(addons.map(\.id), forKey: urlsKey)
        var states: [String: Bool] = [:]
        for addon in addons { states[addon.id] = addon.enabled }
        defaults.set(states, forKey: enabledKey)
    }

    /// Developer options > Clear addon manifest cache: forgets every cached
    /// manifest and fetches them again. Returns how many addons failed.
    @discardableResult
    func clearManifestCache() async -> Int {
        defaults.removeObject(forKey: cacheKey)
        return await refresh()
    }

    private func storeCache(id: String, json: [String: Any]) {
        var cache = defaults.dictionary(forKey: cacheKey) as? [String: [String: Any]] ?? [:]
        // Round-trip through JSON so only plist-safe values are stored.
        if let data = try? JSONSerialization.data(withJSONObject: json),
           let clean = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           PropertyListSerialization.propertyList(clean, isValidFor: .binary) {
            cache[id] = ["fetchedAt": Date().timeIntervalSince1970, "json": clean]
            defaults.set(cache, forKey: cacheKey)
        }
    }

    /// Canonical base = the URL without /manifest.json and trailing "/",
    /// query string kept separately (AddonRepositoryImpl.kt).
    nonisolated static func canonical(_ raw: String) -> (base: String, query: String) {
        var string = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if string.hasPrefix("stremio://") { string = "https://" + string.dropFirst("stremio://".count) }
        var query = ""
        if let mark = string.firstIndex(of: "?") {
            query = String(string[mark...])
            string = String(string[..<mark])
        }
        if string.hasSuffix("/manifest.json") { string = String(string.dropLast("/manifest.json".count)) }
        while string.hasSuffix("/") { string = String(string.dropLast()) }
        return (string, query)
    }
}

enum AddonError: LocalizedError {
    case badURL, duplicate, manifest, pluginRepository

    var errorDescription: String? {
        switch self {
        case .badURL: return "That doesn't look like an addon URL."
        case .duplicate: return "That addon is already installed."
        case .manifest: return "Couldn't read the addon's manifest."
        case .pluginRepository: return "That's a Nuvio plugin repository, not an addon. Add it in Settings > Plugins."
        }
    }
}

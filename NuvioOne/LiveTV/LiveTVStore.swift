import Combine
import Foundation

/// Live TV state: sources, channels, favorites / recents / last channel.
/// Sources (with Xtream passwords) are kept in the Keychain, unlike the
/// source which stores them in plain DataStore; channel lists are cached
/// for 24 h (playlistRefreshHours = 24).
@MainActor
final class LiveTVStore: ObservableObject {
    static let shared = LiveTVStore()

    @Published private(set) var sources: [LiveSource] = []
    @Published private(set) var channels: [LiveChannel] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errors: [String: String] = [:]
    /// Xtream account notes (expiry, status), per source id.
    @Published private(set) var accountNotes: [String: String] = [:]
    @Published private(set) var favorites: [String] = []
    @Published private(set) var recent: [String] = []

    private let keychainAccount = "livetv-sources"
    private let defaults = UserDefaults.standard
    private static let refreshInterval: TimeInterval = 24 * 60 * 60
    private static let defaultUA = "Mozilla/5.0 (Linux; Android 12; Android TV) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36"
    private var loaded = false
    /// One in-memory Stalker client (and session) per portal source
    /// (StalkerGateway.sessions); replaced when the source's config changes.
    private var stalkerClients: [String: StalkerClient] = [:]
    private var stalkerConfigs: [String: StalkerConfig] = [:]

    init() {
        if let data = KeychainStore.load(account: keychainAccount),
           let decoded = try? JSONDecoder().decode([LiveSource].self, from: data) {
            sources = decoded
        }
        favorites = defaults.stringArray(forKey: "livetv.favorites") ?? []
        lockedGroups = Set(defaults.stringArray(forKey: "livetv.locked_groups") ?? [])
        lockAdultContent = defaults.object(forKey: "livetv.lock_adult") as? Bool ?? true
        parentalPin = KeychainStore.load(account: Self.pinAccount).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        recent = defaults.stringArray(forKey: "livetv.recent") ?? []
    }

    var lastChannelKey: String? { defaults.string(forKey: "livetv.last_channel") }
    var lastGroup: String {
        get { defaults.string(forKey: "livetv.last_group") ?? ChannelGroup.all }
        set { defaults.set(newValue, forKey: "livetv.last_group") }
    }

    // MARK: - Parental controls (parental/ParentalControls.kt)

    private static let pinAccount = "livetv.parental_pin"
    private static let adultPattern = try? NSRegularExpression(
        pattern: #"(\bxxx\b|\badults?\b|\bporn|\b18\s*\+|\+\s*18\b|\berotic|\bplayboy\b|\bhustler\b|\bbrazzers\b|\bredlight\b|\bsexy?\b|\bnsfw\b)"#,
        options: [.caseInsensitive])

    /// A 4-digit PIN; empty = parental controls off. Kept in the Keychain.
    @Published private(set) var parentalPin: String
    /// "Lock Adult Content Automatically" (default on).
    @Published var lockAdultContent: Bool { didSet { defaults.set(lockAdultContent, forKey: "livetv.lock_adult") } }
    /// Groups locked by hand ("Lock with PIN").
    @Published private(set) var lockedGroups: Set<String>
    /// Groups opened with the PIN since the app started.
    @Published private(set) var unlockedGroups: Set<String> = []

    var parentalEnabled: Bool { parentalPin.count >= 4 }

    private var adultCache: [String: Bool] = [:]

    /// Group names like Adult, XXX or 18+ (memoized: checked for every channel).
    func isAdult(_ name: String) -> Bool {
        if let known = adultCache[name] { return known }
        let result = Self.adultPattern.map { $0.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil } ?? false
        adultCache[name] = result
        return result
    }

    /// Whether a group needs the PIN right now.
    func isLocked(groupId: String, name: String) -> Bool {
        guard parentalEnabled, !unlockedGroups.contains(groupId) else { return false }
        return lockedGroups.contains(groupId) || (lockAdultContent && isAdult(name))
    }

    func isLocked(_ channel: LiveChannel) -> Bool { isLocked(groupId: channel.groupId, name: channel.group) }

    /// True (and the group stays open until the app closes) if the PIN is right.
    func unlock(groupId: String, pin: String) -> Bool {
        guard checkPin(pin) else { return false }
        unlockedGroups.insert(groupId)
        return true
    }

    func checkPin(_ pin: String) -> Bool { pin.trimmingCharacters(in: .whitespaces) == parentalPin }

    func setPin(_ pin: String) {
        parentalPin = pin
        if pin.isEmpty {
            KeychainStore.clear(account: Self.pinAccount)
            unlockedGroups = []
        } else if let data = pin.data(using: .utf8) {
            KeychainStore.save(data, account: Self.pinAccount)
        }
    }

    func isGroupLockSet(_ groupId: String) -> Bool { lockedGroups.contains(groupId) }

    func setGroupLocked(_ groupId: String, _ locked: Bool) {
        if locked { lockedGroups.insert(groupId) } else { lockedGroups.remove(groupId) }
        unlockedGroups.remove(groupId)
        defaults.set(Array(lockedGroups), forKey: "livetv.locked_groups")
    }

    /// Every channel outside a locked group (All, Favorites, Recent, search).
    var unlockedChannels: [LiveChannel] { channels.filter { !isLocked($0) } }

    // MARK: - Groups

    var groups: [ChannelGroup] {
        var result: [ChannelGroup] = []
        let open = unlockedChannels
        let keys = Set(open.map(\.key))
        let favCount = favorites.filter { keys.contains($0) }.count
        if favCount > 0 { result.append(ChannelGroup(id: ChannelGroup.favorites, title: "Favorites", count: favCount)) }
        let recentCount = recent.filter { keys.contains($0) }.count
        if recentCount > 0 { result.append(ChannelGroup(id: ChannelGroup.recent, title: "Recently watched", count: recentCount)) }
        result.append(ChannelGroup(id: ChannelGroup.all, title: "All channels", count: open.count))
        var order: [String] = []
        var titles: [String: String] = [:]
        var counts: [String: Int] = [:]
        for channel in channels {
            if counts[channel.groupId] == nil { order.append(channel.groupId); titles[channel.groupId] = channel.group }
            counts[channel.groupId, default: 0] += 1
        }
        result += order.map { id in
            let title = titles[id] ?? id
            return ChannelGroup(id: id, title: title, count: counts[id] ?? 0, locked: isLocked(groupId: id, name: title))
        }
        return result
    }

    func channels(in groupId: String) -> [LiveChannel] {
        switch groupId {
        case ChannelGroup.all: return unlockedChannels
        case ChannelGroup.favorites:
            let byKey = Dictionary(unlockedChannels.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            return favorites.compactMap { byKey[$0] }
        case ChannelGroup.recent:
            let byKey = Dictionary(unlockedChannels.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            return recent.compactMap { byKey[$0] }
        default:
            let list = channels.filter { $0.groupId == groupId }
            if let first = list.first, isLocked(first) { return [] }
            return list
        }
    }

    func isFavorite(_ channel: LiveChannel) -> Bool { favorites.contains(channel.key) }

    func toggleFavorite(_ channel: LiveChannel) {
        if let index = favorites.firstIndex(of: channel.key) { favorites.remove(at: index) } else { favorites.append(channel.key) }
        defaults.set(favorites, forKey: "livetv.favorites")
    }

    /// Recently watched (at most 30) and the last channel.
    func didPlay(_ channel: LiveChannel) {
        recent.removeAll { $0 == channel.key }
        recent.insert(channel.key, at: 0)
        if recent.count > 30 { recent.removeLast(recent.count - 30) }
        defaults.set(recent, forKey: "livetv.recent")
        defaults.set(channel.key, forKey: "livetv.last_channel")
    }

    // MARK: - Sources

    func addXtream(name: String, server: String, username: String, password: String, guideURL: String) async {
        var source = LiveSource(kind: .xtream, name: name.isEmpty ? "Xtream" : name,
                                url: LiveSource.cleanServer(server),
                                username: username.trimmingCharacters(in: .whitespaces),
                                password: password, guideURL: guideURL.trimmingCharacters(in: .whitespaces))
        // A pasted get.php?username=&password= link fills empty fields.
        if (source.username.isEmpty || source.password.isEmpty),
           let components = URLComponents(string: server.trimmingCharacters(in: .whitespaces)) {
            let items = components.queryItems ?? []
            if source.username.isEmpty { source.username = items.first { $0.name == "username" }?.value ?? "" }
            if source.password.isEmpty { source.password = items.first { $0.name == "password" }?.value ?? "" }
        }
        sources.append(source)
        saveSources()
        await refresh(force: true)
    }

    func addM3U(name: String, url: String, guideURL: String, userAgent: String) async {
        let source = LiveSource(kind: .m3u, name: name.isEmpty ? "Playlist" : name,
                                url: url.trimmingCharacters(in: .whitespaces),
                                guideURL: guideURL.trimmingCharacters(in: .whitespaces),
                                userAgent: userAgent.trimmingCharacters(in: .whitespaces))
        sources.append(source)
        saveSources()
        await refresh(force: true)
    }

    /// LiveTvRepository.addStalker: name defaults to "Stalker portal"; an
    /// optional guide link is used alongside the portal's own guide.
    func addStalker(name: String, config: StalkerConfig, guideURL: String) async {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        let source = LiveSource(kind: .stalker, name: trimmedName.isEmpty ? "Stalker portal" : trimmedName,
                                url: config.portalUrl,
                                guideURL: guideURL.trimmingCharacters(in: .whitespaces),
                                stalker: config)
        sources.append(source)
        saveSources()
        await refresh(force: true)
    }

    func remove(_ source: LiveSource) {
        retireStalker(source.id)
        sources.removeAll { $0.id == source.id }
        try? FileManager.default.removeItem(at: cacheURL(source.id))
        saveSources()
        channels.removeAll { $0.sourceId == source.id }
        errors[source.id] = nil
    }

    func setEnabled(_ source: LiveSource, _ enabled: Bool) {
        guard let index = sources.firstIndex(where: { $0.id == source.id }) else { return }
        sources[index].enabled = enabled
        if !enabled { retireStalker(source.id) }
        saveSources()
        Task { await refresh(force: false) }
    }

    func move(from offsets: IndexSet, to destination: Int) {
        sources.move(fromOffsets: offsets, toOffset: destination)
        saveSources()
        Task { await refresh(force: false) }
    }

    private func saveSources() {
        if let data = try? JSONEncoder().encode(sources) {
            KeychainStore.save(data, account: keychainAccount)
        }
    }

    // MARK: - Loading

    func loadIfNeeded() async {
        guard !loaded else { return }
        loaded = true
        await refresh(force: false)
    }

    /// Loads every enabled source (cached for 24 h unless forced) plus the
    /// installed addons' "tv" catalogs, in source order.
    func refresh(force: Bool) async {
        isLoading = true
        defer { isLoading = false }
        var all: [LiveChannel] = []
        for source in sources where source.enabled {
            if !force, let cached = readCache(source.id) {
                all += cached
                continue
            }
            do {
                let list = try await download(source)
                errors[source.id] = nil
                writeCache(source.id, list)
                all += list
            } catch {
                errors[source.id] = error.localizedDescription
                if let stale = readCache(source.id, ignoreAge: true) { all += stale }
            }
        }
        all += await addonChannels()
        channels = Self.uniqueKeys(all)
    }

    private static func uniqueKeys(_ list: [LiveChannel]) -> [LiveChannel] {
        var seen: [String: Int] = [:]
        return list.map { channel in
            let count = seen[channel.key, default: 0] + 1
            seen[channel.key] = count
            guard count > 1 else { return channel }
            return LiveChannel(key: "\(channel.key)#\(count)", sourceId: channel.sourceId, name: channel.name,
                               tvgId: channel.tvgId, logo: channel.logo, groupId: channel.groupId,
                               group: channel.group, number: channel.number, url: channel.url,
                               headers: channel.headers, addonID: channel.addonID,
                               addonChannelId: channel.addonChannelId, stalkerRef: channel.stalkerRef,
                               catchup: channel.catchup)
        }
    }

    private func download(_ source: LiveSource) async throws -> [LiveChannel] {
        switch source.kind {
        case .xtream: return try await downloadXtream(source)
        case .m3u: return try await downloadM3U(source)
        case .stalker: return try await downloadStalker(source)
        }
    }

    // MARK: - Stalker portal

    private func stalkerClient(for source: LiveSource) throws -> StalkerClient {
        guard source.kind == .stalker, let config = source.stalker else { throw StalkerError.invalidConfig }
        if let existing = stalkerClients[source.id], stalkerConfigs[source.id] == config { return existing }
        retireStalker(source.id)
        let client = StalkerClient(config: config)
        stalkerClients[source.id] = client
        stalkerConfigs[source.id] = config
        return client
    }

    private func retireStalker(_ sourceId: String) {
        stalkerConfigs[sourceId] = nil
        if let old = stalkerClients.removeValue(forKey: sourceId) {
            Task { await old.invalidate() }
        }
    }

    /// LiveTvRepository.downloadStalker: genres (get_genres) and channels,
    /// grouped by genre in the portal's genre order ("Uncategorized" when a
    /// channel's genre is unknown). The stream URL stays empty: the portal's
    /// create_link runs at play time (resolveStalkerStream).
    private func downloadStalker(_ source: LiveSource) async throws -> [LiveChannel] {
        let client = try stalkerClient(for: source)
        let genres = try await client.liveGroups()
        let list = try await client.liveChannels()
        var genreNames: [String: String] = [:]
        var genreOrder: [String] = []
        for genre in genres where genreNames[genre.id] == nil {
            genreNames[genre.id] = genre.name
            genreOrder.append("\(source.id)::\(genre.name)")
        }
        let channels: [LiveChannel] = list.enumerated().map { index, channel in
            let groupTitle = channel.groupId.flatMap { genreNames[$0] } ?? "Uncategorized"
            let number = channel.number.flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil } ?? index + 1
            return LiveChannel(key: "\(source.id)|\(channel.id)|\(channel.name)", sourceId: source.id,
                               name: channel.name, tvgId: channel.id, logo: channel.logo,
                               groupId: "\(source.id)::\(groupTitle)", group: groupTitle,
                               number: number, url: "", headers: [:],
                               addonID: nil, addonChannelId: nil, stalkerRef: channel.stream)
        }
        var rank: [String: Int] = [:]
        for (offset, groupId) in genreOrder.enumerated() where rank[groupId] == nil { rank[groupId] = offset }
        return channels.enumerated().sorted { lhs, rhs in
            let l = rank[lhs.element.groupId] ?? Int.max, r = rank[rhs.element.groupId] ?? Int.max
            return l == r ? lhs.offset < rhs.offset : l < r
        }.map { $0.element }
    }

    /// The portal's create_link for a Stalker channel (StalkerGateway.resolve).
    /// Portal headers (MAG user agent, Referer) only go to a link on the
    /// portal's own origin; any other link gets the default user agent.
    func resolveStalkerStream(_ channel: LiveChannel) async throws -> (URL, [String: String]) {
        guard let ref = channel.stalkerRef,
              let source = sources.first(where: { $0.id == channel.sourceId && $0.kind == .stalker && $0.enabled }) else {
            throw StalkerError.staleSession
        }
        let client = try stalkerClient(for: source)
        let stream = try await client.resolve(ref)
        guard let url = URL(string: stream.url) else { throw StalkerError.linkUnavailable }
        var headers = try await client.mediaHeaders(for: stream.url)
        if headers["User-Agent"] == nil { headers["User-Agent"] = Self.defaultUA }
        return (url, headers)
    }

    /// The portal's own guide (get_epg_info, 72 hours ahead) for a Stalker
    /// source's channels, matched by the portal channel ID and kept from
    /// 24 h ago to 3 days ahead like the XMLTV guide. Empty on any failure.
    func stalkerGuide(for source: LiveSource, channels: [LiveChannel]) async -> [String: [EPGProgram]] {
        guard let client = try? stalkerClient(for: source),
              let programmes = try? await client.guide(hours: 72) else { return [:] }
        var keysByProvider: [String: [String]] = [:]
        for channel in channels {
            if let providerId = channel.stalkerRef?.providerId { keysByProvider[providerId, default: []].append(channel.key) }
        }
        let earliest = Date().addingTimeInterval(-24 * 3600)
        let latest = Date().addingTimeInterval(3 * 24 * 3600)
        var result: [String: [EPGProgram]] = [:]
        for programme in programmes {
            guard let keys = keysByProvider[programme.channelId] else { continue }
            let start = Date(timeIntervalSince1970: TimeInterval(programme.startMillis) / 1000)
            let stop = Date(timeIntervalSince1970: TimeInterval(programme.stopMillis) / 1000)
            guard stop > earliest, start < latest else { continue }
            let item = EPGProgram(start: start, stop: stop,
                                  title: programme.title.isEmpty ? "No information" : programme.title,
                                  subtitle: nil, description: programme.description)
            for key in keys { result[key, default: []].append(item) }
        }
        return result.mapValues { list in list.sorted { $0.start < $1.start } }
    }

    /// Xtream: player_api.php account check, get_live_categories,
    /// get_live_streams (array or number-keyed object). Stream URL
    /// {base}/live/{user}/{pass}/{stream_id}.{ext}; ext = ts unless the
    /// account allows only m3u8 (or the source's format setting).
    private func downloadXtream(_ source: LiveSource) async throws -> [LiveChannel] {
        let api = "\(source.url)/player_api.php?username=\(LiveSource.enc(source.username))&password=\(LiveSource.enc(source.password))"
        guard let info = try await getJSON(api, userAgent: Self.defaultUA) as? [String: Any] else {
            throw LiveTVError.message("The server didn't answer like an Xtream Codes server.")
        }
        let user = info["user_info"] as? [String: Any] ?? [:]
        if AddonJSON.string(user["auth"]) == "0" {
            throw LiveTVError.message("Login failed: check the username and password")
        }
        if let status = user["status"] as? String, status != "Active" {
            throw LiveTVError.message("Account \(status)")
        }
        // The server's time zone for catch-up links (LiveTvRepository: ZoneFinder.fromServerInfo
        // on every playlist update), read from the login answer already fetched here.
        if let zone = CatchupURLBuilder.zone(fromServerInfo: info["server_info"] as? [String: Any]) {
            setServerZone(zone, for: source.id)
        }
        if let expiry = AddonJSON.int(user["exp_date"]), expiry > 0 {
            let date = Date(timeIntervalSince1970: TimeInterval(expiry))
            let formatted = date.formatted(date: .abbreviated, time: .omitted)
            if date < Date() { throw LiveTVError.message("Account expired on \(formatted)") }
            let days = Int(date.timeIntervalSinceNow / 86_400)
            accountNotes[source.id] = days <= 7 ? "Expires on \(formatted) (\(days) days left)" : "Active until \(formatted)"
        }
        let formats = (user["allowed_output_formats"] as? [String]) ?? []
        let ext: String
        switch source.streamFormat {
        case "ts", "m3u8": ext = source.streamFormat
        default: ext = (!formats.contains("ts") && formats.contains("m3u8")) ? "m3u8" : "ts"
        }

        var categoryNames: [String: String] = [:]
        var categoryOrder: [String] = []
        if let categories = try? await getJSON(api + "&action=get_live_categories", userAgent: Self.defaultUA) as? [[String: Any]] {
            for category in categories {
                guard let id = AddonJSON.string(category["category_id"]) else { continue }
                categoryNames[id] = (category["category_name"] as? String) ?? id
                categoryOrder.append(id)
            }
        }
        let raw = try await getJSON(api + "&action=get_live_streams", userAgent: Self.defaultUA)
        let streams: [[String: Any]]
        if let list = raw as? [[String: Any]] {
            streams = list
        } else if let object = raw as? [String: Any] {
            streams = object.keys.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }.compactMap { object[$0] as? [String: Any] }
        } else {
            streams = []
        }
        let base = "\(source.url)/live/\(LiveSource.enc(source.username))/\(LiveSource.enc(source.password))"
        var counter = 0
        let channels: [LiveChannel] = streams.compactMap { stream in
            guard let streamId = AddonJSON.string(stream["stream_id"]) else { return nil }
            counter += 1
            let name = (stream["name"] as? String) ?? "Channel \(streamId)"
            let categoryId = AddonJSON.string(stream["category_id"])
            let groupTitle = categoryId.flatMap { categoryNames[$0] } ?? "Uncategorized"
            let tvgId = (stream["epg_channel_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            // tv_archive = 1: Xtream catch-up ("xc"), tv_archive_duration days (1 when 0 or missing).
            var catchup: CatchupInfo?
            if AddonJSON.string(stream["tv_archive"]) == "1" {
                let days = AddonJSON.int(stream["tv_archive_duration"]) ?? 0
                catchup = CatchupInfo(type: "xc", source: nil, days: days > 0 ? days : 1)
            }
            return LiveChannel(key: "\(source.id)|\(tvgId ?? "")|\(name)", sourceId: source.id, name: name,
                               tvgId: tvgId, logo: AddonJSON.url(stream["stream_icon"]),
                               groupId: "\(source.id)::\(groupTitle)", group: groupTitle,
                               number: AddonJSON.int(stream["num"]) ?? counter,
                               url: "\(base)/\(streamId).\(ext)", headers: ["User-Agent": Self.defaultUA],
                               addonID: nil, addonChannelId: nil, catchup: catchup)
        }
        // Keep the provider's category order.
        let rank = Dictionary(categoryOrder.enumerated().map { ("\(source.id)::\(categoryNames[$0.element] ?? $0.element)", $0.offset) },
                              uniquingKeysWith: { a, _ in a })
        return channels.enumerated().sorted { lhs, rhs in
            let l = rank[lhs.element.groupId] ?? Int.max, r = rank[rhs.element.groupId] ?? Int.max
            return l == r ? lhs.offset < rhs.offset : l < r
        }.map(\.element)
    }

    private func downloadM3U(_ source: LiveSource) async throws -> [LiveChannel] {
        let ua = source.userAgent.isEmpty ? Self.defaultUA : source.userAgent
        guard let url = URL(string: source.url) else { throw LiveTVError.message("That playlist link isn't valid.") }
        var request = URLRequest(url: url)
        request.setValue(ua, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 60
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw LiveTVError.message("The playlist server answered HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1).")
        }
        let parsed = M3UParser.parse(String(decoding: Gzip.inflateIfNeeded(data), as: UTF8.self))
        if parsed.entries.isEmpty { throw LiveTVError.message("The playlist has no channels.") }
        if source.guideURL.isEmpty, let guide = parsed.guideURL,
           let index = sources.firstIndex(where: { $0.id == source.id }) {
            sources[index].guideURL = guide
            saveSources()
        }
        return parsed.entries.enumerated().map { index, entry in
            let group = entry.group ?? "Uncategorized"
            var headers = entry.headers
            if headers["User-Agent"] == nil, !source.userAgent.isEmpty { headers["User-Agent"] = source.userAgent }
            return LiveChannel(key: "\(source.id)|\(entry.tvgId ?? "")|\(entry.name)", sourceId: source.id,
                               name: entry.name, tvgId: entry.tvgId, logo: entry.logo.flatMap { URL(string: $0) },
                               groupId: "\(source.id)::\(group)", group: group,
                               number: entry.number ?? index + 1, url: entry.url, headers: headers,
                               addonID: nil, addonChannelId: nil, catchup: entry.catchup)
        }
    }

    /// Installed addons' catalogs of type "tv" (AddonChannelRepository.kt):
    /// up to 5 pages; group "<addon> · <catalog>"; streams looked up at
    /// play time.
    private func addonChannels() async -> [LiveChannel] {
        await AddonStore.shared.load()
        var result: [LiveChannel] = []
        for addon in AddonStore.shared.enabledAddons {
            for catalog in (addon.manifest?.catalogs ?? []) where catalog.type == "tv" && catalog.requiredExtras.isEmpty {
                var items: [MetaPreview] = []
                var skip = 0
                for _ in 0..<5 {
                    let page = await AddonClient.catalog(catalog, addon: addon, skip: skip)
                    let fresh = page.filter { item in !items.contains { $0.id == item.id } }
                    if fresh.isEmpty { break }
                    items += fresh
                    if !catalog.supportsSkip || page.count < 100 { break }
                    skip += page.count
                }
                let groupId = "\(addon.id)::\(catalog.id)"
                let title = "\(addon.displayName) · \(catalog.name)"
                result += items.map { item in
                    LiveChannel(key: "\(addon.id)|\(item.id)|\(item.name)", sourceId: addon.id, name: item.name,
                                tvgId: item.id, logo: item.logo ?? item.poster, groupId: groupId, group: title,
                                number: 0, url: "", headers: [:], addonID: addon.id, addonChannelId: item.id)
                }
            }
        }
        return result
    }

    /// Addon channel streams at play time: http(s) links only, headers
    /// from behaviorHints.proxyHeaders.
    func resolveAddonStream(_ channel: LiveChannel) async -> (URL, [String: String])? {
        guard let addonID = channel.addonID, let channelId = channel.addonChannelId,
              let addon = AddonStore.shared.addon(withID: addonID) else { return nil }
        let streams = await AddonClient.streams(type: "tv", videoId: channelId, addon: addon)
        guard let stream = streams.first(where: { $0.url?.scheme?.hasPrefix("http") == true }),
              let url = stream.url else { return nil }
        return (url, stream.requestHeaders)
    }

    // MARK: - Catch-up

    /// Source id -> the server's time zone for catch-up links ("Europe/Amsterdam" or a
    /// worked-out "GMT+01:00"), kept across launches (PlaylistSource.serverTimezone).
    @Published private(set) var serverZones: [String: String] =
        (UserDefaults.standard.dictionary(forKey: "livetv.server_zones") as? [String: String]) ?? [:]
    /// Source id -> when the last time zone lookup failed (tried again after 2 minutes, ZONE_RETRY_MS).
    private var zoneFailedAt: [String: Date] = [:]
    /// Source id -> the kind of catch-up link that last worked there (CatchupUrlBuilder.linkForm;
    /// this session only, like LiveTvPlayerHooks.catchupForms).
    private(set) var catchupForms: [String: String] = [:]
    /// Source id -> HLS catch-up failed there and TS worked: ask for TS for the rest of the session.
    private(set) var catchupNoHls: Set<String> = []

    private func setServerZone(_ zone: String, for sourceId: String) {
        guard serverZones[sourceId] != zone else { return }
        serverZones[sourceId] = zone
        defaults.set(serverZones, forKey: "livetv.server_zones")
    }

    /// The link `url` worked for a replay whose first link was `primary` (onCatchupLinkWorked):
    /// that kind goes first next time. The "other clock" link can play an earlier show even
    /// when it's wrong, so it is never put first.
    func catchupLinkWorked(sourceId: String, url: String, primary: String) {
        let form = CatchupURLBuilder.linkForm(url, primary: primary)
        if !form.contains("+clock") { catchupForms[sourceId] = form }
        if primary.split(separator: "?").first.map({ $0.lowercased().hasSuffix(".m3u8") }) == true, form.hasPrefix("ts") {
            catchupNoHls.insert(sourceId)
        }
    }

    /// LiveTvRepository.learnServerZone: the server's time zone for a channel's source, asked
    /// once with player_api.php (server_info: its time zone, else its clock) when it isn't
    /// known yet. Xtream logins use their own server and login; an M3U channel whose link is
    /// an Xtream one (host/user/pass/id) asks the server its link points to. The answer is
    /// saved; a failed lookup is tried again after 2 minutes.
    func learnServerZone(for channel: LiveChannel) async -> String? {
        if let known = serverZones[channel.sourceId], !known.isEmpty { return known }
        if let failed = zoneFailedAt[channel.sourceId], Date().timeIntervalSince(failed) < 120 { return nil }
        guard let source = sources.first(where: { $0.id == channel.sourceId }), source.kind != .stalker else { return nil }
        let host: String, user: String, pass: String
        if source.kind == .xtream {
            host = source.url
            user = LiveSource.enc(source.username.trimmingCharacters(in: .whitespaces))
            pass = LiveSource.enc(source.password.trimmingCharacters(in: .whitespaces))
        } else {
            guard let parts = Self.xtreamParts(channel.url), parts.count == 3 else { return nil }
            host = parts[0]; user = parts[1]; pass = parts[2]
        }
        let ua = channel.headers.first(where: { $0.key.lowercased() == "user-agent" })?.value ?? Self.defaultUA
        var zone: String?
        if let url = URL(string: "\(host)/player_api.php?username=\(user)&password=\(pass)") {
            var request = URLRequest(url: url)
            request.setValue(ua, forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 5
            if let result = try? await URLSession.shared.data(for: request),
               (result.1 as? HTTPURLResponse)?.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: result.0) as? [String: Any] {
                zone = CatchupURLBuilder.zone(fromServerInfo: json["server_info"] as? [String: Any])
            }
        }
        if let zone {
            zoneFailedAt[channel.sourceId] = nil
            setServerZone(zone, for: channel.sourceId)
        } else {
            zoneFailedAt[channel.sourceId] = Date()
        }
        return zone
    }

    /// LiveTvViewModel.playCatchup: the replay links for `program` on `channel`. The server's
    /// time zone when it's known; otherwise, for Xtream logins and Xtream-style links, it is
    /// learned first (one player_api.php call, 5 s at most like ZONE_WAIT_MS), so the replay
    /// starts at the right time.
    func catchupPlan(channel: LiveChannel, program: EPGProgram) async -> CatchupPlan? {
        guard channel.catchup != nil, CatchupURLBuilder.isAvailable(channel, program) else { return nil }
        var zone = serverZones[channel.sourceId].flatMap { $0.isEmpty ? nil : $0 }
        let isXtream = sources.first(where: { $0.id == channel.sourceId })?.kind == .xtream
        if zone == nil, isXtream || Self.xtreamParts(channel.url) != nil {
            zone = await learnServerZone(for: channel)
        }
        return CatchupURLBuilder.plan(channel: channel, program: program, zone: zone,
                                      preferHls: !catchupNoHls.contains(channel.sourceId),
                                      form: catchupForms[channel.sourceId])
    }

    /// host, user and password of an Xtream-style live link (http://host:port/(live/)user/pass/id.ext).
    private static func xtreamParts(_ link: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: #"^(https?://[^/]+)/(?:live/)?([^/]+)/([^/]+)/(\d+)(\.[a-z0-9]+)?(\?.*)?$"#,
                                                   options: [.caseInsensitive]),
              let match = regex.firstMatch(in: link, range: NSRange(link.startIndex..., in: link)) else { return nil }
        return (1...3).compactMap { index in Range(match.range(at: index), in: link).map { String(link[$0]) } }
    }

    // MARK: - HTTP + cache

    private func getJSON(_ string: String, userAgent: String) async throws -> Any? {
        guard let url = URL(string: string) else { throw LiveTVError.message("That server address isn't valid.") }
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 60
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? -1
        switch code {
        case 200: break
        case 456, 458, 461: throw LiveTVError.message("The provider's connection limit was reached.")
        case 884: throw LiveTVError.message("The provider blocked this app.")
        default: throw LiveTVError.message("The server answered HTTP \(code).")
        }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private func cacheURL(_ id: String) -> URL {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return directory.appendingPathComponent("livetv-\(id).json")
    }

    private func readCache(_ id: String, ignoreAge: Bool = false) -> [LiveChannel]? {
        let url = cacheURL(id)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date,
              ignoreAge || Date().timeIntervalSince(modified) < Self.refreshInterval,
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([LiveChannel].self, from: data)
    }

    private func writeCache(_ id: String, _ list: [LiveChannel]) {
        if let data = try? JSONEncoder().encode(list) { try? data.write(to: cacheURL(id)) }
    }
}

enum LiveTVError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): return text }
    }
}

/// gzip (.gz playlists and guides): strips the gzip header and inflates
/// the raw DEFLATE body with Foundation's zlib decompressor.
enum Gzip {
    static func inflateIfNeeded(_ data: Data) -> Data {
        guard data.count > 18, data[data.startIndex] == 0x1f, data[data.startIndex + 1] == 0x8b else { return data }
        let bytes = [UInt8](data)
        let flags = bytes[3]
        var offset = 10
        if flags & 0x04 != 0, bytes.count > offset + 2 { offset += 2 + Int(bytes[offset]) + Int(bytes[offset + 1]) << 8 }
        if flags & 0x08 != 0 { while offset < bytes.count && bytes[offset] != 0 { offset += 1 }; offset += 1 }
        if flags & 0x10 != 0 { while offset < bytes.count && bytes[offset] != 0 { offset += 1 }; offset += 1 }
        if flags & 0x02 != 0 { offset += 2 }
        guard offset < bytes.count - 8 else { return data }
        let body = Data(bytes[offset..<(bytes.count - 8)]) as NSData
        return (try? body.decompressed(using: .zlib) as Data) ?? data
    }
}

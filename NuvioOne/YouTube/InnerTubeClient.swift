import Foundation

/// One InnerTube client identity, as defined in the source's
/// innertube/utils/Constants.kt (see InnerTubeConstants.swift).
struct InnerTubeClientInfo {
    let name: String
    let version: String
    let userAgent: String?
    let apiKey: String?
    let clientId: String?
    let deviceMake: String?
    let deviceModel: String?
    let osName: String?
    let osVersion: String?
}

/// Talks to youtubei.googleapis.com the way the source's liskovsoft layer
/// does: a client context per request, visitor data kept per client
/// (ClientVisitorService). P1 scope: TV browse feeds, search, and the
/// player endpoint.
final class InnerTubeClient {
    static let shared = InnerTubeClient()

    /// Visitor data per client name, like the source's ClientVisitorService.
    /// Topic pages load concurrently, so access goes through a lock.
    private var visitorStore: [String: String] = [:]
    private let visitorLock = NSLock()
    private func visitorData(for client: InnerTubeClientInfo) -> String? {
        visitorLock.lock(); defer { visitorLock.unlock() }
        return visitorStore[client.name]
    }
    private let session = URLSession.shared
    private let decoder = JSONDecoder()

    // MARK: - Feeds

    /// The source's OneTube topic browse ids (BrowseApiHelper.kt), all
    /// fetched with the TV client (BrowseService2.getBrowseRowsTV).
    enum Topic: String {
        case live = "FEtopics_live"
        case music = "FEtopics_music"
        case gaming = "FEtopics_gaming"
        case news = "FEtopics_news"
        case sports = "FEtopics_sports"
        /// Signed-in only (the source's grid tabs).
        case subscriptions = "FEsubscriptions"
        case history = "FEhistory"
    }

    /// Home as rows. The source's BrowseService2.getHome() browses the TV
    /// "default" page. Signed out with no watch history, YouTube answers
    /// that page (and FEwhat_to_watch on every client) with only a
    /// feedNudgeRenderer ("Try searching to get started") and zero videos;
    /// verified 2026-12-02 against TVHTML5, MWEB and WEB. That nudge was
    /// defect 1. The port has no YouTube sign-in, so when Home comes back
    /// empty it is built from the topic pages, which do answer signed out.
    func homeShelves() async throws -> [VideoShelf] {
        let home = (try? await tvBrowse(browseId: "default")) ?? []
        if home.contains(where: { !$0.items.isEmpty }) { return home }

        let topics: [Topic] = [.live, .gaming, .news, .sports]
        var byTopic: [Topic: [VideoShelf]] = [:]
        var lastError: Error?
        await withTaskGroup(of: (Topic, Result<[VideoShelf], Error>).self) { group in
            for topic in topics {
                group.addTask {
                    do { return (topic, .success(try await self.tvBrowse(browseId: topic.rawValue))) }
                    catch { return (topic, .failure(error)) }
                }
            }
            for await (topic, result) in group {
                switch result {
                case .success(let shelves): byTopic[topic] = shelves
                case .failure(let error): lastError = error
                }
            }
        }
        var merged: [VideoShelf] = []
        var seenTitles = Set<String>()
        for topic in topics {
            for shelf in byTopic[topic] ?? [] where !shelf.items.isEmpty {
                // Every topic page opens with its own "Recommended" shelf;
                // keep titles unique so rails read cleanly.
                var title = shelf.title
                if seenTitles.contains(title) { title = "\(title) · \(topic.displayName)" }
                seenTitles.insert(title)
                merged.append(VideoShelf(title: title, items: shelf.items))
            }
        }
        if merged.isEmpty, let lastError { throw lastError }
        return merged
    }

    /// OneTube Home tab: the Home rows, flattened and de-duplicated.
    func homeFeed() async throws -> [VideoItem] {
        Self.flatten(try await homeShelves())
    }

    /// One OneTube topic tab (Live, Music, Gaming, News, Sports), as the
    /// source loads it. FEtopics_music is nearly empty signed out (one
    /// avatar lockup, no videos), so an empty topic falls back to search.
    func topicFeed(_ topic: Topic, fallbackQuery: String?) async throws -> [VideoItem] {
        let videos = Self.flatten((try? await tvBrowse(browseId: topic.rawValue)) ?? [])
        guard videos.isEmpty, let fallbackQuery else { return videos }
        return try await search(query: fallbackQuery)
    }

    func search(query: String) async throws -> [VideoItem] {
        try await firstVideos(path: "search", body: ["query": query])
    }

    /// Search rotates over clients that answer with classic video
    /// renderers. The iOS client is NOT usable here: verified live
    /// 2026-11-30, its browse/search responses carry only elementRenderer
    /// payloads (the native iOS app's Litho format).
    private func firstVideos(path: String, body: [String: Any]) async throws -> [VideoItem] {
        var lastError: Error?
        for client in [InnerTubeConstants.tvhtml5, InnerTubeConstants.mweb, InnerTubeConstants.web] {
            do {
                let json = try await post(path: path, client: client, body: body)
                let videos = Self.extractVideos(from: json)
                if !videos.isEmpty { return videos }
            } catch {
                lastError = error
            }
        }
        if let lastError { throw lastError }
        return []
    }

    /// A TV browse with the source's exact request: AppClient.TV's
    /// browseTemplate (clientScreen WATCH, the Fire TV user agent and its
    /// Cobalt browser name/version, tvAppInfo, webp flags) and the
    /// headers of BrowseApi.getBrowseResultTV.
    private func tvBrowse(browseId: String) async throws -> [VideoShelf] {
        Self.extractShelves(from: try await tvRequest(path: "browse", fields: ["browseId": browseId]))
    }

    /// Up Next for one video, as the source's WatchNextService requests it
    /// (POST /next with the TV client). The autoplay pick lives at
    /// singleColumnWatchNextResults.autoplay.autoplay.sets[0]
    /// .nextVideoRenderer (or autoplayVideoRenderer); suggestions are the
    /// pivot shelves (TV tiles).
    func next(videoId: String) async throws -> UpNextInfo {
        let json = try await tvRequest(path: "next", fields: ["videoId": videoId])
        let results = (json["contents"] as? [String: Any])?["singleColumnWatchNextResults"] as? [String: Any]
        let sets = ((results?["autoplay"] as? [String: Any])?["autoplay"] as? [String: Any])?["sets"] as? [[String: Any]]
        let first = sets?.first
        let renderer = (first?["nextVideoRenderer"] ?? first?["autoplayVideoRenderer"]) as? [String: Any]
        let suggestions = Self.extractVideos(from: (results?["pivot"] as? [String: Any]) ?? [:])
        return UpNextInfo(autoplay: renderer.flatMap(Self.mapAutoplay), suggestions: suggestions)
    }

    private func tvRequest(path: String, fields: [String: Any]) async throws -> [String: Any] {
        let client = InnerTubeConstants.tvhtml5
        let ua = InnerTubeConstants.tvBrowseUserAgent
        var context: [String: Any] = [
            "clientName": client.name,
            "clientVersion": client.version,
            "clientScreen": "WATCH",
            "userAgent": ua,
            "browserName": "Cobalt",
            "browserVersion": "22.lts.3.306369-gold",
            "tvAppInfo": ["appQuality": "TV_APP_QUALITY_FULL_ANIMATION", "zylonLeftNav": true],
            "webpSupport": false,
            "animatedWebpSupport": true,
        ]
        context.merge(regionContext()) { _, new in new }
        if let visitor = visitorData(for: client) { context["visitorData"] = visitor }
        var body: [String: Any] = [
            "context": ["client": context, "user": Self.userContext],
            "racyCheckOk": true,
            "contentCheckOk": true,
        ]
        body.merge(fields) { _, new in new }
        // Signed in (youtube.com/activate): TV requests carry the OAuth
        // token, which personalises Home and unlocks Subscriptions/History.
        let authorization = await YouTubeAuth.shared.authorizationHeader()
        return try await send(path: path, client: client, payload: body,
                              userAgent: ua, referer: "https://www.youtube.com/tv",
                              authorization: authorization)
    }

    /// Display name of the signed-in account (POST account/accounts_list,
    /// TV client, accountReadMask as in the source's AuthApiHelper).
    func accountName(authorization: String) async -> String? {
        guard let json = try? await tvRequestRaw(path: "account/accounts_list", fields: [
            "accountReadMask": ["returnOwner": true, "returnBrandAccounts": true, "returnPersonaAccounts": false],
        ], authorization: authorization) else { return nil }
        func find(_ node: Any) -> String? {
            if let dict = node as? [String: Any] {
                if let name = Self.text(from: dict["accountName"]) { return name }
                for value in dict.values { if let found = find(value) { return found } }
            } else if let array = node as? [Any] {
                for value in array { if let found = find(value) { return found } }
            }
            return nil
        }
        return find(json)
    }

    private func tvRequestRaw(path: String, fields: [String: Any], authorization: String) async throws -> [String: Any] {
        let client = InnerTubeConstants.tvhtml5
        let ua = InnerTubeConstants.tvBrowseUserAgent
        var context: [String: Any] = [
            "clientName": client.name,
            "clientVersion": client.version,
            "clientScreen": "WATCH",
            "userAgent": ua,
        ]
        context.merge(regionContext()) { _, new in new }
        var body: [String: Any] = ["context": ["client": context, "user": Self.userContext]]
        body.merge(fields) { _, new in new }
        return try await send(path: path, client: client, payload: body,
                              userAgent: ua, referer: "https://www.youtube.com/tv",
                              authorization: authorization)
    }

    /// nextVideoRenderer: maybeHistoryEndpointRenderer { endpoint.watchEndpoint.videoId,
    /// item.previewButtonRenderer { title, thumbnail, byline } }.
    private static func mapAutoplay(_ renderer: [String: Any]) -> VideoItem? {
        let inner = (renderer["maybeHistoryEndpointRenderer"] as? [String: Any]) ?? renderer
        let endpoint = (inner["endpoint"] as? [String: Any])?["watchEndpoint"] as? [String: Any]
        guard let videoId = endpoint?["videoId"] as? String else { return nil }
        let preview = (inner["item"] as? [String: Any])?["previewButtonRenderer"] as? [String: Any]
        var thumbnail: URL?
        if let thumb = preview?["thumbnail"] as? [String: Any],
           let list = thumb["thumbnails"] as? [[String: Any]],
           let last = list.last, let url = last["url"] as? String {
            thumbnail = URL(string: url)
        }
        return VideoItem(id: videoId, title: text(from: preview?["title"]) ?? "Untitled",
                         channel: text(from: preview?["byline"]), thumbnailURL: thumbnail,
                         durationText: nil, viewCountText: nil, isLive: false)
    }

    // MARK: - Player

    /// Player info for one video. Client order follows the source's
    /// VideoInfoService.CLIENT_LIST, which puts VISIONOS first ("returns
    /// plain DASH streams without a proof-of-origin token"). Verified
    /// 2026-12-02: VISIONOS answers with direct (unciphered, no n param)
    /// adaptive URLs AND an hlsManifestUrl, with no PO token, so AVPlayer
    /// can play its HLS manifest directly. The remaining clients stay as
    /// fallbacks. If none yields a playable response, the last response
    /// is returned so the watch screen can show details and the reason.
    func player(videoId: String) async throws -> PlayerResponse {
        var lastResponse: PlayerResponse?
        var lastError: Error?
        for client in [InnerTubeConstants.visionOS, InnerTubeConstants.ios, InnerTubeConstants.tvhtml5,
                       InnerTubeConstants.androidVR, InnerTubeConstants.web] {
            do {
                let json = try await playerRequest(videoId: videoId, client: client)
                let data = try JSONSerialization.data(withJSONObject: json)
                var response = try decoder.decode(PlayerResponse.self, from: data)
                response.servedByUserAgent = client.userAgent
                // Prefer a response that carries a reason over a bare error.
                if lastResponse == nil || response.playabilityStatus?.status == "OK" {
                    lastResponse = response
                }
                if Self.isPlayable(response) { return response }
            } catch {
                lastError = error
            }
        }
        if let lastResponse { return lastResponse }
        throw lastError ?? InnerTubeError.badResponse
    }

    /// The source's QueryBuilder player body for VISIONOS / IOS clients
    /// (AppClient POST_DATA_IOS_MODEL: deviceModel + osVersion only). No
    /// signatureTimestamp: these clients get unciphered URLs, and the old
    /// hardcoded 20000 was stale. Other fallback clients keep the generic
    /// context.
    private func playerRequest(videoId: String, client: InnerTubeClientInfo) async throws -> [String: Any] {
        var context: [String: Any] = [
            "clientName": client.name,
            "clientVersion": client.version,
            "clientScreen": "WATCH",
        ]
        if let ua = client.userAgent { context["userAgent"] = ua }
        if client.name == "VISIONOS" || client.name == "iOS" {
            if let v = client.deviceModel { context["deviceModel"] = v }
            if let v = client.osVersion { context["osVersion"] = v }
        } else {
            if let v = client.deviceMake { context["deviceMake"] = v }
            if let v = client.deviceModel { context["deviceModel"] = v }
            if let v = client.osName { context["osName"] = v }
            if let v = client.osVersion { context["osVersion"] = v }
        }
        context.merge(regionContext()) { _, new in new }
        if let visitor = visitorData(for: client) { context["visitorData"] = visitor }
        let body: [String: Any] = [
            "context": ["client": context, "user": Self.userContext],
            "racyCheckOk": true,
            "contentCheckOk": true,
            "videoId": videoId,
        ]
        return try await send(path: "player", client: client, payload: body,
                              userAgent: client.userAgent, referer: nil)
    }

    private static func isPlayable(_ response: PlayerResponse) -> Bool {
        if let status = response.playabilityStatus?.status, status != "OK" { return false }
        guard let data = response.streamingData else { return false }
        if data.hlsManifestUrl != nil { return true }
        return (data.formats ?? []).contains { $0.url != nil }
    }

    // MARK: - Transport

    private static var userContext: [String: Any] { ["enableSafetyMode": false, "lockedSafetyMode": false] }

    /// acceptLanguage / acceptRegion / utcOffsetMinutes, from the device
    /// locale like the source's localeManager.
    private func regionContext() -> [String: Any] {
        let locale = Locale.current
        let language = locale.language.languageCode?.identifier ?? "en"
        let region = locale.region?.identifier ?? "US"
        let offset = TimeZone.current.secondsFromGMT() / 60
        return [
            "hl": language,
            "gl": region,
            "acceptLanguage": language,
            "acceptRegion": region,
            "utcOffsetMinutes": String(offset),
        ]
    }

    /// Generic browse/search request (the original P1 transport).
    private func post(path: String, client: InnerTubeClientInfo, body: [String: Any]) async throws -> [String: Any] {
        var context: [String: Any] = [
            "clientName": client.name,
            "clientVersion": client.version,
        ]
        if let v = client.deviceMake { context["deviceMake"] = v }
        if let v = client.deviceModel { context["deviceModel"] = v }
        if let v = client.osName { context["osName"] = v }
        if let v = client.osVersion { context["osVersion"] = v }
        context.merge(regionContext()) { _, new in new }
        if let visitor = visitorData(for: client) { context["visitorData"] = visitor }
        var payload = body
        payload["context"] = ["client": context]
        return try await send(path: path, client: client, payload: payload,
                              userAgent: client.userAgent, referer: nil)
    }

    private func send(path: String, client: InnerTubeClientInfo, payload: [String: Any],
                      userAgent: String?, referer: String?,
                      authorization: String? = nil) async throws -> [String: Any] {
        var components = URLComponents(string: "\(InnerTubeConstants.apiBase)/youtubei/v1/\(path)")!
        var query = [URLQueryItem(name: "prettyPrint", value: "false")]
        if let key = client.apiKey {
            query.append(URLQueryItem(name: "key", value: key))
        }
        components.queryItems = query
        guard let url = components.url else { throw InnerTubeError.badURL }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let userAgent {
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        if let referer {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        if let authorization {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        if let id = client.clientId {
            request.setValue(id, forHTTPHeaderField: "X-YouTube-Client-Name")
        }
        request.setValue(client.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        if let visitor = visitorData(for: client) {
            request.setValue(visitor, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw InnerTubeError.http(code)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnerTubeError.badResponse
        }
        captureVisitorData(from: json, client: client)
        return json
    }

    private func captureVisitorData(from json: [String: Any], client: InnerTubeClientInfo) {
        if let context = json["responseContext"] as? [String: Any],
           let value = context["visitorData"] as? String {
            visitorLock.lock()
            visitorStore[client.name] = value
            visitorLock.unlock()
        }
    }

    // MARK: - Renderer walking

    static func flatten(_ shelves: [VideoShelf]) -> [VideoItem] {
        var seen = Set<String>()
        return shelves.flatMap(\.items).filter { seen.insert($0.id).inserted }
    }

    /// TV pages are shelfRenderer rows; each becomes one titled shelf.
    /// A page without shelves (a playlist-style grid) becomes one
    /// untitled shelf, like the source's BrowseMediaGroupTV fallback.
    static func extractShelves(from json: [String: Any]) -> [VideoShelf] {
        var shelves: [VideoShelf] = []
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let shelf = dict["shelfRenderer"] as? [String: Any] {
                    let items = extractVideos(from: shelf)
                    if !items.isEmpty {
                        shelves.append(VideoShelf(title: shelfTitle(shelf) ?? "", items: items))
                    }
                    return
                }
                for value in dict.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(json)
        if shelves.isEmpty {
            let items = extractVideos(from: json)
            if !items.isEmpty { shelves.append(VideoShelf(title: "", items: items)) }
        }
        return shelves
    }

    private static func shelfTitle(_ shelf: [String: Any]) -> String? {
        if let title = text(from: shelf["title"]) { return title }
        let header = (shelf["headerRenderer"] as? [String: Any])?["shelfHeaderRenderer"] as? [String: Any]
        let lockup = (header?["avatarLockup"] as? [String: Any])?["avatarLockupRenderer"] as? [String: Any]
        return text(from: lockup?["title"])
    }

    /// YouTube nests video renderers deep inside section/item renderers;
    /// walk the whole tree and map every video renderer found, in order,
    /// de-duplicated by video id. Arrays are walked in order; dictionary
    /// order is not stable in Swift, so containers rarely hold more than
    /// one list and ordering within a list is what matters.
    static func extractVideos(from json: [String: Any]) -> [VideoItem] {
        var items: [VideoItem] = []
        var seen = Set<String>()
        func add(_ item: VideoItem?) {
            if let item, !seen.contains(item.id) {
                seen.insert(item.id)
                items.append(item)
            }
        }
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                for key in ["videoRenderer", "compactVideoRenderer", "gridVideoRenderer", "videoWithContextRenderer"] {
                    if let renderer = dict[key] as? [String: Any] {
                        add(mapRenderer(renderer))
                    }
                }
                if let tile = dict["tileRenderer"] as? [String: Any] {
                    add(mapTile(tile))
                }
                for value in dict.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(json)
        return items
    }

    /// TV tileRenderer (the source's TV item wrapper): video tiles only.
    /// Line 0 is the channel; line 1 holds views and age separated by
    /// bullets; the time-status overlay carries the duration or LIVE.
    private static func mapTile(_ tile: [String: Any]) -> VideoItem? {
        guard (tile["contentType"] as? String) == "TILE_CONTENT_TYPE_VIDEO" else { return nil }
        let command = tile["onSelectCommand"] as? [String: Any]
        let watch = command?["watchEndpoint"] as? [String: Any]
        guard let videoId = (watch?["videoId"] as? String) ?? (tile["contentId"] as? String) else { return nil }

        let header = (tile["header"] as? [String: Any])?["tileHeaderRenderer"] as? [String: Any]
        var thumbnail: URL?
        if let thumb = header?["thumbnail"] as? [String: Any],
           let list = thumb["thumbnails"] as? [[String: Any]],
           let last = list.last, let url = last["url"] as? String {
            thumbnail = URL(string: url)
        }
        var duration: String?
        var isLive = false
        for overlay in header?["thumbnailOverlays"] as? [[String: Any]] ?? [] {
            guard let status = overlay["thumbnailOverlayTimeStatusRenderer"] as? [String: Any] else { continue }
            if (status["style"] as? String) == "LIVE" {
                isLive = true
            } else {
                duration = text(from: status["text"])
            }
        }

        let metadata = (tile["metadata"] as? [String: Any])?["tileMetadataRenderer"] as? [String: Any]
        let title = text(from: metadata?["title"])
        let lines: [[String]] = (metadata?["lines"] as? [[String: Any]] ?? []).map { line in
            let items = (line["lineRenderer"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
            return items.compactMap { item in
                (item["lineItemRenderer"] as? [String: Any]).flatMap { text(from: $0["text"]) }
            }
        }
        // Signed-in Home's sports tiles (device test, build 36: NFL games
        // showed as "Untitled") carry no metadata title: fall back to the
        // tile's accessibility label, then its metadata lines; a tile with
        // no title source at all is dropped.
        let accessibility = ((tile["accessibility"] as? [String: Any])?["accessibilityData"] as? [String: Any])?["label"] as? String
            ?? (((header?["accessibility"] as? [String: Any])?["accessibilityData"] as? [String: Any])?["label"] as? String)
        let fallbackLine = lines.flatMap { $0 }.first { !$0.isEmpty && $0 != "•" }
        guard let resolvedTitle = title ?? accessibility.map(Self.trimAccessibility) ?? fallbackLine else { return nil }
        let channel = title == nil ? lines.dropFirst().first?.first : lines.first?.first
        let views = lines.dropFirst().first?.first(where: { $0.contains("view") || $0.contains("watching") })
        return VideoItem(id: videoId, title: resolvedTitle, channel: channel,
                         thumbnailURL: thumbnail, durationText: duration,
                         viewCountText: views, isLive: isLive)
    }

    /// Accessibility labels read "Title, Channel, 2 hours ago, 5 minutes":
    /// keep the title part.
    private static func trimAccessibility(_ label: String) -> String {
        let first = label.components(separatedBy: " - ").first ?? label
        return first.trimmingCharacters(in: .whitespaces)
    }

    private static func mapRenderer(_ renderer: [String: Any]) -> VideoItem? {
        guard let videoId = renderer["videoId"] as? String else { return nil }
        // videoWithContextRenderer carries its title in "headline".
        let title = text(from: renderer["title"]) ?? text(from: renderer["headline"])
        let channel = (renderer["longBylineText"] as? [String: Any])
            .flatMap { text(from: $0) }
            ?? (renderer["shortBylineText"] as? [String: Any]).flatMap { text(from: $0) }
        var thumbnail: URL?
        if let thumb = renderer["thumbnail"] as? [String: Any],
           let list = thumb["thumbnails"] as? [[String: Any]],
           let last = list.last, let url = last["url"] as? String {
            thumbnail = URL(string: url)
        }
        let duration = (renderer["lengthText"] as? [String: Any]).flatMap { simpleText(from: $0) }
        let views = (renderer["viewCountText"] as? [String: Any]).flatMap { text(from: $0) }
            ?? (renderer["shortViewCountText"] as? [String: Any]).flatMap { text(from: $0) }
        var isLive = false
        if let badges = renderer["badges"] as? [[String: Any]] {
            isLive = badges.contains {
                (($0["metadataBadgeRenderer"] as? [String: Any])?["style"] as? String) == "BADGE_STYLE_TYPE_LIVE_NOW"
            }
        }
        if duration == nil, renderer["isLiveNow"] as? Bool == true { isLive = true }
        return VideoItem(id: videoId, title: title ?? "Untitled", channel: channel,
                         thumbnailURL: thumbnail, durationText: duration,
                         viewCountText: views, isLive: isLive)
    }

    /// Flattens a YouTube text object: {runs:[{text}]} or {simpleText}.
    private static func text(from node: Any?) -> String? {
        guard let dict = node as? [String: Any] else { return nil }
        if let simple = dict["simpleText"] as? String { return simple }
        if let runs = dict["runs"] as? [[String: Any]] {
            return runs.compactMap { $0["text"] as? String }.joined()
        }
        return nil
    }

    private static func simpleText(from dict: [String: Any]) -> String? {
        dict["simpleText"] as? String
    }
}

extension InnerTubeClient.Topic {
    var displayName: String {
        switch self {
        case .live: return "Live"
        case .music: return "Music"
        case .gaming: return "Gaming"
        case .news: return "News"
        case .sports: return "Sports"
        case .subscriptions: return "Subscriptions"
        case .history: return "History"
        }
    }
}

enum InnerTubeError: Error {
    case badURL
    case badResponse
    case http(Int)

    var message: String {
        switch self {
        case .badURL: return "Bad InnerTube URL."
        case .badResponse: return "Unexpected response from YouTube."
        case .http(let code): return "YouTube returned HTTP \(code)."
        }
    }
}

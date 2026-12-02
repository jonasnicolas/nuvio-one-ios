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

/// Talks to youtubei.googleapis.com the way the source's innertube core
/// does: a client context per request, visitor data carried between calls.
/// P1 scope: home browse, search, and the player endpoint.
final class InnerTubeClient {
    static let shared = InnerTubeClient()

    private(set) var visitorData: String?
    private let session = URLSession.shared
    private let decoder = JSONDecoder()

    // MARK: - Public API

    /// OneTube home: the signed-out "what to watch" browse feed.
    func homeFeed() async throws -> [VideoItem] {
        try await firstVideos(path: "browse", body: ["browseId": "FEwhat_to_watch"])
    }

    func search(query: String) async throws -> [VideoItem] {
        try await firstVideos(path: "search", body: ["query": query])
    }

    /// Browse and search rotate over the clients that answer with classic
    /// video renderers. The iOS client is NOT usable here: verified live
    /// 2026-11-30, its browse/search responses carry only elementRenderer
    /// payloads (the native iOS app's Litho format), which contain no
    /// videoRenderer objects at all. The iOS client remains the player
    /// client (HLS manifest), mirroring the source's split.
    private func firstVideos(path: String, body: [String: Any]) async throws -> [VideoItem] {
        var lastError: Error?
        for client in [InnerTubeConstants.tvhtml5, InnerTubeConstants.mweb, InnerTubeConstants.web] {
            do {
                let json = try await post(path: path, client: client, body: body)
                captureVisitorData(from: json)
                let videos = Self.extractVideos(from: json)
                if !videos.isEmpty { return videos }
            } catch {
                lastError = error
            }
        }
        if let lastError { throw lastError }
        return []
    }

    /// Player info for one video. Clients rotate until one returns
    /// something AVPlayer can play (an HLS manifest or a progressive
    /// format with a direct URL). The iOS client goes first, but on its
    /// own it answers some videos, live streams in particular, with
    /// adaptive-only streaming data (verified on device 2026-12-02 with
    /// a 24/7 live stream); the TV and Android VR clients carry the HLS
    /// manifest for those. If no client yields a playable response, the
    /// last response is returned so the watch screen can still show the
    /// details and the adaptive-only notice.
    func player(videoId: String) async throws -> PlayerResponse {
        let body: [String: Any] = [
            "videoId": videoId,
            "playbackContext": [
                "contentPlaybackContext": [
                    "vis": 0,
                    "splay": false,
                    "lactMilliseconds": "-1",
                    "signatureTimestamp": 20000,
                ],
            ],
            "racyCheckOk": true,
            "contentCheckOk": true,
        ]
        var lastResponse: PlayerResponse?
        var lastError: Error?
        for client in [InnerTubeConstants.ios, InnerTubeConstants.tvhtml5,
                       InnerTubeConstants.androidVR, InnerTubeConstants.web] {
            do {
                let json = try await post(path: "player", client: client, body: body)
                captureVisitorData(from: json)
                let data = try JSONSerialization.data(withJSONObject: json)
                let response = try decoder.decode(PlayerResponse.self, from: data)
                lastResponse = response
                if Self.isPlayable(response) { return response }
            } catch {
                lastError = error
            }
        }
        if let lastResponse { return lastResponse }
        throw lastError ?? InnerTubeError.badResponse
    }

    private static func isPlayable(_ response: PlayerResponse) -> Bool {
        guard let data = response.streamingData else { return false }
        if data.hlsManifestUrl != nil { return true }
        return (data.formats ?? []).contains { $0.url != nil }
    }

    // MARK: - Transport

    private func post(path: String, client: InnerTubeClientInfo, body: [String: Any]) async throws -> [String: Any] {
        var components = URLComponents(string: "\(InnerTubeConstants.apiBase)/youtubei/v1/\(path)")!
        var query = [URLQueryItem(name: "prettyPrint", value: "false")]
        if let key = client.apiKey {
            query.append(URLQueryItem(name: "key", value: key))
        }
        components.queryItems = query
        guard let url = components.url else { throw InnerTubeError.badURL }

        var payload = body
        payload["context"] = ["client": clientContext(for: client)]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let ua = client.userAgent {
            request.setValue(ua, forHTTPHeaderField: "User-Agent")
        }
        if let id = client.clientId {
            request.setValue(id, forHTTPHeaderField: "X-YouTube-Client-Name")
        }
        request.setValue(client.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        if let visitorData {
            request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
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
        return json
    }

    private func clientContext(for client: InnerTubeClientInfo) -> [String: Any] {
        var context: [String: Any] = [
            "clientName": client.name,
            "clientVersion": client.version,
            "hl": "en",
            "gl": "US",
        ]
        if let v = client.deviceMake { context["deviceMake"] = v }
        if let v = client.deviceModel { context["deviceModel"] = v }
        if let v = client.osName { context["osName"] = v }
        if let v = client.osVersion { context["osVersion"] = v }
        if let visitorData { context["visitorData"] = visitorData }
        return context
    }

    private func captureVisitorData(from json: [String: Any]) {
        if let context = json["responseContext"] as? [String: Any],
           let value = context["visitorData"] as? String {
            visitorData = value
        }
    }

    // MARK: - Renderer walking

    /// YouTube nests video renderers deep inside section/item renderers;
    /// walk the whole tree and map every video renderer found, in order,
    /// de-duplicated by video id.
    static func extractVideos(from json: [String: Any]) -> [VideoItem] {
        var items: [VideoItem] = []
        var seen = Set<String>()
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                for key in ["videoRenderer", "compactVideoRenderer", "gridVideoRenderer", "videoWithContextRenderer"] {
                    if let renderer = dict[key] as? [String: Any],
                       let item = mapRenderer(renderer), !seen.contains(item.id) {
                        seen.insert(item.id)
                        items.append(item)
                    }
                }
                for value in dict.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(json)
        return items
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

import Foundation

// YouTube Music catalogue, ported from the source's BitChord client
// (com/music/bitchord/data/innertube/Innertube.kt, YtMusicRepository.kt,
// parsers). WEB_REMIX client, signed out (the source never sends a
// cookie for the catalogue). Requests go to youtubei.googleapis.com, which
// answers WEB_REMIX exactly like music.youtube.com (verified 2026-12-02).

struct MusicItem: Identifiable, Hashable, Codable {
    enum Kind: String, Codable { case song, video, album, artist, playlist, other }

    let kind: Kind
    let title: String
    let subtitle: String?
    let thumbnail: URL?
    let videoId: String?
    let browseId: String?
    let duration: String?
    /// A direct stream (Navidrome tracks); YouTube tracks resolve at play time.
    var streamURL: URL? = nil

    var id: String { videoId ?? browseId ?? title }
    var isNavidrome: Bool { videoId?.hasPrefix("navidrome:") ?? false }
    var isPlayable: Bool { videoId != nil }
    /// Artist for songs: the first subtitle segment that isn't a type word.
    var artist: String? {
        subtitle?.components(separatedBy: " • ")
            .first { !MusicClient.typeWords.contains($0) && !$0.contains("views") }
    }
}

struct MusicShelf: Identifiable, Hashable {
    let title: String
    let items: [MusicItem]
    var id: String { title + (items.first?.id ?? "") }
}

/// An album, playlist or artist page.
struct MusicPage {
    let title: String
    let subtitle: String?
    let thumbnail: URL?
    let tracks: [MusicItem]
    let shelves: [MusicShelf]
}

enum MusicClient {
    static let version = "1.20250101.01.00"
    static let typeWords: Set<String> = ["Song", "Video", "Album", "Single", "EP", "Artist", "Playlist",
                                         "Episode", "Podcast", "Profile", "Station"]

    // MARK: - Endpoints

    /// Home: FEmusic_home, then Explore and Charts (the source's Explore tab
    /// loads FEmusic_explore, new releases and charts in parallel). Signed
    /// out with no history, FEmusic_home can be nearly empty, so Explore and
    /// Charts fill Home out.
    static func home() async -> [MusicShelf] {
        async let home = browseShelves(["browseId": "FEmusic_home"])
        async let explore = browseShelves(["browseId": "FEmusic_explore"])
        async let charts = browseShelves(["browseId": "FEmusic_charts", "params": "sgYPRkVtdXNpY19leHBsb3Jl"])
        async let releases = browseShelves(["browseId": "FEmusic_new_releases"])
        var seen = Set<String>()
        return (await home + explore + releases + charts).filter { shelf in
            !shelf.items.isEmpty && seen.insert(shelf.title).inserted
        }
    }

    /// search{query} (unfiltered; the source's filter params answer "no
    /// results" with this client version). Top result first.
    static func search(_ query: String) async -> [MusicItem] {
        guard let json = await post("search", ["query": query]) else { return [] }
        var items: [MusicItem] = []
        for card in find(json, "musicCardShelfRenderer").compactMap({ $0 as? [String: Any] }) {
            if let item = cardItem(card) { items.append(item) }
        }
        items += find(json, "musicResponsiveListItemRenderer").compactMap { ($0 as? [String: Any]).flatMap(listItem) }
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }

    /// Album (MPREb_…), playlist (VL…) or artist (UC…) page.
    static func page(browseId: String) async -> MusicPage? {
        guard let json = await post("browse", ["browseId": browseId]) else { return nil }
        let header = (find(json, "musicResponsiveHeaderRenderer").first
            ?? find(json, "musicImmersiveHeaderRenderer").first
            ?? find(json, "musicVisualHeaderRenderer").first
            ?? find(json, "musicDetailHeaderRenderer").first
            ?? find(json, "musicEditablePlaylistDetailHeaderRenderer").first) as? [String: Any]
        let title = text(header?["title"]) ?? "Untitled"
        let subtitle = [text(header?["subtitle"]), text(header?["straplineTextOne"])].compactMap { $0 }.joined(separator: " · ")
        let thumbnail = lastThumbnail(header?["thumbnail"]) ?? lastThumbnail(header?["foregroundThumbnail"])

        // Tracks: rows from musicPlaylistShelfRenderer / musicShelfRenderer.
        var tracks: [MusicItem] = []
        for key in ["musicPlaylistShelfRenderer", "musicShelfRenderer"] {
            for shelf in find(json, key).compactMap({ $0 as? [String: Any] }) {
                let rows = (shelf["contents"] as? [[String: Any]] ?? []).compactMap { $0["musicResponsiveListItemRenderer"] as? [String: Any] }
                tracks += rows.compactMap(listItem).filter(\.isPlayable)
            }
        }
        // Album rows carry no thumbnail: give them the album art.
        tracks = tracks.map { track in
            track.thumbnail != nil ? track : MusicItem(kind: track.kind, title: track.title,
                                                       subtitle: track.subtitle ?? title, thumbnail: thumbnail,
                                                       videoId: track.videoId, browseId: track.browseId,
                                                       duration: track.duration)
        }
        return MusicPage(title: title, subtitle: subtitle.isEmpty ? nil : subtitle, thumbnail: thumbnail,
                         tracks: tracks, shelves: carouselShelves(json))
    }

    /// Radio: next{videoId, playlistId "RDAMVM"+videoId, isAudioOnly}.
    static func radio(videoId: String) async -> [MusicItem] {
        guard let json = await post("next", ["videoId": videoId, "playlistId": "RDAMVM" + videoId, "isAudioOnly": true])
        else { return [] }
        return find(json, "playlistPanelVideoRenderer").compactMap { node in
            guard let renderer = node as? [String: Any], let id = renderer["videoId"] as? String else { return nil }
            let byline = text(renderer["longBylineText"]) ?? ""
            let artist = byline.components(separatedBy: " • ").first
            return MusicItem(kind: byline.contains("views") ? .video : .song,
                             title: text(renderer["title"]) ?? "Untitled", subtitle: artist,
                             thumbnail: lastThumbnail(renderer["thumbnail"]), videoId: id,
                             browseId: nil, duration: text(renderer["lengthText"]))
        }
    }

    /// YouTube Music lyrics (YouTubeLyrics.kt): the `next` tab whose browse
    /// id starts MPLY, then browse -> musicDescriptionShelfRenderer.description.
    /// Verified 2026-12-02 (tracks without lyrics answer "Lyrics not available").
    static func lyrics(videoId: String) async -> String? {
        guard let next = await post("next", ["videoId": videoId, "isAudioOnly": true]) else { return nil }
        let browseId = find(next, "tabRenderer").compactMap { tab -> String? in
            let id = (((tab as? [String: Any])?["endpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any])?["browseId"] as? String
            return (id?.hasPrefix("MPLY") ?? false) ? id : nil
        }.first
        guard let browseId, let page = await post("browse", ["browseId": browseId]),
              let shelf = find(page, "musicDescriptionShelfRenderer").first as? [String: Any] else { return nil }
        return text(shelf["description"])
    }

    // MARK: - Parsing

    private static func browseShelves(_ body: [String: Any]) async -> [MusicShelf] {
        guard let json = await post("browse", body) else { return [] }
        return carouselShelves(json)
    }

    /// musicCarouselShelfRenderer (title in header…BasicHeaderRenderer) and
    /// titled musicShelfRenderer rows.
    private static func carouselShelves(_ json: Any) -> [MusicShelf] {
        var shelves: [MusicShelf] = []
        for shelf in find(json, "musicCarouselShelfRenderer").compactMap({ $0 as? [String: Any] }) {
            let header = (shelf["header"] as? [String: Any])?["musicCarouselShelfBasicHeaderRenderer"] as? [String: Any]
            let title = text(header?["title"]) ?? "For you"
            let items: [MusicItem] = (shelf["contents"] as? [[String: Any]] ?? []).compactMap { entry in
                if let two = entry["musicTwoRowItemRenderer"] as? [String: Any] { return twoRowItem(two) }
                if let row = entry["musicResponsiveListItemRenderer"] as? [String: Any] { return listItem(row) }
                return nil
            }
            if !items.isEmpty { shelves.append(MusicShelf(title: title, items: items)) }
        }
        return shelves
    }

    /// musicTwoRowItemRenderer: title, subtitle, thumbnail, browseId or
    /// watchEndpoint.videoId (MPED prefix = a videoId).
    private static func twoRowItem(_ renderer: [String: Any]) -> MusicItem? {
        guard let title = text(renderer["title"]) else { return nil }
        let subtitle = text(renderer["subtitle"])
        let thumb = lastThumbnail(((renderer["thumbnailRenderer"] as? [String: Any])?["musicThumbnailRenderer"] as? [String: Any])?["thumbnail"])
        let endpoint = renderer["navigationEndpoint"] as? [String: Any]
        let browse = endpoint?["browseEndpoint"] as? [String: Any]
        var browseId = browse?["browseId"] as? String
        var videoId = (endpoint?["watchEndpoint"] as? [String: Any])?["videoId"] as? String
        if let id = browseId, id.hasPrefix("MPED") { videoId = String(id.dropFirst(4)); browseId = nil }
        let kind = kindFor(pageType: pageType(browse), subtitle: subtitle, hasVideo: videoId != nil)
        if kind == .other && videoId == nil { return nil }
        return MusicItem(kind: kind, title: title, subtitle: subtitle, thumbnail: thumb,
                         videoId: videoId, browseId: browseId, duration: nil)
    }

    /// musicResponsiveListItemRenderer: flexColumns[0] title, [1] subtitle,
    /// playlistItemData.videoId or the play button's watchEndpoint,
    /// duration from fixedColumns or a time-looking subtitle segment.
    private static func listItem(_ renderer: [String: Any]) -> MusicItem? {
        let columns = renderer["flexColumns"] as? [[String: Any]] ?? []
        func column(_ index: Int) -> String? {
            guard columns.indices.contains(index) else { return nil }
            return text((columns[index]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"])
        }
        guard let title = column(0) else { return nil }
        let subtitle = column(1)
        var videoId = (renderer["playlistItemData"] as? [String: Any])?["videoId"] as? String
        if videoId == nil, let overlay = renderer["overlay"] {
            videoId = find(overlay, "watchEndpoint").compactMap { ($0 as? [String: Any])?["videoId"] as? String }.first
        }
        let browse = (renderer["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any]
        let browseId = browse?["browseId"] as? String
        let fixed = (renderer["fixedColumns"] as? [[String: Any]] ?? []).compactMap {
            text(($0["musicResponsiveListItemFixedColumnRenderer"] as? [String: Any])?["text"])
        }.first
        let segments = subtitle?.components(separatedBy: " • ") ?? []
        let duration = fixed ?? segments.last { $0.range(of: "^\\d+:\\d{2}(:\\d{2})?$", options: .regularExpression) != nil }
        let kind = kindFor(pageType: pageType(browse), subtitle: subtitle, hasVideo: videoId != nil)
        if kind == .other && videoId == nil { return nil }
        return MusicItem(kind: kind, title: title, subtitle: subtitle, thumbnail: lastThumbnail(renderer["thumbnail"]),
                         videoId: videoId, browseId: videoId == nil ? browseId : nil, duration: duration)
    }

    private static func cardItem(_ card: [String: Any]) -> MusicItem? {
        guard let title = text(card["title"]) else { return nil }
        let runs = (card["title"] as? [String: Any])?["runs"] as? [[String: Any]]
        let endpoint = runs?.first?["navigationEndpoint"] as? [String: Any]
        let browse = endpoint?["browseEndpoint"] as? [String: Any]
        let videoId = (endpoint?["watchEndpoint"] as? [String: Any])?["videoId"] as? String
        let subtitle = text(card["subtitle"])
        let kind = kindFor(pageType: pageType(browse), subtitle: subtitle, hasVideo: videoId != nil)
        return MusicItem(kind: kind, title: title, subtitle: subtitle, thumbnail: lastThumbnail(card["thumbnail"]),
                         videoId: videoId, browseId: browse?["browseId"] as? String, duration: nil)
    }

    private static func pageType(_ browse: [String: Any]?) -> String? {
        (((browse?["browseEndpointContextSupportedConfigs"] as? [String: Any])?["browseEndpointContextMusicConfig"]
            as? [String: Any])?["pageType"]) as? String
    }

    private static func kindFor(pageType: String?, subtitle: String?, hasVideo: Bool) -> MusicItem.Kind {
        if let pageType {
            if pageType.contains("ALBUM") { return .album }
            if pageType.contains("ARTIST") { return .artist }
            if pageType.contains("PLAYLIST") { return .playlist }
            return .other
        }
        let first = subtitle?.components(separatedBy: " • ").first ?? ""
        if hasVideo { return first == "Video" || (subtitle?.contains("views") ?? false) ? .video : .song }
        switch first {
        case "Album", "Single", "EP": return .album
        case "Artist": return .artist
        case "Playlist": return .playlist
        default: return .other
        }
    }

    // MARK: - Helpers

    /// Largest thumbnail, resized to 480 px (w\d+-h\d+ / =s\d+ rewrite).
    static func lastThumbnail(_ node: Any?) -> URL? {
        let list = find(node ?? [:], "thumbnails").compactMap { $0 as? [[String: Any]] }.first
        guard var url = list?.last?["url"] as? String else { return nil }
        url = url.replacingOccurrences(of: "w\\d+-h\\d+", with: "w480-h480", options: .regularExpression)
        url = url.replacingOccurrences(of: "=s\\d+", with: "=s480", options: .regularExpression)
        if url.hasPrefix("//") { url = "https:" + url }
        return URL(string: url)
    }

    static func resized(_ url: URL?, _ pixels: Int) -> URL? {
        guard var string = url?.absoluteString else { return nil }
        string = string.replacingOccurrences(of: "w\\d+-h\\d+", with: "w\(pixels)-h\(pixels)", options: .regularExpression)
        string = string.replacingOccurrences(of: "=s\\d+", with: "=s\(pixels)", options: .regularExpression)
        return URL(string: string)
    }

    static func text(_ node: Any?) -> String? {
        guard let dict = node as? [String: Any] else { return nil }
        if let simple = dict["simpleText"] as? String { return simple }
        if let runs = dict["runs"] as? [[String: Any]] {
            let joined = runs.compactMap { $0["text"] as? String }.joined()
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    /// Depth-first search for every value under `key`, in document order.
    static func find(_ node: Any, _ key: String) -> [Any] {
        var result: [Any] = []
        func walk(_ value: Any) {
            if let dict = value as? [String: Any] {
                if let hit = dict[key] { result.append(hit) }
                for (k, v) in dict where k != key { walk(v) }
            } else if let array = value as? [Any] {
                for v in array { walk(v) }
            }
        }
        walk(node)
        return result
    }

    private static var storedVisitorData: String?
    private static let visitorLock = NSLock()
    private static var visitorData: String? {
        get { visitorLock.lock(); defer { visitorLock.unlock() }; return storedVisitorData }
        set { visitorLock.lock(); storedVisitorData = newValue; visitorLock.unlock() }
    }

    private static func post(_ endpoint: String, _ body: [String: Any]) async -> [String: Any]? {
        guard let url = URL(string: "https://youtubei.googleapis.com/youtubei/v1/\(endpoint)?prettyPrint=false") else { return nil }
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        let region = Locale.current.region?.identifier ?? "US"
        var client: [String: Any] = ["clientName": "WEB_REMIX", "clientVersion": version, "hl": language, "gl": region]
        if let visitorData { client["visitorData"] = visitorData }
        var payload = body
        payload["context"] = ["client": client, "user": ["lockedSafetyMode": false], "request": ["useSsl": true]]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("67", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(version, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")
        request.setValue(language, forHTTPHeaderField: "Accept-Language")
        if let visitorData { request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: result.0) as? [String: Any] else { return nil }
        if let visitor = (json["responseContext"] as? [String: Any])?["visitorData"] as? String {
            visitorData = visitor
        }
        return json
    }
}

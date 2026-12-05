import Foundation

// Stremio addon protocol models, parsed tolerantly from JSON dictionaries
// the way the source's DTOs + AddonMapper.kt read them (fields that may be a
// string or an object, numbers as strings, etc.). Field names are cited from
// data/remote/dto/*.kt in the Android source.

// MARK: - Manifest

struct AddonResource: Hashable {
    let name: String
    let types: [String]
    let idPrefixes: [String]?
}

struct AddonCatalog: Hashable {
    let addonURL: String
    let type: String
    let id: String
    let name: String
    let extraNames: Set<String>
    let requiredExtras: Set<String>
    let pageSize: Int?
    let showInHome: Bool?

    var key: String { "\(addonURL)|\(type)|\(id)" }
    var supportsSkip: Bool { extraNames.contains("skip") }
    /// A catalog with a required `search` extra only answers searches.
    var isSearchOnly: Bool { requiredExtras.contains("search") }
    /// Searchable: supports `search` and requires nothing else.
    var isSearchable: Bool {
        extraNames.contains("search") && requiredExtras.subtracting(["search"]).isEmpty
    }
    /// Home skips search-only catalogs, ones with other required extras,
    /// and ones whose manifest sets showInHome false.
    var showsOnHome: Bool {
        !isSearchOnly && requiredExtras.isEmpty && showInHome != false
    }
}

struct AddonManifest {
    let id: String
    let name: String
    let version: String
    let description: String?
    let logo: String?
    let types: [String]
    let idPrefixes: [String]?
    let resources: [AddonResource]
    let catalogs: [AddonCatalog]
    let configurationRequired: Bool

    init?(json: [String: Any], addonURL: String) {
        guard let id = json["id"] as? String else { return nil }
        self.id = id
        name = json["name"] as? String ?? id
        version = json["version"] as? String ?? ""
        description = json["description"] as? String
        logo = json["logo"] as? String
        types = json["types"] as? [String] ?? []
        idPrefixes = json["idPrefixes"] as? [String]
        configurationRequired = ((json["behaviorHints"] as? [String: Any])?["configurationRequired"] as? Bool) ?? false

        // resources: plain strings or {name, types, idPrefixes} (AddonMapper.kt).
        resources = (json["resources"] as? [Any] ?? []).compactMap { entry in
            if let name = entry as? String {
                return AddonResource(name: name, types: [], idPrefixes: nil)
            }
            if let dict = entry as? [String: Any], let name = dict["name"] as? String {
                return AddonResource(name: name, types: dict["types"] as? [String] ?? [],
                                     idPrefixes: dict["idPrefixes"] as? [String])
            }
            return nil
        }

        catalogs = (json["catalogs"] as? [[String: Any]] ?? []).compactMap { entry in
            guard let type = entry["type"] as? String, let catalogId = entry["id"] as? String else { return nil }
            var names = Set<String>()
            var required = Set<String>()
            for extra in entry["extra"] as? [[String: Any]] ?? [] {
                guard let name = extra["name"] as? String else { continue }
                names.insert(name)
                if extra["isRequired"] as? Bool == true { required.insert(name) }
            }
            names.formUnion(entry["extraSupported"] as? [String] ?? [])
            let extraRequired = entry["extraRequired"] as? [String] ?? []
            names.formUnion(extraRequired)
            required.formUnion(extraRequired)
            return AddonCatalog(addonURL: addonURL, type: type, id: catalogId,
                                name: entry["name"] as? String ?? catalogId,
                                extraNames: names, requiredExtras: required,
                                pageSize: entry["pageSize"] as? Int,
                                showInHome: entry["showInHome"] as? Bool)
        }
    }

    /// PlaybackAvailability.kt: resource name matches, AND (resource types
    /// empty or containing the type), AND (resource-level idPrefixes, else
    /// addon-level, else any id) by prefix.
    func supports(resource: String, type: String, id: String) -> Bool {
        resources.contains { res in
            guard res.name == resource else { return false }
            if !res.types.isEmpty && !res.types.contains(type) { return false }
            if res.types.isEmpty && !types.isEmpty && !types.contains(type) { return false }
            guard let prefixes = res.idPrefixes ?? idPrefixes, !prefixes.isEmpty else { return true }
            return prefixes.contains { id.hasPrefix($0) }
        }
    }
}

// MARK: - Catalog / meta

struct MetaPreview: Identifiable, Hashable {
    let id: String
    let type: String
    let name: String
    let poster: URL?
    let background: URL?
    let logo: URL?
    let description: String?
    let releaseInfo: String?
    let imdbRating: String?
    let genres: [String]

    /// For previews built outside the addon protocol (TMDB enrichment,
    /// recommendations and collections in TMDB.swift).
    init(id: String, type: String, name: String, poster: URL?, background: URL?, logo: URL?,
         description: String?, releaseInfo: String?, imdbRating: String?, genres: [String]) {
        self.id = id
        self.type = type
        self.name = name
        self.poster = poster
        self.background = background
        self.logo = logo
        self.description = description
        self.releaseInfo = releaseInfo
        self.imdbRating = imdbRating
        self.genres = genres
    }

    init?(json: [String: Any], fallbackType: String? = nil) {
        guard let id = json["id"] as? String,
              let type = (json["type"] as? String) ?? fallbackType
        else { return nil }
        self.id = id
        self.type = type
        name = json["name"] as? String ?? "Untitled"
        poster = AddonJSON.url(json["poster"])
        background = AddonJSON.url(json["background"])
        logo = AddonJSON.url(json["logo"])
        description = json["description"] as? String
        releaseInfo = AddonJSON.string(json["releaseInfo"]) ?? AddonJSON.string(json["year"])
        imdbRating = AddonJSON.string(json["imdbRating"])
        genres = AddonJSON.stringList(json["genres"]) ?? AddonJSON.stringList(json["genre"]) ?? []
    }
}

struct MetaVideo: Identifiable, Hashable {
    let id: String
    let title: String
    let season: Int
    let episode: Int?
    let released: String?
    let thumbnail: URL?
    let overview: String?
}

struct MetaDetail {
    let preview: MetaPreview
    let runtime: String?
    let cast: [String]
    let videos: [MetaVideo]
    let defaultVideoId: String?
    /// TMDB id when the meta carries one (Cinemeta: moviedb_id); plugins
    /// need it (their getStreams takes a TMDB id).
    let tmdbId: String?

    init?(json: [String: Any], fallbackType: String) {
        guard let preview = MetaPreview(json: json, fallbackType: fallbackType) else { return nil }
        self.preview = preview
        runtime = AddonJSON.string(json["runtime"])
        cast = AddonJSON.stringList(json["cast"]) ?? []
        defaultVideoId = (json["behaviorHints"] as? [String: Any])?["defaultVideoId"] as? String
        tmdbId = AddonJSON.string(json["moviedb_id"]) ?? AddonJSON.string(json["tmdb_id"])
        // videos[]: id, name|title, released, thumbnail, season,
        // episode|number, overview|description. No season -> season 0.
        videos = (json["videos"] as? [[String: Any]] ?? []).compactMap { video in
            guard let id = video["id"] as? String else { return nil }
            let season = AddonJSON.int(video["season"]) ?? 0
            let episode = AddonJSON.int(video["episode"]) ?? AddonJSON.int(video["number"])
            return MetaVideo(id: id,
                             title: (video["name"] as? String) ?? (video["title"] as? String) ?? "Episode \(episode ?? 0)",
                             season: season, episode: episode,
                             released: video["released"] as? String,
                             thumbnail: AddonJSON.url(video["thumbnail"]),
                             overview: (video["overview"] as? String) ?? (video["description"] as? String))
        }
    }

    /// Seasons in display order: 1, 2, ... then 0 ("Specials") last.
    var seasons: [Int] {
        let all = Set(videos.map(\.season))
        return all.filter { $0 > 0 }.sorted() + (all.contains(0) ? [0] : [])
    }

    func episodes(in season: Int) -> [MetaVideo] {
        videos.filter { $0.season == season }.sorted { ($0.episode ?? 0) < ($1.episode ?? 0) }
    }

    /// Default season: the season of behaviorHints.defaultVideoId, else the
    /// first season > 0 (MetaDetailsViewModel.kt).
    var defaultSeason: Int? {
        if let id = defaultVideoId, let video = videos.first(where: { $0.id == id }) { return video.season }
        return seasons.first
    }
}

// MARK: - Streams

struct AddonStream: Identifiable, Hashable {
    let id = UUID()
    let addonName: String
    let name: String?
    let title: String?
    let description: String?
    let url: URL?
    let infoHash: String?
    let fileIdx: Int?
    let externalUrl: URL?
    let requestHeaders: [String: String]
    let bingeGroup: String?
    let filename: String?
    let videoSize: Int64?
    /// Trackers from `sources` ("tracker:<url>"; "dht:" entries skipped),
    /// used to build the magnet (DebridMagnetBuilder.kt).
    let trackers: [String]

    init?(json: [String: Any], addonName: String) {
        self.addonName = addonName
        name = json["name"] as? String
        title = json["title"] as? String
        description = json["description"] as? String
        url = AddonJSON.url(json["url"])
        infoHash = (json["infoHash"] as? String)?.lowercased()
        fileIdx = AddonJSON.int(json["fileIdx"])
        externalUrl = AddonJSON.url(json["externalUrl"])
        let hints = json["behaviorHints"] as? [String: Any]
        let proxy = (hints?["proxyHeaders"] as? [String: Any])?["request"] as? [String: String]
        requestHeaders = proxy ?? [:]
        bingeGroup = hints?["bingeGroup"] as? String
        filename = hints?["filename"] as? String
        videoSize = (hints?["videoSize"] as? NSNumber)?.int64Value
        trackers = (json["sources"] as? [String] ?? []).compactMap { source in
            source.hasPrefix("tracker:") ? String(source.dropFirst("tracker:".count)) : nil
        }
        if url == nil && infoHash == nil && externalUrl == nil { return nil }
    }

    /// Card title = name ?: title ?: description, else "Unknown Stream".
    var displayTitle: String { name ?? title ?? description ?? "Unknown Stream" }
    /// Subtitle line = description ?: title (when it differs from the title).
    var displaySubtitle: String? {
        let text = description ?? title
        return text == displayTitle ? nil : text
    }

    /// De-duplication key: infoHash:fileIdx, else url (+name), else externalUrl.
    var dedupeKey: String {
        if let infoHash { return "\(infoHash):\(fileIdx ?? -1)" }
        if let url { return "\(url.absoluteString)|\(name ?? "")" }
        return externalUrl?.absoluteString ?? id.uuidString
    }

    static func == (lhs: AddonStream, rhs: AddonStream) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - JSON helpers

enum AddonJSON {
    static func string(_ value: Any?) -> String? {
        if let string = value as? String, !string.isEmpty { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    static func int(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String { return Int(string) }
        return nil
    }

    static func url(_ value: Any?) -> URL? {
        guard let string = value as? String, !string.isEmpty else { return nil }
        if string.hasPrefix("//") { return URL(string: "https:" + string) }
        return URL(string: string)
    }

    static func stringList(_ value: Any?) -> [String]? {
        if let list = value as? [String] { return list }
        if let string = value as? String {
            return string.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }
}

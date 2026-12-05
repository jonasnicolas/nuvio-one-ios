import Combine
import CryptoKit
import Foundation

// TMDB enrichment, ported from the source's core/tmdb/TmdbService.kt
// (IMDb <-> TMDB ids), core/tmdb/TmdbMetadataService.kt (fetchEnrichment,
// fetchEpisodeEnrichment, fetchMoreLikeThis, fetchMovieCollection),
// core/tmdb/MetaPreviewEnricher.kt (Home hero), data/remote/api/TmdbApi.kt
// and data/local/TmdbSettingsDataStore.kt.
//
// Differences from the source:
// - No key is built in (the source ships BuildConfig.TMDB_API_KEY). The user
//   sets their own key once in Settings > TMDB; Settings > Plugins shares it.
//   Either a v3 API key (sent as ?api_key=) or a v4 API Read Access Token
//   (sent as Authorization: Bearer) works.
// - One request per title: details with append_to_response (credits /
//   aggregate_credits, images, videos, release_dates / content_ratings,
//   recommendations, external_ids) instead of the source's six parallel calls.
// - Recommendations and collection parts use the backdrop TMDB returns in
//   the list (the source fetches each item's localized backdrop, and each TV
//   recommendation's details for its year range).
// - The English fallback for CJK-only cast names and titles, and alternative
//   titles, are not ported.
// - Responses are cached in memory and on disk (Caches/tmdb), so details
//   screens don't refetch on every open.

// MARK: - Settings

/// One TMDB language choice (data/local/PlayerSettingsDataStore.kt
/// AVAILABLE_TMDB_LANGUAGES).
struct TMDBLanguage: Hashable, Identifiable {
    let code: String
    let name: String
    var id: String { code }

    static let all: [TMDBLanguage] = [
        TMDBLanguage(code: "af", name: "Afrikaans"),
        TMDBLanguage(code: "sq", name: "Albanian"),
        TMDBLanguage(code: "am", name: "Amharic"),
        TMDBLanguage(code: "ar", name: "Arabic"),
        TMDBLanguage(code: "hy", name: "Armenian"),
        TMDBLanguage(code: "az", name: "Azerbaijani"),
        TMDBLanguage(code: "eu", name: "Basque"),
        TMDBLanguage(code: "be", name: "Belarusian"),
        TMDBLanguage(code: "bn", name: "Bengali"),
        TMDBLanguage(code: "bs", name: "Bosnian"),
        TMDBLanguage(code: "bg", name: "Bulgarian"),
        TMDBLanguage(code: "my", name: "Burmese"),
        TMDBLanguage(code: "ca", name: "Catalan"),
        TMDBLanguage(code: "zh", name: "Chinese"),
        TMDBLanguage(code: "zh-CN", name: "Chinese (Simplified)"),
        TMDBLanguage(code: "zh-TW", name: "Chinese (Traditional)"),
        TMDBLanguage(code: "hr", name: "Croatian"),
        TMDBLanguage(code: "cs", name: "Czech"),
        TMDBLanguage(code: "da", name: "Danish"),
        TMDBLanguage(code: "nl", name: "Dutch"),
        TMDBLanguage(code: "en", name: "English"),
        TMDBLanguage(code: "et", name: "Estonian"),
        TMDBLanguage(code: "tl", name: "Filipino"),
        TMDBLanguage(code: "fi", name: "Finnish"),
        TMDBLanguage(code: "fr", name: "French"),
        TMDBLanguage(code: "gl", name: "Galician"),
        TMDBLanguage(code: "ka", name: "Georgian"),
        TMDBLanguage(code: "de", name: "German"),
        TMDBLanguage(code: "el", name: "Greek"),
        TMDBLanguage(code: "gu", name: "Gujarati"),
        TMDBLanguage(code: "he", name: "Hebrew"),
        TMDBLanguage(code: "hi", name: "Hindi"),
        TMDBLanguage(code: "hu", name: "Hungarian"),
        TMDBLanguage(code: "is", name: "Icelandic"),
        TMDBLanguage(code: "id", name: "Indonesian"),
        TMDBLanguage(code: "ga", name: "Irish"),
        TMDBLanguage(code: "it", name: "Italian"),
        TMDBLanguage(code: "ja", name: "Japanese"),
        TMDBLanguage(code: "kn", name: "Kannada"),
        TMDBLanguage(code: "kk", name: "Kazakh"),
        TMDBLanguage(code: "km", name: "Khmer"),
        TMDBLanguage(code: "ko", name: "Korean"),
        TMDBLanguage(code: "lo", name: "Lao"),
        TMDBLanguage(code: "lv", name: "Latvian"),
        TMDBLanguage(code: "lt", name: "Lithuanian"),
        TMDBLanguage(code: "mk", name: "Macedonian"),
        TMDBLanguage(code: "ms", name: "Malay"),
        TMDBLanguage(code: "ml", name: "Malayalam"),
        TMDBLanguage(code: "mt", name: "Maltese"),
        TMDBLanguage(code: "mr", name: "Marathi"),
        TMDBLanguage(code: "mn", name: "Mongolian"),
        TMDBLanguage(code: "ne", name: "Nepali"),
        TMDBLanguage(code: "no", name: "Norwegian"),
        TMDBLanguage(code: "pa", name: "Punjabi"),
        TMDBLanguage(code: "fa", name: "Persian"),
        TMDBLanguage(code: "pl", name: "Polish"),
        TMDBLanguage(code: "pt", name: "Portuguese (Portugal)"),
        TMDBLanguage(code: "pt-br", name: "Portuguese (Brazil)"),
        TMDBLanguage(code: "ro", name: "Romanian"),
        TMDBLanguage(code: "ru", name: "Russian"),
        TMDBLanguage(code: "sr", name: "Serbian"),
        TMDBLanguage(code: "si", name: "Sinhala"),
        TMDBLanguage(code: "sk", name: "Slovak"),
        TMDBLanguage(code: "sl", name: "Slovenian"),
        TMDBLanguage(code: "es", name: "Spanish"),
        TMDBLanguage(code: "es-419", name: "Spanish (Latin America)"),
        TMDBLanguage(code: "sw", name: "Swahili"),
        TMDBLanguage(code: "sv", name: "Swedish"),
        TMDBLanguage(code: "ta", name: "Tamil"),
        TMDBLanguage(code: "te", name: "Telugu"),
        TMDBLanguage(code: "th", name: "Thai"),
        TMDBLanguage(code: "tr", name: "Turkish"),
        TMDBLanguage(code: "uk", name: "Ukrainian"),
        TMDBLanguage(code: "ur", name: "Urdu"),
        TMDBLanguage(code: "uz", name: "Uzbek"),
        TMDBLanguage(code: "vi", name: "Vietnamese"),
        TMDBLanguage(code: "cy", name: "Welsh"),
        TMDBLanguage(code: "zu", name: "Zulu"),
        TMDBLanguage(code: "en-AU", name: "English (Australia)"),
        TMDBLanguage(code: "en-CA", name: "English (Canada)"),
        TMDBLanguage(code: "en-GB", name: "English (United Kingdom)"),
        TMDBLanguage(code: "en-AU", name: "English (Australia)"),
        TMDBLanguage(code: "en-CA", name: "English (Canada)"),
        TMDBLanguage(code: "en-GB", name: "English (United Kingdom)"),
    ]

    static func displayName(for code: String) -> String {
        all.first(where: { $0.code == code })?.name ?? code.uppercased()
    }
}

/// A snapshot of Settings > TMDB, readable from any thread (straight from
/// UserDefaults). Defaults follow domain/model/TmdbSettings.kt.
struct TMDBConfig {
    let apiKey: String
    let enabled: Bool
    let modernHomeEnabled: Bool
    let language: String
    let useArtwork: Bool
    let useBasicInfo: Bool
    let useDetails: Bool
    let useCredits: Bool
    let useProductions: Bool
    let useNetworks: Bool
    let useEpisodes: Bool
    let useTrailers: Bool
    let useMoreLikeThis: Bool
    let useCollections: Bool

    var hasKey: Bool { !apiKey.isEmpty }
    /// Enrichment runs only with the switch on and a key set.
    var isActive: Bool { enabled && hasKey }

    static func current() -> TMDBConfig {
        let defaults = UserDefaults.standard
        func flag(_ key: String, _ fallback: Bool) -> Bool {
            defaults.object(forKey: key) as? Bool ?? fallback
        }
        return TMDBConfig(
            apiKey: TMDBSettings.storedKey().trimmingCharacters(in: .whitespacesAndNewlines),
            enabled: flag(TMDBSettings.Keys.enabled, false),
            modernHomeEnabled: flag(TMDBSettings.Keys.modernHomeEnabled, false),
            language: defaults.string(forKey: TMDBSettings.Keys.language) ?? "en",
            useArtwork: flag(TMDBSettings.Keys.useArtwork, true),
            useBasicInfo: flag(TMDBSettings.Keys.useBasicInfo, true),
            useDetails: flag(TMDBSettings.Keys.useDetails, true),
            useCredits: flag(TMDBSettings.Keys.useCredits, true),
            useProductions: flag(TMDBSettings.Keys.useProductions, true),
            useNetworks: flag(TMDBSettings.Keys.useNetworks, true),
            useEpisodes: flag(TMDBSettings.Keys.useEpisodes, true),
            useTrailers: flag(TMDBSettings.Keys.useTrailers, true),
            useMoreLikeThis: flag(TMDBSettings.Keys.useMoreLikeThis, true),
            useCollections: flag(TMDBSettings.Keys.useCollections, true)
        )
    }
}

/// Settings > TMDB (data/local/TmdbSettingsDataStore.kt): the shared TMDB
/// key, the enrichment switch, Home hero, language and the per-field
/// groups. The key was first kept by Settings > Plugins
/// ("plugins.tmdb_key"); it is moved here on first read so it is set once.
final class TMDBSettings: ObservableObject {
    static let shared = TMDBSettings()

    enum Keys {
        static let apiKey = "tmdb.api_key"
        static let legacyPluginKey = "plugins.tmdb_key"
        static let enabled = "tmdb.enabled"
        static let modernHomeEnabled = "tmdb.modern_home_enabled"
        static let language = "tmdb.language"
        static let useArtwork = "tmdb.use_artwork"
        static let useBasicInfo = "tmdb.use_basic_info"
        static let useDetails = "tmdb.use_details"
        static let useCredits = "tmdb.use_credits"
        static let useProductions = "tmdb.use_productions"
        static let useNetworks = "tmdb.use_networks"
        static let useEpisodes = "tmdb.use_episodes"
        static let useTrailers = "tmdb.use_trailers"
        static let useMoreLikeThis = "tmdb.use_more_like_this"
        static let useCollections = "tmdb.use_collections"
    }

    /// The key as stored, falling back to (and migrating) the old Plugins key.
    static func storedKey() -> String {
        let defaults = UserDefaults.standard
        if let key = defaults.string(forKey: Keys.apiKey) { return key }
        let legacy = defaults.string(forKey: Keys.legacyPluginKey) ?? ""
        if !legacy.isEmpty { defaults.set(legacy, forKey: Keys.apiKey) }
        return legacy
    }

    @Published var apiKey: String { didSet { defaults.set(apiKey, forKey: Keys.apiKey) } }
    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: Keys.enabled) } }
    @Published var modernHomeEnabled: Bool { didSet { defaults.set(modernHomeEnabled, forKey: Keys.modernHomeEnabled) } }
    @Published var language: String { didSet { defaults.set(language, forKey: Keys.language) } }
    @Published var useArtwork: Bool { didSet { defaults.set(useArtwork, forKey: Keys.useArtwork) } }
    @Published var useBasicInfo: Bool { didSet { defaults.set(useBasicInfo, forKey: Keys.useBasicInfo) } }
    @Published var useDetails: Bool { didSet { defaults.set(useDetails, forKey: Keys.useDetails) } }
    @Published var useCredits: Bool { didSet { defaults.set(useCredits, forKey: Keys.useCredits) } }
    @Published var useProductions: Bool { didSet { defaults.set(useProductions, forKey: Keys.useProductions) } }
    @Published var useNetworks: Bool { didSet { defaults.set(useNetworks, forKey: Keys.useNetworks) } }
    @Published var useEpisodes: Bool { didSet { defaults.set(useEpisodes, forKey: Keys.useEpisodes) } }
    @Published var useTrailers: Bool { didSet { defaults.set(useTrailers, forKey: Keys.useTrailers) } }
    @Published var useMoreLikeThis: Bool { didSet { defaults.set(useMoreLikeThis, forKey: Keys.useMoreLikeThis) } }
    @Published var useCollections: Bool { didSet { defaults.set(useCollections, forKey: Keys.useCollections) } }

    private let defaults = UserDefaults.standard

    var hasKey: Bool { !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var isActive: Bool { enabled && hasKey }
    /// The current values as a snapshot (same as TMDBConfig.current()).
    var config: TMDBConfig {
        TMDBConfig(apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines), enabled: enabled,
                   modernHomeEnabled: modernHomeEnabled, language: language, useArtwork: useArtwork,
                   useBasicInfo: useBasicInfo, useDetails: useDetails, useCredits: useCredits,
                   useProductions: useProductions, useNetworks: useNetworks, useEpisodes: useEpisodes,
                   useTrailers: useTrailers, useMoreLikeThis: useMoreLikeThis, useCollections: useCollections)
    }

    private init() {
        let config = TMDBConfig.current()
        apiKey = TMDBSettings.storedKey()
        enabled = config.enabled
        modernHomeEnabled = config.modernHomeEnabled
        language = config.language
        useArtwork = config.useArtwork
        useBasicInfo = config.useBasicInfo
        useDetails = config.useDetails
        useCredits = config.useCredits
        useProductions = config.useProductions
        useNetworks = config.useNetworks
        useEpisodes = config.useEpisodes
        useTrailers = config.useTrailers
        useMoreLikeThis = config.useMoreLikeThis
        useCollections = config.useCollections
    }
}

// MARK: - Client

enum TMDBKeyCheck {
    case valid, rejected, unreachable
}

/// HTTP to api.themoviedb.org/3 (data/remote/api/TmdbApi.kt).
enum TMDBClient {
    static let base = "https://api.themoviedb.org/3/"

    /// A v4 API Read Access Token is a JWT ("eyJ..."); a v3 API key is 32
    /// hex characters.
    static func usesBearer(_ key: String) -> Bool {
        key.hasPrefix("eyJ") || key.count > 40
    }

    static func request(path: String, query: [URLQueryItem], key: String) -> URLRequest? {
        guard var components = URLComponents(string: base + path) else { return nil }
        var items = query
        let bearer = usesBearer(key)
        if !bearer { items.append(URLQueryItem(name: "api_key", value: key)) }
        components.queryItems = items.isEmpty ? nil : items
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if bearer { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        return request
    }

    /// GET; nil without a key, on any network error or a non-2xx status.
    static func fetch(path: String, query: [URLQueryItem], key: String) async -> Data? {
        guard !key.isEmpty, let urlRequest = TMDBClient.request(path: path, query: query, key: key) else { return nil }
        let started = Date()
        let result = try? await URLSession.shared.data(for: urlRequest)
        if let url = urlRequest.url {
            // Developer options > Network logging (host and status only).
            DebugLog.shared.network(url, status: (result?.1 as? HTTPURLResponse)?.statusCode ?? 0, started: started)
        }
        guard let result,
              let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode)
        else { return nil }
        return result.0
    }

    /// Settings > TMDB "Check key": GET /configuration.
    static func check(key: String) async -> TMDBKeyCheck {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let urlRequest = TMDBClient.request(path: "configuration", query: [], key: trimmed) else {
            return .rejected
        }
        guard let result = try? await URLSession.shared.data(for: urlRequest),
              let http = result.1 as? HTTPURLResponse else { return .unreachable }
        if (200..<300).contains(http.statusCode) { return .valid }
        return http.statusCode == 401 || http.statusCode == 403 || http.statusCode == 404 ? .rejected : .unreachable
    }
}

// MARK: - Cache

/// Memory + small disk cache of TMDB responses, keyed by path and query
/// (never the key). Concurrent requests for the same URL share one fetch
/// (the source's enrichmentInFlight / episodeInFlight maps).
actor TMDBCache {
    static let shared = TMDBCache()

    private struct Entry {
        let stored: Date
        let data: Data
    }

    private var memory: [String: Entry] = [:]
    private var inFlight: [String: Task<Data?, Never>] = [:]
    private static let memoryLimit = 150
    private static let diskLimit = 400

    func data(path: String, query: [URLQueryItem], key: String, ttl: TimeInterval) async -> Data? {
        let cacheKey = path + "?" + query.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
        if let entry = memory[cacheKey], Date().timeIntervalSince(entry.stored) < ttl { return entry.data }
        if let running = inFlight[cacheKey] { return await running.value }
        let file = Self.fileURL(for: cacheKey)
        let task = Task.detached(priority: .userInitiated) { () -> Data? in
            if let file, let cached = TMDBCache.readDisk(file, ttl: ttl) { return cached }
            guard let fresh = await TMDBClient.fetch(path: path, query: query, key: key) else { return nil }
            if let file { TMDBCache.writeDisk(fresh, to: file) }
            return fresh
        }
        inFlight[cacheKey] = task
        let result = await task.value
        inFlight[cacheKey] = nil
        if let result { remember(result, for: cacheKey) }
        return result
    }

    /// Developer options > Clear TMDB cache: memory and Caches/tmdb.
    func clear() {
        memory.removeAll()
        if let directory = Self.directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func remember(_ data: Data, for cacheKey: String) {
        if memory.count >= Self.memoryLimit,
           let oldest = memory.min(by: { $0.value.stored < $1.value.stored })?.key {
            memory[oldest] = nil
        }
        memory[cacheKey] = Entry(stored: Date(), data: data)
    }

    private static var directory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("tmdb", isDirectory: true)
    }

    private static func fileURL(for cacheKey: String) -> URL? {
        let digest = SHA256.hash(data: Data(cacheKey.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return directory?.appendingPathComponent(name + ".json")
    }

    private static func readDisk(_ file: URL, ttl: TimeInterval) -> Data? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let modified = attributes[.modificationDate] as? Date,
              Date().timeIntervalSince(modified) < ttl
        else { return nil }
        return try? Data(contentsOf: file)
    }

    private static func writeDisk(_ data: Data, to file: URL) {
        guard let directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        if Int.random(in: 0..<20) == 0 { prune(directory) }
    }

    /// Keeps the newest `diskLimit` files.
    private static func prune(_ directory: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]),
              files.count > diskLimit else { return }
        func modified(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        let sorted = files.sorted { modified($0) > modified($1) }
        for file in sorted.dropFirst(diskLimit) { try? fm.removeItem(at: file) }
    }
}

// MARK: - Models

/// A cast or crew card (the source's MetaCastMember).
struct TMDBPerson: Identifiable, Hashable {
    /// TMDB person id (the name when TMDB gives none).
    let personId: String
    let name: String
    let role: String?
    let photo: URL?

    /// One card per person and role (a director who also acts shows twice).
    var id: String { personId + "|" + (role ?? "") }
}

/// A production company or network (MetaCompany).
struct TMDBCompany: Identifiable, Hashable {
    let id: String
    let name: String
    let logo: URL?
}

/// A YouTube trailer (MetaTrailer, source "TMDB").
struct TMDBTrailer: Identifiable, Hashable {
    let id: String  // YouTube video id
    let name: String?
    let type: String?

    var url: URL? { URL(string: "https://www.youtube.com/watch?v=\(id)") }
    var thumbnail: URL? { URL(string: "https://img.youtube.com/vi/\(id)/hqdefault.jpg") }
}

/// TmdbEpisodeEnrichment.
struct TMDBEpisode: Hashable {
    let title: String?
    let overview: String?
    let thumbnail: URL?
    let airDate: String?
    let runtimeMinutes: Int?

    static func key(season: Int, episode: Int) -> String { "\(season):\(episode)" }
}

/// TmdbMovieCollection: the collection's movies in release order.
struct TMDBCollection {
    let name: String?
    let items: [MetaPreview]
}

/// TmdbEnrichment, plus the recommendations and IMDb id that come in the
/// same response.
struct TMDBEnrichment {
    let tmdbId: Int
    let isSeries: Bool
    let imdbId: String?
    let localizedTitle: String?
    let description: String?
    let genres: [String]
    let backdrop: URL?
    let logo: URL?
    let poster: URL?
    /// Director (movies) or Creator (series), else Writer, then the cast.
    let people: [TMDBPerson]
    let castNames: [String]
    let directors: [String]
    let creators: [String]
    let writers: [String]
    let releaseInfo: String?
    let rating: Double?
    let runtimeMinutes: Int?
    let status: String?
    let ageRating: String?
    let countries: [String]
    let language: String?
    let productionCompanies: [TMDBCompany]
    let networks: [TMDBCompany]
    let collectionId: Int?
    let collectionName: String?
    let trailers: [TMDBTrailer]
    let recommendations: [MetaPreview]

    /// The addon preview with TMDB fields laid over it, per the field
    /// groups (MetaDetailsViewModel.kt enrichMeta, MetaPreviewEnricher.kt).
    /// The poster is replaced only on Home (MetaPreviewEnricher).
    func applied(to preview: MetaPreview, config: TMDBConfig, includePoster: Bool) -> MetaPreview {
        var newName = preview.name
        var newDescription = preview.description
        var newGenres = preview.genres
        var newBackground = preview.background
        var newLogo = preview.logo
        var newPoster = preview.poster
        if config.useArtwork {
            newBackground = backdrop ?? newBackground
            newLogo = logo ?? newLogo
            if includePoster { newPoster = poster ?? newPoster }
        }
        if config.useBasicInfo {
            newName = localizedTitle ?? newName
            newDescription = description ?? newDescription
            if !genres.isEmpty { newGenres = genres }
        }
        return MetaPreview(id: preview.id, type: preview.type, name: newName,
                           poster: newPoster, background: newBackground,
                           logo: newLogo, description: newDescription,
                           releaseInfo: preview.releaseInfo ?? releaseInfo,
                           imdbRating: preview.imdbRating, genres: newGenres)
    }
}

// MARK: - Service

/// TmdbService.kt + TmdbMetadataService.kt.
enum TMDBService {
    private static let day: TimeInterval = 24 * 60 * 60
    private static let youTubeId = try? NSRegularExpression(pattern: "^[a-zA-Z0-9_-]{11}$")

    /// Region used for logos and age ratings when the language has none
    /// (LANGUAGE_DEFAULT_REGION).
    private static let defaultRegion: [String: String] = [
        "ar": "SA", "bg": "BG", "bs": "BA", "cs": "CZ", "da": "DK",
        "de": "DE", "el": "GR", "es": "ES", "et": "EE", "fi": "FI",
        "fr": "FR", "he": "IL", "hi": "IN", "hr": "HR", "hu": "HU",
        "id": "ID", "it": "IT", "ja": "JP", "ko": "KR", "lt": "LT",
        "lv": "LV", "nl": "NL", "no": "NO", "pl": "PL", "pt": "PT",
        "ro": "RO", "ru": "RU", "sk": "SK", "sl": "SI", "sr": "RS",
        "sv": "SE", "th": "TH", "tr": "TR", "uk": "UA", "vi": "VN",
        "zh": "CN",
    ]

    // MARK: Ids

    /// normalizeTmdbLanguage: pt_br / pt-br -> pt-BR; es-419 -> es-MX.
    static func normalizeLanguage(_ language: String?) -> String {
        let raw = (language ?? "").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "_", with: "-")
        guard !raw.isEmpty else { return "en" }
        let parts = raw.split(separator: "-").map(String.init)
        let normalized = parts.count == 2 ? parts[0].lowercased() + "-" + parts[1].uppercased() : raw.lowercased()
        return normalized == "es-419" ? "es-MX" : normalized
    }

    /// ensureTmdbId: "tmdb:123" / "movie:123" / "123" are TMDB ids already;
    /// "tt..." (also "tt...:1:2") goes through /find.
    static func tmdbId(for id: String, series: Bool, key: String) async -> Int? {
        var clean = id
        for prefix in ["tmdb:", "movie:", "series:"] where clean.hasPrefix(prefix) {
            clean = String(clean.dropFirst(prefix.count))
        }
        let idPart = String(clean.split(separator: ":").first ?? "")
            .split(separator: "/").first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        if idPart.hasPrefix("tt") {
            guard let found = await TMDB.find(imdbId: idPart, key: key, series: series) else { return nil }
            return Int(found)
        }
        if !idPart.isEmpty, idPart.allSatisfy(\.isNumber) { return Int(idPart) }
        return nil
    }

    /// The number in a "tmdb:123" id, else nil.
    static func tmdbNumber(fromTmdbId id: String) -> Int? {
        guard id.hasPrefix("tmdb:") else { return nil }
        return Int(id.dropFirst("tmdb:".count).split(separator: ":").first ?? "")
    }

    /// tmdbToImdb: /{movie|tv}/{id}/external_ids.
    static func imdbId(tmdbId: Int, series: Bool, key: String) async -> String? {
        let path = "\(series ? "tv" : "movie")/\(tmdbId)/external_ids"
        guard let data = await TMDBCache.shared.data(path: path, query: [], key: key, ttl: 30 * day),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let imdb = json["imdb_id"] as? String, imdb.hasPrefix("tt")
        else { return nil }
        return imdb
    }

    // MARK: Enrichment

    /// fetchEnrichment, plus recommendations (fetchMoreLikeThis) from the
    /// same response.
    static func enrichment(tmdbId: Int, series: Bool, config: TMDBConfig) async -> TMDBEnrichment? {
        guard config.hasKey else { return nil }
        let language = normalizeLanguage(config.language)
        let languageCode = String(language.split(separator: "-").first ?? "en")
        let appended = series
            ? "aggregate_credits,images,videos,content_ratings,recommendations,external_ids"
            : "credits,images,videos,release_dates,recommendations,external_ids"
        var imageLanguages: [String] = []
        for code in [languageCode, language, "en", "null"] where !imageLanguages.contains(code) {
            imageLanguages.append(code)
        }
        let videoLanguages = languageCode == "en" ? "en" : "\(languageCode),en"
        let query = [
            URLQueryItem(name: "language", value: language),
            URLQueryItem(name: "append_to_response", value: appended),
            URLQueryItem(name: "include_image_language", value: imageLanguages.joined(separator: ",")),
            URLQueryItem(name: "include_video_language", value: videoLanguages),
        ]
        let path = "\(series ? "tv" : "movie")/\(tmdbId)"
        guard let data = await TMDBCache.shared.data(path: path, query: query, key: config.apiKey, ttl: day),
              let details = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return parse(details, tmdbId: tmdbId, series: series, language: language)
    }

    private static func parse(_ details: [String: Any], tmdbId: Int, series: Bool, language: String) -> TMDBEnrichment {
        let languageCode = String(language.split(separator: "-").first ?? "en")

        let genres = (details["genres"] as? [[String: Any]] ?? []).compactMap { nonBlank($0["name"]) }
        let description = nonBlank(details["overview"])
        let status = nonBlank(details["status"])
        let releaseInfo: String?
        if series {
            if let start = yearPart(details["first_air_date"]) {
                releaseInfo = showYearRange(start: start, end: yearPart(details["last_air_date"]), status: status)
            } else {
                releaseInfo = nil
            }
        } else {
            releaseInfo = yearPart(details["release_date"])
        }
        let voteAverage = (details["vote_average"] as? NSNumber)?.doubleValue
        let rating = (voteAverage ?? 0) > 0 ? voteAverage : nil
        let runtime = AddonJSON.int(details["runtime"]).flatMap { $0 > 0 ? $0 : nil }
            ?? (details["episode_run_time"] as? [Any])?.first.flatMap { AddonJSON.int($0) }
        var countries = (details["production_countries"] as? [[String: Any]] ?? [])
            .compactMap { nonBlank($0["iso_3166_1"])?.uppercased() }
        if countries.isEmpty { countries = details["origin_country"] as? [String] ?? [] }
        let originalLanguage = nonBlank(details["original_language"])

        // A title TMDB has no translation for comes back as the original
        // title: keep the addon's title then (droppedUntranslatedTitle).
        let rawTitle = nonBlank(details["title"]) ?? nonBlank(details["name"])
        let originalTitle = nonBlank(details["original_title"]) ?? nonBlank(details["original_name"])
        var localizedTitle = rawTitle
        if let rawTitle, let originalTitle, rawTitle == originalTitle, !language.hasPrefix("en"),
           let originalLanguage, !language.hasPrefix(originalLanguage) {
            localizedTitle = nil
        }

        let companies = (details["production_companies"] as? [[String: Any]] ?? []).compactMap { company($0) }
        let networks = (details["networks"] as? [[String: Any]] ?? []).compactMap { company($0) }

        let collectionInfo = details["belongs_to_collection"] as? [String: Any]
        let images = details["images"] as? [String: Any]
        let logoPath = bestImagePath(images?["logos"] as? [[String: Any]] ?? [], language: language)

        // Credits: movie credits, or the series' aggregate credits mapped to
        // the same shape (mapAggregateCreditsToStandard).
        var castMembers: [TMDBPerson] = []
        var crew: [(id: String, name: String, job: String, photo: URL?)] = []
        if series {
            let aggregate = details["aggregate_credits"] as? [String: Any]
            for member in aggregate?["cast"] as? [[String: Any]] ?? [] {
                guard let name = nonBlank(member["name"]) ?? nonBlank(member["original_name"]) else { continue }
                let character = ((member["roles"] as? [[String: Any]])?.first).flatMap { nonBlank($0["character"]) }
                castMembers.append(TMDBPerson(personId: personId(member, name), name: name, role: character,
                                              photo: image(member["profile_path"], size: "w185")))
            }
            for member in aggregate?["crew"] as? [[String: Any]] ?? [] {
                guard let name = nonBlank(member["name"]) ?? nonBlank(member["original_name"]) else { continue }
                for job in member["jobs"] as? [[String: Any]] ?? [] {
                    guard let title = nonBlank(job["job"]) else { continue }
                    crew.append((id: personId(member, name), name: name, job: title,
                                 photo: image(member["profile_path"], size: "w185")))
                }
            }
        } else {
            let credits = details["credits"] as? [String: Any]
            for member in credits?["cast"] as? [[String: Any]] ?? [] {
                guard let name = nonBlank(member["name"]) ?? nonBlank(member["original_name"]) else { continue }
                castMembers.append(TMDBPerson(personId: personId(member, name), name: name, role: nonBlank(member["character"]),
                                              photo: image(member["profile_path"], size: "w185")))
            }
            for member in credits?["crew"] as? [[String: Any]] ?? [] {
                guard let name = nonBlank(member["name"]) ?? nonBlank(member["original_name"]),
                      let job = nonBlank(member["job"]) else { continue }
                crew.append((id: personId(member, name), name: name, job: job,
                             photo: image(member["profile_path"], size: "w185")))
            }
        }

        var creatorMembers: [TMDBPerson] = []
        if series {
            for creator in details["created_by"] as? [[String: Any]] ?? [] {
                guard let name = nonBlank(creator["name"]) ?? nonBlank(creator["original_name"]) else { continue }
                creatorMembers.append(TMDBPerson(personId: personId(creator, name), name: name, role: "Creator",
                                                 photo: image(creator["profile_path"], size: "w185")))
            }
        }
        let directorMembers = crew.filter { $0.job.lowercased() == "director" }
            .map { TMDBPerson(personId: $0.id, name: $0.name, role: "Director", photo: $0.photo) }
        let writerMembers = crew.filter { $0.job.lowercased().contains("writer") || $0.job.lowercased().contains("screenplay") }
            .map { TMDBPerson(personId: $0.id, name: $0.name, role: "Writer", photo: $0.photo) }

        // Only Director (movies) or Creator (series) are shown; Writer when
        // neither exists.
        let leading: [TMDBPerson]
        if series && !creatorMembers.isEmpty {
            leading = unique(creatorMembers)
        } else if !series && !directorMembers.isEmpty {
            leading = unique(directorMembers)
        } else {
            leading = unique(writerMembers)
        }
        var seen = Set<String>()
        var people: [TMDBPerson] = []
        for person in leading + castMembers {
            if seen.insert(person.id).inserted { people.append(person) }
        }

        // Trailers: the user's language first, else English (fetchTmdbTrailers).
        let videos = (details["videos"] as? [String: Any])?["results"] as? [[String: Any]] ?? []
        let localizedVideos = videos.filter { ($0["iso_639_1"] as? String) == languageCode }
        let trailers = rankTrailers(localizedVideos.isEmpty ? videos : localizedVideos)

        let ageRating: String?
        if series {
            ageRating = tvAgeRating((details["content_ratings"] as? [String: Any])?["results"] as? [[String: Any]] ?? [],
                                    language: language)
        } else {
            ageRating = movieAgeRating((details["release_dates"] as? [String: Any])?["results"] as? [[String: Any]] ?? [],
                                       language: language)
        }

        let recommendationResults = (details["recommendations"] as? [String: Any])?["results"] as? [[String: Any]] ?? []
        let externalIds = details["external_ids"] as? [String: Any]

        return TMDBEnrichment(
            tmdbId: tmdbId,
            isSeries: series,
            imdbId: nonBlank(externalIds?["imdb_id"]) ?? nonBlank(details["imdb_id"]),
            localizedTitle: localizedTitle,
            description: description,
            genres: genres,
            backdrop: image(details["backdrop_path"], size: "w1280"),
            logo: image(logoPath, size: "w500"),
            poster: image(details["poster_path"], size: "w500"),
            people: people,
            castNames: castMembers.map(\.name),
            directors: unique(directorMembers).map(\.name),
            creators: unique(creatorMembers).map(\.name),
            writers: unique(writerMembers).map(\.name),
            releaseInfo: releaseInfo,
            rating: rating,
            runtimeMinutes: runtime,
            status: status,
            ageRating: ageRating,
            countries: countries,
            language: originalLanguage,
            productionCompanies: companies,
            networks: networks,
            collectionId: AddonJSON.int(collectionInfo?["id"]),
            collectionName: nonBlank(collectionInfo?["name"]),
            trailers: trailers,
            recommendations: recommendations(recommendationResults, series: series, languageCode: languageCode)
        )
    }

    // MARK: Episodes

    /// fetchEpisodeEnrichment: /tv/{id}/season/{n} for each season, keyed
    /// by TMDBEpisode.key(season:episode:).
    static func episodes(tmdbId: Int, seasons: [Int], config: TMDBConfig) async -> [String: TMDBEpisode] {
        guard config.hasKey, !seasons.isEmpty else { return [:] }
        let language = normalizeLanguage(config.language)
        let key = config.apiKey
        var distinct: [Int] = []
        for season in seasons where !distinct.contains(season) { distinct.append(season) }
        return await withTaskGroup(of: [String: TMDBEpisode].self) { group in
            for season in distinct {
                group.addTask {
                    await TMDBService.seasonEpisodes(tmdbId: tmdbId, season: season, language: language, key: key)
                }
            }
            var merged: [String: TMDBEpisode] = [:]
            for await part in group {
                merged.merge(part) { current, _ in current }
            }
            return merged
        }
    }

    private static func seasonEpisodes(tmdbId: Int, season: Int, language: String, key: String) async -> [String: TMDBEpisode] {
        let query = [URLQueryItem(name: "language", value: language)]
        guard let data = await TMDBCache.shared.data(path: "tv/\(tmdbId)/season/\(season)", query: query, key: key, ttl: day),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        var result: [String: TMDBEpisode] = [:]
        for episode in json["episodes"] as? [[String: Any]] ?? [] {
            guard let number = AddonJSON.int(episode["episode_number"]) else { continue }
            result[TMDBEpisode.key(season: season, episode: number)] = TMDBEpisode(
                title: nonBlank(episode["name"]),
                overview: nonBlank(episode["overview"]),
                thumbnail: image(episode["still_path"], size: "w500"),
                airDate: nonBlank(episode["air_date"]),
                runtimeMinutes: AddonJSON.int(episode["runtime"])
            )
        }
        return result
    }

    // MARK: Collection

    /// fetchMovieCollection: the parts in release order (no date last).
    static func collection(id: Int, config: TMDBConfig) async -> TMDBCollection? {
        guard config.hasKey else { return nil }
        let language = normalizeLanguage(config.language)
        let query = [URLQueryItem(name: "language", value: language)]
        guard let data = await TMDBCache.shared.data(path: "collection/\(id)", query: query, key: config.apiKey, ttl: 7 * day),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        let parts = (json["parts"] as? [[String: Any]] ?? []).sorted {
            (nonBlank($0["release_date"]) ?? "9999") < (nonBlank($1["release_date"]) ?? "9999")
        }
        let items = parts.compactMap { preview(from: $0, series: false) }
        return items.isEmpty ? nil : TMDBCollection(name: nonBlank(json["name"]), items: items)
    }

    // MARK: Helpers

    /// fetchMoreLikeThis ranking: the user's language first, then vote
    /// count and average; weak titles (under 20 votes and under 6.0) are
    /// dropped when anything else is left; 12 at most.
    private static func recommendations(_ results: [[String: Any]], series: Bool, languageCode: String) -> [MetaPreview] {
        func votes(_ item: [String: Any]) -> Int { AddonJSON.int(item["vote_count"]) ?? 0 }
        func average(_ item: [String: Any]) -> Double { (item["vote_average"] as? NSNumber)?.doubleValue ?? 0 }
        func local(_ item: [String: Any]) -> Bool {
            (item["original_language"] as? String)?.lowercased() == languageCode.lowercased()
        }
        let valid = results.filter { (AddonJSON.int($0["id"]) ?? 0) > 0 }
        let sorted = valid.sorted { a, b in
            if local(a) != local(b) { return local(a) }
            if votes(a) != votes(b) { return votes(a) > votes(b) }
            return average(a) > average(b)
        }
        let strong = sorted.filter { local($0) || votes($0) >= 20 || average($0) >= 6.0 }
        let chosen = (strong.isEmpty ? sorted : strong).prefix(12)
        return chosen.compactMap { item in
            let mediaType = (item["media_type"] as? String)?.lowercased()
            let isSeries = mediaType == "tv" ? true : (mediaType == "movie" ? false : series)
            return preview(from: item, series: isSeries)
        }
    }

    /// A recommendation or collection part as a card ("tmdb:<id>"; the
    /// details screen looks up its IMDb id before asking the addons).
    private static func preview(from item: [String: Any], series: Bool) -> MetaPreview? {
        guard let id = AddonJSON.int(item["id"]), id > 0,
              let name = nonBlank(item["title"]) ?? nonBlank(item["name"])
                ?? nonBlank(item["original_title"]) ?? nonBlank(item["original_name"])
        else { return nil }
        let year = series ? yearPart(item["first_air_date"]) : yearPart(item["release_date"])
        return MetaPreview(id: "tmdb:\(id)", type: series ? "series" : "movie", name: name,
                           poster: image(item["poster_path"], size: "w342"),
                           background: image(item["backdrop_path"], size: "w780"),
                           logo: nil, description: nonBlank(item["overview"]),
                           releaseInfo: year, imdbRating: nil, genres: [])
    }

    private static func company(_ item: [String: Any]) -> TMDBCompany? {
        guard let name = nonBlank(item["name"]) else { return nil }
        return TMDBCompany(id: AddonJSON.string(item["id"]) ?? name, name: name,
                           logo: image(item["logo_path"], size: "w300"))
    }

    private static func personId(_ item: [String: Any], _ name: String) -> String {
        AddonJSON.string(item["id"]) ?? name.lowercased()
    }

    private static func unique(_ people: [TMDBPerson]) -> [TMDBPerson] {
        var seen = Set<String>()
        return people.filter { seen.insert($0.id).inserted }
    }

    /// rankTmdbTrailers: YouTube only; Trailer, Teaser, Clip, Featurette,
    /// others; official first; newest first.
    private static func rankTrailers(_ videos: [[String: Any]]) -> [TMDBTrailer] {
        func priority(_ type: String?) -> Int {
            switch type?.lowercased() {
            case "trailer": return 0
            case "teaser": return 1
            case "clip": return 2
            case "featurette": return 3
            default: return 4
            }
        }
        let youTube = videos.filter {
            ($0["site"] as? String)?.lowercased() == "youtube" && nonBlank($0["key"]) != nil
        }
        let ranked = youTube.sorted { a, b in
            let pa = priority(a["type"] as? String), pb = priority(b["type"] as? String)
            if pa != pb { return pa < pb }
            let oa = a["official"] as? Bool ?? false, ob = b["official"] as? Bool ?? false
            if oa != ob { return oa }
            return (a["published_at"] as? String ?? "") > (b["published_at"] as? String ?? "")
        }
        var seen = Set<String>()
        var trailers: [TMDBTrailer] = []
        for video in ranked {
            guard let key = nonBlank(video["key"]), isYouTubeId(key), seen.insert(key).inserted else { continue }
            trailers.append(TMDBTrailer(id: key, name: nonBlank(video["name"]), type: nonBlank(video["type"])))
        }
        return trailers
    }

    private static func isYouTubeId(_ key: String) -> Bool {
        guard let youTubeId else { return false }
        let range = NSRange(key.startIndex..<key.endIndex, in: key)
        return youTubeId.firstMatch(in: key, range: range) != nil
    }

    /// selectBestLocalizedImagePath: exact language + region, then the
    /// language with no region, then the language from any region, then
    /// English, then textless; TMDB's order breaks ties.
    private static func bestImagePath(_ images: [[String: Any]], language: String) -> String? {
        let parts = language.split(separator: "-").map(String.init)
        let code = parts.first ?? "en"
        let explicitRegion = parts.count > 1 && parts[1].count == 2 ? parts[1].uppercased() : nil
        let region = explicitRegion ?? defaultRegion[code]
        var bestPath: String?
        var bestScore = -1
        for image in images {
            guard let path = nonBlank(image["file_path"]) else { continue }
            let imageLanguage = image["iso_639_1"] as? String
            let imageRegion = (image["iso_3166_1"] as? String)?.uppercased()
            var score = 0
            if imageLanguage == code && region != nil && imageRegion == region { score += 16 }
            if imageLanguage == code && imageRegion == nil { score += 8 }
            if imageLanguage == code { score += 4 }
            if imageLanguage == "en" { score += 2 }
            if imageLanguage == nil { score += 1 }
            if score > bestScore {
                bestScore = score
                bestPath = path
            }
        }
        return bestPath
    }

    /// preferredRegions: the language's region, then US, then GB.
    private static func preferredRegions(_ language: String) -> [String] {
        let parts = language.split(separator: "-").map(String.init)
        let code = (parts.first ?? "en").lowercased()
        let own = parts.count > 1 && parts[1].count == 2 ? parts[1].uppercased() : defaultRegion[code]
        var regions: [String] = []
        for region in [own, "US", "GB"].compactMap({ $0 }) where !regions.contains(region) {
            regions.append(region)
        }
        return regions
    }

    /// selectMovieAgeRating.
    private static func movieAgeRating(_ countries: [[String: Any]], language: String) -> String? {
        func certifications(_ country: [String: Any]) -> [String] {
            (country["release_dates"] as? [[String: Any]] ?? []).compactMap { nonBlank($0["certification"]) }
        }
        for region in preferredRegions(language) {
            if let country = countries.first(where: { ($0["iso_3166_1"] as? String)?.uppercased() == region }),
               let rating = certifications(country).first {
                return rating
            }
        }
        return countries.lazy.compactMap { certifications($0).first }.first
    }

    /// selectTvAgeRating.
    private static func tvAgeRating(_ ratings: [[String: Any]], language: String) -> String? {
        for region in preferredRegions(language) {
            if let item = ratings.first(where: { ($0["iso_3166_1"] as? String)?.uppercased() == region }),
               let rating = nonBlank(item["rating"]) {
                return rating
            }
        }
        return ratings.lazy.compactMap { nonBlank($0["rating"]) }.first
    }

    /// buildShowYearRange: "2008-2013" when ended, "2019-" while running.
    private static func showYearRange(start: String, end: String?, status: String?) -> String {
        let ended = status != nil && status != "Returning Series" && status != "In Production"
        if ended, let end, end != start { return "\(start)-\(end)" }
        return ended ? start : "\(start)-"
    }

    private static func yearPart(_ value: Any?) -> String? {
        guard let text = nonBlank(value), text.count >= 4 else { return nil }
        let year = String(text.prefix(4))
        return year.allSatisfy(\.isNumber) ? year : nil
    }

    private static func nonBlank(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func image(_ path: Any?, size: String) -> URL? {
        guard let path = nonBlank(path) else { return nil }
        return URL(string: "https://image.tmdb.org/t/p/\(size)\(path)")
    }
}

/// IMDb -> TMDB (TmdbService.imdbToTmdb): GET /find/{imdbId}
/// ?external_source=imdb_id, movie_results[0] or tv_results[0]. Needs the
/// TMDB key from Settings > TMDB (v3 key or v4 token). Cached for 30 days.
enum TMDB {
    static func find(imdbId: String, key: String, series: Bool) async -> String? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, imdbId.hasPrefix("tt") else { return nil }
        let query = [URLQueryItem(name: "external_source", value: "imdb_id")]
        guard let data = await TMDBCache.shared.data(path: "find/\(imdbId)", query: query, key: trimmed,
                                                     ttl: 30 * 24 * 60 * 60),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        let order = series ? ["tv_results", "movie_results"] : ["movie_results", "tv_results"]
        for field in order {
            if let item = (json[field] as? [[String: Any]])?.first, let id = AddonJSON.string(item["id"]) { return id }
        }
        return nil
    }
}

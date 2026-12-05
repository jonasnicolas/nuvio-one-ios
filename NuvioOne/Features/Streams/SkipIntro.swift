import Foundation

/// One skippable segment, in seconds (data/repository/SkipIntroRepository.kt
/// SkipInterval). `type` is the provider's name for it: AniSkip says op, ed,
/// recap, mixed-op, mixed-ed; IntroDB says intro, recap, outro,
/// movie-credits, post-credits.
struct SkipInterval: Equatable, Hashable {
    let startTime: Double
    let endTime: Double
    let type: String
    let provider: String

    /// segmentCategory: opening, ending or recap (nil for other types).
    var category: String? { SkipIntroRules.category(of: type) }

    /// Remembers an auto-skipped interval (PlayerRuntimeControllerMetadata.kt autoSkipKey).
    var key: String { "\(provider):\(type):\(startTime):\(endTime)" }

    /// The button's text (SkipIntroButton.kt getSkipLabel; skip_intro,
    /// skip_ending, skip_movie_credits, skip_recap, skip_generic).
    var buttonLabel: String {
        switch type.trimmingCharacters(in: .whitespaces).lowercased() {
        case "op", "opening", "mixed-op", "intro": return "Skip Intro"
        case "ed", "ending", "mixed-ed", "outro", "credits": return "Skip Ending"
        case "movie-credits": return "Skip Credits"
        case "recap": return "Skip Recap"
        default: return "Skip"
        }
    }
}

/// The segments "Automatic Skipping" can skip without a tap
/// (data/local/PlayerSettingsDataStore.kt AutoSkipSegmentType).
enum AutoSkipSegment: String, CaseIterable, Identifiable {
    case intro
    case recap
    case outro
    case movieCredits = "movie-credits"

    var id: String { rawValue }

    /// fromSkipIntervalType.
    init?(intervalType: String) {
        switch intervalType.trimmingCharacters(in: .whitespaces).lowercased() {
        case "op", "opening", "mixed-op", "intro": self = .intro
        case "recap": self = .recap
        case "ed", "ending", "mixed-ed", "outro", "credits": self = .outro
        case "movie-credits": self = .movieCredits
        default: return nil
        }
    }
}

/// Port of ui/screens/player/SkipIntroVisibilityRules.kt and the merge in
/// SkipIntroRepository.kt.
enum SkipIntroRules {
    /// SKIP_INTRO_AUTO_HIDE_TIMEOUT_MS: the button hides after 10 s unless
    /// the controls are up.
    static let autoHideSeconds: UInt64 = 10

    static func category(of type: String) -> String? {
        switch type.lowercased() {
        case "intro", "op", "mixed-op": return "opening"
        case "outro", "ed", "mixed-ed", "credits", "ending": return "ending"
        case "recap": return "recap"
        default: return nil
        }
    }

    /// findActiveSkipInterval: the interval playback is inside, never a
    /// post-credits scene.
    static func active(in intervals: [SkipInterval], positionMs: Int64) -> SkipInterval? {
        let seconds = Double(positionMs) / 1000
        return intervals.first { interval in
            interval.type != "post-credits" && seconds >= interval.startTime && seconds < interval.endTime
        }
    }

    /// mergeByPriority: each category (opening / ending / recap) comes from
    /// the first provider, in priority order, that has it.
    static func mergeByPriority(_ providerResults: [[SkipInterval]]) -> [SkipInterval] {
        var chosen: [SkipInterval] = []
        var seen = Set<String>()
        for result in providerResults {
            for interval in result {
                guard let category = interval.category, !seen.contains(category) else { continue }
                seen.insert(category)
                chosen.append(interval)
            }
        }
        return chosen
    }
}

/// What the player knows about the playing title. Ids follow the addon
/// conventions: tt123:1:5 (Cinemeta), kitsu:7442:5 (Anime Kitsu),
/// mal:16498:5, tmdb:1429:1:5.
struct SkipLookup: Hashable {
    let contentType: String
    let contentId: String
    let videoId: String
    let season: Int?
    let episode: Int?

    var isMovie: Bool { contentType.lowercased() == "movie" }
}

/// A source of skip segments. The repository asks every enabled provider and
/// merges them in priority order (IntroDB first, then AniSkip), as
/// SkipIntroRepository.kt does.
protocol SkipSegmentProvider: Sendable {
    var name: String { get }
    var isEnabled: Bool { get }
    func intervals(for lookup: SkipLookup) async -> [SkipInterval]
}

/// IntroDB (data/remote/api/SkipIntroApi.kt IntroDbApi: GET
/// {base}/segments?imdb_id=&season=&episode=&is_movie=). The source reads its
/// base URL from INTRODB_API_URL in local.properties and turns IntroDB off
/// when it is empty (introDbConfigured). The address is not public, so this
/// stays off: no network calls until `baseURL` is filled in and `intervals`
/// is written (parse with `parse(_:movie:)`).
struct IntroDBProvider: SkipSegmentProvider {
    static let baseURL: URL? = nil

    var name: String { "introdb" }
    var isEnabled: Bool { Self.baseURL != nil }

    func intervals(for lookup: SkipLookup) async -> [SkipInterval] {
        []
    }

    /// IntroDbSegmentsResponse.toSkipIntervals: intro / recap / outro for
    /// episodes; movie-credits (trimmed so it never covers the post-credits
    /// scene) and post-credits for movies.
    static func parse(_ json: [String: Any], movie: Bool) -> [SkipInterval] {
        if !movie {
            return [segment(json["intro"], "intro"), segment(json["recap"], "recap"),
                    segment(json["outro"], "outro")].compactMap { $0 }
        }
        var credits = segment(json["outro"], "movie-credits")
        let scene = segment(json["post_credits"], "post-credits")
        if let current = credits, let scene,
           scene.startTime < current.endTime, scene.endTime > current.startTime {
            credits = scene.startTime > current.startTime
                ? SkipInterval(startTime: current.startTime, endTime: scene.startTime,
                               type: current.type, provider: current.provider)
                : nil
        }
        return [credits, scene].compactMap { $0 }
    }

    private static func segment(_ value: Any?, _ type: String) -> SkipInterval? {
        guard let object = value as? [String: Any] else { return nil }
        let start = (object["start_sec"] as? Double) ?? (object["start_ms"] as? Double).map { $0 / 1000 }
        let end = (object["end_sec"] as? Double) ?? (object["end_ms"] as? Double).map { $0 / 1000 }
        guard let start, let end, start.isFinite, end.isFinite, start >= 0, end > start else { return nil }
        return SkipInterval(startTime: start, endTime: end, type: type, provider: "introdb")
    }
}

/// AniSkip (api.aniskip.com/v2, data/remote/api/SkipIntroApi.kt AniSkipApi):
/// GET skip-times/{malId}/{episode}?types[]=op&types[]=ed&types[]=recap&
/// types[]=mixed-op&types[]=mixed-ed&episodeLength=0. Anime only: it needs a
/// MyAnimeList id, which `AnimeIdMapper` finds.
struct AniSkipProvider: SkipSegmentProvider {
    var name: String { "aniskip" }
    var isEnabled: Bool { true }

    func intervals(for lookup: SkipLookup) async -> [SkipInterval] {
        // The source asks AniSkip for episodes only; movies go to IntroDB.
        guard !lookup.isMovie, let target = await AnimeIdMapper.shared.malEpisode(for: lookup) else { return [] }
        return await Self.fetch(malId: target.malId, episode: target.episode)
    }

    /// fetchFromAniSkip.
    static func fetch(malId: Int, episode: Int) async -> [SkipInterval] {
        var components = URLComponents(string: "https://api.aniskip.com/v2/skip-times/\(malId)/\(episode)")
        var items = ["op", "ed", "recap", "mixed-op", "mixed-ed"].map { URLQueryItem(name: "types[]", value: $0) }
        items.append(URLQueryItem(name: "episodeLength", value: "0"))
        components?.queryItems = items
        guard let url = components?.url,
              let json = await AddonClient.fetchJSON(url) as? [String: Any],
              (json["found"] as? Bool) == true,
              let results = json["results"] as? [[String: Any]]
        else { return [] }
        return results.compactMap { result -> SkipInterval? in
            guard let interval = result["interval"] as? [String: Any],
                  let start = Self.number(interval["startTime"]),
                  let end = Self.number(interval["endTime"]),
                  let type = result["skipType"] as? String,
                  start.isFinite, end.isFinite, end > start
            else { return nil }
            return SkipInterval(startTime: start, endTime: end, type: type, provider: "aniskip")
        }
    }

    private static func number(_ value: Any?) -> Double? {
        if let double = value as? Double { return double }
        if let number = value as? NSNumber { return number.doubleValue }
        return nil
    }
}

/// Finds the MyAnimeList id (and the anime's own episode number) for a
/// playing episode. The source resolves ids through Simkl (SimklIdResolver.kt,
/// which needs a Simkl client id from local.properties); this port uses the
/// public ARM mapping API (arm.haglund.dev, built from the anime-lists /
/// Fribb mapping data), which needs no key:
/// - mal:{id}:{ep}: used as is.
/// - kitsu:{id}:{ep}: Kitsu entries are one anime season each, so the Kitsu
///   episode is the MAL episode.
/// - IMDb / TMDB ids (TVDB-style seasons): only season 1, mapped to the
///   oldest MAL entry for that id. Later seasons need Simkl's per-episode
///   TVDB mapping (getEpisodeMapping), which ARM does not have, so they get
///   no segments rather than wrong ones.
/// A title ARM doesn't know is not anime, so nothing is fetched for it.
actor AnimeIdMapper {
    static let shared = AnimeIdMapper()

    struct Target: Hashable {
        let malId: Int
        let episode: Int
    }

    private var cache: [String: [Int]] = [:]

    func malEpisode(for lookup: SkipLookup) async -> Target? {
        let effectiveId = lookup.videoId.isEmpty ? lookup.contentId : lookup.videoId
        let parts = effectiveId.split(separator: ":").map(String.init)
        let prefix = parts.first?.lowercased() ?? ""

        if prefix == "mal" || prefix == "kitsu" {
            guard parts.count >= 2,
                  let episode = (parts.count >= 3 ? Int(parts[2]) : nil) ?? lookup.episode,
                  episode > 0
            else { return nil }
            if prefix == "mal" {
                guard let malId = Int(parts[1]) else { return nil }
                return Target(malId: malId, episode: episode)
            }
            guard let malId = await malIds(source: "kitsu", id: parts[1]).min() else { return nil }
            return Target(malId: malId, episode: episode)
        }

        guard let episode = lookup.episode, episode > 0, (lookup.season ?? 1) == 1 else { return nil }
        if let imdb = Self.imdbId(effectiveId) ?? Self.imdbId(lookup.contentId) {
            guard let malId = await malIds(source: "imdb", id: imdb).min() else { return nil }
            return Target(malId: malId, episode: episode)
        }
        if prefix == "tmdb", parts.count >= 2, Int(parts[1]) != nil {
            guard let malId = await malIds(source: "themoviedb", id: parts[1]).min() else { return nil }
            return Target(malId: malId, episode: episode)
        }
        return nil
    }

    private static func imdbId(_ id: String) -> String? {
        let first = id.split(separator: ":").first.map(String.init) ?? ""
        guard first.hasPrefix("tt"), first.count > 2, first.dropFirst(2).allSatisfy(\.isNumber) else { return nil }
        return first
    }

    /// GET https://arm.haglund.dev/api/v2/ids?source={source}&id={id}: one
    /// object (or null) for kitsu, a list for imdb / themoviedb. Unknown
    /// titles are remembered as empty; failed requests are not.
    private func malIds(source: String, id: String) async -> [Int] {
        let cacheKey = "\(source):\(id)"
        if let cached = cache[cacheKey] { return cached }
        var components = URLComponents(string: "https://arm.haglund.dev/api/v2/ids")
        components?.queryItems = [URLQueryItem(name: "source", value: source), URLQueryItem(name: "id", value: id)]
        guard let url = components?.url, let data = await AddonClient.fetchData(url),
              let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        else { return [] }
        var entries: [[String: Any]] = []
        if let list = json as? [[String: Any]] {
            entries = list
        } else if let object = json as? [String: Any] {
            entries = [object]
        }
        let ids = entries.compactMap { entry -> Int? in
            if let number = entry["myanimelist"] as? NSNumber { return number.intValue }
            if let text = entry["myanimelist"] as? String { return Int(text) }
            return nil
        }
        cache[cacheKey] = ids
        return ids
    }
}

/// SkipIntroRepository.kt: asks the enabled providers in priority order
/// (IntroDB, then AniSkip; the source's third provider, Anime-Skip, needs a
/// user client id and is not ported) and caches the merged result per
/// episode.
actor SkipIntroService {
    static let shared = SkipIntroService()

    private let providers: [any SkipSegmentProvider] = [IntroDBProvider(), AniSkipProvider()]
    private var cache: [SkipLookup: [SkipInterval]] = [:]

    func intervals(for lookup: SkipLookup) async -> [SkipInterval] {
        if let cached = cache[lookup] { return cached }
        var results: [[SkipInterval]] = []
        for provider in providers where provider.isEnabled {
            results.append(await provider.intervals(for: lookup))
        }
        let merged = SkipIntroRules.mergeByPriority(results)
        cache[lookup] = merged
        return merged
    }
}

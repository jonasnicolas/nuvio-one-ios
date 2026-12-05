import Foundation

/// A replay, condensed game, recap or highlight for a finished game
/// (SportsHighlights.kt SportsVideo).
struct SportsVideo: Codable, Hashable, Identifiable {
    enum Kind: Int, Codable, Comparable {
        case condensed, recap, highlights, play

        var label: String {
            switch self {
            case .condensed: return "Condensed game"
            case .recap: return "Recap"
            case .highlights: return "Highlights"
            case .play: return "Play"
            }
        }

        static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let id: String
    let title: String
    let kind: Kind
    let source: String
    let seconds: Int?
    let url: String

    static let nhlScheme = "nhlvideo:"

    /// The YouTube video id, when this is a YouTube link.
    var youtubeId: String? {
        let pattern = "(?:youtube\\.com/(?:watch\\?(?:.*&)?v=|embed/|shorts/)|youtu\\.be/)([A-Za-z0-9_-]{11})"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)),
              let range = Range(match.range(at: 1), in: url) else { return nil }
        return String(url[range])
    }

    var thumbnail: URL? {
        youtubeId.flatMap { URL(string: "https://i.ytimg.com/vi/\($0)/hqdefault.jpg") }
    }

    /// "ESPN · Recap · 1:32" (SportsHighlights.detail).
    var detail: String {
        var parts: [String] = []
        if !source.isEmpty { parts.append(source) }
        parts.append(kind.label)
        if let seconds { parts.append(String(format: "%d:%02d", seconds / 60, seconds % 60)) }
        return parts.joined(separator: " · ")
    }
}

/// A finished game's official videos and YouTube highlights
/// (SportsHighlights.kt): ESPN's from the game summary, NHL and MLB from
/// their public APIs, YouTube from the app's own InnerTube search (the
/// engine OneTube uses, so no key). Kept in a small JSON file per game for
/// 6 hours so opening the game again doesn't search again.
enum SportsHighlights {
    private static let ttl: TimeInterval = 6 * 60 * 60
    private static let maxCacheFiles = 200
    private static let nhlLeague = "hockey/nhl"
    private static let mlbLeague = "baseball/mlb"
    private static let nhlAccount = "6415718365001"
    private static let nhlPlayer = "D3UCGynRWU"
    private static let nhlDefaultPolicyKey =
        "BCpkADawqM3l37Vq8trLJ95vVwxubXYZXYglAopEZXQTHTWX3YdalyF9xmkuknxjBgiMYwt8VZ_OZ1jAjYxz_yzuNh_cjC3uOaMspVTD-hZfNUHtNnBnhVD0Gmsih8TBF8QlQFXiCQM3W_u4ydJ1qK2Rx8ZutCUg3PHb7Q"
    private static let sameGame: TimeInterval = 5 * 60 * 60
    private static let sourceOrder = ["NHL", "MLB", "ESPN", "YouTube"]

    /// The cached list for this game while it's still fresh.
    static func cached(_ event: SportsEvent) -> [SportsVideo]? {
        guard let data = try? Data(contentsOf: cacheFile(event)),
              let saved = try? JSONDecoder().decode(CacheFile.self, from: data),
              Date().timeIntervalSince(saved.savedAt) < ttl else { return nil }
        return saved.videos
    }

    /// Everything for a finished game: `espn` from its summary, then NHL,
    /// MLB and YouTube asked at the same time (a slow search must not hold
    /// the official list back). Condensed games first, then recaps,
    /// highlights and single plays (a dozen at most).
    static func load(_ event: SportsEvent, espn: [SportsVideo]) async -> [SportsVideo] {
        if let cached = cached(event) { return cached }
        async let nhl = fromNhl(event)
        async let mlb = fromMlb(event)
        async let youtube = fromYouTube(event)
        let videos = espn + (await nhl) + (await mlb) + (await youtube)

        var seen = Set<String>()
        let cleaned = videos
            .filter { !$0.url.isEmpty && seen.insert($0.url).inserted }
            .sorted { lhs, rhs in
                if lhs.kind != rhs.kind { return lhs.kind < rhs.kind }
                return sourceRank(lhs.source) < sourceRank(rhs.source)
            }
        let result = Array(cleaned.filter { $0.kind != .play }.prefix(30))
            + Array(cleaned.filter { $0.kind == .play }.prefix(12))
        if !result.isEmpty { writeCache(event, videos: result) }
        return result
    }

    /// The URL to play a picked video; NHL links are resolved now.
    static func playableURL(_ video: SportsVideo) async -> URL? {
        guard video.url.hasPrefix(SportsVideo.nhlScheme) else { return URL(string: video.url) }
        let id = String(video.url.dropFirst(SportsVideo.nhlScheme.count))
        return await brightcove(id).flatMap { URL(string: $0) }
    }

    // MARK: - ESPN

    static func fromEspn(_ root: [String: Any]) -> [SportsVideo] {
        SportsExtras.objs(root, "videos").compactMap { (video: [String: Any]) -> SportsVideo? in
            guard let title = SportsExtras.s(video, "headline")?.trimmingCharacters(in: .whitespaces), !title.isEmpty else {
                return nil
            }
            let links = SportsExtras.obj(SportsExtras.obj(video, "links"), "source")
            let candidates = [SportsExtras.s(SportsExtras.obj(links, "HLS"), "href"),
                              SportsExtras.s(SportsExtras.obj(links, "HD"), "href"),
                              SportsExtras.s(links, "href")]
            guard let url = candidates.compactMap({ $0 }).first(where: { $0.hasPrefix("https://") }) else { return nil }
            let coverage = SportsExtras.s(SportsExtras.obj(video, "tracking"), "coverageType") ?? ""
            let lower = title.lowercased()
            let kind: SportsVideo.Kind
            if lower.contains("condensed") {
                kind = .condensed
            } else if lower.contains("recap") {
                kind = .recap
            } else if coverage.lowercased().contains("game highlight") || lower.contains("game highlights") {
                kind = .highlights
            } else {
                kind = .play
            }
            let duration = AddonJSON.int(video["duration"]) ?? 0
            return SportsVideo(id: "espn:" + (SportsExtras.s(video, "id") ?? url), title: title, kind: kind,
                               source: "ESPN", seconds: duration > 0 ? duration : nil, url: url)
        }
    }

    // MARK: - NHL

    private static func fromNhl(_ event: SportsEvent) async -> [SportsVideo] {
        guard event.league.id == nhlLeague, let game = await findNhlGame(event) else { return [] }
        let title = gameTitle(event)
        var out: [SportsVideo] = []
        func add(_ path: String?, _ kind: SportsVideo.Kind, _ name: String) {
            guard let path, let id = firstLongNumber(path) ?? (allDigits(path) ? path : nil) else { return }
            out.append(SportsVideo(id: "nhl:\(id)", title: name, kind: kind, source: "NHL", seconds: nil,
                                   url: SportsVideo.nhlScheme + id))
        }
        add(SportsExtras.s(game, "condensedGame"), .condensed, "\(title) · Condensed game")
        add(SportsExtras.s(game, "threeMinRecap"), .recap, "\(title) · Recap")
        for goal in SportsExtras.objs(game, "goals") {
            guard let clip = (goal["highlightClip"] as? NSNumber)?.int64Value, clip > 0 else { continue }
            let who = SportsExtras.s(SportsExtras.obj(goal, "name"), "default") ?? ""
            let team = SportsExtras.s(goal, "teamAbbrev").map { " (\($0))" } ?? ""
            var period = ""
            if let descriptor = SportsExtras.obj(goal, "periodDescriptor") {
                switch SportsExtras.s(descriptor, "periodType") {
                case "OT": period = "OT"
                case "SO": period = "Shootout"
                default: period = "P" + (SportsExtras.s(descriptor, "number") ?? "")
                }
            }
            let when = "\(period) \(SportsExtras.s(goal, "timeInPeriod") ?? "")".trimmingCharacters(in: .whitespaces)
            let name = ["Goal", who.isEmpty ? "" : who + team, when].filter { !$0.isEmpty }.joined(separator: " · ")
            out.append(SportsVideo(id: "nhl:\(clip)", title: name, kind: .play, source: "NHL", seconds: nil,
                                   url: SportsVideo.nhlScheme + String(clip)))
        }
        return out
    }

    private static func findNhlGame(_ event: SportsEvent) async -> [String: Any]? {
        for shift in [0.0, -1.0, 1.0] {
            let day = nyDay(event.start.addingTimeInterval(shift * 86_400))
            guard let root = await getJSON("https://api-web.nhle.com/v1/score/\(day)") else { continue }
            for game in SportsExtras.objs(root, "games") {
                if let start = parseISO(SportsExtras.s(game, "startTimeUTC")),
                   abs(start.timeIntervalSince(event.start)) > sameGame { continue }
                if sameNhlTeam(event.away, SportsExtras.obj(game, "awayTeam")),
                   sameNhlTeam(event.home, SportsExtras.obj(game, "homeTeam")) {
                    return game
                }
            }
        }
        return nil
    }

    private static func sameNhlTeam(_ side: SportsSide?, _ team: [String: Any]?) -> Bool {
        guard let team, let ours = side?.team else { return false }
        if let abbr = SportsExtras.s(team, "abbrev"), abbr.caseInsensitiveCompare(ours.abbreviation ?? "") == .orderedSame {
            return true
        }
        guard let name = SportsExtras.s(SportsExtras.obj(team, "name"), "default") else { return false }
        return namesMatch(ours, name)
    }

    /// Brightcove playback for an NHL clip: HLS first, else the largest
    /// MP4. The key NHL's own player uses can change; read the current one
    /// and try once more.
    private static func brightcove(_ id: String) async -> String? {
        func ask(_ key: String) async -> String? {
            guard let url = URL(string: "https://edge.api.brightcove.com/playback/v1/accounts/\(nhlAccount)/videos/\(id)") else {
                return nil
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            request.setValue("application/json;pk=\(key)", forHTTPHeaderField: "Accept")
            guard let result = try? await URLSession.shared.data(for: request),
                  (result.1 as? HTTPURLResponse)?.statusCode == 200,
                  let root = (try? JSONSerialization.jsonObject(with: result.0)) as? [String: Any] else { return nil }
            let sources = SportsExtras.objs(root, "sources").filter { source in
                (SportsExtras.s(source, "src") ?? "").hasPrefix("https://") && source["key_systems"] == nil
            }
            if let hls = sources.first(where: { (SportsExtras.s($0, "type") ?? "").lowercased().contains("mpegurl") }) {
                return SportsExtras.s(hls, "src")
            }
            let mp4 = sources
                .filter { (SportsExtras.s($0, "container") ?? "").caseInsensitiveCompare("MP4") == .orderedSame }
                .max { (AddonJSON.int($0["height"]) ?? 0) < (AddonJSON.int($1["height"]) ?? 0) }
            return mp4.flatMap { SportsExtras.s($0, "src") }
        }
        if let found = await ask(nhlDefaultPolicyKey) { return found }
        guard let js = await getText("https://players.brightcove.net/\(nhlAccount)/\(nhlPlayer)_default/index.min.js"),
              let range = js.range(of: "policyKey:\"[^\"]+\"", options: .regularExpression) else { return nil }
        let key = js[range].dropFirst("policyKey:\"".count).dropLast()
        return await ask(String(key))
    }

    // MARK: - MLB

    private static func fromMlb(_ event: SportsEvent) async -> [SportsVideo] {
        guard event.league.id == mlbLeague, let pk = await findMlbGame(event),
              let root = await getJSON("https://statsapi.mlb.com/api/v1/game/\(pk)/content") else { return [] }
        let items = SportsExtras.objs(SportsExtras.obj(SportsExtras.obj(root, "highlights"), "highlights"), "items")
        return items.compactMap { (item: [String: Any]) -> SportsVideo? in
            let title = (SportsExtras.s(item, "title") ?? SportsExtras.s(item, "headline") ?? "")
                .trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { return nil }
            let keywords = SportsExtras.objs(item, "keywordsAll").map { (SportsExtras.s($0, "value") ?? "").lowercased() }
            let kind: SportsVideo.Kind
            if keywords.contains(where: { $0.contains("condensed") }) || title.lowercased().hasPrefix("condensed game") {
                kind = .condensed
            } else if keywords.contains(where: { $0 == "game-recap" || $0 == "mlbcom_game_recap" }) {
                kind = .recap
            } else {
                kind = .play
            }
            guard let url = mlbPlayback(SportsExtras.objs(item, "playbacks")) else { return nil }
            return SportsVideo(id: "mlb:" + (SportsExtras.s(item, "id") ?? url), title: title, kind: kind,
                               source: "MLB", seconds: parseClock(SportsExtras.s(item, "duration")), url: url)
        }
    }

    private static func findMlbGame(_ event: SportsEvent) async -> String? {
        for shift in [0.0, -1.0, 1.0] {
            let day = nyDay(event.start.addingTimeInterval(shift * 86_400))
            guard let root = await getJSON("https://statsapi.mlb.com/api/v1/schedule?sportId=1&date=\(day)") else { continue }
            for date in SportsExtras.objs(root, "dates") {
                for game in SportsExtras.objs(date, "games") {
                    if let start = parseISO(SportsExtras.s(game, "gameDate")),
                       abs(start.timeIntervalSince(event.start)) > sameGame { continue }
                    let teams = SportsExtras.obj(game, "teams")
                    let away = SportsExtras.s(SportsExtras.obj(SportsExtras.obj(teams, "away"), "team"), "name") ?? ""
                    let home = SportsExtras.s(SportsExtras.obj(SportsExtras.obj(teams, "home"), "team"), "name") ?? ""
                    if let awayTeam = event.away?.team, let homeTeam = event.home?.team,
                       namesMatch(awayTeam, away), namesMatch(homeTeam, home),
                       let pk = SportsExtras.s(game, "gamePk") {
                        return pk
                    }
                }
            }
        }
        return nil
    }

    private static func mlbPlayback(_ playbacks: [[String: Any]]) -> String? {
        let urls: [(name: String, url: String)] = playbacks.compactMap { (entry: [String: Any]) -> (name: String, url: String)? in
            guard let url = SportsExtras.s(entry, "url"), url.hasPrefix("https://") else { return nil }
            return (name: SportsExtras.s(entry, "name") ?? "", url: url)
        }
        if let hls = urls.first(where: { $0.url.contains(".m3u8") }) { return hls.url }
        if let avc = urls.first(where: { $0.name.caseInsensitiveCompare("mp4Avc") == .orderedSame }) { return avc.url }
        return urls.first(where: { $0.url.contains(".mp4") })?.url
    }

    // MARK: - YouTube (OneTube's InnerTube search)

    private static func fromYouTube(_ event: SportsEvent) async -> [SportsVideo] {
        let query: String
        if let away = event.away?.team, let home = event.home?.team {
            query = "\(away.name) vs \(home.name) highlights"
        } else {
            query = "\(event.title) highlights"
        }
        guard let items = try? await InnerTubeClient.shared.search(query: query) else { return [] }
        let picked = items.filter { item in
            guard !item.isLive else { return false }
            let seconds = parseClock(item.durationText)
            if let seconds, !(90...1800).contains(seconds) { return false }
            return titleFits(event, item.title)
        }
        return picked.prefix(3).map { item in
            SportsVideo(id: "yt:\(item.id)", title: item.title, kind: .highlights, source: "YouTube",
                        seconds: parseClock(item.durationText), url: "https://www.youtube.com/watch?v=\(item.id)")
        }
    }

    /// Both teams (name or abbreviation) in the title; for other events,
    /// most of the event's words.
    private static func titleFits(_ event: SportsEvent, _ raw: String) -> Bool {
        let title = normalize(raw)
        guard !title.isEmpty else { return false }
        if let away = event.away?.team, let home = event.home?.team {
            func inTitle(_ team: SportsTeam) -> Bool {
                [team.name, team.abbreviation ?? ""].map { normalize($0) }.filter { $0.count >= 3 }.contains { title.contains($0) }
            }
            return inTitle(away) && inTitle(home)
        }
        let skip: Set<String> = ["the", "and", "vs", "final", "race", "fight", "night", "card"]
        let words = event.title.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 && !skip.contains($0) }
        guard !words.isEmpty else { return false }
        return words.filter { title.contains(normalize($0)) }.count * 10 >= words.count * 7
    }

    // MARK: - Cache

    private struct CacheFile: Codable {
        let savedAt: Date
        let videos: [SportsVideo]
    }

    private static var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent("sports-highlights", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func cacheFile(_ event: SportsEvent) -> URL {
        let safe = event.id.map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
        return cacheDirectory.appendingPathComponent(safe + ".json")
    }

    private static func writeCache(_ event: SportsEvent, videos: [SportsVideo]) {
        guard let data = try? JSONEncoder().encode(CacheFile(savedAt: Date(), videos: videos)) else { return }
        try? data.write(to: cacheFile(event), options: .atomic)
        // A game's list is a few KB; keep the folder bounded.
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.contentModificationDateKey]),
              files.count > maxCacheFiles else { return }
        func modified(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        let oldest = files.sorted { modified($0) < modified($1) }.prefix(files.count - maxCacheFiles)
        for file in oldest { try? manager.removeItem(at: file) }
    }

    // MARK: - Helpers

    private static func getText(_ address: String) async -> String? {
        guard let url = URL(string: address) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return String(data: result.0, encoding: .utf8)
    }

    private static func getJSON(_ address: String) async -> [String: Any]? {
        guard let text = await getText(address) else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    private static func sourceRank(_ source: String) -> Int {
        sourceOrder.firstIndex(of: source) ?? 99
    }

    /// "BUF at KC", else ESPN's name for the event.
    private static func gameTitle(_ event: SportsEvent) -> String {
        if let away = event.away?.team.abbreviation, let home = event.home?.team.abbreviation,
           !away.isEmpty, !home.isEmpty {
            return "\(away) at \(home)"
        }
        return event.title
    }

    /// yyyy-MM-dd in America/New_York (the leagues' own day).
    private static func nyDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "America/New_York")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func parseISO(_ value: String?) -> Date? {
        guard let value else { return nil }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value)
    }

    /// "1:32" or "00:01:32" -> seconds.
    private static func parseClock(_ raw: String?) -> Int? {
        guard let raw else { return nil }
        let parts = raw.split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard !parts.isEmpty else { return nil }
        let total = parts.reduce(0) { $0 * 60 + $1 }
        return total > 0 ? total : nil
    }

    private static func normalize(_ value: String) -> String {
        String(value.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private static func namesMatch(_ team: SportsTeam, _ name: String) -> Bool {
        let theirs = normalize(name)
        guard !theirs.isEmpty else { return false }
        return [team.name, team.displayName].map { normalize($0) }
            .contains { !$0.isEmpty && ($0 == theirs || $0.contains(theirs) || theirs.contains($0)) }
    }

    private static func firstLongNumber(_ value: String) -> String? {
        guard let range = value.range(of: "\\d{10,}", options: .regularExpression) else { return nil }
        return String(value[range])
    }

    private static func allDigits(_ value: String) -> Bool {
        !value.isEmpty && value.allSatisfy { $0.isNumber }
    }
}

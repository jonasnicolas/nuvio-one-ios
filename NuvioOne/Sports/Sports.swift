import Combine
import Foundation

// Sports, ported from the source's livetv/sports/ core (SportsFeeds.kt,
// SportsCatalog.kt, SportsModels.kt, SportsMatcher.kt, SportsRepository.kt).

struct SportsLeague: Hashable, Identifiable {
    let id: String          // ESPN path, e.g. "football/nfl"
    let sport: String       // "American football", "Basketball", ...
    let name: String
    let short: String
    let query: String       // extra ESPN query, e.g. "&groups=80"
    let words: [String]     // guide words (league names in programme titles)
    let homeFirst: Bool     // "Home v Away" (football, rugby, cricket)
}

enum SportsCatalog {
    /// Core ESPN leagues (SportsCatalog.leagues), US region order first:
    /// American football, basketball, baseball, hockey, football (soccer),
    /// then the rest.
    static let leagues: [SportsLeague] = [
        .init(id: "football/nfl", sport: "American football", name: "NFL", short: "NFL", query: "", words: ["nfl"], homeFirst: false),
        .init(id: "football/college-football", sport: "American football", name: "College Football", short: "NCAAF", query: "&groups=80", words: ["college football", "ncaaf"], homeFirst: false),
        .init(id: "basketball/nba", sport: "Basketball", name: "NBA", short: "NBA", query: "", words: ["nba"], homeFirst: false),
        .init(id: "basketball/wnba", sport: "Basketball", name: "WNBA", short: "WNBA", query: "", words: ["wnba"], homeFirst: false),
        .init(id: "basketball/mens-college-basketball", sport: "Basketball", name: "College Basketball", short: "NCAAM", query: "&groups=50", words: ["college basketball"], homeFirst: false),
        .init(id: "baseball/mlb", sport: "Baseball", name: "MLB", short: "MLB", query: "", words: ["mlb", "baseball"], homeFirst: false),
        .init(id: "hockey/nhl", sport: "Hockey", name: "NHL", short: "NHL", query: "", words: ["nhl", "hockey"], homeFirst: false),
        .init(id: "soccer/usa.1", sport: "Football", name: "MLS", short: "MLS", query: "", words: ["mls"], homeFirst: true),
        .init(id: "soccer/eng.1", sport: "Football", name: "Premier League", short: "EPL", query: "", words: ["premier league"], homeFirst: true),
        .init(id: "soccer/uefa.champions", sport: "Football", name: "Champions League", short: "UCL", query: "", words: ["champions league"], homeFirst: true),
        .init(id: "soccer/esp.1", sport: "Football", name: "LaLiga", short: "LaLiga", query: "", words: ["laliga", "la liga"], homeFirst: true),
        .init(id: "soccer/mex.1", sport: "Football", name: "Liga MX", short: "Liga MX", query: "", words: ["liga mx"], homeFirst: true),
        .init(id: "mma/ufc", sport: "Fighting", name: "UFC", short: "UFC", query: "", words: ["ufc"], homeFirst: false),
        .init(id: "racing/f1", sport: "Racing", name: "Formula 1", short: "F1", query: "", words: ["formula 1", "f1", "grand prix"], homeFirst: false),
        .init(id: "golf/pga", sport: "Golf", name: "PGA Tour", short: "PGA", query: "", words: ["pga"], homeFirst: false),
    ]

    /// norm: lowercase, accents removed, "&" -> "and", padded for whole words.
    static func norm(_ value: String) -> String {
        let folded = value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased().replacingOccurrences(of: "&", with: " and ")
        let cleaned = folded.map { $0.isLetter || $0.isNumber ? $0 : " " }
        return " " + String(cleaned).split(separator: " ").joined(separator: " ") + " "
    }
}

struct SportsTeam: Hashable {
    let id: String?
    let name: String        // shortDisplayName ?: name ?: displayName
    let displayName: String
    let abbreviation: String?
    let location: String?
    let logo: URL?
    let color: UInt32?
}

struct SportsSide: Hashable {
    let team: SportsTeam
    let score: String?
    let record: String?
    let winner: Bool
    let home: Bool
}

struct SportsEvent: Identifiable, Hashable {
    enum State: String { case pre, live, post, off }

    let id: String
    let league: SportsLeague
    let start: Date
    let state: State
    let status: String
    let title: String
    let away: SportsSide?
    let home: SportsSide?
    /// Broadcast names ranked national, home, away, other; apps last.
    let broadcasts: [String]
}

/// Scoreboard parsing (parseEvent, SportsFeeds.kt).
enum SportsFeed {
    static let espn = "https://site.api.espn.com/apis/site/v2/sports/"
    static let sharedCache = "https://raw.githubusercontent.com/zoga2o3-ops/nuvioone-sports-data/data/espn/"

    /// One league, one day (yyyyMMdd in America/New_York): ESPN first, the
    /// source's shared GitHub cache as a fallback.
    static func events(_ league: SportsLeague, day: String) async -> [SportsEvent]? {
        if let url = URL(string: "\(espn)\(league.id)/scoreboard?dates=\(day)&limit=1000\(league.query)"),
           let json = await get(url) as? [String: Any] {
            return parse(json, league: league)
        }
        let file = league.id.map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
        guard let url = URL(string: "\(sharedCache)\(file).json"),
              let cache = await get(url) as? [String: Any],
              let entry = (cache["days"] as? [String: Any])?[day] as? [String: Any] else { return nil }
        let raw: Any? = (entry["raw"] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } ?? entry["raw"]
        guard let json = raw as? [String: Any] else { return nil }
        return parse(json, league: league)
    }

    static func parse(_ json: [String: Any], league: SportsLeague) -> [SportsEvent] {
        (json["events"] as? [[String: Any]] ?? []).compactMap { (event: [String: Any]) -> SportsEvent? in
            guard let id = AddonJSON.string(event["id"]),
                  let dateString = event["date"] as? String,
                  let start = parseDate(dateString),
                  let competition = (event["competitions"] as? [[String: Any]])?.first else { return nil }
            let statusNode = (competition["status"] as? [String: Any]) ?? (event["status"] as? [String: Any]) ?? [:]
            let type = statusNode["type"] as? [String: Any] ?? [:]
            let typeName = (type["name"] as? String) ?? ""
            var state: SportsEvent.State
            switch type["state"] as? String {
            case "in": state = .live
            case "post": state = .post
            default: state = .pre
            }
            if typeName.range(of: "POSTPONED|CANCEL|SUSPENDED|FORFEIT|ABANDON", options: .regularExpression) != nil {
                state = .off
            }
            var status = (type["shortDetail"] as? String) ?? (type["detail"] as? String) ?? ""
            // "4:12 - 3rd" -> "3rd · 4:12" (CLOCK_FIRST).
            if let match = status.range(of: "^(\\d+:\\d{2}) - (.+)$", options: .regularExpression) {
                let parts = status[match].components(separatedBy: " - ")
                if parts.count == 2 { status = "\(parts[1]) · \(parts[0])" }
            }
            if state == .post && status.isEmpty { status = "Final" }
            if state == .off { status = (type["description"] as? String) ?? "Postponed" }

            let competitors = competition["competitors"] as? [[String: Any]] ?? []
            let sides = competitors.map { side(from: $0, state: state) }
            let broadcasts = rankedBroadcasts(competition)
            return SportsEvent(id: "espn:\(league.id):\(id)", league: league, start: start, state: state,
                               status: status, title: (event["shortName"] as? String) ?? (event["name"] as? String) ?? "",
                               away: sides.first { !$0.home }, home: sides.first { $0.home },
                               broadcasts: broadcasts)
        }
    }

    private static func side(from node: [String: Any], state: SportsEvent.State) -> SportsSide {
        let team = node["team"] as? [String: Any] ?? (node["athlete"] as? [String: Any]) ?? [:]
        var logo = AddonJSON.url(team["logo"])
        if logo == nil, let logos = team["logos"] as? [[String: Any]] {
            let pick = logos.first { (($0["rel"] as? [String]) ?? []).contains("default") && !(($0["rel"] as? [String]) ?? []).contains("dark") } ?? logos.first
            logo = AddonJSON.url(pick?["href"])
        }
        if logo == nil {
            logo = AddonJSON.url((team["headshot"] as? [String: Any])?["href"]) ?? AddonJSON.url((team["flag"] as? [String: Any])?["href"])
        }
        let display = (team["displayName"] as? String) ?? (team["name"] as? String) ?? "TBD"
        let info = SportsTeam(id: AddonJSON.string(team["id"]), name: (team["shortDisplayName"] as? String) ?? (team["name"] as? String) ?? display,
                              displayName: display, abbreviation: team["abbreviation"] as? String,
                              location: team["location"] as? String, logo: logo,
                              color: (team["color"] as? String).flatMap { UInt32($0, radix: 16) })
        var score: String?
        if state != .pre {
            score = AddonJSON.string(node["score"]) ?? ((node["score"] as? [String: Any])?["displayValue"] as? String)
        }
        let record = ((node["records"] as? [[String: Any]])?.first?["summary"] as? String)
        return SportsSide(team: info, score: score, record: record,
                          winner: node["winner"] as? Bool ?? false, home: (node["homeAway"] as? String) == "home")
    }

    /// broadcasts[].names (by market) + geoBroadcasts[].media.shortName
    /// (by market.type); order national 0, home 1, away 2, other 3; apps
    /// (" app", "+", ".com", "league pass") pushed to the end.
    private static func rankedBroadcasts(_ competition: [String: Any]) -> [String] {
        func rank(_ market: String?) -> Int {
            switch market?.lowercased() {
            case "national": return 0
            case "home": return 1
            case "away": return 2
            default: return 3
            }
        }
        var entries: [(String, Int)] = []
        for broadcast in competition["broadcasts"] as? [[String: Any]] ?? [] {
            for name in broadcast["names"] as? [String] ?? [] { entries.append((name, rank(broadcast["market"] as? String))) }
        }
        for geo in competition["geoBroadcasts"] as? [[String: Any]] ?? [] {
            if let name = (geo["media"] as? [String: Any])?["shortName"] as? String {
                entries.append((name, rank((geo["market"] as? [String: Any])?["type"] as? String)))
            }
        }
        func isApp(_ name: String) -> Bool {
            let lower = name.lowercased()
            return lower.hasSuffix(" app") || lower.hasSuffix("+") || lower.contains(".com") || lower.contains("league pass")
        }
        var seen = Set<String>()
        return entries
            .sorted { ($0.1 + (isApp($0.0) ? 10 : 0)) < ($1.1 + (isApp($1.0) ? 10 : 0)) }
            .map { $0.0 }
            .filter { seen.insert($0.lowercased()).inserted }
    }

    private static func parseDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: value) { return date }
        // ESPN often omits seconds: "2026-12-03T00:00Z".
        return formatter.date(from: value.replacingOccurrences(of: "Z", with: ":00Z"))
    }

    private static func get(_ url: URL) async -> Any? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: result.0)
    }

    /// yyyyMMdd in America/New_York, offset from today.
    static func dayKey(offset: Int) -> String {
        dayKey(for: Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date())
    }

    /// yyyyMMdd in America/New_York for a moment.
    static func dayKey(for date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", parts.year ?? 2026, parts.month ?? 1, parts.day ?? 1)
    }

    /// The day tab (offset from today, -7...7) holding a game starting at
    /// `date`, for opening a game from a reminder.
    static func dayOffset(for date: Date) -> Int? {
        let key = dayKey(for: date)
        return (-7...7).first { dayKey(offset: $0) == key }
    }
}

/// Finds the Live TV channels that carry a game (SportsMatcher.kt):
/// guide titles naming both teams (100) or one team + the league word (58),
/// channel names naming both teams (95), and the ESPN broadcast network
/// via the source's alias map (62 national with a programme on air, 52
/// others, 45 with no guide data). Top 8, best first; >= 80 is "sure".
enum SportsMatcher {
    struct Match: Identifiable, Hashable {
        let channel: LiveChannel
        let score: Int
        var id: String { channel.key }
        var sure: Bool { score >= 80 }
    }

    /// NETWORKS (subset of the source's alias map: US, UK, CA networks).
    static let networks: [String: [String]] = [
        "espn": ["espn"], "espn2": ["espn2", "espn 2"], "espnu": ["espnu", "espn u"], "espnews": ["espnews"],
        "abc": ["abc"], "cbs": ["cbs"], "nbc": ["nbc"], "fox": ["fox"], "fs1": ["fs1", "fox sports 1"],
        "fs2": ["fs2", "fox sports 2"], "tnt": ["tnt"], "tbs": ["tbs"], "trutv": ["trutv", "tru tv"],
        "nba tv": ["nba tv"], "nfl network": ["nfl network"], "nfl redzone": ["redzone", "red zone"],
        "mlb network": ["mlb network"], "nhl network": ["nhl network"], "golf channel": ["golf channel", "golf"],
        "cbs sports network": ["cbs sports network", "cbssn", "cbs sports"], "big ten network": ["big ten", "btn"],
        "sec network": ["sec network"], "acc network": ["acc network", "accn"], "usa net": ["usa network"],
        "usa network": ["usa network"], "peacock": ["peacock"], "prime video": ["prime video", "amazon prime"],
        "apple tv": ["apple tv", "mls season pass"], "univision": ["univision"], "tudn": ["tudn"],
        "telemundo": ["telemundo"], "dazn": ["dazn"], "sky sports": ["sky sports"], "tnt sports": ["tnt sports"],
        "tsn": ["tsn"], "sportsnet": ["sportsnet"], "nesn": ["nesn"], "yes": ["yes network"], "msg": ["msg"],
    ]
    static let nationalNetworks: Set<String> = ["espn", "espn2", "abc", "cbs", "nbc", "fox", "fs1", "tnt", "tbs", "nba tv",
                                                "nfl network", "mlb network", "nhl network", "trutv"]
    /// NETWORK_NOT: e.g. FOX must not match "news".
    static let networkNot: [String: [String]] = ["fox": ["news", "business", "weather"], "nbc": ["news"],
                                                 "cbs": ["news"], "abc": ["news"]]

    static func networkKey(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: "+", with: " plus ").trimmingCharacters(in: .whitespaces)
    }

    @MainActor
    static func match(_ event: SportsEvent, channels: [LiveChannel]) -> [Match] {
        guard !channels.isEmpty, let home = event.home?.team, let away = event.away?.team else { return [] }
        let epg = EPGStore.shared
        func names(_ team: SportsTeam) -> [String] {
            [team.name, team.displayName, team.location].compactMap { $0 }.filter { $0.count >= 3 }.map(SportsCatalog.norm)
        }
        let homeNames = names(home), awayNames = names(away)
        let leagueWords = event.league.words.map(SportsCatalog.norm)
        func has(_ text: String, _ options: [String]) -> Bool { options.contains { text.contains($0) } }

        var scores: [String: (LiveChannel, Int)] = [:]
        func offer(_ channel: LiveChannel, _ score: Int) {
            if (scores[channel.key]?.1 ?? 0) < score { scores[channel.key] = (channel, score) }
        }

        for channel in channels {
            let channelName = SportsCatalog.norm(channel.name)
            // 1. Guide: a programme overlapping kick-off.
            if let programs = epg.programs[channel.key] {
                for program in programs where program.start <= event.start.addingTimeInterval(30 * 60)
                    && program.stop > event.start {
                    let text = SportsCatalog.norm(program.title + " " + (program.subtitle ?? ""))
                    let both = has(text, homeNames) && has(text, awayNames)
                    if both { offer(channel, 100) }
                    else if (has(text, homeNames) || has(text, awayNames)) && has(text, leagueWords) { offer(channel, 58) }
                }
            }
            // 2. Channel name with both teams (event channels).
            if has(channelName, homeNames) && has(channelName, awayNames) { offer(channel, 95) }
            if let a = away.abbreviation, let h = home.abbreviation,
               channelName.contains(SportsCatalog.norm("\(a) at \(h)")) || channelName.contains(SportsCatalog.norm("\(a) v \(h)")) {
                offer(channel, 95)
            }
        }

        // 3. ESPN networks.
        for broadcast in event.broadcasts {
            let key = networkKey(broadcast)
            let aliases = (networks[key] ?? [key]).map(SportsCatalog.norm)
            let excluded = (networkNot[key] ?? []).map(SportsCatalog.norm)
            let national = nationalNetworks.contains(key)
            for channel in channels {
                let channelName = SportsCatalog.norm(channel.name)
                guard aliases.contains(where: { channelName.contains($0) }),
                      !excluded.contains(where: { channelName.contains($0) }) else { continue }
                let hasGuide = epg.programs[channel.key]?.isEmpty == false
                offer(channel, hasGuide ? (national ? 62 : 52) : 45)
            }
        }
        return scores.values.map { Match(channel: $0.0, score: $0.1) }
            .sorted { $0.score > $1.score }
            .prefix(8).map { $0 }
    }
}

/// Scoreboard state for the Sports page: one day at a time, every league
/// in parallel (4 at a time), refreshed every 30 s while a game is live
/// and the page is open.
@MainActor
final class SportsStore: ObservableObject {
    static let shared = SportsStore()

    @Published private(set) var events: [SportsEvent] = []
    @Published private(set) var isLoading = false
    @Published private(set) var failed = false
    @Published var dayOffset = 0
    private var cache: [String: [SportsEvent]] = [:]
    private var refreshTask: Task<Void, Never>?
    /// The newest scoreboard of the day shown, before Score Delay.
    private var raw: [SportsEvent] = []
    /// Score Delay (SportsScoreDelay.kt, applied in SportsRepository.events).
    private let scoreDelay = SportsScoreDelay()
    private var delayTask: Task<Void, Never>?

    /// The game with this id as shown (Score Delay applied), if loaded.
    func event(id: String) -> SportsEvent? { events.first { $0.id == id } }

    /// Publishes `list` through Score Delay, and lets reminders for
    /// followed teams catch up with the day's games.
    private func publish(_ list: [SportsEvent]) {
        raw = list
        reapplyScoreDelay()
        SportsReminders.shared.syncAuto(with: list)
    }

    /// Shows the delayed scoreboard again (a held-back change came due, or
    /// the setting changed), and waits for the next held-back change
    /// (watchDelayedScores, SportsRepository.kt).
    func reapplyScoreDelay() {
        let seconds = SportsSettings.shared.scoreDelaySeconds
        events = scoreDelay.apply(raw, delay: TimeInterval(seconds))
        delayTask?.cancel()
        guard let due = scoreDelay.nextChangeAt else { return }
        let wait = max(0, due.timeIntervalSinceNow) + 0.05
        delayTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.reapplyScoreDelay()
        }
    }

    func load(force: Bool = false) async {
        let day = SportsFeed.dayKey(offset: dayOffset)
        if !force, let cached = cache[day] { publish(cached); return }
        isLoading = true
        var collected: [SportsEvent] = []
        var anyAnswer = false
        let leagues = SportsCatalog.leagues
        var index = 0
        while index < leagues.count {
            let batch = Array(leagues[index..<min(index + 4, leagues.count)])
            await withTaskGroup(of: [SportsEvent]?.self) { group in
                for league in batch { group.addTask { await SportsFeed.events(league, day: day) } }
                for await result in group {
                    if let result { anyAnswer = true; collected += result }
                }
            }
            index += 4
        }
        guard day == SportsFeed.dayKey(offset: dayOffset) else { return }
        collected.sort { $0.start < $1.start }
        cache[day] = collected
        publish(collected)
        failed = !anyAnswer
        isLoading = false
    }

    /// The next day (offset from today, after `after`, up to a week ahead)
    /// when `league` has games, for the "No NFL games on … Next: …" hint.
    func nextGameDay(for league: SportsLeague, after: Int) async -> Int? {
        for offset in (after + 1)...(after + 7) {
            let day = SportsFeed.dayKey(offset: offset)
            if let cached = cache[day], cached.contains(where: { $0.league == league }) { return offset }
            if cache[day] != nil { continue }
            if let events = await SportsFeed.events(league, day: day), !events.isEmpty { return offset }
        }
        return nil
    }

    func startLiveRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard let self, !Task.isCancelled else { return }
                if self.events.contains(where: { $0.state == .live }) || self.dayOffset == 0 {
                    await self.load(force: true)
                }
            }
        }
    }

    func stopLiveRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
    }
}

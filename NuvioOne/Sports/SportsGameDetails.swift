import Foundation

// More about a game, for its page (SportsExtras.kt, SportsFeeds.kt
// parseSummary, SportsRepository.kt summaryFor / gameExtras): one ESPN
// summary request gives the scoring plays, team stats, leaders, form,
// earlier meetings, the table around the two teams, match info, win
// chances, line-ups and ESPN's videos. Every part is optional: ESPN gives
// different things for different sports and at different times, and a part
// it doesn't give simply isn't shown.

/// A goal, touchdown or basket worth listing on the game page (SportsFeeds.kt).
struct ScoringPlay: Hashable {
    let clock: String
    let teamAbbr: String?
    let text: String
    let awayScore: String?
    let homeScore: String?
}

/// One team stat, side by side ("TOTAL YARDS 214 · 331"); numbers for the bars.
struct StatLine: Hashable {
    let label: String
    let away: String
    let home: String
    let awayValue: Double?
    let homeValue: Double?
}

/// A game's leader: "PASSING · Patrick Mahomes · 22/31, 236 YDS, 1 TD".
struct Performer: Hashable {
    let category: String
    let name: String
    let line: String
    let teamId: String?
}

/// A team's last results, newest last ("W", "L", "D").
struct FormRow: Hashable {
    let teamId: String?
    let team: String
    let results: [String]
}

/// One earlier meeting: when, and how it went ("Everton 0–2 Arsenal").
struct Meeting: Hashable {
    let date: Date?
    let text: String
}

/// A line of the league table. `mine`: one of this game's teams.
struct ExtrasTableRow: Hashable {
    let pos: String
    let team: String
    let a: String
    let b: String
    let c: String
    let mine: Bool
}

/// A team's starting line-up (football).
struct Lineup: Hashable {
    let team: String
    let teamId: String?
    let formation: String?
    let players: [String]
}

/// GameExtras (SportsExtras.kt).
struct GameExtras {
    var stats: [StatLine] = []
    var performers: [Performer] = []
    var form: [FormRow] = []
    var meetings: [Meeting] = []
    var tableTitle: String?
    var tableHead: [String] = []
    var table: [ExtrasTableRow] = []
    var venue: String?
    var city: String?
    var tempF: Int?
    var conditions: String?
    var referee: String?
    var attendance: Int?
    /// Chances before (or during) the game, in percent: home, away, draw.
    var homeWin: Double?
    var awayWin: Double?
    var draw: Double?
    /// The home team's chance through the game (0–1), oldest first.
    var winHistory: [Double] = []
    var lineups: [Lineup] = []

    var hasMatchInfo: Bool { venue != nil || tempF != nil || referee != nil || attendance != nil }
    var hasOdds: Bool { homeWin != nil && awayWin != nil }
}

/// What one summary request gives (SportsRepository.kt GameSummary).
struct GameSummary {
    let at: Date
    let plays: [ScoringPlay]
    let extras: GameExtras
    /// ESPN's own videos, for finished games (SportsHighlights.fromEspn).
    let videos: [SportsVideo]
}

/// Loads and caches game summaries; holds live extras back with Score
/// Delay (SportsRepository.kt scoringPlays / gameExtras).
@MainActor
final class SportsGameDetails {
    static let shared = SportsGameDetails()

    private var cache: [String: (sig: String, summary: GameSummary)] = [:]
    /// Score Delay: a live game's extras by when they arrived, oldest first.
    private var delayedExtras: [String: [(at: Date, extras: GameExtras)]] = [:]

    /// ESPN's event id ("espn:football/nfl:401…" -> "401…").
    static func espnId(_ event: SportsEvent) -> String? {
        guard event.id.hasPrefix("espn:"), let last = event.id.split(separator: ":").last else { return nil }
        return String(last)
    }

    /// The game's summary: cached 25 s while it's live, 30 minutes
    /// otherwise, and asked again when the score or state changes. Only
    /// team games have one (SportsRepository.loadSummary).
    func summary(for event: SportsEvent) async -> GameSummary? {
        guard event.home != nil, event.away != nil, let id = Self.espnId(event) else { return nil }
        let sig = "\(event.away?.score ?? "")-\(event.home?.score ?? "")-\(event.state.rawValue)"
        let cached = cache[event.id]
        if let cached, cached.sig == sig,
           Date().timeIntervalSince(cached.summary.at) < (event.state == .live ? 25 : 30 * 60) {
            return cached.summary
        }
        guard let url = URL(string: "\(SportsFeed.espn)\(event.league.id)/summary?event=\(id)") else { return cached?.summary }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let root = (try? JSONSerialization.jsonObject(with: result.0)) as? [String: Any] else {
            return cached?.summary
        }
        let plays = event.state == .pre ? [] : SportsExtras.scoringPlays(root)
        let extras = SportsExtras.parse(root, event: event)
        let videos = event.state == .post ? SportsHighlights.fromEspn(root) : []
        let summary = GameSummary(at: Date(), plays: plays, extras: extras, videos: videos)
        cache[event.id] = (sig: sig, summary: summary)
        if cache.count > 40, let oldest = cache.min(by: { $0.value.summary.at < $1.value.summary.at })?.key {
            cache.removeValue(forKey: oldest)
        }
        return summary
    }

    /// The scoring plays; with Score Delay, a play past the score shown
    /// waits until that score shows.
    func scoringPlays(_ summary: GameSummary, event: SportsEvent) -> [ScoringPlay] {
        if event.state == .pre { return [] }
        let delay = SportsSettings.shared.scoreDelaySeconds
        return delay > 0 ? SportsScoreDelay.playsUpTo(summary.plays, event: event) : summary.plays
    }

    /// The extras; with Score Delay, a live game's stats and win chances as
    /// they were that long ago (none until then).
    func extras(_ summary: GameSummary, event: SportsEvent) -> GameExtras? {
        let delay = TimeInterval(SportsSettings.shared.scoreDelaySeconds)
        guard delay > 0, event.state == .live else { return summary.extras }
        var list = delayedExtras[event.id] ?? []
        if list.last?.at != summary.at { list.append((at: summary.at, extras: summary.extras)) }
        let cutoff = Date().addingTimeInterval(-delay)
        while list.count > 1 && list[1].at <= cutoff { list.removeFirst() }
        delayedExtras[event.id] = list
        if delayedExtras.count > 12, let other = delayedExtras.keys.first(where: { $0 != event.id }) {
            delayedExtras.removeValue(forKey: other)
        }
        guard let first = list.first, first.at <= cutoff else { return nil }
        return first.extras
    }
}

/// The summary parsers (SportsExtras.kt, SportsFeeds.parseSummary).
enum SportsExtras {
    // MARK: - JSON helpers (optString / optJSONArray)

    static func s(_ node: [String: Any]?, _ name: String) -> String? {
        guard let value = node?[name] else { return nil }
        if let text = value as? String {
            return text.trimmingCharacters(in: .whitespaces).isEmpty || text == "null" ? nil : text
        }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    static func obj(_ node: [String: Any]?, _ name: String) -> [String: Any]? {
        node?[name] as? [String: Any]
    }

    static func objs(_ node: [String: Any]?, _ name: String) -> [[String: Any]] {
        ((node?[name] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }
    }

    private static func bool(_ node: [String: Any]?, _ name: String) -> Bool {
        (node?[name] as? Bool) ?? false
    }

    /// "54.2%", "24:12", "4-11", "331" -> a number for the bars (the first one in "4-11").
    static func num(_ value: String?) -> Double? {
        guard var text = value?.trimmingCharacters(in: .whitespaces) else { return nil }
        if text.hasSuffix("%") { text.removeLast() }
        if text.range(of: "^\\d+:\\d{2}$", options: .regularExpression) != nil {
            let parts = text.split(separator: ":")
            if parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) {
                return minutes * 60 + seconds
            }
        }
        guard let match = text.range(of: "^-?\\d+(?:\\.\\d+)?", options: .regularExpression) else { return nil }
        return Double(text[match])
    }

    private static func periodLabel(_ period: Int) -> String {
        switch period {
        case 1: return "1st"
        case 2: return "2nd"
        case 3: return "3rd"
        default: return "\(period)th"
        }
    }

    // MARK: - Scoring plays (SportsFeeds.parseSummary)

    static func scoringPlays(_ root: [String: Any]) -> [ScoringPlay] {
        var out: [ScoringPlay] = []
        for play in objs(root, "scoringPlays") {
            let period = AddonJSON.int(obj(play, "period")?["number"]) ?? 0
            let clock = s(obj(play, "clock"), "displayValue")
            let type = s(obj(play, "scoringType"), "abbreviation") ?? s(obj(play, "type"), "abbreviation")
            out.append(ScoringPlay(
                clock: [period > 0 ? periodLabel(period) : nil, clock].compactMap { $0 }.joined(separator: " "),
                teamAbbr: obj(play, "team").flatMap { s($0, "abbreviation") ?? s($0, "displayName") },
                text: [type, s(play, "text")].compactMap { $0 }.joined(separator: " · "),
                awayScore: s(play, "awayScore"), homeScore: s(play, "homeScore")))
        }
        // Hockey, baseball, basketball: no scoring list, but every play, with scoring ones marked.
        if out.isEmpty {
            var abbrs: [String: String] = [:]
            let competition = objs(obj(root, "header"), "competitions").first
            for competitor in objs(competition, "competitors") {
                guard let team = obj(competitor, "team"), let id = s(team, "id"),
                      let abbr = s(team, "abbreviation") ?? s(team, "shortDisplayName") else { continue }
                abbrs[id] = abbr
            }
            for play in objs(root, "plays") where bool(play, "scoringPlay") {
                let period = obj(play, "period")
                var periodText = s(period, "displayValue")?
                    .replacingOccurrences(of: "\\s*(Period|Quarter|Half)$", with: "",
                                          options: [.regularExpression, .caseInsensitive])
                if periodText == nil, let number = AddonJSON.int(period?["number"]), number > 0 {
                    periodText = periodLabel(number)
                }
                let clock = s(obj(play, "clock"), "displayValue")
                let team = obj(play, "team").flatMap { node in
                    s(node, "abbreviation") ?? s(node, "id").flatMap { abbrs[$0] }
                }
                let shownClock: String? = (clock != "0:00" || periodText == nil) ? clock : nil
                out.append(ScoringPlay(
                    clock: [periodText, shownClock].compactMap { $0 }.joined(separator: " "),
                    teamAbbr: team,
                    text: s(play, "text") ?? s(obj(play, "type"), "text") ?? "Score",
                    awayScore: s(play, "awayScore"), homeScore: s(play, "homeScore")))
            }
        }
        if out.isEmpty {
            for play in objs(root, "keyEvents") {
                // Goals, and rugby's tries, conversions, penalty and drop goals.
                let kind = s(obj(play, "type"), "text") ?? ""
                let scored = kind.range(of: "\\b(goal|try|conversion|scored|touchdown)\\b",
                                        options: [.regularExpression, .caseInsensitive]) != nil
                let notScored = kind.range(of: "\\b(missed|no goal|disallowed|saved|attempt)\\b",
                                           options: [.regularExpression, .caseInsensitive]) != nil
                guard bool(play, "scoringPlay") || (scored && !notScored) else { continue }
                out.append(ScoringPlay(
                    clock: s(obj(play, "clock"), "displayValue") ?? "",
                    teamAbbr: obj(play, "team").flatMap { s($0, "abbreviation") ?? s($0, "displayName") },
                    text: s(play, "text") ?? s(obj(play, "type"), "text") ?? "Goal",
                    awayScore: nil, homeScore: nil))
            }
        }
        if out.isEmpty {
            // Some summaries (college sports) only list a game's moments under its header.
            let competition = objs(obj(root, "header"), "competitions").first
            for play in objs(competition, "details") where bool(play, "scoringPlay") {
                let who = objs(play, "athletesInvolved").first.flatMap { s($0, "displayName") ?? s($0, "shortName") }
                let text = [s(obj(play, "type"), "text"), who].compactMap { $0 }.joined(separator: " · ")
                out.append(ScoringPlay(
                    clock: s(obj(play, "clock"), "displayValue") ?? "",
                    teamAbbr: obj(play, "team").flatMap { s($0, "abbreviation") ?? s($0, "displayName") },
                    text: text.isEmpty ? "Score" : text,
                    awayScore: nil, homeScore: nil))
            }
        }
        return out
    }

    // MARK: - Extras (SportsExtras.parse)

    static func parse(_ root: [String: Any], event: SportsEvent) -> GameExtras {
        let homeId = event.home?.team.id
        let awayId = event.away?.team.id
        var names: [String: String] = [:]
        for side in [event.home, event.away].compactMap({ $0 }) {
            if let id = side.team.id { names[id] = side.team.name }
        }
        func nameOf(_ id: String?, _ fallback: String?) -> String {
            if let id, let name = names[id] { return name }
            return fallback ?? ""
        }
        var extras = GameExtras()
        extras.stats = stats(root, sport: event.league.sport, homeId: homeId)
        extras.performers = performers(root)
        extras.form = form(root, nameOf: nameOf)
        extras.meetings = meetings(root, nameOf: nameOf)
        extras.lineups = lineups(root, nameOf: nameOf)
        table(root, into: &extras, ids: Set([homeId, awayId].compactMap { $0 }), teamNames: Set(names.values))
        info(root, into: &extras)
        odds(root, into: &extras)
        return extras
    }

    /// The stats worth a line, per sport, in order (ESPN's own names). Others fill in up to six.
    private static func preferred(_ sport: String) -> [String] {
        switch sport {
        case "American football": return ["totalYards", "netPassingYards", "rushingYards", "turnovers", "possessionTime", "thirdDownEff"]
        case "Football": return ["possessionPct", "totalShots", "shotsOnTarget", "wonCorners", "foulsCommitted", "saves"]
        case "Basketball": return ["fieldGoalPct", "threePointFieldGoalPct", "totalRebounds", "assists", "turnovers", "steals"]
        case "Hockey": return ["shotsTotal", "powerPlayGoals", "hits", "blockedShots", "takeaways", "faceoffPercent"]
        case "Baseball": return ["hits", "runs", "errors", "homeRuns", "strikeouts", "walks"]
        default: return []
        }
    }

    // ---- team stats (boxscore)
    private static func stats(_ root: [String: Any], sport: String, homeId: String?) -> [StatLine] {
        let teams = objs(obj(root, "boxscore"), "teams")
        guard teams.count == 2 else { return [] }
        func isHome(_ team: [String: Any]) -> Bool {
            s(team, "homeAway") == "home" || (homeId != nil && s(obj(team, "team"), "id") == homeId)
        }
        let homeIndex = teams.firstIndex(where: { isHome($0) }) ?? 1
        let home = teams[homeIndex]
        let away = teams[homeIndex == 0 ? 1 : 0]
        // Some sports group their stats ("batting": [...]): one flat list either way.
        func flat(_ team: [String: Any]) -> (order: [String], values: [String: (label: String, value: String)]) {
            var order: [String] = []
            var values: [String: (label: String, value: String)] = [:]
            func add(_ node: [String: Any]) {
                guard let name = s(node, "name"), let value = s(node, "displayValue"), values[name] == nil else { return }
                order.append(name)
                values[name] = (label: s(node, "label") ?? s(node, "displayName") ?? name, value: value)
            }
            for node in objs(team, "statistics") {
                if node["stats"] is [Any] {
                    for inner in objs(node, "stats") { add(inner) }
                } else {
                    add(node)
                }
            }
            return (order, values)
        }
        let h = flat(home)
        let a = flat(away)
        var keys = preferred(sport).filter { h.values[$0] != nil && a.values[$0] != nil }
        if keys.count < 4 {
            let extra = h.order.filter { a.values[$0] != nil && !keys.contains($0) }.prefix(6 - keys.count)
            keys.append(contentsOf: extra)
        }
        return keys.prefix(6).compactMap { (key: String) -> StatLine? in
            guard let homeStat = h.values[key], let awayStat = a.values[key] else { return nil }
            return StatLine(label: homeStat.label.uppercased(), away: awayStat.value, home: homeStat.value,
                            awayValue: num(awayStat.value), homeValue: num(homeStat.value))
        }
    }

    // ---- leaders
    private static func performers(_ root: [String: Any]) -> [Performer] {
        let perTeam = objs(root, "leaders")
        guard !perTeam.isEmpty else { return [] }
        // [{team, leaders: [{displayName, leaders: [{displayValue, athlete}]}]}], one per team.
        let byTeam: [[Performer]] = perTeam.map { (team: [String: Any]) -> [Performer] in
            let teamId = s(obj(team, "team"), "id")
            return objs(team, "leaders").compactMap { (category: [String: Any]) -> Performer? in
                guard let top = objs(category, "leaders").first,
                      let athlete = obj(top, "athlete"),
                      let name = s(athlete, "displayName") ?? s(athlete, "shortName") else { return nil }
                let label = (s(category, "shortDisplayName") ?? s(category, "displayName") ?? s(category, "name") ?? "")
                    .uppercased()
                    .replacingOccurrences(of: " YARDS", with: "")
                    .replacingOccurrences(of: "YARDS", with: "")
                    .trimmingCharacters(in: .whitespaces)
                return Performer(category: label, name: name, line: s(top, "displayValue") ?? "", teamId: teamId)
            }
        }
        // Both teams' first kinds (passing, then rushing…), each team's leader in turn.
        var out: [Performer] = []
        var seen = Set<String>()
        for index in 0..<3 {
            for list in byTeam where index < list.count {
                let performer = list[index]
                if seen.insert(performer.name + performer.category).inserted { out.append(performer) }
            }
        }
        return Array(out.prefix(4))
    }

    // ---- last five
    private static func form(_ root: [String: Any], nameOf: (String?, String?) -> String) -> [FormRow] {
        var lists = objs(root, "lastFiveGames")
        if lists.isEmpty { lists = objs(obj(root, "boxscore"), "form") }
        let rows: [FormRow] = lists.compactMap { (entry: [String: Any]) -> FormRow? in
            let team = obj(entry, "team")
            let id = s(team, "id")
            let results = objs(entry, "events").compactMap { s($0, "gameResult").map { String($0.uppercased().prefix(1)) } }
            guard !results.isEmpty else { return nil }
            return FormRow(teamId: id, team: nameOf(id, s(team, "displayName") ?? s(team, "shortDisplayName")),
                           results: Array(results.prefix(5).reversed()))
        }
        return Array(rows.prefix(2))
    }

    private static func dateOf(_ value: String?) -> Date? {
        guard let value, value.count >= 16 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return formatter.date(from: String(value.prefix(16)))
    }

    // ---- earlier meetings
    private static func meetings(_ root: [String: Any], nameOf: (String?, String?) -> String) -> [Meeting] {
        guard let entry = objs(root, "headToHeadGames").first else { return [] }
        let teamId = s(obj(entry, "team"), "id")
        let teamName = nameOf(teamId, s(obj(entry, "team"), "displayName"))
        let list: [Meeting] = objs(entry, "events").compactMap { (game: [String: Any]) -> Meeting? in
            let opponent = obj(game, "opponent")
            let opponentName = nameOf(s(opponent, "id"), s(opponent, "displayName") ?? s(opponent, "abbreviation"))
            let text: String
            if let homeScore = s(game, "homeTeamScore"), let awayScore = s(game, "awayTeamScore") {
                text = s(game, "homeTeamId") == teamId
                    ? "\(teamName) \(homeScore)–\(awayScore) \(opponentName)"
                    : "\(opponentName) \(homeScore)–\(awayScore) \(teamName)"
            } else if let score = s(game, "score") {
                text = "\(teamName) \(score) \(opponentName)"
            } else {
                return nil
            }
            return Meeting(date: dateOf(s(game, "gameDate")), text: text)
        }
        return Array(list.prefix(3))
    }

    // ---- line-ups (football)
    private static func lineups(_ root: [String: Any], nameOf: (String?, String?) -> String) -> [Lineup] {
        let list: [Lineup] = objs(root, "rosters").compactMap { (roster: [String: Any]) -> Lineup? in
            let team = obj(roster, "team")
            let starters: [String] = objs(roster, "roster").filter { bool($0, "starter") }.compactMap { (player: [String: Any]) -> String? in
                guard let athlete = obj(player, "athlete"),
                      let name = s(athlete, "shortName") ?? s(athlete, "displayName") else { return nil }
                return [s(player, "jersey"), name].compactMap { $0 }.joined(separator: " ")
            }
            guard starters.count >= 5 else { return nil }
            return Lineup(team: nameOf(s(team, "id"), s(team, "displayName")), teamId: s(team, "id"),
                          formation: s(roster, "formation"), players: starters)
        }
        return Array(list.prefix(2))
    }

    // ---- standings: the top three and the rows around this game's teams
    private static func table(_ root: [String: Any], into extras: inout GameExtras, ids: Set<String>, teamNames: Set<String>) {
        guard let standings = obj(root, "standings") else { return }
        let groups = objs(standings, "groups")
        func entries(_ group: [String: Any]) -> [[String: Any]] { objs(obj(group, "standings"), "entries") }
        func teamName(_ entry: [String: Any]) -> String? { s(entry, "team") ?? s(obj(entry, "team"), "displayName") }
        func isMine(_ entry: [String: Any]) -> Bool {
            if let id = s(entry, "id"), ids.contains(id) { return true }
            if let name = teamName(entry), teamNames.contains(name) { return true }
            return false
        }
        guard let group = groups.first(where: { group in entries(group).contains(where: { isMine($0) }) }) ?? groups.first else { return }
        let all = entries(group)
        guard !all.isEmpty else { return }
        func stat(_ entry: [String: Any], _ names: String...) -> String? {
            let stats = objs(entry, "stats")
            for name in names {
                if let found = stats.first(where: { s($0, "name") == name || s($0, "type") == name }),
                   let value = s(found, "displayValue") {
                    return value
                }
            }
            return nil
        }
        let soccerLike = all.contains { stat($0, "points") != nil && stat($0, "gamesPlayed") != nil }
        let head = soccerLike ? ["P", "GD", "Pts"] : ["W", "L", "PCT"]
        let rows: [ExtrasTableRow] = all.enumerated().map { (item: (offset: Int, element: [String: Any])) -> ExtrasTableRow in
            let index = item.offset
            let entry = item.element
            let name = teamName(entry) ?? "?"
            let pos = stat(entry, "rank", "position") ?? String(index + 1)
            if soccerLike {
                return ExtrasTableRow(pos: pos, team: name, a: stat(entry, "gamesPlayed") ?? "",
                                      b: stat(entry, "pointDifferential", "differential") ?? "",
                                      c: stat(entry, "points") ?? "", mine: isMine(entry))
            }
            return ExtrasTableRow(pos: pos, team: name, a: stat(entry, "wins") ?? "", b: stat(entry, "losses") ?? "",
                                  c: stat(entry, "winPercent", "leagueWinPercent") ?? "", mine: isMine(entry))
        }
        // The top three, and one either side of each of this game's teams (in table order).
        var keep: Set<Int> = [0, 1, 2]
        for (index, row) in rows.enumerated() where row.mine {
            keep.insert(index - 1)
            keep.insert(index)
            keep.insert(index + 1)
        }
        let slice = keep.sorted().filter { $0 >= 0 && $0 < rows.count }.prefix(8).map { rows[$0] }
        extras.tableTitle = s(group, "header") ?? s(standings, "header")
        extras.tableHead = head
        extras.table = Array(slice)
    }

    // ---- venue, weather, referee, attendance
    private static func info(_ root: [String: Any], into extras: inout GameExtras) {
        guard let gameInfo = obj(root, "gameInfo") else { return }
        let venue = obj(gameInfo, "venue")
        let address = obj(venue, "address")
        let weather = obj(gameInfo, "weather")
        let officials = objs(gameInfo, "officials")
        let referee = officials.first { (s(obj($0, "position"), "name") ?? "").caseInsensitiveCompare("Referee") == .orderedSame }
            ?? officials.min { (AddonJSON.int($0["order"]) ?? 99) < (AddonJSON.int($1["order"]) ?? 99) }
        extras.venue = s(venue, "fullName")
        let city = [s(address, "city"), s(address, "state") ?? s(address, "country")].compactMap { $0 }.joined(separator: ", ")
        extras.city = city.isEmpty ? nil : city
        if let weather {
            extras.tempF = AddonJSON.int(weather["temperature"])
            extras.conditions = s(weather, "displayValue")
                ?? s(weather, "conditionId").flatMap { value in value.contains(where: \.isLetter) ? value : nil }
        }
        extras.referee = referee.flatMap { s($0, "displayName") ?? s($0, "fullName") }
        if let attendance = AddonJSON.int(gameInfo["attendance"]), attendance > 0 { extras.attendance = attendance }
    }

    // ---- chances: ESPN's prediction before the game, its win probability during it
    private static func odds(_ root: [String: Any], into extras: inout GameExtras) {
        let points = objs(root, "winprobability")
        let history: [Double] = points.compactMap { ($0["homeWinPercentage"] as? NSNumber)?.doubleValue }
        if history.count <= 60 {
            extras.winHistory = history
        } else {
            extras.winHistory = (0..<60).map { history[$0 * (history.count - 1) / 59] }
        }
        var home: Double?
        var away: Double?
        var draw: Double?
        if let predictor = obj(root, "predictor") {
            home = s(obj(predictor, "homeTeam"), "gameProjection").flatMap { Double($0) }
            away = s(obj(predictor, "awayTeam"), "gameProjection").flatMap { Double($0) }
            draw = s(predictor, "tieProjection").flatMap { Double($0) }
                ?? s(obj(predictor, "homeTeam"), "tieProjection").flatMap { Double($0) }
        }
        // During the game: the latest probability wins over the prediction.
        if let last = points.last, let homeShare = (last["homeWinPercentage"] as? NSNumber)?.doubleValue {
            let h = homeShare * 100
            let t = ((last["tiePercentage"] as? NSNumber)?.doubleValue ?? 0) * 100
            home = h
            draw = t > 0.5 ? t : nil
            away = max(0, 100 - h - t)
        }
        if draw == nil, let home, let away, 100 - home - away > 1 { draw = 100 - home - away }
        extras.homeWin = home
        extras.awayWin = away
        extras.draw = draw
    }
}

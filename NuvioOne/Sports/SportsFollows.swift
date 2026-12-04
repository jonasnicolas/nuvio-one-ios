import Combine
import Foundation

/// A team as Pick Your Teams lists it (ESPN /teams).
struct FollowTeam: Codable, Hashable, Identifiable {
    let leagueId: String
    let teamId: String
    let name: String           // shortDisplayName
    let displayName: String
    let abbreviation: String?
    let logo: URL?
    let color: UInt32?

    var id: String { "\(leagueId)|\(teamId)" }
}

/// Followed teams and leagues (the source's SportsFollows: teams, leagues),
/// stored locally. "My Sports" shows their games; followed teams sort first.
@MainActor
final class SportsFollows: ObservableObject {
    static let shared = SportsFollows()

    @Published private(set) var teams: [FollowTeam] = []
    @Published private(set) var leagues: [String] = []

    private let teamsKey = "sports.follow_teams"
    private let leaguesKey = "sports.follow_leagues"
    private var teamCache: [String: [FollowTeam]] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: teamsKey),
           let decoded = try? JSONDecoder().decode([FollowTeam].self, from: data) {
            teams = decoded
        }
        leagues = UserDefaults.standard.stringArray(forKey: leaguesKey) ?? []
    }

    var isEmpty: Bool { teams.isEmpty && leagues.isEmpty }

    func follows(_ team: FollowTeam) -> Bool { teams.contains { $0.id == team.id } }
    func follows(league: String) -> Bool { leagues.contains(league) }

    /// A game involves something followed: one of its teams, or its league.
    func involves(_ event: SportsEvent) -> Bool {
        if leagues.contains(event.league.id) { return true }
        return followsTeam(in: event)
    }

    func followsTeam(in event: SportsEvent) -> Bool {
        let ids = [event.home?.team.id, event.away?.team.id].compactMap { $0 }.map { "\(event.league.id)|\($0)" }
        return teams.contains { ids.contains($0.id) }
    }

    func toggle(_ team: FollowTeam) {
        if follows(team) { teams.removeAll { $0.id == team.id } } else { teams.append(team) }
        if let data = try? JSONEncoder().encode(teams) { UserDefaults.standard.set(data, forKey: teamsKey) }
    }

    func toggle(league: String) {
        if let index = leagues.firstIndex(of: league) { leagues.remove(at: index) } else { leagues.append(league) }
        UserDefaults.standard.set(leagues, forKey: leaguesKey)
    }

    /// ESPN {path}/teams?limit=1000 -> sports[0].leagues[0].teams[].team.
    func teams(for league: SportsLeague) async -> [FollowTeam]? {
        if let cached = teamCache[league.id] { return cached }
        guard let url = URL(string: "\(SportsFeed.espn)\(league.id)/teams?limit=1000"),
              let result = try? await URLSession.shared.data(from: url),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: result.0) as? [String: Any],
              let sport = (json["sports"] as? [[String: Any]])?.first,
              let leagueNode = (sport["leagues"] as? [[String: Any]])?.first,
              let list = leagueNode["teams"] as? [[String: Any]] else { return nil }
        let parsed: [FollowTeam] = list.compactMap { entry in
            guard let team = entry["team"] as? [String: Any],
                  let id = AddonJSON.string(team["id"]),
                  let display = team["displayName"] as? String, !display.isEmpty else { return nil }
            let logos = team["logos"] as? [[String: Any]] ?? []
            return FollowTeam(leagueId: league.id, teamId: id,
                              name: (team["shortDisplayName"] as? String) ?? display, displayName: display,
                              abbreviation: team["abbreviation"] as? String,
                              logo: AddonJSON.url(logos.first?["href"]),
                              color: (team["color"] as? String).flatMap { UInt32($0, radix: 16) })
        }
        .sorted { $0.displayName < $1.displayName }
        teamCache[league.id] = parsed
        return parsed
    }
}

// MARK: - Standings (SportsStandings.kt)

struct StandingsRow: Identifiable, Hashable {
    let id: String
    let name: String
    let abbreviation: String
    let logo: URL?
    let position: Int
    let values: [String: String]
}

struct StandingsGroup: Identifiable, Hashable {
    let name: String
    let parent: String?
    let rows: [StandingsRow]
    var id: String { (parent ?? "") + "/" + name }
}

struct Standings {
    enum Kind { case table, hockey, racing, record }
    let kind: Kind
    let season: String?
    let columns: [(key: String, label: String)]
    let groups: [StandingsGroup]
}

enum StandingsFeed {
    /// Leagues with a table (racing included).
    static var leagues: [SportsLeague] {
        SportsCatalog.leagues.filter { !["mma/ufc", "golf/pga", "basketball/mens-college-basketball",
                                         "football/college-football"].contains($0.id) }
    }

    /// https://site.api.espn.com/apis/v2/sports/{path}/standings, by
    /// division (?level=3) for the NFL, NBA, NHL and MLB.
    static func load(_ league: SportsLeague) async -> Standings? {
        let divisions = ["football/nfl", "basketball/nba", "hockey/nhl", "baseball/mlb"].contains(league.id)
        guard let url = URL(string: "https://site.api.espn.com/apis/v2/sports/\(league.id)/standings" + (divisions ? "?level=3" : "")),
              let result = try? await URLSession.shared.data(from: url),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: result.0) as? [String: Any] else { return nil }
        return parse(root, league: league)
    }

    static func parse(_ root: [String: Any], league: SportsLeague) -> Standings? {
        var leaves: [(name: String, parent: String?, entries: [[String: Any]])] = []
        var season: String?
        func walk(_ node: [String: Any], parent: String?, isRoot: Bool) {
            if let standings = node["standings"] as? [String: Any],
               let entries = standings["entries"] as? [[String: Any]], !entries.isEmpty {
                if season == nil { season = standings["seasonDisplayName"] as? String }
                leaves.append(((node["name"] as? String) ?? (node["abbreviation"] as? String) ?? league.name, parent, entries))
            }
            for child in node["children"] as? [[String: Any]] ?? [] {
                walk(child, parent: isRoot ? nil : node["name"] as? String, isRoot: false)
            }
        }
        walk(root, parent: nil, isRoot: true)
        guard let firstEntry = leaves.first?.entries.first else { return nil }
        // Racing: the drivers' table only.
        let athletes = firstEntry["athlete"] != nil
        let used = athletes ? Array(leaves.prefix(1)) : leaves
        var statNames = Set<String>()
        for leaf in used {
            for stat in leaf.entries.first?["stats"] as? [[String: Any]] ?? [] {
                if let name = stat["name"] as? String { statNames.insert(name) }
            }
        }
        let kind: Standings.Kind
        if athletes { kind = .racing }
        else if statNames.contains("otLosses") { kind = .hockey }
        else if league.sport == "Football" || (statNames.contains("points") && statNames.contains("ties") && !statNames.contains("winPercent")) { kind = .table }
        else { kind = .record }

        let groups = used.map { leaf in
            StandingsGroup(name: leaf.name, parent: leaf.parent, rows: rows(leaf.entries, kind: kind))
        }
        let anyTies = groups.contains { group in
            group.rows.contains { row in
                let ties = row.values["ties"] ?? "0"
                return ties != "0" && !ties.isEmpty
            }
        }
        var columns: [(key: String, label: String)]
        switch kind {
        case .table: columns = [("gamesPlayed", "P"), ("wins", "W"), ("ties", "D"), ("losses", "L"), ("pointDifferential", "GD"), ("points", "PTS")]
        case .hockey: columns = [("gamesPlayed", "GP"), ("wins", "W"), ("losses", "L"), ("otLosses", "OTL"), ("points", "PTS"), ("streak", "STRK")]
        case .racing: columns = [("points", "PTS"), ("behind", "BEHIND")]
        case .record:
            columns = [("wins", "W"), ("losses", "L")]
            if anyTies { columns.append(("ties", "T")) }
            columns.append(("winPercent", "PCT"))
            columns.append(("gamesBehind", "GB"))
            columns.append(("streak", "STRK"))
        }
        // Only columns the feed actually filled in.
        columns = columns.filter { column in
            column.key == "behind" || groups.contains { group in
                group.rows.contains { row in !(row.values[column.key] ?? "").isEmpty }
            }
        }
        return Standings(kind: kind, season: season, columns: columns, groups: groups)
    }

    private static func rows(_ entries: [[String: Any]], kind: Standings.Kind) -> [StandingsRow] {
        var parsed: [(row: StandingsRow, sort: Double, rank: Int, seed: Int)] = entries.compactMap {
            (entry: [String: Any]) -> (row: StandingsRow, sort: Double, rank: Int, seed: Int)? in
            guard let who = (entry["team"] as? [String: Any]) ?? (entry["athlete"] as? [String: Any]),
                  let id = AddonJSON.string(who["id"]),
                  let name = (who["displayName"] as? String) ?? (who["name"] as? String) else { return nil }
            var values: [String: String] = [:]
            var numbers: [String: Double] = [:]
            for stat in entry["stats"] as? [[String: Any]] ?? [] {
                guard let statName = stat["name"] as? String else { continue }
                if let shown = (stat["displayValue"] as? String)?.trimmingCharacters(in: .whitespaces), !shown.isEmpty {
                    values[statName] = shown
                }
                if let number = stat["value"] as? NSNumber { numbers[statName] = number.doubleValue }
            }
            if kind == .racing, let points = values["championshipPts"] ?? values["points"] { values["points"] = points }
            if values["gamesBehind"] == "-" { values["gamesBehind"] = "–" }
            let sort: Double
            switch kind {
            case .record: sort = (numbers["winPercent"] ?? 0) * 1000 + (numbers["wins"] ?? 0)
            default: sort = (numbers["points"] ?? numbers["championshipPts"] ?? 0) * 1000 + (numbers["pointDifferential"] ?? 0)
            }
            let logos = who["logos"] as? [[String: Any]]
            let logo = AddonJSON.url(logos?.first?["href"]) ?? AddonJSON.url((who["flag"] as? [String: Any])?["href"])
            let row = StandingsRow(id: id, name: name,
                                   abbreviation: (who["abbreviation"] as? String) ?? String(name.prefix(3)).uppercased(),
                                   logo: logo, position: 0, values: values)
            return (row, sort, Int(numbers["rank"] ?? 0), Int(numbers["playoffSeed"] ?? 0))
        }
        // Table order: the feed's rank; else the playoff seed; else by sort value.
        if parsed.allSatisfy({ $0.rank > 0 }) {
            parsed.sort { $0.rank < $1.rank }
        } else if parsed.allSatisfy({ $0.seed > 0 }) {
            parsed.sort { $0.seed < $1.seed }
        } else {
            parsed.sort { $0.sort > $1.sort }
        }
        var result = parsed.enumerated().map { index, item in
            StandingsRow(id: item.row.id, name: item.row.name, abbreviation: item.row.abbreviation,
                         logo: item.row.logo, position: index + 1, values: item.row.values)
        }
        // Racing: points behind the leader.
        if kind == .racing, let lead = result.first.flatMap({ Double($0.values["points"] ?? "") }) {
            result = result.map { row in
                var values = row.values
                if let points = Double(values["points"] ?? "") {
                    values["behind"] = points == lead ? "–" : String(Int(lead - points))
                }
                return StandingsRow(id: row.id, name: row.name, abbreviation: row.abbreviation,
                                    logo: row.logo, position: row.position, values: values)
            }
        }
        return result
    }
}

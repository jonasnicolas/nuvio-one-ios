import SwiftUI

/// SportsLook (SportsDesign.kt): card #1E212C @ 0xAD, raised #282C3A @
/// 0xB8, dim #8B90A0, live #E53935, corner 14, tabular score digits.
enum SportsLook {
    static let card = Color(hex: 0x1E212C, alpha: Double(0xAD) / 255)
    static let cardRaised = Color(hex: 0x282C3A, alpha: Double(0xB8) / 255)
    static let dim = Color(hex: 0x8B90A0)
    static let live = Color(hex: 0xE53935)
    static let neutral: UInt32 = 0x3A4150
}

/// Sports section: day tabs (Yesterday / Today / Tomorrow / weekday),
/// "All Events" + league chips, sections LIVE NOW / COMING UP (SCHEDULE
/// on future days) / FINISHED (RESULTS) with counts, game cards; a game
/// opens "WATCH ON YOUR CHANNELS" with channels matched from Live TV.
struct SportsView: View {
    @ObservedObject private var store = SportsStore.shared
    @ObservedObject private var live = LiveTVStore.shared
    @ObservedObject private var follows = SportsFollows.shared
    @State private var league: String?
    @State private var selected: SportsEvent?
    /// "★ My Sports" by default, or All Events when nothing is followed.
    @State private var mode: Mode = SportsFollows.shared.isEmpty ? .all : .mine
    @State private var showPicker = false
    @State private var nextDay: Int?
    @State private var searchingNext = false

    enum Mode { case mine, all, tables }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Sports").font(NuvioFont.inter(size: 26, weight: .black)).foregroundStyle(.white)
                    Spacer()
                    if store.isLoading { ProgressView().tint(SportsLook.dim) }
                    Button { showPicker = true } label: {
                        Label("Follow Teams & Leagues", systemImage: "star")
                            .font(NuvioFont.inter(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                modeChips
                if mode == .tables {
                    StandingsView()
                } else {
                    dayTabs
                    if mode == .all { leagueChips }
                    content
                }
            }
            .padding(.top, 14)
            .background(NuvioTheme.background)
            .toolbar(.hidden, for: .navigationBar)
            .task {
                await live.loadIfNeeded()
                await store.load()
                store.startLiveRefresh()
            }
            .onDisappear { store.stopLiveRefresh() }
            .sheet(item: $selected) { event in
                GameSheet(event: event)
            }
            .sheet(isPresented: $showPicker) { TeamPickerView() }
        }
    }

    private var dayTabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(-7...7, id: \.self) { offset in
                        chip(Self.dayLabel(offset), selected: store.dayOffset == offset) {
                            store.dayOffset = offset
                            Task { await store.load() }
                        }
                        .id(offset)
                    }
                }
                .padding(.horizontal, 20)
            }
            .onAppear { proxy.scrollTo(0, anchor: .center) }
        }
    }

    private var modeChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                let liveCount = store.events.filter { $0.state == .live }.count
                chip("★ My Sports", selected: mode == .mine) { mode = .mine }
                chip(liveCount > 0 ? "▦ All Events · \(liveCount) live" : "▦ All Events", selected: mode == .all) { mode = .all }
                chip("🏆 Tables", selected: mode == .tables) { mode = .tables }
            }
            .padding(.horizontal, 20)
        }
    }

    private var leagueChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("All", selected: league == nil) { league = nil }
                // Every league, always (a league with no games today must
                // still be pickable: device test, build 35, NFL on a Friday).
                ForEach(SportsCatalog.leagues) { item in
                    let count = store.events.filter { $0.league == item }.count
                    chip(count > 0 ? "\(item.short) · \(count)" : item.short, selected: league == item.id) { league = item.id }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    @ViewBuilder
    private var content: some View {
        let events = store.events.filter { event in
            mode == .mine ? follows.involves(event) : (league == nil || event.league.id == league)
        }
        if mode == .mine && follows.isEmpty {
            VStack(spacing: 12) {
                Text("You're not following any teams yet.")
                    .font(NuvioFont.inter(size: 15)).foregroundStyle(SportsLook.dim)
                HStack(spacing: 10) {
                    chip("Follow Teams & Leagues", selected: true) { showPicker = true }
                    chip("See Everything", selected: false) { mode = .all }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if mode == .mine && events.isEmpty && !store.isLoading {
            VStack(spacing: 12) {
                Text("Nothing from your teams on this day.")
                    .font(NuvioFont.inter(size: 15)).foregroundStyle(SportsLook.dim)
                chip("See Everything", selected: false) { mode = .all }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if events.isEmpty, mode == .all, let picked = SportsCatalog.leagues.first(where: { $0.id == league }) {
            VStack(spacing: 12) {
                Text("No \(picked.short) games on \(Self.dayLabel(store.dayOffset).lowercasedIfRelative).")
                    .font(NuvioFont.inter(size: 15)).foregroundStyle(SportsLook.dim)
                if searchingNext {
                    ProgressView().tint(SportsLook.dim)
                } else if let nextDay {
                    chip("Next: \(Self.dayLabel(nextDay))", selected: true) {
                        store.dayOffset = nextDay
                        Task { await store.load() }
                    }
                } else if !store.isLoading {
                    Text("Nothing in the next week.").font(NuvioFont.inter(size: 13)).foregroundStyle(SportsLook.dim)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: "\(picked.id)|\(store.dayOffset)") {
                searchingNext = true
                nextDay = await store.nextGameDay(for: picked, after: store.dayOffset)
                searchingNext = false
            }
        } else if events.isEmpty {
            VStack(spacing: 8) {
                Text(store.isLoading ? "Getting today's games." : store.failed
                     ? "Couldn't reach the scores service. Try again in a moment."
                     : (store.dayOffset == 0 ? "Nothing on right now." : "Nothing on this day."))
                    .font(NuvioFont.inter(size: 15)).foregroundStyle(SportsLook.dim)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if live.channels.isEmpty {
                        Text("Add a playlist in Live TV settings to watch games from here. Scores and times still show.")
                            .font(NuvioFont.inter(size: 12)).foregroundStyle(SportsLook.dim)
                    }
                    // Your teams first in LIVE NOW.
                    section("● LIVE NOW", events.filter { $0.state == .live }
                        .sorted { follows.followsTeam(in: $0) && !follows.followsTeam(in: $1) }, red: true)
                    section(store.dayOffset < 0 ? "DIDN'T START" : (store.dayOffset > 0 ? "SCHEDULE" : "COMING UP"),
                            events.filter { $0.state == .pre })
                    section(store.dayOffset == 0 ? "FINISHED" : "RESULTS",
                            events.filter { $0.state == .post || $0.state == .off })
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ events: [SportsEvent], red: Bool = false) -> some View {
        if !events.isEmpty {
            HStack {
                Text(title).font(NuvioFont.inter(size: 13, weight: .bold)).tracking(1.2)
                    .foregroundStyle(red ? SportsLook.live : .white)
                Text("\(events.count) games").font(NuvioFont.inter(size: 12)).foregroundStyle(SportsLook.dim)
            }
            .padding(.top, 12)
            ForEach(events) { event in
                Button { selected = event } label: { GameCard(event: event) }
                    .buttonStyle(.plain)
            }
        }
    }

    private func chip(_ text: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(NuvioFont.inter(size: 13, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.black : .white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selected ? Color.white : SportsLook.cardRaised, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    static func dayLabel(_ offset: Int) -> String {
        switch offset {
        case -1: return "Yesterday"
        case 0: return "Today"
        case 1: return "Tomorrow"
        default:
            let date = Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date()
            return date.formatted(.dateTime.weekday(.abbreviated).day())
        }
    }
}

/// GameCard (SportsDesign.kt): league mark, two team bands with the team
/// colour, logo, name, record and score (losing side dimmed), and a status
/// column with LIVE / FINAL / time and the network.
struct GameCard: View {
    let event: SportsEvent

    var body: some View {
        HStack(spacing: 10) {
            Text(event.league.short)
                .font(NuvioFont.inter(size: 11, weight: .bold))
                .foregroundStyle(SportsLook.dim)
                .frame(width: 48)
            VStack(spacing: 4) {
                let order = event.league.homeFirst ? [event.home, event.away] : [event.away, event.home]
                ForEach(Array(order.compactMap { $0 }.enumerated()), id: \.offset) { _, side in
                    teamBand(side)
                }
                if event.home == nil && event.away == nil {
                    Text(event.title).font(NuvioFont.inter(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            statusColumn.frame(width: 118, alignment: .trailing)
        }
        .padding(10)
        .background(SportsLook.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func teamBand(_ side: SportsSide) -> some View {
        let loser = event.state == .post && !side.winner && (event.home?.winner == true || event.away?.winner == true)
        let color = Color(hex: side.team.color ?? SportsLook.neutral)
        return HStack(spacing: 8) {
            AsyncImage(url: side.team.logo) { image in
                image.resizable().aspectRatio(contentMode: .fit)
            } placeholder: {
                Circle().fill(color.opacity(0.6))
            }
            .frame(width: 30, height: 30)
            Text(side.team.name).font(NuvioFont.inter(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
            if let teamId = side.team.id,
               SportsFollows.shared.teams.contains(where: { $0.id == "\(event.league.id)|\(teamId)" }) {
                Text("★").font(NuvioFont.inter(size: 12)).foregroundStyle(Color(hex: 0xFFD54A))
            }
            if let record = side.record {
                Text(record).font(NuvioFont.inter(size: 11)).foregroundStyle(SportsLook.dim)
            }
            Spacer()
            if let score = side.score {
                Text(score).font(NuvioFont.inter(size: 22, weight: .bold)).monospacedDigit().foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(LinearGradient(colors: [color.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: 8))
        .opacity(loser ? 0.55 : 1)
    }

    private var statusColumn: some View {
        VStack(alignment: .trailing, spacing: 4) {
            switch event.state {
            case .live:
                Text("● LIVE").font(NuvioFont.inter(size: 11, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(SportsLook.live, in: RoundedRectangle(cornerRadius: 4))
                Text(event.status).font(NuvioFont.inter(size: 11)).foregroundStyle(.white).lineLimit(2)
                    .multilineTextAlignment(.trailing)
            case .post:
                Text("FINAL").font(NuvioFont.inter(size: 12, weight: .bold)).foregroundStyle(SportsLook.dim)
            case .off:
                Text(event.status).font(NuvioFont.inter(size: 11, weight: .semibold)).foregroundStyle(SportsLook.dim)
            case .pre:
                Text(event.start.formatted(date: .omitted, time: .shortened))
                    .font(NuvioFont.inter(size: 14, weight: .semibold)).foregroundStyle(.white)
            }
            if let network = event.broadcasts.first {
                Text(network).font(NuvioFont.inter(size: 10, weight: .medium)).foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(SportsLook.cardRaised, in: Capsule())
            }
        }
    }
}

/// The game page: matchup, status, networks, "WATCH ON YOUR CHANNELS".
struct GameSheet: View {
    let event: SportsEvent
    @State private var playing: LivePlayback?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let matches = SportsMatcher.match(event, channels: LiveTVStore.shared.channels)
        NavigationStack {
            List {
                Section {
                    GameCard(event: event).listRowBackground(Color.clear)
                    if !event.broadcasts.isEmpty {
                        Text("On " + event.broadcasts.prefix(4).joined(separator: ", "))
                            .font(.footnote).foregroundStyle(SportsLook.dim)
                    }
                }
                Section("WATCH ON YOUR CHANNELS") {
                    if matches.isEmpty {
                        Text(LiveTVStore.shared.channels.isEmpty
                             ? "Add a playlist in Live TV settings to watch games from here."
                             : "No channel found for \(event.title).")
                            .foregroundStyle(SportsLook.dim)
                    }
                    ForEach(Array(matches.enumerated()), id: \.element.id) { index, match in
                        Button {
                            playing = LivePlayback(channels: matches.map(\.channel), index: index)
                        } label: {
                            HStack {
                                AsyncImage(url: match.channel.logo) { image in
                                    image.resizable().aspectRatio(contentMode: .fit)
                                } placeholder: { Color.clear }
                                .frame(width: 48, height: 28)
                                VStack(alignment: .leading) {
                                    Text(match.channel.name).foregroundStyle(.white)
                                    if let now = EPGStore.shared.now(for: match.channel) {
                                        Text(now.title).font(.caption).foregroundStyle(SportsLook.dim).lineLimit(1)
                                    }
                                }
                                Spacer()
                                if match.sure {
                                    Text("Best match").font(.caption2.bold()).foregroundStyle(.black)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Color.white, in: Capsule())
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(NuvioTheme.background)
            .navigationTitle(event.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .fullScreenCover(item: $playing) { playback in
                LiveTVPlayerView(channels: playback.channels, index: playback.index)
            }
        }
    }
}

/// Pick Your Teams (SportsPicker.kt): search, a FOLLOWING · N bar of
/// pills (tap to stop following), league chips with "Follow league", and
/// team tiles on their colour bands (★ when followed).
struct TeamPickerView: View {
    @ObservedObject private var follows = SportsFollows.shared
    @State private var league = SportsCatalog.leagues.first!
    @State private var teams: [FollowTeam]?
    @State private var failed = false
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextField("", text: $query, prompt: Text("Search teams and leagues").foregroundStyle(SportsLook.dim))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 40)
                    .background(SportsLook.cardRaised, in: RoundedRectangle(cornerRadius: 10))
                followingBar
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(SportsCatalog.leagues.filter(matchesLeague)) { item in
                            Button { select(item) } label: {
                                Text(item.short)
                                    .font(NuvioFont.inter(size: 13, weight: item == league ? .semibold : .regular))
                                    .foregroundStyle(item == league ? Color.black : .white)
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .background(item == league ? Color.white : SportsLook.cardRaised, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Button {
                    follows.toggle(league: league.id)
                } label: {
                    Label(follows.follows(league: league.id) ? "Following all of \(league.name)" : "Follow all of \(league.name)",
                          systemImage: follows.follows(league: league.id) ? "star.fill" : "star")
                        .font(NuvioFont.inter(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                teamGrid
            }
            .padding(20)
            .background(NuvioTheme.background)
            .navigationTitle("Follow Teams & Leagues")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task(id: league.id) { await loadTeams() }
        }
    }

    private func matchesLeague(_ item: SportsLeague) -> Bool {
        let text = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty else { return true }
        return item.name.lowercased().contains(text) || item.short.lowercased().contains(text) || item == league
    }

    private var followingBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("FOLLOWING · \(follows.teams.count + follows.leagues.count)")
                .font(NuvioFont.inter(size: 10, weight: .heavy)).foregroundStyle(SportsLook.dim)
            if follows.isEmpty {
                Text("Nothing yet: pick a team below.").font(NuvioFont.inter(size: 12)).foregroundStyle(SportsLook.dim)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(follows.leagues, id: \.self) { id in
                            pill(SportsCatalog.leagues.first { $0.id == id }?.short ?? id, logo: nil) { follows.toggle(league: id) }
                        }
                        ForEach(follows.teams) { team in
                            pill(team.name, logo: team.logo) { follows.toggle(team) }
                        }
                    }
                }
            }
        }
    }

    private func pill(_ title: String, logo: URL?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let logo {
                    AsyncImage(url: logo) { $0.resizable().aspectRatio(contentMode: .fit) } placeholder: { Color.clear }
                        .frame(width: 18, height: 18)
                }
                Text(title).font(NuvioFont.inter(size: 12, weight: .semibold)).foregroundStyle(.white)
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(SportsLook.dim)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(SportsLook.cardRaised, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var teamGrid: some View {
        if let teams {
            let text = query.trimmingCharacters(in: .whitespaces).lowercased()
            let shown = text.isEmpty ? teams : teams.filter {
                $0.displayName.lowercased().contains(text) || ($0.abbreviation?.lowercased() == text)
            }
            if teams.isEmpty || failed {
                Text("Couldn't get this league's teams. Try again in a little while.")
                    .font(NuvioFont.inter(size: 13)).foregroundStyle(SportsLook.dim)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 8)], spacing: 8) {
                    ForEach(shown) { team in
                        Button { follows.toggle(team) } label: { tile(team) }
                            .buttonStyle(.plain)
                    }
                }
            }
        } else {
            Text("Getting the teams…").font(NuvioFont.inter(size: 13)).foregroundStyle(SportsLook.dim)
            Spacer()
        }
    }

    private func tile(_ team: FollowTeam) -> some View {
        let color = Color(hex: team.color ?? SportsLook.neutral)
        let followed = follows.follows(team)
        return HStack(spacing: 8) {
            AsyncImage(url: team.logo) { $0.resizable().aspectRatio(contentMode: .fit) } placeholder: {
                Circle().fill(color.opacity(0.6))
            }
            .frame(width: 30, height: 30)
            Text(team.displayName).font(NuvioFont.inter(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
            Spacer(minLength: 0)
            if followed { Text("★").foregroundStyle(Color(hex: 0xFFD54A)) }
        }
        .padding(10)
        .background(LinearGradient(colors: [color.opacity(followed ? 0.7 : 0.4), SportsLook.card],
                                   startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(followed ? Color.white : .clear, lineWidth: 2))
    }

    private func select(_ item: SportsLeague) {
        league = item
    }

    private func loadTeams() async {
        teams = nil
        failed = false
        let loaded = await follows.teams(for: league)
        teams = loaded ?? []
        failed = loaded == nil
    }
}

/// Tables (SportsStandings.kt): league chips, the league's standings in
/// its groups (divisions under conferences), the columns the feed fills.
struct StandingsView: View {
    @State private var league = StandingsFeed.leagues.first!
    @State private var standings: Standings?
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(StandingsFeed.leagues) { item in
                        Button { league = item } label: {
                            Text(item.short)
                                .font(NuvioFont.inter(size: 13, weight: item == league ? .semibold : .regular))
                                .foregroundStyle(item == league ? Color.black : .white)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(item == league ? Color.white : SportsLook.cardRaised, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if loading && standings == nil {
                        ProgressView().tint(SportsLook.dim).frame(maxWidth: .infinity)
                    } else if let standings {
                        if let season = standings.season {
                            Text(season).font(NuvioFont.inter(size: 12)).foregroundStyle(SportsLook.dim)
                        }
                        ForEach(standings.groups) { group in
                            table(group, columns: standings.columns)
                        }
                    } else {
                        Text("Couldn't get this table right now.").font(NuvioFont.inter(size: 14)).foregroundStyle(SportsLook.dim)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
        }
        .task(id: league.id) {
            loading = true
            standings = nil
            standings = await StandingsFeed.load(league)
            loading = false
        }
    }

    private func table(_ group: StandingsGroup, columns: [(key: String, label: String)]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(group.parent.map { "\($0) · \(group.name)" } ?? group.name)
                    .font(NuvioFont.inter(size: 13, weight: .bold)).foregroundStyle(.white)
                Spacer()
                ForEach(columns.indices, id: \.self) { index in
                    Text(columns[index].label).font(NuvioFont.inter(size: 10, weight: .bold))
                        .foregroundStyle(SportsLook.dim).frame(width: 44, alignment: .trailing)
                }
            }
            .padding(.vertical, 8)
            ForEach(group.rows) { row in
                HStack(spacing: 8) {
                    Text("\(row.position)").font(NuvioFont.inter(size: 12)).monospacedDigit()
                        .foregroundStyle(SportsLook.dim).frame(width: 22, alignment: .trailing)
                    AsyncImage(url: row.logo) { $0.resizable().aspectRatio(contentMode: .fit) } placeholder: { Color.clear }
                        .frame(width: 22, height: 22)
                    Text(row.name).font(NuvioFont.inter(size: 13, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                    Spacer()
                    ForEach(columns.indices, id: \.self) { index in
                        Text(row.values[columns[index].key] ?? "–").font(NuvioFont.inter(size: 12)).monospacedDigit()
                            .foregroundStyle(.white).frame(width: 44, alignment: .trailing)
                    }
                }
                .padding(.vertical, 5)
            }
        }
        .padding(12)
        .background(SportsLook.card, in: RoundedRectangle(cornerRadius: 14))
    }
}

private extension String {
    /// "Today" -> "today" (reads naturally mid-sentence); dates unchanged.
    var lowercasedIfRelative: String {
        ["Today", "Tomorrow", "Yesterday"].contains(self) ? lowercased() : self
    }
}

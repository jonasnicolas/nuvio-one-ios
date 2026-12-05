import AVKit
import SwiftUI

/// GameCard (SportsDesign.kt): league mark, two team bands with the team
/// colour, logo, name, record and score (losing side dimmed), and a status
/// column with LIVE / FINAL / time and the network. With Hide Scores
/// (SportsSettings) no score, no dimmed loser, and a live game reads
/// "Started 7:30 PM" instead of its clock (cornerStatus, SportsUi.kt).
/// `bellSlot` keeps room on the right for the list's reminder bell.
struct GameCard: View {
    let event: SportsEvent
    var hideScores = false
    var reminded = false
    var bellSlot = false

    var body: some View {
        HStack(spacing: 10) {
            Text(event.league.short)
                .font(NuvioFont.inter(size: 11, weight: .bold))
                .foregroundStyle(SportsLook.dim)
                .frame(width: 48)
            VStack(spacing: 4) {
                let order = event.league.homeFirst ? [event.home, event.away] : [event.away, event.home]
                let sides = order.compactMap { $0 }
                ForEach(sides.indices, id: \.self) { index in
                    teamBand(sides[index])
                }
                if event.home == nil && event.away == nil {
                    Text(event.title).font(NuvioFont.inter(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            statusColumn.frame(width: 118, alignment: .trailing)
            if bellSlot { Color.clear.frame(width: 36, height: 36) }
        }
        .padding(10)
        .background(SportsLook.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func teamBand(_ side: SportsSide) -> some View {
        let loser = !hideScores && event.state == .post && !side.winner
            && (event.home?.winner == true || event.away?.winner == true)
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
            if let score = side.score, !hideScores {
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
                Text(hideScores ? "Started " + event.start.formatted(date: .omitted, time: .shortened) : event.status)
                    .font(NuvioFont.inter(size: 11)).foregroundStyle(.white).lineLimit(2)
                    .multilineTextAlignment(.trailing)
            case .post:
                Text("FINAL").font(NuvioFont.inter(size: 12, weight: .bold)).foregroundStyle(SportsLook.dim)
            case .off:
                Text(event.status).font(NuvioFont.inter(size: 11, weight: .semibold)).foregroundStyle(SportsLook.dim)
            case .pre:
                HStack(spacing: 4) {
                    // The bell badge where the list's bell isn't shown (the game page).
                    if reminded && !bellSlot {
                        Image(systemName: "bell.fill").font(.system(size: 11)).foregroundStyle(Color(hex: 0xFFD54A))
                    }
                    Text(event.start.formatted(date: .omitted, time: .shortened))
                        .font(NuvioFont.inter(size: 14, weight: .semibold)).foregroundStyle(.white)
                }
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

/// The "Remind me" bell on an upcoming game card: outlined when off, a
/// filled white badge when set; tap again to cancel.
struct ReminderBell: View {
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: on ? "bell.fill" : "bell")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(on ? Color.black : .white)
                .frame(width: 36, height: 36)
                .background(on ? Color.white : SportsLook.cardRaised, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "Reminder set" : "Remind me")
    }
}

/// A short message at the bottom (the source's LiveTvNotice).
struct SportsNotice: View {
    let text: String?

    var body: some View {
        if let text {
            Text(text.localized)
                .font(NuvioFont.inter(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color(hex: 0x111114, alpha: 0.92), in: Capsule())
                .padding(.bottom, 28)
                .padding(.horizontal, 20)
                .allowsHitTesting(false)
        }
    }
}

/// A highlight that isn't on YouTube (ESPN, NHL, MLB): plays in AVPlayer.
struct SportsClip: Identifiable {
    let id = UUID()
    let url: URL
}

/// The game page (SportsScreen.kt's game page): matchup, networks, Remind
/// me, each team's pre-game numbers (SportsPreGame.kt), "WATCH ON YOUR
/// CHANNELS", official and YouTube highlights once it's over
/// (SportsHighlights.kt), the scoring plays, and the panels of
/// SportsGameExtras.kt. Live games are asked again every 30 s; Score
/// Delay and Hide Scores apply throughout.
struct GameSheet: View {
    let event: SportsEvent
    @ObservedObject private var store = SportsStore.shared
    @ObservedObject private var settings = SportsSettings.shared
    @ObservedObject private var reminders = SportsReminders.shared
    @State private var playing: LivePlayback?
    @State private var youtube: VideoItem?
    @State private var clip: SportsClip?
    @State private var summary: GameSummary?
    @State private var standings: Standings?
    @State private var videos: [SportsVideo]?
    @State private var notice: String?
    @Environment(\.dismiss) private var dismiss

    init(event: SportsEvent) {
        self.event = event
    }

    /// The newest version of the game (Score Delay applied).
    private var game: SportsEvent { store.event(id: event.id) ?? event }

    var body: some View {
        let game = self.game
        let matches = SportsMatcher.match(game, channels: LiveTVStore.shared.channels)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GameCard(event: game, hideScores: settings.hideScores, reminded: reminders.isReminded(game))
                    headerLine(game)
                    if game.state == .pre && game.start > Date() { remindButton(game) }
                    preGameSection(game)
                    channelsSection(game, matches: matches)
                    if game.state == .post { highlightsSection }
                    if game.state != .pre { scoringSection(game) }
                    GameExtrasPanels(event: game, extras: currentExtras(game), hideScores: settings.hideScores)
                }
                .padding(20)
                .padding(.bottom, 30)
            }
            .fullScreenCover(item: $playing) { playback in
                LiveTVPlayerView(channels: playback.channels, index: playback.index)
            }
            .background(NuvioTheme.background)
            .navigationTitle(game.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task(id: "\(game.id)|\(game.state.rawValue)") { await refresh() }
            .overlay(alignment: .bottom) { SportsNotice(text: notice) }
        }
        .fullScreenCover(item: $youtube) { item in
            PlaybackScreen(item: item)
        }
        .background(Color.clear.fullScreenCover(item: $clip) { item in
            SportsClipPlayer(url: item.url)
        })
    }

    // MARK: - Loading

    /// The summary (and, before the game, the league table for each team's
    /// place; after it, the highlights); again every 30 s while it's live.
    private func refresh() async {
        while !Task.isCancelled {
            let current = game
            if let loaded = await SportsGameDetails.shared.summary(for: current) { summary = loaded }
            if current.state == .pre, !settings.hideScores, standings == nil,
               StandingsFeed.leagues.contains(current.league) {
                standings = await StandingsFeed.load(current.league)
            }
            if current.state == .post, videos == nil {
                videos = await SportsHighlights.load(current, espn: summary?.videos ?? [])
            }
            guard current.state == .live else { return }
            try? await Task.sleep(nanoseconds: 30_000_000_000)
        }
    }

    private func currentExtras(_ game: SportsEvent) -> GameExtras? {
        guard let summary else { return nil }
        return SportsGameDetails.shared.extras(summary, event: game)
    }

    // MARK: - Header

    private func headerLine(_ game: SportsEvent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !game.broadcasts.isEmpty {
                Text("On " + game.broadcasts.prefix(4).joined(separator: ", "))
                    .font(NuvioFont.inter(size: 13)).foregroundStyle(SportsLook.dim)
            }
            if game.state == .pre {
                Text(game.start.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).hour().minute())
                     + " · " + Self.countdown(to: game.start))
                    .font(NuvioFont.inter(size: 13)).foregroundStyle(SportsLook.dim)
            }
        }
    }

    /// countdownLabel (SportsPreGame.kt): "in 1 day 16 h", "in 5 h 20", "in 12 min".
    static func countdown(to start: Date, now: Date = Date()) -> String {
        let minutes = Int(start.timeIntervalSince(now) / 60)
        if minutes <= 0 { return "Starting" }
        if minutes < 60 { return "in \(minutes) min" }
        if minutes < 24 * 60 { return "in \(minutes / 60) h \(minutes % 60)" }
        let days = minutes / (24 * 60)
        let hours = (minutes % (24 * 60)) / 60
        return "in \(days) day\(days == 1 ? "" : "s")" + (hours > 0 ? " \(hours) h" : "")
    }

    private func remindButton(_ game: SportsEvent) -> some View {
        let on = reminders.isReminded(game)
        return Button {
            Task {
                let message = await reminders.toggle(game)
                notice = message
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if notice == message { notice = nil }
            }
        } label: {
            Label(on ? "Reminder set" : "Remind me", systemImage: on ? "bell.fill" : "bell")
                .font(NuvioFont.inter(size: 14, weight: .semibold))
                .foregroundStyle(on ? Color.black : .white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(on ? Color.white : SportsLook.cardRaised, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Before it starts (SportsPreGame.kt)

    @ViewBuilder
    private func preGameSection(_ game: SportsEvent) -> some View {
        let extras = currentExtras(game)
        let order = game.league.homeFirst ? [game.home, game.away] : [game.away, game.home]
        let sides = order.compactMap { $0 }
        if game.state == .pre, !settings.hideScores, sides.count == 2 {
            let rows = sides.map { preGameTeam($0, extras: extras) }
            if rows.contains(where: { !$0.isEmpty }) || extras?.meetings.isEmpty == false {
                VStack(alignment: .leading, spacing: 8) {
                    SportsPanelTitle(text: "BEFORE THE GAME")
                    ForEach(rows.indices, id: \.self) { index in
                        preGameRow(sides[index], rows[index])
                    }
                    if let meeting = extras?.meetings.first {
                        let month = meeting.date.map { $0.formatted(.dateTime.month(.abbreviated)) }
                        Text("Last met " + meeting.text + (month.map { " · \($0)" } ?? ""))
                            .font(NuvioFont.inter(size: 12)).foregroundStyle(SportsLook.dim)
                    }
                }
                .sportsPanel()
            }
        }
    }

    /// PreGameTeam: league place, last five, chance of winning.
    private struct PreGameTeam {
        let place: Int?
        let form: String?
        let win: Double?
        var isEmpty: Bool { place == nil && (form ?? "").isEmpty && win == nil }
    }

    private func preGameTeam(_ side: SportsSide, extras: GameExtras?) -> PreGameTeam {
        var place: Int?
        if let id = side.team.id, let standings {
            for group in standings.groups {
                if let row = group.rows.first(where: { $0.id == id }) { place = row.position; break }
            }
        }
        let formRow = extras?.form.first { $0.teamId == side.team.id || $0.team.caseInsensitiveCompare(side.team.name) == .orderedSame }
        let form = formRow.map { row in String(row.results.map { $0.prefix(1) }.joined().suffix(5)).uppercased() }
        let win = side.home ? extras?.homeWin : extras?.awayWin
        return PreGameTeam(place: place, form: form, win: win)
    }

    private func preGameRow(_ side: SportsSide, _ numbers: PreGameTeam) -> some View {
        HStack(spacing: 16) {
            Text(side.team.name).font(NuvioFont.inter(size: 14, weight: .bold)).foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let place = numbers.place {
                labeledNumber("TABLE", Self.ordinal(place))
            }
            if let form = numbers.form, !form.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    SportsPanelTitle(text: "FORM")
                    FormSquares(results: form.map { String($0) }, size: 14, letters: false)
                }
            }
            if let win = numbers.win {
                labeledNumber("WIN", "\(Int(win.rounded()))%")
            }
        }
    }

    private func labeledNumber(_ label: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            SportsPanelTitle(text: label)
            Text(value).font(NuvioFont.inter(size: 17, weight: .black)).foregroundStyle(.white)
        }
    }

    /// 1st, 2nd, 3rd, 4th, 11th, 21st.
    static func ordinal(_ number: Int) -> String {
        let tens = number % 100
        if (11...13).contains(tens) { return "\(number)th" }
        switch number % 10 {
        case 1: return "\(number)st"
        case 2: return "\(number)nd"
        case 3: return "\(number)rd"
        default: return "\(number)th"
        }
    }

    // MARK: - Channels

    private func channelsSection(_ game: SportsEvent, matches: [SportsMatcher.Match]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SportsPanelTitle(text: "WATCH ON YOUR CHANNELS")
            if matches.isEmpty {
                Text(LiveTVStore.shared.channels.isEmpty
                     ? "Add a playlist in Live TV settings to watch games from here."
                     : "No channel found for \(game.title).")
                    .font(NuvioFont.inter(size: 13)).foregroundStyle(SportsLook.dim)
            }
            ForEach(matches.indices, id: \.self) { index in
                let match = matches[index]
                Button {
                    playing = LivePlayback(channels: matches.map { $0.channel }, index: index)
                } label: {
                    HStack {
                        AsyncImage(url: match.channel.logo) { image in
                            image.resizable().aspectRatio(contentMode: .fit)
                        } placeholder: { Color.clear }
                        .frame(width: 48, height: 28)
                        VStack(alignment: .leading) {
                            Text(match.channel.name).font(NuvioFont.inter(size: 14, weight: .medium)).foregroundStyle(.white)
                            if let now = EPGStore.shared.now(for: match.channel) {
                                Text(now.title).font(NuvioFont.inter(size: 11)).foregroundStyle(SportsLook.dim).lineLimit(1)
                            }
                        }
                        Spacer()
                        if match.sure {
                            Text("Best match").font(NuvioFont.inter(size: 10, weight: .bold)).foregroundStyle(.black)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.white, in: Capsule())
                        }
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .sportsPanel()
    }

    // MARK: - Highlights (SportsHighlights.kt)

    private var highlightsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SportsPanelTitle(text: "OFFICIAL & YOUTUBE")
            if let videos {
                if videos.isEmpty {
                    Text("No official highlights for this game yet.")
                        .font(NuvioFont.inter(size: 13)).foregroundStyle(SportsLook.dim)
                }
                ForEach(videos) { video in
                    Button { play(video) } label: { videoRow(video) }
                        .buttonStyle(.plain)
                }
            } else {
                Text("Finding highlights…").font(NuvioFont.inter(size: 13)).foregroundStyle(SportsLook.dim)
            }
        }
        .sportsPanel()
    }

    private func videoRow(_ video: SportsVideo) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(SportsLook.cardRaised)
                if let thumbnail = video.thumbnail {
                    AsyncImage(url: thumbnail) { image in
                        image.resizable().aspectRatio(contentMode: .fill)
                    } placeholder: { Color.clear }
                }
                Image(systemName: "play.fill").font(.system(size: 14)).foregroundStyle(.white)
                    .shadow(radius: 3)
            }
            .frame(width: 96, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                Text(video.title).font(NuvioFont.inter(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Text(video.detail).font(NuvioFont.inter(size: 11)).foregroundStyle(SportsLook.dim)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    /// YouTube highlights play in OneTube's player; the others (NHL links
    /// resolved first) in AVPlayer.
    private func play(_ video: SportsVideo) {
        if let id = video.youtubeId {
            youtube = VideoItem(id: id, title: video.title, channel: video.source, thumbnailURL: video.thumbnail,
                                durationText: nil, viewCountText: nil, isLive: false)
            return
        }
        Task {
            if let url = await SportsHighlights.playableURL(video) {
                clip = SportsClip(url: url)
            } else {
                notice = "Couldn't play this video right now."
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                notice = nil
            }
        }
    }

    // MARK: - Scoring

    @ViewBuilder
    private func scoringSection(_ game: SportsEvent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SportsPanelTitle(text: "SCORING")
            if settings.hideScores {
                Text("Scores are hidden (Sports settings).").font(NuvioFont.inter(size: 13)).foregroundStyle(SportsLook.dim)
            } else {
                let plays = summary.map { SportsGameDetails.shared.scoringPlays($0, event: game) } ?? []
                if plays.isEmpty {
                    Text("No scoring yet").font(NuvioFont.inter(size: 13)).foregroundStyle(SportsLook.dim)
                }
                ForEach(plays.indices, id: \.self) { index in
                    playRow(plays[index], homeFirst: game.league.homeFirst)
                }
            }
        }
        .sportsPanel()
    }

    /// PlayRow (SportsScreen.kt): clock, team, what happened, the score after it.
    private func playRow(_ play: ScoringPlay, homeFirst: Bool) -> some View {
        HStack(spacing: 8) {
            Text(play.clock).font(NuvioFont.inter(size: 11, weight: .bold)).foregroundStyle(SportsLook.dim)
                .frame(width: 70, alignment: .leading)
            if let team = play.teamAbbr {
                Text(team).font(NuvioFont.inter(size: 12, weight: .black)).foregroundStyle(.white)
            }
            Text(play.text).font(NuvioFont.inter(size: 12)).foregroundStyle(.white).lineLimit(2)
            Spacer(minLength: 4)
            if let away = play.awayScore, let home = play.homeScore {
                Text(homeFirst ? "\(home) – \(away)" : "\(away) – \(home)")
                    .font(NuvioFont.inter(size: 12, weight: .black)).monospacedDigit().foregroundStyle(.white)
            }
        }
        .padding(.vertical, 4)
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
    }
}

// MARK: - Extras panels (SportsGameExtras.kt)

/// The panels for a game, most useful first: before it starts (or with
/// Hide Scores: nothing that gives the result away) form and earlier
/// meetings, match info (odds only with scores shown) and the table; once
/// it's on, team stats, top performers (or line-ups), win probability,
/// then the table, match info and form. The TV shows three; the iPad page
/// scrolls, so every panel ESPN has is shown, two to a row when there's room.
struct GameExtrasPanels: View {
    let event: SportsEvent
    let extras: GameExtras?
    let hideScores: Bool

    private enum Panel: Hashable { case form, info, table, stats, leaders, lineups, chance }

    private var panels: [Panel] {
        guard let x = extras else { return [] }
        let form: Panel? = (!x.form.isEmpty || !x.meetings.isEmpty) ? .form : nil
        let info: Panel? = (x.hasMatchInfo || (x.hasOdds && !hideScores)) ? .info : nil
        let table: Panel? = x.table.isEmpty ? nil : .table
        if event.state == .pre || hideScores {
            return [form, info, table].compactMap { $0 }
        }
        var out: [Panel] = []
        if !x.stats.isEmpty { out.append(.stats) }
        if !x.performers.isEmpty {
            out.append(.leaders)
        } else if !x.lineups.isEmpty {
            out.append(.lineups)
        }
        if x.winHistory.count >= 2 || x.hasOdds { out.append(.chance) }
        out += [table, info, form].compactMap { $0 }
        return out
    }

    private var awayColor: Color { Color(hex: event.away?.team.color ?? 0x5B8DEF) }
    private var homeColor: Color { Color(hex: event.home?.team.color ?? 0xE5484D) }

    var body: some View {
        if let x = extras, !panels.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                ForEach(panels, id: \.self) { panel in
                    content(panel, x)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .sportsPanel()
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ panel: Panel, _ x: GameExtras) -> some View {
        switch panel {
        case .form: formPanel(x)
        case .info: infoPanel(x)
        case .table: tablePanel(x)
        case .stats: statsPanel(x)
        case .leaders: leadersPanel(x)
        case .lineups: lineupsPanel(x)
        case .chance: chancePanel(x)
        }
    }

    // ---- before it starts

    private func formPanel(_ x: GameExtras) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !x.form.isEmpty {
                SportsPanelTitle(text: "FORM · LAST FIVE")
                ForEach(x.form.indices, id: \.self) { index in
                    let row = x.form[index]
                    HStack(spacing: 8) {
                        Text(row.team).font(NuvioFont.inter(size: 12, weight: .heavy)).foregroundStyle(.white)
                            .lineLimit(1).frame(width: 110, alignment: .leading)
                        FormSquares(results: row.results, size: 18, letters: true)
                    }
                }
            }
            if !x.meetings.isEmpty {
                SportsPanelTitle(text: "LAST MEETINGS").padding(.top, x.form.isEmpty ? 0 : 6)
                ForEach(x.meetings.indices, id: \.self) { index in
                    let meeting = x.meetings[index]
                    HStack(alignment: .top, spacing: 8) {
                        Text(meeting.date.map { $0.formatted(.dateTime.month(.abbreviated).year()) } ?? "")
                            .font(NuvioFont.inter(size: 11)).foregroundStyle(SportsLook.dim)
                            .frame(width: 70, alignment: .leading)
                        Text(meeting.text).font(NuvioFont.inter(size: 11, weight: .bold)).foregroundStyle(.white)
                    }
                }
            }
        }
    }

    private func infoPanel(_ x: GameExtras) -> some View {
        let us = Locale.current.measurementSystem == .us
        var lines: [String] = []
        let place = [x.venue, x.city].compactMap { $0 }.joined(separator: ", ")
        if !place.isEmpty { lines.append(place) }
        if let tempF = x.tempF {
            let temperature = us ? "\(tempF)°F" : "\(Int((Double(tempF - 32) / 1.8).rounded()))°C"
            lines.append([x.conditions, temperature].compactMap { $0 }.joined(separator: " · "))
        }
        if let referee = x.referee { lines.append("Referee: \(referee)") }
        if let attendance = x.attendance { lines.append("Attendance: \(attendance.formatted())") }
        return VStack(alignment: .leading, spacing: 3) {
            if x.hasMatchInfo {
                SportsPanelTitle(text: "MATCH INFO")
                ForEach(lines.indices, id: \.self) { index in
                    Text(lines[index])
                        .font(NuvioFont.inter(size: 12, weight: index == 0 ? .bold : .regular))
                        .foregroundStyle(index == 0 ? Color.white : Color(hex: 0xC9CCD6))
                        .lineLimit(1)
                }
            }
            if !hideScores && x.hasOdds {
                SportsPanelTitle(text: "WIN PROBABILITY").padding(.top, x.hasMatchInfo ? 8 : 0)
                chanceBar(x)
            }
        }
    }

    private func tablePanel(_ x: GameExtras) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            SportsPanelTitle(text: (x.tableTitle ?? "TABLE").uppercased())
            HStack(spacing: 0) {
                Spacer().frame(width: 26)
                Spacer()
                ForEach(x.tableHead.indices, id: \.self) { index in
                    Text(x.tableHead[index]).font(NuvioFont.inter(size: 9, weight: .black)).foregroundStyle(SportsLook.dim)
                        .frame(width: 40, alignment: .trailing)
                }
            }
            ForEach(x.table.indices, id: \.self) { index in
                let row = x.table[index]
                let ink = row.mine ? Color.white : Color(hex: 0xC9CCD6)
                let weight: Font.Weight = row.mine ? .heavy : .regular
                HStack(spacing: 0) {
                    Text(row.pos).font(NuvioFont.inter(size: 11)).foregroundStyle(SportsLook.dim)
                        .frame(width: 26, alignment: .leading)
                    Text(row.team).font(NuvioFont.inter(size: 11, weight: weight)).foregroundStyle(ink).lineLimit(1)
                    Spacer(minLength: 4)
                    ForEach([row.a, row.b, row.c].indices, id: \.self) { column in
                        Text([row.a, row.b, row.c][column]).font(NuvioFont.inter(size: 11, weight: weight))
                            .monospacedDigit().foregroundStyle(ink)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(row.mine ? Color.white.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            }
        }
    }

    // ---- while it's on, and after

    private func statsPanel(_ x: GameExtras) -> some View {
        // In the order the page shows the teams (home first for football).
        let homeFirst = event.league.homeFirst
        return VStack(alignment: .leading, spacing: 6) {
            SportsPanelTitle(text: "TEAM STATS")
            ForEach(x.stats.indices, id: \.self) { index in
                let stat = x.stats[index]
                let leftText = homeFirst ? stat.home : stat.away
                let rightText = homeFirst ? stat.away : stat.home
                let left = (homeFirst ? stat.homeValue : stat.awayValue) ?? 0
                let right = (homeFirst ? stat.awayValue : stat.homeValue) ?? 0
                let total = left + right
                let share = total > 0 ? min(0.97, max(0.03, left / total)) : 0.5
                VStack(spacing: 3) {
                    HStack {
                        Text(leftText).font(NuvioFont.inter(size: 12, weight: .heavy)).foregroundStyle(.white)
                        Spacer()
                        Text(stat.label).font(NuvioFont.inter(size: 9, weight: .bold)).foregroundStyle(SportsLook.dim)
                            .lineLimit(1)
                        Spacer()
                        Text(rightText).font(NuvioFont.inter(size: 12, weight: .heavy)).foregroundStyle(.white)
                    }
                    GeometryReader { proxy in
                        HStack(spacing: 3) {
                            Capsule().fill(homeFirst ? homeColor : awayColor)
                                .frame(width: max(0, (proxy.size.width - 3) * share))
                            Capsule().fill(homeFirst ? awayColor : homeColor)
                        }
                    }
                    .frame(height: 5)
                }
            }
        }
    }

    private func leadersPanel(_ x: GameExtras) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SportsPanelTitle(text: "TOP PERFORMERS")
            ForEach(x.performers.indices, id: \.self) { index in
                let performer = x.performers[index]
                HStack(spacing: 8) {
                    Text(performer.category).font(NuvioFont.inter(size: 9, weight: .black)).foregroundStyle(SportsLook.dim)
                        .lineLimit(1).frame(width: 76, alignment: .leading)
                    Circle().fill(performer.teamId != nil && performer.teamId == event.home?.team.id ? homeColor : awayColor)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(performer.name).font(NuvioFont.inter(size: 12, weight: .heavy)).foregroundStyle(.white).lineLimit(1)
                        Text(performer.line).font(NuvioFont.inter(size: 10)).foregroundStyle(Color(hex: 0xC9CCD6)).lineLimit(1)
                    }
                }
            }
        }
    }

    private func lineupsPanel(_ x: GameExtras) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SportsPanelTitle(text: "LINE-UPS")
            HStack(alignment: .top, spacing: 10) {
                ForEach(x.lineups.indices, id: \.self) { index in
                    let lineup = x.lineups[index]
                    VStack(alignment: .leading, spacing: 2) {
                        Text([lineup.team, lineup.formation].compactMap { $0 }.joined(separator: " · "))
                            .font(NuvioFont.inter(size: 11, weight: .heavy)).foregroundStyle(.white).lineLimit(1)
                        ForEach(Array(lineup.players.prefix(11)), id: \.self) { player in
                            Text(player).font(NuvioFont.inter(size: 10)).foregroundStyle(Color(hex: 0xC9CCD6)).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func chancePanel(_ x: GameExtras) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SportsPanelTitle(text: "WIN PROBABILITY")
            if let home = x.homeWin, let away = x.awayWin {
                let leader = (home >= away ? event.home : event.away)?.team.name ?? ""
                Text("\(leader) \(Int(max(home, away).rounded()))%")
                    .font(NuvioFont.inter(size: 16, weight: .black)).foregroundStyle(.white)
            }
            if x.winHistory.count >= 2 {
                winChart(x.winHistory).frame(height: 56)
                HStack {
                    SportsPanelTitle(text: "START")
                    Spacer()
                    SportsPanelTitle(text: event.state == .live ? "NOW" : "END")
                }
            } else if x.hasOdds {
                chanceBar(x)
            }
            if let attendance = x.attendance {
                Text([x.venue, "attendance \(attendance.formatted())"].compactMap { $0 }.joined(separator: " · "))
                    .font(NuvioFont.inter(size: 11)).foregroundStyle(Color(hex: 0xC9CCD6)).lineLimit(1)
            }
        }
    }

    /// The home team's chance through the game: up is home, down is away,
    /// the dashed middle is even.
    private func winChart(_ history: [Double]) -> some View {
        let lineColor = (history.last ?? 0.5) >= 0.5 ? homeColor : awayColor
        return GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: height / 2))
                    path.addLine(to: CGPoint(x: width, y: height / 2))
                }
                .stroke(Color.white.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                Path { path in
                    for index in history.indices {
                        let point = CGPoint(x: width * CGFloat(index) / CGFloat(history.count - 1),
                                            y: height * CGFloat(1 - min(1, max(0, history[index]))))
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
                .stroke(lineColor, lineWidth: 2)
            }
        }
    }

    private struct ChancePart {
        let value: Double
        let color: Color
        let label: String
    }

    /// "58% · 24% · 18%" as one bar in the teams' colours (home team first
    /// for football).
    private func chanceBar(_ x: GameExtras) -> some View {
        let home = ChancePart(value: x.homeWin ?? 0, color: homeColor, label: event.home?.team.abbreviation ?? "HOME")
        let away = ChancePart(value: x.awayWin ?? 0, color: awayColor, label: event.away?.team.abbreviation ?? "AWAY")
        var parts = event.league.homeFirst ? [home, away] : [away, home]
        if let draw = x.draw { parts.insert(ChancePart(value: draw, color: Color(hex: 0x5A5F6E), label: "DRAW"), at: 1) }
        parts = parts.filter { $0.value > 0.5 }
        let total = max(1.0, parts.reduce(0.0) { $0 + $1.value })
        return VStack(spacing: 3) {
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ForEach(parts.indices, id: \.self) { index in
                        let part = parts[index]
                        ZStack {
                            part.color
                            if part.value >= 12 {
                                Text("\(Int(part.value.rounded()))%")
                                    .font(NuvioFont.inter(size: 9, weight: .black)).foregroundStyle(.white)
                            }
                        }
                        .frame(width: proxy.size.width * CGFloat(part.value / total))
                    }
                }
            }
            .frame(height: 18)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            HStack {
                ForEach(parts.indices, id: \.self) { index in
                    if index > 0 { Spacer() }
                    SportsPanelTitle(text: parts[index].label.uppercased())
                }
            }
        }
    }
}

/// W / L / D squares (FormPanel, FormSquare).
struct FormSquares: View {
    let results: [String]
    let size: CGFloat
    let letters: Bool

    var body: some View {
        HStack(spacing: 3) {
            ForEach(results.indices, id: \.self) { index in
                let result = results[index]
                ZStack {
                    RoundedRectangle(cornerRadius: 3).fill(Self.color(result))
                    if letters {
                        Text(result).font(NuvioFont.inter(size: 9, weight: .black)).foregroundStyle(.white)
                    }
                }
                .frame(width: size, height: size)
            }
        }
    }

    static func color(_ result: String) -> Color {
        switch result {
        case "W": return Color(hex: 0x2E9E5B)
        case "L": return Color(hex: 0xC0392B)
        default: return Color(hex: 0x5A5F6E)
        }
    }
}

/// PanelTitle (SportsGameExtras.kt): small, dim, black weight.
struct SportsPanelTitle: View {
    let text: String

    var body: some View {
        Text(text.localized).font(NuvioFont.inter(size: 10, weight: .black)).tracking(0.8).foregroundStyle(SportsLook.dim)
    }
}

private extension View {
    /// A panel's frame on the game page.
    func sportsPanel() -> some View {
        padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SportsLook.card, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// An official highlight (ESPN, NHL or MLB stream) in AVPlayer.
struct SportsClipPlayer: View {
    let url: URL
    @State private var player = AVPlayer()
    @Environment(\.dismiss) private var dismiss

    init(url: URL) {
        self.url = url
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            VideoPlayer(player: player).ignoresSafeArea()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Color.black.opacity(0.55), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(20)
            .accessibilityLabel("Close")
        }
        .onAppear {
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
            player.play()
        }
        .onDisappear { player.pause() }
    }
}

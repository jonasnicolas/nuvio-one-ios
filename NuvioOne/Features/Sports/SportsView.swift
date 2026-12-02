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
    @State private var league: String?
    @State private var selected: SportsEvent?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Sports").font(NuvioFont.inter(size: 26, weight: .black)).foregroundStyle(.white)
                    Spacer()
                    if store.isLoading { ProgressView().tint(SportsLook.dim) }
                }
                .padding(.horizontal, 20)
                dayTabs
                leagueChips
                content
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

    private var leagueChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                let liveCount = store.events.filter { $0.state == .live }.count
                chip(liveCount > 0 ? "All Events · \(liveCount) live" : "All Events", selected: league == nil) { league = nil }
                ForEach(SportsCatalog.leagues.filter { item in store.events.contains { $0.league == item } }) { item in
                    chip(item.short, selected: league == item.id) { league = item.id }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    @ViewBuilder
    private var content: some View {
        let events = store.events.filter { league == nil || $0.league.id == league }
        if events.isEmpty {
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
                    section("● LIVE NOW", events.filter { $0.state == .live }, red: true)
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

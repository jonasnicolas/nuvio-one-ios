import Foundation

/// Score Delay (SportsScoreDelay.kt): IPTV streams run behind the live
/// feed, so a goal could show in the app before it happened on screen.
/// Every change to a game (score, clock, period, "Final") is kept with the
/// time it arrived, and the app shows the version from `delay` ago.
/// Everything else about the game (channels, times, networks) is always the
/// newest. Games far from now (not live, not about to start, not finished
/// in the last 12 hours) are never held back.
final class SportsScoreDelay {
    /// Choices in Sports settings, in seconds.
    static let choices = [0, 15, 30, 60, 120, 180, 300]

    static func label(_ seconds: Int) -> String {
        if seconds <= 0 { return "Off" }
        if seconds < 60 { return "\(seconds) seconds" }
        if seconds == 60 { return "1 minute" }
        return "\(seconds / 60) minutes"
    }

    private struct Snap {
        let at: Date
        let event: SportsEvent
    }

    /// The parts of a game the delay holds back.
    private struct LiveParts: Equatable {
        let state: SportsEvent.State
        let status: String
        let away: SportsSide?
        let home: SportsSide?
    }

    private static func parts(_ event: SportsEvent) -> LiveParts {
        LiveParts(state: event.state, status: event.status, away: event.away, home: event.home)
    }

    /// Event id -> its versions, oldest first.
    private var history: [String: [Snap]] = [:]

    /// When the next held-back change is due to show (nil: nothing waiting).
    private(set) var nextChangeAt: Date?

    /// Records `raw` (the newest data) and returns what to show with
    /// `delay` seconds. Off (0): `raw` unchanged, and the history is
    /// dropped. A game seen for the first time shows as it is.
    func apply(_ raw: [SportsEvent], delay: TimeInterval, now: Date = Date()) -> [SportsEvent] {
        guard delay > 0 else {
            history.removeAll()
            nextChangeAt = nil
            return raw
        }
        var seen = Set<String>()
        var next: Date?
        var out: [SportsEvent] = []
        out.reserveCapacity(raw.count)
        let cutoff = now.addingTimeInterval(-delay)
        for event in raw {
            guard Self.tracked(event, now: now) else { out.append(event); continue }
            seen.insert(event.id)
            var list = history[event.id] ?? []
            let newest = Self.parts(event)
            if let last = list.last {
                if Self.parts(last.event) != newest { list.append(Snap(at: now, event: event)) }
            } else {
                list.append(Snap(at: now, event: event))
            }
            // The newest version old enough to show; older ones aren't needed any more.
            while list.count > 1 && list[1].at <= cutoff { list.removeFirst() }
            if list.count > 1 {
                let due = list[1].at.addingTimeInterval(delay)
                next = min(next ?? due, due)
            }
            history[event.id] = list
            let pick = list[0].event
            out.append(Self.parts(pick) == newest ? event : event.withLiveParts(from: pick))
        }
        history = history.filter { seen.contains($0.key) }
        nextChangeAt = next
        return out
    }

    /// Games live now, about to start, or finished in the last few hours.
    private static func tracked(_ event: SportsEvent, now: Date) -> Bool {
        switch event.state {
        case .live: return true
        case .pre: return event.start <= now.addingTimeInterval(30 * 60)
        case .post: return event.start >= now.addingTimeInterval(-12 * 60 * 60)
        case .off: return false
        }
    }

    /// The scoring plays the delayed score has reached: a play whose score
    /// is past what's shown waits. Plays without a score are kept when the
    /// game shows any score at all.
    static func playsUpTo(_ plays: [ScoringPlay], event: SportsEvent) -> [ScoringPlay] {
        if event.state == .pre { return [] }
        guard let away = event.away?.score.flatMap({ Double($0) }),
              let home = event.home?.score.flatMap({ Double($0) }) else { return plays }
        return plays.filter { play in
            let playAway = play.awayScore.flatMap { Double($0) }
            let playHome = play.homeScore.flatMap { Double($0) }
            return (playAway == nil || playAway! <= away) && (playHome == nil || playHome! <= home)
        }
    }
}

extension SportsEvent {
    /// This game with the held-back parts (state, status, sides) of an
    /// older version (the source's ev.copy in SportsScoreDelay.apply).
    func withLiveParts(from older: SportsEvent) -> SportsEvent {
        SportsEvent(id: id, league: league, start: start, state: older.state, status: older.status,
                    title: title, away: older.away, home: older.home, broadcasts: broadcasts)
    }
}

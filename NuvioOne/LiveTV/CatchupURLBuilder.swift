import Foundation

/// Builds archive (catch-up) URLs for the common provider formats:
/// default / append (template in catchup-source), shift, flussonic and
/// xtream codes. Port of data/CatchupUrlBuilder.kt; times are epoch
/// milliseconds like the source.
enum CatchupURLBuilder {

    /// CatchupUrlBuilder.isAvailable(channel, program, now). Stalker portal
    /// archives are not ported, so Stalker channels never offer catch-up.
    static func isAvailable(_ channel: LiveChannel, _ program: EPGProgram, now: Date = Date()) -> Bool {
        guard channel.stalkerRef == nil, !channel.url.isEmpty else { return false }
        return isAvailable(channel.catchup, programStartMs: ms(program.start), nowMs: ms(now))
    }

    static func isAvailable(_ catchup: CatchupInfo?, programStartMs: Int64, nowMs: Int64) -> Bool {
        guard let catchup else { return false }
        if programStartMs >= nowMs { return false }
        let maxAgeMs = Int64(max(catchup.days, 1)) * 24 * 60 * 60 * 1000
        return nowMs - programStartMs <= maxAgeMs
    }

    static func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

    /// - Parameters:
    ///   - preferHls: Xtream: ask for HLS (.m3u8) instead of TS.
    ///   - serverTimezone: Xtream: the server's time zone (catch-up times are in server time).
    static func build(liveUrl: String, catchup: CatchupInfo, startMs: Int64, stopMs: Int64,
                      nowMs: Int64, preferHls: Bool = false, serverTimezone: String? = nil) -> String? {
        // "catchup-correction": the playlist's own time fix for this channel, in hours.
        let correctionMs = Int64(catchup.correctionHours * 3_600_000)
        let startMsC = startMs + correctionMs
        let start = startMsC / 1000
        let end = (stopMs + correctionMs) / 1000
        let now = nowMs / 1000
        let duration = max(end - start, 60)
        // Xtream-style links (server/user/pass/id) whose playlist doesn't say which kind of
        // catch-up: they use Xtream's /timeshift/ links, like TiviMate assumes.
        let xtreamGuess = { xtream(liveUrl, startMs: startMsC, duration: duration, preferHls: preferHls, serverTimezone: serverTimezone) }
        // Playlists with their own catch-up link (catchup-source): the times written in it go
        // by the server's clock when it's known, like the links built here.
        let zone = resolveZone(serverTimezone)
        let fillIn = { (template: String) -> String in
            fill(template, start: start, end: end, now: now, duration: duration, serverZone: zone)
        }
        let source = catchup.source ?? ""
        switch catchup.type {
        case "append":
            return catchup.source.map { liveUrl + fillIn($0) }
        case "default":
            if source.trimmingCharacters(in: .whitespaces).isEmpty {
                return xtreamGuess() ?? shift(liveUrl, start: start, now: now)
            }
            if source.lowercased().hasPrefix("http") { return fillIn(source) }
            return liveUrl + fillIn(source)
        case "shift", "timeshift":
            if source.trimmingCharacters(in: .whitespaces).isEmpty {
                return xtreamGuess() ?? shift(liveUrl, start: start, now: now)
            }
            return shift(liveUrl, start: start, now: now)
        case "flussonic", "flussonic-hls", "flussonic-ts", "fs":
            return flussonic(liveUrl, start: start, duration: duration)
        case "xc", "xtream":
            return xtream(liveUrl, startMs: startMsC, duration: duration, preferHls: preferHls, serverTimezone: serverTimezone)
        default:
            return catchup.source.map { fillIn($0) }
        }
    }

    private static func shift(_ url: String, start: Int64, now: Int64) -> String {
        let separator = url.contains("?") ? "&" : "?"
        return "\(url)\(separator)utc=\(start)&lutc=\(now)"
    }

    private static let flussonicURL = regex(#"^(https?://[^/]+)/(.*)/([^/?]*)(\?.*)?$"#)

    private static func flussonic(_ url: String, start: Int64, duration: Int64) -> String? {
        guard let groups = firstMatch(flussonicURL, url) else { return nil }
        let host = groups[1], stream = groups[2], file = groups[3], query = groups[4]
        if file.hasSuffix(".m3u8") || file.isEmpty {
            var base = file.hasSuffix(".m3u8") ? String(file.dropLast(".m3u8".count)) : file
            if base.isEmpty { base = "index" }
            return "\(host)/\(stream)/\(base)-\(start)-\(duration).m3u8\(query)"
        }
        return "\(host)/\(stream)/timeshift_abs-\(start).ts\(query)"
    }

    /// http://host:port/(live/)?user/pass/id(.ext)
    private static let xtreamLiveURL = regex(#"^(https?://[^/]+)/(?:live/)?([^/]+)/([^/]+)/(\d+)(\.[a-z0-9]+)?(\?.*)?$"#, caseInsensitive: true)

    private static func xtream(_ url: String, startMs: Int64, duration: Int64, preferHls: Bool, serverTimezone: String?) -> String? {
        guard let groups = firstMatch(xtreamLiveURL, url) else { return nil }
        let host = groups[1], user = groups[2], pass = groups[3], id = groups[4]
        let query = groups[6]
        // HLS (.m3u8) replays come with a length, so the seek bar and skipping work properly.
        let ext = preferHls ? ".m3u8" : (groups[5].isEmpty ? ".ts" : groups[5])
        let stamp = stampFormatter(resolveZone(serverTimezone) ?? .current).string(from: date(ms: startMs))
        let minutes = max(duration / 60, 1)
        return "\(host)/timeshift/\(user)/\(pass)/\(minutes)/\(stamp)/\(id)\(ext)\(query)"
    }

    private static let timeshiftLink = regex(#"^(https?://[^/]+)/timeshift/([^/]+)/([^/]+)/(\d+)/([0-9-]+:[0-9-]+)/(\d+)(\.[a-z0-9]+)?$"#, caseInsensitive: true)

    /// Other ways to ask for the same catch-up, tried in turn if `url` fails, because Xtream
    /// panels differ: TS instead of HLS, the older timeshift.php form, the link in this
    /// device's time instead of the server's (or the other way round), shorter windows.
    /// - Parameters:
    ///   - showMinutes: The show's own length in minutes: some panels refuse a window longer than that.
    ///   - airedMinutes: A show still on air: how many minutes of it have aired (some panels
    ///     refuse a window that reaches into the future).
    static func alternatives(_ url: String, serverTimezone: String?, showMinutes: Int64? = nil,
                             airedMinutes: Int64? = nil) -> [String] {
        let path = pathPart(url)
        let query = String(url.dropFirst(path.count))
        guard let groups = firstMatch(timeshiftLink, path) else {
            return tsFallback(url).map { [$0] } ?? []
        }
        let host = groups[1], user = groups[2], pass = groups[3], minutes = groups[4], stamp = groups[5], id = groups[6]
        let ext = groups[7]
        let isHls = ext.lowercased() == ".m3u8"
        let sameExt = ext.isEmpty ? ".ts" : ext
        let otherExt = isHls ? ".ts" : ".m3u8"
        let windowMinutes = Int64(minutes) ?? 0
        var out: [String] = []
        func add(_ link: String) { if !out.contains(link) { out.append(link) } }
        if isHls {
            add("\(host)/timeshift/\(user)/\(pass)/\(minutes)/\(stamp)/\(id).ts\(query)")
        } else {
            // TS answered with something that isn't video: many panels only replay as HLS.
            add("\(host)/timeshift/\(user)/\(pass)/\(minutes)/\(stamp)/\(id).m3u8\(query)")
        }
        // A show still on air: only the part that has aired so far (in both forms). Tried before
        // the other forms below, so a refusal doesn't end with the "other clock" link.
        if let aired = airedMinutes.map({ max($0, 1) }), aired < windowMinutes {
            add("\(host)/timeshift/\(user)/\(pass)/\(aired)/\(stamp)/\(id)\(sameExt)\(query)")
            add("\(host)/timeshift/\(user)/\(pass)/\(aired)/\(stamp)/\(id)\(otherExt)\(query)")
        }
        // Just the show, without the extra time after it (in both forms).
        if let short = showMinutes.map({ max($0, 1) }), short < windowMinutes {
            add("\(host)/timeshift/\(user)/\(pass)/\(short)/\(stamp)/\(id)\(sameExt)\(query)")
            add("\(host)/timeshift/\(user)/\(pass)/\(short)/\(stamp)/\(id)\(otherExt)\(query)")
        }
        // timeshift.php form (some panels only answer this).
        add("\(host)/streaming/timeshift.php?username=\(user)&password=\(pass)&stream=\(id)&start=\(stamp)&duration=\(minutes)")
        // Same request with the time written in the other clock (server vs device). Only a
        // guess for when the server's time zone isn't known.
        if resolveZone(serverTimezone) == nil,
           let startDate = stampFormatter(.current).date(from: stamp) {
            let other = stampFormatter(TimeZone(identifier: "UTC") ?? .current).string(from: startDate)
            if other != stamp { add("\(host)/timeshift/\(user)/\(pass)/\(minutes)/\(other)/\(id)\(sameExt)\(query)") }
        }
        out.removeAll { $0 == url }
        return out
    }

    private static let stampPattern = regex(#"\d{4}-\d{2}-\d{2}:\d{2}-\d{2}"#)

    /// The start time written in a catch-up link (Xtream timeshift or timeshift.php), or nil for other kinds.
    static func askedStamp(_ url: String) -> String? {
        firstMatch(stampPattern, url)?[0]
    }

    /// Xtream replay links name a whole minute (9:10, never 9:10:45): the replay really starts
    /// at the start of that minute.
    static func wholeMinutes(_ url: String) -> Bool {
        let path = pathPart(url)
        return firstMatch(timeshiftPath, path) != nil || path.lowercased().hasSuffix("timeshift.php")
    }

    /// Which kind of link `url` is, next to the first link tried (`primary`): "php" (the
    /// timeshift.php form), or "hls" / "ts", plus "+clock" when the time is written in the
    /// other clock and "+short" when it asks for a shorter window. Used to remember, per
    /// provider, the kind that worked, so the next replay goes straight to it.
    static func linkForm(_ url: String, primary: String) -> String {
        let path = pathPart(url)
        if path.lowercased().hasSuffix("timeshift.php") { return "php" }
        let ext = path.lowercased().hasSuffix(".m3u8") ? "hls" : "ts"
        let match = firstMatch(timeshiftPath, path)
        let primaryMatch = firstMatch(timeshiftPath, pathPart(primary))
        var clock = ""
        var short = ""
        if let match, let primaryMatch {
            if match[2] != primaryMatch[2] { clock = "+clock" }
            if (Int64(match[1]) ?? 0) < (Int64(primaryMatch[1]) ?? 0) { short = "+short" }
        }
        return ext + clock + short
    }

    /// `primary` and its `alternatives` in the order to try them: the kind of link that worked
    /// last time on this provider (`form`, from `linkForm`) first.
    static func preferForm(_ primary: String, alternatives: [String], form: String?) -> [String] {
        let all = [primary] + alternatives
        guard let form else { return all }
        // HLS switched off for this provider (it failed there): don't go back to it.
        if form.hasPrefix("hls") && !pathPart(primary).lowercased().hasSuffix(".m3u8") { return all }
        let loose = form.replacingOccurrences(of: "+short", with: "")
        guard let pick = all.first(where: { linkForm($0, primary: primary) == form })
                ?? all.first(where: { linkForm($0, primary: primary) == loose }) else { return all }
        return [pick] + all.filter { $0 != pick }
    }

    private static let timeshiftPath = regex(#"/timeshift/[^/]+/[^/]+/(\d+)/([0-9-]+:[0-9-]+)/\d+"#, caseInsensitive: true)

    /// The TS version of an Xtream HLS catch-up link, for panels that don't offer HLS.
    static func tsFallback(_ url: String) -> String? {
        let path = pathPart(url)
        guard path.contains("/timeshift/"), path.lowercased().hasSuffix(".m3u8") else { return nil }
        return String(path.dropLast(".m3u8".count)) + ".ts" + String(url.dropFirst(path.count))
    }

    // MARK: - Template filling

    private static let formattedDate = regex(#"\$?\{(utc|start|utcend|end|lutc|now|timestamp):([^}]+)\}"#)
    private static let durationToken = regex(#"\$?\{duration:(\d+)\}"#)
    private static let offsetToken = regex(#"\$?\{offset:(\d+)\}"#)

    /// CatchupUrlBuilder.fill: {utc} / ${start} style epoch seconds, {utc:YmdHMS} formatted
    /// dates, {duration:N} / {offset:N} divided values and bare {Y}{m}{d}{H}{M}{S}.
    /// `serverZone` is the server's time zone, when known (Xtream servers).
    static func fill(_ template: String, start: Int64, end: Int64, now: Int64, duration: Int64,
                     serverZone: TimeZone? = nil) -> String {
        var out = template
        // Xtream replay links (/timeshift/..., timeshift.php) name the start in the server's own
        // time, so their formatted dates are written in it. Other links keep UTC.
        let lower = template.lowercased()
        let xtreamLink = lower.contains("/timeshift/") || lower.contains("timeshift.php")
        let utc = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) ?? .current
        let formatZone = (serverZone != nil && xtreamLink) ? (serverZone ?? utc) : utc
        out = replaceMatches(formattedDate, in: out) { groups in
            let epoch: Int64
            switch groups[1] {
            case "utcend", "end": epoch = end
            case "lutc", "now", "timestamp": epoch = now
            default: epoch = start
            }
            return formatPattern(groups[2], epochSec: epoch, zone: formatZone)
        }
        out = replaceMatches(durationToken, in: out) { groups in
            let divisor = max(Int64(groups[1]) ?? 1, 1)
            return String(duration / divisor)
        }
        out = replaceMatches(offsetToken, in: out) { groups in
            let divisor = max(Int64(groups[1]) ?? 1, 1)
            return String((now - start) / divisor)
        }
        let simple: [(String, Int64)] = [
            ("utc", start), ("start", start), ("timestamp", now),
            ("utcend", end), ("end", end),
            ("lutc", now), ("now", now),
            ("duration", duration), ("offset", now - start)
        ]
        for item in simple {
            let value = String(item.1)
            out = out.replacingOccurrences(of: "${\(item.0)}", with: value)
                .replacingOccurrences(of: "{\(item.0)}", with: value)
        }
        // Bare {Y}{m}{d}{H}{M}{S} refer to the program start in local time: the server's, when
        // known (that's the clock the server reads them in), otherwise this device's.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = serverZone ?? .current
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second],
                                            from: Date(timeIntervalSince1970: TimeInterval(start)))
        out = out
            .replacingOccurrences(of: "{Y}", with: String(format: "%04d", parts.year ?? 0))
            .replacingOccurrences(of: "{m}", with: String(format: "%02d", parts.month ?? 0))
            .replacingOccurrences(of: "{d}", with: String(format: "%02d", parts.day ?? 0))
            .replacingOccurrences(of: "{H}", with: String(format: "%02d", parts.hour ?? 0))
            .replacingOccurrences(of: "{M}", with: String(format: "%02d", parts.minute ?? 0))
            .replacingOccurrences(of: "{S}", with: String(format: "%02d", parts.second ?? 0))
        return out
    }

    /// PHP-style letters (Y m d H M S) to a date pattern; other letters are literal.
    private static func formatPattern(_ pattern: String, epochSec: Int64, zone: TimeZone) -> String {
        var icu = ""
        for character in pattern {
            switch character {
            case "Y": icu += "yyyy"
            case "m": icu += "MM"
            case "d": icu += "dd"
            case "H": icu += "HH"
            case "M": icu += "mm"
            case "S": icu += "ss"
            case "'": icu += "''"
            default: icu += character.isLetter ? "'\(character)'" : String(character)
            }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = icu
        let text = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(epochSec)))
        return text.isEmpty ? String(epochSec) : text
    }

    // MARK: - Time zones

    /// A zone name ("Europe/Amsterdam", "UTC", or a worked-out "GMT+01:00") to a TimeZone; nil
    /// when blank. An unknown name becomes UTC, like java.util.TimeZone.getTimeZone.
    static func resolveZone(_ name: String?) -> TimeZone? {
        guard let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
        return knownZone(name) ?? TimeZone(identifier: "UTC")
    }

    /// The zone for `name`, or nil when it isn't one this device knows.
    static func knownZone(_ name: String) -> TimeZone? {
        if let groups = firstMatch(fixedOffset, name) {
            let hours = Int(groups[2]) ?? 0, minutes = Int(groups[3]) ?? 0
            let sign = groups[1] == "-" ? -1 : 1
            return TimeZone(secondsFromGMT: sign * (hours * 3600 + minutes * 60))
        }
        return TimeZone(identifier: name)
    }

    private static let fixedOffset = regex(#"^GMT([+-])(\d{2}):(\d{2})$"#)

    /// ZoneFinder.fromServerInfo: from the "server_info" part of an Xtream account reply, the
    /// time zone it names, else the gap between its clock ("time_now", server time) and the
    /// real time ("timestamp_now") as a fixed zone ("GMT+01:00").
    static func zone(fromServerInfo info: [String: Any]?) -> String? {
        guard let info else { return nil }
        let name = AddonJSON.string(info["timezone"])?.trimmingCharacters(in: .whitespaces) ?? ""
        if !name.isEmpty {
            if name.uppercased() == "UTC" || name.uppercased() == "GMT" { return name }
            if TimeZone(identifier: name) != nil { return name }
        }
        let clock = AddonJSON.string(info["time_now"])?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !clock.isEmpty,
              let epoch = AddonJSON.string(info["timestamp_now"]).flatMap({ Int64($0.trimmingCharacters(in: .whitespaces)) }),
              epoch > 0 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        guard let asUtc = formatter.date(from: clock) else { return nil }
        return gapToZone(ms(asUtc) - epoch * 1000)
    }

    /// ZoneFinder.gapToZone: a gap from UTC rounded to the nearest quarter hour, as a fixed
    /// zone ("GMT+01:00"); nil if implausible.
    static func gapToZone(_ gapMs: Int64) -> String? {
        let quarter: Double = 15 * 60_000
        let rounded = Int64((Double(gapMs) / quarter).rounded()) * Int64(quarter)
        if abs(rounded) > 14 * 3_600_000 { return nil }
        let sign = rounded < 0 ? "-" : "+"
        let minutes = abs(rounded) / 60_000
        return "GMT" + sign + String(format: "%02d:%02d", Int(minutes / 60), Int(minutes % 60))
    }

    // MARK: - Helpers

    private static func stampFormatter(_ zone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd:HH-mm"
        return formatter
    }

    private static func date(ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

    /// Kotlin's substringBefore('?').
    private static func pathPart(_ url: String) -> String {
        url.firstIndex(of: "?").map { String(url[..<$0]) } ?? url
    }

    private static func regex(_ pattern: String, caseInsensitive: Bool = false) -> NSRegularExpression {
        // The patterns are constants, so a failure here is a programming error.
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }

    /// The first match's groups (0 = the whole match); a group that didn't take part is "".
    private static func firstMatch(_ expression: NSRegularExpression, _ text: String) -> [String]? {
        let whole = NSRange(text.startIndex..., in: text)
        guard let match = expression.firstMatch(in: text, range: whole) else { return nil }
        return groups(of: match, in: text)
    }

    private static func groups(of match: NSTextCheckingResult, in text: String) -> [String] {
        (0..<match.numberOfRanges).map { index in
            let range = match.range(at: index)
            guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return "" }
            return String(text[swiftRange])
        }
    }

    /// Kotlin's Regex.replace(input) { transform }: every match replaced by the closure's text.
    private static func replaceMatches(_ expression: NSRegularExpression, in text: String,
                                       with transform: ([String]) -> String) -> String {
        let whole = NSRange(text.startIndex..., in: text)
        let matches = expression.matches(in: text, range: whole)
        guard !matches.isEmpty else { return text }
        let result = NSMutableString(string: text)
        for match in matches.reversed() {
            let replacement = transform(groups(of: match, in: text))
            result.replaceCharacters(in: match.range, with: replacement)
        }
        return result as String
    }
}

/// One catch-up replay ready to play (LiveTvViewModel.startCatchup): the links to try in
/// turn (primary first unless another kind worked last time on this provider), the first
/// link built, and the lead-in to skip because Xtream links name whole minutes.
struct CatchupPlan {
    let links: [String]
    let primary: String
    /// How far into the replay the asked-for point is (0 to 59 s on whole-minute links).
    let leadMs: Int64
    /// The point asked for, epoch milliseconds.
    let startMs: Int64
}

extension CatchupURLBuilder {
    /// Ask for up to 3 hours past the show's end (CONTINUE_MS), never past what has aired.
    static let continueMs: Int64 = 3 * 60 * 60 * 1000

    /// LiveTvViewModel.startCatchup: the window runs from the programme start (plus
    /// `offsetMs`) to up to 3 h past its end, but not past 30 s ago; the link list is the
    /// primary plus its alternatives, ordered by `form` (the kind that last worked on this
    /// provider). The source's guide / catch-up time shift settings don't exist here yet, so
    /// the shift is 0.
    static func plan(channel: LiveChannel, program: EPGProgram, offsetMs: Int64 = 0, zone: String?,
                     preferHls: Bool, form: String?, now: Date = Date()) -> CatchupPlan? {
        guard let catchup = channel.catchup, isAvailable(channel, program, now: now) else { return nil }
        let nowMs = ms(now)
        let shift: Int64 = 0
        let programStart = ms(program.start)
        let programStop = ms(program.stop)
        let start = programStart + max(offsetMs, 0)
        let windowStop = max(programStop, min(nowMs - 30_000, programStop + continueMs))
        guard let url = build(liveUrl: channel.url, catchup: catchup, startMs: start - shift,
                              stopMs: windowStop - shift, nowMs: nowMs, preferHls: preferHls,
                              serverTimezone: zone) else { return nil }
        // Xtream links only name whole minutes, so the replay begins up to a minute before the
        // point asked for; the player skips that bit once the replay is in.
        let correctionMs = Int64(catchup.correctionHours * 3_600_000)
        let lead: Int64 = wholeMinutes(url) ? (((start - shift + correctionMs) % 60_000) + 60_000) % 60_000 : 0
        let from = start - lead
        let others = alternatives(url, serverTimezone: zone,
                                  showMinutes: (programStop - from) / 60_000,
                                  airedMinutes: nowMs < programStop ? (nowMs - from) / 60_000 : nil)
        let links = preferForm(url, alternatives: others, form: form)
        return CatchupPlan(links: links, primary: url, leadMs: lead, startMs: start)
    }
}

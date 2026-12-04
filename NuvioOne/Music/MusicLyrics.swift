import Foundation

struct LyricLine: Hashable, Identifiable {
    let index: Int
    let time: Double?
    let text: String
    var id: Int { index }
}

struct Lyrics {
    let lines: [LyricLine]
    let synced: Bool
    let source: String
}

/// Lyrics (the source's MusicLyricsRepository.kt): providers run in
/// parallel and the best wins: LRCLIB (line-synced LRC, key-less), then
/// YouTube Music's own lyrics (plain text, "Music catalogue"). Cached per
/// video. The source's word-synced BiniLyrics / BetterLyrics and the
/// captions fallback are follow-up work.
enum MusicLyrics {
    @MainActor private static var cache: [String: Lyrics] = [:]

    @MainActor
    static func lyrics(for item: MusicItem, durationSeconds: Double) async -> Lyrics? {
        guard let videoId = item.videoId else { return nil }
        if let cached = cache[videoId] { return cached }
        async let lrc = LrcLib.lyrics(title: item.title, artist: item.artist ?? "", seconds: Int(durationSeconds))
        let catalogueId: String? = item.isNavidrome ? nil : videoId
        async let catalogue: String? = catalogueId == nil ? nil : await MusicClient.lyrics(videoId: catalogueId!)
        let synced = await lrc
        let plain = await catalogue
        let result: Lyrics?
        if let synced, !synced.isEmpty {
            result = Lyrics(lines: synced, synced: true, source: "LRCLIB")
        } else if let plain, !plain.isEmpty {
            let lines = plain.components(separatedBy: "\n").enumerated().map { LyricLine(index: $0.offset, time: nil, text: $0.element) }
            result = Lyrics(lines: lines, synced: false, source: "Music catalogue")
        } else {
            result = nil
        }
        if let result { cache[videoId] = result }
        return result
    }
}

/// LRCLIB (com/music/bitchord/data/lyrics/LrcLib.kt): exact `get` by
/// track + artist + duration, then fuzzy `search` taking the synced hit
/// closest in length. Titles lose "(Official Video)"-style noise first.
enum LrcLib {
    private static let base = "https://lrclib.net/api"
    private static let agent = "BitChord (https://github.com/bitchord)"

    static func lyrics(title: String, artist: String, seconds: Int) async -> [LyricLine]? {
        let cleanTitle = clean(title)
        let cleanArtist = clean(artist)
        var exact = URLComponents(string: "\(base)/get")!
        exact.queryItems = [URLQueryItem(name: "track_name", value: cleanTitle),
                            URLQueryItem(name: "artist_name", value: cleanArtist),
                            URLQueryItem(name: "duration", value: String(seconds))]
        if let object = await get(exact.url) as? [String: Any],
           let lrc = object["syncedLyrics"] as? String, !lrc.isEmpty {
            return parse(lrc)
        }
        var search = URLComponents(string: "\(base)/search")!
        search.queryItems = [URLQueryItem(name: "track_name", value: cleanTitle),
                             URLQueryItem(name: "artist_name", value: cleanArtist)]
        guard let hits = await get(search.url) as? [[String: Any]] else { return nil }
        let best = hits
            .filter { !(($0["syncedLyrics"] as? String) ?? "").isEmpty }
            .min { abs((($0["duration"] as? NSNumber)?.doubleValue ?? 0) - Double(seconds))
                < abs((($1["duration"] as? NSNumber)?.doubleValue ?? 0) - Double(seconds)) }
        return (best?["syncedLyrics"] as? String).map(parse)
    }

    /// "[mm:ss.xx] words" (two digits = centiseconds, three = ms).
    static func parse(_ lrc: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        let regex = try? NSRegularExpression(pattern: "\\[(\\d{1,2}):(\\d{2})[.:](\\d{2,3})\\]")
        for raw in lrc.components(separatedBy: .newlines) {
            guard let regex,
                  let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
                  let minutes = Range(match.range(at: 1), in: raw).flatMap({ Double(raw[$0]) }),
                  let seconds = Range(match.range(at: 2), in: raw).flatMap({ Double(raw[$0]) }),
                  let fractionRange = Range(match.range(at: 3), in: raw),
                  let whole = Range(match.range, in: raw) else { continue }
            let fractionText = String(raw[fractionRange])
            let fraction = (Double(fractionText) ?? 0) / (fractionText.count == 2 ? 100 : 1000)
            let text = String(raw[whole.upperBound...]).trimmingCharacters(in: .whitespaces)
            lines.append(LyricLine(index: lines.count, time: minutes * 60 + seconds + fraction, text: text))
        }
        return lines
    }

    private static func clean(_ value: String) -> String {
        var text = value.replacingOccurrences(
            of: "\\((?:from|feat\\.?|official|lyrical|video|audio|remix)[^)]*\\)|\\[[^\\]]*\\]|\\b(?:official (?:video|audio|music video)|lyrical|full song|4k video)\\b",
            with: " ", options: [.regularExpression, .caseInsensitive])
        if let bar = text.range(of: " | ") { text = String(text[..<bar.lowerBound]) }
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? value : text
    }

    private static func get(_ url: URL?) async -> Any? {
        guard let url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: result.0)
    }
}

import Foundation

struct CaptionCue {
    let start: Double
    let end: Double
    let text: String
}

/// Caption tracks from the player response
/// (captions.playerCaptionsTracklistRenderer.captionTracks), fetched as
/// WebVTT and cleaned the way the source's YouTubeAutoCaptions.kt cleans
/// auto-generated (asr) tracks. Translation tracks (tlang) are not offered
/// yet: YouTube refuses tlang without a token and the source then
/// machine-translates cue text itself; that is follow-up work.
enum CaptionLoader {
    /// The source's auto-select: `auto_subtitles` on and a track in the
    /// preferred language, which defaults to the system language.
    /// Manual tracks win over auto-generated ones.
    static func defaultTrack(in tracks: [CaptionTrack]) -> CaptionTrack? {
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        let matching = tracks.filter { $0.baseLanguage == language }
        return matching.first { !$0.isAuto } ?? matching.first
    }

    static func cues(for track: CaptionTrack) async -> [CaptionCue] {
        guard let base = track.baseUrl, var components = URLComponents(string: base) else { return [] }
        var items = (components.queryItems ?? []).filter { $0.name != "fmt" }
        items.append(URLQueryItem(name: "fmt", value: "vtt"))
        components.queryItems = items
        guard let url = components.url,
              let result = try? await URLSession.shared.data(from: url),
              (result.1 as? HTTPURLResponse)?.statusCode == 200
        else { return [] }
        return parseVTT(String(decoding: result.0, as: UTF8.self))
    }

    static func parseVTT(_ text: String) -> [CaptionCue] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var cues: [CaptionCue] = []
        for block in normalized.components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: "\n")
            guard let timeIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[timeIndex].components(separatedBy: "-->")
            guard parts.count == 2,
                  let start = seconds(parts[0]),
                  let end = seconds(parts[1].trimmingCharacters(in: .whitespaces)
                    .components(separatedBy: " ").first ?? "")
            else { continue }
            let body = lines[(timeIndex + 1)...]
            // Auto-generated cues repeat the previous line and carry word
            // timing tags; keep only the newest line (the source does too).
            let isRolling = body.contains { $0.contains("<c>") || $0.range(of: "<\\d", options: .regularExpression) != nil }
            let chosen = isRolling ? Array(body.filter { !stripTags($0).isEmpty }.suffix(1)) : Array(body)
            let cleaned = chosen.map(stripTags).filter { !$0.isEmpty }.joined(separator: "\n")
            guard !cleaned.isEmpty else { continue }
            cues.append(CaptionCue(start: start, end: end, text: cleaned))
        }
        // Drop the ~10 ms repeat cues and end each cue where the next begins.
        var merged: [CaptionCue] = []
        for cue in cues {
            if cue.end - cue.start < 0.05, merged.last?.text == cue.text { continue }
            if let last = merged.last, last.end > cue.start {
                merged[merged.count - 1] = CaptionCue(start: last.start, end: cue.start, text: last.text)
            }
            merged.append(cue)
        }
        return merged.filter { $0.end - $0.start >= 0.05 }
    }

    private static func stripTags(_ line: String) -> String {
        line.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .trimmingCharacters(in: .whitespaces)
    }

    /// "hh:mm:ss.mmm" or "mm:ss.mmm".
    private static func seconds(_ raw: String) -> Double? {
        let fields = raw.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard (2...3).contains(fields.count) else { return nil }
        var total = 0.0
        for field in fields {
            guard let value = Double(field) else { return nil }
            total = total * 60 + value
        }
        return total
    }
}

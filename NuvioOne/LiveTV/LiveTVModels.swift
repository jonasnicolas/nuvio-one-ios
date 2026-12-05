import Foundation

// Live TV, ported from the source's livetv/ package (model/LiveTvModels.kt,
// data/LiveTvRepository.kt, data/M3uParser.kt, data/AddonChannelRepository.kt).

/// One configured source: an Xtream Codes login, an M3U playlist or a
/// Stalker portal (the source's PlaylistSource; Xtream = xtreamServer not
/// blank, Stalker = sourceType "stalker" with a StalkerConfig).
struct LiveSource: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case xtream, m3u, stalker }

    var id: String = UUID().uuidString
    var kind: Kind
    var name: String
    /// Xtream: scheme://host:port. M3U: the playlist URL. Stalker: the
    /// portal URL (display only; the client uses `stalker`).
    var url: String
    var username: String = ""
    var password: String = ""
    /// Optional XMLTV guide link.
    var guideURL: String = ""
    /// Optional user agent (M3U).
    var userAgent: String = ""
    /// Xtream stream format: "auto" | "ts" | "m3u8" (default auto).
    var streamFormat: String = "auto"
    var enabled: Bool = true
    /// Stalker portal identity (MAC, serial, login, time zone, language).
    /// Optional so sources saved before Stalker support still decode.
    var stalker: StalkerConfig? = nil

    /// Xtream guide: {base}/xmltv.php?username=&password=.
    var effectiveGuideURL: String? {
        if !guideURL.isEmpty { return guideURL }
        guard kind == .xtream else { return nil }
        return "\(url)/xmltv.php?username=\(LiveSource.enc(username))&password=\(LiveSource.enc(password))"
    }

    static func enc(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    /// cleanXtreamServer: add http:// when missing, keep scheme://host:port,
    /// drop paths, normalise odd dash characters.
    static func cleanServer(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\u{2013}", with: "-")
            .replacingOccurrences(of: "\u{2014}", with: "-")
        if !value.lowercased().hasPrefix("http://") && !value.lowercased().hasPrefix("https://") {
            value = "http://" + value
        }
        guard let components = URLComponents(string: value), let host = components.host else { return value }
        var base = "\(components.scheme ?? "http")://\(host)"
        if let port = components.port { base += ":\(port)" }
        return base
    }
}

/// One channel (LiveChannel). key = "<sourceId>|<tvgId>|<name>" (+ #n on
/// duplicates): favorites, recents and the last channel are stored by key.
struct LiveChannel: Codable, Identifiable, Hashable {
    let key: String
    let sourceId: String
    let name: String
    let tvgId: String?
    let logo: URL?
    let groupId: String
    let group: String
    let number: Int
    /// Empty for addon and Stalker channels: streams are looked up at play
    /// time (addon streams, or the portal's create_link).
    let url: String
    let headers: [String: String]
    /// Addon channels: "<addon id>" + addon channel id.
    let addonID: String?
    let addonChannelId: String?
    /// Stalker channels: the portal's stream locator (LiveChannel.stalkerRef).
    var stalkerRef: StalkerStreamRef? = nil

    var id: String { key }
}

struct ChannelGroup: Identifiable, Hashable {
    static let all = "__all__"
    static let favorites = "__fav__"
    static let recent = "__recent__"

    let id: String
    let title: String
    let count: Int
}

// MARK: - M3U

/// #EXTINF parsing (M3uParser.kt): tvg-id, tvg-name, tvg-logo,
/// group-title, tvg-chno, #EXTGRP, #EXTVLCOPT user agent / referrer, and
/// the Kodi-style "url|User-Agent=..." suffix. Movie/series entries
/// (/movie/, /series/ paths) are left out of Live TV.
enum M3UParser {
    struct Entry {
        var name: String
        var tvgId: String?
        var tvgName: String?
        var logo: String?
        var group: String?
        var number: Int?
        var url: String
        var headers: [String: String]
    }

    static func parse(_ text: String) -> (entries: [Entry], guideURL: String?) {
        var entries: [Entry] = []
        var guide: String?
        var pending: Entry?
        var pendingGroup: String?
        var pendingHeaders: [String: String] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXTM3U") {
                guide = attribute("url-tvg", in: line) ?? attribute("x-tvg-url", in: line) ?? attribute("tvg-url", in: line)
                    .flatMap { $0.split(separator: ",").first.map(String.init) }
            } else if line.hasPrefix("#EXTINF") {
                let name = line.range(of: ",", options: .backwards).map { String(line[$0.upperBound...]) } ?? ""
                pending = Entry(name: name.trimmingCharacters(in: .whitespaces),
                                tvgId: attribute("tvg-id", in: line), tvgName: attribute("tvg-name", in: line),
                                logo: attribute("tvg-logo", in: line), group: attribute("group-title", in: line),
                                number: attribute("tvg-chno", in: line).flatMap { Int($0) }, url: "", headers: [:])
                pendingGroup = nil
                pendingHeaders = [:]
            } else if line.hasPrefix("#EXTGRP:") {
                pendingGroup = String(line.dropFirst("#EXTGRP:".count))
            } else if line.hasPrefix("#EXTVLCOPT:") {
                let option = line.dropFirst("#EXTVLCOPT:".count)
                if option.hasPrefix("http-user-agent=") { pendingHeaders["User-Agent"] = String(option.dropFirst("http-user-agent=".count)) }
                if option.hasPrefix("http-referrer=") { pendingHeaders["Referer"] = String(option.dropFirst("http-referrer=".count)) }
            } else if !line.hasPrefix("#"), var entry = pending {
                var url = line
                var headers = pendingHeaders
                if let bar = url.firstIndex(of: "|") {
                    for pair in url[url.index(after: bar)...].split(separator: "&") {
                        let parts = pair.split(separator: "=", maxSplits: 1)
                        if parts.count == 2 { headers[String(parts[0])] = String(parts[1]).removingPercentEncoding ?? String(parts[1]) }
                    }
                    url = String(url[..<bar])
                }
                entry.url = url
                entry.headers = headers
                if entry.group == nil { entry.group = pendingGroup }
                let lower = url.lowercased()
                if !lower.contains("/movie/") && !lower.contains("/series/") { entries.append(entry) }
                pending = nil
            }
        }
        return (entries, guide)
    }

    private static func attribute(_ name: String, in line: String) -> String? {
        guard let range = line.range(of: "\(name)=\"") else { return nil }
        let rest = line[range.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        let value = String(rest[..<end]).trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }
}

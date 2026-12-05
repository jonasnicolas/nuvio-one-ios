import Combine
import Foundation

/// One programme (EpgProgram: startMs, stopMs, title, description, ...).
struct EPGProgram: Codable, Hashable, Identifiable {
    let start: Date
    let stop: Date
    let title: String
    let subtitle: String?
    let description: String?

    var id: String { "\(start.timeIntervalSince1970)|\(title)" }
    var isLive: Bool { start <= Date() && Date() < stop }
    var progress: Double {
        let total = stop.timeIntervalSince(start)
        return total > 0 ? min(1, max(0, Date().timeIntervalSince(start) / total)) : 0
    }
}

/// TV guide from XMLTV (data/XmltvParser.kt + LiveTvRepository EPG
/// targets): each enabled source's guide link (an Xtream login's
/// xmltv.php, an M3U's url-tvg, or the one the user added), .gz handled,
/// streamed through XMLParser. Kept: programmes from 24 h ago to 3 days
/// ahead (epgPastHours 24, epgFutureDays 3) for channels that exist,
/// matched by tvg-id (lower-cased), then by normalised display name.
/// Refreshed every 12 h (epgRefreshHours), cached on disk. Stalker
/// portals add their own guide (LiveTVStore.stalkerGuide).
@MainActor
final class EPGStore: ObservableObject {
    static let shared = EPGStore()

    /// Programmes per channel key, sorted by start.
    @Published private(set) var programs: [String: [EPGProgram]] = [:]
    @Published private(set) var isLoading = false

    private static let refreshInterval: TimeInterval = 12 * 60 * 60
    private var lastLoad: Date?

    init() {
        if let data = try? Data(contentsOf: Self.cacheURL),
           let cached = try? JSONDecoder().decode([String: [EPGProgram]].self, from: data) {
            programs = cached
        }
    }

    func now(for channel: LiveChannel) -> EPGProgram? {
        programs[channel.key]?.first(where: { $0.isLive })
    }

    func next(for channel: LiveChannel) -> EPGProgram? {
        let now = Date()
        return programs[channel.key]?.first(where: { $0.start > now })
    }

    func schedule(for channel: LiveChannel) -> [EPGProgram] {
        let now = Date()
        return (programs[channel.key] ?? []).filter { $0.stop > now }
    }

    func refreshIfNeeded(channels: [LiveChannel], sources: [LiveSource], force: Bool = false) async {
        if !force, let lastLoad, Date().timeIntervalSince(lastLoad) < Self.refreshInterval { return }
        if !force, lastLoad == nil,
           let attributes = try? FileManager.default.attributesOfItem(atPath: Self.cacheURL.path),
           let modified = attributes[.modificationDate] as? Date,
           Date().timeIntervalSince(modified) < Self.refreshInterval, !programs.isEmpty {
            lastLoad = modified
            return
        }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        var merged: [String: [EPGProgram]] = [:]
        for source in sources where source.enabled {
            let sourceChannels = channels.filter { $0.sourceId == source.id }
            guard !sourceChannels.isEmpty else { continue }
            // A Stalker portal's own guide (get_epg_info, like the source's
            // useEmbeddedEpg); a guide link added with it only fills channels
            // the portal has no listings for.
            var builtIn: [String: [EPGProgram]] = [:]
            if source.kind == .stalker {
                builtIn = await LiveTVStore.shared.stalkerGuide(for: source, channels: sourceChannels)
                merged.merge(builtIn) { a, b in (a + b).sorted { $0.start < $1.start } }
            }
            guard let link = source.effectiveGuideURL, let url = URL(string: link) else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 120
            request.setValue(source.userAgent.isEmpty
                             ? "Mozilla/5.0 (Linux; Android 12; Android TV) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36"
                             : source.userAgent, forHTTPHeaderField: "User-Agent")
            guard let result = try? await URLSession.shared.data(for: request),
                  (result.1 as? HTTPURLResponse)?.statusCode == 200 else { continue }
            let xml = Gzip.inflateIfNeeded(result.0)
            let parsed = await Task.detached(priority: .utility) {
                XMLTVParser.parse(xml, channels: sourceChannels.map { ($0.key, $0.tvgId, $0.name) })
            }.value
            let extra = parsed.filter { builtIn[$0.key] == nil }
            merged.merge(extra) { a, b in (a + b).sorted { $0.start < $1.start } }
        }
        guard !merged.isEmpty else { return }
        programs = merged
        lastLoad = Date()
        if let data = try? JSONEncoder().encode(merged) { try? data.write(to: Self.cacheURL) }
    }

    private static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("epg-v1.json")
    }
}

/// Streaming XMLTV parser: <channel id><display-name>, <programme start
/// stop channel><title><sub-title><desc>. Times "YYYYMMDDhhmmss +zzzz".
final class XMLTVParser: NSObject, XMLParserDelegate {
    private var channelNames: [String: [String]] = [:]   // xml id -> display names
    private var raw: [String: [EPGProgram]] = [:]         // xml id -> programmes
    private var currentChannel: String?
    private var currentProgramme: (channel: String, start: Date, stop: Date)?
    private var title = "", subtitle = "", desc = ""
    private var text = ""
    private var inDisplayName = false
    private let earliest = Date().addingTimeInterval(-24 * 3600)
    private let latest = Date().addingTimeInterval(3 * 24 * 3600)

    /// Returns programmes per channel key for the given (key, tvgId, name).
    static func parse(_ data: Data, channels: [(String, String?, String)]) -> [String: [EPGProgram]] {
        let delegate = XMLTVParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()

        // Match: tvg-id (lower-cased) first, then normalised display name.
        var byId: [String: String] = [:]
        var byName: [String: String] = [:]
        for id in delegate.raw.keys {
            byId[id.lowercased()] = id
            for name in delegate.channelNames[id] ?? [] { byName[normalize(name)] = id }
            byName[normalize(id)] = byName[normalize(id)] ?? id
        }
        var result: [String: [EPGProgram]] = [:]
        for (key, tvgId, name) in channels {
            let xmlId = tvgId.flatMap { byId[$0.lowercased()] } ?? byName[normalize(name)]
            guard let xmlId, let list = delegate.raw[xmlId] else { continue }
            result[key] = list.sorted { $0.start < $1.start }
        }
        return result
    }

    static func normalize(_ value: String) -> String {
        value.lowercased()
            .replacingOccurrences(of: "\\b(hd|fhd|uhd|4k|sd|hevc)\\b", with: "", options: .regularExpression)
            .filter { $0.isLetter || $0.isNumber }
    }

    static func date(_ value: String) -> Date? {
        let parts = value.split(separator: " ")
        guard let stamp = parts.first, stamp.count >= 14 else { return nil }
        var components = DateComponents()
        let digits = Array(stamp)
        func number(_ from: Int, _ length: Int) -> Int? { Int(String(digits[from..<(from + length)])) }
        components.year = number(0, 4); components.month = number(4, 2); components.day = number(6, 2)
        components.hour = number(8, 2); components.minute = number(10, 2); components.second = number(12, 2)
        var offset = 0
        if parts.count > 1, let zone = parts.last, zone.count == 5, let sign = zone.first,
           let hours = Int(zone.dropFirst().prefix(2)), let minutes = Int(zone.suffix(2)) {
            offset = (hours * 3600 + minutes * 60) * (sign == "-" ? -1 : 1)
        }
        components.timeZone = TimeZone(secondsFromGMT: offset)
        return Calendar(identifier: .gregorian).date(from: components)
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        switch element {
        case "channel":
            currentChannel = attributes["id"]
        case "display-name":
            inDisplayName = currentChannel != nil
        case "programme":
            guard let channel = attributes["channel"],
                  let start = attributes["start"].flatMap(Self.date),
                  let stop = attributes["stop"].flatMap(Self.date),
                  stop > earliest, start < latest else { currentProgramme = nil; return }
            currentProgramme = (channel, start, stop)
            title = ""; subtitle = ""; desc = ""
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch element {
        case "display-name":
            if inDisplayName, let id = currentChannel, !value.isEmpty { channelNames[id, default: []].append(value) }
            inDisplayName = false
        case "channel":
            currentChannel = nil
        case "title" where currentProgramme != nil:
            if title.isEmpty { title = value }
        case "sub-title" where currentProgramme != nil:
            subtitle = value
        case "desc" where currentProgramme != nil:
            desc = value
        case "programme":
            if let programme = currentProgramme {
                raw[programme.channel, default: []].append(EPGProgram(
                    start: programme.start, stop: programme.stop,
                    title: title.isEmpty ? "No information" : title,
                    subtitle: subtitle.isEmpty ? nil : subtitle,
                    description: desc.isEmpty ? nil : desc))
            }
            currentProgramme = nil
        default: break
        }
        text = ""
    }
}

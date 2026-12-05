import Combine
import Foundation

/// One folder or audio file on a WebDAV server (the source's WebDavEntry
/// in music/MusicWebDav.kt).
struct WebDavEntry: Identifiable, Hashable {
    let name: String
    let url: String
    let isDirectory: Bool
    let size: Int64
    var id: String { url }

    var fileExtension: String { (name as NSString).pathExtension.lowercased() }
    var isAudio: Bool { MusicWebDav.audioExtensions.contains(fileExtension) }
    /// An audio file AVPlayer can decode (OGG / Opus / WMA can't play here).
    var isPlayableAudio: Bool { isAudio && !MusicWebDav.unsupportedExtensions.contains(fileExtension) }
    /// The file name without its extension, as the source's rows show it.
    var displayTitle: String {
        guard !isDirectory else { return name }
        let stripped = (name as NSString).deletingPathExtension
        return stripped.isEmpty ? name : stripped
    }
}

/// A deliberately small WebDAV client for the Music section (the source's
/// music/MusicWebDav.kt). It lists one collection with PROPFIND (Depth 1,
/// displayname / resourcetype / getcontentlength) and streams audio files
/// as ordinary HTTP URLs, with the server's Basic auth header attached.
/// The URL, username and password live in the Keychain (the source keeps
/// them in the private "nuvio_music_webdav" preferences).
@MainActor
final class MusicWebDav: ObservableObject {
    static let shared = MusicWebDav()

    struct Config: Codable, Equatable {
        let url: String
        let username: String
        let password: String
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// The source's audioExtensions.
    nonisolated static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "flac", "ogg", "oga", "opus", "wav", "wma", "m4b"]
    /// Formats AVPlayer can't decode: listed, but not queued.
    nonisolated static let unsupportedExtensions: Set<String> = ["ogg", "oga", "opus", "wma"]

    @Published private(set) var config: Config?
    private let keychainAccount = "music-webdav"

    private init() {
        if let data = KeychainStore.load(account: keychainAccount) {
            config = try? JSONDecoder().decode(Config.self, from: data)
        }
    }

    var isConfigured: Bool { !(config?.url.isEmpty ?? true) }

    /// Trims and adds the trailing slash (the source's save()).
    nonisolated static func normalize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix("/") ? trimmed : trimmed + "/"
    }

    /// Verifies the server by listing its root before keeping the new
    /// configuration (the source's connect()). Returns an error message.
    func connect(url raw: String, username: String, password: String) async -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") else {
            return "The server URL must start with http:// or https://."
        }
        let candidate = Config(url: Self.normalize(trimmed),
                               username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                               password: password)
        do {
            _ = try await Self.list(candidate, url: candidate.url)
        } catch {
            return error.localizedDescription
        }
        config = candidate
        if let data = try? JSONEncoder().encode(candidate) { KeychainStore.save(data, account: keychainAccount) }
        return nil
    }

    func disconnect() {
        config = nil
        KeychainStore.clear(account: keychainAccount)
    }

    /// Lists one collection of the saved server.
    func list(_ url: String) async throws -> [WebDavEntry] {
        guard let config, !config.url.isEmpty else { throw Failure(message: "Add a WebDAV server first.") }
        return try await Self.list(config, url: url)
    }

    /// Headers for the player (and downloads) when they open a URL from
    /// this server: Basic auth, only for the same scheme and host.
    func headers(for url: URL) -> [String: String] {
        guard let config, !config.username.isEmpty,
              let server = URL(string: config.url),
              url.scheme?.lowercased() == server.scheme?.lowercased(),
              url.host?.lowercased() == server.host?.lowercased() else { return [:] }
        return ["Authorization": Self.basicAuth(config)]
    }

    /// A queue item for an audio file: the source's webDavSong (artist
    /// "WebDAV", id "webdav:" + URL). The URL carries no credentials;
    /// the player adds the auth header.
    nonisolated static func item(for entry: WebDavEntry) -> MusicItem {
        MusicItem(kind: .song, title: entry.displayTitle, subtitle: "WebDAV", thumbnail: nil,
                  videoId: "webdav:\(entry.url)", browseId: nil, duration: nil,
                  streamURL: URL(string: entry.url))
    }

    // MARK: - HTTP

    nonisolated static func basicAuth(_ config: Config) -> String {
        "Basic " + Data("\(config.username):\(config.password)".utf8).base64EncodedString()
    }

    nonisolated static func list(_ config: Config, url: String) async throws -> [WebDavEntry] {
        guard let target = URL(string: url) else { throw Failure(message: "That folder address isn't valid.") }
        var request = URLRequest(url: target)
        request.httpMethod = "PROPFIND"
        request.timeoutInterval = 45
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml, text/xml", forHTTPHeaderField: "Accept")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if !config.username.isEmpty {
            request.setValue(basicAuth(config), forHTTPHeaderField: "Authorization")
        }
        request.httpBody = Data("""
        <?xml version="1.0" encoding="utf-8" ?>
        <d:propfind xmlns:d="DAV:">
          <d:prop>
            <d:displayname />
            <d:resourcetype />
            <d:getcontentlength />
          </d:prop>
        </d:propfind>
        """.utf8)
        let result: (Data, URLResponse)
        do {
            result = try await URLSession.shared.data(for: request)
        } catch {
            throw Failure(message: "Couldn't reach the server: \(error.localizedDescription)")
        }
        let data = result.0
        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if status == 401 || status == 403 {
                throw Failure(message: "The server didn't accept that username and password (HTTP \(status)).")
            }
            throw Failure(message: "WebDAV returned HTTP \(status).")
        }
        return parseEntries(data, baseUrl: url)
    }

    /// Multistatus -> entries: hrefs resolved against the folder URL, the
    /// folder itself skipped, folders first, then by name.
    nonisolated static func parseEntries(_ data: Data, baseUrl: String) -> [WebDavEntry] {
        let delegate = PropfindParser()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        parser.parse()

        let base = URL(string: baseUrl)
        let basePath = base.map { normalizedPath($0) } ?? ""
        var entries: [WebDavEntry] = []
        for raw in delegate.responses {
            let href = raw.href.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !href.isEmpty, let resolved = resolve(href, against: base) else { continue }
            if normalizedPath(resolved) == basePath { continue }
            let display = raw.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = display.isEmpty ? decodeName(resolved) : display
            guard raw.isDirectory || !name.isEmpty else { continue }
            entries.append(WebDavEntry(name: name.isEmpty ? "Folder" : name, url: resolved.absoluteString,
                                       isDirectory: raw.isDirectory, size: raw.size))
        }
        return entries.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Relative hrefs (what most servers send) resolve against the folder;
    /// hrefs with unescaped characters are escaped first.
    nonisolated static func resolve(_ href: String, against base: URL?) -> URL? {
        if let url = URL(string: href, relativeTo: base) { return url.absoluteURL }
        let escaped = href.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? href
        return URL(string: escaped, relativeTo: base)?.absoluteURL
    }

    /// The decoded path without its trailing slash, for comparing a
    /// response with the folder that was asked for.
    nonisolated static func normalizedPath(_ url: URL) -> String {
        let path = url.path.removingPercentEncoding ?? url.path
        return path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    nonisolated static func decodeName(_ url: URL) -> String {
        url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
    }

    /// The source's parentUrl: one level up, never above the root.
    nonisolated static func parentUrl(_ url: String, root: String) -> String {
        guard url != root else { return root }
        var trimmed = url
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let cut = trimmed.range(of: "/", options: .backwards),
              trimmed.distance(from: trimmed.startIndex, to: cut.lowerBound) > 8 else { return root }
        let parent = String(trimmed[..<cut.upperBound])
        return parent.count >= root.count ? parent : root
    }

    /// The source's folderLabel: "Music library" at the root, else the
    /// decoded last path segment.
    nonisolated static func folderLabel(_ url: String, root: String) -> String {
        if url == root { return "Music library" }
        var trimmed = url.removingPercentEncoding ?? url
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        let last = trimmed.components(separatedBy: "/").last ?? ""
        return last.isEmpty ? "Folder" : last
    }
}

extension MusicItem {
    var isWebDav: Bool { videoId?.hasPrefix("webdav:") ?? false }
}

/// XMLParser delegate for a PROPFIND multistatus. Namespaces are
/// processed, so element names arrive without their "d:" prefix.
private final class PropfindParser: NSObject, XMLParserDelegate {
    struct Response {
        var href = ""
        var displayName = ""
        var isDirectory = false
        var size: Int64 = 0
    }

    private(set) var responses: [Response] = []
    private var current: Response?
    private var text = ""
    private var capturing = false

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "response":
            current = Response()
        case "href", "displayname", "getcontentlength":
            text = ""
            capturing = true
        case "collection":
            current?.isDirectory = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturing { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        switch elementName {
        case "response":
            if let current { responses.append(current) }
            current = nil
        case "href":
            // Only the response's own href (not one nested in a property).
            if current?.href.isEmpty == true { current?.href = text }
            capturing = false
        case "displayname":
            current?.displayName = text
            capturing = false
        case "getcontentlength":
            current?.size = Int64(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            capturing = false
        default:
            break
        }
    }
}

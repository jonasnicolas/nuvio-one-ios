import Combine
import CryptoKit
import Foundation

/// Navidrome / Subsonic (the source's music/MusicNavidrome.kt): token
/// auth (u, t = MD5(password + salt), s, v 1.16.1, c Nuvio, f json); only
/// the token and salt are kept (in the Keychain), never the password.
/// Browse newest albums (getAlbumList2) and playlists, open an album or
/// playlist, stream with /rest/stream?format=raw, art from getCoverArt,
/// scrobble now-playing + submission, star / unstar for likes.
@MainActor
final class Navidrome: ObservableObject {
    static let shared = Navidrome()

    struct Config: Codable, Equatable {
        let url: String
        let username: String
        let token: String
        let salt: String
    }

    struct Album: Identifiable, Hashable {
        let id: String
        let name: String
        let artist: String
        let cover: URL?
        let songCount: Int
        let isPlaylist: Bool
    }

    @Published private(set) var config: Config?
    private let keychainAccount = "navidrome"
    private static let apiVersion = "1.16.1"
    private static let client = "Nuvio"

    private init() {
        if let data = KeychainStore.load(account: keychainAccount) {
            config = try? JSONDecoder().decode(Config.self, from: data)
        }
    }

    var isConnected: Bool { config != nil }

    /// Tests the server with `ping`, then stores only the token and salt.
    func connect(url raw: String, username: String, password: String) async -> String? {
        let base = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard base.hasPrefix("http://") || base.hasPrefix("https://") else {
            return "The server URL must start with http:// or https://."
        }
        var bytes = [UInt8](repeating: 0, count: 8)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let salt = bytes.map { String(format: "%02x", $0) }.joined()
        let candidate = Config(url: base, username: username.trimmingCharacters(in: .whitespaces),
                               token: Self.md5(password + salt), salt: salt)
        guard let root = await Self.request(candidate, "ping", [:]) else {
            return "Couldn't reach the server, or it didn't accept that username and password."
        }
        if root["status"] as? String != "ok" {
            return ((root["error"] as? [String: Any])?["message"] as? String) ?? "The server refused the sign-in."
        }
        config = candidate
        if let data = try? JSONEncoder().encode(candidate) { KeychainStore.save(data, account: keychainAccount) }
        return nil
    }

    func disconnect() {
        config = nil
        KeychainStore.clear(account: keychainAccount)
    }

    func newestAlbums(limit: Int = 60) async -> [Album] {
        guard let config, let root = await Self.request(config, "getAlbumList2",
                                                         ["type": "newest", "size": String(limit), "offset": "0"]) else { return [] }
        let list = (root["albumList2"] as? [String: Any])?["album"] as? [[String: Any]] ?? []
        return list.compactMap { item in
            guard let id = AddonJSON.string(item["id"]) else { return nil }
            return Album(id: id, name: (item["name"] as? String) ?? (item["title"] as? String) ?? "Album",
                         artist: (item["artist"] as? String) ?? "", cover: Self.coverURL(config, item["coverArt"]),
                         songCount: AddonJSON.int(item["songCount"]) ?? 0, isPlaylist: false)
        }
    }

    func playlists() async -> [Album] {
        guard let config, let root = await Self.request(config, "getPlaylists", [:]) else { return [] }
        let list = (root["playlists"] as? [String: Any])?["playlist"] as? [[String: Any]] ?? []
        return list.compactMap { item in
            guard let id = AddonJSON.string(item["id"]) else { return nil }
            return Album(id: id, name: (item["name"] as? String) ?? "Playlist",
                         artist: (item["owner"] as? String) ?? "", cover: Self.coverURL(config, item["coverArt"]),
                         songCount: AddonJSON.int(item["songCount"]) ?? 0, isPlaylist: true)
        }
    }

    /// getAlbum -> album.song[] / getPlaylist -> playlist.entry[].
    func songs(of album: Album) async -> [MusicItem] {
        guard let config else { return [] }
        let root = await Self.request(config, album.isPlaylist ? "getPlaylist" : "getAlbum", ["id": album.id])
        let node = root?[album.isPlaylist ? "playlist" : "album"] as? [String: Any]
        let list = node?[album.isPlaylist ? "entry" : "song"] as? [[String: Any]] ?? []
        return list.compactMap { item in
            guard let id = AddonJSON.string(item["id"]) else { return nil }
            let duration = AddonJSON.int(item["duration"]) ?? 0
            let artist = (item["artist"] as? String) ?? "Navidrome"
            return MusicItem(kind: .song, title: (item["title"] as? String) ?? "Unknown track",
                             subtitle: artist, thumbnail: Self.coverURL(config, item["coverArt"]),
                             videoId: "navidrome:\(id)", browseId: nil,
                             duration: String(format: "%d:%02d", duration / 60, duration % 60),
                             streamURL: Self.apiURL(config, "stream", ["id": id, "format": "raw"]))
        }
    }

    /// Subsonic scrobble: submission=false when a track starts (now
    /// playing), true once it passes the threshold.
    func scrobble(_ item: MusicItem, submission: Bool) {
        guard let config, let id = Self.serverId(item) else { return }
        Task { _ = await Self.request(config, "scrobble", ["id": id, "submission": submission ? "true" : "false"]) }
    }

    func setStarred(_ item: MusicItem, _ starred: Bool) {
        guard let config, let id = Self.serverId(item) else { return }
        Task { _ = await Self.request(config, starred ? "star" : "unstar", ["id": id]) }
    }

    static func serverId(_ item: MusicItem) -> String? {
        guard let videoId = item.videoId, videoId.hasPrefix("navidrome:") else { return nil }
        return String(videoId.dropFirst("navidrome:".count))
    }

    // MARK: - HTTP

    nonisolated static func apiURL(_ config: Config, _ endpoint: String, _ params: [String: String]) -> URL? {
        var components = URLComponents(string: "\(config.url)/rest/\(endpoint)")
        var items = [URLQueryItem(name: "u", value: config.username),
                     URLQueryItem(name: "t", value: config.token),
                     URLQueryItem(name: "s", value: config.salt),
                     URLQueryItem(name: "v", value: apiVersion),
                     URLQueryItem(name: "c", value: client),
                     URLQueryItem(name: "f", value: "json")]
        items += params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        components?.queryItems = items
        return components?.url
    }

    nonisolated static func coverURL(_ config: Config, _ cover: Any?) -> URL? {
        guard let id = AddonJSON.string(cover) else { return nil }
        return apiURL(config, "getCoverArt", ["id": id, "size": "480"])
    }

    nonisolated static func request(_ config: Config, _ endpoint: String, _ params: [String: String]) async -> [String: Any]? {
        guard let url = apiURL(config, endpoint, params) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: result.0) as? [String: Any] else { return nil }
        return json["subsonic-response"] as? [String: Any]
    }

    nonisolated static func md5(_ value: String) -> String {
        Insecure.MD5.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

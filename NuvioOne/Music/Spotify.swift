import AuthenticationServices
import Combine
import CryptoKit
import Foundation
import Security
import UIKit

// Spotify playlist import, ported from the source's music/MusicSpotifyApi.kt,
// MusicSpotifyImport.kt and MusicSpotifyLink.kt. The account path is
// Authorization Code + PKCE (no client secret anywhere). The TV links through
// a QR page and a LAN callback; the iPad signs in directly with
// ASWebAuthenticationSession and the redirect homeyo://spotify-callback.
// Not ported (on purpose): the sp_dc cookie / web-player token path
// (SpotifyLoginActivity, MusicSpotifyWebSession, MusicSpotifyWebSync).

/// A Spotify account token pair. Never log these values.
struct SpotifyTokens: Codable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
    var displayName: String?
}

struct SpotifyProfile {
    let id: String
    let displayName: String
    let country: String?
    let product: String?
}

struct SpotifyPlaylist: Identifiable, Hashable {
    let id: String
    let name: String
    let ownerName: String?
    let trackCount: Int
    let collaborative: Bool
}

struct SpotifyTrack: Hashable {
    let id: String
    let title: String
    let artists: String
    let album: String?
    let durationMs: Int
    let isLocal: Bool
}

/// A playlist's name and tracks, before matching.
struct SpotifyTrackList {
    let name: String
    let tracks: [SpotifyTrack]
}

struct SpotifyError: LocalizedError {
    let message: String
    /// True when Spotify refused the sign-in itself (revoked / expired grant).
    var authRejected: Bool = false

    init(_ message: String, authRejected: Bool = false) {
        self.message = message
        self.authRejected = authRejected
    }

    var errorDescription: String? { message }
}

// MARK: - Sign-in

/// Presents the Spotify sign-in sheet over the window captured when the
/// sign-in started (SpotifyAuth.keyWindow()).
final class SpotifyPresentationProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let anchor: ASPresentationAnchor

    init(anchor: ASPresentationAnchor) {
        self.anchor = anchor
        super.init()
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor
    }
}

/// The Spotify account (MusicSpotifyLink.kt): PKCE sign-in, tokens in the
/// Keychain, refresh one minute before expiry, sign out.
@MainActor
final class SpotifyAuth: ObservableObject {
    static let shared = SpotifyAuth()

    static let redirectURI = "homeyo://spotify-callback"
    static let callbackScheme = "homeyo"
    static let scopes = "playlist-read-private playlist-read-collaborative user-library-read"
    private static let keychainAccount = "spotify-tokens"

    @Published private(set) var displayName: String?
    @Published private(set) var isSignedIn = false
    @Published private(set) var isSigningIn = false
    @Published var lastError: String?

    private var tokens: SpotifyTokens?
    private var session: ASWebAuthenticationSession?
    /// presentationContextProvider is weak: keep the provider here.
    private var presenter: SpotifyPresentationProvider?
    private var refreshTask: Task<SpotifyTokens, Error>?

    static var clientId: String {
        let raw = Bundle.main.object(forInfoDictionaryKey: "SPOTIFY_CLIENT_ID") as? String ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // An unexpanded build setting is as good as missing.
        return trimmed.hasPrefix("$(") ? "" : trimmed
    }

    private init() {
        if let data = KeychainStore.load(account: Self.keychainAccount),
           let saved = try? JSONDecoder().decode(SpotifyTokens.self, from: data) {
            tokens = saved
            isSignedIn = true
            displayName = saved.displayName
        }
    }

    // MARK: Sign in

    func signIn() {
        guard !isSigningIn else { return }
        let clientId = Self.clientId
        guard !clientId.isEmpty else {
            lastError = "Spotify isn't set up in this build (SPOTIFY_CLIENT_ID is missing)."
            return
        }
        let verifier = Self.randomToken(64)
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Self.randomToken(24)
        let query: [(String, String)] = [
            ("client_id", clientId),
            ("response_type", "code"),
            ("redirect_uri", Self.redirectURI),
            ("code_challenge_method", "S256"),
            ("code_challenge", challenge),
            ("state", state),
            ("scope", Self.scopes),
        ]
        guard let url = URL(string: "https://accounts.spotify.com/authorize?" + Self.formEncode(query)) else {
            lastError = "Couldn't open the Spotify sign-in page."
            return
        }
        let authSession = ASWebAuthenticationSession(url: url, callbackURLScheme: Self.callbackScheme) { callbackURL, error in
            Task { @MainActor in
                await SpotifyAuth.shared.finishSignIn(callbackURL: callbackURL, error: error,
                                                      state: state, verifier: verifier, clientId: clientId)
            }
        }
        let provider = SpotifyPresentationProvider(anchor: Self.keyWindow())
        presenter = provider
        authSession.presentationContextProvider = provider
        authSession.prefersEphemeralWebBrowserSession = false
        session = authSession
        lastError = nil
        isSigningIn = true
        if !authSession.start() {
            session = nil
            isSigningIn = false
            lastError = "Couldn't open the Spotify sign-in page."
        }
    }

    private func finishSignIn(callbackURL: URL?, error: Error?, state: String, verifier: String, clientId: String) async {
        session = nil
        presenter = nil
        if let error {
            isSigningIn = false
            if let authError = error as? ASWebAuthenticationSessionError, authError.code == .canceledLogin {
                return
            }
            lastError = "Spotify sign-in failed: \(error.localizedDescription)"
            return
        }
        guard let callbackURL,
              let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) else {
            isSigningIn = false
            lastError = "Spotify didn't send a sign-in code back. Try again."
            return
        }
        let items: [URLQueryItem] = components.queryItems ?? []
        let errorValue = items.first(where: { $0.name == "error" })?.value
        let stateValue = items.first(where: { $0.name == "state" })?.value
        let codeValue = items.first(where: { $0.name == "code" })?.value
        if let errorValue {
            isSigningIn = false
            lastError = errorValue == "access_denied"
                ? "Spotify said: access denied. Allow Homeyo on the Spotify page to sign in."
                : "Spotify said: \(errorValue)"
            return
        }
        guard stateValue == state else {
            isSigningIn = false
            lastError = "Spotify's answer didn't match this sign-in. Try again."
            return
        }
        guard let code = codeValue, !code.isEmpty else {
            isSigningIn = false
            lastError = "Spotify didn't send a sign-in code back. Try again."
            return
        }
        do {
            let fresh = try await SpotifyAPI.exchangeCode(clientId: clientId, code: code, verifier: verifier,
                                                          redirectURI: Self.redirectURI)
            tokens = fresh
            persist()
            isSignedIn = true
            lastError = nil
            await refreshProfile()
        } catch {
            lastError = error.localizedDescription
        }
        isSigningIn = false
    }

    /// Reads /me and keeps the display name with the tokens.
    func refreshProfile() async {
        guard isSignedIn, let profile = try? await SpotifyAPI.profile() else { return }
        displayName = profile.displayName
        tokens?.displayName = profile.displayName
        persist()
    }

    /// The key window of the active scene, for the sign-in sheet.
    static func keyWindow() -> UIWindow {
        let scenes: [UIWindowScene] = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes where scene.activationState == .foregroundActive {
            if let window = scene.windows.first(where: { $0.isKeyWindow }) { return window }
        }
        for scene in scenes {
            if let window = scene.windows.first(where: { $0.isKeyWindow }) { return window }
        }
        if let window = scenes.first?.windows.first { return window }
        return UIWindow()
    }

    // MARK: Tokens

    /// A valid access token, refreshed when it expires within a minute
    /// (MusicSpotifyLink.ensureAccessToken).
    func accessToken(forceRefresh: Bool = false) async throws -> String {
        guard let current = tokens else {
            throw SpotifyError("Sign in to Spotify first.")
        }
        if !forceRefresh && current.expiresAt.timeIntervalSinceNow > 60 {
            return current.accessToken
        }
        if let running = refreshTask {
            return try await running.value.accessToken
        }
        guard let refresh = current.refreshToken, !refresh.isEmpty else {
            signOut()
            lastError = "Your Spotify sign-in has expired. Sign in again."
            throw SpotifyError("Your Spotify sign-in has expired. Sign in again.")
        }
        let clientId = Self.clientId
        let task = Task<SpotifyTokens, Error> {
            try await SpotifyAPI.refreshTokens(clientId: clientId, refreshToken: refresh)
        }
        refreshTask = task
        do {
            var fresh = try await task.value
            refreshTask = nil
            if fresh.refreshToken == nil || fresh.refreshToken?.isEmpty == true {
                fresh.refreshToken = refresh
            }
            fresh.displayName = tokens?.displayName
            tokens = fresh
            persist()
            return fresh.accessToken
        } catch {
            refreshTask = nil
            if let spotifyError = error as? SpotifyError, spotifyError.authRejected {
                signOut()
                lastError = spotifyError.message + " Sign in to Spotify again."
            }
            throw error
        }
    }

    func signOut() {
        session?.cancel()
        session = nil
        presenter = nil
        refreshTask?.cancel()
        refreshTask = nil
        tokens = nil
        KeychainStore.clear(account: Self.keychainAccount)
        isSignedIn = false
        isSigningIn = false
        displayName = nil
        lastError = nil
        SpotifyImporter.shared.reset()
    }

    private func persist() {
        guard let tokens, let data = try? JSONEncoder().encode(tokens) else { return }
        KeychainStore.save(data, account: Self.keychainAccount)
    }

    // MARK: Helpers

    static func randomToken(_ bytes: Int) -> String {
        var data = [UInt8](repeating: 0, count: bytes)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes, &data)
        if status != errSecSuccess {
            for index in 0..<bytes { data[index] = UInt8.random(in: 0...255) }
        }
        return base64URL(Data(data))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func formEncode(_ pairs: [(String, String)]) -> String {
        pairs.map { pair -> String in
            let key = pair.0.addingPercentEncoding(withAllowedCharacters: unreserved) ?? pair.0
            let value = pair.1.addingPercentEncoding(withAllowedCharacters: unreserved) ?? pair.1
            return key + "=" + value
        }
        .joined(separator: "&")
    }
}

// MARK: - Web API

/// The small part of Spotify's Web API the Music section needs
/// (MusicSpotifyApi.kt): token exchange and refresh, the profile, the
/// account's playlists, Liked Songs and playlist tracks.
@MainActor
enum SpotifyAPI {
    static let tokenURL = "https://accounts.spotify.com/api/token"
    static let apiURL = "https://api.spotify.com/v1"
    static let maxPages = 200

    // MARK: Tokens

    static func exchangeCode(clientId: String, code: String, verifier: String, redirectURI: String) async throws -> SpotifyTokens {
        try await postToken([
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", redirectURI),
            ("client_id", clientId),
            ("code_verifier", verifier),
        ])
    }

    static func refreshTokens(clientId: String, refreshToken: String) async throws -> SpotifyTokens {
        try await postToken([
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", clientId),
        ])
    }

    private static func postToken(_ form: [(String, String)]) async throws -> SpotifyTokens {
        guard let url = URL(string: tokenURL) else { throw SpotifyError("Spotify's sign-in address is invalid.") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(SpotifyAuth.formEncode(form).utf8)
        let result: (Data, URLResponse)
        do {
            result = try await URLSession.shared.data(for: request)
        } catch {
            throw SpotifyError("Couldn't reach Spotify: \(error.localizedDescription)")
        }
        let data = result.0
        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            // 400 invalid_grant / invalid_client: the sign-in itself was refused.
            throw SpotifyError(spotifySaid(data, status: status), authRejected: status == 400 || status == 401)
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let access = nonEmpty(json["access_token"]) else {
            throw SpotifyError("Spotify said: no access token in the answer.")
        }
        let expiresIn = max((json["expires_in"] as? NSNumber)?.doubleValue ?? 3600, 60)
        return SpotifyTokens(accessToken: access,
                             refreshToken: nonEmpty(json["refresh_token"]),
                             expiresAt: Date().addingTimeInterval(expiresIn),
                             displayName: nil)
    }

    // MARK: Endpoints

    static func profile() async throws -> SpotifyProfile {
        let json = try await getJSON(apiURL + "/me")
        let id = nonEmpty(json["id"]) ?? ""
        return SpotifyProfile(id: id,
                              displayName: nonEmpty(json["display_name"]) ?? id,
                              country: nonEmpty(json["country"]),
                              product: nonEmpty(json["product"]))
    }

    static func playlists() async throws -> [SpotifyPlaylist] {
        var result: [SpotifyPlaylist] = []
        var next: String? = apiURL + "/me/playlists?limit=50"
        var page = 0
        while let url = next, page < maxPages {
            let json = try await getJSON(url)
            let items = json["items"] as? [Any] ?? []
            for case let item as [String: Any] in items {
                guard let id = nonEmpty(item["id"]) else { continue }
                // "tracks" in the classic shape; newer answers call it "items".
                let tracks = (item["tracks"] as? [String: Any]) ?? (item["items"] as? [String: Any])
                let owner = item["owner"] as? [String: Any]
                result.append(SpotifyPlaylist(id: id,
                                              name: nonEmpty(item["name"]) ?? "Spotify playlist",
                                              ownerName: nonEmpty(owner?["display_name"]),
                                              trackCount: (tracks?["total"] as? NSNumber)?.intValue ?? 0,
                                              collaborative: (item["collaborative"] as? Bool) ?? false))
            }
            next = nonEmpty(json["next"])
            page += 1
        }
        return result
    }

    /// The number of Liked Songs (one-item page, "total").
    static func likedCount() async throws -> Int {
        let json = try await getJSON(apiURL + "/me/tracks?limit=1")
        return (json["total"] as? NSNumber)?.intValue ?? 0
    }

    static func likedTracks() async throws -> [SpotifyTrack] {
        try await pagedTracks(apiURL + "/me/tracks?limit=50")
    }

    static func playlistTracks(_ playlistId: String) async throws -> [SpotifyTrack] {
        let id = playlistId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? playlistId
        do {
            return try await pagedTracks(apiURL + "/playlists/\(id)/tracks?limit=100")
        } catch let first as SpotifyHTTPError {
            // Newer Web API versions moved this to /items; keep the first
            // answer's message if that fails too.
            guard first.status == 403 || first.status == 404 || first.status == 410 else { throw first }
            do {
                return try await pagedTracks(apiURL + "/playlists/\(id)/items?limit=100")
            } catch {
                throw first
            }
        }
    }

    private static func pagedTracks(_ first: String) async throws -> [SpotifyTrack] {
        var result: [SpotifyTrack] = []
        var next: String? = first
        var page = 0
        while let url = next, page < maxPages {
            let json = try await getJSON(url)
            let items = json["items"] as? [Any] ?? []
            for case let entry as [String: Any] in items {
                // A removed or unavailable entry has track = null.
                let track = (entry["track"] as? [String: Any]) ?? (entry["item"] as? [String: Any])
                if let parsed = parseTrack(track) { result.append(parsed) }
            }
            next = nonEmpty(json["next"])
            page += 1
        }
        return result
    }

    private static func parseTrack(_ json: [String: Any]?) -> SpotifyTrack? {
        guard let json, let title = nonEmpty(json["name"]) else { return nil }
        let isLocal = (json["is_local"] as? Bool) ?? false
        // Local files have no id; they are skipped at matching time anyway.
        let id = nonEmpty(json["id"]) ?? nonEmpty(json["uri"]) ?? ""
        if id.isEmpty && !isLocal { return nil }
        var artistNames: [String] = []
        for case let artist as [String: Any] in (json["artists"] as? [Any] ?? []) {
            if let name = nonEmpty(artist["name"]) { artistNames.append(name) }
        }
        let album = json["album"] as? [String: Any]
        return SpotifyTrack(id: id,
                            title: title,
                            artists: artistNames.joined(separator: ", "),
                            album: nonEmpty(album?["name"]),
                            durationMs: (json["duration_ms"] as? NSNumber)?.intValue ?? 0,
                            isLocal: isLocal)
    }

    // MARK: Requests

    /// GET with the account token. 401: refresh once, then sign out.
    /// 429: one retry after Retry-After (1-10 s). Other errors carry
    /// Spotify's own message ("Spotify said: ...").
    private static func getJSON(_ urlString: String) async throws -> [String: Any] {
        guard let url = URL(string: urlString) else { throw SpotifyError("Spotify said: bad address \(urlString)") }
        var token = try await SpotifyAuth.shared.accessToken()
        var refreshed = false
        var retriedRateLimit = false
        while true {
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let result: (Data, URLResponse)
            do {
                result = try await URLSession.shared.data(for: request)
            } catch {
                throw SpotifyError("Couldn't reach Spotify: \(error.localizedDescription)")
            }
            let data = result.0
            let http = result.1 as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            if status == 401 {
                if !refreshed {
                    refreshed = true
                    token = try await SpotifyAuth.shared.accessToken(forceRefresh: true)
                    continue
                }
                let said = spotifySaid(data, status: status)
                SpotifyAuth.shared.signOut()
                let message = said + ". Your Spotify sign-in has expired; sign in again."
                SpotifyAuth.shared.lastError = message
                throw SpotifyError(message)
            }
            if status == 429 && !retriedRateLimit {
                retriedRateLimit = true
                let header = http?.value(forHTTPHeaderField: "Retry-After") ?? ""
                let seconds = min(max(Int(header.trimmingCharacters(in: .whitespaces)) ?? 2, 1), 10)
                try await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
                continue
            }
            guard (200..<300).contains(status) else {
                throw SpotifyHTTPError(status: status, message: spotifySaid(data, status: status))
            }
            guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                throw SpotifyError("Spotify said: the answer wasn't readable.")
            }
            return json
        }
    }

    /// "Spotify said: <message>" from either error shape:
    /// {"error": {"status": 403, "message": "..."}} (Web API) or
    /// {"error": "invalid_grant", "error_description": "..."} (accounts).
    static func spotifySaid(_ data: Data, status: Int) -> String {
        var message: String?
        if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            if let error = json["error"] as? [String: Any] {
                message = nonEmpty(error["message"])
            } else {
                message = nonEmpty(json["error_description"]) ?? nonEmpty(json["error"])
            }
        }
        if let message {
            return "Spotify said: \(message) (HTTP \(status))"
        }
        return "Spotify said: HTTP \(status)"
    }

    nonisolated static func nonEmpty(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// A non-2xx Web API answer; its description is already "Spotify said: ...".
struct SpotifyHTTPError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }
}

// MARK: - Import

/// Public playlist links (MusicSpotifyImport.kt, no account) and the
/// matching of Spotify tracks to YouTube Music songs.
@MainActor
enum SpotifyImport {
    /// The source imports at most 100 tracks from a public link.
    static let publicLinkLimit = 100

    /// The playlist id from open.spotify.com/playlist/<id> or spotify:playlist:<id>.
    nonisolated static func playlistId(from link: String) -> String? {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = try? NSRegularExpression(pattern: "(?:playlist/|playlist:)([A-Za-z0-9]+)") else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              let idRange = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[idRange])
    }

    /// Reads the public embed page's __NEXT_DATA__ entity: name + trackList
    /// (title, subtitle = artists), capped at 100.
    static func publicPlaylist(_ link: String) async throws -> SpotifyTrackList {
        guard let id = playlistId(from: link) else {
            throw SpotifyError("Paste a Spotify playlist link, for example https://open.spotify.com/playlist/…")
        }
        guard let url = URL(string: "https://open.spotify.com/embed/playlist/\(id)") else {
            throw SpotifyError("Paste a Spotify playlist link, for example https://open.spotify.com/playlist/…")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 45
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36",
                         forHTTPHeaderField: "User-Agent")
        let result: (Data, URLResponse)
        do {
            result = try await URLSession.shared.data(for: request)
        } catch {
            throw SpotifyError("Couldn't reach Spotify: \(error.localizedDescription)")
        }
        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw SpotifyError("Spotify said: HTTP \(status) for this playlist link.")
        }
        let html = String(decoding: result.0, as: UTF8.self)
        let entity = try parseEntity(html)
        let name = SpotifyAPI.nonEmpty(entity["name"]) ?? "Spotify playlist"
        guard let list = entity["trackList"] as? [Any] else {
            throw SpotifyError("This playlist has no tracks.")
        }
        var tracks: [SpotifyTrack] = []
        for case let entry as [String: Any] in list.prefix(publicLinkLimit) {
            guard let title = SpotifyAPI.nonEmpty(entry["title"]) else { continue }
            tracks.append(SpotifyTrack(id: SpotifyAPI.nonEmpty(entry["uri"]) ?? SpotifyAPI.nonEmpty(entry["uid"]) ?? title,
                                       title: title,
                                       artists: SpotifyAPI.nonEmpty(entry["subtitle"]) ?? "",
                                       album: nil,
                                       durationMs: (entry["duration"] as? NSNumber)?.intValue ?? 0,
                                       isLocal: false))
        }
        if tracks.isEmpty { throw SpotifyError("This playlist has no tracks.") }
        return SpotifyTrackList(name: name, tracks: tracks)
    }

    /// props.pageProps.state.data.entity from the __NEXT_DATA__ script.
    nonisolated static func parseEntity(_ html: String) throws -> [String: Any] {
        let marker = "<script id=\"__NEXT_DATA__\" type=\"application/json\">"
        guard let start = html.range(of: marker),
              let end = html.range(of: "</script>", range: start.upperBound..<html.endIndex) else {
            throw SpotifyError("Spotify didn't return playlist details.")
        }
        let jsonText = String(html[start.upperBound..<end.lowerBound])
        guard let root = (try? JSONSerialization.jsonObject(with: Data(jsonText.utf8))) as? [String: Any],
              let props = root["props"] as? [String: Any],
              let pageProps = props["pageProps"] as? [String: Any],
              let state = pageProps["state"] as? [String: Any],
              let data = state["data"] as? [String: Any],
              let entity = data["entity"] as? [String: Any] else {
            throw SpotifyError("Spotify didn't return playlist details.")
        }
        return entity
    }

    /// Matches each track to the first YouTube Music song (with a video id)
    /// for "title artist", 12 s per track. Duplicates are dropped.
    static func match(_ tracks: [SpotifyTrack], progress: @escaping (Int, Int) -> Void) async -> [MusicItem] {
        var found: [MusicItem] = []
        var seen = Set<String>()
        let total = tracks.count
        progress(0, total)
        for (index, track) in tracks.enumerated() {
            if Task.isCancelled { break }
            let query = [track.title, track.artists].filter { !$0.isEmpty }.joined(separator: " ")
            if !track.isLocal, !query.isEmpty, let item = await firstSong(for: query),
               let videoId = item.videoId, seen.insert(videoId).inserted {
                found.append(item)
            }
            progress(index + 1, total)
        }
        return found
    }

    nonisolated static func firstSong(for query: String) async -> MusicItem? {
        await withTaskGroup(of: MusicItem?.self, returning: MusicItem?.self) { group in
            group.addTask {
                let results: [MusicItem] = await MusicClient.search(query)
                return results.first(where: { $0.kind == .song && $0.videoId != nil })
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                return nil
            }
            let first: MusicItem?? = await group.next()
            group.cancelAll()
            return first ?? nil
        }
    }
}

// MARK: - Import state

/// The Spotify screen's state, kept outside the view so an import keeps
/// running (and its progress stays visible) when the tab changes.
@MainActor
final class SpotifyImporter: ObservableObject {
    static let shared = SpotifyImporter()

    @Published private(set) var playlists: [SpotifyPlaylist] = []
    @Published private(set) var likedCount: Int?
    @Published private(set) var loadingAccount = false
    @Published private(set) var accountError: String?
    @Published private(set) var accountLoaded = false
    /// "liked", "link" or a Spotify playlist id while that import runs.
    @Published private(set) var busyKey: String?
    @Published private(set) var progress: String?
    @Published private(set) var resultMessage: String?
    @Published private(set) var importError: String?

    private var task: Task<Void, Never>?

    private init() {}

    func loadAccount(force: Bool = false) async {
        guard SpotifyAuth.shared.isSignedIn, !loadingAccount else { return }
        if accountLoaded && !force { return }
        loadingAccount = true
        accountError = nil
        do {
            if SpotifyAuth.shared.displayName == nil {
                await SpotifyAuth.shared.refreshProfile()
            }
            let lists = try await SpotifyAPI.playlists()
            playlists = lists
            likedCount = try? await SpotifyAPI.likedCount()
            accountLoaded = true
        } catch {
            accountError = error.localizedDescription
        }
        loadingAccount = false
    }

    func importLiked() {
        run(key: "liked", libraryId: "spotify:liked") {
            let tracks = try await SpotifyAPI.likedTracks()
            return SpotifyTrackList(name: "Spotify Liked Songs", tracks: tracks)
        }
    }

    func importPlaylist(_ playlist: SpotifyPlaylist) {
        run(key: playlist.id, libraryId: "spotify:" + playlist.id) {
            let tracks = try await SpotifyAPI.playlistTracks(playlist.id)
            return SpotifyTrackList(name: playlist.name, tracks: tracks)
        }
    }

    func importLink(_ link: String) {
        guard let id = SpotifyImport.playlistId(from: link) else {
            resultMessage = nil
            importError = "Paste a Spotify playlist link, for example https://open.spotify.com/playlist/…"
            return
        }
        run(key: "link", libraryId: "spotify:" + id) {
            try await SpotifyImport.publicPlaylist(link)
        }
    }

    func cancel() {
        task?.cancel()
    }

    /// Sign-out: forget the account's lists.
    func reset() {
        playlists = []
        likedCount = nil
        accountLoaded = false
        accountError = nil
    }

    private func run(key: String, libraryId: String, load: @escaping () async throws -> SpotifyTrackList) {
        guard busyKey == nil else { return }
        busyKey = key
        progress = "Reading the playlist…"
        resultMessage = nil
        importError = nil
        task = Task {
            do {
                let list = try await load()
                let usable = list.tracks.filter { !$0.isLocal }
                if usable.isEmpty { throw SpotifyError("This playlist has no tracks.") }
                let items = await SpotifyImport.match(usable) { done, total in
                    SpotifyImporter.shared.progress = "Matching \(done) / \(total)"
                }
                if Task.isCancelled {
                    finish(message: nil, error: "Import cancelled.")
                    return
                }
                if items.isEmpty {
                    throw SpotifyError("None of those tracks could be matched in the music catalogue.")
                }
                MusicLibrary.shared.addPlaylist(MusicPlaylist(id: libraryId, name: list.name, source: "Spotify",
                                                              items: items, created: Date()))
                finish(message: "Imported \(items.count) of \(usable.count) songs", error: nil)
            } catch {
                finish(message: nil, error: Task.isCancelled ? "Import cancelled." : error.localizedDescription)
            }
        }
    }

    private func finish(message: String?, error: String?) {
        busyKey = nil
        progress = nil
        resultMessage = message
        importError = error
        task = nil
    }
}

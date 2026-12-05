import AuthenticationServices
import Combine
import CryptoKit
import Foundation
import Security
import UIKit

// Trakt, ported from the source's data/repository/TraktAuthService.kt,
// TraktScrobbleService.kt, TraktTrackingHistoryWriter.kt and
// TraktLibraryService.kt. The source links the TV with a device code and a
// client secret; Trakt no longer issues secrets for new apps, so the iPad
// signs in with Authorization Code + PKCE (S256) through
// ASWebAuthenticationSession and the redirect homeyo://trakt-callback.
// No client secret is used anywhere (token, refresh and revoke send the
// client id only).

/// A Trakt token pair. Never log these values.
struct TraktTokens: Codable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
    var username: String?
}

struct TraktError: LocalizedError {
    let message: String
    var status: Int = 0
    /// True when Trakt refused the sign-in itself (revoked / expired grant).
    var authRejected: Bool = false

    init(_ message: String, status: Int = 0, authRejected: Bool = false) {
        self.message = message
        self.status = status
        self.authRejected = authRejected
    }

    var errorDescription: String? { message }
}

// MARK: - Wire models

struct TraktIds: Codable, Hashable {
    var trakt: Int?
    var slug: String?
    var imdb: String?
    var tmdb: Int?
    var tvdb: Int?

    init(trakt: Int? = nil, slug: String? = nil, imdb: String? = nil, tmdb: Int? = nil, tvdb: Int? = nil) {
        self.trakt = trakt
        self.slug = slug
        self.imdb = imdb
        self.tmdb = tmdb
        self.tvdb = tvdb
    }

    /// Ids for an app content id: "tt123" (Cinemeta / IMDb) or "tmdb:123".
    /// Other id schemes (kitsu, mal, ...) have no Trakt match: nil.
    static func from(contentId: String) -> TraktIds? {
        let clean = contentId.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("tt") {
            let head = clean.split(separator: ":").first.map { String($0) } ?? clean
            return head.count > 2 ? TraktIds(imdb: head) : nil
        }
        if clean.hasPrefix("tmdb:") {
            let rest = clean.dropFirst("tmdb:".count)
            let number = rest.split(separator: ":").first.map { String($0) } ?? ""
            if let value = Int(number) { return TraktIds(tmdb: value) }
        }
        return nil
    }

    /// The app's content id for these ids (IMDb first, as Cinemeta uses).
    var contentId: String? {
        if let imdb, imdb.hasPrefix("tt") { return imdb }
        if let tmdb { return "tmdb:\(tmdb)" }
        return nil
    }

    /// Every app content id these ids can appear under locally.
    var contentIdVariants: [String] {
        var result: [String] = []
        if let imdb, imdb.hasPrefix("tt") { result.append(imdb) }
        if let tmdb { result.append("tmdb:\(tmdb)") }
        return result
    }
}

struct TraktImages: Codable, Hashable {
    var poster: [String]?
    var fanart: [String]?
}

struct TraktMedia: Codable, Hashable {
    var title: String?
    var year: Int?
    var ids: TraktIds?
    var images: TraktImages?
}

struct TraktUser: Decodable {
    var username: String?
    var name: String?
}

struct TraktUserSettings: Decodable {
    var user: TraktUser?
}

struct TraktWatchedMovie: Decodable {
    var lastWatchedAt: String?
    var movie: TraktMedia?
}

struct TraktWatchedEpisode: Decodable {
    var number: Int?
    var lastWatchedAt: String?
}

struct TraktWatchedSeason: Decodable {
    var number: Int?
    var episodes: [TraktWatchedEpisode]?
}

struct TraktWatchedShow: Decodable {
    var lastWatchedAt: String?
    var show: TraktMedia?
    var seasons: [TraktWatchedSeason]?
}

/// One watchlist or collection row (movie or show).
struct TraktListEntry: Decodable {
    var type: String?
    var listedAt: String?
    var collectedAt: String?
    var lastCollectedAt: String?
    var movie: TraktMedia?
    var show: TraktMedia?
}

struct TraktTokenAnswer: Decodable {
    var accessToken: String?
    var refreshToken: String?
    var expiresIn: Double?
    var createdAt: Double?
}

struct TraktHistoryEpisode: Encodable {
    var number: Int
    var watchedAt: String?
}

struct TraktHistorySeason: Encodable {
    var number: Int
    var episodes: [TraktHistoryEpisode]
}

struct TraktHistoryShow: Encodable {
    var ids: TraktIds
    var seasons: [TraktHistorySeason]
}

struct TraktHistoryMovie: Encodable {
    var ids: TraktIds
    var watchedAt: String?
}

struct TraktHistoryBody: Encodable {
    var movies: [TraktHistoryMovie]
    var shows: [TraktHistoryShow]
}

struct TraktCounts: Decodable {
    var movies: Int?
    var episodes: Int?
}

struct TraktHistoryAnswer: Decodable {
    var added: TraktCounts?
    var deleted: TraktCounts?
}

struct TraktScrobbleIds: Encodable {
    var ids: TraktIds
}

struct TraktScrobbleEpisode: Encodable {
    var season: Int
    var number: Int
}

struct TraktScrobbleBody: Encodable {
    var movie: TraktScrobbleIds?
    var show: TraktScrobbleIds?
    var episode: TraktScrobbleEpisode?
    var progress: Double
    var appVersion: String?
}

struct TraktRevokeBody: Encodable {
    var token: String
    var clientId: String
}

struct TraktCodeBody: Encodable {
    var code: String
    var clientId: String
    var redirectUri: String
    var grantType: String
    var codeVerifier: String
}

struct TraktRefreshBody: Encodable {
    var refreshToken: String
    var clientId: String
    var redirectUri: String
    var grantType: String
}

/// A watchlist / collection title as a details card.
struct TraktListItem: Identifiable, Hashable {
    let id: String
    let preview: MetaPreview
    let addedAt: Date?
}

// MARK: - Sign-in

/// Presents the Trakt sign-in sheet over the window captured when the
/// sign-in started (SpotifyAuth.keyWindow()).
final class TraktPresentationProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let anchor: ASPresentationAnchor

    init(anchor: ASPresentationAnchor) {
        self.anchor = anchor
        super.init()
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor
    }
}

/// The Trakt account (TraktAuthService.kt, minus the device code): PKCE
/// sign-in, tokens in the Keychain ("trakt-tokens"), refresh one minute
/// before expiry (one refresh at a time), revoke + sign out.
@MainActor
final class TraktAuth: ObservableObject {
    static let shared = TraktAuth()

    static let redirectURI = "homeyo://trakt-callback"
    static let callbackScheme = "homeyo"
    static let keychainAccount = "trakt-tokens"

    @Published private(set) var username: String?
    @Published private(set) var isConnected = false
    @Published private(set) var isSigningIn = false
    @Published var lastError: String?

    private var tokens: TraktTokens?
    private var session: ASWebAuthenticationSession?
    /// presentationContextProvider is weak: keep the provider here.
    private var presenter: TraktPresentationProvider?
    private var refreshTask: Task<TraktTokens, Error>?

    static var clientId: String {
        let raw = Bundle.main.object(forInfoDictionaryKey: "TRAKT_CLIENT_ID") as? String ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // An unexpanded build setting is as good as missing.
        return trimmed.hasPrefix("$(") ? "" : trimmed
    }

    private init() {
        if let data = KeychainStore.load(account: Self.keychainAccount),
           let saved = try? JSONDecoder().decode(TraktTokens.self, from: data) {
            tokens = saved
            isConnected = true
            username = saved.username
        }
    }

    // MARK: Sign in

    func signIn() {
        guard !isSigningIn else { return }
        let clientId = Self.clientId
        guard !clientId.isEmpty else {
            lastError = "Trakt isn't set up in this build (TRAKT_CLIENT_ID is missing)."
            return
        }
        let verifier = SpotifyAuth.randomToken(64)
        let challenge = SpotifyAuth.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = SpotifyAuth.randomToken(24)
        let query: [(String, String)] = [
            ("response_type", "code"),
            ("client_id", clientId),
            ("redirect_uri", Self.redirectURI),
            ("state", state),
            ("code_challenge", challenge),
            ("code_challenge_method", "S256"),
        ]
        guard let url = URL(string: "https://trakt.tv/oauth/authorize?" + SpotifyAuth.formEncode(query)) else {
            lastError = "Couldn't open the Trakt sign-in page."
            return
        }
        let authSession = ASWebAuthenticationSession(url: url, callbackURLScheme: Self.callbackScheme) { callbackURL, error in
            Task { @MainActor in
                await TraktAuth.shared.finishSignIn(callbackURL: callbackURL, error: error,
                                                    state: state, verifier: verifier, clientId: clientId)
            }
        }
        let provider = TraktPresentationProvider(anchor: SpotifyAuth.keyWindow())
        presenter = provider
        authSession.presentationContextProvider = provider
        authSession.prefersEphemeralWebBrowserSession = false
        session = authSession
        lastError = nil
        isSigningIn = true
        if !authSession.start() {
            session = nil
            presenter = nil
            isSigningIn = false
            lastError = "Couldn't open the Trakt sign-in page."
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
            lastError = "Trakt sign-in failed: \(error.localizedDescription)"
            return
        }
        guard let callbackURL,
              let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) else {
            isSigningIn = false
            lastError = "Trakt didn't send a sign-in code back. Try again."
            return
        }
        let items: [URLQueryItem] = components.queryItems ?? []
        let errorValue = items.first(where: { $0.name == "error" })?.value
        let errorDescription = items.first(where: { $0.name == "error_description" })?.value
        let stateValue = items.first(where: { $0.name == "state" })?.value
        let codeValue = items.first(where: { $0.name == "code" })?.value
        if let errorValue {
            isSigningIn = false
            if errorValue == "access_denied" {
                lastError = "Trakt said: access denied. Allow Homeyo on the Trakt page to connect."
            } else {
                lastError = "Trakt said: " + (errorDescription ?? errorValue)
            }
            return
        }
        guard stateValue == state else {
            isSigningIn = false
            lastError = "Trakt's answer didn't match this sign-in. Try again."
            return
        }
        guard let code = codeValue, !code.isEmpty else {
            isSigningIn = false
            lastError = "Trakt didn't send a sign-in code back. Try again."
            return
        }
        do {
            let fresh = try await TraktAPI.exchangeCode(clientId: clientId, code: code, verifier: verifier)
            tokens = fresh
            persist()
            isConnected = true
            lastError = nil
            await refreshProfile()
            isSigningIn = false
            // The source syncs right after connecting (autoSyncAfterConnected).
            TraktSync.shared.syncNowInBackground()
        } catch {
            lastError = error.localizedDescription
            isSigningIn = false
        }
    }

    /// Reads GET /users/settings and keeps the username with the tokens.
    func refreshProfile() async {
        guard isConnected else { return }
        do {
            let settings = try await TraktAPI.get("/users/settings", as: TraktUserSettings.self)
            let name: String? = settings.user?.username ?? settings.user?.name
            if let name, !name.isEmpty {
                username = name
                tokens?.username = name
                persist()
            }
        } catch {
            if isConnected { lastError = error.localizedDescription }
        }
    }

    // MARK: Tokens

    /// A valid access token, refreshed when it expires within a minute.
    /// Concurrent callers share one refresh.
    func accessToken(forceRefresh: Bool = false) async throws -> String {
        guard let current = tokens else {
            throw TraktError("Connect Trakt first (Settings > Trakt).")
        }
        if !forceRefresh && current.expiresAt.timeIntervalSinceNow > 60 {
            return current.accessToken
        }
        if let running = refreshTask {
            return try await running.value.accessToken
        }
        guard let refresh = current.refreshToken, !refresh.isEmpty else {
            let message = "Trakt said: your sign-in has expired. Connect Trakt again."
            signOut()
            lastError = message
            throw TraktError(message, status: 401, authRejected: true)
        }
        let clientId = Self.clientId
        let task = Task<TraktTokens, Error> {
            try await TraktAPI.refreshTokens(clientId: clientId, refreshToken: refresh)
        }
        refreshTask = task
        do {
            var fresh = try await task.value
            refreshTask = nil
            if fresh.refreshToken == nil || fresh.refreshToken?.isEmpty == true {
                fresh.refreshToken = refresh
            }
            fresh.username = tokens?.username
            tokens = fresh
            persist()
            return fresh.accessToken
        } catch {
            refreshTask = nil
            if let traktError = error as? TraktError, traktError.authRejected {
                let message = traktError.message + " Connect Trakt again."
                signOut()
                lastError = message
                throw TraktError(message, status: traktError.status, authRejected: true)
            }
            throw error
        }
    }

    /// Trakt kept refusing the token after a refresh: signed out, with why.
    func signedOutByTrakt(_ message: String) {
        signOut()
        lastError = message
    }

    /// Disconnect (TraktAuthService.revokeAndLogout): revoke the token at
    /// Trakt, then clear the Keychain and everything derived from Trakt.
    func disconnect() async {
        if let token = tokens?.accessToken, !Self.clientId.isEmpty {
            // A failed revoke still signs out locally (as the source does).
            try? await TraktAPI.revoke(token: token, clientId: Self.clientId)
        }
        signOut()
    }

    func signOut() {
        session?.cancel()
        session = nil
        presenter = nil
        refreshTask?.cancel()
        refreshTask = nil
        tokens = nil
        KeychainStore.clear(account: Self.keychainAccount)
        isConnected = false
        isSigningIn = false
        username = nil
        lastError = nil
        TraktSync.shared.reset()
        TraktListCache.shared.clear()
    }

    private func persist() {
        guard let tokens, let data = try? JSONEncoder().encode(tokens) else { return }
        KeychainStore.save(data, account: Self.keychainAccount)
    }
}

// MARK: - API

/// The small part of Trakt's API Homeyo uses. Every call sends
/// Content-Type: application/json, trakt-api-version: 2, trakt-api-key and
/// (signed-in calls) Authorization: Bearer. A 429 is retried once after
/// Retry-After (at most 10 s); a 401 refreshes the token once, then signs
/// out with Trakt's message.
@MainActor
enum TraktAPI {
    static let baseURL = "https://api.trakt.tv"

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(short) (\(build))"
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    // MARK: Tokens

    static func exchangeCode(clientId: String, code: String, verifier: String) async throws -> TraktTokens {
        let body = TraktCodeBody(code: code, clientId: clientId, redirectUri: TraktAuth.redirectURI,
                                 grantType: "authorization_code", codeVerifier: verifier)
        let data = try makeEncoder().encode(body)
        return try await postToken(data, clientId: clientId)
    }

    static func refreshTokens(clientId: String, refreshToken: String) async throws -> TraktTokens {
        let body = TraktRefreshBody(refreshToken: refreshToken, clientId: clientId,
                                    redirectUri: TraktAuth.redirectURI, grantType: "refresh_token")
        let data = try makeEncoder().encode(body)
        return try await postToken(data, clientId: clientId)
    }

    static func revoke(token: String, clientId: String) async throws {
        let body = TraktRevokeBody(token: token, clientId: clientId)
        let data = try makeEncoder().encode(body)
        _ = try await send("POST", "/oauth/revoke", body: data, authorized: false)
    }

    private static func postToken(_ body: Data, clientId: String) async throws -> TraktTokens {
        let request = try makeRequest("POST", "/oauth/token", body: body, clientId: clientId)
        let result: (Data, URLResponse)
        do {
            result = try await URLSession.shared.data(for: request)
        } catch {
            throw TraktError("Couldn't reach Trakt: \(error.localizedDescription)")
        }
        let data = result.0
        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            // 400 invalid_grant / 401 invalid_client: the sign-in itself was refused.
            throw TraktError(traktSaid(data, status: status), status: status,
                             authRejected: status == 400 || status == 401)
        }
        guard let answer = try? makeDecoder().decode(TraktTokenAnswer.self, from: data),
              let access = answer.accessToken, !access.isEmpty else {
            throw TraktError("Trakt said: no access token in the answer (HTTP \(status)).", status: status)
        }
        let expiresIn: Double = max(answer.expiresIn ?? 86_400, 60)
        var issued = Date()
        if let created = answer.createdAt, created > 0 {
            let createdDate = Date(timeIntervalSince1970: created)
            // Only trust the server's clock when it is close to ours.
            if abs(createdDate.timeIntervalSinceNow) < 600 { issued = createdDate }
        }
        let refresh: String? = (answer.refreshToken?.isEmpty ?? true) ? nil : answer.refreshToken
        return TraktTokens(accessToken: access, refreshToken: refresh,
                           expiresAt: issued.addingTimeInterval(expiresIn), username: nil)
    }

    // MARK: Requests

    static func makeRequest(_ method: String, _ path: String, body: Data?, clientId: String) throws -> URLRequest {
        guard let url = URL(string: baseURL + path) else {
            throw TraktError("Trakt's address is invalid (\(path)).")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2", forHTTPHeaderField: "trakt-api-version")
        request.setValue(clientId, forHTTPHeaderField: "trakt-api-key")
        if let body { request.httpBody = body }
        return request
    }

    /// Sends one request with the 429 / 401 handling; returns the body.
    @discardableResult
    static func send(_ method: String, _ path: String, body: Data? = nil, authorized: Bool = true) async throws -> Data {
        let clientId = TraktAuth.clientId
        guard !clientId.isEmpty else {
            throw TraktError("Trakt isn't set up in this build (TRAKT_CLIENT_ID is missing).")
        }
        var refreshed = false
        var retriedRateLimit = false
        var lastError = TraktError("Trakt said: no answer.")
        for _ in 0..<4 {
            var request = try makeRequest(method, path, body: body, clientId: clientId)
            if authorized {
                let token = try await TraktAuth.shared.accessToken(forceRefresh: false)
                request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            }
            let result: (Data, URLResponse)
            do {
                result = try await URLSession.shared.data(for: request)
            } catch {
                throw TraktError("Couldn't reach Trakt: \(error.localizedDescription)")
            }
            let http = result.1 as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            if (200..<300).contains(status) { return result.0 }
            let message = traktSaid(result.0, status: status)
            lastError = TraktError(message, status: status)
            if status == 429 && !retriedRateLimit {
                retriedRateLimit = true
                let header = http?.value(forHTTPHeaderField: "Retry-After") ?? ""
                let parsed = Double(header.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 1
                let wait = min(max(parsed, 0.5), 10)
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                continue
            }
            if status == 401 && authorized {
                if !refreshed {
                    refreshed = true
                    _ = try await TraktAuth.shared.accessToken(forceRefresh: true)
                    continue
                }
                let final = message + " Your Trakt sign-in was refused, so Homeyo disconnected. Connect Trakt again."
                TraktAuth.shared.signedOutByTrakt(final)
                throw TraktError(final, status: status, authRejected: true)
            }
            throw lastError
        }
        throw lastError
    }

    static func get<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
        let data = try await send("GET", path)
        do {
            return try makeDecoder().decode(type, from: data)
        } catch {
            throw TraktError("Trakt said something Homeyo couldn't read (\(path)).")
        }
    }

    /// "Trakt said: <Trakt's message> (HTTP <status> <meaning>)".
    static func traktSaid(_ data: Data, status: Int) -> String {
        var detail = ""
        if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            let description = json["error_description"] as? String
            let message = json["message"] as? String
            let error = json["error"] as? String
            detail = description ?? message ?? error ?? ""
        }
        if detail.isEmpty, let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !trimmed.hasPrefix("<") && trimmed.count <= 200 { detail = trimmed }
        }
        let meaning = statusMeaning(status)
        let code = meaning.isEmpty ? "HTTP \(status)" : "HTTP \(status) \(meaning)"
        if detail.isEmpty { return "Trakt said: \(code)." }
        return "Trakt said: \(detail) (\(code))."
    }

    static func statusMeaning(_ status: Int) -> String {
        switch status {
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden: invalid API key or unapproved app"
        case 404: return "Not Found"
        case 405: return "Method Not Found"
        case 409: return "Conflict: already done recently"
        case 412: return "Precondition Failed"
        case 420: return "Account Limit Exceeded"
        case 422: return "Unprocessable Entity"
        case 423: return "Locked User Account"
        case 426: return "VIP Only"
        case 429: return "Rate Limit Exceeded"
        case 500: return "Server Error"
        case 502, 503, 504: return "Service Unavailable, try again later"
        case 520, 521, 522: return "Service Unavailable (Cloudflare)"
        default: return ""
        }
    }

    // MARK: Dates

    static func parseDate(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }

    static func formatDate(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    // MARK: History

    /// POST /sync/history (add) or /sync/history/remove. Returns how many
    /// movies + episodes Trakt reports changed.
    @discardableResult
    static func history(_ body: TraktHistoryBody, remove: Bool) async throws -> Int {
        let data = try makeEncoder().encode(body)
        let answerData = try await send("POST", remove ? "/sync/history/remove" : "/sync/history", body: data)
        guard let answer = try? makeDecoder().decode(TraktHistoryAnswer.self, from: answerData) else { return 0 }
        let counts: TraktCounts? = remove ? answer.deleted : answer.added
        return (counts?.movies ?? 0) + (counts?.episodes ?? 0)
    }

    static func watchedMovies() async throws -> [TraktWatchedMovie] {
        try await get("/sync/watched/movies", as: [TraktWatchedMovie].self)
    }

    static func watchedShows() async throws -> [TraktWatchedShow] {
        try await get("/sync/watched/shows", as: [TraktWatchedShow].self)
    }

    // MARK: Watchlist / collection

    static func watchlist() async throws -> [TraktListItem] {
        let movies = try await get("/sync/watchlist/movies?extended=images", as: [TraktListEntry].self)
        let shows = try await get("/sync/watchlist/shows?extended=images", as: [TraktListEntry].self)
        return listItems(movies + shows)
    }

    static func collection() async throws -> [TraktListItem] {
        let movies = try await get("/sync/collection/movies?extended=images", as: [TraktListEntry].self)
        let shows = try await get("/sync/collection/shows?extended=images", as: [TraktListEntry].self)
        return listItems(movies + shows)
    }

    /// Rows as details cards: ids.imdb -> "tt..." (else "tmdb:N"), type
    /// movie / series. Newest first; titles without a usable id are left out.
    static func listItems(_ entries: [TraktListEntry]) -> [TraktListItem] {
        var result: [TraktListItem] = []
        var seen = Set<String>()
        for entry in entries {
            let isShow = entry.show != nil
            guard let media = entry.show ?? entry.movie,
                  let contentId = media.ids?.contentId else { continue }
            let type = isShow ? "series" : "movie"
            let key = type + "|" + contentId
            if !seen.insert(key).inserted { continue }
            let preview = MetaPreview(id: contentId, type: type, name: media.title ?? contentId,
                                      poster: imageURL(media.images?.poster),
                                      background: imageURL(media.images?.fanart),
                                      logo: nil, description: nil,
                                      releaseInfo: media.year.map { String($0) },
                                      imdbRating: nil, genres: [])
            let added = parseDate(entry.listedAt ?? entry.collectedAt ?? entry.lastCollectedAt)
            result.append(TraktListItem(id: key, preview: preview, addedAt: added))
        }
        return result.sorted { lhs, rhs in
            (lhs.addedAt ?? Date.distantPast) > (rhs.addedAt ?? Date.distantPast)
        }
    }

    /// Trakt image paths come without a scheme ("walter-r2.trakt.tv/...").
    static func imageURL(_ list: [String]?) -> URL? {
        guard let raw = list?.first(where: { !$0.isEmpty }) else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("https://") { return URL(string: text) }
        if text.lowercased().hasPrefix("http://") { return URL(string: "https://" + String(text.dropFirst("http://".count))) }
        if text.hasPrefix("//") { return URL(string: "https:" + text) }
        return URL(string: "https://" + text)
    }

    // MARK: Scrobble

    static func scrobble(_ action: String, body: TraktScrobbleBody) async throws {
        let data = try makeEncoder().encode(body)
        do {
            try await send("POST", "/scrobble/" + action, body: data)
        } catch let error as TraktError where error.status == 409 {
            // 409: Trakt already has this scrobble (the source treats it as done).
            return
        }
    }
}

// MARK: - Watched history sync

/// Two-way watched history (TraktTrackingHistoryWriter.kt and the source's
/// "Sync now"): import Trakt's watched movies / episodes into the local
/// WatchedStore (union, never deletes local marks), send local marks Trakt
/// doesn't have, and send each mark / unmark as it happens while connected.
@MainActor
final class TraktSync: ObservableObject {
    static let shared = TraktSync()

    static let scrobbleKey = "trakt.scrobble"
    static let pushMarksKey = "trakt.pushMarks"
    private static let lastSyncKey = "trakt.lastSync"
    private static let chunkSize = 100

    @Published private(set) var isSyncing = false
    @Published private(set) var status: String?
    @Published var lastError: String?
    @Published private(set) var lastSyncedAt: Date?

    private let defaults = UserDefaults.standard

    private init() {
        lastSyncedAt = defaults.object(forKey: Self.lastSyncKey) as? Date
    }

    static var scrobbleEnabled: Bool {
        UserDefaults.standard.object(forKey: scrobbleKey) as? Bool ?? true
    }

    static var pushMarksEnabled: Bool {
        UserDefaults.standard.object(forKey: pushMarksKey) as? Bool ?? true
    }

    /// True when the player's scrobble stop will add this title to Trakt's
    /// history itself (so the 90% auto-mark must not add a second play).
    static func scrobbleCovers(contentId: String) -> Bool {
        TraktAuth.shared.isConnected && scrobbleEnabled && TraktIds.from(contentId: contentId) != nil
    }

    func reset() {
        status = nil
        lastError = nil
        lastSyncedAt = nil
        isSyncing = false
        defaults.removeObject(forKey: Self.lastSyncKey)
    }

    // MARK: Automatic push (marks made in the app)

    func pushAdded(_ items: [WatchedItem]) {
        guard TraktAuth.shared.isConnected, Self.pushMarksEnabled, !items.isEmpty else { return }
        Task { @MainActor in
            do {
                try await TraktSync.shared.send(items, remove: false)
            } catch {
                TraktSync.shared.lastError = error.localizedDescription
            }
        }
    }

    func pushRemoved(_ items: [WatchedItem]) {
        guard TraktAuth.shared.isConnected, Self.pushMarksEnabled, !items.isEmpty else { return }
        Task { @MainActor in
            do {
                try await TraktSync.shared.send(items, remove: true)
            } catch {
                TraktSync.shared.lastError = error.localizedDescription
            }
        }
    }

    // MARK: Manual sync

    func syncNowInBackground() {
        Task { @MainActor in
            await TraktSync.shared.syncNow()
        }
    }

    /// Import, then send what Trakt is missing.
    func syncNow() async {
        guard TraktAuth.shared.isConnected, !isSyncing else { return }
        isSyncing = true
        lastError = nil
        status = "Syncing with Trakt…"
        do {
            let remote = try await fetchRemote()
            let imported = WatchedStore.shared.importMarks(remote.items)
            let missing = WatchedStore.shared.items.values.filter { !remote.keys.contains($0.id) }
            let sent = try await send(Array(missing), remove: false)
            finish("Imported \(imported) from Trakt, sent \(sent.sent) to Trakt"
                   + (sent.skipped > 0 ? " (\(sent.skipped) without an IMDb / TMDB id skipped)." : "."))
        } catch {
            fail(error)
        }
    }

    /// Case 35: Trakt's watched movies and episodes into WatchedStore.
    func importOnly() async {
        guard TraktAuth.shared.isConnected, !isSyncing else { return }
        isSyncing = true
        lastError = nil
        status = "Importing from Trakt…"
        do {
            let remote = try await fetchRemote()
            let imported = WatchedStore.shared.importMarks(remote.items)
            finish("Imported \(imported) new watched item(s) from Trakt (\(remote.items.count) on Trakt).")
        } catch {
            fail(error)
        }
    }

    /// Case 34: local marks Trakt doesn't have yet into Trakt's history.
    func pushOnly() async {
        guard TraktAuth.shared.isConnected, !isSyncing else { return }
        isSyncing = true
        lastError = nil
        status = "Sending to Trakt…"
        do {
            let remote = try await fetchRemote()
            let missing = WatchedStore.shared.items.values.filter { !remote.keys.contains($0.id) }
            let sent = try await send(Array(missing), remove: false)
            finish("Sent \(sent.sent) watched item(s) to Trakt"
                   + (sent.skipped > 0 ? " (\(sent.skipped) without an IMDb / TMDB id skipped)." : "."))
        } catch {
            fail(error)
        }
    }

    private func finish(_ message: String) {
        status = message
        lastSyncedAt = Date()
        defaults.set(lastSyncedAt, forKey: Self.lastSyncKey)
        isSyncing = false
    }

    private func fail(_ error: Error) {
        status = nil
        lastError = error.localizedDescription
        isSyncing = false
    }

    // MARK: Building blocks

    struct RemoteHistory {
        var items: [WatchedItem]
        /// Every local key (all id variants) Trakt already has.
        var keys: Set<String>
    }

    struct SendResult {
        var sent: Int
        var skipped: Int
    }

    private func fetchRemote() async throws -> RemoteHistory {
        let movies = try await TraktAPI.watchedMovies()
        let shows = try await TraktAPI.watchedShows()
        var items: [WatchedItem] = []
        var keys = Set<String>()
        for entry in movies {
            guard let media = entry.movie, let ids = media.ids, let contentId = ids.contentId else { continue }
            for variant in ids.contentIdVariants { keys.insert(variant) }
            items.append(WatchedItem(contentId: contentId, contentType: "movie", title: media.title ?? contentId,
                                     season: nil, episode: nil,
                                     watchedAt: TraktAPI.parseDate(entry.lastWatchedAt) ?? Date()))
        }
        for entry in shows {
            guard let media = entry.show, let ids = media.ids, let contentId = ids.contentId else { continue }
            let variants = ids.contentIdVariants
            let seasons: [TraktWatchedSeason] = entry.seasons ?? []
            for season in seasons {
                guard let seasonNumber = season.number else { continue }
                let episodes: [TraktWatchedEpisode] = season.episodes ?? []
                for episode in episodes {
                    guard let episodeNumber = episode.number else { continue }
                    for variant in variants {
                        keys.insert(WatchedItem.key(contentId: variant, season: seasonNumber, episode: episodeNumber))
                    }
                    let watchedAt = TraktAPI.parseDate(episode.lastWatchedAt)
                        ?? TraktAPI.parseDate(entry.lastWatchedAt) ?? Date()
                    items.append(WatchedItem(contentId: contentId, contentType: "series",
                                             title: media.title ?? contentId,
                                             season: seasonNumber, episode: episodeNumber, watchedAt: watchedAt))
                }
            }
        }
        return RemoteHistory(items: items, keys: keys)
    }

    /// Sends marks in chunks: movies by ids, episodes grouped under their
    /// show (shows[].seasons[].episodes[]). Items whose content id has no
    /// Trakt match (kitsu, ...) or a series mark without an episode are
    /// skipped.
    @discardableResult
    func send(_ items: [WatchedItem], remove: Bool) async throws -> SendResult {
        var usable: [WatchedItem] = []
        var skipped = 0
        for item in items {
            let hasIds = TraktIds.from(contentId: item.contentId) != nil
            let isEpisode = item.season != nil && item.episode != nil
            let isMovie = item.season == nil && item.contentType.lowercased() == "movie"
            if hasIds && (isEpisode || isMovie) { usable.append(item) } else { skipped += 1 }
        }
        var sent = 0
        var index = 0
        while index < usable.count {
            let end = min(index + Self.chunkSize, usable.count)
            let chunk = Array(usable[index..<end])
            let body = Self.historyBody(chunk, includeDates: !remove)
            sent += try await TraktAPI.history(body, remove: remove)
            index = end
        }
        return SendResult(sent: sent, skipped: skipped)
    }

    static func historyBody(_ items: [WatchedItem], includeDates: Bool) -> TraktHistoryBody {
        var movies: [TraktHistoryMovie] = []
        var showIds: [String: TraktIds] = [:]
        var showEpisodes: [String: [Int: [TraktHistoryEpisode]]] = [:]
        for item in items {
            guard let ids = TraktIds.from(contentId: item.contentId) else { continue }
            let date: String? = includeDates ? TraktAPI.formatDate(item.watchedAt) : nil
            if let season = item.season, let episode = item.episode {
                showIds[item.contentId] = ids
                var seasons: [Int: [TraktHistoryEpisode]] = showEpisodes[item.contentId] ?? [:]
                var list: [TraktHistoryEpisode] = seasons[season] ?? []
                list.append(TraktHistoryEpisode(number: episode, watchedAt: date))
                seasons[season] = list
                showEpisodes[item.contentId] = seasons
            } else {
                movies.append(TraktHistoryMovie(ids: ids, watchedAt: date))
            }
        }
        var shows: [TraktHistoryShow] = []
        for showId in showEpisodes.keys.sorted() {
            guard let ids = showIds[showId], let seasons = showEpisodes[showId] else { continue }
            var seasonList: [TraktHistorySeason] = []
            for number in seasons.keys.sorted() {
                let episodes: [TraktHistoryEpisode] = seasons[number] ?? []
                seasonList.append(TraktHistorySeason(number: number, episodes: episodes))
            }
            shows.append(TraktHistoryShow(ids: ids, seasons: seasonList))
        }
        return TraktHistoryBody(movies: movies, shows: shows)
    }
}

// MARK: - Watchlist / collection cache

/// The last watchlist / collection read (cleared on disconnect).
@MainActor
final class TraktListCache: ObservableObject {
    static let shared = TraktListCache()

    @Published private(set) var watchlist: [TraktListItem]?
    @Published private(set) var collection: [TraktListItem]?
    @Published private(set) var loading = false
    @Published var lastError: String?

    private init() {}

    func load(watchlist wantsWatchlist: Bool, force: Bool = false) async {
        guard TraktAuth.shared.isConnected else { return }
        if !force {
            if wantsWatchlist && watchlist != nil { return }
            if !wantsWatchlist && collection != nil { return }
        }
        loading = true
        lastError = nil
        do {
            if wantsWatchlist {
                watchlist = try await TraktAPI.watchlist()
            } else {
                collection = try await TraktAPI.collection()
            }
        } catch {
            // Switching lists cancels the previous read: not an error.
            if !Task.isCancelled { lastError = error.localizedDescription }
        }
        loading = false
    }

    func clear() {
        watchlist = nil
        collection = nil
        lastError = nil
        loading = false
    }
}

// MARK: - Scrobble

/// Scrobbling for the addon player (TraktScrobbleService.kt +
/// PlayerRuntimeControllerScrobble.kt): start when playback starts or
/// resumes, pause when it pauses, stop (with the progress percent) when the
/// player closes or the stream ends. Trakt marks the title watched itself
/// at 80% or more on stop. The player calls update() on every poll and
/// stop() when it closes; a play / pause change has to hold for two polls
/// (about a second) before it is sent, so buffering blips aren't scrobbled.
/// The methods run on the main actor; the init is plain so the player can
/// create one as a stored property.
final class TraktScrobbler {
    private var key: String?
    private var body: TraktScrobbleBody?
    private var lastPlaying = false
    private var pendingFlips = 0
    private var percent: Double = 0
    /// A start went out and no stop followed yet.
    private var active = false

    @MainActor
    func update(progress: ProgressContext?, playing: Bool, ended: Bool, timeMs: Int32, lengthMs: Int32) {
        guard let progress, TraktAuth.shared.isConnected, TraktSync.scrobbleEnabled else { return }
        let itemKey = WatchedItem.key(contentId: progress.contentId, season: progress.season, episode: progress.episode)
        if itemKey != key {
            // Another episode in the same player: close the previous one.
            if active { send("stop") }
            key = itemKey
            body = Self.makeBody(progress)
            lastPlaying = false
            pendingFlips = 0
            active = false
            percent = 0
        }
        guard body != nil, lengthMs > 0 else { return }
        percent = min(max(Double(timeMs) / Double(lengthMs) * 100, 0), 100)
        if ended {
            if active {
                percent = max(percent, 99)
                send("stop")
                active = false
            }
            lastPlaying = false
            pendingFlips = 0
            return
        }
        if playing == lastPlaying {
            pendingFlips = 0
            return
        }
        pendingFlips += 1
        guard pendingFlips >= 2 else { return }
        pendingFlips = 0
        lastPlaying = playing
        if playing {
            send("start")
            active = true
        } else if active {
            send("pause")
        }
    }

    @MainActor
    func stop(timeMs: Int32, lengthMs: Int32) {
        guard active, body != nil else { return }
        if lengthMs > 0 {
            percent = min(max(Double(timeMs) / Double(lengthMs) * 100, 0), 100)
        }
        send("stop")
        active = false
        lastPlaying = false
        key = nil
        body = nil
    }

    @MainActor
    private func send(_ action: String) {
        guard var payload = body else { return }
        payload.progress = (percent * 100).rounded() / 100
        let sending: TraktScrobbleBody = payload
        Task { @MainActor in
            do {
                try await TraktAPI.scrobble(action, body: sending)
            } catch {
                TraktSync.shared.lastError = error.localizedDescription
            }
        }
    }

    @MainActor
    static func makeBody(_ progress: ProgressContext) -> TraktScrobbleBody? {
        guard let ids = TraktIds.from(contentId: progress.contentId) else { return nil }
        if let season = progress.season, let episode = progress.episode {
            return TraktScrobbleBody(movie: nil, show: TraktScrobbleIds(ids: ids),
                                     episode: TraktScrobbleEpisode(season: season, number: episode),
                                     progress: 0, appVersion: TraktAPI.appVersion)
        }
        let type = progress.contentType.lowercased()
        guard type == "movie" else { return nil }
        return TraktScrobbleBody(movie: TraktScrobbleIds(ids: ids), show: nil, episode: nil,
                                 progress: 0, appVersion: TraktAPI.appVersion)
    }
}

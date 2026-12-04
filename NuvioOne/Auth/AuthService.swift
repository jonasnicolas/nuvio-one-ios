import Combine
import Foundation

/// Homeyo account on Supabase Auth (the dedicated "homeyo" project; the
/// flow mirrors the source's core/auth/AuthManager.kt): email sign-up
/// (/auth/v1/signup), password sign-in and refresh (/auth/v1/token),
/// session in the Keychain, sign-out. The session's access token
/// authorises sync (CloudSync).
@MainActor
final class AuthService: ObservableObject {
    enum State: Equatable {
        case loading
        case signedOut
        case signedIn(email: String)
    }

    @Published private(set) var state: State = .loading
    @Published private(set) var lastError: String?
    /// Shown after sign-up when the project asks for email confirmation.
    @Published private(set) var notice: String?

    private var session: SupabaseSession?

    // MARK: - Session lifecycle

    func restoreSession() {
        guard let data = KeychainStore.load(),
              let stored = try? JSONDecoder().decode(SupabaseSession.self, from: data) else {
            state = .signedOut
            return
        }
        session = stored
        state = .signedIn(email: stored.email)
        Task { await refreshIfNeeded() }
    }

    /// The current access token (refreshed when close to expiry) and user id.
    func credentials() async -> (token: String, userId: String)? {
        await refreshIfNeeded()
        guard let session, let userId = session.userId else { return nil }
        return (session.accessToken, userId)
    }

    func signOut() {
        session = nil
        KeychainStore.clear()
        state = .signedOut
    }

    // MARK: - Supabase Auth REST

    /// Email sign-up (AuthManager.signUpWithEmail): POST /auth/v1/signup.
    /// With email confirmation off, Supabase returns a session and the user
    /// is signed in; with it on, it returns the user only, and the app asks
    /// them to confirm by email and then sign in.
    func signUp(email: String, password: String) async {
        lastError = nil
        notice = nil
        do {
            let data = try await post(path: "/auth/v1/signup", body: ["email": email, "password": password])
            if let response = try? JSONDecoder().decode(TokenResponse.self, from: data) {
                apply(response, email: email)
            } else {
                notice = "Check your email to confirm your account, then sign in."
            }
        } catch {
            lastError = (error as? AuthError)?.message ?? error.localizedDescription
        }
    }

    func signIn(email: String, password: String) async {
        lastError = nil
        notice = nil
        do {
            let response = try await tokenRequest(
                grantType: "password",
                body: ["email": email, "password": password]
            )
            apply(response, email: email)
        } catch {
            lastError = (error as? AuthError)?.message ?? error.localizedDescription
        }
    }

    private func refreshIfNeeded() async {
        guard let session, session.expiresAt.timeIntervalSinceNow < 300 else { return }
        do {
            let response = try await tokenRequest(
                grantType: "refresh_token",
                body: ["refresh_token": session.refreshToken]
            )
            apply(response, email: session.email)
        } catch {
            signOut()
        }
    }

    private func apply(_ response: TokenResponse, email: String) {
        let newSession = SupabaseSession(
            accessToken: response.accessToken,
            refreshToken: response.refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(response.expiresIn)),
            email: response.user?.email ?? email,
            userId: response.user?.id ?? session?.userId
        )
        session = newSession
        if let data = try? JSONEncoder().encode(newSession) {
            KeychainStore.save(data)
        }
        state = .signedIn(email: newSession.email)
    }

    private func tokenRequest(grantType: String, body: [String: String]) async throws -> TokenResponse {
        let data = try await post(path: "/auth/v1/token?grant_type=\(grantType)", body: body)
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    private func post(path: String, body: [String: String]) async throws -> Data {
        guard let base = NuvioConfig.supabaseURL, let anonKey = NuvioConfig.supabaseAnonKey,
              let url = URL(string: "\(base)\(path)") else {
            throw AuthError.notConfigured
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, urlResponse) = try await URLSession.shared.data(for: request)
        guard let http = urlResponse as? HTTPURLResponse else {
            throw AuthError.network("No response from the auth server.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? JSONDecoder().decode(SupabaseError.self, from: data))?.text
            throw AuthError.network(message ?? "The account server answered HTTP \(http.statusCode).")
        }
        return data
    }
}

struct SupabaseSession: Codable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date
    let email: String
    /// Optional so sessions saved before sync existed still decode.
    var userId: String?
}

private struct TokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String
    let expiresIn: Int
    let user: User?

    struct User: Decodable {
        let id: String?
        let email: String?
    }

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case user
    }
}

/// Supabase Auth errors come as error_description (token), msg (signup) or
/// message.
private struct SupabaseError: Decodable {
    let errorDescription: String?
    let msg: String?
    let message: String?

    var text: String? { errorDescription ?? msg ?? message }

    enum CodingKeys: String, CodingKey {
        case errorDescription = "error_description"
        case msg, message
    }
}

enum AuthError: Error {
    case notConfigured
    case network(String)

    var message: String {
        switch self {
        case .notConfigured:
            return "This build has no account server set up yet."
        case .network(let text):
            return text
        }
    }
}

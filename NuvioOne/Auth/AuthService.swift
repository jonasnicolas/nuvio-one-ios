import Combine
import Foundation

/// Nuvio account sign-in against Supabase Auth, the same backend the
/// Android app uses (see core/auth/AuthManager.kt in the source).
/// P0 scope: email/password sign-in, session persistence, refresh, sign-out.
/// Profile sync arrives with the phases that need it.
@MainActor
final class AuthService: ObservableObject {
    enum State: Equatable {
        case loading
        case signedOut
        case signedIn(email: String)
    }

    @Published private(set) var state: State = .loading
    @Published private(set) var lastError: String?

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

    func signOut() {
        session = nil
        KeychainStore.clear()
        state = .signedOut
    }

    // MARK: - Supabase Auth REST

    func signIn(email: String, password: String) async {
        lastError = nil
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
            email: response.user?.email ?? email
        )
        session = newSession
        if let data = try? JSONEncoder().encode(newSession) {
            KeychainStore.save(data)
        }
        state = .signedIn(email: newSession.email)
    }

    private func tokenRequest(grantType: String, body: [String: String]) async throws -> TokenResponse {
        guard let base = NuvioConfig.supabaseURL, let anonKey = NuvioConfig.supabaseAnonKey,
              let url = URL(string: "\(base)/auth/v1/token?grant_type=\(grantType)") else {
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
        guard http.statusCode == 200 else {
            let message = (try? JSONDecoder().decode(SupabaseError.self, from: data))?.description
            throw AuthError.network(message ?? "Sign-in failed (HTTP \(http.statusCode)).")
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }
}

struct SupabaseSession: Codable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date
    let email: String
}

private struct TokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String
    let expiresIn: Int
    let user: User?

    struct User: Decodable {
        let email: String?
    }

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case user
    }
}

private struct SupabaseError: Decodable {
    let description: String?

    enum CodingKeys: String, CodingKey {
        case description = "error_description"
    }
}

enum AuthError: Error {
    case notConfigured
    case network(String)

    var message: String {
        switch self {
        case .notConfigured:
            return "This build is not configured yet. Set SUPABASE_URL and SUPABASE_ANON_KEY in Config.local.xcconfig."
        case .network(let text):
            return text
        }
    }
}

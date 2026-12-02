import Foundation

/// YouTube sign-in with a code from youtube.com/activate, the source's
/// liskovsoft flow (youtubeapi/auth/V2, app/AppApi.java, ClientData.java):
/// 1. GET https://www.youtube.com/tv (TV user agent) and find the base-js
///    script URL; read the TV client's clientId + secret from that script
///    (first `clientId:"…apps.googleusercontent.com",x:"secret"` match).
/// 2. POST /o/oauth2/device/code {client_id, device_id, model_name "ytlr::",
///    scope} -> user_code + device_code + interval.
/// 3. Poll POST /o/oauth2/token {code: device_code, client_id,
///    client_secret, grant_type device/1.0} until approved.
/// 4. Refresh with grant_type refresh_token; TV InnerTube requests then
///    carry "Authorization: Bearer <access_token>".
/// The refresh token is kept in the Keychain; the access token in memory.
actor YouTubeAuth {
    static let shared = YouTubeAuth()

    struct DeviceCode {
        let deviceCode: String
        let userCode: String
        let verificationURL: String
        let interval: Int
    }

    enum PollResult {
        case pending
        case signedIn
        case failed(String)
    }

    private static let refreshAccount = "youtube-refresh-token"
    private static let scope = "http://gdata.youtube.com https://www.googleapis.com/auth/youtube-paid-content"
    private static let deviceGrant = "http://oauth.net/grant_type/device/1.0"

    private var accessToken: String?
    private var accessExpiry = Date.distantPast
    private var clientCredentials: (id: String, secret: String)?

    nonisolated var isSignedIn: Bool { KeychainStore.load(account: Self.refreshAccount) != nil }

    nonisolated var accountName: String? {
        UserDefaults.standard.string(forKey: "onetube.account_name")
    }

    // MARK: - Sign in

    func startSignIn() async -> DeviceCode? {
        guard let client = await credentials() else { return nil }
        let body: [String: Any] = [
            "client_id": client.id,
            "device_id": Self.deviceId,
            "model_name": "ytlr::",
            "scope": Self.scope,
        ]
        guard let json = await postJSON("https://www.youtube.com/o/oauth2/device/code", body),
              let deviceCode = json["device_code"] as? String,
              let userCode = json["user_code"] as? String
        else { return nil }
        return DeviceCode(deviceCode: deviceCode, userCode: userCode,
                          verificationURL: (json["verification_url"] as? String) ?? "https://www.youtube.com/activate",
                          interval: max(2, AddonJSON.int(json["interval"]) ?? 5))
    }

    func poll(_ code: DeviceCode) async -> PollResult {
        guard let client = await credentials() else { return .failed("Couldn't reach YouTube.") }
        let body: [String: Any] = [
            "code": code.deviceCode,
            "client_id": client.id,
            "client_secret": client.secret,
            "grant_type": Self.deviceGrant,
        ]
        guard let json = await postJSON("https://www.youtube.com/o/oauth2/token", body) else { return .pending }
        if let error = json["error"] as? String {
            switch error {
            case "authorization_pending", "slow_down": return .pending
            case "expired_token": return .failed("The code expired. Start again.")
            case "access_denied": return .failed("Sign-in was declined.")
            default: return .failed("YouTube said: \(error)")
            }
        }
        guard let refresh = json["refresh_token"] as? String else { return .pending }
        KeychainStore.save(Data(refresh.utf8), account: Self.refreshAccount)
        store(json)
        await loadAccountName()
        return .signedIn
    }

    func signOut() {
        KeychainStore.clear(account: Self.refreshAccount)
        UserDefaults.standard.removeObject(forKey: "onetube.account_name")
        accessToken = nil
        accessExpiry = .distantPast
    }

    // MARK: - Tokens

    /// "Bearer <token>", refreshed when within a minute of expiry; nil when
    /// signed out or the refresh fails.
    func authorizationHeader() async -> String? {
        guard let refreshData = KeychainStore.load(account: Self.refreshAccount),
              let refresh = String(data: refreshData, encoding: .utf8) else { return nil }
        if let accessToken, accessExpiry.timeIntervalSinceNow > 60 { return "Bearer \(accessToken)" }
        guard let client = await credentials() else { return nil }
        let body: [String: Any] = [
            "refresh_token": refresh,
            "client_id": client.id,
            "client_secret": client.secret,
            "grant_type": "refresh_token",
        ]
        guard let json = await postJSON("https://www.youtube.com/o/oauth2/token", body),
              json["access_token"] is String else { return nil }
        store(json)
        return accessToken.map { "Bearer \($0)" }
    }

    private func store(_ json: [String: Any]) {
        accessToken = json["access_token"] as? String
        let seconds = Double(AddonJSON.int(json["expires_in"]) ?? 3600)
        accessExpiry = Date().addingTimeInterval(seconds)
    }

    /// POST youtubei/v1/account/accounts_list (TV client) for the display name.
    private func loadAccountName() async {
        guard let auth = await authorizationHeader(),
              let name = await InnerTubeClient.shared.accountName(authorization: auth) else { return }
        UserDefaults.standard.set(name, forKey: "onetube.account_name")
    }

    // MARK: - Client id / secret

    private func credentials() async -> (id: String, secret: String)? {
        if let clientCredentials { return clientCredentials }
        let defaults = UserDefaults.standard
        if let id = defaults.string(forKey: "onetube.tv_client_id"),
           let secret = defaults.string(forKey: "onetube.tv_client_secret") {
            clientCredentials = (id, secret)
            return clientCredentials
        }
        guard let scraped = await scrapeCredentials() else { return nil }
        defaults.set(scraped.id, forKey: "onetube.tv_client_id")
        defaults.set(scraped.secret, forKey: "onetube.tv_client_secret")
        clientCredentials = scraped
        return scraped
    }

    private func scrapeCredentials() async -> (id: String, secret: String)? {
        guard let page = await getText("https://www.youtube.com/tv") else { return nil }
        // AppInfo.java patterns for the m=base script URL.
        let patterns = [
            "id=\"base-js\" src=\"(.*?)\"",
            "\\.src = '(.*?m=base)'",
            "\\.src = '(.*?)'; .\\.id = 'base-js'",
        ]
        guard var scriptPath = patterns.lazy.compactMap({ Self.firstGroup($0, in: page) }).first else { return nil }
        scriptPath = scriptPath.replacingOccurrences(of: "\\/", with: "/")
        let scriptURL = scriptPath.hasPrefix("http") ? scriptPath : "https://www.youtube.com" + scriptPath
        let legacyURL = scriptURL.replacingOccurrences(of: "/dg=0/", with: "/exm=base/ed=1/")
            .replacingOccurrences(of: "/m=base", with: "/m=main")
        for url in [scriptURL, legacyURL] {
            guard let script = await getText(url) else { continue }
            let pattern = "clientId:\"([-\\w]+\\.apps\\.googleusercontent\\.com)\",\\n?[$\\w]+:\"(\\w+)\""
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: script, range: NSRange(script.startIndex..., in: script)),
               let idRange = Range(match.range(at: 1), in: script),
               let secretRange = Range(match.range(at: 2), in: script) {
                return (String(script[idRange]), String(script[secretRange]))
            }
        }
        return nil
    }

    // MARK: - HTTP

    private static var deviceId: String {
        let key = "onetube.device_id"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = UUID().uuidString.lowercased()
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    private func getText(_ string: String) async -> String? {
        guard let url = URL(string: string) else { return nil }
        var request = URLRequest(url: url)
        request.setValue(InnerTubeConstants.tvBrowseUserAgent, forHTTPHeaderField: "User-Agent")
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return String(decoding: result.0, as: UTF8.self)
    }

    private func postJSON(_ string: String, _ body: [String: Any]) async -> [String: Any]? {
        guard let url = URL(string: string) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(InnerTubeConstants.tvBrowseUserAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        // OAuth errors (e.g. authorization_pending) come back as HTTP 400/428
        // with a JSON body, so the body is read whatever the status.
        guard let result = try? await URLSession.shared.data(for: request) else { return nil }
        return try? JSONSerialization.jsonObject(with: result.0) as? [String: Any]
    }

    private static func firstGroup(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}

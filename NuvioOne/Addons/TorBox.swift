import Foundation

/// TorBox, as the source uses it (data/remote/api/TorboxApi.kt,
/// core/debrid/TorboxDirectDebridResolver.kt, DebridFileSelection.kt):
/// device-code linking, an API key as Bearer token, cache checks, and
/// torrent -> HTTP link resolution. The key lives in the Keychain.
enum TorBox {
    static let base = "https://api.torbox.app/"
    private static let keychainAccount = "torbox-api-key"

    // MARK: - Key

    static var apiKey: String? {
        guard let data = KeychainStore.load(account: keychainAccount),
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    static var isLinked: Bool { apiKey != nil }

    static func save(apiKey: String) {
        KeychainStore.save(Data(apiKey.utf8), account: keychainAccount)
    }

    static func unlink() {
        KeychainStore.clear(account: keychainAccount)
    }

    /// GET v1/api/user/me answers 200 for a valid key.
    static func validate(apiKey: String) async -> Bool {
        guard let url = URL(string: base + "v1/api/user/me") else { return false }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        guard let result = try? await URLSession.shared.data(for: request) else { return false }
        return (result.1 as? HTTPURLResponse)?.statusCode == 200
    }

    // MARK: - Device code

    struct DeviceAuthorization {
        let deviceCode: String
        let code: String
        let verificationURL: String
        let friendlyVerificationURL: String
        let interval: Int
    }

    /// GET v1/api/user/auth/device/start?app=Nuvio (the source's app name;
    /// TorBox shows it on the approval page).
    static func startDeviceAuthorization() async -> DeviceAuthorization? {
        guard let url = URL(string: base + "v1/api/user/auth/device/start?app=Nuvio"),
              let data = await AddonClient.fetchData(url),
              let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = envelope["data"] as? [String: Any],
              let deviceCode = body["device_code"] as? String, !deviceCode.isEmpty,
              let code = body["code"] as? String,
              let verification = body["verification_url"] as? String
        else { return nil }
        return DeviceAuthorization(
            deviceCode: deviceCode, code: code, verificationURL: verification,
            friendlyVerificationURL: (body["friendly_verification_url"] as? String) ?? verification,
            interval: max(1, AddonJSON.int(body["interval"]) ?? 5))
    }

    /// POST v1/api/user/auth/device/token {device_code}; data.access_token
    /// once the user approves, nil while pending.
    static func redeem(deviceCode: String) async -> String? {
        guard let url = URL(string: base + "v1/api/user/auth/device/token") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["device_code": deviceCode])
        guard let result = try? await URLSession.shared.data(for: request),
              let envelope = try? JSONSerialization.jsonObject(with: result.0) as? [String: Any],
              let body = envelope["data"] as? [String: Any],
              let token = body["access_token"] as? String, !token.isEmpty
        else { return nil }
        return token
    }

    // MARK: - Cache check

    /// POST v1/api/torrents/checkcached?format=object {hashes}; the returned
    /// object is keyed by the cached hashes.
    static func cachedHashes(_ hashes: [String]) async -> Set<String> {
        guard let key = apiKey, !hashes.isEmpty,
              let url = URL(string: base + "v1/api/torrents/checkcached?format=object") else { return [] }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["hashes": hashes])
        guard let result = try? await URLSession.shared.data(for: request),
              let envelope = try? JSONSerialization.jsonObject(with: result.0) as? [String: Any],
              let map = envelope["data"] as? [String: Any]
        else { return [] }
        return Set(map.keys.map { $0.lowercased() })
    }

    // MARK: - Resolve

    enum ResolveError: LocalizedError {
        case notLinked, notCached, stale, failed
        /// TorBox refused with its own reason (e.g. ACTIVE_LIMIT).
        case server(String)

        var errorDescription: String? {
            switch self {
            case .notLinked: return "TorBox didn't accept the saved sign-in. Unlink and link TorBox again in Settings > TorBox."
            case .notCached: return "This torrent isn't cached on TorBox. Pick a stream marked Cached."
            case .stale: return "TorBox couldn't give a playable link for this stream. Try another one."
            case .failed: return "TorBox didn't answer. Check the connection and try again."
            case .server(let reason): return "TorBox said: \(reason)"
            }
        }
    }

    /// TorBox error envelope -> (code, readable detail).
    private static func envelopeError(_ data: Data) -> (code: String?, detail: String?) {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return (json?["error"] as? String, json?["detail"] as? String)
    }

    /// Already in the account? (mylist, matched by hash). Reusing it avoids
    /// re-adding the same torrent on every play.
    private static func existingTorrentId(hash: String, key: String) async -> Int? {
        guard let url = URL(string: base + "v1/api/torrents/mylist?bypass_cache=true") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        guard let result = try? await URLSession.shared.data(for: request),
              let envelope = try? JSONSerialization.jsonObject(with: result.0) as? [String: Any],
              let list = envelope["data"] as? [[String: Any]] else { return nil }
        return list.first { ($0["hash"] as? String)?.lowercased() == hash.lowercased() }
            .flatMap { AddonJSON.int($0["id"]) }
    }

    /// createtorrent (add_only_if_cached, 409 = not cached) -> mylist (files)
    /// -> pick the file -> requestdl -> HTTP URL.
    static func resolve(_ stream: AddonStream, season: Int?, episode: Int?) async throws -> URL {
        guard let key = apiKey else { throw ResolveError.notLinked }
        guard let hash = stream.infoHash else { throw ResolveError.stale }

        // Magnet: btih + display name + trackers from `sources` ("tracker:").
        var magnet = "magnet:?xt=urn:btih:\(hash)"
        if let name = stream.filename?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            magnet += "&dn=\(name)"
        }
        for tracker in stream.trackers {
            magnet += "&tr=" + (tracker.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? tracker)
        }

        let torrentId: Int
        if let existing = await existingTorrentId(hash: hash, key: key) {
            torrentId = existing
        } else {
            torrentId = try await createTorrent(magnet: magnet, key: key)
        }
        return try await link(torrentId: torrentId, key: key, stream: stream, season: season, episode: episode)
    }

    /// createtorrent (multipart, add_only_if_cached) -> torrent id.
    /// 409 / "cached" errors = not cached; NO_AUTH / BAD_TOKEN / AUTH_ERROR
    /// = sign-in rejected; anything else surfaces TorBox's own reason.
    private static func createTorrent(magnet: String, key: String) async throws -> Int {
        guard let createURL = URL(string: base + "v1/api/torrents/createtorrent") else { throw ResolveError.failed }
        let boundary = "homeyo-\(UUID().uuidString)"
        var body = Data()
        for (name, value) in [("magnet", magnet), ("add_only_if_cached", "true"), ("allow_zip", "false")] {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)--\r\n".utf8))
        var create = URLRequest(url: createURL)
        create.httpMethod = "POST"
        create.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        create.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        create.httpBody = body
        guard let created = try? await URLSession.shared.data(for: create) else { throw ResolveError.failed }
        let createStatus = (created.1 as? HTTPURLResponse)?.statusCode ?? -1
        if createStatus == 409 { throw ResolveError.notCached }
        if let envelope = try? JSONSerialization.jsonObject(with: created.0) as? [String: Any],
           (200..<300).contains(createStatus), envelope["success"] as? Bool != false,
           let data = envelope["data"] as? [String: Any],
           let torrentId = AddonJSON.int(data["torrent_id"]) ?? AddonJSON.int(data["id"]) {
            return torrentId
        }
        let (code, detail) = envelopeError(created.0)
        if ["NO_AUTH", "BAD_TOKEN", "AUTH_ERROR"].contains(code ?? "") || createStatus == 401 {
            throw ResolveError.notLinked
        }
        if (detail ?? "").lowercased().contains("cached") || code == "DOWNLOAD_NOT_CACHED" {
            throw ResolveError.notCached
        }
        throw ResolveError.server(detail ?? code ?? "HTTP \(createStatus)")
    }

    /// mylist?id= -> pick the file -> requestdl -> the HTTP link.
    private static func link(torrentId: Int, key: String, stream: AddonStream, season: Int?, episode: Int?) async throws -> URL {

        // mylist?id=&bypass_cache=true -> files.
        guard let listURL = URL(string: base + "v1/api/torrents/mylist?id=\(torrentId)&bypass_cache=true") else { throw ResolveError.failed }
        var list = URLRequest(url: listURL)
        list.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        guard let listed = try? await URLSession.shared.data(for: list),
              let listEnvelope = try? JSONSerialization.jsonObject(with: listed.0) as? [String: Any],
              let torrent = listEnvelope["data"] as? [String: Any],
              let files = torrent["files"] as? [[String: Any]],
              let file = selectFile(files, stream: stream, season: season, episode: episode),
              let fileId = AddonJSON.int(file["id"])
        else { throw ResolveError.stale }

        // requestdl?token=&torrent_id=&file_id= -> data is the link.
        var components = URLComponents(string: base + "v1/api/torrents/requestdl")!
        components.queryItems = [
            URLQueryItem(name: "token", value: key),
            URLQueryItem(name: "torrent_id", value: String(torrentId)),
            URLQueryItem(name: "file_id", value: String(fileId)),
            URLQueryItem(name: "zip_link", value: "false"),
            URLQueryItem(name: "redirect", value: "false"),
            URLQueryItem(name: "append_name", value: "false"),
        ]
        guard let linkURL = components.url else { throw ResolveError.failed }
        var link = URLRequest(url: linkURL)
        link.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        guard let linked = try? await URLSession.shared.data(for: link) else { throw ResolveError.failed }
        if let linkEnvelope = try? JSONSerialization.jsonObject(with: linked.0) as? [String: Any],
           let string = linkEnvelope["data"] as? String, let url = URL(string: string) {
            return url
        }
        let (code, detail) = envelopeError(linked.0)
        if ["NO_AUTH", "BAD_TOKEN", "AUTH_ERROR"].contains(code ?? "") { throw ResolveError.notLinked }
        if let reason = detail ?? code { throw ResolveError.server(reason) }
        throw ResolveError.stale
    }

    // MARK: - File selection (DebridFileSelection.kt)

    private static let videoExtensions = [".mp4", ".mkv", ".webm", ".avi", ".mov", ".m4v", ".ts", ".m2ts", ".wmv", ".flv"]

    /// 1. the stream's filename hint (full path, then basename);
    /// 2. the SxxEyy / NxNN episode pattern;
    /// 3. if a hint or pattern existed but matched nothing (or several), none;
    /// 4. fileIdx; 5. the largest video file.
    static func selectFile(_ files: [[String: Any]], stream: AddonStream, season: Int?, episode: Int?) -> [String: Any]? {
        func path(_ file: [String: Any]) -> String {
            let raw = [file["name"], file["absolute_path"], file["short_name"]]
                .compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
            var normalized = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\", with: "/")
            while normalized.hasPrefix("/") { normalized.removeFirst() }
            return normalized
        }
        func basename(_ value: String) -> String { value.components(separatedBy: "/").last ?? value }
        func isPlayable(_ file: [String: Any]) -> Bool {
            let mime = (file["mimetype"] as? String) ?? (file["mime_type"] as? String) ?? ""
            let name = path(file).lowercased()
            return mime.lowercased().hasPrefix("video/") || videoExtensions.contains { name.hasSuffix($0) }
        }
        let playable = files.filter(isPlayable)
        guard !playable.isEmpty else { return nil }

        if let name = stream.filename?.replacingOccurrences(of: "\\", with: "/"), !name.isEmpty {
            let exact = playable.filter { path($0).caseInsensitiveCompare(name) == .orderedSame
                || (name.contains("/") && path($0).lowercased().hasSuffix("/" + name.lowercased())) }
            if !exact.isEmpty { return exact.count == 1 ? exact[0] : nil }
            let base = basename(name).lowercased()
            let byBase = playable.filter { basename(path($0)).lowercased() == base }
            if !byBase.isEmpty { return byBase.count == 1 ? byBase[0] : nil }
        }

        var hadPattern = false
        if let season, let episode,
           let regex = try? NSRegularExpression(
               pattern: "(?<![a-z0-9])(?:s0*\(season)e0*\(episode)|0*\(season)x0*\(episode))(?![0-9])",
               options: .caseInsensitive) {
            hadPattern = true
            let matches = playable.filter { file in
                let name = basename(path(file))
                return regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
            }
            if !matches.isEmpty { return matches.count == 1 ? matches[0] : nil }
        }

        if (stream.filename?.isEmpty == false) || hadPattern { return nil }
        if let index = stream.fileIdx, files.indices.contains(index), isPlayable(files[index]) { return files[index] }
        return playable.max { (AddonJSON.int($0["size"]) ?? 0) < (AddonJSON.int($1["size"]) ?? 0) }
    }
}

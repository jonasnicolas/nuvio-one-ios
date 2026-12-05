import Foundation

/// Stalker portal client (MAG / Ministra middleware), ported from
/// StalkerClient.kt with the transport of livetv/stalker/StalkerGateway.kt.
///
/// handshake -> get_profile (MAG250 metrics, MAC / serial / device ids)
/// -> do_auth when the portal asks for a login (status 2) -> second
/// get_profile. The session (endpoint + bearer token) is memory-only;
/// a 401/403 or an "authorization failed" style answer retires it and the
/// request is retried once with a fresh handshake. Every request carries
/// the MAG user agent, the mac / stb_lang / timezone cookies, SN and the
/// bearer token, and may only be redirected to the same origin.
///
/// Live TV only: genres (get_genres), channels (get_all_channels, else
/// paged get_ordered_list), the portal guide (get_epg_info) and
/// create_link at play time. Movies and series are not ported.
actor StalkerClient {
    private struct Session: Sendable {
        let id = UUID()
        let endpoint: String
        let token: String?
        let generation: Int
    }

    private struct PendingAuthentication {
        let id: UUID
        let task: Task<Session, Error>
    }

    private struct HTTPResult {
        let status: Int
        let data: Data
        let finalURL: String?
    }

    /// The source's private AuthenticationFailure / EndpointMissing.
    private enum Signal: Error {
        case authenticationFailure
        case endpointMissing
    }

    private static let userAgent = "Mozilla/5.0 (QtEmbedded; U; Linux; C) AppleWebKit/533.3 (KHTML, like Gecko) MAG250 stbapp ver: 2 rev: 250 Safari/533.3"
    private static let authMessages: Set<String> = [
        "authorization failed", "authentication failed", "not authorized", "unauthorized",
        "invalid token", "token expired", "access denied",
    ]

    let config: StalkerConfig
    private let limits: StalkerLimits
    private let http: URLSession
    private var session: Session?
    private var pending: PendingAuthentication?
    private var generation = 0
    private var invalidated = false

    init(config: StalkerConfig, limits: StalkerLimits = StalkerLimits()) {
        self.config = config
        self.limits = limits
        // Our own Cookie header only: no cookie jar, no cache.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 180
        self.http = URLSession(configuration: configuration)
    }

    // MARK: - Public API

    /// Validates the account profile as well as obtaining a token.
    func authenticate() async throws {
        _ = try await acquireSession()
    }

    /// Terminal: an edited or removed source must create a new client.
    func invalidate() {
        generation += 1
        invalidated = true
        session = nil
        pending?.task.cancel()
        pending = nil
        http.invalidateAndCancel()
    }

    /// The portal headers for a media request (StalkerMediaAuthorization):
    /// only when the media URL is on the portal's own origin, never for a
    /// CDN link.
    func mediaHeaders(for mediaURL: String) async throws -> [String: String] {
        let active = try await acquireSession()
        guard let portal = URL(string: active.endpoint),
              let target = try? StalkerWire.httpURL(mediaURL),
              StalkerWire.sameOrigin(portal, target) else { return [:] }
        let allowed: Set<String> = ["Cookie", "Authorization", "SN", "User-Agent", "X-User-Agent", "Origin", "Referer"]
        return requestHeaders(token: active.token, endpoint: active.endpoint).filter { allowed.contains($0.key) }
    }

    func liveGroups() async throws -> [StalkerGroup] {
        try await groups(type: "itv", action: "get_genres")
    }

    func liveChannels() async throws -> [StalkerChannel] {
        var all: [[String: Any]]?
        do {
            let response = try await authenticated(["type": "itv", "action": "get_all_channels"])
            let rows = try StalkerWire.list(response)
            let total = (response as? [String: Any]).flatMap { StalkerWire.integer($0, "total_items") }
            if let total, total < Int64(rows.count) || total > Int64(limits.maxItems) {
                throw StalkerError.paginationFailed
            }
            if let total, total > Int64(rows.count) { all = nil } else { all = rows }
        } catch let error as StalkerError where error == .unsupported || error == .invalidResponse {
            all = nil
        }
        let rows: [[String: Any]]
        if let all {
            rows = all
        } else {
            rows = try await pages(type: "itv", extra: ["genre": "*", "sortby": "number"])
        }
        try checkItemCount(rows.count)
        var identities = Set<String>()
        for row in rows {
            let id = try Self.requiredId(row)
            if !identities.insert(id).inserted { throw StalkerError.paginationFailed }
        }
        let endpoint = try await acquireSession().endpoint
        var channels: [StalkerChannel] = []
        channels.reserveCapacity(rows.count)
        for row in rows {
            let id = try Self.requiredId(row)
            let stream = try Self.reference(row, kind: .live)
            let archiveDays = Int(min(max(StalkerWire.integer(row, "tv_archive_duration", "archive_duration") ?? 0, 0), 36_500))
            channels.append(StalkerChannel(
                id: id,
                name: StalkerWire.text(row, "name", "title") ?? id,
                stream: stream,
                number: StalkerWire.text(row, "number"),
                logo: StalkerWire.image(StalkerWire.text(row, "logo", "screenshot_uri"), endpoint: endpoint),
                groupId: StalkerWire.text(row, "tv_genre_id", "genre_id"),
                epgId: StalkerWire.text(row, "xmltv_id", "epg_id"),
                archiveEnabled: StalkerWire.flag(row, "tv_archive", "archive") == true && archiveDays > 0,
                archiveDays: archiveDays))
        }
        return channels
    }

    /// The portal's bulk guide (get_epg_info) for `hours` ahead. The source
    /// streams this through StalkerGuideReader; here the answer is decoded
    /// in memory with the same row fields and the same strictness.
    func guide(hours: Int = 168) async throws -> [StalkerProgramme] {
        if hours <= 0 || hours > limits.maxGuideHours { throw StalkerError.tooLarge }
        let value = try await authenticated(["type": "itv", "action": "get_epg_info", "period": String(hours)])
        return try parseGuide(value)
    }

    /// A playable link: a static command when the channel says it needs no
    /// temporary link, else create_link (type itv / vod / tv_archive).
    func resolve(_ stream: StalkerStreamRef) async throws -> StalkerResolvedStream {
        if StalkerWire.isBlank(stream.providerId) { throw StalkerError.linkUnavailable }
        let active = try await acquireSession()
        var command = stream.command
        if stream.kind == .archive {
            guard let programme = stream.programId, Self.validArchiveId(programme) else {
                throw StalkerError.linkUnavailable
            }
            command = "auto /media/\(programme).mpg"
        }
        if (StalkerWire.isBlank(command) || (stream.hasFiles && StalkerWire.direct(command) == nil)) && stream.kind == .vod {
            let files = try await pages(type: "vod", extra: ["movie_id": stream.movieId ?? stream.providerId])
            if files.count > 1 { throw StalkerError.ambiguousMediaFiles }
            guard let file = files.first, let fileCommand = StalkerWire.text(file, "cmd") else {
                throw StalkerError.linkUnavailable
            }
            command = fileCommand
        }
        let flagsKnownStatic = (stream.useHttpTmpLink == false || stream.useLoadBalancing == false) &&
            stream.useHttpTmpLink != true && stream.useLoadBalancing != true
        if (stream.kind == .live || stream.kind == .vod) && flagsKnownStatic, let staticURL = StalkerWire.direct(command) {
            try checkGeneration(active.generation)
            return StalkerResolvedStream(url: staticURL)
        }
        let type: String
        switch stream.kind {
        case .live: type = "itv"
        case .archive: type = "tv_archive"
        case .vod, .series: type = "vod"
        }
        var parameters: [String: String] = [
            "type": type, "action": "create_link", "cmd": command,
            "series": stream.seriesSelector ?? "", "forced_storage": "", "disable_ad": "0", "download": "0",
        ]
        if let movieId = stream.movieId { parameters["movie_id"] = movieId }
        if let seasonId = stream.seasonId { parameters["season_id"] = seasonId }
        guard let value = try await authenticated(parameters) as? [String: Any] else {
            throw StalkerError.linkUnavailable
        }
        if let error = StalkerWire.text(value, "error"), error != "0" { throw StalkerError.linkUnavailable }
        guard let link = StalkerWire.text(value, "cmd", "url") else { throw StalkerError.linkUnavailable }
        let endpoint = try await acquireSession().endpoint
        let resolvedURL = try StalkerWire.resolved(link, endpoint: endpoint, originalCommand: command)
        return StalkerResolvedStream(url: resolvedURL)
    }

    // MARK: - Catalogue helpers

    private func groups(type: String, action: String) async throws -> [StalkerGroup] {
        let response = try await authenticated(["type": type, "action": action])
        let rows = try StalkerWire.list(response)
        try checkItemCount(rows.count)
        return try rows.map { row in
            let id = try Self.requiredId(row)
            return StalkerGroup(id: id, name: StalkerWire.text(row, "title", "name") ?? id)
        }
    }

    private static func reference(_ row: [String: Any], kind: StalkerContentKind) throws -> StalkerStreamRef {
        let list = try selectors(row)
        let providerId = try requiredId(row)
        return StalkerStreamRef(
            kind: kind,
            providerId: providerId,
            command: StalkerWire.text(row, "cmd") ?? "",
            seriesSelector: list.isEmpty ? nil : list.joined(separator: ","),
            useHttpTmpLink: StalkerWire.flag(row, "use_http_tmp_link"),
            useLoadBalancing: StalkerWire.flag(row, "use_load_balancing"),
            movieId: StalkerWire.text(row, "video_id"),
            seasonId: StalkerWire.text(row, "season_id"),
            hasFiles: StalkerWire.flag(row, "has_files") == true)
    }

    private static func requiredId(_ row: [String: Any]) throws -> String {
        guard let id = StalkerWire.text(row, "id") else { throw StalkerError.invalidResponse }
        return id
    }

    private static func selectors(_ row: [String: Any]) throws -> [String] {
        guard let list = row["series"] as? [Any] else { return [] }
        return try list.map { element in
            guard let value = StalkerWire.scalar(element), let number = Int(value), number > 0 else {
                throw StalkerError.invalidResponse
            }
            return value
        }
    }

    private static func validArchiveId(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 256 && id.unicodeScalars.allSatisfy { scalar in
            (scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar))) || scalar == "_" || scalar == "-"
        }
    }

    private func checkItemCount(_ count: Int) throws {
        if count > limits.maxItems { throw StalkerError.tooLarge }
    }

    /// get_ordered_list paging with total_items / max_page_items
    /// consistency checks and duplicate-ID detection.
    private func pages(type: String, extra: [String: String], action: String = "get_ordered_list") async throws -> [[String: Any]] {
        var result: [[String: Any]] = []
        var seen = Set<String>()
        var total: Int64?
        var pageSize: Int64?
        var rawCount: Int64 = 0
        for page in 1...limits.maxPages {
            try Task.checkCancellation()
            var parameters = extra
            parameters["type"] = type
            parameters["action"] = action
            parameters["p"] = String(page)
            let value = try await authenticated(parameters)
            let envelope = value as? [String: Any]
            let rows = try StalkerWire.list(value)
            if let reported = envelope.flatMap({ StalkerWire.integer($0, "total_items") }) {
                if reported < 0 || reported > Int64(limits.maxItems) { throw StalkerError.tooLarge }
                if let total, reported != total { throw StalkerError.paginationFailed }
                total = reported
            }
            if let reported = envelope.flatMap({ StalkerWire.integer($0, "max_page_items") }) {
                if reported <= 0 || reported > Int64(limits.maxItems) { throw StalkerError.paginationFailed }
                if let pageSize, reported != pageSize { throw StalkerError.paginationFailed }
                pageSize = reported
            }
            if rows.isEmpty {
                if let total, rawCount < total { throw StalkerError.paginationFailed }
                return result
            }
            for row in rows {
                let id = try Self.requiredId(row)
                if !seen.insert(id).inserted { throw StalkerError.paginationFailed }
            }
            rawCount += Int64(rows.count)
            try checkItemCount(Int(min(rawCount, Int64(Int.max))))
            result += rows
            if let total {
                if rawCount > total { throw StalkerError.paginationFailed }
                if rawCount == total { return result }
            } else if value is [Any] {
                return result
            } else if let pageSize, Int64(rows.count) < pageSize {
                return result
            }
        }
        throw StalkerError.paginationFailed
    }

    // MARK: - Guide

    private func parseGuide(_ value: Any) throws -> [StalkerProgramme] {
        var programmes: [StalkerProgramme] = []
        let importedAt = Int64((Date().timeIntervalSince1970 * 1000).rounded())

        func append(_ element: Any, channel: String?) throws {
            guard let row = element as? [String: Any] else { throw StalkerError.invalidResponse }
            let guideRow = StalkerGuideRow(
                channelId: StalkerWire.text(row, "ch_id", "channel_id"),
                id: StalkerWire.text(row, "id", "program_id"),
                title: StalkerWire.text(row, "name", "title"),
                startTimestamp: StalkerWire.text(row, "start_timestamp"),
                stopTimestamp: StalkerWire.text(row, "stop_timestamp", "end_timestamp"),
                start: StalkerWire.text(row, "start", "time"),
                stop: StalkerWire.text(row, "stop", "time_to"),
                description: StalkerWire.text(row, "descr", "description", "plot"),
                category: StalkerWire.text(row, "category"),
                archive: StalkerWire.flag(row, "mark_archive", "is_archive", "archive"))
            let programme = try decodeProgramme(guideRow, channel: channel, importedAt: importedAt)
            programmes.append(programme)
            if programmes.count > limits.maxGuideProgrammes { throw StalkerError.tooLarge }
        }

        func channelRows(_ channel: String, _ data: Any) throws {
            let rows: [Any]
            if let array = data as? [Any] {
                rows = array
            } else if let object = data as? [String: Any] {
                if let nested = (object["data"] ?? object["epg"] ?? object["items"]) as? [Any] {
                    rows = nested
                } else if object.isEmpty {
                    rows = []
                } else {
                    throw StalkerError.invalidResponse
                }
            } else {
                throw StalkerError.invalidResponse
            }
            for row in rows { try append(row, channel: channel) }
        }

        if let array = value as? [Any] {
            for row in array { try append(row, channel: nil) }
        } else if let object = value as? [String: Any] {
            let data: Any = object["data"] ?? object
            if let array = data as? [Any] {
                for row in array { try append(row, channel: nil) }
            } else if let byChannel = data as? [String: Any] {
                for (channel, rows) in byChannel { try channelRows(channel, rows) }
            } else {
                throw StalkerError.invalidResponse
            }
        } else {
            throw StalkerError.invalidResponse
        }
        return programmes
    }

    private func decodeProgramme(_ row: StalkerGuideRow, channel: String?, importedAt: Int64) throws -> StalkerProgramme {
        func present(_ value: String?) -> String? {
            guard let value, !StalkerWire.isBlank(value) else { return nil }
            return value
        }
        guard let channelId = present(row.channelId) ?? channel else { throw StalkerError.invalidResponse }
        guard let startRaw = present(row.startTimestamp) ?? present(row.start),
              let stopRaw = present(row.stopTimestamp) ?? present(row.stop) else { throw StalkerError.invalidResponse }
        guard let start = StalkerWire.timestamp(startRaw, timezone: config.timezone),
              let stop = StalkerWire.timestamp(stopRaw, timezone: config.timezone) else {
            throw StalkerError.guideTimezoneUnsupported
        }
        if stop <= start { throw StalkerError.invalidResponse }
        let providerId = present(row.id)
        let archiveProgramId = providerId.flatMap { id in
            (Self.validArchiveId(id) && row.archive == true) ? id : nil
        }
        return StalkerProgramme(
            channelId: channelId, id: providerId ?? "\(channelId):\(start)", title: row.title ?? "",
            startMillis: start, stopMillis: stop, description: row.description, category: row.category,
            archiveAvailable: archiveProgramId != nil && start < importedAt, archiveProgramId: archiveProgramId)
    }

    // MARK: - Session

    private func acquireSession() async throws -> Session {
        try checkNotInvalidated()
        if let session { return session }
        // One handshake at a time: later callers wait for the running one.
        if let pending { return try await pending.task.value }
        let expected = generation
        let id = UUID()
        let task = Task { try await self.establishSession(expectedGeneration: expected) }
        pending = PendingAuthentication(id: id, task: task)
        do {
            let result = try await task.value
            if pending?.id == id { pending = nil }
            return result
        } catch {
            if pending?.id == id { pending = nil }
            throw error
        }
    }

    private func establishSession(expectedGeneration: Int) async throws -> Session {
        let supplied = try StalkerWire.configURL(config)
        let candidates = StalkerWire.endpoints(supplied)
        var failure: StalkerError?
        for endpoint in candidates {
            try checkGeneration(expectedGeneration)
            do {
                let authenticated = try await authenticateEndpoint(endpoint, epoch: expectedGeneration)
                try checkNotInvalidated()
                if generation != expectedGeneration { throw StalkerError.staleSession }
                session = authenticated
                return authenticated
            } catch Signal.endpointMissing {
                failure = .unsupported
            } catch Signal.authenticationFailure {
                throw StalkerError.authenticationFailed
            } catch let error as StalkerError {
                if error != .invalidResponse && error != .unsupported { throw error }
                failure = error
            }
        }
        throw failure ?? StalkerError.unsupported
    }

    private func authenticateEndpoint(_ endpoint: String, epoch: Int) async throws -> Session {
        guard let handshake = try await protocolGet(endpoint, ["type": "stb", "action": "handshake", "token": ""],
                                                    token: nil, epoch: epoch) as? [String: Any] else {
            throw StalkerError.invalidResponse
        }
        if handshake["token"] == nil { throw StalkerError.invalidResponse }
        let token = StalkerWire.text(handshake, "token")
        if let token, token.utf8.count > 16 * 1024 || token.unicodeScalars.contains(where: { $0.value < 0x21 || $0.value > 0x7e }) {
            throw StalkerError.invalidResponse
        }
        var profile = try await self.profile(endpoint, token: token, epoch: epoch, second: false, handshake: handshake)
        switch StalkerWire.integer(profile, "status") {
        case .some(1):
            throw StalkerError.accountBlocked
        case .some(2):
            if StalkerWire.isBlank(config.username) || StalkerWire.isBlank(config.password) {
                throw StalkerError.authenticationRequired
            }
            var parameters: [String: String] = ["type": "stb", "action": "do_auth",
                                                "login": config.username, "password": config.password]
            parameters.merge(deviceParameters()) { _, new in new }
            let answer = try await protocolGet(endpoint, parameters, token: token, epoch: epoch)
            let accepted = StalkerWire.scalar(answer)
            if accepted != "true" && accepted != "1" { throw StalkerError.authenticationFailed }
            profile = try await self.profile(endpoint, token: token, epoch: epoch, second: true, handshake: handshake)
            switch StalkerWire.integer(profile, "status") {
            case .some(1): throw StalkerError.accountBlocked
            case .some(2): throw StalkerError.authenticationFailed
            default: break
            }
        default:
            break
        }
        let status = StalkerWire.integer(profile, "status")
        if profile["status"] != nil && status == nil { throw StalkerError.invalidResponse }
        if let status, status != 0 { throw StalkerError.authenticationFailed }
        let profileKeys: Set<String> = ["id", "name", "stb_type", "account_page_url", "watchdog_timeout", "login"]
        if status == nil && !profile.keys.contains(where: { profileKeys.contains($0) }) {
            throw StalkerError.invalidResponse
        }
        return Session(endpoint: endpoint, token: token, generation: epoch)
    }

    private func profile(_ endpoint: String, token: String?, epoch: Int, second: Bool,
                         handshake: [String: Any]) async throws -> [String: Any] {
        var metrics: [String: String] = ["mac": normalizedMAC, "model": "MAG250", "type": "STB"]
        if !StalkerWire.isBlank(config.serialNumber) { metrics["sn"] = config.serialNumber }
        if !StalkerWire.isBlank(config.deviceId) { metrics["uid"] = config.deviceId }
        if let random = StalkerWire.text(handshake, "random") { metrics["random"] = random }
        let metricsData = (try? JSONSerialization.data(withJSONObject: metrics, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        var parameters: [String: String] = [
            "type": "stb", "action": "get_profile", "stb_type": "MAG250", "hd": "1",
            "auth_second_step": second ? "1" : "0", "metrics": String(decoding: metricsData, as: UTF8.self),
        ]
        parameters.merge(deviceParameters()) { _, new in new }
        if let notValid = StalkerWire.text(handshake, "not_valid") { parameters["not_valid_token"] = notValid }
        guard let value = try await protocolGet(endpoint, parameters, token: token, epoch: epoch) as? [String: Any] else {
            throw StalkerError.invalidResponse
        }
        let message = (StalkerWire.text(value, "error", "msg", "block_msg") ?? "").lowercased()
        let knownStatus = StalkerWire.integer(value, "status").map { [Int64(0), 1, 2].contains($0) } ?? false
        if !knownStatus && ["device", "serial", "signature"].contains(where: { message.contains($0) }) {
            throw StalkerError.deviceAuthRequired
        }
        return value
    }

    private func deviceParameters() -> [String: String] {
        var result: [String: String] = [:]
        if !StalkerWire.isBlank(config.serialNumber) { result["sn"] = config.serialNumber }
        if !StalkerWire.isBlank(config.deviceId) { result["device_id"] = config.deviceId }
        if !StalkerWire.isBlank(config.deviceId2) { result["device_id2"] = config.deviceId2 }
        if !StalkerWire.isBlank(config.signature) { result["signature"] = config.signature }
        return result
    }

    private var normalizedMAC: String {
        config.mac.replacingOccurrences(of: "-", with: ":").uppercased()
    }

    // MARK: - Requests

    /// An authenticated portal call; one fresh handshake on an auth failure.
    private func authenticated(_ parameters: [String: String]) async throws -> Any {
        var active = try await acquireSession()
        for attempt in 0..<2 {
            do {
                return try await protocolGet(active.endpoint, parameters, token: active.token, epoch: active.generation)
            } catch Signal.authenticationFailure {
                if attempt == 1 { throw StalkerError.authenticationFailed }
                retire(active)
                active = try await acquireSession()
            } catch Signal.endpointMissing {
                throw StalkerError.unsupported
            }
        }
        throw StalkerError.authenticationFailed
    }

    /// One GET, classified like the source: 401/403 and auth messages are
    /// auth failures, 404/405/501 a missing endpoint, other non-2xx a network
    /// error, and the answer must be a {"js": ...} envelope.
    private func protocolGet(_ endpoint: String, _ parameters: [String: String], token: String?, epoch: Int) async throws -> Any {
        try checkGeneration(epoch)
        let response = try await fetch(StalkerWire.requestURL(endpoint, parameters),
                                       headers: requestHeaders(token: token, endpoint: endpoint))
        try checkGeneration(epoch)
        try checkFinalURL(endpoint, response.finalURL)
        if response.status == 401 || response.status == 403 { throw Signal.authenticationFailure }
        if [404, 405, 501].contains(response.status) { throw Signal.endpointMissing }
        if !(200...299).contains(response.status) { throw StalkerError.network }
        if response.data.count > limits.maxResponseBytes { throw StalkerError.tooLarge }
        let trimmed = String(decoding: response.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if isAuthMessage(trimmed) { throw Signal.authenticationFailure }
        guard let root = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [.fragmentsAllowed])) as? [String: Any],
              let js = root["js"] else {
            throw StalkerError.invalidResponse
        }
        if !(js is [String: Any]) && !(js is [Any]), let text = StalkerWire.scalar(js), isAuthMessage(text) {
            throw Signal.authenticationFailure
        }
        if let envelope = js as? [String: Any] {
            let error = StalkerWire.text(envelope, "error", "message")
            if let error, isAuthMessage(error) { throw Signal.authenticationFailure }
            if let lower = error?.lowercased(), ["unknown action", "unsupported action", "not implemented"].contains(lower) {
                throw StalkerError.unsupported
            }
            let action = parameters["action"] ?? ""
            if let error, error != "0", action != "get_profile" && action != "create_link" {
                throw StalkerError.invalidResponse
            }
        }
        return js
    }

    private func requestHeaders(token: String?, endpoint: String) -> [String: String] {
        var headers: [String: String] = [
            "Accept": "application/json",
            "User-Agent": Self.userAgent,
            "X-User-Agent": "Model: MAG250; Link: Ethernet",
            "Referer": StalkerWire.installationBase(endpoint) + "c/",
            "Origin": StalkerWire.origin(endpoint),
            "Cookie": "mac=\(StalkerWire.encode(normalizedMAC)); stb_lang=\(StalkerWire.encode(config.language)); timezone=\(StalkerWire.encode(config.timezone))",
        ]
        if !StalkerWire.isBlank(config.serialNumber) { headers["SN"] = config.serialNumber }
        if let token, !StalkerWire.isBlank(token) { headers["Authorization"] = "Bearer \(token)" }
        return headers
    }

    private func fetch(_ address: String, headers: [String: String]) async throws -> HTTPResult {
        guard let url = URL(string: address) else { throw StalkerError.invalidConfig }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let redirectGuard = StalkerRedirectGuard(origin: url, headers: headers)
        do {
            let (data, response) = try await http.data(for: request, delegate: redirectGuard)
            guard let httpResponse = response as? HTTPURLResponse else { throw StalkerError.network }
            return HTTPResult(status: httpResponse.statusCode, data: data, finalURL: httpResponse.url?.absoluteString)
        } catch let error as StalkerError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            if invalidated { throw StalkerError.staleSession }
            throw StalkerError.network
        }
    }

    private func checkFinalURL(_ endpoint: String, _ finalURL: String?) throws {
        guard let finalURL else { return }
        let target = try StalkerWire.httpURL(finalURL, error: .invalidResponse)
        guard let portal = URL(string: endpoint), StalkerWire.sameOrigin(portal, target) else {
            throw StalkerError.invalidResponse
        }
    }

    private func retire(_ active: Session) {
        if session?.id == active.id { session = nil }
    }

    private func isAuthMessage(_ message: String) -> Bool {
        var value = message.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix(".") { value.removeLast() }
        return Self.authMessages.contains(value.lowercased())
    }

    private func checkGeneration(_ epoch: Int) throws {
        try checkNotInvalidated()
        if generation != epoch { throw StalkerError.staleSession }
    }

    private func checkNotInvalidated() throws {
        if invalidated { throw StalkerError.staleSession }
    }
}

/// Portal identity headers may only follow a redirect to the same origin
/// (StalkerGateway.open: at most 5 hops). A refused redirect returns the
/// 3xx answer itself, which the client treats as a network error.
final class StalkerRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let origin: URL
    private let headers: [String: String]
    private var hops = 0

    init(origin: URL, headers: [String: String]) {
        self.origin = origin
        self.headers = headers
        super.init()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        hops += 1
        guard hops <= 5, let target = request.url, target.fragment == nil,
              StalkerWire.sameOrigin(origin, target) else { return completionHandler(nil) }
        var next = request
        for (name, value) in headers { next.setValue(value, forHTTPHeaderField: name) }
        completionHandler(next)
    }
}

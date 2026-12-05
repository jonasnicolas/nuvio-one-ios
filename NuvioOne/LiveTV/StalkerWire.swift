import Foundation

/// Stalker wire helpers, ported from StalkerWire.kt: config and URL
/// validation, endpoint discovery, request URLs, same-origin checks,
/// media command resolution, artwork links, durations and portal times.
/// JSON comes from JSONSerialization ([String: Any] / [Any]).
enum StalkerWire {
    private static let macPattern = "^[0-9a-fA-F]{2}([:-][0-9a-fA-F]{2}){5}$"
    private static let wrappers: Set<String> = ["ffmpeg", "ffrt", "ffrt2", "ffrt3", "ffrt4", "auto"]
    private static let datePattern = try? NSRegularExpression(
        pattern: "^([0-9]{4})-([0-9]{2})-([0-9]{2})[ T]([0-9]{2}):([0-9]{2})(?::([0-9]{2}))?(?:\\.[0-9]{1,9})?(Z|[+-][0-9]{2}:?[0-9]{2})?$")
    /// Protocol and session parameters this client always supplies itself.
    private static let reservedParameters: Set<String> = [
        "type", "action", "token", "JsHttpRequest", "mac", "sn", "device_id", "device_id2", "signature",
        "cmd", "login", "password", "p", "period", "movie_id", "season_id", "series",
    ]
    /// RFC 3986 unreserved characters, ASCII only (ktor's encodeURLParameter).
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    static func isBlank(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - JSON accessors (JsonObject.text / integer / flag)

    /// The first non-blank scalar among `keys` (strings, numbers, booleans).
    static func text(_ row: [String: Any], _ keys: String...) -> String? {
        for key in keys {
            guard let value = row[key], let raw = scalar(value), !isBlank(raw) else { continue }
            return raw
        }
        return nil
    }

    static func scalar(_ value: Any) -> String? {
        if let string = value as? String { return string }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            return number.stringValue
        }
        return nil
    }

    static func integer(_ row: [String: Any], _ keys: String...) -> Int64? {
        for key in keys {
            guard let value = row[key], let raw = scalar(value), !isBlank(raw) else { continue }
            return Int64(raw)
        }
        return nil
    }

    static func flag(_ row: [String: Any], _ keys: String...) -> Bool? {
        for key in keys {
            guard let value = row[key], let raw = scalar(value) else { continue }
            switch raw.lowercased() {
            case "true", "1": return true
            case "false", "0": return false
            default: continue
            }
        }
        return nil
    }

    // MARK: - URLs

    static func configURL(_ config: StalkerConfig) throws -> URL {
        let headerFields = [config.mac, config.language, config.timezone, config.serialNumber]
        let secretFields = [config.username, config.password, config.deviceId, config.deviceId2, config.signature]
        let badHeader = headerFields.contains { field in
            field.unicodeScalars.contains { $0 == "\r" || $0 == "\n" || $0 == ";" }
        }
        let badSecret = secretFields.contains { field in
            field.unicodeScalars.contains { $0.value == 0 }
        }
        if config.mac.range(of: macPattern, options: .regularExpression) == nil || isBlank(config.timezone) ||
            isBlank(config.language) || badHeader || badSecret {
            throw StalkerError.invalidConfig
        }
        return try httpURL(config.portalUrl, error: .invalidConfig)
    }

    /// An absolute http(s) URL with a host, no user info, no whitespace or
    /// control characters and no backslashes.
    static func httpURL(_ value: String, error: StalkerError = .linkUnavailable) throws -> URL {
        let scalars = value.unicodeScalars
        if scalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7f || $0 == "\\" }) ||
            value.range(of: "^https?://[^/?#]+", options: [.regularExpression, .caseInsensitive]) == nil {
            throw error
        }
        guard let schemeEnd = value.range(of: "://") else { throw error }
        let authority = value[schemeEnd.upperBound...].prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        if authority.isEmpty || authority.contains("@") { throw error }
        guard let url = URL(string: value),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else { throw error }
        return url
    }

    /// Lower-cased scheme, host (without a trailing dot) and effective port.
    private static func originParts(_ url: URL) -> (scheme: String, host: String, port: Int)? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              var host = components.host?.lowercased() else { return nil }
        while host.hasSuffix(".") { host.removeLast() }
        let port = components.port ?? (scheme == "https" ? 443 : 80)
        return (scheme, host, port)
    }

    static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        guard let left = originParts(a), let right = originParts(b) else { return false }
        return left.scheme == right.scheme && left.host == right.host && left.port == right.port
    }

    private static func trimTrailingSlashes(_ value: String) -> String {
        var result = value
        while result.hasSuffix("/") { result.removeLast() }
        return result
    }

    private static func before(_ value: String, _ delimiter: Character) -> String {
        if let index = value.firstIndex(of: delimiter) { return String(value[..<index]) }
        return value
    }

    /// Candidate load endpoints for the supplied portal address: the address
    /// itself when it names a file, then {base}/portal.php and
    /// {base}/server/load.php (and /stalker_portal/server/load.php at the root).
    static func endpoints(_ supplied: URL) -> [String] {
        guard var clean = URLComponents(url: supplied, resolvingAgainstBaseURL: false) else { return [] }
        clean.fragment = nil
        let path = trimTrailingSlashes(clean.percentEncodedPath)
        let lower = path.lowercased()
        let lastSegment = path.range(of: "/", options: .backwards).map { String(path[$0.upperBound...]) } ?? path
        let explicit = lastSegment.contains(".") && !path.hasSuffix("/c")
        var base: String
        if lower.hasSuffix("/c/index.html") || lower.hasSuffix("/c/index.php") {
            base = path.range(of: "/c/", options: .backwards).map { String(path[..<$0.lowerBound]) } ?? path
        } else if lower.hasSuffix("/server/load.php") {
            base = String(path.dropLast("/server/load.php".count))
        } else if lower.hasSuffix("/portal.php") {
            base = String(path.dropLast("/portal.php".count))
        } else if lower.hasSuffix("/c") {
            base = String(path.dropLast(2))
        } else if explicit {
            base = path.range(of: "/", options: .backwards).map { String(path[..<$0.lowerBound]) } ?? ""
        } else {
            base = path
        }
        base = trimTrailingSlashes(base)
        func at(_ pathValue: String) -> String? {
            var components = clean
            components.percentEncodedPath = pathValue
            components.percentEncodedQuery = nil
            components.fragment = nil
            return components.string
        }
        var result: [String] = []
        if explicit, let whole = clean.string { result.append(whole) }
        if let portal = at(base + "/portal.php") { result.append(portal) }
        if let load = at(base + "/server/load.php") { result.append(load) }
        if base.isEmpty, let fallback = at("/stalker_portal/server/load.php") { result.append(fallback) }
        var seen = Set<String>()
        return result.filter { seen.insert($0).inserted }
    }

    /// The installation folder of a load endpoint, ending in "/".
    static func installationBase(_ endpoint: String) -> String {
        guard var components = URLComponents(string: endpoint) else { return endpoint }
        let path = components.percentEncodedPath
        let base: String
        if path.lowercased().hasSuffix("/server/load.php") {
            base = String(path.dropLast("server/load.php".count))
        } else {
            base = (path.range(of: "/", options: .backwards).map { String(path[..<$0.lowerBound]) } ?? "") + "/"
        }
        components.percentEncodedPath = base
        components.percentEncodedQuery = nil
        components.fragment = nil
        return components.string ?? endpoint
    }

    /// scheme://host[:port] of an endpoint.
    static func origin(_ endpoint: String) -> String {
        guard var components = URLComponents(string: endpoint) else { return endpoint }
        components.percentEncodedPath = ""
        components.percentEncodedQuery = nil
        components.fragment = nil
        return trimTrailingSlashes(components.string ?? endpoint)
    }

    private static func scheme(_ endpoint: String) -> String {
        URLComponents(string: endpoint)?.scheme ?? "http"
    }

    /// Keeps custom route selectors already on the endpoint, replaces the
    /// protocol/session parameters this client supplies, then appends
    /// JsHttpRequest=1-xml.
    static func requestURL(_ endpoint: String, _ parameters: [String: String]) -> String {
        guard var components = URLComponents(string: endpoint) else { return endpoint }
        let kept = (components.percentEncodedQueryItems ?? []).filter { item in
            let name = item.name.removingPercentEncoding ?? item.name
            return !reservedParameters.contains(name) && parameters[name] == nil
        }
        var pieces: [String] = kept.map { item in
            if let value = item.value { return "\(item.name)=\(value)" }
            return item.name
        }
        func rank(_ key: String) -> Int { key == "type" ? 0 : key == "action" ? 1 : 2 }
        let keys = parameters.keys.sorted { a, b in
            rank(a) == rank(b) ? a < b : rank(a) < rank(b)
        }
        for key in keys {
            pieces.append("\(encode(key))=\(encode(parameters[key] ?? ""))")
        }
        pieces.append("JsHttpRequest=1-xml")
        components.percentEncodedQuery = pieces.joined(separator: "&")
        components.fragment = nil
        return components.string ?? endpoint
    }

    // MARK: - Lists

    /// A row list: a bare array, {"data": [...]}, {"data": {id: row}} or an
    /// object whose values are all rows. Object-keyed rows come back in key
    /// order (numeric keys numerically) because JSONSerialization drops the
    /// wire order.
    static func list(_ value: Any) throws -> [[String: Any]] {
        let elements: [Any]
        if let array = value as? [Any] {
            elements = array
        } else if let object = value as? [String: Any] {
            if let data = object["data"] {
                if let array = data as? [Any] {
                    elements = array
                } else if let dictionary = data as? [String: Any] {
                    elements = orderedValues(dictionary)
                } else {
                    throw StalkerError.invalidResponse
                }
            } else if object.values.allSatisfy({ $0 is [String: Any] }) {
                elements = orderedValues(object)
            } else {
                throw StalkerError.invalidResponse
            }
        } else {
            throw StalkerError.invalidResponse
        }
        return try elements.map { element in
            guard let row = element as? [String: Any] else { throw StalkerError.invalidResponse }
            return row
        }
    }

    private static func orderedValues(_ object: [String: Any]) -> [Any] {
        let keys = object.keys.sorted { a, b in
            switch (Int(a), Int(b)) {
            case let (.some(x), .some(y)): return x < y
            case (.some, .none): return true
            case (.none, .some): return false
            default: return a < b
            }
        }
        return keys.compactMap { object[$0] }
    }

    // MARK: - Media commands

    static func stripWrapper(_ command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let separator = trimmed.firstIndex(where: { $0.isWhitespace }) else { return trimmed }
        let prefix = trimmed[..<separator].lowercased()
        return wrappers.contains(prefix)
            ? trimmed[separator...].trimmingCharacters(in: .whitespacesAndNewlines)
            : trimmed
    }

    /// A command that already is a usable http(s) link.
    static func direct(_ command: String) -> String? {
        let raw = stripWrapper(command)
        guard let url = try? httpURL(raw), let host = URLComponents(url: url, resolvingAgainstBaseURL: false)?.host,
              !placeholder(host) else { return nil }
        return raw
    }

    /// create_link's answer made absolute against the portal installation.
    static func resolved(_ command: String, endpoint: String, originalCommand: String) throws -> String {
        let raw = stripWrapper(command)
        if raw.isEmpty || raw.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7f || $0 == "\\" }) {
            throw StalkerError.linkUnavailable
        }
        let lower = raw.lowercased()
        let absolute: String
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            absolute = raw
        } else if raw.hasPrefix("//") {
            absolute = scheme(endpoint) + ":" + raw
        } else if raw.hasPrefix("?") {
            let originalRaw = stripWrapper(originalCommand)
            let originalLower = originalRaw.lowercased()
            if !originalRaw.hasPrefix("/") && !originalLower.hasPrefix("http://") && !originalLower.hasPrefix("https://") {
                throw StalkerError.linkUnavailable
            }
            let original = try resolved(originalRaw, endpoint: endpoint, originalCommand: "")
            absolute = before(before(original, "?"), "#") + raw
        } else if raw.hasPrefix("/") {
            // Media paths are relative to the installation, even with a leading
            // slash; an already-prefixed command is kept as it is.
            let basePath = trimTrailingSlashes(URLComponents(string: installationBase(endpoint))?.percentEncodedPath ?? "")
            let rawPath = before(before(raw, "?"), "#")
            let fullPath = (basePath.isEmpty || rawPath == basePath || rawPath.hasPrefix(basePath + "/")) ? raw : basePath + raw
            absolute = origin(endpoint) + fullPath
        } else if !before(raw, "/").contains(":") {
            absolute = installationBase(endpoint) + raw
        } else {
            throw StalkerError.linkUnavailable
        }
        let parsed = try httpURL(absolute)
        guard let host = URLComponents(url: parsed, resolvingAgainstBaseURL: false)?.host, !placeholder(host) else {
            throw StalkerError.linkUnavailable
        }
        return absolute
    }

    private static func placeholder(_ host: String) -> Bool {
        var h = host.lowercased()
        while h.hasSuffix(".") { h.removeLast() }
        if h.hasPrefix("[") { h.removeFirst() }
        if h.hasSuffix("]") { h.removeLast() }
        return h == "localhost" || h.hasSuffix(".localhost") || h == "::1" || h == "0.0.0.0" ||
            h.hasPrefix("127.") || h == "2130706433" || h == "0x7f000001"
    }

    /// Artwork follows ordinary URL semantics; it is not a media command.
    static func image(_ value: String?, endpoint: String) -> URL? {
        guard let raw = value else { return nil }
        let lower = raw.lowercased()
        let imageURL: String
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            imageURL = raw
        } else if raw.hasPrefix("//") {
            imageURL = scheme(endpoint) + ":" + raw
        } else if raw.hasPrefix("/") {
            imageURL = origin(endpoint) + raw
        } else {
            imageURL = installationBase(endpoint) + raw
        }
        guard let url = try? httpURL(imageURL),
              let host = URLComponents(url: url, resolvingAgainstBaseURL: false)?.host,
              !placeholder(host) else { return nil }
        return url
    }

    // MARK: - Times

    /// Epoch milliseconds from a Unix time (seconds or milliseconds) or a
    /// "yyyy-MM-dd HH:mm[:ss]" portal time, with an explicit offset or in
    /// the provider time zone (StalkerWire.timestamp + the gateway's
    /// parsePortalTime). Nil when the time can't be placed.
    static func timestamp(_ value: String, timezone: String) -> Int64? {
        if let raw = Int64(value) {
            if raw < 0 { return nil }
            if raw >= 100_000_000_000 { return raw }
            return raw <= Int64.max / 1000 ? raw * 1000 : nil
        }
        guard let regex = datePattern,
              let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { return nil }
        func group(_ index: Int) -> String? {
            guard let range = Range(match.range(at: index), in: value) else { return nil }
            return String(value[range])
        }
        guard let y = group(1).flatMap({ Int($0) }), let m = group(2).flatMap({ Int($0) }),
              let d = group(3).flatMap({ Int($0) }), let h = group(4).flatMap({ Int($0) }),
              let minute = group(5).flatMap({ Int($0) }) else { return nil }
        let second = group(6).flatMap { Int($0) } ?? 0
        guard (1900...9999).contains(y), (1...12).contains(m), (0...23).contains(h),
              (0...59).contains(minute), (0...59).contains(second) else { return nil }
        let daysInMonth: Int
        switch m {
        case 2: daysInMonth = (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)) ? 29 : 28
        case 4, 6, 9, 11: daysInMonth = 30
        default: daysInMonth = 31
        }
        guard (1...daysInMonth).contains(d) else { return nil }

        let zone: TimeZone
        if let offset = group(7) {
            if offset == "Z" {
                zone = TimeZone(secondsFromGMT: 0) ?? .gmt
            } else {
                let digits = offset.dropFirst().replacingOccurrences(of: ":", with: "")
                guard let oh = Int(digits.prefix(2)), let om = Int(digits.suffix(2)), oh <= 23, om <= 59 else { return nil }
                let seconds = (oh * 3600 + om * 60) * (offset.hasPrefix("-") ? -1 : 1)
                guard let fixed = TimeZone(secondsFromGMT: seconds) else { return nil }
                zone = fixed
            }
        } else if let named = TimeZone(identifier: timezone) {
            zone = named
        } else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var components = DateComponents()
        components.year = y; components.month = m; components.day = d
        components.hour = h; components.minute = minute; components.second = second
        guard let date = calendar.date(from: components) else { return nil }
        return Int64((date.timeIntervalSince1970 * 1000).rounded())
    }
}

import Foundation
import UIKit

/// A small in-memory log for Developer options > Network logging: one line
/// per addon / TMDB request (host, status, duration; never the path or
/// query, which can hold an addon's configuration token). The iOS analog
/// of the source's "Enable BUFFER Logs" switch (DebugSettingsScreen.kt,
/// debug_buffer_logs_*) and the RECENT LOG part of its debug report.
/// Thread-safe; off by default.
final class DebugLog {
    static let shared = DebugLog()

    static let networkLoggingKey = "debug.network_logging"
    private static let maxLines = 300

    private let lock = NSLock()
    private var lines: [String] = []
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    static var networkLoggingEnabled: Bool {
        UserDefaults.standard.bool(forKey: networkLoggingKey)
    }

    /// Records one request when network logging is on. `status` 0 means
    /// no response (offline, timeout, cancelled).
    func network(_ url: URL, status: Int, started: Date) {
        guard DebugLog.networkLoggingEnabled else { return }
        let milliseconds = Int(Date().timeIntervalSince(started) * 1000)
        let host = url.host ?? "unknown"
        let result = status == 0 ? "no response" : "HTTP \(status)"
        append("GET \(host) \(result) \(milliseconds) ms")
    }

    func append(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        lines.append("\(formatter.string(from: Date())) \(message)")
        if lines.count > DebugLog.maxLines {
            lines.removeFirst(lines.count - DebugLog.maxLines)
        }
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        lines.removeAll()
    }
}

/// core/diagnostics/DebugReport.kt DebugReportBuilder, for iOS: app,
/// device, account state, addons (host only), plugins, Live TV, TMDB and
/// theme state, and the network log; then redacted. The source uploads it
/// to the developer; here it is shown and shared with the share sheet.
enum DebugReportBuilder {
    @MainActor
    static func build(accountState: String) -> (id: String, text: String) {
        let id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).uppercased()
        var lines: [String] = []
        func section(_ name: String) {
            lines.append("")
            lines.append("== \(name) ==")
        }

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss zzz"

        lines.append("Homeyo debug report")
        lines.append("ID: \(id)")
        lines.append("Generated: \(dateFormatter.string(from: Date()))")

        section("APP")
        let info = Bundle.main.infoDictionary
        lines.append("version=\(SettingsView.versionText)")
        lines.append("bundle=\(Bundle.main.bundleIdentifier ?? "unknown")")
        #if DEBUG
        lines.append("debugBuild=true")
        #else
        lines.append("debugBuild=false")
        #endif
        lines.append("displayName=\(info?["CFBundleDisplayName"] as? String ?? "unknown")")
        lines.append("backendConfigured=\(NuvioConfig.isConfigured)")
        lines.append("account=\(accountState)")

        section("DEVICE")
        let device = UIDevice.current
        lines.append("model=\(device.model)")
        lines.append("machine=\(machineIdentifier())")
        lines.append("system=\(device.systemName) \(device.systemVersion)")
        let screen = UIScreen.main
        lines.append("screen=\(Int(screen.nativeBounds.width))x\(Int(screen.nativeBounds.height)) @\(screen.nativeScale)x")
        lines.append("locale=\(Locale.current.identifier)")
        lines.append("timezone=\(TimeZone.current.identifier)")
        lines.append("lowPowerMode=\(ProcessInfo.processInfo.isLowPowerModeEnabled)")

        section("APPEARANCE")
        let theme = ThemeStore.shared
        lines.append("theme=\(theme.theme.rawValue)")
        lines.append("customColor=\(ThemeColorMath.format(theme.customColor))")
        lines.append("amoled=\(theme.amoledMode) pureBlackSurfaces=\(theme.amoledSurfacesMode)")

        section("TMDB")
        let tmdb = TMDBConfig.current()
        lines.append("enabled=\(tmdb.enabled) key=\(tmdb.apiKey.isEmpty ? "none" : "set") language=\(tmdb.language)")

        let addons = AddonStore.shared.addons
        section("ADDONS (\(addons.count))")
        if addons.isEmpty {
            lines.append("(none)")
        } else {
            for addon in addons {
                let host = URL(string: addon.baseURL)?.host ?? "unknown"
                let name = addon.manifest?.name ?? "(manifest not loaded)"
                let version = addon.manifest?.version ?? "?"
                let types = addon.manifest?.types.joined(separator: ",") ?? ""
                lines.append("- \(name) | version=\(version) | \(addon.enabled ? "enabled" : "disabled") | types=\(types) | host=\(host)")
            }
        }

        let plugins = PluginStore.shared
        section("PLUGINS")
        lines.append("enabled=\(plugins.enabled) repositories=\(plugins.repos.count) providers=\(plugins.scrapers.count) on=\(plugins.scrapers.filter { $0.enabled }.count)")

        let live = LiveTVStore.shared
        section("LIVE TV")
        lines.append("sources=\(live.sources.count) channels=\(live.channels.count)")
        for (sourceId, message) in live.errors.sorted(by: { $0.key < $1.key }) {
            lines.append("error \(sourceId.prefix(6)): \(message)")
        }

        section("CACHES")
        for entry in DeveloperCaches.sizes() {
            lines.append("\(entry.name)=\(entry.size)")
        }

        section("NETWORK LOG")
        let log = DebugLog.shared.snapshot()
        if log.isEmpty {
            lines.append(DebugLog.networkLoggingEnabled
                         ? "No requests recorded yet."
                         : "Network logging is off (Developer options).")
        } else {
            lines.append(contentsOf: log)
        }

        return (id, DebugReportRedactor.redact(lines.joined(separator: "\n")))
    }

    /// e.g. "iPad13,4" (the hardware model the source reports as Build.MODEL).
    private static func machineIdentifier() -> String {
        var system = utsname()
        uname(&system)
        let mirror = Mirror(reflecting: system.machine)
        var identifier = ""
        for child in mirror.children {
            guard let value = child.value as? Int8, value != 0 else { break }
            identifier.append(Character(UnicodeScalar(UInt8(bitPattern: value))))
        }
        return identifier.isEmpty ? "unknown" : identifier
    }
}

/// core/diagnostics/DebugReport.kt DebugReportRedactor: removes tokens,
/// keys, passwords, emails, IP addresses and long ids, and cuts every URL
/// down to its host.
enum DebugReportRedactor {
    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [])
    }

    private static let bearer = regex("(?i)\\b(bearer\\s+)[A-Za-z0-9._~+/=-]{8,}")
    private static let keyValue = regex("(?i)\\b(authorization|proxy-authorization|x-api-key|set-cookie|cookie|access[_-]?token|refresh[_-]?token|api[_-]?key|apikey|debrid[_-]?key|torbox[_-]?key|password|passwd|secret|token|auth)(\\s*[=:]\\s*)(\"[^\"]*\"|'[^']*'|[^\\s&,;]+)")
    private static let querySecret = regex("(?i)([?&](?:access[_-]?token|refresh[_-]?token|api[_-]?key|apikey|token|secret|password|auth|code)=)[^&\\s]+")
    private static let email = regex("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}")
    private static let url = regex("(?i)https?://[^\\s\"'<>]+")
    private static let ipv4 = regex("(?<![\\d.])(?:(?:25[0-5]|2[0-4]\\d|1?\\d?\\d)\\.){3}(?:25[0-5]|2[0-4]\\d|1?\\d?\\d)(?![\\d.])")
    private static let uuid = regex("(?i)\\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\b")
    private static let longToken = regex("\\b[A-Za-z0-9_-]{48,}\\b")

    static func redact(_ text: String) -> String {
        var out = text
        out = replace(bearer, in: out, with: "$1[redacted]")
        out = replace(keyValue, in: out, with: "$1$2[redacted]")
        out = replace(querySecret, in: out, with: "$1[redacted]")
        out = redactURLs(out)
        out = replace(email, in: out, with: "[email]")
        out = replace(ipv4, in: out, with: "[ip]")
        out = replace(uuid, in: out, with: "[id]")
        out = replace(longToken, in: out, with: "[redacted]")
        return out
    }

    private static func replace(_ expression: NSRegularExpression?, in text: String, with template: String) -> String {
        guard let expression else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    /// Keeps scheme and host: "https://host/[redacted]".
    private static func redactURLs(_ text: String) -> String {
        guard let expression = url else { return text }
        let source = text as NSString
        let matches = expression.matches(in: text, options: [], range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return text }
        let result = NSMutableString(string: text)
        for match in matches.reversed() {
            let value = source.substring(with: match.range)
            guard let schemeRange = value.range(of: "://") else { continue }
            let afterScheme = value[schemeRange.upperBound...]
            let hostEnd = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? afterScheme.endIndex
            var host = String(afterScheme[afterScheme.startIndex..<hostEnd])
            if let at = host.lastIndex(of: "@") {
                host = String(host[host.index(after: at)...])
            }
            let replacement = String(value[value.startIndex..<schemeRange.upperBound]) + host + "/[redacted]"
            result.replaceCharacters(in: match.range, with: replacement)
        }
        return result as String
    }
}

/// The caches Developer options can clear, with their on-disk sizes.
enum DeveloperCaches {
    struct SizeEntry {
        let name: String
        let size: String
    }

    static var cachesDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }

    static var pluginCodeDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("plugin_code")
    }

    /// Live TV channel lists (LiveTVStore "livetv-<source>.json") and the
    /// guide (EPGStore "epg-v1.json").
    static func liveTVFiles() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: cachesDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { file in
            let name = file.lastPathComponent
            return (name.hasPrefix("livetv-") && name.hasSuffix(".json")) || name == "epg-v1.json"
        }
    }

    static func clearLiveTV() {
        for file in liveTVFiles() {
            try? FileManager.default.removeItem(at: file)
        }
    }

    static func clearImages() {
        URLCache.shared.removeAllCachedResponses()
    }

    static func sizes() -> [SizeEntry] {
        let tmdb = cachesDirectory.appendingPathComponent("tmdb", isDirectory: true)
        let liveBytes = liveTVFiles().reduce(Int64(0)) { total, file in total + fileSize(file) }
        return [
            SizeEntry(name: "tmdb", size: format(directorySize(tmdb))),
            SizeEntry(name: "liveTV", size: format(liveBytes)),
            SizeEntry(name: "urlCache", size: format(Int64(URLCache.shared.currentDiskUsage))),
            SizeEntry(name: "pluginCode", size: format(directorySize(pluginCodeDirectory))),
        ]
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func fileSize(_ url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    static func directorySize(_ url: URL) -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        return files.reduce(Int64(0)) { total, file in total + fileSize(file) }
    }
}

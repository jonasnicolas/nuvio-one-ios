import Foundation
import JavaScriptCore

/// Runs the upstream nsig solver assets (polyfill, meriyah, astring,
/// yt.solver.core) in JavaScriptCore, the same division of labor as the
/// source's V8ChallengeProvider: native fetches and caches the player JS,
/// the bundled solver core turns challenges into solutions.
///
/// P1 status: harness, asset loading, player-JS discovery and caching are
/// in place. The solver-core call contract is probed at runtime and any
/// failure returns nil, so playback falls back to the untouched stream
/// URL (usually playable, sometimes throttled). Verifying the exact core
/// entry points against a live player JS is on-device P1 work.
final class NSigSolver {
    private var context: JSContext?
    private var loadError: String?
    private var cachedPlayerJS: String?
    private var cachedPlayerVersion: String?

    init() {
        loadSolverAssets()
    }

    // MARK: - Asset loading

    private func loadSolverAssets() {
        let ctx = JSContext()
        ctx?.exceptionHandler = { [weak self] _, exception in
            self?.loadError = exception?.toString()
        }
        for name in ["polyfill", "meriyah-6.1.4.min", "astring-1.9.0.min", "yt.solver.core"] {
            guard let source = Self.scriptSource(named: name) else {
                loadError = "Missing solver asset: \(name).js"
                continue
            }
            ctx?.evaluateScript(source)
        }
        context = ctx
    }

    /// Loads a bundled script by base name. Large scripts ship split into
    /// `<name>.js.part1`, `.part2`, ... (the GitHub contents API cannot
    /// take a 141 KB file in one call); parts are joined before evaluation,
    /// so the split point does not need to respect token boundaries.
    private static func scriptSource(named name: String) -> String? {
        if let url = Bundle.main.url(forResource: name, withExtension: "js"),
           let source = try? String(contentsOf: url, encoding: .utf8) {
            return source
        }
        var combined = ""
        var index = 1
        while let url = Bundle.main.url(forResource: "\(name).js", withExtension: "part\(index)"),
              let part = try? String(contentsOf: url, encoding: .utf8) {
            combined += part
            index += 1
        }
        return combined.isEmpty ? nil : combined
    }

    /// Names of solver entry points the loaded core actually exposes.
    var availableEntryPoints: [String] {
        guard let context else { return [] }
        return ["createSolver", "getSolutions", "main", "solve"].filter {
            context.objectForKeyedSubscript($0)?.isUndefined == false
        }
    }

    // MARK: - Player JS

    /// Downloads and caches www.youtube.com's current player JS, located
    /// through the iframe API the way the source's InfoExtractor does.
    func playerJS() async -> String? {
        if let cachedPlayerJS { return cachedPlayerJS }
        guard let apiURL = URL(string: "https://www.youtube.com/iframe_api"),
              let (apiData, _) = try? await URLSession.shared.data(from: apiURL),
              let api = String(data: apiData, encoding: .utf8),
              let version = Self.playerVersion(in: api) else {
            return nil
        }
        let jsURL = "https://www.youtube.com/s/player/\(version)/player_ias.vflset/en_US/base.js"
        guard let url = URL(string: jsURL),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let js = String(data: data, encoding: .utf8) else {
            return nil
        }
        cachedPlayerVersion = version
        cachedPlayerJS = js
        return js
    }

    static func playerVersion(in iframeAPI: String) -> String? {
        // iframe_api contains: "https://www.youtube.com/s/player/<version>/..."
        guard let range = iframeAPI.range(of: "/s/player/") else { return nil }
        let rest = iframeAPI[range.upperBound...]
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        return String(rest[..<slash])
    }

    // MARK: - Solving

    /// Best-effort: rewrite the `n` parameter of a stream URL using the
    /// solver core. Returns nil when the URL has no `n` parameter, the
    /// player JS cannot be fetched, or the core exposes no usable entry
    /// point yet. Callers treat nil as "use the original URL".
    func solveNParam(in urlString: String) async -> String? {
        guard var components = URLComponents(string: urlString),
              let items = components.queryItems,
              let nItem = items.first(where: { $0.name == "n" }),
              let challenge = nItem.value, !challenge.isEmpty else {
            return nil
        }
        guard let context, await playerJS() != nil else { return nil }
        // The EJS-style core: if a getSolutions(challenge) style entry point
        // exists, use it. Anything else is left for the on-device pass.
        if let fn = context.objectForKeyedSubscript("getSolutions"), !fn.isUndefined {
            if let result = fn.call(withArguments: [challenge]), result.isString,
               let solved = result.toString(), !solved.isEmpty, solved != challenge {
                var newItems = items
                if let idx = newItems.firstIndex(where: { $0.name == "n" }) {
                    newItems[idx] = URLQueryItem(name: "n", value: solved)
                }
                components.queryItems = newItems
                return components.string
            }
        }
        return nil
    }
}

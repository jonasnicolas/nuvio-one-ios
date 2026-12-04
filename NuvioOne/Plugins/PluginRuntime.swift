import Foundation
import JavaScriptCore

/// Runs one Nuvio JS scraper (the source's core/plugin/PluginRuntime.kt) in
/// a fresh JavaScriptCore context: native bridges, then the runtime prelude
/// (Resources/Plugins/plugin-runtime.js), then CryptoJS 4.2.0, then the
/// scraper wrapped as `var module = {exports:{}}; var exports = …;
/// (function(){ <code> })();`, then `await getStreams(tmdbId, mediaType,
/// season, episode)` -> JSON. Anything missing or thrown gives [].
/// Limits as in the source: 60 s per run, 1 MB response bodies
/// (`truncated` set), 8 KB header values, 30 s HTTP timeouts.
final class PluginRuntime: NSObject, URLSessionTaskDelegate {
    static let shared = PluginRuntime()

    static let timeout: TimeInterval = 60
    private static let maxBody = 1_000_000
    private static let maxHeaderValue = 8 * 1024
    private static let defaultAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    private static let prelude: String = {
        guard let url = Bundle.main.url(forResource: "plugin-runtime", withExtension: "js")
                ?? Bundle.main.url(forResource: "plugin-runtime", withExtension: "js", subdirectory: "Plugins"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }()

    private static let cryptoJS: String = {
        guard let url = Bundle.main.url(forResource: "crypto-js", withExtension: "js")
                ?? Bundle.main.url(forResource: "crypto-js", withExtension: "js", subdirectory: "Plugins"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }()

    /// redirect: 'manual' -> don't follow.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(task.taskDescription == "nofollow" ? nil : request)
    }

    func run(code: String, scraperId: String, tmdbId: String, mediaType: String,
             season: Int?, episode: Int?, tmdbKey: String?) async -> [[String: Any]] {
        let run = ScraperRun(runtime: self, scraperId: scraperId)
        // Arguments as JSON text (an Optional inside Any isn't serialisable).
        let args = [Self.jsonString(tmdbId), Self.jsonString(mediaType),
                    season.map(String.init) ?? "null", episode.map(String.init) ?? "null"]
        return await withCheckedContinuation { continuation in
            run.start(code: code, args: args, tmdbKey: tmdbKey, continuation: continuation)
        }
    }

    static func jsonString(_ value: String) -> String {
        (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }

    // MARK: - fetch bridge

    fileprivate func fetch(url: String, method: String, headersJSON: String, text: String?, base64: String?,
                           follow: Bool, completion: @escaping (String) -> Void) {
        guard let target = URL(string: url) ?? URL(string: url.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "") else {
            completion(#"{"ok":false,"status":0}"#)
            return
        }
        var request = URLRequest(url: target)
        request.httpMethod = method
        let headers = ((try? JSONSerialization.jsonObject(with: Data(headersJSON.utf8))) as? [String: String]) ?? [:]
        var hasAgent = false, hasType = false
        for (key, value) in headers {
            let lower = key.lowercased()
            if lower == "accept-encoding" { continue }   // decoded natively
            if lower == "user-agent" { hasAgent = true }
            if lower == "content-type" { hasType = true }
            request.setValue(value, forHTTPHeaderField: key)
        }
        if !hasAgent { request.setValue(Self.defaultAgent, forHTTPHeaderField: "User-Agent") }
        if let text { request.httpBody = Data(text.utf8) }
        if let base64, let data = Data(base64Encoded: base64) { request.httpBody = data }
        // Default content types, without "; charset" (it breaks HMAC-signed sites).
        if request.httpBody != nil && !hasType {
            request.setValue(method == "POST" ? "application/x-www-form-urlencoded" : "application/json",
                             forHTTPHeaderField: "Content-Type")
        }
        let task = session.dataTask(with: request) { data, response, error in
            guard error == nil, let http = response as? HTTPURLResponse else {
                completion(#"{"ok":false,"status":0}"#)
                return
            }
            var body = data ?? Data()
            let truncated = body.count > Self.maxBody
            if truncated { body = body.prefix(Self.maxBody) }
            var headerMap: [String: String] = [:]
            for (key, value) in http.allHeaderFields {
                let name = String(describing: key).lowercased()
                var text = String(describing: value)
                if text.count > Self.maxHeaderValue { text = String(text.prefix(Self.maxHeaderValue)) }
                headerMap[name] = headerMap[name].map { "\($0),\(text)" } ?? text
            }
            let decoded = String(data: body, encoding: .utf8) ?? String(data: body, encoding: .isoLatin1) ?? ""
            let object: [String: Any] = [
                "ok": (200..<300).contains(http.statusCode),
                "status": http.statusCode,
                "statusText": HTTPURLResponse.localizedString(forStatusCode: http.statusCode),
                "url": http.url?.absoluteString ?? url,
                "redirected": (http.url?.absoluteString ?? url) != url,
                "headers": headerMap,
                "text": decoded,
                "base64": body.base64EncodedString(),
                "truncated": truncated,
            ]
            let json = (try? JSONSerialization.data(withJSONObject: object)).flatMap { String(data: $0, encoding: .utf8) }
            completion(json ?? #"{"ok":false,"status":0}"#)
        }
        if !follow { task.taskDescription = "nofollow" }
        task.resume()
    }

    fileprivate static func setupContext(_ context: JSContext) -> Bool {
        guard !prelude.isEmpty else { return false }
        context.evaluateScript(prelude)
        if !cryptoJS.isEmpty { context.evaluateScript(cryptoJS) }
        return true
    }
}

/// One scraper execution; every JavaScriptCore call happens on `queue`.
private final class ScraperRun {
    let queue: DispatchQueue
    let scraperId: String
    weak var runtime: PluginRuntime?
    var context: JSContext?
    var continuation: CheckedContinuation<[[String: Any]], Never>?
    var finished = false

    init(runtime: PluginRuntime, scraperId: String) {
        self.runtime = runtime
        self.scraperId = scraperId
        queue = DispatchQueue(label: "plugin.\(scraperId)", qos: .utility)
    }

    func start(code: String, args: [String], tmdbKey: String?,
               continuation: CheckedContinuation<[[String: Any]], Never>) {
        queue.async { [self] in
            self.continuation = continuation
            guard let context = JSContext(virtualMachine: JSVirtualMachine()) else { finish([]); return }
            self.context = context
            let id = scraperId
            context.exceptionHandler = { _, exception in
                print("[plugin \(id)] exception: \(exception?.toString() ?? "?")")
            }
            install(context)
            guard PluginRuntime.setupContext(context) else { finish([]); return }

            context.evaluateScript("var SCRAPER_ID = \(PluginRuntime.jsonString(scraperId)); var SCRAPER_SETTINGS = {};")
            if let tmdbKey, !tmdbKey.isEmpty {
                context.evaluateScript("var TMDB_API_KEY = \(PluginRuntime.jsonString(tmdbKey));")
            }
            context.evaluateScript("var module = { exports: {} }; var exports = module.exports; (function(){\n\(code)\n})();")
            let call = """
            (function () {
              var fn = (module.exports && module.exports.getStreams) || globalThis.getStreams;
              if (typeof fn !== 'function') { __done('[]'); return; }
              Promise.resolve().then(function () { return fn(\(args.joined(separator: ", "))); }).then(function (r) {
                try { __done(JSON.stringify(r || [])); } catch (e) { __done('[]'); }
              }, function (e) { console.error(String((e && e.stack) || e)); __done('[]'); });
            })();
            """
            context.evaluateScript(call)
            // Holds the run (strongly) until the timeout, so it can't be
            // released while the script is still working.
            queue.asyncAfter(deadline: .now() + PluginRuntime.timeout) { self.finish([]) }
        }
    }

    private func install(_ context: JSContext) {
        let id = scraperId
        let log: @convention(block) (String, String) -> Void = { level, message in
            print("[plugin \(id)] \(level): \(message.prefix(400))")
        }
        context.setObject(log, forKeyedSubscript: "__native_log" as NSString)

        let url: @convention(block) (String, JSValue) -> JSValue = { string, base in
            let current = JSContext.current()
            let baseURL = base.isString ? URL(string: base.toString()) : nil
            guard let resolved = (baseURL != nil ? URL(string: string, relativeTo: baseURL) : URL(string: string))?.absoluteURL,
                  let components = URLComponents(url: resolved, resolvingAgainstBaseURL: true),
                  let scheme = components.scheme, components.host != nil else {
                return JSValue(nullIn: current)
            }
            let object: [String: Any] = [
                "protocol": scheme + ":", "hostname": components.host ?? "",
                "port": components.port.map(String.init) ?? "", "pathname": components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath,
                "search": components.percentEncodedQuery.map { "?" + $0 } ?? "",
                "hash": components.fragment.map { "#" + $0 } ?? "",
                "username": components.user ?? "", "password": components.password ?? "",
            ]
            let text = (try? JSONSerialization.data(withJSONObject: object)).flatMap { String(data: $0, encoding: .utf8) }
            return JSValue(object: text, in: current)
        }
        context.setObject(url, forKeyedSubscript: "__native_url" as NSString)

        let timeout: @convention(block) (Double, JSValue) -> Void = { [weak self] ms, callback in
            guard let self else { return }
            self.queue.asyncAfter(deadline: .now() + ms / 1000) { [weak self] in
                guard let self, !self.finished else { return }
                callback.call(withArguments: [])
            }
        }
        context.setObject(timeout, forKeyedSubscript: "__native_timeout" as NSString)

        let fetch: @convention(block) (String, String, String, JSValue, JSValue, Bool, JSValue) -> Void = {
            [weak self] url, method, headers, text, base64, follow, callback in
            guard let self, let runtime = self.runtime else { return }
            runtime.fetch(url: url, method: method, headersJSON: headers,
                          text: text.isString ? text.toString() : nil,
                          base64: base64.isString ? base64.toString() : nil,
                          follow: follow) { [weak self] json in
                guard let self else { return }
                self.queue.async {
                    guard !self.finished else { return }
                    callback.call(withArguments: [json])
                }
            }
        }
        context.setObject(fetch, forKeyedSubscript: "__native_fetch" as NSString)

        let done: @convention(block) (String) -> Void = { [weak self] json in
            let parsed = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] ?? []
            self?.finish(parsed)
        }
        context.setObject(done, forKeyedSubscript: "__done" as NSString)
    }

    /// Called on `queue`.
    func finish(_ result: [[String: Any]]) {
        guard !finished else { return }
        finished = true
        continuation?.resume(returning: result)
        continuation = nil
        // Release the context after the current JS call unwinds.
        queue.async { [self] in self.context = nil }
    }
}

import Foundation
import WebKit

/// Generates a PO token with a hidden WKWebView running the upstream
/// potokennp2 page, mirroring the source's PoTokenWebView generators:
/// the page runs YouTube's BotGuard script and posts the token back
/// through a script message handler.
///
/// P1 status: harness in place (page load, visitor-data injection,
/// message bridge, timeout). Whether the bundled page's exact bridge
/// contract matches this wiring can only be proven on a device against
/// the live player endpoint; every failure path returns nil and the
/// caller proceeds without a token, like the source's cloud fallback
/// being unavailable.
@MainActor
final class POTokenProvider: NSObject, WKScriptMessageHandler {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<String?, Never>?
    private var resumed = false

    func generate(visitorData: String) async -> String? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            self.resumed = false
            startWebView(visitorData: visitorData)
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                self?.finish(nil)
            }
        }
    }

    private func startWebView(visitorData: String) {
        let config = WKWebViewConfiguration()
        let controller = WKUserContentController()
        controller.add(self, name: "poToken")
        let escaped = visitorData.replacingOccurrences(of: "'", with: "\\'")
        let script = WKUserScript(
            source: "window.__nuvioVisitorData = '\(escaped)';",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        controller.addUserScript(script)
        config.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: config)
        self.webView = webView
        guard let url = Bundle.main.url(forResource: "po_token", withExtension: "html") else {
            finish(nil)
            return
        }
        webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    private func finish(_ token: String?) {
        guard !resumed else { return }
        resumed = true
        continuation?.resume(returning: token)
        continuation = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "poToken")
        webView = nil
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "poToken" else { return }
        if let token = message.body as? String, !token.isEmpty {
            finish(token)
        } else if let dict = message.body as? [String: Any],
                  let token = dict["poToken"] as? String, !token.isEmpty {
            finish(token)
        }
    }
}

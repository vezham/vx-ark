#if os(macOS)
import WebKit

/// Receives the isolated dark-page script's main-frame state and frame registrations.
final class DarkPageHandler: NSObject, WKScriptMessageHandler {
    private let receive: @MainActor (WKWebView, WKFrameInfo, [String: Any]) -> Void
    init(_ receive: @escaping @MainActor (WKWebView, WKFrameInfo, [String: Any]) -> Void) {
        self.receive = receive
    }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let view = message.webView, let body = message.body as? [String: Any] else { return }
        MainActor.assumeIsolated { receive(view, message.frameInfo, body) }
    }
}
#endif

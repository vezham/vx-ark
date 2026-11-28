#if os(macOS)
import WebKit

/// Checks the calling frame against live extension state; never trusts a URL supplied by a page.
@MainActor
final class ExternalMessageAuthorization: NSObject, WKScriptMessageHandlerWithReply {
    private let authorize: (WKWebView, WKFrameInfo, String) -> Bool

    init(authorize: @escaping (WKWebView, WKFrameInfo, String) -> Bool) {
        self.authorize = authorize
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        guard let webView = message.webView,
              let body = message.body as? [String: Any],
              let id = body["id"] as? String, !id.isEmpty, id.count <= 256 else {
            return replyHandler(false, nil)
        }
        replyHandler(authorize(webView, message.frameInfo, id), nil)
    }
}
#endif

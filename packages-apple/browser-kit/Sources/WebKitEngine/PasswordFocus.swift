#if os(macOS)
import WebKit

/// Reports focus only; no field values or credentials leave the page.
enum PasswordFocus {
    @MainActor static let world = WKContentWorld.world(name: "ark.password-focus")
    static let name = "arkPasswordFocus"
    @MainActor static let script = WKUserScript(source: #"""
    (() => {
      if (window.__arkPasswordFocus) return;
      window.__arkPasswordFocus = true;
      document.addEventListener('focusin', event => {
        const field = event.target;
        if (!event.isTrusted || !(field instanceof HTMLInputElement) || field.type !== 'password' || field.disabled || field.readOnly) return;
        if (!field.getClientRects().length || (field.checkVisibility && !field.checkVisibility({opacityProperty:true, visibilityProperty:true}))) return;
        const r = field.getBoundingClientRect();
        if (r.width <= 0 || r.height <= 0) return;
        let x = r.x, y = r.y;
        try {
          for (let frame = window; frame !== frame.top; frame = frame.parent) {
            if (!frame.frameElement || frame.location.origin !== frame.parent.location.origin) return;
            const parent = frame.frameElement.getBoundingClientRect();
            x += parent.left + frame.frameElement.clientLeft;
            y += parent.top + frame.frameElement.clientTop;
          }
        } catch (_) { return; }
        window.webkit.messageHandlers.arkPasswordFocus.postMessage({x:x, y:y, width:r.width, height:r.height});
      }, true);
    })();
    """#, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)

    final class Handler: NSObject, WKScriptMessageHandler {
        private let receive: @MainActor (WKWebView, WKFrameInfo, CGRect) -> Void
        init(_ receive: @escaping @MainActor (WKWebView, WKFrameInfo, CGRect) -> Void) { self.receive = receive }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let view = message.webView, let body = message.body as? [String: Double],
                  let x = body["x"], let y = body["y"], let width = body["width"], let height = body["height"],
                  [x, y, width, height].allSatisfy(\.isFinite), width > 0, height > 0 else { return }
            MainActor.assumeIsolated { receive(view, message.frameInfo, CGRect(x: x, y: y, width: width, height: height)) }
        }
    }
}
#endif

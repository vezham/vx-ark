#if os(macOS)
import WebKit

/// Reports the geometry of labelled contact fields, never their contents.
enum ContactFocus {
    @MainActor static let world = WKContentWorld.world(name: "ark.contact-focus")
    static let name = "arkContactFocus"
    @MainActor static let script = WKUserScript(source: #"""
    (() => {
      if (window.__arkContactFocus) return;
      window.__arkContactFocus = true;
      document.addEventListener('focusin', event => {
        const field = event.target;
        if (!event.isTrusted || !(field instanceof HTMLInputElement || field instanceof HTMLTextAreaElement || field instanceof HTMLSelectElement) || field.disabled || field.readOnly) return;
        const tokens = (field.autocomplete || '').toLowerCase().split(/\s+/);
        if (tokens.some(t => /^(username|current-password|new-password|one-time-code|webauthn|cc-.*)$/.test(t))) return;
        if (!tokens.some(t => /^(name|given-name|additional-name|family-name|organization|email|tel|tel-national|street-address|address-line[12]|address-level[12]|postal-code|country|country-name)$/.test(t))) return;
        if (field.form?.querySelector('input[type="password"]')) return;
        if (!field.getClientRects().length || (field.checkVisibility && !field.checkVisibility({opacityProperty:true, visibilityProperty:true}))) return;
        const r = field.getBoundingClientRect();
        if (r.width > 0 && r.height > 0) window.webkit.messageHandlers.arkContactFocus.postMessage({x:r.x, y:r.y, width:r.width, height:r.height});
      }, true);
    })();
    """#, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world)

    final class Handler: NSObject, WKScriptMessageHandler {
        private let receive: @MainActor (WKWebView, CGRect) -> Void
        init(_ receive: @escaping @MainActor (WKWebView, CGRect) -> Void) { self.receive = receive }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let view = message.webView, let body = message.body as? [String: Any],
                  let x = body["x"] as? Double, let y = body["y"] as? Double,
                  let width = body["width"] as? Double, let height = body["height"] as? Double,
                  [x, y, width, height].allSatisfy(\.isFinite), width > 0, height > 0 else { return }
            MainActor.assumeIsolated { receive(view, CGRect(x: x, y: y, width: width, height: height)) }
        }
    }
}
#endif

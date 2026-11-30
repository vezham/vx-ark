#if os(macOS)
import WebKit

/// Reports only an explicitly submitted, user-edited password in the main frame.
enum PasswordCapture {
    @MainActor static let world = WKContentWorld.world(name: "ark.password-capture")
    static let name = "arkPasswordCapture"
    static let preference = "ark.passwords.offerSave"
    @MainActor static func script(enabled: Bool) -> WKUserScript {
        let source = "window.__arkSavePasswords = \(enabled ? "true" : "false");\n" + #"""
        (() => {
          if (window.__arkCaptureInstalled) return;
          window.__arkCaptureInstalled = true;
          const touched = new WeakSet();
          let sentAt = 0, settle = null, expiry = null;
          const observer = new MutationObserver(() => {
            if (!window.__arkSavePasswords || !sentAt || Date.now() - sentAt > 45000) { observer.disconnect(); return; }
            clearTimeout(settle);
            settle = setTimeout(() => {
              if (!window.__arkSavePasswords || !sentAt || Date.now() - sentAt > 45000) { observer.disconnect(); return; }
              const visible = Array.from(document.querySelectorAll('input[type="password"]')).some(e =>
                !e.disabled && e.getClientRects().length && (!e.checkVisibility || e.checkVisibility({opacityProperty:true, visibilityProperty:true})));
              if (!visible) { sentAt = 0; observer.disconnect(); window.webkit.messageHandlers.arkPasswordCapture.postMessage({kind:'settled'}); }
            }, 1500);
          });
          document.addEventListener('input', event => {
            if (event.isTrusted && event.target instanceof HTMLInputElement && event.target.type === 'password') touched.add(event.target);
          }, true);
          document.addEventListener('submit', event => {
            if (!window.__arkSavePasswords || !event.isTrusted || !(event.target instanceof HTMLFormElement)) return;
            const form = event.target;
            const passwords = Array.from(form.querySelectorAll('input[type="password"]')).filter(e =>
              !e.disabled && !e.readOnly && e.value && touched.has(e));
            if (passwords.length !== 1) return;
            const names = Array.from(form.querySelectorAll('input')).filter(e =>
              !e.disabled && e.value && e.getClientRects().length && (e.autocomplete === 'username' || ['text', 'email'].includes(e.type)));
            const user = names.length === 1 ? names[0].value : '';
            if (user.length > 1024 || passwords[0].value.length > 4096) return;
            sentAt = Date.now();
            window.webkit.messageHandlers.arkPasswordCapture.postMessage({kind:'submit', user:user, password:passwords[0].value});
            observer.observe(document, {childList:true, subtree:true, attributes:true, attributeFilter:['style','class','hidden']});
            clearTimeout(expiry);
            expiry = setTimeout(() => { sentAt = 0; observer.disconnect(); }, 45000);
          }, true);
        })();
        """#
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world)
    }
    final class Handler: NSObject, WKScriptMessageHandler {
        private let receive: @MainActor (WKWebView, WKFrameInfo, [String: Any]) -> Void
        init(_ receive: @escaping @MainActor (WKWebView, WKFrameInfo, [String: Any]) -> Void) { self.receive = receive }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let view = message.webView,
                  view.configuration.websiteDataStore.isPersistent, let body = message.body as? [String: Any] else { return }
            MainActor.assumeIsolated { receive(view, message.frameInfo, body) }
        }
    }
}
#endif

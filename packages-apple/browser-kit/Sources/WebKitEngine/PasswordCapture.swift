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
          const touched = new WeakSet(), touchedNames = new WeakSet();
          let sentAt = 0, offeredAt = 0, settle = null, expiry = null;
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
            if (!event.isTrusted || !(event.target instanceof HTMLInputElement)) return;
            if (event.target.type === 'password') touched.add(event.target);
            const tokens = event.target.autocomplete.toLowerCase().split(/\s+/);
            if (!tokens.includes('one-time-code') && (tokens.includes('username') || event.target.type === 'email')) touchedNames.add(event.target);
          }, true);
          function offer(scope, native = false) {
            if (!window.__arkSavePasswords || !scope || Date.now() - offeredAt < 250) return;
            const passwords = Array.from(scope.querySelectorAll('input[type="password"]')).filter(e =>
              !e.disabled && !e.readOnly && e.value && touched.has(e));
            if (!passwords.length) {
              const names = Array.from(scope.querySelectorAll('input')).filter(e =>
                !e.disabled && e.value && e.value.length <= 1024 && e.getClientRects().length &&
                (touchedNames.has(e) || (window.__arkFilledName && window.__arkFilledName.value === e.value && Date.now() - window.__arkFilledName.at < 300000)));
              if (names.length === 1) {
                offeredAt = Date.now();
                const result = {kind:'name', user:names[0].value};
                if (native) return result;
                window.webkit.messageHandlers.arkPasswordCapture.postMessage(result);
              }
              return;
            }
            if (passwords.length !== 1) return;
            const names = Array.from(scope.querySelectorAll('input')).filter(e =>
              !e.disabled && e.value && e.getClientRects().length && !e.autocomplete.toLowerCase().split(/\s+/).includes('one-time-code') && (e.autocomplete.toLowerCase().split(/\s+/).includes('username') || ['text', 'email'].includes(e.type)));
            const user = names.length === 1 ? names[0].value : '';
            if (user.length > 1024 || passwords[0].value.length > 4096) return;
            sentAt = Date.now();
            offeredAt = sentAt;
            const result = {kind:'submit', user:user, password:passwords[0].value};
            if (native) return result;
            window.webkit.messageHandlers.arkPasswordCapture.postMessage(result);
            observer.observe(document, {childList:true, subtree:true, attributes:true, attributeFilter:['style','class','hidden']});
            clearTimeout(expiry);
            expiry = setTimeout(() => { sentAt = 0; observer.disconnect(); }, 45000);
          }
          window.__arkFormSubmitted = () => Date.now() - offeredAt > 2000 ? offer(document, true) : null;
          document.addEventListener('submit', event => {
            if (event.isTrusted && event.target instanceof HTMLFormElement) offer(event.target);
          }, true);
          document.addEventListener('keydown', event => {
            const field = event.target;
            if (!event.isTrusted || event.key !== 'Enter' || !(field instanceof HTMLInputElement)) return;
            if (field.type === 'password' || field.autocomplete.toLowerCase().split(/\s+/).includes('username') || ['text', 'email'].includes(field.type)) offer(field.form || document);
          }, true);
          document.addEventListener('click', event => {
            if (!event.isTrusted || !(event.target instanceof Element)) return;
            const button = event.target.closest('button, input[type="submit"], [role="button"]');
            if (!button) return;
            const label = (button.innerText || button.value || button.getAttribute('aria-label') || '').trim();
            const submits = (button instanceof HTMLButtonElement && button.type === 'submit') ||
              (button instanceof HTMLInputElement && button.type === 'submit');
            if (submits || /\b(sign\s*in|log\s*in|login|continue|submit)\b/i.test(label)) offer(button.form || button.closest('form') || document);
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

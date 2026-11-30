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
        if (!event.isTrusted || !(field instanceof HTMLInputElement) || field.disabled || field.readOnly) return;
        const tokens = field.autocomplete.toLowerCase().split(/\s+/);
        if (tokens.includes('one-time-code')) return;
        function isNewPassword(pass) {
          if (!pass.autocomplete.toLowerCase().split(/\s+/).includes('new-password')) return false;
          const scope = pass.form || pass.getRootNode();
          const visible = el => !!el.getClientRects().length && (!el.checkVisibility || el.checkVisibility({opacityProperty:true, visibilityProperty:true}));
          const passwords = Array.from(scope.querySelectorAll('input[type="password"]')).filter(el => !el.disabled && visible(el));
          const blanket = passwords.length === 1 && passwords[0] === pass && Array.from(scope.querySelectorAll('input')).some(el => {
            if (el === pass || !(el.compareDocumentPosition(pass) & Node.DOCUMENT_POSITION_FOLLOWING)) return false;
            const words = `${el.name} ${el.id} ${el.placeholder}`.toLowerCase();
            return ['text', 'email', 'tel'].includes(el.type) && !el.disabled && !el.readOnly && visible(el) &&
              el.autocomplete.toLowerCase().split(/\s+/).includes('new-password') && !/pass|pwd|mot de passe|contrase|kennwort|wachtwoord|senha|parol/.test(words);
          });
          return !blanket;
        }
        const password = field.type === 'password' ? field : field.form?.querySelector('input[type="password"]');
        if (password && isNewPassword(password)) return;
        function firstStepEmail(el) {
          if (el.type !== 'email') return false;
          const scope = el.form || document;
          const context = [scope.id || '', scope.getAttribute?.('name') || '', scope.getAttribute?.('action') || '', location.pathname].join(' ').toLowerCase();
          if (/newsletter|subscri|checkout|shipping|billing|payment|contact|feedback|search/.test(context)) return false;
          const others = Array.from(scope.querySelectorAll('input')).filter(e => e !== el && ['text', 'email', 'tel', 'password'].includes(e.type) && !e.disabled && e.getClientRects().length);
          if (others.length) return false;
          const signIn = /log-?in|sign-?in|auth|account|session|sso/;
          if (signIn.test(context) || /^(login|signin|auth|accounts?|sso|id|identity)\./.test(location.hostname)) return true;
          return Array.from(scope.querySelectorAll('button, input[type="submit"], [role="button"]')).some(e => /^(next|continue|sign\s*in|log\s*in)\b/i.test((e.innerText || e.value || e.getAttribute('aria-label') || '').trim()));
        }
        const username = tokens.includes('username') ||
          (field.type === 'email' && !!field.form?.querySelector('input[type="password"]')) || firstStepEmail(field);
        if (field.type !== 'password' && !username) return;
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
        window.webkit.messageHandlers.arkPasswordFocus.postMessage({x:x, y:y, width:r.width, height:r.height, username:field.type !== 'password'});
      }, true);
    })();
    """#, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)

    final class Handler: NSObject, WKScriptMessageHandler {
        private let receive: @MainActor (WKWebView, WKFrameInfo, CGRect, Bool) -> Void
        init(_ receive: @escaping @MainActor (WKWebView, WKFrameInfo, CGRect, Bool) -> Void) { self.receive = receive }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let view = message.webView, let body = message.body as? [String: Any],
                  let x = body["x"] as? Double, let y = body["y"] as? Double,
                  let width = body["width"] as? Double, let height = body["height"] as? Double,
                  let username = body["username"] as? Bool,
                  [x, y, width, height].allSatisfy(\.isFinite), width > 0, height > 0 else { return }
            MainActor.assumeIsolated { receive(view, message.frameInfo, CGRect(x: x, y: y, width: width, height: height), username) }
        }
    }
}
#endif

#if os(macOS)
import WebKit

/// Reports the geometry of labelled contact fields, never their contents.
enum ContactFocus {
    @MainActor static let world = WKContentWorld.world(name: "ark.contact-focus")
    @MainActor static let selectionWorld = WKContentWorld.world(name: "ark.contact-fill")
    static let name = "arkContactFocus"
    @MainActor static let trackSelections = WKUserScript(source: #"""
    (() => {
      if (window.__arkTouchedSelects) return;
      const touched = new WeakSet();
      window.__arkTouchedSelects = touched;
      for (const type of ['input', 'change']) document.addEventListener(type, event => {
        if (event.isTrusted && event.target instanceof HTMLSelectElement) touched.add(event.target);
      }, true);
    })();
    """#, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: selectionWorld)
    @MainActor static let script = WKUserScript(source: #"""
    (() => {
      if (window.__arkContactFocus) return;
      window.__arkContactFocus = true;
      document.addEventListener('focusin', event => {
        const field = event.target;
        if (!event.isTrusted || !(field instanceof HTMLInputElement || field instanceof HTMLTextAreaElement || field instanceof HTMLSelectElement) || field.disabled || field.readOnly) return;
        const contact = /^(name|given-name|additional-name|family-name|organization|email|tel|tel-national|street-address|address-line[12]|address-level[12]|postal-code|country|country-name)$/;
        const guesses = [
          ['email', /e-?mail|courriel|correo/], ['tel', /phone|mobile|(^|[^a-z])cell|portable|handy|telefon|téléfono|(^|[^a-z])tél([^a-z]|$)/],
          ['given-name', /first.?name|given.?name|(^|[^a-z])fname|forename|prénom|vorname|(^|[^a-z])nombre/],
          ['family-name', /last.?name|family.?name|surname|(^|[^a-z])lname|nom.?de.?famille|nachname|apellido/],
          ['organization', /company|organi[sz]ation|business|firma|société|empresa|entreprise/],
          ['address-line2', /address.?(line)?.?2|addr2|apartment|(^|[^a-z])apt|suite|(^|[^a-z])unit|complément|adresszusatz/],
          ['postal-code', /zip|postal|post.?code|postleitzahl|(^|[^a-z])plz|code.?postal|código.?postal/],
          ['address-level2', /city|town|ville|stadt|ciudad|localit|suburb|commune|(^|[^a-z])ort([^a-z]|$)/],
          ['address-level1', /(^|[^a-z])state([^a-z]|$)|province|region|county|bundesland|provincia|prefecture/],
          ['country', /country|(^|[^a-z])pays|(^|[^a-z])país([^a-z]|$)|(^|[^a-z])land([^a-z]|$)/],
          ['address-line1', /address|street|(^|[^a-z])addr|adresse|stra(ss|ß)e|dirección|line.?1/],
          ['name', /full.?name|your.?name|nom.?complet|(^|[^a-z_])name([^a-z]|$)|^\s*nom\s*$/]
        ];
        const notContact = /user.?name|user.?id|login|log-in|passw|search|query|captcha|coupon|promo|voucher|gift|comment|message|subject|title|descri|project|repositor|(^|[^a-z])file|(^|[^a-z])card|otp|one.?time|verif|passcode|2fa|mfa|recipient|friend|destinat|usuario|utilisateur|benutzer|display.?name|nick|wallet|(^|[^a-z])fax|pager/;
        function kindOf(el) {
          const tokens = (el.autocomplete || '').toLowerCase().split(/\s+/);
          if (tokens.some(t => /^(username|current-password|new-password|one-time-code|webauthn|cc-.*|fax|pager|tel-area-code|tel-local.*)$/.test(t))) return null;
          const explicit = tokens.find(t => contact.test(t));
          if (explicit) return {key:explicit, explicit:true};
          const words = [el.name, el.id, el.placeholder, el.getAttribute('aria-label'), ...Array.from(el.labels || [], label => label.textContent)].join(' ').toLowerCase().replace(/voice.?mail|e-?mailing/g, ' ');
          if (/^(q|to|cc|bcc|subject)$/.test((el.name || el.id || '').toLowerCase()) || notContact.test(words) || el.maxLength === 1 || el.closest('[role="search"]')) return null;
          if (el.type === 'email') return {key:'email', explicit:false};
          if (el.type === 'tel') return {key:'tel', explicit:false};
          const guess = guesses.find(([_, pattern]) => pattern.test(words));
          return guess ? {key:guess[0], explicit:false} : null;
        }
        let scope = field.form;
        if (!scope) {
          for (let node = field.parentElement, level = 0; node && level < 8; node = node.parentElement, level++) {
            if (node.querySelectorAll('input, textarea, select').length > 20) break;
            scope = node;
          }
        }
        if (!scope) return;
        const controls = Array.from(scope.querySelectorAll('input, textarea, select')).filter(e => e.form === field.form && !e.disabled && e.getClientRects().length);
        if (controls.some(e => e.type === 'password')) return;
        const kind = kindOf(field);
        if (!kind) return;
        if (!kind.explicit) {
          const kinds = controls.map(kindOf).filter(Boolean).map(value => value.key);
          if (new Set(kinds).size < 2 || !kinds.some(key => /^(email|tel|street-address|address-line1|address-level2|postal-code)$/.test(key))) return;
        }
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

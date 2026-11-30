import AppKit
import LocalAuthentication
import Security
import WebKit
import WebKitEngine

extension Browser {
    /// A context-menu selection first focuses the password field the person
    /// clicked. The page and origin are checked again before the menu action.
    func passwordAction(at point: CGPoint, expectedURL: URL, save: Bool) {
        guard !currentSpace.isPrivate, let tab = currentTab, !tab.isPrivate,
              let page = currentController?.page as? WebKitPage,
              let webView = page.view as? WKWebView, webView.url == expectedURL,
              let scheme = expectedURL.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = expectedURL.host()?.lowercased(), !host.isEmpty,
              expectedURL.port == nil || (scheme == "https" && expectedURL.port == 443) || (scheme == "http" && expectedURL.port == 80)
        else { return }
        Task { @MainActor [weak self, weak webView] in
            guard let self, let webView else { return }
            let script = """
            if (location.origin !== expectedOrigin) return false;
            const field = document.elementFromPoint(x, y);
            if (!(field instanceof HTMLInputElement) || field.type !== 'password' || field.disabled || field.readOnly) return false;
            field.focus({preventScroll: true});
            return document.activeElement === field;
            """
            let focused = (try? await page.evaluate(script, arguments: ["expectedOrigin": "\(scheme)://\(host)", "x": point.x, "y": point.y], inFrame: nil, inWorld: "ark.password-fill") as? Bool) == true
            guard focused, self.currentTab === tab, self.currentController?.page === page,
                  !self.currentSpace.isPrivate, !tab.isPrivate, webView.url == expectedURL else {
                self.showToast("Right-click a password field on this page first"); return
            }
            if save { self.savePasswordFromPage() } else { self.fillSavedPassword() }
        }
    }

    /// Read a focused main-frame password only after an explicit menu action.
    func savePasswordFromPage() {
        guard !currentSpace.isPrivate, let tab = currentTab, !tab.isPrivate,
              let page = currentController?.page as? WebKitPage,
              let webView = page.view as? WKWebView, let url = webView.url,
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host()?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil,
              url.port == nil || (scheme == "https" && url.port == 443) || (scheme == "http" && url.port == 80),
              !webView.isLoading else { showToast("Select a loaded, non-private webpage first"); return }
        Task { @MainActor [weak self, weak webView] in
            guard let self, let webView else { return }
            do {
                let script = """
                if (location.origin !== expectedOrigin) return null;
                const field = document.activeElement;
                if (!(field instanceof HTMLInputElement) || field.type !== 'password' || field.disabled || field.readOnly || !field.value) return null;
                const names = field.form ? Array.from(field.form.querySelectorAll('input')).filter(e =>
                  !e.disabled && e.value && e.getClientRects().length && (e.autocomplete.toLowerCase().split(/\\s+/).includes('username') || ['text', 'email'].includes(e.type))) : [];
                return {account: names.length === 1 ? names[0].value : '', secret: field.value};
                """
                let origin = "\(scheme)://\(host)"
                guard let values = try await page.evaluate(script, arguments: ["expectedOrigin": origin], inFrame: nil, inWorld: "ark.password-fill") as? [String: String],
                      let secret = values["secret"], !secret.isEmpty,
                      self.currentTab === tab, self.currentController?.page === page,
                      !self.currentSpace.isPrivate, !tab.isPrivate, webView.url == url, !webView.isLoading else {
                    self.showToast("Click a filled password field on this page first"); return
                }
                let alert = NSAlert()
                alert.messageText = "Save password for \(host)?"
                alert.informativeText = "Confirm the account name. An existing Ark password for this account will be updated."
                alert.addButton(withTitle: "Save")
                alert.addButton(withTitle: "Cancel")
                let account = NSTextField(string: values["account"] ?? "")
                account.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
                account.placeholderString = "Account name"
                alert.accessoryView = account
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                let context = LAContext()
                guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Save a password for \(host)") else { return }
                guard self.currentTab === tab, self.currentController?.page === page,
                      !self.currentSpace.isPrivate, !tab.isPrivate, webView.url == url, !webView.isLoading else {
                    self.showToast("Page changed; password was not saved"); return
                }
                let status = PasswordVault.save(.init(host: host, account: account.stringValue), password: secret, scheme: scheme)
                self.showToast(status == errSecSuccess ? "Password saved" : "Could not save the password")
            } catch { self.showToast("Password was not saved") }
        }
    }

    /// No page receives a secret until the person picks an account and authenticates.
    /// A suggested subframe must have the same origin as the main page.
    func fillSavedPassword(chosen: PasswordVault.Entry? = nil, frameID: String? = nil, usernameOnly: Bool = false) {
        guard !currentSpace.isPrivate, let tab = currentTab, !tab.isPrivate,
              let page = currentController?.page as? WebKitPage,
              let webView = page.view as? WKWebView, let url = webView.url,
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host()?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil,
              url.port == nil || (scheme == "https" && url.port == 443) || (scheme == "http" && url.port == 80),
              !webView.isLoading else { showToast("Select a loaded, non-private webpage first"); return }
        guard case .success(let all) = PasswordVault.list() else { showToast("Could not read saved accounts"); return }
        let accounts = all.filter { PasswordSite.sameSite($0.host, host) && (scheme == "https" || PasswordVault.permitsHTTP($0)) }
        guard !accounts.isEmpty else { showToast("No saved accounts for this site"); return }

        let selected: PasswordVault.Entry
        if let chosen {
            guard accounts.contains(chosen) else { return }
            selected = chosen
        } else {
            let alert = NSAlert()
            alert.messageText = "Fill a saved password?"
            alert.informativeText = "Choose an account for \(host). Click in the password field before filling."
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Cancel")
            let choices = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 28))
            choices.addItems(withTitles: accounts.map {
                let name = $0.account.isEmpty ? "No account name" : $0.account
                return $0.host == host ? name : "\(name) · \($0.host)"
            })
            alert.accessoryView = choices
            guard alert.runModal() == .alertFirstButtonReturn, accounts.indices.contains(choices.indexOfSelectedItem) else { return }
            selected = accounts[choices.indexOfSelectedItem]
        }
        Task { @MainActor [weak self, weak webView] in
            guard let self, let webView else { return }
            do {
                if UserDefaults.standard.object(forKey: "ark.passwords.requireFillAuthentication") as? Bool ?? true {
                    guard await PasswordFillProof.shared.authorize(host: host) else { return }
                }
                guard self.currentTab === tab, !self.currentSpace.isPrivate, !tab.isPrivate,
                      self.currentController?.page === page, webView.url == url, !webView.isLoading else {
                    self.showToast("Page changed; password was not filled"); return
                }
                let password: String
                if usernameOnly { password = "" }
                else {
                    guard case .success(let secret) = PasswordVault.password(for: selected) else {
                        self.showToast("Could not read the saved password"); return
                    }
                    password = secret
                }
                // Recheck the live document inside the same isolated-world call
                // that fills it, so a navigation during authentication cannot
                // send the secret to a different origin.
                let script = """
                if (location.origin !== expectedOrigin) return false;
                const field = document.activeElement;
                if (!(field instanceof HTMLInputElement) || field.disabled || field.readOnly) return false;
                if (field.autocomplete.toLowerCase().split(/\\s+/).includes('one-time-code')) return false;
                function isNewPassword(pass) {
                  if (!pass.autocomplete.toLowerCase().split(/\\s+/).includes('new-password')) return false;
                  const scope = pass.form || pass.getRootNode();
                  const visible = el => !!el.getClientRects().length && (!el.checkVisibility || el.checkVisibility({opacityProperty:true, visibilityProperty:true}));
                  const passwords = Array.from(scope.querySelectorAll('input[type="password"]')).filter(el => !el.disabled && visible(el));
                  const blanket = passwords.length === 1 && passwords[0] === pass && Array.from(scope.querySelectorAll('input')).some(el => {
                    if (el === pass || !(el.compareDocumentPosition(pass) & Node.DOCUMENT_POSITION_FOLLOWING)) return false;
                    const words = `${el.name} ${el.id} ${el.placeholder}`.toLowerCase();
                    return ['text', 'email', 'tel'].includes(el.type) && !el.disabled && !el.readOnly && visible(el) &&
                      el.autocomplete.toLowerCase().split(/\\s+/).includes('new-password') && !/pass|pwd|mot de passe|contrase|kennwort|wachtwoord|senha|parol/.test(words);
                  });
                  return !blanket;
                }
                function pairedPassword(el) {
                  if (!['text', 'email', 'tel'].includes(el.type)) return null;
                  const words = [el.name, el.id, el.placeholder, el.getAttribute('aria-label'), ...Array.from(el.labels || [], label => label.textContent)].join(' ').toLowerCase();
                  if (/search|query|code|otp|captcha|coupon|promo|recipient|friend/.test(words) || !(el.type === 'email' || /user.?name|login|log.?in|account|e-?mail|identif/.test(words))) return null;
                  let scope = el.form;
                  if (!scope) {
                    for (let node = el.parentElement, level = 0; node && level < 6; node = node.parentElement, level++) {
                      if (node.querySelectorAll('input').length > 20) break;
                      if (node.querySelector('input[type="password"]')) { scope = node; break; }
                    }
                  }
                  if (!scope) return null;
                  const passwords = Array.from(scope.querySelectorAll('input[type="password"]')).filter(p => p.form === el.form && !p.disabled && p.getClientRects().length);
                  return passwords.length === 1 && (el.compareDocumentPosition(passwords[0]) & Node.DOCUMENT_POSITION_FOLLOWING) ? passwords[0] : null;
                }
                const paired = pairedPassword(field);
                const passwordField = field.type === 'password' ? field : field.form?.querySelector('input[type="password"]') || paired;
                if (passwordField && isNewPassword(passwordField)) return false;
                function firstStepEmail(el) {
                  if (el.type !== 'email') return false;
                  const scope = el.form || document;
                  const context = [scope.id || '', scope.getAttribute?.('name') || '', scope.getAttribute?.('action') || '', location.pathname].join(' ').toLowerCase();
                  if (/newsletter|subscri|checkout|shipping|billing|payment|contact|feedback|search/.test(context)) return false;
                  const others = Array.from(scope.querySelectorAll('input')).filter(e => e !== el && ['text', 'email', 'tel', 'password'].includes(e.type) && !e.disabled && e.getClientRects().length);
                  if (others.length) return false;
                  const signIn = /log-?in|sign-?in|auth|account|session|sso/;
                  if (signIn.test(context) || /^(login|signin|auth|accounts?|sso|id|identity)\\./.test(location.hostname)) return true;
                  return Array.from(scope.querySelectorAll('button, input[type="submit"], [role="button"]')).some(e => /^(next|continue|sign\\s*in|log\\s*in)\\b/i.test((e.innerText || e.value || e.getAttribute('aria-label') || '').trim()));
                }
                const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
                if (usernameOnly) {
                  const valid = field.autocomplete.toLowerCase().split(/\\s+/).includes('username') ||
                    (field.type === 'email' && !!field.form?.querySelector('input[type="password"]')) || !!paired || firstStepEmail(field);
                  if (!valid || !account) return false;
                  setter.call(field, account);
                  field.dispatchEvent(new Event('input', {bubbles:true}));
                  field.dispatchEvent(new Event('change', {bubbles:true}));
                  return true;
                }
                if (field.type !== 'password') return false;
                const form = field.form;
                if (form && account) {
                  const names = Array.from(form.querySelectorAll('input')).filter(e =>
                    !e.disabled && !e.readOnly && !e.value && !e.autocomplete.toLowerCase().split(/\\s+/).includes('one-time-code') && (e.autocomplete.toLowerCase().split(/\\s+/).includes('username') || ['text', 'email'].includes(e.type)));
                  if (names.length === 1) { setter.call(names[0], account); names[0].dispatchEvent(new Event('input', {bubbles:true})); names[0].dispatchEvent(new Event('change', {bubbles:true})); }
                }
                setter.call(field, secret);
                field.dispatchEvent(new Event('input', {bubbles:true}));
                field.dispatchEvent(new Event('change', {bubbles:true}));
                return true;
                """
                let origin = "\(scheme)://\(host)"
                let filled = try await page.evaluate(script, arguments: ["expectedOrigin": origin, "account": selected.account, "secret": password, "usernameOnly": usernameOnly], inFrame: frameID, inWorld: "ark.password-fill") as? Bool == true
                if filled && usernameOnly && frameID == nil && webView.url == url && self.currentTab === tab {
                    // The capture script lives in another isolated world; remember only
                    // the chosen name there so a subsequent user submission can carry it.
                    _ = try? await page.evaluate("if (location.origin === expectedOrigin) window.__arkFilledName = {value: account, at: Date.now()};", arguments: ["account": selected.account, "expectedOrigin": origin], inFrame: nil, inWorld: "ark.password-capture")
                }
                self.showToast(filled ? (usernameOnly ? "Account filled" : "Password filled") : "Click a sign-in field on this page first")
            } catch {
                self.showToast("Password was not filled")
            }
        }
    }
}

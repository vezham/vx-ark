import AppKit
import LocalAuthentication
import WebKit
import WebKitEngine

extension Browser {
    /// Explicit fill only: no page receives a secret until the person picks an
    /// account and authenticates. Subframes and private tabs are excluded.
    func fillSavedPassword() {
        guard !currentSpace.isPrivate, let tab = currentTab, !tab.isPrivate,
              let page = currentController?.page as? WebKitPage,
              let webView = page.view as? WKWebView, let url = webView.url,
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host()?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil,
              url.port == nil || (scheme == "https" && url.port == 443) || (scheme == "http" && url.port == 80),
              !webView.isLoading else { showToast("Select a loaded, non-private webpage first"); return }
        guard case .success(let all) = PasswordVault.list() else { showToast("Could not read saved accounts"); return }
        let accounts = all.filter { $0.host == host && (scheme == "https" || PasswordVault.permitsHTTP($0)) }
        guard !accounts.isEmpty else { showToast("No saved accounts for this site"); return }

        let alert = NSAlert()
        alert.messageText = "Fill a saved password?"
        alert.informativeText = "Choose an account for \(host). Click in the password field before filling."
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        let choices = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 28))
        choices.addItems(withTitles: accounts.map { $0.account.isEmpty ? "No account name" : $0.account })
        alert.accessoryView = choices
        guard alert.runModal() == .alertFirstButtonReturn, accounts.indices.contains(choices.indexOfSelectedItem) else { return }
        let selected = accounts[choices.indexOfSelectedItem]
        let context = LAContext()
        Task { @MainActor [weak self, weak webView] in
            guard let self, let webView else { return }
            do {
                guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Fill a saved password for \(host)") else { return }
                guard self.currentTab === tab, !self.currentSpace.isPrivate, !tab.isPrivate,
                      self.currentController?.page === page, webView.url == url, !webView.isLoading else {
                    self.showToast("Page changed; password was not filled"); return
                }
                guard case .success(let password) = PasswordVault.password(for: selected) else {
                    self.showToast("Could not read the saved password"); return
                }
                // Recheck the live document inside the same isolated-world call
                // that fills it, so a navigation during authentication cannot
                // send the secret to a different origin.
                let script = """
                if (location.origin !== expectedOrigin) return false;
                const field = document.activeElement;
                if (!(field instanceof HTMLInputElement) || field.type !== 'password' || field.disabled || field.readOnly) return false;
                const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
                const form = field.form;
                if (form && account) {
                  const names = Array.from(form.querySelectorAll('input')).filter(e =>
                    !e.disabled && !e.readOnly && !e.value && (e.autocomplete === 'username' || ['text', 'email'].includes(e.type)));
                  if (names.length === 1) { setter.call(names[0], account); names[0].dispatchEvent(new Event('input', {bubbles:true})); names[0].dispatchEvent(new Event('change', {bubbles:true})); }
                }
                setter.call(field, secret);
                field.dispatchEvent(new Event('input', {bubbles:true}));
                field.dispatchEvent(new Event('change', {bubbles:true}));
                return true;
                """
                let origin = "\(scheme)://\(host)"
                let filled = try await page.evaluate(script, arguments: ["expectedOrigin": origin, "account": selected.account, "secret": password], inFrame: nil, inWorld: "ark.password-fill") as? Bool == true
                self.showToast(filled ? "Password filled" : "Click a password field on this page first")
            } catch {
                self.showToast("Password was not filled")
            }
        }
    }
}

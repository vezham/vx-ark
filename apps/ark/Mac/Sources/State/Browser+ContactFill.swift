import AppKit
import Contacts
import WebKit
import WebKitEngine

extension Browser {
    /// Reads only the person's own card, after an explicit command, and fills
    /// only empty, autocomplete-labelled controls in the focused form.
    func fillMyContactDetails() {
        guard !currentSpace.isPrivate, let tab = currentTab, !tab.isPrivate,
              let page = currentController?.page as? WebKitPage,
              let web = page.view as? WKWebView, let url = web.url, !web.isLoading,
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host()?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil,
              url.port == nil || (scheme == "https" && url.port == 443) || (scheme == "http" && url.port == 80)
        else { showToast("Select a loaded, non-private webpage first"); return }

        Task { @MainActor [weak self, weak web] in
            guard let self, let web else { return }
            let origin = "\(scheme)://\(host)"
            let focused = try? await page.evaluate("return location.origin === expectedOrigin && document.activeElement instanceof HTMLInputElement && !!document.activeElement.form;", arguments: ["expectedOrigin": origin], inFrame: nil, inWorld: "ark.contact-fill") as? Bool
            guard focused == true else { self.showToast("Click a field in the form first"); return }
            let contacts = CNContactStore()
            guard (try? await contacts.requestAccess(for: .contacts)) == true else {
                self.showToast("Contacts access is needed to fill your details"); return
            }
            let keys = [CNContactGivenNameKey, CNContactMiddleNameKey, CNContactFamilyNameKey,
                        CNContactOrganizationNameKey, CNContactEmailAddressesKey, CNContactPhoneNumbersKey,
                        CNContactPostalAddressesKey] as [CNKeyDescriptor]
            guard let card = try? contacts.unifiedMeContactWithKeys(toFetch: keys) else {
                self.showToast("Set your card in Contacts first"); return
            }
            let name = [card.givenName, card.middleName, card.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            let address = card.postalAddresses.first?.value
            let lines = address?.street.components(separatedBy: .newlines).filter { !$0.isEmpty } ?? []
            let fields: [String: String] = [
                "name": name, "given-name": card.givenName, "additional-name": card.middleName,
                "family-name": card.familyName, "organization": card.organizationName,
                "email": card.emailAddresses.first.map { $0.value as String } ?? "",
                "tel": card.phoneNumbers.first?.value.stringValue ?? "",
                "street-address": address?.street ?? "", "address-line1": lines.first ?? "",
                "address-line2": lines.dropFirst().joined(separator: ", "),
                "address-level2": address?.city ?? "", "address-level1": address?.state ?? "",
                "postal-code": address?.postalCode ?? "", "country-name": address?.country ?? ""
            ]
            guard fields.values.contains(where: { !$0.isEmpty }), self.currentTab === tab,
                  self.currentController?.page === page, !self.currentSpace.isPrivate, !tab.isPrivate,
                  web.url == url, !web.isLoading else { return }
            let alert = NSAlert()
            alert.messageText = "Fill your contact details on \(host)?"
            let preview = [name, card.organizationName, fields["email"] ?? "", fields["tel"] ?? "",
                           address?.street ?? "", address?.city ?? "", address?.state ?? "",
                           address?.postalCode ?? "", address?.country ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
            alert.informativeText = "Ark will fill recognized empty fields with these details:\n\n\(preview)\n\nReview the form before submitting it."
            alert.addButton(withTitle: "Fill Form")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn, self.currentTab === tab,
                  self.currentController?.page === page, !self.currentSpace.isPrivate, !tab.isPrivate,
                  web.url == url, !web.isLoading else { return }
            let script = #"""
            if (location.origin !== expectedOrigin) return 0;
            const active = document.activeElement;
            if (!(active instanceof HTMLInputElement) || !active.form) return 0;
            let filled = 0;
            for (const field of active.form.querySelectorAll('input, textarea')) {
              if (field.disabled || field.readOnly || field.value || !field.getClientRects().length ||
                  (field.checkVisibility && !field.checkVisibility({opacityProperty:true, visibilityProperty:true}))) continue;
              if (field instanceof HTMLInputElement && !['text', 'email', 'tel'].includes(field.type)) continue;
              const tokens = (field.autocomplete || '').toLowerCase().split(/\s+/);
              if (tokens.includes('billing') || tokens.includes('one-time-code') || tokens.includes('username')) continue;
              const key = tokens.find(token => Object.prototype.hasOwnProperty.call(values, token));
              if (!key || !values[key]) continue;
              const proto = field instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
              Object.getOwnPropertyDescriptor(proto, 'value').set.call(field, values[key]);
              field.dispatchEvent(new Event('input', {bubbles:true}));
              field.dispatchEvent(new Event('change', {bubbles:true}));
              filled++;
            }
            return filled;
            """#
            let count = (try? await page.evaluate(script, arguments: ["expectedOrigin": origin, "values": fields], inFrame: nil, inWorld: "ark.contact-fill") as? Int) ?? 0
            self.showToast(count > 0 ? "Filled \(count) contact fields" : "No empty contact fields found")
        }
    }
}

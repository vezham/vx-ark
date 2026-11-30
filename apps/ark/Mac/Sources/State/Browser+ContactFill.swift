import AppKit
@preconcurrency import Contacts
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
            let token = UUID().uuidString
            let focused = try? await page.evaluate("""
            const field = document.activeElement;
            if (location.origin !== expectedOrigin || !(field instanceof HTMLInputElement || field instanceof HTMLTextAreaElement || field instanceof HTMLSelectElement)) return false;
            let scope = field.form;
            if (!scope) {
              for (let node = field.parentElement, level = 0; node && level < 8; node = node.parentElement, level++) {
                if (node.querySelectorAll('input, textarea, select').length > 20) break;
                scope = node;
              }
            }
            if (!scope) return false;
            window.__arkContactTarget = {field, form: field.form, scope, token};
            return true;
            """, arguments: ["expectedOrigin": origin, "token": token], inFrame: nil, inWorld: "ark.contact-fill") as? Bool
            guard focused == true else { self.showToast("Click a field in the form first"); return }
            let contacts = CNContactStore()
            guard (try? await contacts.requestAccess(for: .contacts)) == true else {
                self.showToast("Contacts access is needed to fill your details"); return
            }
            let card = await Task.detached(priority: .userInitiated) {
                let keys = [CNContactGivenNameKey, CNContactMiddleNameKey, CNContactFamilyNameKey,
                            CNContactOrganizationNameKey, CNContactEmailAddressesKey, CNContactPhoneNumbersKey,
                            CNContactPostalAddressesKey] as [CNKeyDescriptor]
                return try? CNContactStore().unifiedMeContactWithKeys(toFetch: keys + [CNContactFormatter.descriptorForRequiredKeys(for: .fullName)])
            }.value
            guard let card else {
                self.showToast("Set your card in Contacts first"); return
            }
            let name = CNContactFormatter.string(from: card, style: .fullName)
                ?? [card.givenName, card.middleName, card.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            guard (!name.isEmpty || !card.organizationName.isEmpty || !card.emailAddresses.isEmpty ||
                   !card.phoneNumbers.isEmpty || !card.postalAddresses.isEmpty), self.currentTab === tab,
                  self.currentController?.page === page, !self.currentSpace.isPrivate, !tab.isPrivate,
                  web.url == url, !web.isLoading else { return }
            let alert = NSAlert()
            alert.messageText = "Fill your contact details on \(host)?"
            alert.informativeText = "Choose details to fill in recognized empty fields. Review the form before submitting it."
            let choices = NSStackView()
            choices.orientation = .vertical
            choices.alignment = .leading
            choices.spacing = 6
            choices.frame = NSRect(x: 0, y: 0, width: 380, height: 150)
            let identity = [name, card.organizationName].filter { !$0.isEmpty }.joined(separator: " · ")
            if !identity.isEmpty { choices.addArrangedSubview(NSTextField(labelWithString: identity)) }
            func picker(_ label: String, _ values: [String]) -> NSPopUpButton {
                let row = NSStackView()
                row.orientation = .horizontal
                let title = NSTextField(labelWithString: label)
                title.widthAnchor.constraint(equalToConstant: 65).isActive = true
                let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
                menu.addItems(withTitles: ["Don't fill"] + values)
                if !values.isEmpty { menu.selectItem(at: 1) }
                menu.widthAnchor.constraint(equalToConstant: 300).isActive = true
                row.addArrangedSubview(title); row.addArrangedSubview(menu)
                choices.addArrangedSubview(row)
                return menu
            }
            let emails = card.emailAddresses.map { $0.value as String }
            let phones = card.phoneNumbers.map { $0.value.stringValue }
            let addresses = card.postalAddresses.map(\.value)
            let emailChoice = picker("Email", emails)
            let phoneChoice = picker("Phone", phones)
            let addressChoice = picker("Address", addresses.map { [$0.street.replacingOccurrences(of: "\n", with: ", "), $0.city, $0.state, $0.postalCode, $0.country].filter { !$0.isEmpty }.joined(separator: ", ") })
            alert.accessoryView = choices
            alert.addButton(withTitle: "Fill Form")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn, self.currentTab === tab,
                  self.currentController?.page === page, !self.currentSpace.isPrivate, !tab.isPrivate,
                  web.url == url, !web.isLoading else { return }
            let emailIndex = emailChoice.indexOfSelectedItem - 1
            let phoneIndex = phoneChoice.indexOfSelectedItem - 1
            let addressIndex = addressChoice.indexOfSelectedItem - 1
            let email = emails.indices.contains(emailIndex) ? emails[emailIndex] : ""
            let phone = phones.indices.contains(phoneIndex) ? phones[phoneIndex] : ""
            let address = addresses.indices.contains(addressIndex) ? addresses[addressIndex] : nil
            let lines = address?.street.components(separatedBy: .newlines).filter { !$0.isEmpty } ?? []
            let fields: [String: String] = [
                "name": name, "given-name": card.givenName, "additional-name": card.middleName,
                "family-name": card.familyName, "organization": card.organizationName,
                "email": email, "tel": phone,
                "tel-national": phone.replacingOccurrences(of: #"^\s*\+\d{1,3}[\s.\-]+"#, with: "", options: .regularExpression),
                "street-address": address?.street ?? "", "address-line1": lines.first ?? "",
                "address-line2": lines.dropFirst().joined(separator: ", "),
                "address-level2": address?.city ?? "", "address-level1": address?.state ?? "",
                "postal-code": address?.postalCode ?? "", "country-name": address?.country ?? "",
                "country": address?.isoCountryCode.uppercased() ?? ""
            ]
            let script = #"""
            if (location.origin !== expectedOrigin) return 0;
            const target = window.__arkContactTarget;
            delete window.__arkContactTarget;
            if (!target || target.token !== token || !target.field.isConnected || !target.scope.isConnected || !target.scope.contains(target.field) || target.field.form !== target.form || document.activeElement !== target.field) return 0;
            const controls = Array.from(target.scope.querySelectorAll('input, textarea, select')).filter(field => field.form === target.form);
            function visible(field) {
              if (field.disabled || field.readOnly || field.tabIndex < 0 || field.closest('[inert], [aria-hidden="true"]') || !field.getClientRects().length) return false;
              if (field.checkVisibility && !field.checkVisibility({opacityProperty:true, visibilityProperty:true})) return false;
              const rect = field.getBoundingClientRect(), doc = document.documentElement;
              if (rect.width < 1 || rect.height < 1 || rect.right + scrollX < 0 || rect.bottom + scrollY < 0 ||
                  rect.left + scrollX >= Math.max(doc.scrollWidth, doc.clientWidth) || rect.top + scrollY >= Math.max(doc.scrollHeight, doc.clientHeight)) return false;
              let left = rect.left, right = rect.right, top = rect.top, bottom = rect.bottom, opacity = 1;
              for (let node = field; node && node !== doc; node = node.parentElement) {
                const style = getComputedStyle(node);
                opacity *= Number.parseFloat(style.opacity) || 0;
                if (opacity < 0.1 || /inset\(\s*(50|100)%|circle\(\s*0/.test(style.clipPath || '') || /^rect\(\s*0/.test(style.clip || '')) return false;
                if (node !== field && (style.overflowX !== 'visible' || style.overflowY !== 'visible')) {
                  const bounds = node.getBoundingClientRect();
                  left = Math.max(left, bounds.left); right = Math.min(right, bounds.right);
                  top = Math.max(top, bounds.top); bottom = Math.min(bottom, bounds.bottom);
                  if (right - left < 1 || bottom - top < 1) return false;
                }
                if (style.position === 'fixed') break;
              }
              const x = (left + right) / 2, y = (top + bottom) / 2;
              if (x >= 0 && y >= 0 && x < innerWidth && y < innerHeight) {
                const hit = document.elementFromPoint(x, y);
                if (hit && hit !== field && !field.contains(hit)) {
                  const bounds = hit.getBoundingClientRect();
                  const beside = field.parentElement?.contains(hit) && bounds.width * bounds.height <= rect.width * rect.height * 1.5;
                  if (!beside && !hit.closest('label')) return false;
                }
              }
              return true;
            }
            const tokensOf = field => (field.autocomplete || '').toLowerCase().split(/\s+/);
            const wordsOf = field => [field.name, field.id, field.placeholder, field.getAttribute('aria-label'), ...Array.from(field.labels || [], label => label.textContent)].join(' ').toLowerCase();
            const groupOf = field => {
              const tokens = tokensOf(field), words = wordsOf(field);
              const section = tokens.find(token => token.startsWith('section-')) || '';
              const mode = tokens.includes('shipping') ? 'shipping' : tokens.includes('billing') ? 'billing' :
                /shipping|ship.?to|delivery|livraison|lieferung/.test(words) ? 'shipping' :
                /billing|bill.?to|invoice|facturation|rechnung/.test(words) ? 'billing' : '';
              return [section, mode].filter(Boolean).join(' ');
            };
            const guesses = [
              ['email', /e-?mail|courriel|correo/],
              ['tel', /phone|mobile|(^|[^a-z])cell|portable|handy|telefon|téléfono|(^|[^a-z])tél([^a-z]|$)/],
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
            function kindOf(field) {
              const tokens = tokensOf(field), words = wordsOf(field).replace(/voice.?mail|e-?mailing/g, ' ');
              if (tokens.some(token => /^(username|current-password|new-password|one-time-code|webauthn|cc-.*|fax|pager|tel-area-code|tel-local.*)$/.test(token))) return null;
              const explicit = tokens.find(token => Object.prototype.hasOwnProperty.call(values, token));
              if (explicit) return {key:explicit, explicit:true};
              if (/^(q|to|cc|bcc|subject)$/.test((field.name || field.id || '').toLowerCase()) || notContact.test(words) || field.maxLength === 1 || field.closest('[role="search"]')) return null;
              if (field.type === 'email') return {key:'email', explicit:false};
              if (field.type === 'tel') return {key:'tel', explicit:false};
              const guess = guesses.find(([_, pattern]) => pattern.test(words));
              return guess ? {key:guess[0], explicit:false} : null;
            }
            const kinds = controls.filter(visible).map(kindOf).filter(Boolean).map(result => result.key);
            const infer = new Set(kinds).size >= 2 && kinds.some(key => /^(email|tel|street-address|address-line1|address-level2|postal-code)$/.test(key));
            const targetKind = kindOf(target.field);
            if (!visible(target.field) || !targetKind || (!targetKind.explicit && !infer)) return 0;
            const group = groupOf(target.field) || controls.map(groupOf).find(Boolean) || '';
            let filled = 0;
            for (const field of controls) {
              if (!visible(field)) continue;
              if (field instanceof HTMLSelectElement) {
                const selected = field.options[field.selectedIndex];
                if (window.__arkTouchedSelects?.has(field) || (selected && selected.value && !selected.disabled && !selected.defaultSelected && field.selectedIndex !== 0)) continue;
              } else if (field.value) continue;
              if (field instanceof HTMLInputElement && !['text', 'email', 'tel'].includes(field.type)) continue;
              const tokens = tokensOf(field), fieldGroup = groupOf(field);
              if ((fieldGroup && fieldGroup !== group) || tokens.includes('one-time-code') || tokens.includes('username') || tokens.includes('fax') || tokens.includes('pager')) continue;
              const kind = kindOf(field);
              if (!kind || (!kind.explicit && !infer)) continue;
              const key = kind.key;
              if (!key || !values[key]) continue;
              let value = values[key];
              if (field instanceof HTMLSelectElement) {
                const wanted = [value, ...(key === 'country' || key === 'country-name' ? [values.country, values['country-name']] : [])].filter(Boolean).map(s => s.trim().toLowerCase());
                const option = Array.from(field.options).find(o => !o.disabled && (wanted.includes(o.value.trim().toLowerCase()) || wanted.includes(o.text.trim().toLowerCase())));
                if (!option) continue;
                value = option.value;
                if (field.value === value) continue;
              } else {
                if (key === 'country' && values['country-name']) value = values['country-name'];
                if (key === 'street-address' && !(field instanceof HTMLTextAreaElement)) value = value.replace(/\s*\n\s*/g, ', ');
                if (field.maxLength > 0 && value.length > field.maxLength) {
                  const shortPostal = key === 'postal-code' ? value.split(/[\s-]/)[0] : '';
                  if (!shortPostal || shortPostal.length > field.maxLength) continue;
                  value = shortPostal;
                }
              }
              const proto = field instanceof HTMLSelectElement ? HTMLSelectElement.prototype : field instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
              Object.getOwnPropertyDescriptor(proto, 'value').set.call(field, value);
              field.dispatchEvent(new Event('input', {bubbles:true}));
              field.dispatchEvent(new Event('change', {bubbles:true}));
              filled++;
            }
            return filled;
            """#
            let count = (try? await page.evaluate(script, arguments: ["expectedOrigin": origin, "values": fields, "token": token], inFrame: nil, inWorld: "ark.contact-fill") as? Int) ?? 0
            self.showToast(count > 0 ? "Filled \(count) contact fields" : "No empty contact fields found")
        }
    }
}

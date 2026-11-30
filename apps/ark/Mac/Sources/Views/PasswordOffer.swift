import SwiftUI
import AppKit
import WebKit
import BrowserCore
import BrowserEngine

/// A native account list; it never receives a password from the Keychain.
@MainActor
final class PasswordOffer: NSObject, NSPopoverDelegate {
    static let shared = PasswordOffer()
    private var popover: NSPopover?
    private weak var page: (any EnginePage)?

    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === popover else { return }
        popover = nil; page = nil
    }

    func dismiss(for page: any EnginePage) {
        guard self.page === page else { return }
        popover?.close(); popover = nil; self.page = nil
    }

    func show(for browser: Browser, tab: BrowserTab, page: any EnginePage, rect: CGRect, frameID: String?, usernameOnly: Bool) {
        guard (UserDefaults.standard.object(forKey: "ark.passwords.suggestions") as? Bool ?? true),
              let web = page.view as? WKWebView, let window = web.window, window.isKeyWindow,
              let url = web.url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host()?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil,
              url.port == nil || (scheme == "https" && url.port == 443) || (scheme == "http" && url.port == 80),
              case .success(let all) = PasswordVault.list() else { return }
        let accounts = all.filter { (!usernameOnly || !$0.account.isEmpty) && PasswordSite.sameSite($0.host, host) && (scheme == "https" || PasswordVault.permitsHTTP($0)) }
        guard !accounts.isEmpty else { return }
        let zoom = web.pageZoom
        let target = CGRect(x: rect.minX * zoom,
                            y: web.isFlipped ? rect.minY * zoom : web.bounds.height - rect.maxY * zoom,
                            width: rect.width * zoom, height: rect.height * zoom)
        guard target.intersects(web.bounds) else { return }
        popover?.close()
        let panel = NSPopover()
        panel.behavior = .transient
        panel.delegate = self
        panel.contentViewController = NSHostingController(rootView: PasswordOfferList(accounts: accounts, host: host) { [weak self, weak browser, weak web] entry in
            self?.popover?.close(); self?.popover = nil; self?.page = nil
            guard let browser, let web, browser.currentTab === tab, !tab.isPrivate,
                  !browser.currentSpace.isPrivate, browser.currentController?.page === page, web.url == url else { return }
            browser.fillSavedPassword(chosen: entry, frameID: frameID, usernameOnly: usernameOnly)
        })
        self.page = page
        popover = panel
        panel.show(relativeTo: target, of: web, preferredEdge: .maxY)
    }
}

private struct PasswordOfferList: View {
    let accounts: [PasswordVault.Entry]
    let host: String
    let select: (PasswordVault.Entry) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Saved passwords").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(accounts) { account in
                        Button(label(account)) { select(account) }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.frame(maxHeight: 180)
        }.padding(10).frame(width: 240)
    }
    private func label(_ account: PasswordVault.Entry) -> String {
        let name = account.account.isEmpty ? "No account name" : account.account
        return account.host == host ? name : "\(name) · \(account.host)"
    }
}

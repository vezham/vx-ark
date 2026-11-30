import AppKit
import SwiftUI
import WebKit
import BrowserCore
import BrowserEngine

/// No Contacts data is read until the person chooses this action.
@MainActor
final class ContactOffer: NSObject, NSPopoverDelegate {
    static let shared = ContactOffer()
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

    func show(for browser: Browser, tab: BrowserTab, page: any EnginePage, rect: CGRect) {
        guard UserDefaults.standard.bool(forKey: "ark.contacts.suggestions"),
              let web = page.view as? WKWebView, let window = web.window, window.isKeyWindow,
              let url = web.url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host() != nil, url.user == nil, url.password == nil else { return }
        let zoom = web.pageZoom
        let target = CGRect(x: rect.minX * zoom, y: web.isFlipped ? rect.minY * zoom : web.bounds.height - rect.maxY * zoom,
                            width: rect.width * zoom, height: rect.height * zoom)
        guard target.intersects(web.bounds) else { return }
        popover?.close()
        let panel = NSPopover()
        panel.behavior = .transient
        panel.delegate = self
        panel.contentViewController = NSHostingController(rootView: Button("Fill My Contact Details…") { [weak self, weak browser, weak web] in
            self?.popover?.close(); self?.popover = nil; self?.page = nil
            guard let browser, let web, browser.currentTab === tab, !tab.isPrivate,
                  !browser.currentSpace.isPrivate, browser.currentController?.page === page, web.url == url else { return }
            browser.fillMyContactDetails()
        }.padding(10))
        self.page = page
        popover = panel
        panel.show(relativeTo: target, of: web, preferredEdge: .maxY)
    }
}

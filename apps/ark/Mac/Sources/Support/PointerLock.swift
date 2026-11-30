import AppKit
import WebKit
import BrowserEngine

/// Tracks the page that WebKit allowed to capture the pointer.
@MainActor
final class PointerLock {
    static let shared = PointerLock()
    private weak var page: (any EnginePage)?
    private weak var view: WKWebView?
    private var hint: NSPanel?
    private var expiry: DispatchWorkItem?

    func granted(to page: any EnginePage, view: WKWebView) {
        hideHint()
        self.page = page; self.view = view
        guard let parent = view.window else { return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 40),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient]
        let background = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 40))
        background.wantsLayer = true
        background.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        background.layer?.cornerRadius = 10
        let label = NSTextField(labelWithString: "Press Esc to release the pointer")
        label.alignment = .center; label.textColor = .white
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.frame = NSRect(x: 8, y: 11, width: 204, height: 18)
        background.addSubview(label); panel.contentView = background
        let frame = parent.frame
        panel.setFrameOrigin(NSPoint(x: frame.midX - 110, y: frame.maxY - 100))
        parent.addChildWindow(panel, ordered: .above); panel.orderFront(nil)
        hint = panel
        NSAccessibility.post(element: parent, notification: .announcementRequested, userInfo: [
            .announcement: "Press Escape to release the pointer", .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.hideHint() } }
        expiry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    func lost(from page: any EnginePage) {
        guard self.page === page else { return }
        self.page = nil; view = nil; hideHint()
    }

    /// Leave Escape to WebKit while it owns the pointer.
    func escape(in window: NSWindow?) -> Bool {
        guard let view, let window, view.window === window else { return false }
        if let responder = window.firstResponder as? NSView {
            if responder !== view && !responder.isDescendant(of: view) { window.makeFirstResponder(view) }
        } else { window.makeFirstResponder(view) }
        hideHint()
        return true
    }

    private func hideHint() {
        expiry?.cancel(); expiry = nil
        if let hint { hint.parent?.removeChildWindow(hint); hint.orderOut(nil) }
        hint = nil
    }
}

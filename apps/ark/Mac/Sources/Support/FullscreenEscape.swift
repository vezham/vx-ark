import AppKit
import WebKit

/// Counts deliberate Escape presses separately for each full-screen window.
@MainActor
final class FullscreenEscape {
    static let preferenceKey = "ark.fullscreen.escapeTwice"
    static let shared = FullscreenEscape()
    private weak var window: NSWindow?
    private var deadline: TimeInterval = 0
    private var suppressKeyUp = false
    private var reminder: NSPanel?
    private var expiry: DispatchWorkItem?
    private var pageObservation: NSKeyValueObservation?
    private var windowObservers: [NSObjectProtocol] = []

    /// Returns true when Ark consumes the key. A page's second press is
    /// allowed through to WebKit; a browser window exits through AppKit.
    func keyDown(_ event: NSEvent, in window: NSWindow, page: WKWebView?) -> Bool {
        if event.isARepeat { return suppressKeyUp }
        if self.window === window, event.timestamp <= deadline {
            dismiss()
            if page != nil { suppressKeyUp = false; return false }
            suppressKeyUp = true
            window.toggleFullScreen(nil)
            return true
        }
        dismiss()
        self.window = window
        deadline = event.timestamp + 2
        suppressKeyUp = true
        watch(window: window, page: page)
        showReminder(over: window)
        return true
    }

    private func watch(window: NSWindow, page: WKWebView?) {
        for name in [NSWindow.willCloseNotification, NSWindow.willExitFullScreenNotification] {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    guard let self, self.window === window else { return }
                    self.dismiss()
                }
            })
        }
        if let page {
            pageObservation = page.observe(\.fullscreenState, options: [.new]) { [weak self, weak window] view, _ in
                MainActor.assumeIsolated {
                    guard view.fullscreenState != .inFullscreen, let self, self.window === window else { return }
                    self.dismiss()
                }
            }
        }
    }

    func keyUp(_ event: NSEvent) -> Bool {
        guard event.keyCode == 53, suppressKeyUp else { return false }
        suppressKeyUp = false
        return true
    }

    private func showReminder(over parent: NSWindow) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 40),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient]
        let label = NSTextField(labelWithString: "Press Esc again to exit full screen")
        label.alignment = .center
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.frame = NSRect(x: 8, y: 11, width: 204, height: 18)
        let background = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 40))
        background.wantsLayer = true
        background.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        background.layer?.cornerRadius = 10
        background.addSubview(label)
        panel.contentView = background
        let frame = parent.frame
        panel.setFrameOrigin(NSPoint(x: frame.midX - 110, y: frame.maxY - 100))
        parent.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        reminder = panel
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.dismiss() } }
        expiry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func dismiss() {
        expiry?.cancel(); expiry = nil
        pageObservation?.invalidate(); pageObservation = nil
        windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
        windowObservers.removeAll()
        if let reminder { reminder.parent?.removeChildWindow(reminder); reminder.orderOut(nil) }
        reminder = nil; window = nil; deadline = 0
    }
}

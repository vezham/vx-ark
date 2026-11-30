import AppKit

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

    /// Returns true when Ark consumes the key. A page's second press is
    /// allowed through to WebKit; a browser window exits through AppKit.
    func keyDown(_ event: NSEvent, in window: NSWindow, pageFullscreen: Bool) -> Bool {
        if event.isARepeat { return suppressKeyUp }
        if self.window === window, event.timestamp <= deadline {
            dismiss()
            if pageFullscreen { suppressKeyUp = false; return false }
            suppressKeyUp = true
            window.toggleFullScreen(nil)
            return true
        }
        dismiss()
        self.window = window
        deadline = event.timestamp + 2
        suppressKeyUp = true
        showReminder(over: window)
        return true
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
        if let reminder { reminder.parent?.removeChildWindow(reminder); reminder.orderOut(nil) }
        reminder = nil; window = nil; deadline = 0
    }
}

import SwiftUI
import AppKit

/// Handles horizontal scrolling that starts over this view, leaving vertical scrolling to its content.
struct HorizontalSwipeArea: NSViewRepresentable {
    /// -1 for the previous item, +1 for the next.
    let onSwipe: @MainActor (Int) -> Void

    func makeNSView(context: Context) -> Probe {
        let v = Probe()
        v.onSwipe = onSwipe
        return v
    }

    func updateNSView(_ v: Probe, context: Context) { v.onSwipe = onSwipe }

    final class Probe: NSView {
        var onSwipe: (@MainActor (Int) -> Void)?
        private var monitor: Any?
        private var dx: CGFloat = 0
        private var dy: CGFloat = 0
        private var fired = false
        private var beganInside = false
        private var lastWheelSwitch: TimeInterval = 0

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) ?? false } ? nil : event
            }
        }

        /// Returns true when horizontal navigation consumes the event.
        ///
        /// One space per gesture: `fired` holds from the switch until the fingers next touch down.
        /// It used to reset when the fingers lifted, and the momentum events that follow a flick
        /// (no phase of their own) then added up to another switch, and another.
        func handle(_ event: NSEvent) -> Bool {
            guard event.window === window else { return false }
            // Every new gesture starts fresh, wherever it begins. This reset used to sit after the
            // sidebar check, so after a space switch `fired` stayed set until the next gesture over the
            // sidebar, and every page scroll's momentum in the meantime was swallowed: sticky scrolling.
            let inside = !isHiddenOrHasHiddenAncestor && visibleRect.contains(convert(event.locationInWindow, from: nil))
            if event.phase == .began {
                dx = 0; dy = 0; fired = false
                beganInside = inside
            }
            // Horizontal scrolling inside a focused sidebar text field belongs to its editor.
            if let window, let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
               let field = editor.delegate as? NSTextField, field.window === window,
               field.convert(field.bounds, to: nil).contains(event.locationInWindow) {
                dx = 0; dy = 0; fired = false
                beganInside = false
                return false
            }
            // A horizontal mouse-wheel notch has the opposite sign to a trackpad swipe.
            // Keep vertical list scrolling and text editing in their original controls.
            if !event.hasPreciseScrollingDeltas {
                let horizontal = event.scrollingDeltaX
                guard inside, horizontal != 0,
                      abs(horizontal) > abs(event.scrollingDeltaY) else { return false }
                let now = ProcessInfo.processInfo.systemUptime
                guard now - lastWheelSwitch >= 0.3 else { return true }
                lastWheelSwitch = now
                onSwipe?(horizontal > 0 ? 1 : -1)
                return true
            }
            // The glide after the fingers lift: never a new switch. Swallowed if this gesture switched,
            // so the list doesn't scroll sideways with it.
            if !event.momentumPhase.isEmpty { return fired }
            guard beganInside || (event.phase.isEmpty && inside) else { return false }
            dx += event.scrollingDeltaX
            dy += event.scrollingDeltaY
            if event.phase == .ended || event.phase == .cancelled { beganInside = false; dx = 0; dy = 0; return false }
            guard !fired, abs(dx) > 50, abs(dx) > abs(dy) * 2 else { return event.phase != .began && abs(dx) > abs(dy) * 2 && abs(dx) > 8 }
            fired = true
            // Fingers moving left bring in the space to the right.
            onSwipe?(dx < 0 ? 1 : -1)
            return event.phase != .began
        }
    }
}

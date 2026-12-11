import SwiftUI
import AppKit

/// Handles horizontal scrolling that starts over this view, leaving vertical scrolling to its content.
struct HorizontalSwipeArea: NSViewRepresentable {
    /// -1 for the previous item, +1 for the next.
    let onSwipe: @MainActor (Int) -> Void
    fileprivate struct Tracking {
        let changed: @MainActor (CGFloat) -> Void
        let ended: @MainActor (CGFloat, CGFloat, Bool) -> Void
    }
    fileprivate let tracking: Tracking?

    init(onSwipe: @escaping @MainActor (Int) -> Void) {
        self.onSwipe = onSwipe
        tracking = nil
    }

    /// Interactive trackpad gestures report signed translation in points and release velocity in points/sec.
    /// Wheel notches and other devices without gesture phases use the discrete callback.
    init(onSwipe: @escaping @MainActor (Int) -> Void,
         onChanged: @escaping @MainActor (CGFloat) -> Void,
         onEnded: @escaping @MainActor (CGFloat, CGFloat, Bool) -> Void) {
        self.onSwipe = onSwipe
        tracking = Tracking(changed: onChanged, ended: onEnded)
    }

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ view: Probe, context: Context) {
        view.onSwipe = onSwipe
        view.tracking = tracking
    }

    final class Probe: NSView {
        var onSwipe: (@MainActor (Int) -> Void)?
        fileprivate var tracking: Tracking?
        #if DEBUG
        var tracksTranslation: Bool { tracking != nil }
        #endif
        private enum Axis { case undecided, horizontal, vertical }
        private var axis = Axis.undecided
        private var monitor: Any?
        private var dx: CGFloat = 0
        private var dy: CGFloat = 0
        private var fired = false
        private var beganInside = false
        private var lastWheelSwitch: TimeInterval = 0
        private var lastUnphasedEvent: TimeInterval?
        private var lastMovement: TimeInterval?
        private var velocity: CGFloat = 0

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            reset()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) ?? false } ? nil : event
            }
        }

        private func reset() {
            let interruptedTranslation = axis == .horizontal ? dx : nil
            dx = 0
            dy = 0
            axis = .undecided
            velocity = 0
            beganInside = false
            fired = false
            lastMovement = nil
            lastUnphasedEvent = nil
            if let interruptedTranslation { tracking?.ended(interruptedTranslation, 0, true) }
        }

        /// Returns true when horizontal navigation consumes the event.
        func handle(_ event: NSEvent) -> Bool {
            guard let window, event.window === window else { return false }
            let visible = !isHiddenOrHasHiddenAncestor && !visibleRect.isEmpty
            let inside = visible && visibleRect.contains(convert(event.locationInWindow, from: nil))
            let phase = event.phase
            if phase.contains(.began) {
                // A new gesture anywhere releases ownership of momentum from the previous gesture.
                reset()
                beganInside = inside
                lastMovement = event.timestamp
            }
            if !visible {
                if beganInside { reset() }
                return false
            }
            // Horizontal scrolling inside a sidebar field belongs to its editor.
            if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
               let field = editor.delegate as? NSTextField, field.window === window,
               field.convert(field.bounds, to: nil).contains(event.locationInWindow) {
                reset()
                return false
            }
            // The inertial tail belongs to the gesture that just ended. It must never page again.
            if !event.momentumPhase.isEmpty {
                if beganInside, let tracking {
                    return finishTracking(at: event.timestamp, cancelled: phase.contains(.cancelled), callbacks: tracking)
                }
                return fired
            }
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
            if beganInside, let tracking { return track(event, callbacks: tracking) }
            guard beganInside || (phase.isEmpty && inside) else { return false }
            // Some precise wheels never send phases. A pause separates their discrete gestures.
            if phase.isEmpty && !beganInside {
                if lastUnphasedEvent.map({ event.timestamp - $0 > 0.25 }) ?? true { reset() }
                lastUnphasedEvent = event.timestamp
            }
            dx += event.scrollingDeltaX
            dy += event.scrollingDeltaY
            if phase.contains(.ended) || phase.contains(.cancelled) { beganInside = false; dx = 0; dy = 0; return false }
            guard !fired, abs(dx) > 50, abs(dx) > abs(dy) * 2 else {
                return phase != .began && abs(dx) > abs(dy) * 2 && abs(dx) > 8
            }
            fired = true
            onSwipe?(dx < 0 ? 1 : -1)
            return phase != .began
        }

        private func track(_ event: NSEvent, callbacks: Tracking) -> Bool {
            if event.phase.contains(.cancelled) {
                return finishTracking(at: event.timestamp, cancelled: true, callbacks: callbacks)
            }
            let delta = event.scrollingDeltaX
            dx += delta
            dy += event.scrollingDeltaY
            if delta != 0 {
                if let lastMovement, event.timestamp > lastMovement {
                    let elapsed = event.timestamp - lastMovement
                    let sample = delta / max(elapsed, 1.0 / 240.0)
                    // Drop stale velocity immediately on a reversal or after a pause.
                    if elapsed > 0.1 || sample.sign != velocity.sign || velocity == 0 {
                        velocity = sample
                    } else {
                        let weight = 1 - exp(-elapsed / 0.035)
                        velocity += weight * (sample - velocity)
                    }
                }
                lastMovement = event.timestamp
            }
            if axis == .undecided, max(abs(dx), abs(dy)) >= 5 {
                if abs(dx) >= abs(dy) * 1.25 {
                    axis = .horizontal
                } else if abs(dy) >= abs(dx) || max(abs(dx), abs(dy)) >= 12 {
                    axis = .vertical
                }
            }
            if event.phase.contains(.ended) {
                return finishTracking(at: event.timestamp, cancelled: false, callbacks: callbacks)
            }
            guard axis == .horizontal else { return false }
            callbacks.changed(dx)
            return true
        }

        private func finishTracking(at time: TimeInterval, cancelled: Bool, callbacks: Tracking) -> Bool {
            let horizontal = axis == .horizontal
            let translation = dx
            let age = max(0, time - (lastMovement ?? time))
            let releaseVelocity = cancelled ? 0 : velocity * max(0, 1 - age / 0.12)
            beganInside = false
            axis = .undecided
            fired = horizontal
            dx = 0
            dy = 0
            if horizontal { callbacks.ended(translation, releaseVelocity, cancelled) }
            return horizontal
        }
    }
}

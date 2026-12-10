#if os(macOS)
import AppKit
import SwiftUI

/// A passive pointer tracking area for controls inside native or floating SwiftUI chrome.
public struct MacHoverArea: NSViewRepresentable {
    private let updateAnchor: ((NSView) -> Void)?
    private let updateHover: (Bool) -> Void

    public init(updateAnchor: ((NSView) -> Void)? = nil, onHover: @escaping (Bool) -> Void) {
        self.updateAnchor = updateAnchor
        self.updateHover = onHover
    }

    public func makeNSView(context: Context) -> TrackingView { TrackingView() }

    public func updateNSView(_ view: TrackingView, context: Context) {
        updateAnchor?(view)
        view.updateHover = updateHover
    }

    public final class TrackingView: NSView {
        var updateHover: ((Bool) -> Void)?
        private var area: NSTrackingArea?
        private var inside = false

        public override func hitTest(_ point: NSPoint) -> NSView? { nil }

        public override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self)
            addTrackingArea(area)
            self.area = area
        }

        public override func mouseEntered(with event: NSEvent) { setInside(true) }
        public override func mouseMoved(with event: NSEvent) { setInside(true) }
        public override func mouseExited(with event: NSEvent) { setInside(false) }

        private func setInside(_ value: Bool) {
            guard inside != value else { return }
            inside = value
            updateHover?(value)
        }
    }
}
#endif

#if os(macOS)
import AppKit
import SwiftUI

/// The Mac's icon style is independent of the window's color scheme.
/// NSImageView redraws the workspace icon when the user changes styles,
/// even while the window is open and the app is in the background.
public struct VxAppIcon: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView(image: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setAccessibilityElement(false)
        return view
    }

    public func updateNSView(_ view: NSImageView, context: Context) {}

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSImageView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: nsView.intrinsicContentSize)
    }
}
#endif

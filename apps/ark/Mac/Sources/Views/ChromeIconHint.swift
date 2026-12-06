import AppKit
import SwiftUI

extension EnvironmentValues {
    @Entry var chromeHoverDiameter: CGFloat = 26
}

extension View {
    /// Short action hints for icon-only browser controls.
    func chromeIconHint(_ title: String, shortcut: String? = nil, showsHoverCircle: Bool = true) -> some View {
        modifier(ChromeIconHint(title: title, shortcut: shortcut, showsHoverCircle: showsHoverCircle))
    }
}

private struct ChromeIconHint: ViewModifier {
    let title: String
    let shortcut: String?
    let showsHoverCircle: Bool
    @Environment(\.chromeHoverDiameter) private var diameter
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    @State private var anchor = PopupAnchor()

    func body(content: Content) -> some View {
        content
            .background {
                if showsHoverCircle && hovering && enabled {
                    Circle().fill(.primary.opacity(0.09))
                        .frame(width: diameter, height: diameter)
                        .allowsHitTesting(false)
                }
            }
            .background(HintAnchor(anchor: anchor, updateHover: { hovering = $0 }))
            .accessibilityHint(Text(verbatim: [title, shortcut].compactMap { $0 }.joined(separator: ", ")))
            .task(id: hovering && enabled) {
                guard hovering, enabled else { return }
                do { try await Task.sleep(for: .milliseconds(520)) } catch { return }
                guard let view = anchor.view, let window = view.window, NSApp.isActive,
                      NSEvent.pressedMouseButtons == 0, window.attachedSheet == nil,
                      view.bounds.contains(view.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)) else { return }
                let hint = ActionHintPanel(title: title, shortcut: shortcut, anchor: view, window: window)
                defer { hint.dismiss() }
                do { try await Task.sleep(for: .seconds(6)) } catch {}
            }
    }
}

private struct HintAnchor: NSViewRepresentable {
    let anchor: PopupAnchor
    let updateHover: (Bool) -> Void

    func makeNSView(context: Context) -> TrackingView { TrackingView() }

    func updateNSView(_ view: TrackingView, context: Context) {
        anchor.view = view
        view.updateHover = updateHover
    }

    final class TrackingView: NSView {
        var updateHover: ((Bool) -> Void)?
        private var area: NSTrackingArea?
        private var inside = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self)
            addTrackingArea(area)
            self.area = area
        }

        override func mouseEntered(with event: NSEvent) { setInside(true) }
        override func mouseMoved(with event: NSEvent) { setInside(true) }
        override func mouseExited(with event: NSEvent) { setInside(false) }

        private func setInside(_ value: Bool) {
            guard inside != value else { return }
            inside = value
            updateHover?(value)
        }
    }
}

@MainActor private final class ActionHintPanel: NSPanel {
    private var monitor: Any?

    init(title: String, shortcut: String?, anchor: NSView, window: NSWindow) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        appearance = anchor.effectiveAppearance
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        hasShadow = true
        hidesOnDeactivate = true
        let label = HStack(spacing: 7) {
            Text(verbatim: title)
            if let shortcut {
                Text(verbatim: shortcut)
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.35)) }
            }
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary.opacity(0.25)) }
        .fixedSize()
        let host = NSHostingView(rootView: label)
        contentView = host
        let size = host.fittingSize
        let rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let screen = window.screen?.visibleFrame ?? window.frame
        let x = min(max(screen.minX + 4, rect.midX - size.width / 2), screen.maxX - size.width - 4)
        let below = rect.minY - size.height - 5
        setFrame(NSRect(origin: CGPoint(x: x, y: below < screen.minY ? rect.maxY + 5 : below), size: size), display: false)
        window.addChildWindow(self, ordered: .above)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            self?.dismiss()
            return event
        }
    }

    func dismiss() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        parent?.removeChildWindow(self)
        orderOut(nil)
    }
}

import AppKit
import SwiftUI

public extension EnvironmentValues {
    /// Floating chrome can cover a control without removing its AppKit tracking area.
    @Entry var vxTooltipsEnabled = true
}

/// Use the label directly for controls with their own presentation, like a switcher.
public struct VxTooltipLabel: View {
    private let title: String
    private let shortcut: String?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(_ title: String, shortcut: String? = nil) {
        self.title = title
        self.shortcut = shortcut
    }

    public var body: some View {
        HStack(spacing: 7) {
            Text(verbatim: title).foregroundStyle(.primary)
            if let shortcut, !shortcut.isEmpty {
                Text(verbatim: shortcut).foregroundStyle(.secondary).fixedSize()
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 10).padding(.vertical, 5)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            if reduceTransparency {
                RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor))
            }
        }
        .glassEffect(reduceTransparency ? .identity : .regular, in: .rect(cornerRadius: 12))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

public extension View {
    /// A passive, non-activating hint for Mac controls. Leave standard form help to macOS.
    func vxTooltip(_ title: String, shortcut: String? = nil, hoverDiameter: CGFloat? = nil) -> some View {
        modifier(TooltipModifier(title: title, shortcut: shortcut, hoverDiameter: hoverDiameter))
    }
}

private struct TooltipModifier: ViewModifier {
    let title: String
    let shortcut: String?
    let hoverDiameter: CGFloat?
    @Environment(\.isEnabled) private var controlEnabled
    @Environment(\.vxTooltipsEnabled) private var tooltipsEnabled
    private var enabled: Bool { controlEnabled && tooltipsEnabled }
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background {
                if let hoverDiameter, enabled && hovering {
                    Circle().fill(.primary.opacity(0.09))
                        .frame(width: hoverDiameter, height: hoverDiameter)
                        .allowsHitTesting(false)
                }
            }
            .background {
                if !title.isEmpty {
                    TooltipAnchor(title: title, shortcut: shortcut, enabled: enabled) { inside in
                        if hoverDiameter != nil { hovering = inside }
                    }
                }
            }
            .accessibilityHint(Text(verbatim: [title, shortcut].compactMap { $0 }.joined(separator: ", ")),
                               isEnabled: !title.isEmpty)
    }
}

private struct TooltipAnchor: NSViewRepresentable {
    let title: String
    let shortcut: String?
    let enabled: Bool
    let onHover: (Bool) -> Void

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ view: Anchor, context: Context) {
        view.onHover = onHover
        let changed = view.title != title || view.shortcut != shortcut
        view.title = title
        view.shortcut = shortcut
        #if DEBUG
        view.identifier = NSUserInterfaceItemIdentifier("VxTooltip." + title)
        #endif
        view.enabled = enabled
        if !view.enabled { TooltipPresenter.shared.exit(view, handoff: false) }
        else if changed { TooltipPresenter.shared.refresh(view) }
    }

    final class Anchor: NSView {
        var title = ""
        var shortcut: String?
        var enabled = true
        var onHover: ((Bool) -> Void)?
        private var tracking: NSTrackingArea?
        private var inside = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInActiveApp, .mouseEnteredAndExited, .mouseMoved],
                                     owner: self)
            addTrackingArea(area)
            tracking = area
        }

        // A floating sidebar may arrive under a stationary pointer without an enter event.
        override func mouseEntered(with event: NSEvent) { enter(event) }
        override func mouseMoved(with event: NSEvent) { enter(event) }

        private func enter(_ event: NSEvent) {
            guard !inside else { return }
            inside = true
            onHover?(true)
            if enabled { TooltipPresenter.shared.enter(self, at: event.locationInWindow) }
        }

        override func mouseExited(with event: NSEvent) { leave() }

        func leave() {
            guard inside else { return }
            inside = false
            onHover?(false)
            TooltipPresenter.shared.exit(self, handoff: true)
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if window !== newWindow {
                inside = false
                TooltipPresenter.shared.exit(self, handoff: false)
            }
            super.viewWillMove(toWindow: newWindow)
        }
    }
}

// vx-bot/NOTE: Share the timer and panel across controls so an old exit can never
// dismiss a newer hint or leave a second panel behind.
@MainActor private final class TooltipPresenter: NSObject {
    static let shared = TooltipPresenter()
    typealias Anchor = TooltipAnchor.Anchor

    private weak var anchor: Anchor?
    private weak var previousWindow: NSWindow?
    private var previousRect = CGRect.zero
    private var handoffUntil = ContinuousClock.now
    private var task: Task<Void, Never>?
    private var monitor: Any?
    private var panel: NSPanel?
    private var pointer = CGPoint.zero

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(appDeactivated(_:)),
            name: NSApplication.willResignActiveNotification, object: nil)
    }

    @objc private func appDeactivated(_ notification: Notification) {
        anchor?.leave()
        cancel()
    }

    func enter(_ view: Anchor, at point: CGPoint) {
        guard view !== anchor, let window = view.window, NSEvent.pressedMouseButtons == 0 else { return }
        if let anchor { exit(anchor, handoff: true) }
        let adjacent = previousWindow === window && ContinuousClock.now < handoffUntil
            && previousRect.insetBy(dx: -12, dy: -12).intersects(view.convert(view.bounds, to: nil))
        previousWindow = nil
        anchor = view
        pointer = point
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown,
            .otherMouseDown, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .keyDown, .scrollWheel]) {
            [weak self] event in
            guard let self, let anchor else { return event }
            if event.type == .mouseMoved {
                pointer = event.locationInWindow
                if event.window !== anchor.window || !anchor.visibleRect.contains(anchor.convert(pointer, from: nil)) {
                    anchor.leave()
                }
            } else { cancel() }
            return event
        }
        task = Task { @MainActor [weak view] in
            if !adjacent {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
            guard !Task.isCancelled, let view, view === anchor else { return }
            present(view)
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            cancel()
        }
    }

    func refresh(_ view: Anchor) {
        if view === anchor, panel != nil { present(view) }
    }

    private func present(_ view: Anchor) {
        guard let window = view.window, window.isVisible, NSApp.isActive, !view.isHiddenOrHasHiddenAncestor,
              window.attachedSheet == nil, NSEvent.pressedMouseButtons == 0,
              view.visibleRect.contains(view.convert(pointer, from: nil)) else { cancel(); return }
        let screen = window.screen?.visibleFrame ?? window.frame
        let rect = window.convertToScreen(view.convert(view.bounds, to: nil))
        let hint = panel ?? NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        hint.appearance = view.effectiveAppearance
        hint.isOpaque = false
        hint.backgroundColor = .clear
        hint.ignoresMouseEvents = true
        hint.hasShadow = true
        hint.hidesOnDeactivate = true
        hint.animationBehavior = .none
        let label = VxTooltipLabel(view.title, shortcut: view.shortcut)
            .lineLimit(3).frame(maxWidth: min(screen.width - 8, 420)).fixedSize()
        let host = NSHostingView(rootView: label)
        hint.contentView = host
        let size = host.fittingSize
        let x = min(max(screen.minX + 4, rect.midX - size.width / 2), screen.maxX - size.width - 4)
        let below = rect.minY - size.height - 5
        let y = below < screen.minY + 4 ? rect.maxY + 5 : below
        hint.setFrame(CGRect(origin: CGPoint(x: x, y: y), size: size), display: false)
        if panel == nil { window.addChildWindow(hint, ordered: .above) }
        panel = hint
    }

    func exit(_ view: Anchor, handoff: Bool) {
        guard anchor === view else { return }
        let wasVisible = panel != nil
        cancel()
        if handoff && wasVisible {
            previousWindow = view.window
            previousRect = view.convert(view.bounds, to: nil)
            handoffUntil = .now + .milliseconds(180)
        }
    }

    private func cancel() {
        task?.cancel()
        task = nil
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if let panel { panel.parent?.removeChildWindow(panel); panel.orderOut(nil); self.panel = nil }
        anchor = nil
        previousWindow = nil
    }
}

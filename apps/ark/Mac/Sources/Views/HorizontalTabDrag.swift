import AppKit
import BrowserCore
import SwiftUI

/// The tab frames stay in their original slots during a drag. Only the presentation
/// moves, so crossing a gap cannot move the hit target back under the pointer.
@MainActor @Observable
final class HorizontalTabDrag {
    static let spacing: CGFloat = 4
    @ObservationIgnored weak var column: NSView?
    weak var pinPanel: SidebarDragging?
    @ObservationIgnored var frames: [UUID: CGRect] = [:]
    @ObservationIgnored var viewport: CGRect = .zero
    @ObservationIgnored private var rows: [Browser.HorizontalTabRow] = []
    @ObservationIgnored private var grab = CGSize.zero
    @ObservationIgnored private var location = CGPoint.zero
    @ObservationIgnored private var spaceID: UUID?
    @ObservationIgnored private var revision: UInt64 = 0
    @ObservationIgnored private var preview: NSPanel?
    @ObservationIgnored private var desktopPoint: CGPoint?
    @ObservationIgnored private var cancelled = false

    struct Insertion: Equatable {
        let target: UUID
        let after: Bool
    }

    private(set) var source: UUID?
    private(set) var moving = Set<UUID>()
    private(set) var insertion: Insertion?
    private(set) var offsets: [UUID: CGFloat] = [:]
    private(set) var detaching = false
    var draggingFromPanel: Bool { source == nil && pinPanel?.lift != nil }

    // The strip and pin panel both report SwiftUI .global frames in this
    // window. Only the panel's row and tile frames are in local coordinates.
    var panelOrigin: CGPoint? { pinPanel?.originInWindow }

    func todaySlot(at point: CGPoint, in browser: Browser) -> Int? {
        guard draggingFromPanel, !viewport.isEmpty, viewport.insetBy(dx: 0, dy: -6).contains(point) else { return nil }
        return browser.horizontalTabRows.filter {
            !$0.first.isPinned && (frames[$0.id]?.midX ?? .infinity) < point.x
        }.count
    }

    func panelInsertionX(in browser: Browser) -> CGFloat? {
        guard draggingFromPanel, case .today(let index) = pinPanel?.target else { return nil }
        let rows = browser.horizontalTabRows
        let next = rows.lazy.filter { !$0.first.isPinned }.dropFirst(index).first
        let x = next.flatMap { frames[$0.id]?.minX } ?? rows.last.flatMap { frames[$0.id]?.maxX } ?? viewport.minX
        return max(1, min(viewport.width - 1, x - viewport.minX))
    }

    private func updatePanel(at point: CGPoint, row: Browser.HorizontalTabRow, in browser: Browser) {
        guard let pinPanel else { return }
        guard browser.panel == "bookmarks", let origin = panelOrigin else {
            pinPanel.cancelPanelDrag(in: browser)
            return
        }
        let local = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        guard pinPanel.sidebarBounds.contains(local) else {
            pinPanel.cancelPanelDrag(in: browser)
            return
        }
        pinPanel.dragFromStrip(row, at: local, in: browser)
    }

    // Give a slightly diagonal reorder enough room before entering Split View.
    private func overBar(_ point: CGPoint) -> Bool {
        viewport.insetBy(dx: -8, dy: -18).contains(point)
    }

    func begin(_ id: UUID, at start: CGPoint, moving ids: Set<UUID>, in browser: Browser, tint: Color) {
        let rows = browser.horizontalTabRows
        guard source == nil, let frame = frames[id], ids.contains(id),
              let row = rows.first(where: { $0.id == id }),
              let window = browser.nsWindow else { return }
        self.rows = rows
        location = start
        source = id
        moving = ids
        spaceID = browser.currentSpace.id
        revision = browser.currentSpace.websiteProfileRevision
        grab = CGSize(width: start.x - frame.minX, height: start.y - frame.minY)
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: frame.size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hasShadow = true
        panel.appearance = window.effectiveAppearance
        panel.contentView = NSHostingView(rootView: HorizontalTabLift(row: row, drag: self)
            .environment(\.sidebarDropColor, tint)
            .frame(width: frame.width, height: frame.height))
        preview = panel
    }

    func update(at point: CGPoint, in browser: Browser) {
        guard let source, !cancelled else { return }
        guard spaceID == browser.currentSpace.id, revision == browser.currentSpace.websiteProfileRevision,
              let frame = frames[source], let column, let window = column.window,
              window === browser.nsWindow, let preview else { cancel(in: browser); return }
        location = point
        let bounds = column.convert(column.bounds, to: nil)
        let screen = window.convertPoint(toScreen: CGPoint(x: bounds.minX + point.x, y: bounds.maxY - point.y))
        let outside = !window.frame.contains(screen)
        let inStrip = !outside && overBar(point)
        desktopPoint = outside ? screen : nil
        if detaching != outside { detaching = outside }
        let target = inStrip ? destination(at: point, frame: frame, browser: browser) : nil
        if target != insertion {
            let shifts = target.map { displacements(for: $0) } ?? [:]
            withAnimation(Motion.reduced ? nil : .smooth(duration: 0.16)) {
                insertion = target
                offsets = shifts
            }
        }

        if let row = rows.first(where: { $0.id == source }) {
            updatePanel(at: point, row: row, in: browser)
        }
        var drop: SidebarPageDrop?
        if !inStrip, !outside, moving.count == 1,
           let row = rows.first(where: { $0.id == source }), row.split == nil {
            drop = browser.pageDrop(for: row.tab, at: point)
        }
        if browser.sidebarPageDrop != drop { browser.sidebarPageDrop = drop }

        // A child panel follows the mouse beyond the scroll view and window, without
        // taking focus away from the browser or forwarding a URL drag to the webpage.
        let top = inStrip ? screen.y + point.y - frame.minY : screen.y + grab.height
        preview.setFrameTopLeftPoint(CGPoint(x: screen.x - grab.width, y: top))
        if preview.parent == nil {
            window.addChildWindow(preview, ordered: .above)
            preview.orderFront(nil)
        }
    }

    private func destination(at point: CGPoint, frame: CGRect, browser: Browser) -> Insertion? {
        // Include selected slots when measuring the ends. Otherwise even a slight
        // nudge on the first or last tab can collapse a discontiguous selection.
        guard let left = rows.first.flatMap({ frames[$0.id] }),
              let right = rows.last.flatMap({ frames[$0.id] }) else { return nil }
        let others = rows.filter { !moving.contains($0.id) }
        guard let first = others.first, let last = others.last else { return nil }
        // Compare the lifted centre to the near edge of the next slot. Releasing in
        // the unused strip after the last tab also means "move to end".
        let center = point.x - grab.width + frame.width / 2
        let target: Insertion
        if point.x >= right.maxX {
            target = Insertion(target: last.id, after: true)
        } else if point.x <= left.minX {
            target = Insertion(target: first.id, after: false)
        } else if center > frame.maxX,
                  let next = others.last(where: { id in
                      guard let rect = frames[id.id] else { return false }
                      return rect.minX > frame.maxX && rect.minX <= center
                  }) {
            target = Insertion(target: next.id, after: true)
        } else if center < frame.minX,
                  let previous = others.first(where: { id in
                      guard let rect = frames[id.id] else { return false }
                      return rect.maxX < frame.minX && rect.maxX >= center
                  }) {
            target = Insertion(target: previous.id, after: false)
        } else { return nil }
        guard browser.horizontalTabPlacement(in: rows, moving: moving, relativeTo: target.target,
                                             after: target.after) != nil else { return nil }
        return target
    }

    private func displacements(for target: Insertion) -> [UUID: CGFloat] {
        var result: [UUID: CGFloat] = [:]
        guard let first = rows.first, var x = frames[first.id]?.minX else { return result }
        let gap = moving.reduce(CGFloat.zero) { $0 + (frames[$1]?.width ?? 0) + Self.spacing }
        for row in rows where !moving.contains(row.id) {
            guard let frame = frames[row.id] else { return [:] }
            if row.id == target.target && !target.after { x += gap }
            result[row.id] = x - frame.minX
            x += frame.width + Self.spacing
            if row.id == target.target && target.after { x += gap }
        }
        return result
    }

    /// Scroll while held at either edge, even if the mouse stops moving.
    func scrollAtEdge(in browser: Browser, scroll: (CGFloat) -> Void) async {
        while !Task.isCancelled, source != nil, !cancelled {
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled, source != nil, !cancelled, !detaching, overBar(location),
                  let first = rows.first.flatMap({ frames[$0.id] }),
                  let last = rows.last.flatMap({ frames[$0.id] }) else { continue }
            let speed = max(0, location.x - viewport.maxX + 24) - max(0, viewport.minX + 24 - location.x)
            guard speed != 0 else { continue }
            let current = viewport.minX - first.minX
            let limit = max(0, last.maxX - first.minX - viewport.width)
            let next = min(max(current + speed * 0.5, 0), limit)
            guard abs(next - current) >= 0.5 else { continue }
            scroll(next)
            await Task.yield()
            guard !Task.isCancelled else { return }
            update(at: location, in: browser)
        }
    }

    func end(at point: CGPoint, in browser: Browser) {
        update(at: point, in: browser)
        defer { clear(in: browser) }
        guard let source, !cancelled else { return }
        let rows = browser.horizontalTabRows.filter { moving.contains($0.id) }
        guard rows.count == moving.count, let lifted = rows.first(where: { $0.id == source }) else { return }
        if let panel = pinPanel, panel.lift != nil, browser.panel == "bookmarks" {
            panel.endFromStrip(lifted, in: browser)
        } else if let desktopPoint {
            let ids = Set(rows.flatMap { ($0.members ?? [$0.tab]).map(\.id) })
            guard !browser.library.windows.contains(where: { $0 !== browser && !ids.isDisjoint(with: $0.visibleTabIDs) }) else { return }
            let focus = browser.currentTab.flatMap { ids.contains($0.id) ? $0 : nil } ?? lifted.tab
            browser.library.openWindow(.detached(focus, source: browser.windowKey, tabs: ids, at: desktopPoint))
        } else if let drop = browser.sidebarPageDrop {
            browser.applyPageDrop(drop, for: lifted.tab)
        } else if let insertion {
            browser.reorderHorizontalTabs(moving, relativeTo: insertion.target, after: insertion.after)
        }
    }

    func cancel(in browser: Browser) {
        if draggingFromPanel, let pinPanel {
            pinPanel.cancelledUntilRelease = true
            pinPanel.cancelPanelDrag(in: browser)
            return
        }
        guard source != nil else { return }
        // Keep the gesture claimed until mouse-up so moving again after Esc cannot restart it.
        cancelled = true
        removePreview(in: browser)
    }

    func clear(in browser: Browser) {
        guard source != nil else { return }
        removePreview(in: browser)
        source = nil
        cancelled = false
    }

    private func removePreview(in browser: Browser) {
        pinPanel?.cancelPanelDrag(in: browser)
        if let preview { preview.parent?.removeChildWindow(preview) }
        preview?.orderOut(nil)
        preview = nil
        browser.sidebarPageDrop = nil
        desktopPoint = nil
        detaching = false
        moving = []
        rows = []
        insertion = nil
        offsets = [:]
    }
}

private struct HorizontalTabLift: View {
    let row: Browser.HorizontalTabRow
    let drag: HorizontalTabDrag

    var body: some View {
        HStack(spacing: 6) {
            if let split = row.split {
                Image(systemName: split.axis == .stacked ? "rectangle.split.1x2" : "rectangle.split.2x1")
            } else {
                TabIcon(tab: row.tab, cacheOnly: true)
            }
            Text(row.tab.displayTitle).lineLimit(1)
            Spacer(minLength: 0)
            if drag.moving.count > 1 { Text("\(drag.moving.count)").font(.caption.bold()).monospacedDigit() }
            if drag.detaching { Image(systemName: "macwindow.badge.plus") }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { SidebarDragRowBackground(cornerRadius: 15) }
        .glassEffect(.regular, in: .capsule)
        .accessibilityHidden(true)
    }
}

struct HorizontalTabReordering: ViewModifier {
    @Environment(\.sidebarDropColor) private var dropColor
    @Environment(Browser.self) private var browser
    let rowID: UUID
    let draggedRows: Set<UUID>
    @GestureState private var held = false

    func body(content: Content) -> some View {
        let drag = browser.horizontalTabDrag
        content
            .contentShape(.rect)
            .simultaneousGesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
                .updating($held) { _, held, _ in held = true }
                .onChanged { value in
                    if drag.source == nil {
                        drag.begin(rowID, at: value.startLocation, moving: draggedRows, in: browser, tint: dropColor)
                    }
                    if drag.source == rowID { drag.update(at: value.location, in: browser) }
                }
                .onEnded { value in
                    if drag.source == rowID { drag.end(at: value.location, in: browser) }
                })
            .onChange(of: held) { if !held, drag.source == rowID { drag.clear(in: browser) } }
            .overlay(alignment: drag.insertion?.after == true ? .trailing : .leading) {
                if drag.insertion?.target == rowID {
                    Capsule().fill(dropColor).frame(width: 2).padding(.vertical, 3).allowsHitTesting(false)
                }
            }
            .opacity(drag.moving.contains(rowID) ? 0 : 1)
            .offset(x: drag.offsets[rowID] ?? 0)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { drag.frames[rowID] = $0 }
            .onDisappear {
                drag.frames[rowID] = nil
                if drag.source == rowID { drag.clear(in: browser) }
            }
    }
}

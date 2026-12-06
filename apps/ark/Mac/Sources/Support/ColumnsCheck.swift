#if DEBUG
import AppKit

/// Debug only: with ARK_COLUMNS_CHECK=<folder>, opens the right panel and drags its divider (and the
/// sidebar's) with AppKit mouse events, logging the columns' frames as they go. Writes columns.txt and
/// window images, then quits.
@MainActor
struct ColumnsCheck {
    let directory: URL
    let delegate: AppDelegate

    func run() async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var waited = 0.0
        while delegate.browser?.nsWindow == nil, waited < 20 { await pause(0.5); waited += 0.5 }
        guard let browser = delegate.browser, let window = browser.nsWindow else { note("no window"); exit(1) }
        let layout = UserDefaults.standard.string(forKey: "ark.sidebar.position") ?? "left"
        let right = layout == "right"
        let horizontal = layout == "top" || layout == "bottom"
        let sidebarIndex = right ? 2 : 0
        let panelIndex = right ? 0 : 2
        func dividerX(_ split: NSSplitView, for index: Int) -> CGFloat {
            let frame = split.subviews[index].frame
            let dividerOnRight = index == 0
            return dividerOnRight ? frame.maxX + split.dividerThickness / 2 : frame.minX - split.dividerThickness / 2
        }
        browser.newTab(url: URL(string: "about:blank")!)
        await pause(3)
        guard let split = find(window.contentView), split.subviews.count == 3 else { note("no split view"); exit(1) }
        if !browser.isSidebarDocked { browser.toggleSidebar() }
        browser.panel = nil
        await pause(1)
        let sidebar = split.subviews[sidebarIndex]
        let page = split.subviews[1]
        let panel = split.subviews[panelIndex]
        let originalSidebar = sidebar.frame
        let originalPage = page.frame
        let originalSpace = browser.currentSpace.id
        func checkPlacement(open: Bool) {
            note("\(layout) panel open=\(open): \(frames(split))")
            guard split.isSubviewCollapsed(panel) != open,
                  split.isSubviewCollapsed(sidebar) == horizontal else { exit(1) }
            if !horizontal && abs(sidebar.frame.minX - originalSidebar.minX) > 1 { exit(1) }
            if open {
                guard page.frame.width < originalPage.width,
                      right ? panel.frame.maxX <= page.frame.minX + 1 : panel.frame.minX >= page.frame.maxX - 1
                else { exit(1) }
            }
        }
        browser.showPanel("downloads")
        await pause(1)
        checkPlacement(open: true)
        browser.selectAdjacentSpace(1)
        await pause(1)
        guard browser.currentSpace.id != originalSpace else { note("Space switch failed"); exit(1) }
        browser.showPanel("notes")
        await pause(1)
        checkPlacement(open: true)
        browser.selectAdjacentSpace(-1)
        await pause(1)
        guard browser.currentSpace.id == originalSpace, browser.panel == "downloads" else { exit(1) }
        checkPlacement(open: true)
        browser.panel = nil
        await pause(1)
        checkPlacement(open: false)
        if horizontal { exit(0) }
        func checkSidebarDrag() async {
            let before = split.subviews[sidebarIndex].frame.width
            let delta: CGFloat = before > 320 ? -40 : 40
            let start = NSPoint(x: dividerX(split, for: sidebarIndex), y: split.bounds.midY)
            await drag(window, split, from: start, by: right ? -delta : delta, label: "sidebar")
            await pause(0.5)
            let after = split.subviews[sidebarIndex].frame.width
            note("sidebar drag: \(before) -> \(after), saved=\(browser.sidebarWidth), panel=\(browser.panel ?? "closed")")
            guard abs(after - before - delta) <= 1, abs(browser.sidebarWidth - after) <= 1 else { exit(1) }
        }
        await checkSidebarDrag()
        browser.showPanel("notes")
        await pause(1.5)
        await checkSidebarDrag()
        note("start: \(frames(split)) panelWidth=\(Int(browser.panelWidth)) panel=\(browser.panel ?? "nil")")
        save(window, "0-open")
        for (i, v) in split.subviews.enumerated() {
            let h = v.constraintsAffectingLayout(for: .horizontal).map { "\($0)" }.filter { !$0.contains("NSAutoresizingMaskLayoutConstraint") }
            note("column \(i) \(type(of: v)) fitting=\(v.fittingSize) intrinsic=\(v.intrinsicContentSize) constraints: \(h.prefix(8).joined(separator: " || "))")
        }

        // The panel's divider: drag left 120 pt (wider), then right 200 pt (narrower), then far right (past its minimum).
        for (name, dx) in [("wider", -120.0), ("wider-again", -60.0), ("narrower", 200.0), ("past-minimum", 400.0)] {
            guard split.subviews.count >= 3 else { break }
            let x = dividerX(split, for: panelIndex)
            await drag(window, split, from: NSPoint(x: x, y: split.bounds.midY), by: right ? -dx : dx, label: name)
            await pause(0.8)
            note("after \(name): \(frames(split)) panelWidth=\(Int(browser.panelWidth)) panel=\(browser.panel ?? "nil")")
            save(window, "1-\(name)")
            if browser.panel == nil { browser.showPanel("notes"); await pause(1) }
        }
        // Cmd-S: the sidebar hides and comes back, with the panel open, plain and right after a drag.
        for round in ["panel open", "after a drag", "quick double"] {
            if round == "after a drag", split.subviews.count >= 3 {
                let x = dividerX(split, for: panelIndex)
                await drag(window, split, from: NSPoint(x: x, y: split.bounds.midY), by: right ? 40 : -40, label: "pre-toggle drag")
                await pause(0.5)
            }
            browser.toggleSidebar()
            if round == "quick double" { await pause(0.1); browser.toggleSidebar(); await pause(0.1); browser.toggleSidebar() }
            var trace: [String] = []
            for _ in 0..<8 { await pause(0.1); trace.append("\(Int(split.subviews[sidebarIndex].frame.width))\(split.isSubviewCollapsed(split.subviews[sidebarIndex]) ? "c" : "")") }
            note("toggle (\(round)): docked=\(browser.isSidebarDocked) sidebar widths over 0.8 s: \(trace.joined(separator: " ")) -> \(frames(split))")
            browser.toggleSidebar()
            await pause(1)
            note("toggle back (\(round)): docked=\(browser.isSidebarDocked) -> \(frames(split))")
        }
        browser.panel = nil
        await pause(1)
        await checkSidebarDrag()
        save(window, "2-sidebar")
        exit(0)
    }

    /// Mouse down at `start` (split view coordinates), drags to the requested offset, mouse up. NSSplitView tracks the
    /// drag inside mouseDown by pulling the queued events, so they're queued first.
    private func drag(_ window: NSWindow, _ split: NSSplitView, from start: NSPoint, by dx: Double, label: String) async {
        let p0 = split.convert(start, to: nil)
        var t = ProcessInfo.processInfo.systemUptime
        func event(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent? {
            t += 0.016
            return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: t, windowNumber: window.windowNumber,
                                      context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
        }
        let end = NSPoint(x: p0.x + dx, y: p0.y)
        if let move = event(.leftMouseDragged, end) { NSApp.postEvent(move, atStart: false) }
        if let up = event(.leftMouseUp, end) { NSApp.postEvent(up, atStart: false) }
        if let down = event(.leftMouseDown, p0) {
            note("\(label): mouse down at x=\(Int(start.x)), hit \(split.hitTest(start).map { "\(type(of: $0))" } ?? "nil")")
            window.sendEvent(down)
        }
    }

    private func frames(_ split: NSSplitView) -> String {
        split.subviews.enumerated().map { i, v in "[\(i)] x=\(Int(v.frame.minX)) w=\(Int(v.frame.width))\(split.isSubviewCollapsed(v) ? " collapsed" : "")" }
            .joined(separator: " ") + " total=\(Int(split.bounds.width))"
    }

    private func find(_ view: NSView?) -> NSSplitView? {
        guard let view else { return nil }
        if let s = view as? ColumnsSplitView { return s }
        for sub in view.subviews { if let f = find(sub) { return f } }
        return nil
    }

    private func save(_ window: NSWindow, _ name: String) {
        guard let view = window.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: directory.appending(path: "\(name).png"))
    }

    private func note(_ line: String) {
        FileHandle.standardError.write(Data("[columns] \(line)\n".utf8))
    }

    private func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
}
#endif

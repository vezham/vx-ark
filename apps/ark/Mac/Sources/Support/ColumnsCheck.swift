#if DEBUG
import VxUI
import VxWorkspace
import VxShortcuts
import AppKit
import BrowserCore
import BrowserEngine
import ScreenCaptureKit
import SwiftUI
import Vision
import WebKit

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
        if let mode = ProcessInfo.processInfo.environment["ARK_LAYOUT_BENCHMARK"] {
            let bench = LayoutBenchmark(window: window, browser: browser, layout: layout, floating: mode == "hover")
            exit(await bench.run { self.anchor("Change Space", in: $0) != nil } ? 0 : 1)
        }
        if ProcessInfo.processInfo.environment["ARK_CHECK_NAVIGATION"] == "1" {
            exit(await checkNavigation(window, browser: browser) ? 0 : 1)
        }
        if let raw = ProcessInfo.processInfo.environment["ARK_CHECK_RESOURCES"], let port = UInt16(raw) {
            exit(await checkResources(browser, port: port) ? 0 : 1)
        }
        if let raw = ProcessInfo.processInfo.environment["ARK_CHECK_TAB_PRESENTATION"], let port = UInt16(raw) {
            exit(await checkTabPresentation(window, browser: browser, layout: layout, port: port) ? 0 : 1)
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_CHECK_RECOVERY"] {
            let passed = await checkRecovery(window, browser: browser, layout: layout, floating: mode == "floating")
            exit(passed ? 0 : 1)
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_CHECK_PANE_EDIT"] {
            let passed = await checkPaneEditing(window, browser: browser, layout: layout, floating: mode == "floating")
            exit(passed ? 0 : 1)
        }
        if ProcessInfo.processInfo.environment["ARK_CHECK_TAB_MENUS"] == "1" {
            let passed = checkTabMenus(browser, layout: layout)
            guard passed else { exit(1) }
            exit(await checkMenuBar(browser, layout: layout) ? 0 : 1)
        }
        if let raw = ProcessInfo.processInfo.environment["ARK_CHECK_STORAGE"], let port = UInt16(raw) {
            let downloads = await checkDownloads(window, browser: browser, layout: layout, port: port)
            if ProcessInfo.processInfo.environment["ARK_CHECK_RELAUNCH"] == "1" { exit(downloads ? 0 : 1) }
            let storage = await checkStorage(window, browser: browser, layout: layout)
            exit(downloads && storage ? 0 : 1)
        }
        let foldersOnly = ProcessInfo.processInfo.environment["ARK_CHECK_SPLIT_FOLDERS"]
        if let mode = foldersOnly ?? ProcessInfo.processInfo.environment["ARK_CHECK_SPLIT_MEDIA"] {
            let passed = await checkSplitAndMedia(window, browser: browser, layout: layout,
                                                 floating: mode == "floating", includeMedia: foldersOnly == nil)
            exit(passed ? 0 : 1)
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_CHECK_BOOKMARK_TABS"] {
            let passed = await checkBookmarkTabs(window, browser: browser, layout: layout, floating: mode == "floating")
            exit(passed ? 0 : 1)
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_CHECK_SPACE_DISMISS"] {
            let passed = await checkSpaceDismissal(window, browser: browser, layout: layout, floating: mode == "floating")
            exit(passed ? 0 : 1)
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_CHECK_HORIZONTAL_SIDEBAR"] {
            let passed = await checkHorizontalSidebar(window, browser: browser, layout: layout, floating: mode == "floating")
            exit(passed ? 0 : 1)
        }
        if ProcessInfo.processInfo.environment["ARK_CHECK_COMMAND_GLASS"] == "1" {
            let passed = await checkCommandGlass(window, browser: browser)
            exit(passed ? 0 : 1)
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_CHECK_PAGE_HEADERS"] {
            let passed = await checkPageHeaders(window, browser: browser, layout: layout, floating: mode == "floating")
            exit(passed ? 0 : 1)
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_CHECK_SITE_CONTROLS"] {
            let passed = await checkSiteControls(window, browser: browser, layout: layout, floating: mode == "floating")
            exit(passed ? 0 : 1)
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_CHECK_HORIZONTAL_TABS"] {
            let passed = await checkHorizontalTabs(window, browser: browser, layout: layout, floating: mode == "floating")
            exit(passed ? 0 : 1)
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_CHECK_TOOLTIPS"] {
            let passed = await checkTooltips(window, browser: browser, floating: mode == "floating")
            exit(passed ? 0 : 1)
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_CHECK_SPACE_SWITCHER"] {
            let passed = await checkSpaceSwitcher(window, browser: browser, layout: layout, floating: mode == "floating")
            exit(passed ? 0 : 1)
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_CHECK_SIDEBAR_MEDIA"] {
            let passed = await checkSidebarMedia(window, browser: browser, floating: mode == "floating")
            exit(passed ? 0 : 1)
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_CHECK_COLLAPSED_FOLDER"] {
            let passed = await checkCollapsedFolder(window, browser: browser, right: layout == "right", floating: mode == "floating")
            exit(passed ? 0 : 1)
        }
        if ProcessInfo.processInfo.environment["ARK_CHECK_FOCUSED_TAB_RETURN"] == "1" {
            let passed = await checkFocusedTabReturn(window, browser: browser)
            exit(passed ? 0 : 1)
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_CHECK_SPACE_SWIPE"] {
            let passed = await checkSpaceSwipe(window, browser: browser, right: layout == "right", floating: mode == "floating")
            exit(passed ? 0 : 1)
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_CHECK_SPACE_HOVER"] {
            let passed = await checkSpaceHover(window, browser: browser, right: layout == "right", floating: mode == "floating")
            exit(passed ? 0 : 1)
        }
        if ProcessInfo.processInfo.environment["ARK_CHECK_HOVER_SPLIT"] == "1" {
            let passed = await checkSplitCloses(window, browser: browser, right: layout == "right")
            exit(passed ? 0 : 1)
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_CHECK_FULLSCREEN_CONTROLS"] {
            let passed = await checkWindowControls(window, browser: browser, layout: layout, floating: mode == "floating")
            exit(passed ? 0 : 1)
        }
        let right = layout == "right"
        if ProcessInfo.processInfo.environment["ARK_CHECK_HOVER_FOLDER"] == "1" {
            let passed = await checkFolderPinHover(window, browser: browser, right: right)
            exit(passed ? 0 : 1)
        }
        if ProcessInfo.processInfo.environment["ARK_CHECK_HOVER_CLOSE"] == "1" {
            // Closing the last tab may close the entire window. Keep another
            // tab open so we can verify the sidebar retracts after both clicks.
            let control = browser.newTab(url: URL(string: "about:blank#control"))
            let first = browser.newTab(url: URL(string: "about:blank#first"))
            let second = browser.newTab(url: URL(string: "about:blank#second"))
            await pause(1)
            if browser.isSidebarDocked { browser.toggleSidebar(); await pause(1) }
            for expected in [second, first] {
                let passed = await checkEdgeHover(window, browser: browser, right: right) {
                    guard let dragging = browser.sidebarDragging,
                          let row = dragging.rowFrames[expected.id], let content = window.contentView else { return false }
                    let point = NSPoint(x: dragging.originInWindow.x + row.maxX - 17,
                                        y: content.bounds.height - dragging.originInWindow.y - row.midY)
                    guard browser.currentTab?.id == expected.id else { note("Unexpected active Today tab"); return false }
                    save(window, expected.id == second.id ? "first-reveal" : "second-reveal")
                    await Self.clickHoverAction(window, point: point)
                    guard browser.currentSpace.today.contains(where: { $0 === expected }) else {
                        note("An unhovered close button took the click"); return false
                    }
                    guard let primary = NSScreen.screens.first else { return false }
                    let screenPoint = window.convertPoint(toScreen: point)
                    let target = CGPoint(x: screenPoint.x, y: primary.frame.maxY - screenPoint.y)
                    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target,
                            mouseButton: .left)?.post(tap: .cghidEventTap)
                    await pause(0.35)
                    await Self.clickHoverAction(window, point: point)
                    let closed = !browser.currentSpace.today.contains { $0.id == expected.id }
                    note("\(layout) close selected Today tab after hovering its row: \(closed)")
                    return closed
                }
                guard passed, browser.currentSpace.today.contains(where: { $0 === control }) else {
                    note("FAIL \(layout) hover dismissal or unrelated tab lost")
                    exit(1)
                }
            }
            exit(0)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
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
        guard let header = probe(in: panel),
              let index = browser.library.workbench.panelTools.firstIndex(where: { $0.id == "downloads" }), browser.library.workbench.panelTools.indices.contains(index + 1) else { note("Missing Downloads or next tool"); exit(1) }
        func send(_ p: HorizontalSwipeArea.Probe, _ phase: NSEvent.Phase, _ dx: CGFloat, inside: Bool = true) {
            LayoutSwipeEvent.send(to: p, phase: phase, dx: dx, inside: inside)
        }
        send(header, .began, 0, inside: false)
        send(header, .changed, -65)
        guard browser.panel == "downloads" else { exit(1) }
        send(header, .began, 0)
        send(header, .changed, -65)
        send(header, .changed, -65)
        guard browser.panel == browser.library.workbench.panelTools[index + 1].id,
              browser.currentSpace.id == originalSpace else { exit(1) }
        send(header, .began, 0)
        send(header, .changed, 65)
        guard browser.panel == "downloads" else { exit(1) }
        for (edge, delta) in [(browser.library.workbench.panelTools.first, CGFloat(65)),
                              (browser.library.workbench.panelTools.last, CGFloat(-65))] {
            guard let edge else { exit(1) }
            browser.showPanel(edge.id)
            send(header, .began, 0)
            send(header, .changed, delta)
            guard browser.panel == edge.id else { exit(1) }
        }
        browser.showPanel("downloads")
        if horizontal { browser.selectAdjacentSpace(1) }
        else {
            guard let side = probe(in: sidebar) else { exit(1) }
            send(side, .began, 0)
            send(side, .changed, -side.bounds.width * 0.7)
            send(side, .ended, 0)
        }
        await pause(1)
        guard browser.currentSpace.id != originalSpace, browser.panel == "downloads" else { note("Space switch changed Downloads"); exit(1) }
        browser.showPanel("notes")
        await pause(1)
        checkPlacement(open: true)
        browser.selectAdjacentSpace(-1)
        await pause(1)
        guard browser.currentSpace.id == originalSpace, browser.panel == "notes" else { exit(1) }
        checkPlacement(open: true)
        browser.panel = nil
        await pause(1)
        browser.selectAdjacentSpace(1)
        await pause(1)
        guard browser.panel == nil else { note("Space switch reopened Tools"); exit(1) }
        checkPlacement(open: false)
        if horizontal { exit(0) }
        // Switching Spaces from the overlay must keep its controls under the pointer.
        browser.toggleSidebar()
        await pause(1)
        let hiddenPageWidth = page.frame.width
        var edgeHoverPassed = true
        if ProcessInfo.processInfo.environment["ARK_CHECK_EDGE_HOVER"] == "1" {
            let passed = await checkEdgeHover(window, browser: browser, right: right)
            note("Pointer edge reveal and dismissal on \(layout): \(passed)")
            edgeHoverPassed = passed
        }
        browser.sidebarRevealHoldUntil = .now.addingTimeInterval(6)
        browser.isSidebarPeeking = true
        await pause(0.5)
        guard let content = window.contentView, let floating = probe(in: content),
              let startSpace = browser.shownSpaces.first(where: { $0.id == originalSpace }),
              let icon = browser.sidebarDragging?.spaceFrames[startSpace.id] else {
            note("Missing floating sidebar or Space icon"); exit(1)
        }
        let floatFrame = floating.convert(floating.bounds, to: nil)
        let iconPoint = NSPoint(x: floatFrame.minX + icon.midX, y: floatFrame.maxY - icon.midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: iconPoint, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        await pause(0.4)
        guard browser.currentSpace.id == originalSpace, browser.isSidebarPeeking else { note("Floating Space icon failed"); exit(1) }
        send(floating, .began, 0)
        send(floating, .changed, -floating.bounds.width * 0.7)
        send(floating, .ended, 0)
        await pause(0.4)
        guard browser.currentSpace.id != originalSpace, browser.isSidebarPeeking,
              abs(page.frame.width - hiddenPageWidth) <= 1 else { note("Floating swipe failed"); exit(1) }
        let width = browser.sidebarWidth
        let amount: CGFloat = width > 320 ? -32 : 32
        let edge = NSPoint(x: right ? floatFrame.minX + 2 : floatFrame.maxX - 2, y: floatFrame.midY)
        // The floating handle receives ordinary down/drag/up events. Only a
        // docked NSSplitView runs a nested tracking loop inside mouseDown.
        let target = content.hitTest(content.superview?.convert(edge, from: nil) ?? edge)
        note("Floating divider hit: \(target.map { String(describing: type(of: $0)) } ?? "none")")
        for (step, type) in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseDragged, .leftMouseUp].enumerated() {
            let dx = CGFloat(min(2, step)) * (right ? -amount : amount) / 2
            let point = NSPoint(x: edge.x + dx, y: edge.y)
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil,
                                                 eventNumber: step, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            else { exit(1) }
            NSApp.postEvent(event, atStart: false)
            await pause(0.09)
        }
        await pause(0.4)
        guard abs(browser.sidebarWidth - width - amount) <= 1, abs(page.frame.width - hiddenPageWidth) <= 1 else {
            note("Floating resize failed: expected \(width + amount), got \(browser.sidebarWidth)"); exit(1)
        }
        browser.toggleSidebar()
        await pause(1)
        guard !browser.isSidebarPeeking, abs(sidebar.frame.width - browser.sidebarWidth) <= 1 else { note("Docked width mismatch"); exit(1) }
        let divider = NSPoint(x: dividerX(split, for: sidebarIndex), y: split.bounds.midY)
        if let doubleClick = NSEvent.mouseEvent(with: .leftMouseDown, location: split.convert(divider, to: nil),
                                                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, eventNumber: 0, clickCount: 2, pressure: 1) {
            if let release = NSEvent.mouseEvent(with: .leftMouseUp, location: doubleClick.locationInWindow, modifierFlags: [],
                                                timestamp: doubleClick.timestamp + 0.01, windowNumber: window.windowNumber,
                                                context: nil, eventNumber: 0, clickCount: 2, pressure: 0) {
                NSApp.postEvent(release, atStart: false)
            }
            window.sendEvent(doubleClick)
        }
        await pause(0.2)
        guard abs(sidebar.frame.width - Sidebar.defaultWidth) <= 1,
              abs(browser.sidebarWidth - Sidebar.defaultWidth) <= 1 else { note("Divider width reset failed"); exit(1) }
        note("Floating icon, swipe, resize and dock passed on \(layout)")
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
        exit(edgeHoverPassed ? 0 : 1)
    }

    private func checkWindowControls(_ window: NSWindow, browser: Browser, layout: String, floating: Bool) async -> Bool {
        guard let screen = NSScreen.screens.first, let original = CGEvent(source: nil)?.location,
              let content = window.contentView else { return false }
        let accepted = window.acceptsMouseMovedEvents
        defer {
            CGWarpMouseCursorPosition(original)
            window.acceptsMouseMovedEvents = accepted
        }
        if browser.intro != nil { browser.skipIntro() }
        if browser.isSidebarDocked == floating { browser.toggleSidebar() }
        let normal = browser.newTab(url: URL(string: "https://example.org/#normal"))
        let developer = browser.newTab(url: URL(string: "https://example.com/#developer"))
        let second = browser.newTab(url: URL(string: "https://example.com/#second"))
        let first = browser.newTab(url: URL(string: "https://example.org/#first"))
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.acceptsMouseMovedEvents = true
        // A new tab's URL is set asynchronously by WebKit. Developer mode is keyed by host.
        for _ in 0..<80 {
            if [normal, developer, first, second].allSatisfy({ $0.url?.host != nil }) { break }
            await pause(0.1)
        }
        browser.select(developer)
        if !browser.developerModeForCurrentSite { browser.toggleDeveloperModeForCurrentSite() }
        browser.select(first)
        browser.splitWith(second)
        // WindowSizing places the window asynchronously. Size the fixture after that pass,
        // clear of changes to the Dock's height as each QA app launches.
        await pause(0.5)
        window.setFrame(screen.visibleFrame.insetBy(dx: 36, dy: 36), display: true)
        await pause(0.5)
        let horizontal = layout == "top" || layout == "bottom"
        let right = layout == "right", bottom = layout == "bottom"
        func groups(in view: NSView) -> [WindowButtonsView] {
            guard !view.isHiddenOrHasHiddenAncestor, view.alphaValue > 0, !view.visibleRect.isEmpty else { return [] }
            if let group = view as? WindowButtonsView { return [group] }
            return view.subviews.flatMap { groups(in: $0) }
        }
        func frame(_ view: NSView) -> CGRect { view.convert(view.bounds, to: nil) }
        func developerIcon() -> CGRect? {
            anchor(horizontal ? "Open Site Controls" : "Open Sidebar Site Controls", in: content).map(frame)
        }
        // Measure all four insets against the live content bounds. A display resize should
        // resize the page by exactly the same amount and must never introduce a spacer.
        func pageInsets() -> EdgeInsets? {
            guard let card = browser.pageCardFrame() else { return nil }
            return EdgeInsets(top: card.minY, leading: card.minX, bottom: content.bounds.height - card.maxY,
                              trailing: content.bounds.width - card.maxX)
        }
        func focusFixture() async {
            // macOS may return focus to the previous app when switching desktops.
            guard !NSApp.isActive || !window.isKeyWindow else { return }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            await pause(0.5)
        }
        func move(_ x: CGFloat, _ y: CGFloat, dwell: Double = 0.6) async {
            let p = window.convertPoint(toScreen: CGPoint(x: x, y: y))
            let target = CGPoint(x: p.x, y: screen.frame.maxY - p.y)
            // Use the live pointer for both edge tracking and the system title bar.
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target,
                    mouseButton: .left)?.post(tap: .cghidEventTap)
            await pause(dwell)
        }
        func reveal() async {
            await focusFixture()
            let bounds = content.bounds
            // Approach from the page to cross the window's real tracking area.
            for offset: CGFloat in [16, 8, 4, 3] {
                let x = horizontal ? bounds.midX : (right ? bounds.maxX - offset : offset)
                let y = horizontal ? (bottom ? offset : bounds.maxY - offset) : bounds.midY
                await move(x, y, dwell: offset == 3 ? 0.6 : 0.04)
            }
        }
        func check(_ stage: String, revealed: Bool) async -> Bool {
            let full = browser.isFullScreen
            let bounds = content.bounds
            let region = CGRect(x: right ? bounds.maxX - 490 : 0, y: bottom ? 0 : bounds.maxY - 82, width: 490, height: 82)
            guard await capturePreview(window.convertToScreen(region), in: window, name: stage) != nil else { return false }
            let bar = horizontal ? anchor("Change Space", in: content) != nil : browser.isSidebarDocked || browser.isSidebarPeeking
            let visible = groups(in: content)
            let system = browser.titleBarButtons
            guard bar == revealed, visible.count == (revealed && !full ? 1 : 0),
                  system.count == 3, system.allSatisfy({ $0.isHidden != full }) else {
                let mouse = window.mouseLocationOutsideOfEventStream
                note("\(stage) bar=\(bar), groups=\(visible.count), title bar hidden=\(system.map(\.isHidden)), pointer=\(mouse), bounds=\(bounds), key=\(window.isKeyWindow), active=\(NSApp.isActive)")
                return false
            }
            if stage.hasSuffix("-buttons"), window.childWindows?.contains(where: {
                $0 is NSPanel && $0.isVisible && $0.ignoresMouseEvents
            }) == true {
                note("\(stage) tooltip appeared through window controls"); return false
            }
            let page = browser.splitDropPageFrame
            let topGap = PageCard.inset + (layout == "top" && !floating ? 42 : 0)
            let bottomGap = PageCard.inset + (bottom && !floating ? 42 : 0)
            guard abs(page.minY - topGap) < 1, abs(bounds.height - page.maxY - bottomGap) < 1 else {
                note("\(stage) unexpected gap \(page) in \(bounds)"); return false
            }
            guard let group = visible.first else { return true }
            let buttons = group.subviews.compactMap { $0 as? NSButton }
            let rects = buttons.map(frame)
            let row = rects.reduce(CGRect.null) { $0.union($1) }
            let edge = right ? bounds.maxX - row.maxX : row.minX
            let center = bottom ? row.midY : bounds.maxY - row.midY
            let neighbor = horizontal ? "Change Space" : (floating ? "Lock Sidebar" : "Hide Sidebar")
            guard buttons.count == 3, buttons.allSatisfy({ $0.isEnabled && !$0.isHidden && $0.window === window }),
                  rects == rects.sorted(by: { $0.minX < $1.minX }),
                  abs(edge - 12) <= 1, abs(center - 21) <= 1,
                  let action = anchor(neighbor, in: content),
                  abs(frame(action).midY - row.midY) <= 1, !row.intersects(frame(action)) else {
                note("\(stage) buttons=\(rects), \(neighbor)=\(String(describing: anchor(neighbor, in: content).map(frame)))")
                return false
            }
            return true
        }
        for stage in ["window", "fullscreen", "returned"] {
            let full = stage == "fullscreen"
            if window.styleMask.contains(.fullScreen) != full {
                if full {
                    if floating {
                        // Re-enter the same edge without changing tabs. The previous
                        // overlay may have covered the edge's last tracking area.
                        await reveal()
                        guard await check("window-repeat", revealed: true) else { return false }
                    }
                    guard let zoom = groups(in: content).first?.subviews.last as? NSButton else {
                        note("Missing green button at \(window.mouseLocationOutsideOfEventStream)"); return false
                    }
                    let center = frame(zoom)
                    await move(center.midX, center.midY)
                    guard zoom.window === window else { note("Lost green button on hover"); return false }
                    zoom.performClick(nil)
                } else { window.toggleFullScreen(nil) }
                for _ in 0..<50 where window.styleMask.contains(.fullScreen) != full || browser.isFullScreen != full {
                    await pause(0.2)
                }
                await pause(1.2)
            }
            guard browser.isFullScreen == full, window.styleMask.contains(.fullScreen) == full else {
                note("\(stage) failed to switch full screen"); return false
            }
            await focusFixture()
            let bounds = content.bounds
            await move(bounds.midX, bounds.midY)
            for (name, tab) in [("normal", normal), ("developer", developer), ("split", first)] {
                browser.select(tab)
                await pause(0.32)
                let label = stage + "-" + name
                guard browser.currentTab === tab, browser.developerModeForCurrentSite == (tab === developer),
                      browser.activeSplit?.tabs == (tab === first ? [first.id, second.id] : nil),
                      browser.showsPageToolbar == (tab !== normal) else {
                    note("\(label) invalid fixture: host=\(tab.url?.host ?? "none"), developer=\(browser.developerModeForCurrentSite), split=\(browser.activeSplit != nil)")
                    return false
                }
                guard await check(label, revealed: !floating) else { return false }
                guard let before = pageInsets() else { return false }
                let icon = developerIcon()
                if tab === developer && icon == nil { note("\(label) missing developer icon"); return false }
                if floating {
                    await reveal()
                    guard await check(label + "-hover", revealed: true), pageInsets() == before, developerIcon() == icon
                    else { note("\(label) reveal changed page or site control"); return false }
                }
                if !full {
                    await move(right ? bounds.maxX - 42 : 42, bottom ? 21 : bounds.maxY - 21)
                    guard await check(label + "-buttons", revealed: true) else { return false }
                }
                await move(bounds.midX, bounds.midY)
                if floating {
                    guard await check(label + "-hidden", revealed: false), developerIcon() == icon else { return false }
                }
                guard pageInsets() == before else {
                    note("\(label) page insets changed from \(before) to \(String(describing: pageInsets()))")
                    return false
                }
                note("PASS \(layout) \(label) floating=\(floating)")
            }
            if full {
                // Reveal the system title bar at the top edge of the display, above the app's safe area.
                guard let display = window.screen else { return false }
                let edge = window.convertPoint(fromScreen: CGPoint(x: window.frame.midX, y: display.frame.maxY))
                await move(edge.x, edge.y, dwell: 0.75)
                let buttons = browser.titleBarButtons
                // Wait for the system-owned drop-down's animation to reach the display.
                for _ in 0..<10 {
                    if let host = buttons.first?.window, let button = buttons.first,
                       display.frame.contains(host.convertToScreen(frame(button))) { break }
                    await pause(0.1)
                }
                let rects = buttons.compactMap { button in
                    button.window?.convertToScreen(button.convert(button.bounds, to: nil))
                }
                let group = rects.reduce(CGRect.null) { $0.union($1) }
                note("System title bar \(group) on \(display.frame) visible=\(buttons.map { $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor })")
                guard rects.count == 3, display.frame.contains(group), group.maxX < display.frame.minX + 100,
                      group.minY > display.frame.maxY - 100,
                      buttons.allSatisfy({ $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor }) else { return false }
                await move(bounds.midX, bounds.midY)
            }
        }
        return true
    }

    private func checkFocusedTabReturn(_ window: NSWindow, browser: Browser) async -> Bool {
        let url = directory.appending(path: "focused-input.html")
        let fixture = """
        <!doctype html><meta charset="utf-8"><title>Focused tab</title>
        <style>body{height:6000px}header{position:fixed;top:0}</style>
        <header><input id="draft"></header><script>window.documentToken = crypto.randomUUID()</script>
        """
        do {
            try fixture.write(to: url, atomically: true, encoding: .utf8)
            window.makeKeyAndOrderFront(nil)
            let other = browser.newTab(url: URL(string: "about:blank#other"))
            let source = browser.newTab(url: url)
            guard let web = browser.currentController?.page.view as? WKWebView else { return false }
            for _ in 0..<60 {
                if web.title == "Focused tab", !web.isLoading { break }
                await pause(0.1)
            }
            window.makeFirstResponder(web)
            _ = try await web.evaluateJavaScript("const draft = document.getElementById('draft'); draft.focus(); draft.value = 'unsent text';")
            let snapshot = "[documentToken, document.activeElement.id, draft.value, scrollY].join('|')"
            for offset in [780, 1560] {
                _ = try await web.evaluateJavaScript("window.scrollTo(0, \(offset))")
                await pause(0.2)
                let before = try await web.evaluateJavaScript(snapshot) as? String
                guard let before, before.hasSuffix("|draft|unsent text|\(offset)") else {
                    note("Could not establish a focused draft at \(offset) px"); return false
                }
                browser.select(other)
                await pause(0.5)
                browser.select(source)
                await pause(0.8)
                let after = try await web.evaluateJavaScript(snapshot) as? String
                guard after == before else { note("Focused tab return: \(before) -> \(after ?? "missing")"); return false }
                note("Retained the same document, focused draft and \(offset) px scroll position")
            }
            return true
        } catch {
            note("Focused tab fixture failed: \(error)"); return false
        }
    }

    /// Run with tools/check-mac-storage.py. Real WebKit downloads, isolated profile and paths.
    private func checkDownloads(_ window: NSWindow, browser: Browser, layout: String, port: UInt16) async -> Bool {
        let env = ProcessInfo.processInfo.environment
        let home = directory.appending(path: "home").path
        guard env["HOME"] == home, env["CFFIXED_USER_HOME"] == home,
              let screen = NSScreen.screens.first, let original = CGEvent(source: nil)?.location,
              let content = window.contentView else { return false }
        defer { CGWarpMouseCursorPosition(original) }
        func waitFor(_ test: () -> Bool) async -> Bool {
            for _ in 0..<70 {
                if test() { return true }
                await pause(0.1)
            }
            return test()
        }
        func move(_ point: CGPoint) {
            let target = CGPoint(x: point.x, y: screen.frame.maxY - point.y)
            CGWarpMouseCursorPosition(target)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target,
                    mouseButton: .left)?.postToPid(getpid())
        }
        if browser.intro != nil { browser.skipIntro() }
        let floating = env["ARK_QA_FLOATING"] == "1"
        if browser.isSidebarDocked == floating { browser.toggleSidebar() }
        let base = URL(string: "http://127.0.0.1:\(port)/\(layout)/")!
        browser.engine.downloadsDirectory = directory.appending(path: "received", directoryHint: .isDirectory)
        if env["ARK_CHECK_RELAUNCH"] == "1" {
            guard let saved = browser.downloads.first(where: { $0.filename == "stay.bin" }),
                  saved.status == .stopped, saved.canResume, saved.bytesReceived == 131072 else {
                note("Missing checkpoint after relaunch"); return false
            }
            saved.resume()
            guard await waitFor({ saved.status == .finished }), let file = saved.fileURL,
                  (try? Data(contentsOf: file)) == Data(repeating: 115, count: 524288) else {
                note("Relaunch resume failed: \(saved.status)"); return false
            }
            browser.library.saveDownloadHistory()
            note("PASS resumed from byte 131072 in a new Ark process with no original tab")
            return true
        }
        browser.newTab(url: base)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        guard await waitFor({ (browser.currentController?.page.view as? WKWebView)?.title == "Downloads QA" }),
              let web = browser.currentController?.page.view as? WKWebView else { note("Fixture page failed"); return false }
        if floating {
            let frame = window.frame
            move(CGPoint(x: layout == "right" ? frame.maxX - 2 : layout == "left" ? frame.minX + 2 : frame.midX,
                         y: layout == "top" ? frame.maxY - 2 : layout == "bottom" ? frame.minY + 2 : frame.midY))
        }
        await pause(0.8)
        guard let button = anchor("Command Palette", in: content) else { note("No command button"); return false }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        func start(_ name: String) async -> EngineDownload? {
            let before = browser.downloads.count
            _ = try? await web.evaluateJavaScript("var a=document.createElement('a'); a.href='\(name)'; a.download=''; document.body.append(a); a.click(); a.remove()")
            guard await waitFor({ browser.downloads.count > before }) else { note("No download: \(name)"); return nil }
            return browser.downloads.first
        }
        func containsPreview(_ view: NSView) -> Bool {
            view.identifier?.rawValue == "Ark.RecentDownloads" || view.subviews.contains(where: containsPreview)
        }
        func preview() -> NSWindow? {
            window.childWindows?.first { $0.isVisible && $0.contentView.map(containsPreview) == true }
        }
        func click(_ title: String, in owner: NSWindow) async -> Bool {
            guard let view = owner.contentView, let control = anchor(title, in: view) else {
                note("Missing \(title)"); return false
            }
            let p = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: nil)
            move(owner.convertPoint(toScreen: p))
            await pause(0.1)
            await Self.clickHoverAction(owner, point: p)
            return true
        }
        guard let one = await start("one"), await waitFor({ one.bytesReceived > 0 }) else {
            note("No progress on first transfer"); return false
        }
        move(CGPoint(x: rect.midX, y: rect.midY))
        guard await waitFor({ preview() != nil }), let popup = preview() else { note("No preview"); return false }
        move(CGPoint(x: popup.frame.midX, y: popup.frame.midY))
        await pause(0.25)
        guard await click("Stop Download", in: popup), await waitFor({ one.status == .stopped }),
              one.canResume, one.bytesReceived == 131072 else {
            note("Stop failed: \(one.status), \(one.bytesReceived), resume=\(one.canResume)"); return false
        }
        _ = await capturePreview(popup.frame.insetBy(dx: -6, dy: -6), in: window, name: "stopped")
        guard await click("Resume Download", in: popup),
              await waitFor({ one.bytesReceived > 131072 && one.status == .running }),
              one.filename == "report.bin", browser.downloads.count == 1 else {
            note("Resume failed: \(one.filename) \(one.status), \(one.bytesReceived)"); return false
        }
        note("PASS native Stop and Resume in the same row from byte 131072")
        guard let two = await start("two"), let unknown = await start("unknown"),
              await waitFor({ two.bytesReceived > 0 && unknown.bytesReceived > 0 }),
              two.filename == "report 2.bin", unknown.totalBytes < 0 else {
            note("Concurrent names or unknown length failed: \(browser.downloads.map { ($0.filename, $0.status, $0.bytesReceived, $0.totalBytes) })")
            return false
        }
        guard let cut = await start("cut"), await waitFor({ cut.status != .running }), case .failed = cut.status,
              cut.canResume, one.status == .running && two.status == .running && unknown.status == .running else {
            note("Interrupted transfer handling failed: \(browser.downloads.map { ($0.filename, $0.status) })"); return false
        }
        await pause(0.3)
        _ = await capturePreview(popup.frame.insetBy(dx: -6, dy: -6), in: window, name: "multiple")
        guard preview() === popup, await click("Show All Downloads", in: popup),
              browser.panel == "downloads", preview() == nil else { note("Show All failed"); return false }
        // The panel's toolbar appears before NSSplitView has finished sliding the rows into place.
        await pause(Motion.dockDuration + 0.1)
        guard await click("Resume Download", in: window), await waitFor({ cut.status == .finished }) else {
            _ = await capturePreview(window.frame, in: window, name: "failed-retry")
            note("Failed resume from Downloads: \(cut.status)"); return false
        }
        guard let error = await start("error"), await waitFor({ error.status != .running }), case .failed = error.status else {
            note("HTTP error appeared as a successful download"); return false
        }
        let hidden = EngineDownload(filename: "Private.bin", sourceURL: nil)
        hidden.isPrivate = true
        hidden.status = .finished
        hidden.fileURL = cut.fileURL
        browser.library.downloads.insert(hidden, at: 0)
        two.cancel()
        guard !browser.downloads.contains(where: { $0 === hidden }), two.status == .cancelled,
              one.status == .running, unknown.status == .running else { note("Isolation failed"); return false }
        let others = (0..<5).map { _ in EngineDownload(filename: "Extra", sourceURL: nil) }
        for other in others { other.status = .finished }
        let recent = SidebarCommandButton.recent(others + [one], isPrivate: false)
        guard recent.contains(where: { $0 === one }) else { note("Older active transfer hidden"); return false }
        let panel = window.frame.divided(atDistance: browser.panelWidth + 12,
                                         from: layout == "right" ? .minXEdge : .maxXEdge).slice
        await pause(0.25)
        _ = await capturePreview(panel, in: window, name: "downloads")
        _ = try? await URLSession.shared.data(from: base.appending(path: "release"))
        guard await waitFor({ one.status == .finished && unknown.status == .finished }),
              two.status == .cancelled, browser.downloads.count == 5,
              [one, unknown, cut].allSatisfy({ item in
                  guard let file = item.fileURL, let bytes = try? Data(contentsOf: file),
                        let byte = item.sourceURL?.lastPathComponent.utf8.first else { return false }
                  return bytes == Data(repeating: byte, count: 524288)
              }) else { note("File validation failed"); return false }
        guard let plain = await start("plain"), await waitFor({ plain.bytesReceived > 0 }) else { return false }
        plain.stop()
        guard await waitFor({ plain.status == .stopped }), !plain.canResume, plain.canRetry else {
            note("Unsupported server gave wrong action"); return false
        }
        plain.retry()
        guard await waitFor({ plain.status == .finished }), plain.filename == "plain.bin" else {
            note("Plain retry failed"); return false
        }
        guard let discard = await start("discard"), await waitFor({ discard.bytesReceived > 0 }) else { return false }
        discard.stop()
        guard await waitFor({ discard.canResume }) else { note("Discard sample did not pause"); return false }
        discard.cancel()
        guard discard.status == .cancelled && !discard.canResume else { return false }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: browser.engine.downloadsDirectory.path)) ?? []
        guard Set(files) == ["report.bin", "cut.bin", "unknown.bin", "plain.bin"] else { note("Unexpected partial files: \(files)"); return false }
        guard let stay = await start("stay"), await waitFor({ stay.bytesReceived == 131072 }) else { return false }
        stay.stop()
        guard await waitFor({ stay.canResume }) else { note("Relaunch sample did not pause"); return false }
        browser.library.saveDownloadHistory()
        let saved = directory.appending(path: "storage-fixture/downloads.json")
        guard let data = try? Data(contentsOf: saved), let json = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              json.count == 5, json.first?["checkpoint"] is String, !String(decoding: data, as: UTF8.self).contains("Private") else { note("Wrong history"); return false }
        note("PASS concurrent transfers, unknown length, interrupted connection, retry, HTTP 503, isolation and exact file bytes")
        _ = browser.library.openPrivateSpace()
        browser.library.closePrivateSpace()
        guard !browser.library.downloads.contains(where: \.isPrivate), browser.downloads.count == 8 else {
            note("Private rows leaked past the end of the session"); return false
        }
        return true
    }

    private func checkTabMenus(_ browser: Browser, layout: String) -> Bool {
        let library = browser.library
        let space = browser.currentSpace
        guard let folder = space.addPinFolder(named: "Menu QA") else { return false }
        var folderPins: [UUID] { space.pinned.filter { $0.pinFolderID == folder.id }.map(\.id) }
        let a = space.addBookmarkPin(url: URL(string: "https://example.com/a")!, title: "A", parent: folder.id)
        let b = space.addBookmarkPin(url: URL(string: "https://example.com/b")!, title: "B", parent: folder.id)
        let split = TabSplit(first: a.id, second: b.id, focused: b.id)
        browser.storeSplit(split, in: space)
        guard let members = browser.splitMembers(of: split, in: space),
              members.compactMap(browser.sidebarLink).map(\.path) == ["/a", "/b"],
              !SpaceLinkArchive.Link.isSafeWebURL(URL(string: "ark://library")!) else {
            note("Wrong split link order or internal URL shared"); return false
        }
        let guardBeforeTest = library.closeGuard
        library.closeGuard = { $0 !== b }
        library.archiveSplit(split, in: browser)
        library.closeGuard = guardBeforeTest
        guard folderPins == split.tabs else {
            note("A cancelled close changed the pinned split"); return false
        }
        browser.close(a)
        guard a.isPinned, a.pinFolderID == folder.id, b.isPinned else { note("Unload removed a pin"); return false }
        browser.storeSplit(split, in: space)
        library.archiveSplit(split, pane: b, in: browser)
        guard folderPins == [a.id], library.archive.first === b,
              !b.isPinned, browser.split(containing: a.id, in: space) == nil else {
            note("Archiving a pane changed its sibling"); return false
        }
        let c = space.addBookmarkPin(url: URL(string: "https://example.com/c")!, title: "C", parent: folder.id)
        let next = TabSplit(first: a.id, second: c.id, focused: a.id)
        browser.storeSplit(next, in: space)
        library.archiveSplit(split, in: browser)
        guard folderPins == next.tabs else { note("Stale split menu changed the new pair"); return false }
        library.archiveSplit(next, in: browser)
        guard library.archive.prefix(3).map(\.id) == [a.id, c.id, b.id], folderPins.isEmpty else {
            note("Split archive lost pane order"); return false
        }
        note("PASS \(layout) split links, close guard, unload, pane and group archiving, stale menu protection")
        return true
    }

    private func checkMenuBar(_ browser: Browser, layout: String) async -> Bool {
        guard let window = browser.nsWindow else { return false }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if browser.intro != nil { browser.skipIntro() }
        let first = URL(string: "https://example.com/#first")!
        let a = browser.library.insertTab(url: first, in: browser.currentSpace, for: browser, deferLoad: true)
        let b = browser.library.insertTab(url: URL(string: "https://example.com/#second"),
                                         in: browser.currentSpace, for: browser, deferLoad: true)
        browser.select(a)
        browser.addFavorite(url: first, title: "First")
        browser.splitWith(b)
        await pause(0.5)
        guard browser.activeSplit?.tabs == [a.id, b.id], browser.shareablePageLink?.fragment == "first" else {
            note("Wrong initial selection: \(browser.currentTab === a), \(browser.activeSplit != nil), \(browser.shareablePageLink?.fragment ?? "-")")
            return false
        }
        guard let bar = NSApp.mainMenu,
              bar.items.map(\.title).filter({ ["Spaces", "Tabs", "Archive"].contains($0) }) == ["Spaces", "Tabs", "Archive"],
              let file = bar.item(withTitle: "File")?.submenu, let view = bar.item(withTitle: "View")?.submenu,
              let tabs = bar.item(withTitle: "Tabs")?.submenu, let spaces = bar.item(withTitle: "Spaces")?.submenu
        else { note("Missing or misordered menu bar sections"); return false }
        func refresh(_ menu: NSMenu) {
            // SwiftUI builds the contents lazily when AppKit opens each top-level menu.
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
        }
        func enabled(_ menu: NSMenu, _ title: String) -> Bool {
            let matches = menu.items.filter { $0.title == title }
            return matches.count == 1 && matches.first?.isEnabled == true
        }
        for menu in [view, tabs, file, spaces] { refresh(menu) }
        let horizontal = layout == "top" || layout == "bottom"
        let disclosure = view.items.contains { $0.title.hasSuffix("Pinned Tabs") }
        guard disclosure != horizontal, enabled(view, "Add Split View"), enabled(view, "Close This Split Pane"),
              enabled(tabs, "New Folder…"), enabled(tabs, "Add Split to Favourites"),
              enabled(spaces, "Rename Space…"), enabled(file, "Share…") else {
            note("Window active: \(window.isKeyWindow). Enabled commands: \([tabs, view, file, spaces].map { $0.items.filter(\.isEnabled).map(\.title) })")
            return false
        }
        let other = browser.newTab(url: nil, select: false)
        browser.closeOtherTabs(than: a)
        guard browser.activeSplit?.tabs == [a.id, b.id], !browser.currentSpace.today.contains(where: { $0 === other })
        else { note("Close Other Tabs broke the current split"); return false }
        browser.toggleFavoriteForCurrentTab()
        browser.focusSplitPane(b)
        await pause(0.35)
        refresh(tabs)
        guard browser.shareablePageLink?.fragment == "second", enabled(tabs, "Remove Split from Favourites"),
              browser.isFavorite(first) else { note("Split favourite or focused link incorrect"); return false }
        let preview = URL(string: "https://example.com/#preview")!
        guard browser.previewLink(preview, from: b), browser.shareablePageLink == preview
        else { note("Share missed Peek"); return false }
        browser.closeGlance()
        guard browser.shareablePageLink?.fragment == "second" else { note("Stale Peek link"); return false }
        browser.openLibrary()
        await pause(0.4)
        refresh(file)
        refresh(view)
        guard browser.shareablePageLink == nil, file.item(withTitle: "Share…")?.isEnabled == false,
              view.item(withTitle: "Close This Split Pane")?.isEnabled == false else {
            note("Library kept page or split commands"); return false
        }
        note("PASS \(layout) native menus, focused pane, split favourite, Peek and internal page sharing")
        return true
    }

    private func checkStorage(_ window: NSWindow, browser: Browser, layout: String) async -> Bool {
        let library = browser.library
        let profile = browser.currentSpace.websiteProfileID
        let horizontal = ["top", "bottom"].contains(layout)
        let tools = library.workbench
        let active = tools.panelTools.map(\.id)
        guard active.contains("bookmarks") == horizontal, !horizontal || active.first == "bookmarks" else {
            note("Wrong default Bookmarks position: \(active)"); return false
        }
        tools.setEnabled("notes", true)
        tools.setEnabled("agents", true)
        let order = tools.panelTools.map(\.id)
        guard !horizontal || Array(order.prefix(4)) == ["notes", "agents", "bookmarks", "downloads"] else {
            note("Wrong full tool order: \(order)"); return false
        }
        let space = library.addSpace()
        space.name = "Design"
        space.websiteProfileID = profile
        let address = URL(string: "https://example.org/guide")!
        let before = space.addBookmarkPin(url: address, title: "Before", parent: nil)
        guard let parent = space.addPinFolder(named: "Reference"),
              let nested = space.addPinFolder(named: "Guides", inside: parent.id) else { return false }
        let a = space.addBookmarkPin(url: address, title: "Guide", parent: nested.id)
        let b = space.addBookmarkPin(url: address.appending(path: "2"), title: "Notes", parent: nested.id)
        let split = TabSplit(first: a.id, second: b.id, focused: b.id)
        browser.storeSplit(split, in: space)
        let ids = space.pinned.map(\.id)
        let folders = space.pinFolders
        library.deletePinFolder(parent.id, in: space)
        let trash = library.trash
        guard let item = trash.items(for: profile).first, trash.items(for: UUID()).isEmpty,
              space.pinFolders.isEmpty, space.pinned.map(\.id) == [before.id],
              !library.recentlyClosed.contains(where: { split.contains($0.id) }),
              !browser.archive.contains(where: { split.contains($0.id) }) else { note("Folder deletion leaked"); return false }
        let location = directory.appending(path: "storage-fixture/trash.json")
        let reread = LocalTrash(file: location)
        guard reread.items(for: profile).first?.id == item.id,
              browserRestore(item.id), space.pinned.map(\.id) == ids, space.pinFolders == folders,
              space.pinned.filter({ $0.pinFolderID == nested.id }).count == 2,
              browser.split(containing: a.id, in: space)?.tabs == split.tabs else { note("Folder restore failed"); return false }
        func browserRestore(_ id: UUID) -> Bool { library.restoreTrash(id, in: browser) }
        library.trashPinnedItem(space.pinned.filter { split.contains($0.id) })
        guard let pins = trash.items(for: profile).first, browserRestore(pins.id), space.pinned.map(\.id) == ids,
              browser.split(containing: a.id, in: space)?.tabs == split.tabs else { note("Split pin restore failed"); return false }
        library.deleteSpace(space)
        guard let deleted = trash.items(for: profile).first, browserRestore(deleted.id),
              let restored = browser.regularSpaces.first(where: { $0.id == space.id }), restored.pinFolders == folders,
              restored.pinned.map(\.id) == ids, browser.split(containing: b.id, in: restored)?.focused == b.id,
              !browserRestore(deleted.id) else { note("Space restore failed"); return false }
        note("PASS Bookmarks order, local Trash persistence, profile isolation, folder, pins, split and Space restore")
        library.addFavorite(url: address, title: "Guides", profileID: profile)
        guard let fav = browser.favorites.first(where: { $0.url == address }) else { return false }
        browser.removeFavorite(fav)
        guard let removed = trash.items(for: profile).first, browserRestore(removed.id),
              browser.favorites.contains(fav) else { note("Favourite recovery failed"); return false }
        browser.removeFavorite(fav)
        library.deleteSpace(restored)
        let url = URL(string: "https://example.org/activity")!
        let history = library.profileHistory.store(for: profile)
        await history.recordVisit(url: url, title: "Release notes", source: .link)
        await history.recordVisit(url: address, title: "Reading guide", source: .link)
        let closed = BrowserTab(url: url, title: "Release notes")
        browser.currentSpace.today.append(closed)
        _ = library.close(closed, archiveOnClose: true)
        let visits = await history.extensionHistory(matching: "", start: .distantPast, end: .distantFuture, limit: 100)
        let rows = ArchiveEvent.timeline(in: browser, visits: visits, filter: .all)
        guard rows.filter({ $0.id == .tab(closed.id) }).count == 1,
              !rows.contains(where: { $0.id == .visit(url) }),
              rows.contains(where: { $0.id == .visit(address) }),
              ArchiveEvent.timeline(in: browser, visits: visits, filter: .recent).contains(where: { $0.id == .tab(closed.id) }),
              ArchiveEvent.timeline(in: browser, visits: visits, filter: .visits).contains(where: { $0.id == .visit(url) }) else {
            note("Timeline did not deduplicate and filter"); return false
        }
        browser.showPanel("archive")
        await pause(0.8)
        let panel = window.frame.divided(atDistance: browser.panelWidth + 12,
                                        from: layout == "right" ? .minXEdge : .maxXEdge).slice
        _ = await capturePreview(panel, in: window, name: "archive")
        func segmented(_ view: NSView) -> NSSegmentedControl? {
            if let control = view as? NSSegmentedControl, control.segmentCount == 2, !control.visibleRect.isEmpty { return control }
            for child in view.subviews { if let match = segmented(child) { return match } }
            return nil
        }
        if let content = window.contentView, let picker = segmented(content) {
            let point = picker.convert(CGPoint(x: picker.bounds.width * 0.75, y: picker.bounds.midY), to: nil)
            await Self.clickHoverAction(window, point: point)
        } else {
            note("No native segmented control found"); return false
        }
        _ = await capturePreview(panel, in: window, name: "trash")
        guard let content = window.contentView, let restore = anchor("Restore", in: content) else {
            note("Trash controls missing"); return false
        }
        let count = trash.entries.count
        await Self.clickHoverAction(window, point: restore.convert(CGPoint(x: restore.bounds.midX, y: restore.bounds.midY), to: nil))
        guard trash.entries.count == count - 1 else { note("Restore click failed"); return false }
        let other = UUID()
        guard trash.insert(.favorite(fav), title: fav.siteName, profile: other),
              trash.remove(Set(trash.entries.map(\.id)), profile: profile),
              trash.items(for: profile).isEmpty, trash.items(for: other).count == 1 else { note("Wrong profile emptied"); return false }
        trash.purgeExpired(now: Date.now.addingTimeInterval(31 * 86400))
        guard trash.entries.isEmpty, LocalTrash(file: location).entries.isEmpty else { note("Expiry failed"); return false }
        let elsewhere = BrowserTab(url: url, title: "Other profile")
        elsewhere.websiteSessionProfileID = other
        library.archive.append(elsewhere)
        guard browser.hasClosedTabsInProfile else { note("Closed tab missing"); return false }
        library.clearArchive(profileID: profile)
        let kept = await history.extensionHistory(matching: "", start: .distantPast, end: .distantFuture, limit: 100)
        guard !browser.hasClosedTabsInProfile, library.archive.contains(where: { $0 === elsewhere }),
              kept.contains(where: { $0.url == url }) else { note("Clear Closed Tabs crossed profile or history boundary"); return false }
        note("PASS timeline, history filter, Trash controls, favourite recovery, permanent removal and expiry")
        return true
    }

    private func sendEscape(to window: NSWindow) {
        if let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
            NSApp.postEvent(key, atStart: true)
        }
    }

    private func anchor(_ title: String, in view: NSView) -> NSView? {
        if let id = view.identifier?.rawValue, id == "VxTooltip." + title || id == "SpaceAction." + title,
           !view.visibleRect.isEmpty,
           !view.isHiddenOrHasHiddenAncestor { return view }
        for child in view.subviews {
            if let found = anchor(title, in: child) { return found }
        }
        return nil
    }

    /// Exercise real tracking areas without moving the system pointer.
    private func track(_ view: NSView, _ type: NSEvent.EventType) {
        guard let window = view.window else { return }
        let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        guard let event = NSEvent.enterExitEvent(with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil) else { return }
        if type == .mouseEntered { view.mouseEntered(with: event) } else { view.mouseExited(with: event) }
    }

    /// Run once per appearance with HOME and CFFIXED_USER_HOME set to ARK_COLUMNS_CHECK/home.
    /// Capture the composited window so the page behind the glass is part of the test.
    private func checkCommandGlass(_ window: NSWindow, browser: Browser) async -> Bool {
        let home = directory.appending(path: "home").path
        guard ["HOME", "CFFIXED_USER_HOME"].allSatisfy({ ProcessInfo.processInfo.environment[$0] == home })
        else { note("Command bar fixtures require an isolated home at \(home)"); return false }
        if browser.intro != nil { browser.skipIntro() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let favorites = ["Atlas", "Paper", "Studio", "Library"]
        for name in favorites {
            let url = URL(string: "https://\(name.lowercased()).test/")!
            browser.addFavorite(url: url, title: name)
            let tab = browser.library.insertTab(url: url.appending(path: "notes"), in: browser.currentSpace,
                                                for: browser, deferLoad: true)
            tab.title = "\(name) notes"
        }
        for (page, color) in [("white", "#fff"), ("dark", "#090909")] {
            let url = directory.appending(path: "\(page).html")
            let html = "<!doctype html><title>\(page)</title><style>html{background:\(color)}</style>"
            do { try html.write(to: url, atomically: true, encoding: .utf8) }
            catch { note("Page fixture failed: \(error)"); return false }
            browser.newTab(url: url)
            guard let web = browser.currentController?.page.view as? WKWebView else { return false }
            for _ in 0..<60 where web.title != page || web.isLoading { await pause(0.1) }
            guard web.title == page, !web.isLoading else { note("Failed to load \(page)"); return false }
            let region = CGRect(x: window.frame.midX - 360, y: window.frame.maxY - 740, width: 720, height: 690)
            for (mode, name) in [(CommandBarMode.newTab, "new"), (.editCurrent, "address"), (.commands, "commands")] {
                browser.showCommandBar(mode)
                await pause(0.65)
                guard let editor = window.firstResponder as? NSTextView, editor === browser.commandField?.currentEditor()
                else { note("Missing focused editor in \(name)"); return false }
                if mode == .editCurrent {
                    guard editor.string == browser.currentAddress?.absoluteString,
                          editor.selectedRange() == NSRange(location: 0, length: (editor.string as NSString).length)
                    else { note("Address was not fully selected"); return false }
                }
                guard await capturePreview(region, in: window, name: "\(page)-\(name)") != nil else { return false }
                if mode == .newTab {
                    editor.insertText("atlas", replacementRange: editor.selectedRange())
                    await pause(0.5)
                    editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
                    await pause(0.2)
                    guard editor.string.lowercased().hasPrefix("atlas"), window.firstResponder === editor,
                          await capturePreview(region, in: window, name: "\(page)-typed") != nil else { return false }
                }
                sendEscape(to: window)
                await pause(0.3)
                guard browser.commandBar == nil else { note("Escape failed in \(name)"); return false }
                note("\(page) \(name) focus, capture and dismissal PASS")
            }
        }
        // The favourites must be immediately keyboard-accessible before typing.
        browser.showCommandBar(.newTab)
        await pause(0.5)
        guard let index = browser.sortedFavorites.firstIndex(where: { $0.url.host == "atlas.test" }),
              let editor = browser.commandField?.currentEditor() as? NSTextView else { return false }
        let expected = browser.sortedFavorites[index].id
        editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
        for _ in 0..<index { editor.doCommand(by: #selector(NSResponder.moveRight(_:))) }
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await pause(0.3)
        guard browser.commandBar == nil, browser.currentTab?.favoriteID == expected
        else { note("Could not open the chosen favourite with the keyboard"); return false }
        note("Keyboard favourite selection PASS")
        return true
    }

    private func checkPageHeaders(_ window: NSWindow, browser: Browser, layout: String, floating: Bool) async -> Bool {
        guard let content = window.contentView else { return false }
        if browser.intro != nil { browser.skipIntro() }
        if browser.isSidebarDocked == floating { browser.toggleSidebar() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let blank = browser.newTab(url: nil)
        await pause(0.7)
        // A transparent spacer would still reduce the page area even without any buttons.
        let available = browser.splitDropPageFrame.height
        func checkHeight(_ header: Bool, _ name: String) -> Bool {
            let height = browser.pageCardFrame()?.height ?? 0
            let expected = header ? (UserDefaults.standard.bool(forKey: "ark.panes.compact") ? 26.0 : 34.0) : 0
            let ok = available > 0 && browser.showsPageToolbar == header && abs(available - height - expected) < 1
            note("\(layout) \(floating ? "floating" : "docked") \(name) \(ok ? "PASS" : "FAIL") page=\(height)/\(available)")
            return ok
        }
        guard checkHeight(false, "New Tab") else { return false }
        browser.newTab(url: URL(string: "https://example.com/#header-check"))
        await pause(0.5)
        browser.revealCurrentTab()
        await pause(0.45)
        guard checkHeight(false, "regular page"), let domain = anchor("example.com", in: content) else {
            note("Missing domain hint on regular tab"); return false
        }
        track(domain, .mouseEntered)
        await pause(0.7)
        guard let panel = window.childWindows?.first(where: { $0 is NSPanel && $0.ignoresMouseEvents && $0.isVisible }) else {
            note("Domain hover did not present a hint"); return false
        }
        let rect = window.convertToScreen(domain.convert(domain.bounds, to: nil))
        _ = await capturePreview(rect.union(panel.frame).insetBy(dx: -8, dy: -8), in: window, name: "domain")
        track(domain, .mouseExited)
        browser.perform(.toolbar)
        await pause(0.25)
        guard checkHeight(true, "Show Toolbar") else { return false }
        browser.perform(.toolbar)
        await pause(0.25)
        guard checkHeight(false, "Hide Toolbar") else { return false }
        browser.toggleDeveloperModeForCurrentSite()
        await pause(0.3)
        guard checkHeight(true, "Developer Mode"), anchor("Toggle Console", in: content) != nil else { return false }
        browser.toggleDeveloperModeForCurrentSite()
        await pause(0.25)
        guard checkHeight(false, "exit Developer Mode") else { return false }
        browser.splitWith(blank)
        await pause(0.4)
        guard browser.activeSplit != nil, browser.showsPageToolbar, anchor("Remove from Split View", in: content) != nil
        else { note("Missing split header"); return false }
        browser.separateSplit()
        await pause(0.3)
        return checkHeight(false, "exit Split View")
    }

    /// AppKit pointer events in the browser's top-left window coordinates.
    @MainActor private struct CheckPointer {
        let window: NSWindow
        let screen: NSScreen
        let bounds: CGRect
        let browser: Browser
        let check: ColumnsCheck

        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) {
            let location = CGPoint(x: point.x, y: bounds.maxY - point.y)
            if type == .mouseMoved {
                let p = window.convertPoint(toScreen: location)
                let target = CGPoint(x: p.x, y: screen.frame.maxY - p.y)
                CGWarpMouseCursorPosition(target)
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target,
                        mouseButton: .left)?.postToPid(getpid())
            } else if let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        func drag(_ start: CGPoint, to end: CGPoint) async {
            mouse(.mouseMoved, start)
            await check.pause(0.12)
            mouse(.leftMouseDown, start)
            await check.pause(0.06)
            for i in 1...22 {
                await check.pause(0.018)
                let t = CGFloat(i) / 22
                mouse(.leftMouseDragged, CGPoint(x: start.x + t * (end.x - start.x), y: start.y + t * (end.y - start.y)))
            }
            await check.pause(0.12)
            if let side = browser.horizontalTabDrag.pinPanel ?? browser.sidebarDragging {
                check.note("Sidebar drag \(start) → \(end), target \(String(describing: side.target))")
            }
            mouse(.leftMouseUp, end)
            await check.pause(0.45)
        }
    }

    /// Only used with the disposable library created by tools/check-tab-presentation.py.
    private func checkResources(_ browser: Browser, port: UInt16) async -> Bool {
        let library = browser.library
        let file = directory.appending(path: "resources/state.json")
        let pins = 5_000
        let base = URL(string: "http://127.0.0.1:\(port)")!
        if ProcessInfo.processInfo.environment["ARK_CHECK_RELAUNCH"] == "1" {
            guard let stored = library.spaces.first(where: { $0.name == "Saved edit" }),
                  stored.pinned.count == pins, stored.pinned.last?.customTitle == "Saved on quit"
            else { note("FAIL saved session"); return false }
            note("PASS restored \(pins) pins and final edit")
            return true
        }
        guard library.persistsSession, !FileManager.default.fileExists(atPath: file.path),
              let tls = ProcessInfo.processInfo.environment["ARK_CHECK_TLS_PORT"].flatMap(UInt16.init)
        else { return false }
        if browser.intro != nil { browser.skipIntro() }
        let original = browser.currentSpace
        let fixture = library.addSpace()
        browser.selectSpace(original)
        let padding = String(repeating: "a", count: 1180)
        fixture.pinned = (0..<pins).map {
            BrowserTab(url: base.appending(path: "pin-\($0)"), title: "\($0) \(padding)", isPinned: true)
        }
        guard library.saveNow(sync: false) else { return false }
        func fileID() -> UInt64? {
            let attrs = try? FileManager.default.attributesOfItem(atPath: file.path)
            return (attrs?[.systemFileNumber] as? NSNumber)?.uint64Value
        }
        guard var previous = fileID() else { return false }
        var redundant = 0
        for _ in 0..<3 {
            library.scheduleSave()
            await library.waitForAutosaveForDebugCheck()
            guard let current = fileID() else { return false }
            if current != previous { redundant += 1 }
            previous = current
        }
        fixture.name = "Saved edit"
        library.scheduleSave()
        await library.waitForAutosaveForDebugCheck()
        guard fileID() != previous, let bytes = try? Data(contentsOf: file),
              let snap = try? JSONDecoder().decode(BrowserSnapshot.self, from: bytes),
              snap.spaces.contains(where: { $0.name == "Saved edit" && $0.pinned.count == pins })
        else { note("FAIL changed autosave"); return false }
        note("SNAPSHOT bytes=\(bytes.count) redundant=\(redundant) changed=1")
        let invalid = browser.newTab(url: URL(string: "https://127.0.0.1:\(tls)/red")!)
        for _ in 0..<100 where invalid.loadError == nil { await pause(0.1) }
        guard invalid.loadError?.certificateFingerprint != nil else { note("FAIL TLS rejection"); return false }
        note("PASS untrusted TLS rejected with certificate details")

        func page(_ path: String) async -> BrowserTab? {
            let tab = browser.newTab(url: base.appending(path: path))
            for _ in 0..<80 {
                if let view = library.existingController(for: tab)?.page.view as? WKWebView,
                   view.window != nil, !view.isLoading, view.title == "Blue" { return tab }
                await pause(0.1)
            }
            return nil
        }
        guard let idle = await page("blue"), let draft = await page("blue"),
              let playing = await page("blue"), let active = await page("blue") else {
            note("FAIL loading pressure fixture"); return false
        }
        let now = Date()
        for tab in [idle, draft, playing, active] { tab.lastActive = now.addingTimeInterval(-120) }
        library.existingController(for: draft)?.page.state.hasUnsavedInput = true
        library.existingController(for: playing)?.page.state.isPlayingMedia = true
        await library.handleMemoryPressure(.warning)
        await pause(0.6)
        note("PRESSURE idleReleased=\(!idle.hasLiveMacPage) visible=\(active.hasLiveMacPage) draft=\(draft.hasLiveMacPage) media=\(playing.hasLiveMacPage)")
        await library.handleMemoryPressure(.critical)
        await pause(0.6)
        guard active.hasLiveMacPage, draft.hasLiveMacPage, !idle.hasLiveMacPage else {
            note("FAIL critical pressure"); return false
        }
        note("CRITICAL media=\(playing.hasLiveMacPage)")
        await library.handleMemoryPressure(.normal)
        browser.select(idle)
        for _ in 0..<80 {
            if let web = library.existingController(for: idle)?.page.view as? WKWebView,
               web.window != nil, !web.isLoading, web.title == "Blue" {
                fixture.pinned.last?.customTitle = "Saved on quit"
                library.scheduleSave()
                guard library.saveNow(sync: false) else { return false }
                note("PASS restored idle tab and flushed pending edit")
                return true
            }
            await pause(0.1)
        }
        note("FAIL idle tab recovery")
        return false
    }

    /// Run with tools/check-tab-presentation.py. A loaded tab can still be detached
    /// from the window, so check both view ownership and the composited pixels.
    private func checkTabPresentation(_ window: NSWindow, browser: Browser, layout: String, port: UInt16) async -> Bool {
        guard !browser.library.persistsSession, let screen = NSScreen.screens.first,
              let content = window.contentView, let original = CGEvent(source: nil)?.location else { return false }
        defer { CGWarpMouseCursorPosition(original) }
        if browser.intro != nil { browser.skipIntro() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.acceptsMouseMovedEvents = true
        await pause(0.5)
        window.setFrame(screen.visibleFrame.insetBy(dx: 36, dy: 36), display: true)
        let horizontal = layout == "top" || layout == "bottom"
        let space = browser.library.addSpace()
        browser.selectSpace(space)
        let base = URL(string: "http://127.0.0.1:\(port)")!
        let blue = browser.newTab(url: base.appending(path: "blue"), in: space)
        let red = browser.newTab(url: base.appending(path: "red"), in: space)

        func key(_ code: CGKeyCode, _ flags: CGEventFlags) {
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
                event?.flags = flags
                event?.postToPid(getpid())
            }
        }
        func visible() -> Bool {
            horizontal ? anchor("Change Space", in: content) != nil : browser.isSidebarDocked || browser.isSidebarPeeking
        }
        func painted(_ tab: BrowserTab, _ name: String) async -> Bool {
            for _ in 0..<60 {
                if browser.currentTab === tab, let web = browser.library.existingController(for: tab)?.page.view as? WKWebView,
                   web.window === window, !web.isLoading, web.url == tab.url,
                   !web.isHiddenOrHasHiddenAncestor, web.visibleRect.width > 300, web.visibleRect.height > 150 {
                    let rect = web.convert(web.visibleRect, to: nil)
                    let sample = CGRect(x: rect.midX - 4, y: rect.midY - 4, width: 8, height: 8)
                    guard let image = await capturePreview(window.convertToScreen(sample), in: window, name: "sample",
                                                          fullWindow: name),
                          let color = NSBitmapImageRep(cgImage: image).colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB)
                    else { return false }
                    let delta = color.redComponent - color.blueComponent
                    if (tab === red ? delta : -delta) > 0.45 { return true }
                }
                await pause(0.05)
            }
            note("FAIL \(name) selected=\(browser.currentTab === tab) attached=\(browser.library.existingController(for: tab)?.page.view.window === window)")
            return false
        }

        // First launch can still be activating and creating the window's WebKit
        // processes. Don't send a shortcut until the initial page is on screen.
        guard await painted(red, "initial") else { return false }
        for stage in ["window", "fullscreen", "returned"] {
            let full = stage == "fullscreen"
            if window.styleMask.contains(.fullScreen) != full {
                window.toggleFullScreen(nil)
                for _ in 0..<60 where window.styleMask.contains(.fullScreen) != full || browser.isFullScreen != full {
                    await pause(0.15)
                }
                await pause(0.9)
            }
            guard browser.isFullScreen == full, window.styleMask.contains(.fullScreen) == full else { return false }
            if !NSApp.isActive || !window.isKeyWindow {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                await pause(0.4)
            }
            let bounds = content.bounds
            let pointer = CheckPointer(window: window, screen: screen, bounds: bounds, browser: browser, check: self)
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            for floating in [true, false] {
                let name = "\(stage)-\(floating ? "hover" : "docked")"
                pointer.mouse(.mouseMoved, center)
                await pause(0.15)
                if browser.isSidebarDocked == floating { key(1, .maskCommand) } // ⌘S
                await pause(0.65)
                guard browser.isSidebarDocked != floating, visible() != floating else {
                    note("FAIL \(name) toggle docked=\(browser.isSidebarDocked) visible=\(visible()) key=\(window.isKeyWindow) active=\(NSApp.isActive)")
                    save(window, "toggle-failure")
                    return false
                }
                if floating {
                    await browser.library.unloadForDebugCheck(blue.id)
                    guard !blue.hasLiveMacPage else { note("FAIL \(name) click target still loaded"); return false }
                    for offset: CGFloat in [16, 8, 4, 3] {
                        let point = horizontal ? CGPoint(x: bounds.midX, y: layout == "top" ? offset : bounds.height - offset)
                            : CGPoint(x: layout == "left" ? offset : bounds.width - offset, y: bounds.midY)
                        pointer.mouse(.mouseMoved, point)
                        await pause(0.04)
                    }
                    await pause(0.6)
                }
                guard visible(), browser.currentTab === red else { note("FAIL \(name) reveal"); return false }
                let target: CGPoint
                if horizontal, let row = browser.horizontalTabDrag.frames[blue.id],
                   let column = browser.horizontalTabDrag.column {
                    let origin = column.convert(column.bounds, to: nil)
                    target = CGPoint(x: origin.minX + row.midX, y: origin.maxY - row.midY)
                } else if !horizontal, let side = browser.sidebarDragging, let row = side.rowFrames[blue.id] {
                    target = CGPoint(x: side.originInWindow.x + row.midX, y: bounds.maxY - side.originInWindow.y - row.midY)
                } else { note("FAIL \(name) missing tab frame"); return false }
                pointer.mouse(.mouseMoved, CGPoint(x: target.x, y: bounds.maxY - target.y))
                await pause(0.12)
                await Self.clickHoverAction(window, point: target)
                guard await painted(blue, name + "-click") else { return false }
                pointer.mouse(.mouseMoved, center)
                await pause(0.12)
                if !floating {
                    await browser.library.unloadForDebugCheck(red.id)
                    guard !red.hasLiveMacPage else { note("FAIL \(name) shortcut target still loaded"); return false }
                }
                key(126, [.maskCommand, .maskAlternate]) // Previous Tab
                guard await painted(red, name + "-keyboard") else { return false }
                // Repeat on live pages using the alternate Next/Previous Tab shortcuts.
                key(30, [.maskCommand, .maskShift]) // ⌘⇧]
                guard await painted(blue, name + "-next") else { return false }
                key(33, [.maskCommand, .maskShift]) // ⌘⇧[
                guard await painted(red, name + "-previous"), browser.isSidebarDocked != floating else { return false }
                note("PASS \(layout) \(name) click, ⌘⌥↑, ⌘⇧] and ⌘⇧[ rendered")
            }
        }
        return true
    }

    /// Exercise the native field and the split it belongs to, using an isolated profile.
    private func checkRecovery(_ window: NSWindow, browser: Browser, layout: String, floating: Bool) async -> Bool {
        guard let screen = NSScreen.screens.first, let content = window.contentView,
              let original = CGEvent(source: nil)?.location else { return false }
        defer { CGWarpMouseCursorPosition(original) }
        func fail(_ why: String) -> Bool { note("FAIL \(why)"); save(window, "failure"); return false }
        if browser.intro != nil { browser.skipIntro() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.acceptsMouseMovedEvents = true
        let library = browser.library
        let space = library.addSpace()
        space.name = "Studio"
        space.themeHue = 156
        let frame = screen.visibleFrame
        window.setFrame(CGRect(x: frame.minX + 12, y: frame.minY + 12,
                               width: min(1120, frame.width - 24), height: min(720, frame.height - 24)), display: true)
        browser.selectSpace(space)
        browser.setSidebarDocked(!floating)
        let base = URL(string: ProcessInfo.processInfo.environment["ARK_CHECK_PAGE_URL"] ?? "https://example.com")!
        let beta = base.appending(path: "Beta")
        let pin = space.addBookmarkPin(url: beta, title: "Beta", parent: nil)
        let delta = browser.newTab(url: base.appending(path: "Delta"))
        let third = browser.newTab(url: base.appending(path: "Theta"))
        let second = browser.newTab(url: base.appending(path: "Gamma"))
        let first = browser.newTab(url: beta)
        await pause(0.8)
        let order = space.today.map(\.id)
        browser.splitWith(second, focusNewPane: true)
        browser.resizeSplit(to: 0.41)
        await pause(0.4)
        if floating {
            let bounds = content.bounds
            let pointer = CheckPointer(window: window, screen: screen, bounds: bounds, browser: browser, check: self)
            let horizontal = layout == "top" || layout == "bottom"
            pointer.mouse(.mouseMoved, CGPoint(x: bounds.midX, y: bounds.midY))
            await pause(0.18)
            pointer.mouse(.mouseMoved, horizontal ? CGPoint(x: bounds.midX, y: layout == "top" ? 2 : bounds.height - 2)
                : CGPoint(x: layout == "right" ? bounds.width - 2 : 2, y: 255))
            await pause(0.8)
            guard horizontal ? anchor("Command Palette", in: content) != nil : browser.isSidebarPeeking
            else { return fail("hover") }
            save(window, "reveal")
            pointer.mouse(.mouseMoved, CGPoint(x: bounds.midX, y: bounds.midY))
            await pause(0.55)
        }
        for name in ["pair", "stacked", "nested"] {
            if name == "stacked" { browser.setSplitAxis(.stacked) }
            if name == "nested" {
                space.gradient = SpaceGradient(colours: ["#9557DB", "#DB9842"], angle: 45, grain: false)
                browser.addToSplit(third, on: .sideBySide, beside: second, focusNewPane: true)
            }
            guard let group = browser.activeSplit, group.tabs.count == (name == "nested" ? 3 : 2)
            else { return fail("setup \(name)") }
            library.archiveSplit(group, in: browser)
            guard library.archive.map(\.id) == group.tabs, space.today.contains(where: { $0 === delta }),
                  browser.activeSplit == nil else { return fail("archive \(name)") }
            browser.perform(.reopen)
            await pause(0.38)
            guard browser.activeSplit == group, browser.currentTab?.id == group.focused, browser.currentSpace === space,
                  space.pinned.map(\.id) == [pin.id], space.today.map(\.id) == order,
                  library.archive.isEmpty, library.recentlyClosed.isEmpty else { return fail("restore \(name)") }
            save(window, name)
            note("PASS \(name) restored exact layout, order, focus and pin")
        }
        guard let profile = WebsiteProfile(name: "Personal") else { return false }
        library.settings.websiteProfiles.append(profile)
        guard let change = SpaceProfileChange(space, to: profile.id) else { return fail("profile request") }
        browser.pendingProfileChange = change
        await pause(0.48)
        guard let sheet = window.attachedSheet ?? NSApp.modalWindow else { return fail("profile warning") }
        sendEscape(to: sheet)
        await pause(0.44)
        guard browser.pendingProfileChange == nil, space.websiteProfileID == nil,
              browser.activeSplit?.tabs.count == 3 else { return fail("profile Escape") }
        change.apply(in: library)
        guard space.websiteProfileID == profile.id, SpaceProfileChange(space, to: profile.id) == nil,
              let back = SpaceProfileChange(space, to: nil) else { return fail("profile switch") }
        back.apply(in: library)
        guard space.websiteProfileID == nil, browser.isSidebarDocked != floating else { return fail("profile return") }
        note("PASS profile Escape, switch, same selection and return to Default")
        browser.perform(.privateTab)
        await pause(0.75)
        guard let other = library.windows.first(where: \.isPrivateWindow), let privateWindow = other.nsWindow,
              let blank = other.currentTab, blank.url == nil else { return fail("private setup") }
        sendEscape(to: privateWindow)
        await pause(0.3)
        guard other.commandBar == nil else { return fail("private Escape") }
        other.perform(.newTab)
        other.perform(.open(beta), mode: .newTab)
        await pause(0.5)
        guard other.currentTab === blank, blank.url == beta, other.currentSpace.today.filter(other.lists).count == 1
        else { return fail("private startup tab") }
        save(privateWindow, "private")
        let deliberate = other.newTab(url: nil)
        other.perform(.newTab)
        other.perform(.open(base.appending(path: "Gamma")), mode: .newTab)
        guard other.currentTab !== deliberate, other.currentSpace.today.filter(other.lists).count == 3,
              deliberate.url == nil else { return fail("deliberate blank") }
        note("PASS private first page and intentional blank")
        note("PASS recovery \(layout) floating=\(floating) \(window.effectiveAppearance.name.rawValue)")
        return true
    }

    private func checkPaneEditing(_ window: NSWindow, browser: Browser, layout: String, floating: Bool) async -> Bool {
        guard let screen = NSScreen.screens.first, let original = CGEvent(source: nil)?.location,
              let content = window.contentView else { return false }
        defer { CGWarpMouseCursorPosition(original) }
        if browser.intro != nil { browser.skipIntro() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.acceptsMouseMovedEvents = true
        await pause(0.45)
        let horizontal = layout == "top" || layout == "bottom"
        let space = browser.library.addSpace()
        browser.selectSpace(space)
        browser.setSidebarDocked(!floating)
        func resize(_ width: CGFloat) async {
            let frame = screen.visibleFrame
            window.setFrame(CGRect(x: frame.minX + 12, y: frame.minY + 12,
                                   width: min(width, frame.width - 24), height: min(720, frame.height - 24)), display: true)
            await pause(0.3)
        }
        func fail(_ reason: String) -> Bool { save(window, "failure"); note("FAIL \(reason)"); return false }
        func escape() async { sendEscape(to: window); await pause(0.25) }
        func cancelAddition(_ name: String) async -> Bool {
            let original = browser.currentTab, layout = browser.activeSplit
            let tabs = space.today.map(\.id), pins = space.pinned.map(\.id)
            browser.addBlankSplitPane()
            await pause(0.35)
            guard browser.commandBar == .editCurrent, browser.currentTab !== original,
                  browser.activeSplit?.tabs.count == (layout?.tabs.count ?? 1) + 1 else { return fail(name + " create") }
            save(window, name + "-draft")
            await escape()
            guard browser.commandBar == nil, browser.currentTab === original, browser.activeSplit == layout,
                  space.today.map(\.id) == tabs, space.pinned.map(\.id) == pins else { return fail(name + " escape") }
            note("PASS \(name) cancelled")
            return true
        }
        func checkAddress(_ name: String, tab: BrowserTab) async -> Bool {
            browser.focusSplitPane(tab)
            await pause(0.25)
            guard let split = browser.activeSplit, let page = browser.pageCardFrame(),
                  let pane = split.layout.placement(in: page, gutter: 8).panes[tab.id] else { return fail(name + " pane") }
            save(window, name)
            guard let options = anchor("Split View Options", in: content) else { return fail(name + " missing menu") }
            let menu = options.convert(options.bounds, to: nil)
            guard pane.contains(CGPoint(x: menu.midX, y: content.bounds.height - menu.midY)) else {
                return fail(name + " menu outside active pane")
            }
            guard let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: "l", charactersIgnoringModifiers: "l", isARepeat: false, keyCode: 37) else { return false }
            NSApp.postEvent(key, atStart: true)
            await pause(0.35)
            guard browser.commandBar == .editCurrent, let field = browser.commandField,
                  let editor = field.currentEditor() as? NSTextView,
                  let host = tab.url?.host, editor.string.contains(host) else { return fail(name + " address") }
            let rect = field.convert(field.bounds, to: nil)
            let center = CGPoint(x: rect.midX, y: content.bounds.height - rect.midY)
            note("\(name) field=\(center) pane=\(pane)")
            guard pane.contains(center), rect.minX >= 0, rect.maxX <= content.bounds.width else { return fail(name + " position") }
            save(window, name + "-address")
            await escape()
            guard browser.commandBar == nil, browser.currentTab === tab, browser.activeSplit == split
            else { return fail(name + " lost focus or split") }
            return true
        }
        await resize(1120)
        browser.sidebarWidth = 248
        await pause(0.3)
        note("\(layout) floating=\(floating) \(window.effectiveAppearance.name.rawValue)")
        let first = browser.newTab(url: URL(string: "https://example.com/")!)
        await pause(0.45)
        guard await cancelAddition("single") else { return false }
        browser.addBlankSplitPane()
        await pause(0.3)
        browser.perform(.open(URL(string: "https://example.org/")!), mode: .editCurrent)
        await pause(0.5)
        guard let second = browser.currentTab, second !== first, browser.activeSplit?.tabs == [first.id, second.id]
        else { return fail("commit") }
        let bounds = content.bounds
        let pointer = CheckPointer(window: window, screen: screen, bounds: bounds, browser: browser, check: self)
        if floating {
            pointer.mouse(.mouseMoved, horizontal ? CGPoint(x: bounds.midX, y: layout == "top" ? 2 : bounds.height - 2)
                : CGPoint(x: layout == "right" ? bounds.width - 2 : 2, y: 255))
            await pause(0.85)
            save(window, "reveal")
            guard horizontal ? anchor("Command Palette", in: content) != nil : browser.isSidebarPeeking
            else { return fail("hover") }
            browser.showCommandBar(.editCurrent)
            await pause(0.3)
            guard browser.commandBar == .editCurrent, browser.currentTab === second else { return fail("reveal edit") }
            save(window, "reveal-address")
            await escape()
            pointer.mouse(.mouseMoved, CGPoint(x: bounds.midX, y: bounds.midY))
            await pause(0.65)
        }
        browser.resizeSplit(to: 0.42)
        guard await checkAddress("left", tab: first), await checkAddress("right", tab: second),
              await cancelAddition("pair") else { return false }
        browser.setSplitAxis(.stacked)
        guard await checkAddress("stacked", tab: second) else { return false }
        let third = browser.newTab(url: URL(string: "https://example.net/")!, in: space, select: false)
        browser.addToSplit(third, on: .sideBySide, beside: second, focusNewPane: true)
        guard await checkAddress("nested", tab: third), await cancelAddition("nested") else { return false }
        browser.separateSplit()
        browser.select(first)
        browser.splitWith(second)
        if let page = browser.pageCardFrame() {
            for width in [226, 292, 300, 316, 340] {
                browser.resizeSplit(to: Double(width) / (page.width - 8))
                await pause(0.18)
                let full = anchor("Remove from Split View", in: content) != nil
                note("pane \(width) full=\(full)")
                save(window, "pane-\(width)")
                guard anchor("Split View Options", in: content) != nil, width >= 340 || !full
                else { return fail("premature expansion or missing menu at \(width)") }
            }
        }
        browser.equaliseSplit()
        for width in [1024, 900, 800, 720] {
            await resize(CGFloat(width))
            let full = anchor("Remove from Split View", in: content) != nil
            let more = anchor("Split View Options", in: content) != nil
            note("width \(Int(window.frame.width)) full=\(full) more=\(more)")
            save(window, "width-\(width)")
            guard full || more else { return fail("no controls") }
        }
        guard await checkAddress("narrow", tab: second) else { return false }
        browser.setSplitAxis(.stacked)
        browser.addToSplit(third, on: .sideBySide, beside: second, focusNewPane: true)
        guard await checkAddress("narrow-nested", tab: third) else { return false }
        browser.separateSplit()
        let pin = space.addBookmarkPin(url: URL(string: "https://example.com/pin")!, title: "Saved", parent: nil)
        browser.select(pin)
        guard await cancelAddition("pin") else { return false }
        let other = space.addBookmarkPin(url: URL(string: "https://example.org/pin")!, title: "Other", parent: nil)
        browser.splitWith(other)
        guard await cancelAddition("pinned-pair") else { return false }
        note("PASS pane editing \(layout) floating=\(floating) \(window.effectiveAppearance.name.rawValue)")
        return true
    }

    /// Exercise the visible strip or sidebar, including the pin panel in horizontal layouts.
    private func checkSplitAndMedia(_ window: NSWindow, browser: Browser, layout: String,
                                    floating: Bool, includeMedia: Bool) async -> Bool {
        guard let screen = NSScreen.screens.first, let original = CGEvent(source: nil)?.location,
              let content = window.contentView else { return false }
        defer { CGWarpMouseCursorPosition(original) }
        if browser.intro != nil { browser.skipIntro() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.acceptsMouseMovedEvents = true
        await pause(0.55)
        window.setFrame(screen.visibleFrame.insetBy(dx: 40, dy: 40), display: true)
        browser.setSidebarDocked(!floating)
        let horizontal = layout == "top" || layout == "bottom"
        let strip = browser.horizontalTabDrag
        let space = browser.library.addSpace()
        browser.selectSpace(space)
        space.name = "Studio"
        let port = ProcessInfo.processInfo.environment["ARK_CHECK_AUDIO_PORT"].flatMap(UInt16.init)
        func tab(_ title: String, in destination: Space) -> BrowserTab {
            let base = port.map { "http://127.0.0.1:\($0)/" } ?? "https://example.org/#"
            let tab = browser.newTab(url: URL(string: base + title), in: destination, select: false)
            tab.customTitle = title
            return tab
        }
        func fail(_ message: String) -> Bool {
            note("FAIL \(message)")
            save(window, "failure")
            return false
        }
        guard let parent = space.addPinFolder(named: "Design"),
              let nested = space.addPinFolder(named: "Lab", inside: parent.id) else { return false }
        func saved(_ name: String) -> BrowserTab {
            let base = port.map { "http://127.0.0.1:\($0)/" } ?? "https://example.org/#"
            return space.addBookmarkPin(url: URL(string: base + name)!, title: name, parent: nested.id)
        }
        let pin = saved("Beta"), today = tab("Gamma", in: space)
        browser.select(pin)
        await pause(0.8)
        // A row can be mounted while AppKit is still sliding the sidebar in.
        // Sample the content column only once the sidebar is inside the window.
        if !horizontal && !floating {
            for _ in 0..<40 where !visible(browser.sidebarDragging) { await pause(0.05) }
            guard visible(browser.sidebarDragging) else { return fail("docked sidebar outside window") }
        }
        guard let column = strip.column else { return fail("page column") }
        let bounds = column.convert(column.bounds, to: nil)
        let pointer = CheckPointer(window: window, screen: screen, bounds: bounds, browser: browser, check: self)
        let mouse = pointer.mouse
        func drag(_ start: CGPoint, to end: CGPoint) async { await pointer.drag(start, to: end) }
        // SwiftUI reports row frames before the floating sidebar or Bookmarks panel
        // has finished sliding in. Use the window coordinates the pointer will hit.
        func visible(_ side: SidebarDragging?) -> Bool {
            guard let side, !side.sidebarBounds.isEmpty else { return false }
            return side.originInWindow.x >= -1 &&
                side.originInWindow.x + side.sidebarBounds.width <= window.frame.width + 1
        }
        func reveal() async {
            guard floating else { return }
            mouse(.mouseMoved, horizontal ? CGPoint(x: bounds.midX, y: layout == "top" ? 2 : bounds.height - 2)
                : CGPoint(x: layout == "right" ? window.frame.width - 2 : 2, y: 255))
            await pause(0.6)
            if !horizontal {
                for _ in 0..<40 where !visible(browser.sidebarDragging) { await pause(0.05) }
            }
        }
        func point(_ rect: CGRect, in side: SidebarDragging) -> CGPoint {
            CGPoint(x: side.originInWindow.x + rect.minX + rect.width * 0.25, y: side.originInWindow.y + rect.midY)
        }
        func center(_ view: NSView) -> CGPoint {
            let rect = view.convert(view.bounds, to: nil)
            return CGPoint(x: rect.midX, y: bounds.maxY - rect.midY)
        }
        await reveal()
        for _ in 0..<30 {
            if horizontal ? strip.frames[today.id] != nil : browser.sidebarDragging?.rowFrames[today.id] != nil { break }
            await pause(0.05)
        }
        let start: CGPoint
        if horizontal, let frame = strip.frames[today.id] {
            start = CGPoint(x: frame.minX + frame.width * 0.35, y: frame.midY)
        } else if !horizontal, let side = browser.sidebarDragging, let row = side.rowFrames[today.id] {
            start = point(row, in: side)
        } else { return fail("missing Today row") }
        let page = browser.splitDropPageFrame
        let end = CGPoint(x: page.minX + page.width * 0.7, y: page.midY)
        note("source \(start), page \(page), docked \(browser.isSidebarDocked), column \(bounds)")
        await drag(start, to: end)
        guard let pair = browser.activeSplit, let copy = space.today.first(where: { $0 !== today }),
              pair.tabs == [copy.id, today.id], copy.url == pin.url, copy.pinnedHomeURL == nil,
              browser.currentTab === today, pin.pinFolderID == nested.id, space.pinned.count == 1,
              space.today.count == 2, browser.visibleSidebarTodayTabs(in: space).count == 1,
              browser.horizontalTabRows.count == 1 else { return fail("mixed drop \(start) → \(end), page \(page)") }
        save(window, "mixed")
        browser.select(pin)
        guard browser.activeSplit == nil else { return fail("pin opened split") }
        browser.select(copy)
        guard browser.activeSplit?.tabs == pair.tabs else { return fail("working row did not restore") }
        let previousGuard = browser.library.closeGuard
        var approvals: [UUID] = []
        browser.library.closeGuard = { approvals.append($0.id); return $0 !== today }
        browser.closeSplitRow(pair)
        browser.library.closeGuard = previousGuard
        guard approvals == pair.tabs, browser.activeSplit?.tabs == pair.tabs, space.today.count == 2 else { return fail("cancelled split close") }
        approvals.removeAll()
        browser.library.closeGuard = { approvals.append($0.id); return true }
        browser.closeSplitRow(pair)
        browser.library.closeGuard = previousGuard
        guard approvals == pair.tabs, space.today.isEmpty else { return fail("split close approval count") }
        note("PASS cancelled close leaves both panes intact, confirmed close asks once per pane")
        browser.select(pin)
        browser.addBlankSplitPane()
        guard let blank = browser.activeSplit, !blank.contains(pin.id), space.today.count == 2,
              browser.currentTab?.url == nil else { return fail("Add Split View") }
        browser.commandBar = nil
        browser.closeSplitRow(blank)
        guard space.today.isEmpty, space.pinned.map(\.id) == [pin.id] else { return fail("closing working split") }
        note("PASS mixed drag, independent pin, Today row, Add Split View, close")
        let partner = saved("Sigma")
        browser.select(pin)
        browser.splitWith(partner)
        let ids = [pin.id, partner.id]
        guard browser.activeSplit?.tabs == ids else { return fail("pinned pair") }
        guard let home = pin.url else { return fail("missing pin URL") }
        pin.pinnedHomeURL = home
        let visited = home.appendingPathComponent("detail")
        pin.url = visited
        browser.commandClickPin(pin)
        // With eager background loading the tab gets its URL from WebKit asynchronously.
        for _ in 0..<60 where space.today.first?.url == nil { await pause(0.05) }
        guard let pageTab = space.today.first, pageTab.url == visited,
              browser.activeSplit?.tabs == ids, space.pinned.map(\.id).contains(pin.id),
              pin.pinFolderID == nested.id else { return fail("Command-click changed a pinned split") }
        browser.addToSplit(pageTab, beside: partner, focusNewPane: true)
        guard let working = browser.activeSplit, working.tabs.count == 3,
              browser.currentTab === pageTab, space.today.count == 3,
              working.tabs.allSatisfy({ !ids.contains($0) }),
              browser.split(containing: pin.id, in: space)?.tabs == ids else { return fail("extending saved pair") }
        browser.closeSplitRow(working)
        browser.select(pin)
        guard browser.activeSplit?.tabs == ids, space.today.isEmpty else { return fail("restoring saved pair") }
        note("PASS Command-click and extending a pinned split preserve both original pins")
        if horizontal { browser.showPanel("bookmarks") }
        await pause(0.6)
        for destination in [parent.id, nested.id] {
            await reveal()
            if horizontal {
                for _ in 0..<40 where !visible(strip.pinPanel) { await pause(0.05) }
            }
            guard let side = horizontal ? strip.pinPanel : browser.sidebarDragging,
                  let row = side.rowFrames[pin.id] ?? side.rowFrames[partner.id],
                  let heading = side.folderFrames[parent.id], let child = side.folderFrames[nested.id],
                  let target = side.folderFrames[destination] else { return fail("expanded folder frames") }
            if destination == parent.id {
                let above = child.minY - heading.maxY, below = row.minY - child.maxY
                note("Expanded folder gaps \(above), \(below) pt")
                guard abs(above) <= 1, abs(below) <= 2, child.minX > heading.minX else {
                    return fail("expanded folder spacing or indentation")
                }
                save(window, "expanded-folder")
            }
            await drag(point(row, in: side), to: point(target, in: side))
            guard pin.pinFolderID == destination, partner.pinFolderID == destination,
                  browser.activeSplit?.tabs == ids else { return fail("expanded folder split drag") }
        }
        guard browser.isSidebarDocked != floating else { return fail("split drag changed docking") }
        note("PASS expanded folder spacing and split drag to parent and back, \(layout) \(floating ? "floating" : "docked") \(window.effectiveAppearance.name.rawValue)")
        mouse(.mouseMoved, CGPoint(x: bounds.midX, y: bounds.midY))
        let delta = saved("Delta")
        space.togglePinFolder(nested.id)
        space.togglePinFolder(parent.id)
        await pause(0.55)
        browser.select(delta)
        browser.select(partner)
        await pause(0.65)
        await reveal()
        guard let side = horizontal ? strip.pinPanel : browser.sidebarDragging,
              let row = side.rowFrames[pin.id] ?? side.rowFrames[partner.id],
              browser.activeSplit?.tabs == ids, browser.visibleSidebarPinnedTabs(in: space).count == 2
        else { return fail("returned rows \(browser.visibleSidebarPinnedTabs(in: space).map(\.displayTitle)) panes \(browser.activeSplit?.tabs.count ?? 0)") }
        mouse(.mouseMoved, point(row, in: side))
        await pause(0.4)
        save(window, "nested")
        let action = anchor("Unload Split View", in: content).map(center) ??
            CGPoint(x: side.originInWindow.x + row.maxX - 17, y: side.originInWindow.y + row.midY)
        await Self.clickHoverAction(window, point: CGPoint(x: action.x, y: bounds.maxY - action.y))
        guard browser.visibleSidebarPinnedTabs(in: space).map(\.id) == [delta.id],
              [parent, nested].allSatisfy({ browser.revealedFolderTabs[$0.id] == [delta.id] }),
              space.pinned.count == 3, browser.activeSplit == nil,
              browser.split(containing: partner.id, in: space)?.tabs == ids else { return fail("unload split row") }
        save(window, "unloaded")
        guard let folder = side.folderFrames[parent.id] else { return fail("collapsed parent") }
        mouse(.mouseMoved, point(folder, in: side))
        func folderPreview() -> NSWindow? {
            window.childWindows?.first { $0.isVisible && $0.className.contains("Popover") }
        }
        for _ in 0..<40 where folderPreview() == nil { await pause(0.05) }
        guard let preview = folderPreview() else { return fail("collapsed folder hover") }
        await pause(0.2)
        _ = await capturePreview(preview.frame, in: window, name: "preview")
        note("PASS collapsed folder hover")
        mouse(.mouseMoved, CGPoint(x: bounds.midX, y: bounds.midY))
        browser.select(pin)
        guard browser.activeSplit?.tabs == ids else { return fail("restore saved split") }
        browser.select(delta)
        browser.closeSidebarRow(partner)
        guard browser.currentTab === delta, browser.visibleSidebarPinnedTabs(in: space).map(\.id) == [delta.id] else {
            return fail("unload inactive row")
        }
        note("PASS nested row minus, retained child, restored both panes, inactive unload")
        browser.select(partner)
        guard browser.close(partner), browser.currentTab === pin, space.pinned.count == 3,
              [parent, nested].allSatisfy({ browser.revealedFolderTabs[$0.id] == [pin.id, delta.id] })
        else { return fail("unloading focused pane lost the sibling or returned child") }
        browser.select(delta)
        note("PASS single pane unload retains pins and returned child")
        guard includeMedia else { return true }
        if horizontal { browser.togglePanel() }
        func openPlayer() async -> NSWindow? {
            if horizontal, let command = anchor("Command Palette", in: content) {
                let p = center(command)
                mouse(.mouseMoved, CGPoint(x: p.x - 32, y: p.y))
            } else if !horizontal, let button = anchor("Pause Playback", in: content) {
                mouse(.mouseMoved, center(button))
            } else { return nil }
            await pause(0.7)
            return horizontal ? NSApp.windows.first { w in
                w !== window && w.isVisible && w.contentView.map { anchor("Pause Playback", in: $0) != nil } == true
            } : window
        }
        let media = browser.library.addSpace()
        media.name = "Audio"
        // Include a local source between two from Audio in the visible stack.
        let tracks = (1...6).map { tab("Track-\($0)", in: $0 == 5 ? space : media) }
        for (i, track) in tracks.enumerated() {
            let controller = browser.controller(for: track)
            if port != nil, let view = controller.page.view as? WKWebView {
                browser.select(track)
                for _ in 0..<40 {
                    if (try? await view.evaluateJavaScript("!!document.querySelector('audio')")) as? Bool == true { break }
                    await pause(0.05)
                }
                _ = try? await view.evaluateJavaScript("document.querySelector('audio').play();true")
                for _ in 0..<35 where !track.isPlayingAudio { await pause(0.05) }
                guard track.isPlayingAudio else { return fail("WebKit audio \(i)") }
                browser.select(delta)
            } else { controller.page.state.isPlayingAudio = true }
            if i == 0 || i == 1 || i == 5 {
                await pause(0.25)
                await reveal()
                for _ in 0..<15 where browser.backgroundAudioTabs.count != i + 1 { await pause(0.05) }
                guard browser.backgroundAudioTabs.count == i + 1 else {
                    return fail("audio count \(i + 1), playing \(browser.backgroundAudioTabs.map { $0.tab.displayTitle })")
                }
                if i == 5 { _ = await capturePreview(window.frame, in: window, name: "rest-6") }
                else { save(window, "rest-\(i + 1)") }
                if i == 0, port != nil {
                    guard let single = await openPlayer(), let root = single.contentView,
                          let button = anchor("Pause Playback", in: root) else { return fail("single player") }
                    let pt = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
                    let p = window.convertPoint(fromScreen: single.convertPoint(toScreen: pt))
                    mouse(.mouseMoved, CGPoint(x: p.x, y: bounds.maxY - p.y))
                    await Self.clickHoverAction(single, point: pt)
                    for _ in 0..<40 where track.isPlayingAudio { await pause(0.05) }
                    guard track.isBackgroundPlaybackPaused, !track.isPlayingAudio else { return fail("single pause") }
                    await Self.clickHoverAction(single, point: pt)
                    for _ in 0..<40 where !track.isPlayingAudio { await pause(0.05) }
                    guard single.isVisible, track.isPlayingAudio, !track.isBackgroundPlaybackPaused,
                          anchor("Pause Playback", in: root) != nil else { return fail("single resume lost controls") }
                    note("PASS single track paused and resumed with controls still open")
                    mouse(.mouseMoved, CGPoint(x: bounds.midX, y: bounds.midY))
                    await pause(0.65)
                }
            }
        }
        let resting = browser.sidebarDragging?.listFrame.height
        let player = await openPlayer()
        func controls(_ title: String, in parent: NSView) -> [CGPoint] {
            if parent.isHiddenOrHasHiddenAncestor { return [] }
            if parent.identifier?.rawValue == "VxTooltip." + title {
                let pt = parent.convert(CGPoint(x: parent.bounds.midX, y: parent.bounds.midY), to: nil)
                return [pt]
            }
            return parent.subviews.flatMap { controls(title, in: $0) }
        }
        guard let player, let root = player.contentView else { return fail("expanded player") }
        func hover(_ pt: CGPoint) {
            let p = window.convertPoint(fromScreen: player.convertPoint(toScreen: pt))
            mouse(.mouseMoved, CGPoint(x: p.x, y: bounds.maxY - p.y))
        }
        let buttons = controls("Pause Playback", in: root).sorted { $0.y < $1.y }
        note("Playback anchors \(buttons), player \(player.frame)")
        guard let pt = buttons.first, let last = buttons.last, buttons.count == 6 else { return fail("playback controls") }
        hover(pt)
        await pause(0.38)
        guard player.isVisible, horizontal || (resting ?? 0) > (browser.sidebarDragging?.listFrame.height ?? 0) + 100
        else { return fail("stack did not stay expanded") }
        let region = player.convertToScreen(CGRect(x: pt.x - 310, y: pt.y - 42, width: 382, height: 310))
        _ = await capturePreview(region.intersection(player.frame).intersection(window.frame), in: window, name: "expanded")
        await Self.clickHoverAction(player, point: pt)
        guard tracks.filter(\.isBackgroundPlaybackPaused).count == 1, browser.backgroundAudioTabs.count == 6 else {
            return fail("individual pause, held \(tracks.filter(\.isBackgroundPlaybackPaused).count), count \(browser.backgroundAudioTabs.count)")
        }
        await Self.clickHoverAction(player, point: pt)
        for _ in 0..<40 where !tracks.allSatisfy(\.isPlayingAudio) { await pause(0.05) }
        guard !tracks.contains(where: \.isBackgroundPlaybackPaused), tracks.allSatisfy(\.isPlayingAudio),
              browser.backgroundAudioTabs.count == 6 else { return fail("resume") }
        note("PASS individual pause and resume")
        if let mute = controls("Mute Tab", in: root).min(by: { $0.y < $1.y }) {
            await Self.clickHoverAction(player, point: mute)
            guard tracks.filter(\.isAudioMuted).count == 1 else { return fail("mute") }
            await Self.clickHoverAction(player, point: mute)
            guard !tracks.contains(where: \.isAudioMuted) else { return fail("unmute") }
            note("PASS independent mute and unmute")
        }
        let middle = CGPoint(x: pt.x - 80, y: pt.y + 110)
        hover(middle)
        await pause(0.15)
        let target = player.convertPoint(toScreen: middle)
        if NSWindow.windowNumber(at: target, belowWindowWithWindowNumber: 0) == player.windowNumber {
            let scroll = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 8, wheel2: 0, wheel3: 0)
            scroll?.location = CGPoint(x: target.x, y: screen.frame.maxY - target.y)
            scroll?.post(tap: .cghidEventTap)
            await pause(0.6)
        }
        let scrolled = controls("Pause Playback", in: root)
        note("Scrolled anchors \(scrolled)")
        _ = await capturePreview(region.intersection(player.frame).intersection(window.frame), in: window, name: "oldest")
        if let oldest = scrolled.max(by: { $0.y < $1.y }), oldest.y < last.y - 40 {
            await Self.clickHoverAction(player, point: oldest)
            guard tracks.first?.isBackgroundPlaybackPaused == true else { return fail("oldest source") }
            note("PASS scrolled to and paused oldest of six")
        }

        mouse(.mouseMoved, CGPoint(x: bounds.midX, y: bounds.midY))
        await pause(0.8)
        guard browser.isSidebarDocked != floating, horizontal ? !player.isVisible : (floating || resting == browser.sidebarDragging?.listFrame.height)
        else { return fail("media dismissal or layout, height \(resting ?? 0) to \(browser.sidebarDragging?.listFrame.height ?? 0)") }
        note("PASS \(layout) \(floating ? "floating" : "docked") \(window.effectiveAppearance.name.rawValue) 1/2/6 sources, expand, pause, resume, collapse")
        return true
    }


    /// Run only in the disposable columns-check profile. Drive the real SwiftUI
    /// sidebar gestures and the horizontal layout’s quick-access panel.
    private func checkBookmarkTabs(_ window: NSWindow, browser: Browser, layout: String, floating: Bool) async -> Bool {
        guard let screen = NSScreen.screens.first, let original = CGEvent(source: nil)?.location else { return false }
        defer { CGWarpMouseCursorPosition(original) }
        if browser.intro != nil { browser.skipIntro() }
        if browser.isSidebarDocked == floating { browser.toggleSidebar() }
        let strip = browser.horizontalTabDrag
        await pause(0.65)
        let space = browser.library.addSpace()
        browser.selectSpace(space)
        space.name = "Work"
        let horizontal = layout == "top" || layout == "bottom"
        let secondary = browser.library.addSpace()
        secondary.name = "Research"
        let address = URL(string: "https://example.org/saved")!
        let page = ArkBookmark(title: "Saved page", url: address)
        let nestedImport = ArkBookmark(title: "One", children: [
            .init(title: "Two", children: [.init(title: "Three", children: [
                .init(title: "Four", children: [.init(title: "Five", children: [page])])])])])
        let loose = ArkBookmark(title: "Loose", url: URL(string: "https://example.org/loose"))
        browser.addFavorite(url: URL(string: "https://example.org/reports")!, title: "Reports")
        browser.addFavorite(url: URL(string: "https://example.org/inbox")!, title: "Inbox")
        guard let project = space.addPinFolder(named: "Project"),
              let nested = space.addPinFolder(named: "Research", inside: project.id) else { return false }
        let pin = browser.newTab(url: URL(string: "https://example.com/#reference"))
        pin.customTitle = "Reference"
        browser.move(pin, before: nil, pinned: true, folderID: project.id)
        let beta = browser.newTab(url: URL(string: "https://example.org/#beta"))
        let alpha = browser.newTab(url: URL(string: "https://example.com/#alpha"))
        alpha.customTitle = "Alpha"
        beta.customTitle = "Beta"
        let panes = [alpha.id, beta.id]
        // Exercise both saved sidebar states without relying on collapsed pins to hide them.
        space.pinsCollapsed = horizontal && floating
        space.togglePinFolder(nested.id)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        await pause(0.8)
        browser.openSidebarSelectionInSplit([alpha, beta])
        guard browser.activeSplit?.tabs == panes else { note("Split fixture missing"); return false }
        let libraryModel = browser.library
        guard libraryModel.toggleSavedSite(alpha, in: space)?.saved == true else { return false }
        let reading = libraryModel.savedSites
        let source = ImportSource(id: "qa", name: "QA", kind: .safari, profiles: [])
        let input = ImportedData(bookmarks: [("Personal only", address)], sourceProfileKey: "Personal")
        let options = ImportOptions(bookmarkMode: .pinsOnly, history: false)
        let imported = await libraryModel.land(input, from: source, options: options)
        let repeated = await libraryModel.land(input, from: source, options: options)
        guard imported.bookmarks == 1, imported.spaces == 1, repeated.bookmarks == 0, repeated.spaces == 0,
              let personal = libraryModel.regularSpaces.first(where: { $0.websiteProfileID != nil }),
              let profile = personal.websiteProfileID,
              let other = personal.bookmarkChildren.first, other.url == address,
              libraryModel.importBookmarkPins([nestedImport], into: secondary) == 1,
              libraryModel.importBookmarkPins([nestedImport], into: secondary) == 0,
              libraryModel.importBookmarkPins([loose], into: space) == 1,
              let saved = secondary.bookmarkChildren.flatMap(\.descendants).first(where: { $0.url == address }),
              let deepest = secondary.pinFolders.last,
              secondary.pinned.first?.pinFolderID == deepest.id, secondary.pinned.first?.hasLiveMacPage == false,
              secondary.pinFolders.map(\.name) == ["One", "Two", "Three", "Four"],
              libraryModel.favorites(for: secondary.websiteProfileID).contains(where: { $0.url.path == "/inbox" }),
              !libraryModel.favorites(for: profile).contains(where: { $0.url.path == "/inbox" }),
              libraryModel.savedSites == reading, browser.activeSplit?.tabs == panes else {
            note("Direct pin import, profile, folder, split or Reading List invariant failed"); return false
        }
        let snapshotURL = directory.appending(path: "fixture-\(getpid())/state.json")
        libraryModel.saveNow(sync: false)
        guard let data = try? Data(contentsOf: snapshotURL),
              let snapshot = try? JSONDecoder().decode(BrowserSnapshot.self, from: data),
              let restored = snapshot.spaces.first(where: { $0.id == secondary.id }).map(Space.init),
              restored.pinned.map(\.bookmarkID) == [saved.id], restored.pinned.first?.pinFolderID == deepest.id,
              snapshot.saved == reading else { note("Reload of snapshot failed"); return false }
        func api(_ action: String, _ query: [String: Any]) -> Any? {
            libraryModel.extensionBookmarks(action: action, query: query)
        }
        guard api("get", ["id": saved.id.uuidString]) != nil, api("get", ["id": other.id.uuidString]) == nil,
              let created = api("create", ["title": "Extension QA", "url": "https://example.org/extension"]) as? [String: Any],
              let item = created["id"] as? String, let itemID = UUID(uuidString: item),
              space.pinned.contains(where: { $0.bookmarkID == itemID }),
              api("update", ["id": item, "title": "New name"]) != nil,
              api("move", ["id": item, "parentId": personal.id.uuidString]) == nil,
              api("move", ["id": item, "parentId": nested.id.uuidString]) != nil,
              let extTab = space.pinned.first(where: { $0.bookmarkID == itemID }),
              extTab.pinFolderID == nested.id, extTab.customTitle == "New name",
              api("remove", ["id": item]) != nil, !extTab.isPinned else { note("Extension bookmark checks failed"); return false }
        libraryModel.close(extTab)
        note("PASS disk reload, Reading List, profile-scoped bookmark API create, edit, move and remove")
        note("PASS direct pin imports across three Spaces and two profiles, nested folders, repeated import, split unchanged")
        browser.pinTabs(from: alpha)
        guard alpha.isPinned && beta.isPinned, browser.activeSplit?.tabs == panes else { note("Split pin failed"); return false }
        if horizontal {
            browser.revealCurrentTab()
            await pause(0.65)
            UserDefaults.standard.set(floating, forKey: "ark.tabs.groupedNumbers")
            guard browser.panel == "bookmarks", space.pinsCollapsed == floating,
                  browser.horizontalTabRows.isEmpty, browser.numberedTabTargets.isEmpty,
                  let pins = strip.pinPanel, pins.rowFrames[alpha.id] != nil || pins.rowFrames[beta.id] != nil else {
                note("Reveal did not isolate the pinned split in Bookmarks"); return false
            }
            browser.togglePanel()
            await pause(0.6)
        }
        browser.pinTabs(from: beta)
        guard !alpha.isPinned && !beta.isPinned, browser.activeSplit?.tabs == panes else { note("Split unpin failed"); return false }
        if horizontal {
            let numbers = browser.numberedTabTargets.map(\.id)
            guard browser.horizontalTabRows.count == 1, browser.horizontalTabRows.first?.split?.tabs == panes,
                  numbers == (floating ? browser.horizontalTabRows.map(\.id) : space.today.map(\.id)),
                  space.pinsCollapsed == floating else {
                note("Unpinned split did not return as the only active row"); return false
            }
            browser.select(pin)
            browser.selectAdjacentTab(1)
            guard browser.currentTab === space.today.first, browser.activeSplit?.tabs == panes else {
                note("Next Tab did not return from a pin to the active split"); return false
            }
            note("PASS \(layout) pinned split revealed in Bookmarks, Today-only strip and shortcuts, sidebar state preserved")
        }
        note("PASS pin and unpin from either pane")
        guard let column = strip.column, let panel = window.contentView else { return false }
        let commands = Set(browser.availableCommands().map(\.id))
        guard commands.isSuperset(of: ["downloads", "archive", "library", "settings"]),
              commands.contains("tool:bookmarks:open") == horizontal,
              libraryModel.workbench.panelTools.contains(where: { $0.id == "bookmarks" }) == horizontal else {
            note("Incorrect tools or palette commands"); return false
        }
        browser.showPanel("archive")
        await pause(0.65)
        guard (anchor("Bookmarks", in: panel) != nil) == horizontal else {
            note("Incorrect panel rail"); return false
        }
        let bounds = column.convert(column.bounds, to: nil)
        func capture(_ name: String) async {
            let rect = window.frame.divided(atDistance: browser.panelWidth + 16,
                from: layout == "right" ? .minXEdge : .maxXEdge).slice
            _ = await capturePreview(rect, in: window, name: name)
        }
        let pointer = CheckPointer(window: window, screen: screen, bounds: bounds, browser: browser, check: self)
        let mouse = pointer.mouse
        func click(_ title: String) async -> Bool {
            guard let view = anchor(title, in: panel) else { note("Missing button \(title)"); return false }
            let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            mouse(.mouseMoved, CGPoint(x: point.x, y: bounds.maxY - point.y))
            await pause(0.15)
            await Self.clickHoverAction(window, point: point)
            return true
        }
        func drag(_ start: CGPoint, to end: CGPoint) async { await pointer.drag(start, to: end) }
        func verifySelection() async -> Bool {
            let link = ArkBookmark(title: "Design", url: URL(string: "https://example.org/design"))
            guard libraryModel.importBookmarkPins([loose, link], into: space) == 1 else { return false }
            await pause(0.3)
            guard window.attachedSheet == nil,
                  space.pinned.filter({ $0.bookmarkURL == loose.url }).count == 1,
                  space.pinned.contains(where: { $0.bookmarkURL == link.url }), browser.activeSplit?.tabs == panes,
                  browser.library.savedSites == reading else { note("Direct import changed split or duplicated a pin"); return false }
            note("PASS direct import without a sheet, duplicate skipped and split preserved")
            browser.openBookmark(saved)
            guard browser.currentSpace === secondary, browser.currentTab?.id == saved.id,
                  secondary.pinned.count == 1, secondary.today.isEmpty else {
                note("Opening bookmark did not focus original Space"); return false
            }
            browser.openBookmark(other)
            guard browser.currentSpace === secondary, browser.currentTab?.id == saved.id,
                  libraryModel.savedSites == reading else { note("Cross-profile open"); return false }
            note("PASS bookmark action focused the original pin and rejected the other profile")
            return true
        }
        if floating {
            let point = horizontal ? CGPoint(x: bounds.width / 2, y: layout == "top" ? 2 : bounds.height - 2)
                : CGPoint(x: layout == "right" ? window.frame.width - 2 : 2, y: 255)
            mouse(.mouseMoved, point)
            await pause(0.75)
        }
        guard await click("Command Palette"), browser.commandBar == .commands else {
            note("Command Palette did not open"); return false
        }
        browser.commandBar = nil
        await pause(0.35)
        note("PASS \(layout) Command Palette, core actions and tool visibility")
        func checkCommandDownloads() async -> Bool {
            // Capture the button before the downloads preview replaces its tooltip.
            guard let button = anchor("Command Palette", in: panel) else {
                note("Missing Command Palette after dismissal"); return false
            }
            let rect = button.convert(button.bounds, to: nil)
            let point = CGPoint(x: rect.midX, y: rect.midY)
            let sample = EngineDownload(filename: "Progress QA.pdf", sourceURL: nil)
            sample.progress = 0.65
            browser.library.downloads.insert(sample, at: 0)
            defer { browser.library.downloads.removeAll { $0 === sample } }
            func containsDownloads(_ view: NSView) -> Bool {
                view.identifier?.rawValue == "Ark.RecentDownloads" || view.subviews.contains { containsDownloads($0) }
            }
            func preview() -> NSWindow? {
                window.childWindows?.first { $0.isVisible && $0.contentView.map { containsDownloads($0) } == true }
            }
            await pause(0.15)
            mouse(.mouseMoved, CGPoint(x: point.x, y: bounds.maxY - point.y))
            for _ in 0..<15 {
                if preview() != nil { break }
                await pause(0.1)
            }
            let screenRect = window.convertToScreen(rect)
            guard let popup = preview(), (layout == "top" ? popup.frame.midY < screenRect.midY : popup.frame.midY > screenRect.midY) else {
                note("Recent Downloads on \(layout): button \(screenRect), popup \(String(describing: preview()?.frame))"); return false
            }
            let inside = window.convertPoint(fromScreen: CGPoint(x: popup.frame.midX, y: popup.frame.midY))
            mouse(.mouseMoved, CGPoint(x: inside.x, y: bounds.maxY - inside.y))
            await pause(0.45)
            guard preview() === popup else { note("Preview closed while moving into downloads"); return false }
            _ = await capturePreview(screenRect.union(popup.frame).insetBy(dx: -8, dy: -8), in: window, name: "command-downloads")
            mouse(.mouseMoved, CGPoint(x: point.x, y: bounds.maxY - point.y))
            await pause(0.12)
            await Self.clickHoverAction(window, point: point)
            guard browser.commandBar == .commands, preview() == nil else {
                note("Click did not replace Recent Downloads with Command Palette"); return false
            }
            browser.commandBar = nil
            note("PASS \(layout) recent downloads hover, pointer crossing and one-click Command Palette")
            return true
        }
        guard await checkCommandDownloads() else { return false }
        await pause(0.35)
        if !horizontal {
            browser.showPanel("bookmarks")
            guard browser.panel == "archive" else { note("Hidden panel still opened"); return false }
            await capture("rail")
            browser.togglePanel()
            await pause(0.65)
            if floating {
                mouse(.mouseMoved, CGPoint(x: layout == "right" ? window.frame.width - 2 : 2, y: 255))
                await pause(0.75)
            }
            guard let side = browser.sidebarDragging, let row = side.rowFrames[alpha.id] ?? side.rowFrames[beta.id],
                  let folder = side.folderFrames[nested.id] else { note("Missing vertical drag source"); return false }
            func sidePoint(_ frame: CGRect, in side: SidebarDragging) -> CGPoint {
                CGPoint(x: side.originInWindow.x + frame.minX + frame.width * 0.25, y: side.originInWindow.y + frame.midY)
            }
            await drag(sidePoint(row, in: side), to: sidePoint(folder, in: side))
            guard alpha.pinFolderID == nested.id, beta.pinFolderID == nested.id,
                  browser.activeSplit?.tabs == panes else { note("Vertical split did not reach folder"); return false }
            if space.pinFolders.first(where: { $0.id == nested.id })?.isCollapsed == true { space.togglePinFolder(nested.id) }
            await pause(0.55)
            guard let splitRow = side.rowFrames[alpha.id] ?? side.rowFrames[beta.id],
                  let dest = side.folderFrames[project.id] else { note("Missing nested split row"); return false }
            await drag(sidePoint(splitRow, in: side), to: sidePoint(dest, in: side))
            guard alpha.pinFolderID == project.id, beta.pinFolderID == project.id,
                  browser.activeSplit?.tabs == panes else { note("Sidebar split move failed"); return false }
            if floating {
                mouse(.mouseMoved, CGPoint(x: bounds.midX, y: bounds.midY))
                await pause(0.85)
                mouse(.mouseMoved, CGPoint(x: layout == "right" ? window.frame.width - 2 : 2, y: 255))
                await pause(0.65)
            }
            // Hover creates a new Sidebar view and drag coordinator after it hides.
            guard let live = browser.sidebarDragging, let moved = live.rowFrames[alpha.id] ?? live.rowFrames[beta.id],
                  !floating || browser.isSidebarPeeking else { note("Missing re-revealed sidebar"); return false }
            // Aim just below New Tab, inside the measured Today drop area.
            let today = live.newTabFrame
            guard !today.isEmpty else { note("Missing New Tab row"); return false }
            let destination = CGPoint(x: live.originInWindow.x + today.midX,
                                      y: live.originInWindow.y + min(today.maxY + 12, live.listFrame.maxY - 2))
            await drag(sidePoint(moved, in: live), to: destination)
            guard !alpha.isPinned, !beta.isPinned, space.today.map(\.id) == panes,
                  browser.activeSplit?.tabs == panes, secondary.pinned.first?.bookmarkID == saved.id else {
                note("Failed vertical Today return \(space.today.map(\.displayTitle))"); return false
            }
            note("PASS \(layout) split to nested folder, sidebar to parent, returned to Today in order")
            return await verifySelection()
        }
        guard await click("Bookmarks"), browser.panel == "bookmarks", let pins = strip.pinPanel,
              let origin = strip.panelOrigin,
              let inbox = browser.sortedFavorites.first(where: { $0.url.path == "/inbox" }),
              let reports = browser.sortedFavorites.first(where: { $0.url.path == "/reports" }) else {
            note("Could not open Bookmarks"); return false
        }
        note("Panel \(origin) \(pins.sidebarBounds) strip \(strip.viewport)")
        func point(_ frame: CGRect, _ x: CGFloat = 0.5) -> CGPoint {
            CGPoint(x: origin.x + frame.minX + x * frame.width, y: origin.y + frame.midY)
        }
        func tap(_ point: CGPoint) async {
            await Self.clickHoverAction(window, point: CGPoint(x: point.x, y: bounds.maxY - point.y))
        }
        func revealStrip() async {
            if floating {
                mouse(.mouseMoved, CGPoint(x: column.bounds.width * 0.5, y: layout == "top" ? 2 : bounds.height - 2))
                await pause(0.45)
            }
        }
        guard let inboxFrame = pins.tileFrames[inbox.id], let reportsFrame = pins.tileFrames[reports.id] else {
            note("Missing favourite tiles"); return false
        }
        await drag(point(inboxFrame), to: point(reportsFrame))
        guard browser.sortedFavorites.suffix(2).map(\.id) == [inbox.id, reports.id] else {
            note("Favourites did not reorder \(browser.sortedFavorites.map(\.siteName))"); return false
        }
        note("PASS \(layout) favourite reorder")
        await revealStrip()
        guard let row = strip.frames[alpha.id] ?? strip.frames[beta.id], let folder = pins.folderFrames[nested.id] else {
            note("Missing strip row or nested folder"); return false
        }
        await drag(CGPoint(x: row.minX + 32, y: row.midY), to: point(folder))
        guard alpha.pinFolderID == nested.id, beta.pinFolderID == nested.id, browser.activeSplit?.tabs == panes,
              browser.horizontalTabRows.isEmpty, strip.frames.isEmpty else {
            note("Strip split failed to reach nested folder"); return false
        }
        if space.pinFolders.first(where: { $0.id == nested.id })?.isCollapsed == true { await tap(point(folder, 0.15)) }
        guard let splitRow = pins.rowFrames[alpha.id] ?? pins.rowFrames[beta.id],
              let projectFrame = pins.folderFrames[project.id] else { note("Missing nested split row"); return false }
        await pause(0.32)
        await capture("bookmarks")
        await tap(point(splitRow, 0.25))
        guard browser.currentTab === alpha else { note("Did not select Alpha"); return false }
        await tap(point(splitRow, 0.7))
        guard browser.currentTab === beta, browser.activeSplit?.tabs == panes else { note("Did not select Beta"); return false }
        await drag(point(splitRow, 0.25), to: point(projectFrame))
        guard alpha.pinFolderID == project.id, beta.pinFolderID == project.id,
              let moved = pins.rowFrames[alpha.id] ?? pins.rowFrames[beta.id] else {
            note("Panel folder move failed"); return false
        }
        note("PASS \(layout) strip to nested folder, pane clicks and split move to parent")
        await drag(point(moved, 0.25), to: point(pins.favouritesFrame, 0.16))
        guard let tile = browser.sortedFavorites.first(where: { $0.split != nil }),
              let savedFrame = pins.tileFrames[tile.id], !alpha.isPinned, !beta.isPinned,
              browser.activeSplit?.favoriteID == tile.id else { note("Split to favourite failed"); return false }
        // A new tile can wrap the grid and shift the folder down a row.
        guard let shifted = pins.folderFrames[nested.id] else { note("Missing folder after grid change"); return false }
        await drag(point(savedFrame), to: point(shifted))
        guard alpha.pinFolderID == nested.id, beta.pinFolderID == nested.id,
              browser.activeSplit?.tabs == panes, browser.activeSplit?.favoriteID == nil,
              browser.currentTab === beta, !browser.favorites.contains(where: { $0.id == tile.id }),
              let returned = pins.rowFrames[alpha.id] ?? pins.rowFrames[beta.id] else {
            note("Split favourite to folder: nested \(alpha.pinFolderID == nested.id), panes \(browser.activeSplit?.tabs == panes), linked \(browser.activeSplit?.favoriteID != nil), focus \(browser.currentTab === beta)"); return false
        }
        note("PASS \(layout) split to favourite and back preserves IDs and focus")
        await revealStrip()
        let stripPoint = CGPoint(x: strip.viewport.midX, y: strip.viewport.midY)
        await drag(point(returned, 0.25), to: stripPoint)
        guard !alpha.isPinned, !beta.isPinned, space.today.map(\.id) == panes, browser.activeSplit?.tabs == panes,
              browser.horizontalTabRows.count == 1, browser.horizontalTabRows.first?.split?.tabs == panes else {
            note("Panel split did not return to strip \(strip.viewport)"); return false
        }
        note("PASS \(layout) intact split back to Today")
        guard let inboxTile = pins.tileFrames[inbox.id] else { return false }
        await tap(point(inboxTile))
        guard let favTab = browser.currentTab, favTab.favoriteID == inbox.id else { note("Tile did not open"); return false }
        await revealStrip()
        guard let favRow = strip.frames[favTab.id] else { note("Missing active favourite on strip"); return false }
        await drag(CGPoint(x: favRow.minX + 28, y: favRow.midY), to: point(projectFrame))
        guard favTab.pinFolderID == project.id, favTab.favoriteID == nil, !browser.favorites.contains(where: { $0.id == inbox.id }),
              space.allTabs.filter({ $0.url == inbox.url }).count == 1 else { note("Strip favourite conversion failed"); return false }
        // A selected split and an unrelated tab should travel as one ordered batch.
        let extra = browser.newTab(url: URL(string: "https://example.org/extra"))
        extra.customTitle = "Extra"
        browser.clickSidebarTab(alpha, modifiers: .command, horizontal: true)
        let order = browser.selectedSidebarTabs.map(\.id)
        guard order.count == 3 else { note("Strip selection did not include all panes"); return false }
        await revealStrip()
        await pause(0.35)
        guard let extraFrame = strip.frames[extra.id], let target = pins.folderFrames[nested.id] else { return false }
        await drag(CGPoint(x: extraFrame.minX + 28, y: extraFrame.midY), to: point(target))
        guard space.pinned.filter({ $0.pinFolderID == nested.id }).map(\.id) == order,
              browser.split(containing: beta.id, in: space)?.tabs == panes else {
            note("Bulk move to folder changed order or split"); return false
        }
        browser.clearSidebarPinSelection()
        await pause(0.25)
        await capture("batch")
        guard let extraPin = pins.rowFrames[extra.id] else {
            note("Missing pinned tab: rows \(pins.rowFrames.count), lift \(pins.lift != nil), folders \(space.pinFolders.map(\.isCollapsed)), selected \(order.contains(extra.id))")
            note("Rows \(browser.visibleSidebarPinnedTabs(in: space).map(\.displayTitle)), nested \(space.pinned.filter { $0.pinFolderID == nested.id }.map(\.displayTitle))")
            return false
        }
        await drag(point(extraPin), to: point(pins.listFrame, 0.6))
        guard extra.isPinned, extra.pinFolderID == nil, space.rootPins.last === extra else { note("Unnest to root failed"); return false }
        guard let last = pins.rowFrames[extra.id], let first = space.rootPins.first, let firstFrame = pins.rowFrames[first.id] else { return false }
        await drag(point(last, 0.25), to: CGPoint(x: point(firstFrame).x, y: origin.y + firstFrame.minY + 1))
        guard space.rootPins.first === extra else { note("Root pin reorder failed"); return false }
        note("PASS \(layout) bulk split move, unnest and pin reorder")
        guard let reordered = pins.rowFrames[extra.id] else { return false }
        let start = CGPoint(x: reordered.midX, y: reordered.midY)
        pins.changed(extra, from: start, to: start, in: space, browser: browser)
        guard pins.isLifted(extra.id) else { note("Could not start pin drag"); return false }
        browser.selectSpace(secondary)
        await pause(0.55)
        guard browser.horizontalTabRows.isEmpty, strip.pinPanel === pins, pins.lift == nil, pins.target == nil,
              pins.rowFrames[pin.id] == nil, pins.rowFrames[extra.id] == nil, pins.folderFrames[project.id] == nil,
              pins.rowFrames[saved.id] != nil, pins.tileFrames[reports.id] != nil else {
            note("Stale Space pins"); return false
        }
        browser.selectSpace(personal)
        await pause(0.55)
        guard let personalPanel = strip.pinPanel, personalPanel.rowFrames[other.id] != nil,
              personalPanel.tileFrames[reports.id] == nil else { note("Stale profile favourites"); return false }
        browser.selectSpace(space)
        browser.select(alpha)
        await pause(0.4)
        note("PASS \(layout) active favourite to pin, Space and profile isolation")
        return await verifySelection()
    }

    /// Measure SwiftUI actions that have no tooltip anchor, including rows inside a popover.
    struct SpaceActionMarker: NSViewRepresentable {
        let title: String
        func makeNSView(context: Context) -> NSView { NSView() }
        func updateNSView(_ view: NSView, context: Context) {
            view.identifier = NSUserInterfaceItemIdentifier("SpaceAction." + title)
        }
    }

    /// Closing the last visible Space editor must also remove its page-blocking theme preview.
    private func checkSpaceDismissal(_ window: NSWindow, browser: Browser, layout: String, floating: Bool) async -> Bool {
        guard let content = window.contentView else { return false }
        if browser.intro != nil { browser.skipIntro() }
        if browser.isSidebarDocked == floating { browser.toggleSidebar() }
        let horizontal = layout == "top" || layout == "bottom"
        let space = browser.currentSpace
        let ids = browser.shownSpaces.map(\.id)
        let url = directory.appending(path: "space-dismiss.html")
        let html = """
        <title>Ready</title><style>body{display:grid;place-items:center;margin:0;height:100vh;
        background:#145a64;color:white;font:20px system-ui}</style>
        <body>Page ready<script>let n=0; window.onclick=()=>document.title='Click '+(++n)</script>
        """
        do { try html.write(to: url, atomically: true, encoding: .utf8) }
        catch { note("Space dismissal fixture failed: \(error)"); return false }
        let tab = browser.newTab(url: url)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        guard let web = browser.currentController?.page.view as? WKWebView else { return false }
        for _ in 0..<60 where web.title != "Ready" || web.isLoading { await pause(0.1) }
        guard web.title == "Ready" else { note("Test page did not load"); return false }
        let original = CGEvent(source: nil)?.location
        let acceptedMoves = window.acceptsMouseMovedEvents
        if horizontal { window.acceptsMouseMovedEvents = true }
        defer {
            window.acceptsMouseMovedEvents = acceptedMoves
            if horizontal, let original { CGWarpMouseCursorPosition(original) }
        }
        func move(_ point: CGPoint, in owner: NSWindow) async {
            guard let screen = NSScreen.screens.first else { return }
            let p = owner.convertPoint(toScreen: point)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                    mouseCursorPosition: CGPoint(x: p.x, y: screen.frame.maxY - p.y),
                    mouseButton: .left)?.post(tap: .cghidEventTap)
            await pause(0.15)
        }
        func click(_ title: String, in owner: NSWindow = window, movePointer: Bool = false) async -> Bool {
            guard let root = owner.contentView else { return false }
            for _ in 0..<8 {
                guard let button = anchor(title, in: root) else {
                    note("Missing \(title)"); return false
                }
                let frame = button.convert(button.bounds, to: nil)
                let point = CGPoint(x: frame.midX, y: frame.midY)
                if movePointer {
                    // The sidebar may still be sliding into view during the move.
                    // Reacquire the target until settled, then send exactly one click.
                    await move(point, in: owner)
                    guard let current = anchor(title, in: root) else { continue }
                    let updated = current.convert(current.bounds, to: nil)
                    guard abs(updated.midX - point.x) < 1, abs(updated.midY - point.y) < 1 else { continue }
                }
                await Self.clickHoverAction(owner, point: point)
                return true
            }
            note("Unstable position for \(title)")
            return false
        }
        func sidebarShortcut() async {
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 1, keyDown: down)
                event?.flags = .maskCommand
                event?.postToPid(getpid())
            }
            await pause(0.45)
        }
        let center = CGPoint(x: content.bounds.midX, y: content.bounds.midY)
        func openFromPicker() async -> Bool {
            if !NSApp.isActive || !window.isKeyWindow {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                await pause(0.25)
            }
            await move(center, in: window)
            await pause(0.3)
            guard (anchor("Change Space", in: content) == nil) == floating else {
                note("Unexpected initial tab bar"); return false
            }
            if floating {
                await move(CGPoint(x: center.x, y: layout == "top" ? content.bounds.maxY - 3 : 3), in: window)
                await pause(0.3)
            }
            guard await click("Change Space", movePointer: true), browser.isSpacePickerPresented,
                  let picker = window.childWindows?.first(where: { $0.isVisible && $0.className.contains("Popover") }),
                  await click("New Space…", in: picker, movePointer: true) else {
                note("Could not select New Space from the picker (presented=\(browser.isSpacePickerPresented))"); return false
            }
            for _ in 0..<10 where !(window.firstResponder is NSTextView) { await pause(0.08) }
            guard !browser.isSpacePickerPresented, browser.isSidebarPeeking, browser.isSidebarDocked == !floating,
                  browser.availableCommands().contains(where: { $0.id == "sidebar" && $0.title == "Hide Sidebar" }),
                  let draft = browser.draftSpace, draft.name.isEmpty, browser.displayedThemeSpace === draft,
                  let editor = window.firstResponder as? NSTextView else {
                note("New Space failed: picker=\(browser.isSpacePickerPresented), peeking=\(browser.isSidebarPeeking), draft=\(browser.draftSpace != nil), key=\(window.isKeyWindow), focus=\(window.firstResponder?.className ?? "none")"); return false
            }
            editor.insertText("Unfinished", replacementRange: editor.selectedRange())
            await pause(0.2)
            return draft.name == "Unfinished"
        }
        if floating && !horizontal {
            // Start from a real hover. Opening the draft programmatically skips this path.
            for action in ["Hide Sidebar", "⌘S"] {
                let passed = await checkEdgeHover(window, browser: browser, right: layout == "right") {
                    guard anchor("Lock Sidebar", in: content) != nil else {
                        note("Missing Lock Sidebar on \(layout) reveal")
                        save(window, "missing-lock")
                        return false
                    }
                    guard await click("New Space", movePointer: true) else { return false }
                    for _ in 0..<20 where anchor("Choose Space icon", in: content) == nil { await pause(0.05) }
                    guard let draft = browser.draftSpace, draft.name.isEmpty,
                          anchor("Choose Space icon", in: content) != nil,
                          browser.availableCommands().contains(where: { $0.id == "sidebar" && $0.title == "Hide Sidebar" })
                    else {
                        note("New Space on \(layout): draft=\(browser.draftSpace != nil), peeking=\(browser.isSidebarPeeking), icon=\(anchor("Choose Space icon", in: content) != nil)")
                        save(window, "missing-editor")
                        return false
                    }
                    draft.name = "Unfinished"
                    if action == "⌘S" { await sidebarShortcut() }
                    else if !(await click(action, movePointer: true)) { return false }
                    guard !browser.isSidebarDocked, !Preferences.sidebarDocked, !browser.isSidebarPeeking,
                          browser.draftSpace == nil, anchor("Choose Space icon", in: content) == nil,
                          browser.displayedThemeSpace === space, browser.currentTab === tab,
                          browser.shownSpaces.map(\.id) == ids else {
                        note("\(layout) \(action) after New Space: docked=\(browser.isSidebarDocked), peeking=\(browser.isSidebarPeeking), same draft=\(browser.draftSpace === draft)")
                        return false
                    }
                    return true
                }
                guard passed else { return false }
                note("PASS \(layout) hover → New Space → \(action) dismissed editor without docking")
            }
        }
        let actions = horizontal ? ["Hide Sidebar", "Cancel", "Esc", "⌘S"] : ["Esc", "Hide Sidebar"]
        for (index, action) in actions.enumerated() {
            if horizontal {
                guard await openFromPicker() else { return false }
            } else {
                browser.presentSpaceCreation(name: "Unfinished", moving: tab, movingTabs: [tab])
            }
            browser.draftProfileName = "Unused"
            await pause(0.55)
            guard anchor("Choose Space icon", in: content) != nil else { note("Editor missing"); return false }
            if action == "Esc" {
                sendEscape(to: window)
                await pause(0.5)
            } else if action == "⌘S" {
                await sidebarShortcut()
            } else {
                if !horizontal && floating {
                    // An explicit Always Show selection in Settings still preserves the editor.
                    browser.setSidebarDocked(true)
                    await pause(0.45)
                    guard browser.isSidebarDocked, !browser.isSidebarPeeking,
                          browser.draftSpace?.name == "Unfinished", browser.tabMovingToNewSpace === tab,
                          anchor("Choose Space icon", in: content) != nil else { note("Lock lost draft"); return false }
                }
                guard await click(action, movePointer: horizontal) else { return false }
            }
            let docked = (horizontal || action == "Esc") && !floating
            if horizontal {
                await move(center, in: window)
                let region = CGRect(x: center.x - 120, y: center.y - 55, width: 240, height: 110)
                guard await capturePreview(window.convertToScreen(region), in: window, name: "dismiss-\(index)") != nil else { return false }
            }
            guard browser.draftSpace == nil, browser.draftProfileName.isEmpty, browser.tabMovingToNewSpace == nil,
                  browser.tabsMovingToNewSpace.isEmpty, browser.folderMovingToNewSpace == nil,
                  browser.isSidebarDocked == docked, Preferences.sidebarDocked == docked, !browser.isSidebarPeeking,
                  !browser.isSpacePickerPresented, anchor("Choose Space icon", in: content) == nil,
                  browser.displayedThemeSpace === space, browser.currentSpace === space,
                  browser.currentTab === tab, browser.shownSpaces.map(\.id) == ids else {
                note("\(action) failed: draft=\(browser.draftSpace != nil), docked=\(browser.isSidebarDocked), peeking=\(browser.isSidebarPeeking)")
                return false
            }
            let frame = web.convert(web.bounds, to: nil)
            await Self.clickHoverAction(window, point: CGPoint(x: frame.midX, y: frame.midY))
            guard web.title == "Click \(index + 1)" else { note("Page unresponsive after \(action)"); return false }
            note("PASS \(layout) \(action) restored the same clickable page")
        }
        if floating && !horizontal {
            guard await checkEdgeHover(window, browser: browser, right: layout == "right", whileRevealed: {
                await click("Lock Sidebar", movePointer: true)
            }), browser.isSidebarDocked, browser.draftSpace == nil, await click("Hide Sidebar"),
               !browser.isSidebarDocked else { note("Normal lock or hide failed"); return false }
            note("PASS \(layout) Lock Sidebar and Hide Sidebar outside New Space")
        }
        return true
    }

    private func checkHorizontalSidebar(_ window: NSWindow, browser: Browser, layout: String, floating: Bool) async -> Bool {
        guard let screen = NSScreen.screens.first, let original = CGEvent(source: nil)?.location else { return false }
        if browser.intro != nil { browser.skipIntro() }
        if browser.isSidebarDocked == floating { browser.toggleSidebar() }
        let fixtures = [("Work", "briefcase.fill"), ("Lab", "emoji:🧪"), ("Research", "🧪"), ("Travel", "emoji:✈️")]
        guard browser.shownSpaces.count <= fixtures.count else { return false }
        for _ in browser.shownSpaces.count..<fixtures.count { browser.library.addSpace() }
        for (space, item) in zip(browser.shownSpaces, fixtures) {
            space.name = item.0
            space.symbol = item.1
        }
        browser.selectSpace(browser.shownSpaces[floating ? 1 : 0])
        let pinned = browser.newTab(url: URL(string: "https://example.org/#pin"))
        browser.move(pinned, before: nil, pinned: true, folderID: nil)
        browser.currentSpace.pinsCollapsed = floating
        browser.newTab(url: URL(string: "https://example.com"))
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let acceptedMoves = window.acceptsMouseMovedEvents
        window.acceptsMouseMovedEvents = true
        defer {
            CGWarpMouseCursorPosition(original)
            window.acceptsMouseMovedEvents = acceptedMoves
        }
        await pause(0.7)
        guard let column = browser.horizontalTabDrag.column else { return false }
        let bounds = column.convert(column.bounds, to: nil)
        let away = CGPoint(x: bounds.midX, y: bounds.midY)
        let edge = CGPoint(x: bounds.midX, y: layout == "top" ? bounds.maxY - 3 : bounds.minY + 3)
        func move(_ point: CGPoint) async {
            let p = window.convertPoint(toScreen: point)
            let target = CGPoint(x: p.x, y: screen.frame.maxY - p.y)
            CGWarpMouseCursorPosition(target)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target,
                    mouseButton: .left)?.postToPid(getpid())
            await pause(0.4)
        }
        await move(away)
        var button: NSView? { anchor("Change Space", in: column) }
        guard (button == nil) == floating else { note("Unexpected initial Space selector"); return false }
        if floating { await move(edge) }
        guard pinned.isPinned, browser.horizontalTabDrag.frames.count == 1, button != nil, anchor("Show Sidebar", in: column) == nil else {
            note("Expected Space selector without a sidebar icon"); return false
        }
        let strip = bounds.divided(atDistance: 48, from: layout == "top" ? .maxYEdge : .minYEdge).slice
        _ = await capturePreview(window.convertToScreen(strip), in: window, name: "strip")
        let space = browser.currentSpace
        let name = space.name
        let shortStart = browser.horizontalTabDrag.viewport.minX
        space.name = "A long Space name that needs truncation"
        await pause(0.4)
        _ = await capturePreview(window.convertToScreen(strip), in: window, name: "long-name")
        let longStart = browser.horizontalTabDrag.viewport.minX
        space.name += " even on a wide screen"
        await pause(0.3)
        guard shortStart > 0, longStart > shortStart, browser.horizontalTabDrag.viewport.minX == longStart else {
            note("Unexpected tab positions for short and long names: \(shortStart), \(longStart)")
            return false
        }
        space.name = name
        await pause(0.3)
        note("Space selector fits short names and caps long names PASS")
        guard let trigger = anchor("Change Space", in: column) else { note("Missing Change Space"); return false }
        let frame = trigger.convert(trigger.bounds, to: nil)
        let selector = CGPoint(x: frame.midX, y: frame.midY)
        var picker: NSWindow? {
            window.childWindows?.first { $0.isVisible && $0.className.contains("Popover") }
        }
        let area = bounds.divided(atDistance: 360, from: layout == "top" ? .maxYEdge : .minYEdge).slice
        let preview = window.convertToScreen(area.divided(atDistance: 420, from: .minXEdge).slice)
        func press(_ code: CGKeyCode, flags: CGEventFlags = []) async {
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
                event?.flags = flags
                event?.postToPid(getpid())
            }
            await pause(0.45)
        }
        func openWithShortcut() async -> Bool {
            await press(40, flags: [.maskControl, .maskCommand])
            await pause(0.3)
            guard picker?.firstResponder is NSTextView, browser.isSpacePickerPresented else {
                note("Picker shortcut: presented=\(browser.isSpacePickerPresented), key=\(NSApp.keyWindow?.className ?? "none"), responder=\(String(describing: picker?.firstResponder))")
                _ = await capturePreview(preview, in: window, name: "shortcut-failed")
                return false
            }
            return true
        }
        await move(selector)
        await pause(0.35)
        _ = await capturePreview(preview, in: window, name: "hover")
        await Self.clickHoverAction(window, point: selector)
        await move(away)
        _ = await capturePreview(preview, in: window, name: "picker")
        guard let popup = picker, let editor = popup.firstResponder as? NSTextView, button != nil,
              popup.frame.minX < window.convertPoint(toScreen: selector).x, browser.isSpacePickerPresented,
              (layout == "top" ? popup.frame.midY < window.convertPoint(toScreen: selector).y
                               : popup.frame.midY > window.convertPoint(toScreen: selector).y)
        else { note("Space picker lost its anchor or filter focus: \(String(describing: picker?.firstResponder))"); return false }
        editor.insertText("Orchid QA", replacementRange: editor.selectedRange())
        await pause(0.35)
        _ = await capturePreview(preview, in: window, name: "create")
        await press(53)
        guard editor.string.isEmpty, popup.isVisible, browser.currentSpace === space else {
            note("Escape did not first clear the filter"); return false
        }
        await press(53)
        guard picker == nil, !browser.isSpacePickerPresented, (button == nil) == floating,
              browser.currentSpace === space else { note("Picker did not dismiss cleanly"); return false }
        note("Change Space focus, reveal, filter and Escape PASS")
        guard await openWithShortcut(), let search = picker?.firstResponder as? NSTextView else {
            note("Change Space shortcut did not focus the filter"); return false
        }
        search.insertText("a", replacementRange: search.selectedRange())
        await pause(0.3)
        _ = await capturePreview(preview, in: window, name: "matching")
        await press(125, flags: [.maskNumericPad, .maskSecondaryFn])
        _ = await capturePreview(preview, in: window, name: "arrow")
        await press(36)
        guard browser.currentSpace.name == "Research", picker == nil else {
            note("Arrow and Return selected \(browser.currentSpace.name), query=\(search.string), picker=\(browser.isSpacePickerPresented), key=\(NSApp.keyWindow?.className ?? "none")")
            _ = await capturePreview(preview, in: window, name: "return-failed")
            return false
        }
        guard await openWithShortcut(), let create = picker?.firstResponder as? NSTextView else { return false }
        create.insertText("Orchid QA", replacementRange: create.selectedRange())
        await pause(0.3)
        await press(36)
        guard browser.draftSpace?.name == "Orchid QA", browser.shownSpaces.count == fixtures.count,
              picker == nil else { note("Unmatched filter did not open a named draft"); return false }
        let sidebar = CGRect(x: bounds.minX, y: bounds.minY, width: browser.floatingSidebarWidth + 20, height: bounds.height)
        _ = await capturePreview(window.convertToScreen(sidebar), in: window, name: "space-draft")
        browser.dismissSpaceCreation()
        await pause(0.4)
        let commands = browser.availableCommands()
        guard NSImage(systemSymbolName: SpaceSymbolView.newSpaceIcon, accessibilityDescription: nil) != nil,
              browser.symbol(forCommand: "new-space") == SpaceSymbolView.newSpaceIcon,
              let spaces = NSApp.mainMenu?.item(withTitle: "Spaces")?.submenu,
              spaces.item(withTitle: "New Space…")?.image != nil else {
            note("Missing New Space icon"); return false
        }
        guard commands.contains(where: { $0.id == "new-space" }),
              !commands.contains(where: { $0.id == "new-profile" }),
              let file = NSApp.mainMenu?.item(withTitle: "File")?.submenu,
              !file.items.contains(where: { $0.title.hasPrefix("New Profile") }) else {
            note("Unexpected standalone profile creation action")
            return false
        }
        note("Change Space shortcut, arrow selection and named draft PASS")
        return await checkSettingsCommand(window)
    }

    private func checkSettingsCommand(_ window: NSWindow) async -> Bool {
        func settingsItem() -> NSMenuItem? {
            guard let menu = NSApp.mainMenu?.items.first?.submenu else { return nil }
            menu.update()
            let matches = menu.items.filter { $0.title.hasPrefix("Settings") }
            guard matches.count == 1, let item = matches.first, item.image != nil else {
                note("Expected one Settings item with its icon")
                return nil
            }
            #if compiler(>=6.4)
            if #available(macOS 27.0, *), item.preferredImageVisibility != .visible { return nil }
            #endif
            return item
        }
        guard let item = settingsItem(), item.keyEquivalent == ",", item.keyEquivalentModifierMask == .command
        else { note("Missing default Settings shortcut"); return false }
        let keys = Shortcuts.shared
        keys.set(.preferences, to: KeyCombo(",", [.command, .control]))
        await pause(0.4)
        guard let custom = settingsItem(), custom.keyEquivalent == ",",
              custom.keyEquivalentModifierMask == [.command, .control] else { note("Settings remap failed"); return false }
        keys.reset(.preferences)
        await pause(0.4)
        guard let restored = settingsItem(), restored.keyEquivalentModifierMask == .command,
              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: ",", charactersIgnoringModifiers: ",", isARepeat: false, keyCode: 43),
              NSApp.mainMenu?.performKeyEquivalent(with: event) == true else { note("Settings shortcut failed"); return false }
        await pause(0.65)
        guard let settings = NSApp.keyWindow, settings !== window, settings.isVisible, settingsItem() != nil
        else { note("Settings window did not open"); return false }
        note("One Settings item, remap, reset and Command-comma PASS")
        return true
    }

    /// Exercise the horizontal strip and its actual AppKit popover, including a hidden strip opened by the favicon.
    private func checkSiteControls(_ window: NSWindow, browser: Browser, layout: String, floating: Bool) async -> Bool {
        guard let screen = NSScreen.screens.first,
              let original = CGEvent(source: nil)?.location else { return false }
        if browser.intro != nil { browser.skipIntro() }
        if browser.isSidebarDocked == floating { browser.toggleSidebar() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let acceptedMoves = window.acceptsMouseMovedEvents
        window.acceptsMouseMovedEvents = true
        defer {
            CGWarpMouseCursorPosition(original)
            window.acceptsMouseMovedEvents = acceptedMoves
        }
        let first = browser.newTab(url: URL(string: "https://example.com/#controls"))
        await pause(0.7)
        guard let column = browser.horizontalTabDrag.column else { return false }
        let bounds = column.convert(column.bounds, to: nil)
        let away = CGPoint(x: bounds.midX, y: bounds.midY)
        let edge = CGPoint(x: bounds.midX, y: layout == "top" ? bounds.maxY - 3 : bounds.minY + 3)
        func move(_ point: CGPoint) async {
            let p = window.convertPoint(toScreen: point)
            let target = CGPoint(x: p.x, y: screen.frame.maxY - p.y)
            CGWarpMouseCursorPosition(target)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target,
                    mouseButton: .left)?.postToPid(getpid())
            await pause(0.3)
        }
        func center(_ view: NSView) -> CGPoint {
            view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        }
        var button: NSView? { anchor("Site Controls", in: column) }
        var domain: NSView? { anchor("Edit address", in: column) }
        var search: NSView? { anchor(AddressPrompt.placeholder, in: column) }
        var popovers: [NSWindow] {
            (window.childWindows ?? []).filter { $0.isVisible && $0.className.contains("Popover") }
        }
        if layout == "left" || layout == "right" {
            guard domain == nil, button == nil else { note("Unexpected horizontal address pill"); return false }
            browser.toggleDeveloperModeForCurrentSite()
            await pause(0.35)
            guard domain == nil, button == nil, !browser.availableCommands().contains(where: { $0.id == "site-controls" }),
                  let icon = anchor("Open Sidebar Site Controls", in: column) else { return false }
            await Self.clickHoverAction(window, point: center(icon))
            await pause(0.4)
            guard browser.sidebarSiteMenu == .siteControls, browser.isSidebarPeeking == floating,
                  popovers.count == 1, let menu = popovers.first?.contentView, anchor("Site Settings", in: menu) != nil
            else { note("Missing sidebar Site Controls"); return false }
            note("\(layout) \(floating ? "floating" : "docked") developer favicon opened only sidebar Site Controls PASS")
            return true
        }
        func editCurrent(at point: CGPoint) async -> Bool {
            guard let tab = browser.currentTab, let address = browser.currentAddress else { return false }
            let split = browser.activeSplit?.tabs
            await move(point)
            await Self.clickHoverAction(window, point: point)
            guard browser.commandBar == .editCurrent, let editor = browser.commandField?.currentEditor() as? NSTextView,
                  editor.string == address.absoluteString, !browser.isSidebarPeeking, browser.sidebarSiteMenu == nil,
                  popovers.isEmpty else { note("Address click did not edit \(address)"); return false }
            sendEscape(to: window)
            await move(away)
            guard browser.commandBar == nil, browser.currentTab === tab, browser.currentAddress == address,
                  browser.activeSplit?.tabs == split else { note("Editing changed the active tab or split"); return false }
            note("Edit full URL \(address) and preserve tab PASS")
            return true
        }
        func editDomain() async -> Bool {
            if floating { await move(edge) }
            guard let domain, let button, search == nil, center(domain).x < center(button).x else {
                note("Expected address followed by Site Controls without duplicate search"); return false
            }
            return await editCurrent(at: center(domain))
        }
        func show(_ name: String, favicon: Bool = false) async -> Bool {
            guard (button == nil) == floating else { note("\(name) unexpected initial strip state"); return false }
            if floating && !favicon { await move(edge) }
            guard let trigger = favicon ? anchor("Open Site Controls", in: column) : button else {
                _ = await capturePreview(window.frame, in: window, name: name + "-failed")
                note("\(name) missing trigger at \(window.mouseLocationOutsideOfEventStream), key=\(window.isKeyWindow) active=\(NSApp.isActive) moves=\(window.acceptsMouseMovedEvents) hit=\(column.hitTest(edge)?.className ?? "none")"); return false
            }
            if !floating && !favicon {
                let strip = bounds.divided(atDistance: layout == "top" ? 88 : 46,
                                           from: layout == "top" ? .maxYEdge : .minYEdge).slice
                _ = await capturePreview(window.convertToScreen(strip), in: window, name: name + "-strip")
            }
            let point = center(trigger)
            await move(point)
            await Self.clickHoverAction(window, point: point)
            await move(away)
            guard !browser.isSidebarPeeking, browser.sidebarSiteMenu == .horizontalSiteControls,
                  let button, popovers.count == 1, let panel = popovers.first, let menu = panel.contentView,
                  anchor("Site Settings", in: menu) != nil,
                  (anchor("Split Right", in: menu) != nil) == (browser.activeSplit == nil) else {
                note("\(name) expected one site popover on the strip, found \(popovers.map(\.frame)), route=\(String(describing: browser.sidebarSiteMenu)), strip=\(button != nil)"); return false
            }
            guard search == nil, (domain == nil) == browser.showsPageToolbar,
                  let palette = anchor("Command Palette", in: column), center(button).x < center(palette).x
            else { note("\(name) expected one address editor across the header and tab strip"); return false }
            let pin = window.convertPoint(toScreen: center(button))
            let gap = layout == "top" ? pin.y - panel.frame.maxY : panel.frame.minY - pin.y
            guard abs(gap) < 36, pin.x >= panel.frame.minX, pin.x <= panel.frame.maxX else {
                note("\(name) misplaced popover \(panel.frame) at \(pin)"); return false
            }
            _ = await capturePreview(window.frame, in: window, name: name)
            note("\(layout) \(floating ? "floating" : "docked") \(name) anchored PASS")
            return true
        }
        func dismiss() async -> Bool {
            let key = NSApp.keyWindow ?? window
            sendEscape(to: key)
            await pause(0.45)
            guard popovers.isEmpty, browser.sidebarSiteMenu == nil, (button == nil) == floating else {
                note("Escape in \(key.className) left \(popovers.count) popovers, route=\(String(describing: browser.sidebarSiteMenu)), strip=\(button != nil)"); return false
            }
            return true
        }
        func checkHiddenHeader(_ name: String) async -> Bool {
            guard browser.showsPageToolbar else { return false }
            browser.perform(.toolbar)
            await pause(0.3)
            guard !browser.showsPageToolbar, anchor("Copy URL", in: column) == nil,
                  anchor("Remove from Split View", in: column) == nil, await editDomain(),
                  await show(name + "-hidden"), await dismiss() else { return false }
            browser.perform(.toolbar)
            await pause(0.3)
            return browser.showsPageToolbar
        }
        await move(away)
        guard !browser.showsPageToolbar, await editDomain(), await show("normal"), await dismiss() else { return false }
        if !floating {
            let originalFrame = window.frame
            let originalURL = first.url
            var narrow = originalFrame
            narrow.size.width = 640
            window.setFrame(narrow, display: true)
            first.url = URL(string: "http://long-subdomain-for-the-address-preview.example.com:8080/")
            await pause(0.4)
            let frame = column.convert(column.bounds, to: nil)
            let strip = frame.divided(atDistance: 46, from: layout == "top" ? .maxYEdge : .minYEdge).slice
            _ = await capturePreview(window.convertToScreen(strip), in: window, name: "compact")
            let drag = browser.horizontalTabDrag
            guard let domain, let button, let plus = anchor("New Tab", in: column),
                  domain.bounds.width > 80, center(domain).x < center(button).x, center(button).x < center(plus).x,
                  frame.contains(plus.convert(plus.bounds, to: nil)), let tab = drag.frames[first.id],
                  tab.minX >= drag.viewport.minX, tab.maxX <= drag.viewport.maxX
            else { note("Address or tabs crowded at \(frame.width) points"); return false }
            note("Compact address at \(frame.width) points with \(browser.horizontalTabDrag.viewport.width) for tabs PASS")
            first.url = originalURL
            window.setFrame(originalFrame, display: true)
            await pause(0.3)
        }
        guard browser.availableCommands().contains(where: { $0.id == "site-controls" }) else { return false }
        browser.showCommandBar(.commands)
        await pause(0.3)
        browser.run(command: "site-controls")
        await pause(0.5)
        guard browser.commandBar == nil, !browser.isSidebarPeeking, popovers.count == 1, button != nil,
              await dismiss() else { note("Site Controls command failed"); return false }
        browser.perform(.toolbar)
        await pause(0.3)
        guard browser.showsPageToolbar, await show("regular-header"), await dismiss() else { return false }
        browser.perform(.toolbar)
        await pause(0.3)
        guard !browser.showsPageToolbar, await editDomain() else { return false }
        browser.toggleDeveloperModeForCurrentSite()
        await pause(0.35)
        guard browser.developerModeForCurrentSite, let icon = anchor("Open Site Controls", in: column),
              let copy = anchor("Copy URL", in: column) else { note("Missing developer header"); return false }
        let urlPoint = CGPoint(x: (center(icon).x + center(copy).x) / 2, y: center(icon).y)
        guard await editCurrent(at: urlPoint), await show("developer"), await dismiss(),
              await checkHiddenHeader("developer"),
              await show("developer-favicon", favicon: true), await dismiss() else { return false }
        let second = browser.newTab(url: URL(string: "https://example.org/#controls"))
        browser.splitWith(first)
        await pause(0.5)
        // The active tab is the left half of this 50/50 split. Click its actual header.
        let page = browser.splitDropPageFrame
        let header = CGPoint(x: bounds.minX + page.minX + page.width / 4, y: bounds.maxY - page.minY - 16)
        guard browser.activeSplit != nil, browser.currentTab === second, !browser.developerModeForCurrentSite,
              await editCurrent(at: header), await checkHiddenHeader("normal-split"),
              await show("normal-split") else { return false }
        browser.focusSplitPane(first)
        await pause(0.5)
        guard popovers.isEmpty, browser.sidebarSiteMenu == nil, browser.currentTab === first,
              browser.developerModeForCurrentSite, await checkHiddenHeader("developer-split"),
              await show("developer-split", favicon: true),
              let panel = popovers.first, let menu = panel.contentView, let settings = anchor("Site Settings", in: menu)
        else { note("Split focus did not retarget controls"); return false }
        await Self.clickHoverAction(panel, point: center(settings))
        guard popovers.isEmpty, browser.sidebarSiteMenu == nil, SiteDetailsPage.site(for: browser.currentAddress)?.host == "example.com"
        else { note("Site Settings did not open for the focused pane"); return false }
        note("PASS normal and developer URL, favicon, split focus and dismissal")
        return true
    }

    private func checkTooltips(_ window: NSWindow, browser: Browser, floating: Bool) async -> Bool {
        if browser.intro != nil { browser.skipIntro() }
        if browser.isSidebarDocked == floating { browser.toggleSidebar() }
        _ = browser.newTab(url: URL(string: "about:blank#tooltips"))
        if floating {
            browser.sidebarRevealHoldUntil = .now.addingTimeInterval(15)
            browser.isSidebarPeeking = true
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        await pause(1)
        guard let content = window.contentView, let copy = anchor("Copy Link", in: content),
              let site = anchor("Site Control Center", in: content) else {
            note("Missing address bar tooltip anchors"); return false
        }
        func hints() -> [NSWindow] {
            (window.childWindows ?? []).filter { $0 is NSPanel && $0.ignoresMouseEvents && $0.isVisible }
        }
        func check(_ view: NSView, _ name: String) async -> Bool {
            let rect = window.convertToScreen(view.convert(view.bounds, to: nil))
            guard hints().count == 1, let hint = hints().first, hint.frame.width < 220,
                  hint.frame.contains(CGPoint(x: rect.midX, y: hint.frame.midY)),
                  hint.frame.maxY < rect.minY, !hint.canBecomeKey, window.isKeyWindow else {
                note("Unexpected hint for \(name) near \(rect): \(hints().map(\.frame))"); return false
            }
            return await capturePreview(hint.frame.insetBy(dx: -8, dy: -8).union(rect), in: window, name: name) != nil
        }
        track(copy, .mouseEntered)
        await pause(0.3)
        guard hints().isEmpty else { note("Premature hint"); return false }
        await pause(0.35)
        guard await check(copy, "copy") else { return false }
        track(copy, .mouseExited)
        track(site, .mouseEntered)
        await pause(0.1)
        guard await check(site, "site") else { return false }
        if let drag = NSEvent.mouseEvent(with: .leftMouseDragged, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
            NSApp.postEvent(drag, atStart: true)
        }
        await pause(0.1)
        guard hints().isEmpty else { note("Hint survived drag"); return false }
        track(site, .mouseExited)
        track(copy, .mouseEntered)
        sendEscape(to: window)
        await pause(0.65)
        guard hints().isEmpty else { note("Pending hint survived Escape"); return false }
        track(copy, .mouseExited)
        guard let back = anchor("Back", in: content) else { note("Back button missing"); return false }
        track(back, .mouseEntered)
        await pause(0.65)
        guard hints().isEmpty else { note("Disabled Back showed a hint"); return false }
        track(back, .mouseExited)
        note("PASS delayed first hint, immediate handoff, passive panel, drag and Escape dismissal, disabled Back")
        return true
    }

    /// Exercise the same drag state and measured slots as the live strip, in the disposable library.
    private func checkHorizontalTabs(_ window: NSWindow, browser: Browser, layout: String, floating: Bool) async -> Bool {
        guard layout == "top" || layout == "bottom" else { return false }
        if browser.intro != nil { browser.skipIntro() }
        if browser.isSidebarDocked == floating { browser.toggleSidebar() }
        let drag = browser.horizontalTabDrag
        let space = browser.currentSpace
        let tabs = ["Delta", "Charlie", "Bravo", "Alpha"].map { title in
            let tab = browser.newTab(url: nil)
            tab.customTitle = title
            return tab
        }
        let a = tabs[3], b = tabs[2], c = tabs[1], d = tabs[0]
        var order: [UUID] { browser.horizontalTabRows.map(\.id) }
        func check(_ ok: Bool, _ label: String) -> Bool {
            note("\(layout) \(floating ? "floating" : "docked") \(label) \(ok ? "PASS" : "FAIL")")
            return ok
        }
        func lift(_ id: UUID, selection: Set<UUID>? = nil) -> Bool {
            guard let frame = drag.frames[id] else { note("Missing row in \(drag.viewport)"); return false }
            drag.begin(id, at: CGPoint(x: frame.midX, y: frame.midY), moving: selection ?? [id], in: browser, tint: .accentColor)
            return drag.source == id
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        await pause(0.6)
        browser.revealCurrentTab()
        await pause(0.4)
        guard check(order == [a.id, b.id, c.id, d.id], "fixture"), let second = drag.frames[b.id],
              let first = drag.frames[a.id], lift(a.id) else { note("Missing strip: \(drag.frames)"); return false }
        let near = CGPoint(x: second.minX + 8, y: second.midY + (layout == "top" ? 25 : -25))
        drag.update(at: near, in: browser)
        await pause(0.25)
        guard check(drag.insertion?.target == b.id && drag.offsets[b.id, default: 0] < 0 && order.first == a.id,
                    "near half, vertical drift and live gap") else { return false }
        let strip = CGRect(x: window.frame.minX, y: layout == "top" ? window.frame.maxY - 80 : window.frame.minY,
                           width: min(860, window.frame.width), height: 80)
        _ = await capturePreview(strip, in: window, name: "reorder")
        drag.end(at: near, in: browser)
        await pause(0.2)
        guard check(order == [b.id, a.id, c.id, d.id] && browser.currentTab === a, "active reorder"), lift(a.id) else { return false }
        let left = CGPoint(x: first.minX + 12, y: first.midY)
        drag.update(at: left, in: browser)
        drag.cancel(in: browser)
        drag.end(at: left, in: browser)
        guard check(order == [b.id, a.id, c.id, d.id] && browser.sidebarPageDrop == nil && drag.source == nil,
                    "cancel before mouse-up"), lift(b.id) else { return false }
        let end = CGPoint(x: drag.viewport.maxX - 36, y: drag.viewport.midY)
        drag.end(at: end, in: browser)
        await pause(0.2)
        guard check(order == [a.id, c.id, d.id, b.id] && browser.currentTab === a, "background tab to empty end"),
              browser.undoHorizontalTabMove() else { return false }
        await pause(0.2)
        browser.clickSidebarTab(d, modifiers: .command, horizontal: true)
        let selected = browser.selectedSidebarTodayIDs
        guard check(selected == [a.id, d.id], "Command selection"), lift(d.id, selection: selected),
              let last = drag.frames[d.id] else { return false }
        drag.update(at: CGPoint(x: last.midX - 8, y: last.midY), in: browser)
        guard check(drag.insertion == nil, "small motion keeps gaps between selected tabs") else { return false }
        drag.end(at: left, in: browser)
        guard check(order == [a.id, d.id, b.id, c.id] && browser.currentTab === a,
                    "nonadjacent selection keeps order and focus"), browser.undoHorizontalTabMove() else { return false }
        browser.clearSidebarPinSelection()
        await pause(0.2)
        let page = browser.splitDropPageFrame
        let right = CGPoint(x: page.maxX - 30, y: page.midY)
        guard lift(b.id) else { return false }
        drag.update(at: CGPoint(x: page.minX + 30, y: page.midY), in: browser)
        guard check(browser.sidebarPageDrop?.axis == .sideBySide && browser.sidebarPageDrop?.before == true,
                    "left split preview") else { return false }
        drag.update(at: CGPoint(x: page.midX, y: page.minY + 75), in: browser)
        guard check(browser.sidebarPageDrop?.axis == .stacked && browser.sidebarPageDrop?.before == true,
                    "top split preview") else { return false }
        drag.update(at: right, in: browser)
        await pause(0.24)
        guard let preview = browser.sidebarPageDrop,
              check(!preview.before && preview.axis == .sideBySide && preview.preview.minX >= page.width / 2,
                    "right split preview") else { return false }
        _ = await capturePreview(window.frame, in: window, name: "split")
        drag.end(at: right, in: browser)
        await pause(0.25)
        guard check(browser.activeSplit?.tabs == [a.id, b.id] && browser.currentTab === b, "right split"),
              lift(c.id) else { return false }
        let below = CGPoint(x: page.minX + preview.preview.midX, y: page.maxY - 75)
        drag.update(at: below, in: browser)
        guard check(browser.sidebarPageDrop?.axis == .stacked && browser.sidebarPageDrop?.before == false,
                    "bottom preview on existing split") else { return false }
        drag.end(at: below, in: browser)
        await pause(0.3)
        guard let group = browser.activeSplit, check(group.tabs == [a.id, b.id, c.id] && order == [b.id, d.id],
                                                       "grouped three-pane row"), lift(b.id) else { return false }
        drag.end(at: end, in: browser)
        await pause(0.25)
        browser.clickSidebarTab(d, modifiers: .shift, horizontal: true)
        guard check(order == [d.id, b.id] && browser.activeSplit == group, "split moves as one row"),
              check(browser.selectedSidebarTodayIDs == [b.id, d.id], "Shift selection includes entire split"),
              lift(d.id, selection: browser.selectedSidebarTodayIDs) else { return false }
        drag.update(at: right, in: browser)
        guard check(browser.sidebarPageDrop == nil, "multi-row drag keeps panes intact") else { return false }
        let outside = CGPoint(x: window.frame.width + 80, y: page.midY)
        drag.update(at: outside, in: browser)
        guard check(drag.detaching, "outside window") else { return false }
        drag.end(at: outside, in: browser)
        for _ in 0..<30 {
            if browser.library.windows.contains(where: { $0 !== browser && $0.nsWindow != nil }) { break }
            await pause(0.1)
        }
        guard let other = browser.library.windows.first(where: { $0 !== browser }),
              check(other.currentSpace === space && other.horizontalTabRows.map(\.id) == [d.id, b.id]
                    && other.activeSplit == group && other.currentTab === c && order.isEmpty
                    && browser.currentTab == nil && Set(space.today.map(\.id)) == Set(tabs.map(\.id)),
                    "transfer selected rows, pane layout and focus to one new window") else { return false }

        window.makeKeyAndOrderFront(nil)
        for i in 0..<14 { browser.newTab(url: nil).customTitle = "Long scrollable tab number \(i)" }
        browser.revealCurrentTab()
        await pause(0.5)
        guard let id = order.first, let initial = drag.frames[id], lift(id) else { return false }
        let edge = CGPoint(x: drag.viewport.maxX - 2, y: drag.viewport.midY)
        drag.update(at: edge, in: browser)
        await pause(0.5)
        guard let moved = drag.frames[id], check(moved.minX < initial.minX - 20 && drag.insertion != nil,
                                                  "continuous scroll at trailing edge") else { return false }
        drag.update(at: CGPoint(x: drag.viewport.minX + 2, y: edge.y), in: browser)
        await pause(0.5)
        drag.clear(in: browser)
        return check((drag.frames[id]?.minX ?? moved.minX) > moved.minX + 20, "continuous scroll at leading edge")
    }

    /// Exercise the actual sidebar with synthetic playback state and an overflowing Space strip.
    private func checkSidebarMedia(_ window: NSWindow, browser: Browser, floating: Bool) async -> Bool {
        guard let screen = NSScreen.screens.first, let original = CGEvent(source: nil)?.location else { return false }
        defer { CGWarpMouseCursorPosition(original) }
        if browser.intro != nil { browser.skipIntro() }
        if browser.isSidebarDocked == floating { browser.toggleSidebar() }
        for _ in browser.shownSpaces.count..<max(18, browser.shownSpaces.count) { browser.library.addSpace() }
        guard let first = browser.shownSpaces.first, let last = browser.shownSpaces.last else { return false }
        browser.selectSpace(last)
        for n in 1...30 { browser.newTab(url: nil, select: n == 1).customTitle = "Project \(n)" }
        first.name = "Media"
        let tracks = (1...6).map { n in
            let tab = browser.newTab(url: nil, in: first, select: false)
            tab.customTitle = "Audio \(n)"
            return browser.controller(for: tab)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if floating {
            browser.sidebarRevealHoldUntil = .now.addingTimeInterval(30)
            browser.isSidebarPeeking = true
        }
        await pause(1)
        guard let sidebar = browser.sidebarDragging, let content = window.contentView,
              let area = probe(in: content, sidebarOnly: true) else { return false }
        let footer = sidebar.spaceSwitcherFrame
        // Measure the compact stack even when the pointer started over the player.
        let pointer = CheckPointer(window: window, screen: screen, bounds: content.bounds, browser: browser, check: self)
        pointer.mouse(.mouseMoved, CGPoint(x: sidebar.originInWindow.x + sidebar.listFrame.midX,
                                           y: sidebar.originInWindow.y + sidebar.listFrame.midY))
        await pause(0.25)
        let baseline = sidebar.listFrame.height
        let bounds = area.convert(area.bounds, to: nil)
        let region = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: 280)
        var heights: [CGFloat] = []
        for count in [1, 2, 6, 0] {
            for (index, track) in tracks.enumerated() { track.page.state.isPlayingAudio = index < count }
            await pause(0.55)
            _ = await capturePreview(window.convertToScreen(region), in: window, name: "media-\(count)")
            let used = baseline - sidebar.listFrame.height
            note("Media rows=\(browser.backgroundAudioTabs.count), height used=\(used), footer=\(sidebar.spaceSwitcherFrame)")
            guard browser.backgroundAudioTabs.count == count, footer == sidebar.spaceSwitcherFrame else { return false }
            heights.append(used)
            // Opt in to real favicon requests without joining calls or signing into media sites.
            if count == 2, ProcessInfo.processInfo.environment["ARK_CHECK_MEDIA_SITES"] == "1" {
                let sites = [
                    ("Google Meet", "https://meet.google.com/ark-test-room"),
                    ("YouTube", "https://www.youtube.com/"),
                    ("Spotify", "https://open.spotify.com/"),
                    ("Apple Music", "https://music.apple.com/"),
                    ("SoundCloud", "https://soundcloud.com/"),
                    ("Twitch", "https://www.twitch.tv/")
                ]
                for i in stride(from: 0, to: sites.count, by: 2) {
                    for (track, site) in zip(tracks, sites[i...].prefix(2)) {
                        track.tab.url = URL(string: site.1)
                        track.tab.customTitle = site.0
                    }
                    await pause(2)
                    guard sidebar.spaceSwitcherFrame == footer, baseline - sidebar.listFrame.height == used,
                          await capturePreview(window.convertToScreen(region), in: window, name: "sites-\(i / 2)") != nil
                    else { return false }
                }
            }
        }
        // The same track should lose its subtitle when we enter its Space.
        last.name = "Work"
        browser.newTab(url: nil, in: first).customTitle = "Browse"
        await pause(0.35)
        tracks[0].page.state.isPlayingAudio = true
        for _ in 0..<40 where browser.backgroundAudioTabs.count != 1 || sidebar.listFrame.height == baseline {
            await pause(0.05)
        }
        await pause(0.55)
        let compact = baseline - sidebar.listFrame.height
        note("Same Space media height=\(compact), other Space=\(heights[0]), playing=\(browser.backgroundAudioTabs.count)")
        guard browser.backgroundAudioTabs.count == 1, compact > 0, compact < heights[0],
              await capturePreview(window.convertToScreen(region), in: window, name: "same-space") != nil
        else { return false }

        // With one track per Space the subtitle should swap rows without moving the footer.
        browser.library.move(tracks[1].tab, to: last)
        tracks[1].page.state.isPlayingAudio = true
        for space in [first, last] {
            browser.selectSpace(space)
            await pause(0.55)
            let mixed = baseline - sidebar.listFrame.height
            note("Mixed media in \(space.name), rows=\(browser.backgroundAudioTabs.count), height=\(mixed), footer=\(sidebar.spaceSwitcherFrame)")
            guard await capturePreview(window.convertToScreen(region), in: window, name: "mixed-\(space.name)") != nil,
                  browser.backgroundAudioTabs.count == 2, footer == sidebar.spaceSwitcherFrame,
                  let firstTrack = browser.backgroundAudioTabs.first,
                  mixed == heights[1] - heights[0] + (firstTrack.space.id == space.id ? compact : heights[0])
            else { return false }
        }
        // A legacy horizontal scroller would grow the switcher past its 30-point footer.
        return footer.height > 0 && footer.height <= 30
            && (35...90).contains(heights[0]) && heights[0] < heights[1] && heights[1] < heights[2]
            && heights[2] <= heights[0] + 12 && heights[3] == 0
    }

    /// Exercise the switcher in the check's in-memory library, including two identical symbols.
    private func checkSpaceSwitcher(_ window: NSWindow, browser: Browser, layout: String, floating: Bool) async -> Bool {
        // Let the isolated run exercise animations on a Mac in Low Power Mode.
        if ProcessInfo.processInfo.environment["ARK_CHECK_SPACE_MOTION"] == "1" { Motion.conserve = false }
        if browser.intro != nil { browser.skipIntro() }
        if browser.isSidebarDocked == floating { browser.toggleSidebar() }
        let symbols = ["pin.fill", "briefcase.fill", "briefcase.fill", "emoji:🧪", "star.fill"]
        guard browser.shownSpaces.count <= symbols.count else { return false }
        for _ in browser.shownSpaces.count..<symbols.count { browser.library.addSpace() }
        let spaces = browser.shownSpaces
        for (space, symbol) in zip(spaces, symbols) { space.symbol = symbol }
        spaces[1].name = "Work"
        spaces[2].name = "Home"
        browser.selectSpace(spaces[0])
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let horizontal = layout == "top" || layout == "bottom"
        let liveHover = ProcessInfo.processInfo.environment["ARK_CHECK_SPACE_POINTER"] == "1"
        let originalPointer = liveHover ? CGEvent(source: nil)?.location : nil
        let acceptedMoves = window.acceptsMouseMovedEvents
        defer {
            if let originalPointer { CGWarpMouseCursorPosition(originalPointer) }
            window.acceptsMouseMovedEvents = acceptedMoves
        }
        func movePointer(_ point: CGPoint) {
            guard let screen = NSScreen.screens.first, window.isKeyWindow else { return }
            let screenPoint = window.convertPoint(toScreen: point)
            let target = CGPoint(x: screenPoint.x, y: screen.frame.maxY - screenPoint.y)
            CGWarpMouseCursorPosition(target)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target,
                    mouseButton: .left)?.postToPid(ProcessInfo.processInfo.processIdentifier)
        }
        if liveHover {
            window.acceptsMouseMovedEvents = true
            await pause(0.5)
            movePointer(CGPoint(x: window.frame.width / 2, y: window.frame.height / 2))
            await pause(0.4)
        }
        if horizontal || floating {
            if liveHover && !horizontal {
                guard !browser.isSidebarPeeking else { note("Sidebar already visible before edge hover"); return false }
                movePointer(CGPoint(x: layout == "right" ? window.frame.width - 3 : 3, y: window.frame.height / 2))
            } else {
                // Above and Below expose the vertical switcher via the sidebar button.
                browser.sidebarRevealHoldUntil = .now.addingTimeInterval(30)
                browser.isSidebarPeeking = true
            }
        }
        await pause(0.9)
        guard let sidebar = browser.sidebarDragging, sidebar.spaceFrames.count == 5,
              let content = window.contentView, let area = probe(in: content, sidebarOnly: true) else {
            note("Missing five-Space switcher"); return false
        }
        // A window resize changes every top-origin Y even when the switcher stays put.
        // Compare all slots from the bottom and use current window coordinates for input and captures.
        var bounds: CGRect { area.convert(area.bounds, to: nil) }
        var slots: [UUID: CGRect] {
            let height = bounds.height
            return sidebar.spaceFrames.mapValues { frame in
                CGRect(x: frame.minX, y: height - frame.maxY, width: frame.width, height: frame.height)
            }
        }
        func hover(_ frame: CGRect?) {
            if liveHover {
                movePointer(CGPoint(x: bounds.minX + (frame?.midX ?? bounds.width / 2),
                                    y: bounds.minY + (frame?.midY ?? bounds.height / 2)))
            } else {
                sidebar.trackSpaceSwitcher(at: frame.map { CGPoint(x: $0.midX, y: bounds.height - $0.midY) })
            }
        }
        func post(_ type: NSEvent.EventType, _ x: CGFloat, rise: CGFloat = 0) {
            let at = CGPoint(x: bounds.minX + x, y: bounds.maxY - sidebar.spaceSwitcherFrame.midY + rise)
            if let event = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        // These fixtures have an empty sidebar above the switcher. Measure the hint's position
        // there rather than depending on OCR of a small name and keyboard shortcut.
        func checkFooter(_ name: String, hintAt slot: CGRect? = nil, liftedAt: CGRect? = nil, checkIcons: Bool = true) async -> Bool {
            let footer = window.convertToScreen(CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: 85))
            guard let image = await capturePreview(footer, in: window, name: name) else { return false }
            let scale = CGFloat(image.width) / footer.width
            let pixels = NSBitmapImageRep(cgImage: image)
            if checkIcons {
                // All fixture icons are wider than a four-point dot. Measure each slot
                // independently, excluding the glass tooltip and the window's lower border.
                let row = (image.height * 3 / 5)..<(image.height * 9 / 10)
                for (id, frame) in slots {
                    let expected = sidebar.spaceFrames.count <= 5 || id == browser.selectedSpaceID || frame == slot || frame == liftedAt
                    let columns = Int(frame.minX * scale)..<Int(frame.maxX * scale)
                    let icon = columns.contains { x in
                        guard abs((CGFloat(x) + 0.5) / scale - frame.midX) > 3,
                              let base = pixels.colorAt(x: x, y: row.upperBound)?.usingColorSpace(.deviceRGB) else { return false }
                        return row.contains { y in
                            guard let color = pixels.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                            return abs(color.brightnessComponent - base.brightnessComponent) > 0.15
                        }
                    }
                    guard icon == expected else { note("Unexpected icon at \(frame.midX) in \(name)"); return false }
                }
            }
            var ink = CGRect.null
            for x in stride(from: image.width / 6, to: image.width * 5 / 6, by: 2) {
                guard let base = pixels.colorAt(x: x, y: 0)?.usingColorSpace(.deviceRGB) else { continue }
                for y in stride(from: image.height / 4, to: image.height / 2, by: 2) {
                    if let color = pixels.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                       abs(color.brightnessComponent - base.brightnessComponent) > 0.3 {
                        ink = ink.union(CGRect(x: x, y: y, width: 1, height: 1))
                    }
                }
            }
            guard let slot else { return ink.isNull }
            return !ink.isNull && abs(ink.midX / scale - slot.midX) < 16
        }
        guard await checkFooter("five"), let first = sidebar.spaceFrames[spaces[0].id],
              let fourth = sidebar.spaceFrames[spaces[3].id] else { return false }
        post(.leftMouseDown, first.midX)
        await pause(0.04)
        post(.leftMouseDragged, fourth.midX)
        await pause(0.28)
        let fullRow = await checkFooter("five-drag")
        post(.leftMouseDragged, first.midX)
        await pause(0.1)
        post(.leftMouseUp, first.midX)
        await pause(0.35)
        guard fullRow, browser.shownSpaces.map(\.id) == spaces.map(\.id), browser.currentSpace === spaces[0] else {
            note("Returning to the original slot changed the full row"); return false
        }
        browser.library.addSpace().symbol = "moon.fill"
        await pause(0.5)
        let frames = slots
        let bottom = bounds.minY
        guard frames.count == 6, let work = frames[spaces[1].id], let home = frames[spaces[2].id] else {
            note("Missing six-Space switcher"); return false
        }
        guard await checkFooter("six") else { return false }
        hover(work)
        await pause(0.25)
        guard sidebar.hoveredSpaceID == spaces[1].id, await checkFooter("work", hintAt: work) else {
            note("Missing or misplaced Work hint"); return false
        }
        sidebar.trackSpaceSwitcher(at: CGPoint(x: (work.midX + home.midX) / 2, y: bounds.height - home.midY))
        guard sidebar.hoveredSpaceID != nil else { note("Gap reset the hint"); return false }
        hover(home)
        await pause(0.08)
        guard sidebar.hoveredSpaceID == spaces[2].id, await checkFooter("home-hint", hintAt: home, checkIcons: false) else {
            note("Missing or misplaced Home hint"); return false
        }
        await pause(0.16)
        guard await checkFooter("home", hintAt: home) else { return false }
        guard slots == frames, bounds.minY == bottom else { note("Hover moved the switcher"); return false }
        sendEscape(to: window)
        await pause(0.35)
        guard sidebar.hoveredSpaceID == nil, slots == frames, bounds.minY == bottom,
              browser.currentSpace === spaces[0], await checkFooter("escape") else {
            note("Escape left a hint or changed the switcher"); return false
        }
        if layout == "right" && floating {
            // Reproduce the two-point height change that used to invalidate the click and drag checks.
            var frame = window.frame
            frame.origin.y += 2
            frame.size.height -= 2
            window.setFrame(frame, display: true)
            await pause(0.3)
            guard slots == frames, bounds.minY == bottom else { note("Resize displaced the switcher"); return false }
            note("Right reveal after resize: \(bounds.height) pt sidebar, \(home.minY) pt bottom inset")
        }
        hover(home)
        await pause(0.05)
        hover(nil)
        await pause(0.35)
        guard await checkFooter("exit") else { note("Switcher did not reset on exit"); return false }
        let point = CGPoint(x: bounds.minX + home.midX, y: bounds.minY + home.midY)
        await Self.clickHoverAction(window, point: point)
        guard await checkFooter("selected") else { return false }
        guard browser.currentSpace === spaces[2], slots == frames, bounds.minY == bottom else {
            note("Selected \(browser.currentSpace.name), expected Home. Original slot \(home), current slot \(String(describing: slots[spaces[2].id]))")
            return false
        }
        guard let split = find(content) else { return false }
        await drag(window, split, from: split.convert(point, from: nil), by: work.midX - home.midX,
                   label: "Space reorder")
        await pause(0.45)
        var reordered = frames
        reordered[spaces[1].id] = home
        reordered[spaces[2].id] = work
        guard browser.currentSpace === spaces[2], slots == reordered, bounds.minY == bottom else {
            note("Unexpected Space order or position after drag"); return false
        }
        // Pick up Work off-centre, cross two neighbours, then reverse with some vertical drift.
        let original = browser.shownSpaces.map(\.id)
        let pitch = home.midX - work.midX
        let start = home.midX + 6
        post(.leftMouseDown, start)
        for step in 1...12 {
            await pause(0.02)
            post(.leftMouseDragged, start + pitch * CGFloat(step) / 6)
        }
        await pause(0.25)
        let preview = await checkFooter("drag", liftedAt: frames[spaces[4].id])
        let stable = slots == reordered && browser.shownSpaces.map(\.id) == original
        post(.leftMouseDragged, start + pitch, rise: 17)
        await pause(0.25)
        let reversed = await checkFooter("reverse", liftedAt: frames[spaces[3].id])
        post(.leftMouseUp, start + pitch, rise: 17)
        await pause(0.35)
        var expected = original
        expected.swapAt(2, 3)
        guard preview, stable, reversed, browser.shownSpaces.map(\.id) == expected,
              browser.currentSpace === spaces[2], await checkFooter("dropped") else {
            note("Space preview or reversed drop failed: preview=\(preview) stable=\(stable) reverse=\(reversed)"); return false
        }
        post(.leftMouseDown, start + pitch)
        await pause(0.04)
        post(.leftMouseDragged, start - pitch)
        await pause(0.1)
        post(.leftMouseUp, start - pitch, rise: 60)
        await pause(0.35)
        guard browser.shownSpaces.map(\.id) == expected, await checkFooter("cancelled") else {
            note("Dropping outside the switcher changed the order"); return false
        }
        note("Five and six Spaces, compact drag, reversal, selection and outside cancellation passed")

        for _ in 0..<12 { browser.library.addSpace() }
        await pause(0.5)
        var viewport: CGRect { sidebar.spaceSwitcherFrame }
        // Observe the actual scroll position before releasing. A fixed sleep and an old
        // viewport can report a missed edge even when the entire slot has scrolled into view.
        func waitForSlot(_ id: UUID) async -> Bool {
            let deadline = ContinuousClock.now + .seconds(2.5)
            while ContinuousClock.now < deadline {
                if let frame = sidebar.spaceFrames[id], viewport.insetBy(dx: -1, dy: -1).contains(frame),
                   bounds.minY == bottom, slots[id]?.minY == home.minY {
                    return true
                }
                await pause(0.03)
            }
            note("Slot failed to settle: \(String(describing: sidebar.spaceFrames[id])), viewport=\(viewport), sidebar=\(bounds)")
            return false
        }
        let before = browser.shownSpaces.map(\.id)
        guard let source = before.first(where: { id in sidebar.spaceFrames[id].map(viewport.contains) == true }),
              let origin = sidebar.spaceFrames[source], let last = before.last else { return false }
        post(.leftMouseDown, origin.midX)
        await pause(0.04)
        post(.leftMouseDragged, viewport.maxX - 3)
        let reachedEnd = await waitForSlot(last)
        post(.leftMouseUp, viewport.maxX - 3)
        await pause(0.4)
        guard reachedEnd, browser.shownSpaces.map(\.id) == before.filter({ $0 != source }) + [source],
              browser.currentSpace === spaces[2] else {
            note("Space edge scroll failed: reachedEnd=\(reachedEnd), last=\(browser.shownSpaces.last?.id == source)"); return false
        }
        guard let end = sidebar.spaceFrames[source], let firstID = browser.shownSpaces.first?.id else { return false }
        post(.leftMouseDown, end.midX)
        await pause(0.04)
        post(.leftMouseDragged, viewport.minX + 3)
        let reachedStart = await waitForSlot(firstID)
        post(.leftMouseUp, viewport.minX + 3)
        await pause(0.4)
        guard reachedStart, browser.shownSpaces.map(\.id) == [source] + before.filter({ $0 != source }),
              browser.currentSpace === spaces[2] else { note("Return edge scroll failed"); return false }
        note("Stationary edge drags reached both ends of 18 Spaces and preserved selection (reduced=\(Motion.reduced))")
        guard let offscreen = browser.shownSpaces.last else { return false }
        browser.selectSpace(offscreen)
        guard await waitForSlot(offscreen.id), browser.currentSpace === offscreen else {
            note("An offscreen selection did not scroll back into view"); return false
        }
        guard liveHover, !horizontal else { return true }

        // Open the draft twice, first cancelling and then creating a Space in the disposable library.
        let originalIDs = browser.shownSpaces.map(\.id)
        let away = CGPoint(x: window.frame.width / 2, y: window.frame.height / 2)
        for cancel in [true, false] {
            if floating && !browser.isSidebarPeeking {
                movePointer(CGPoint(x: layout == "right" ? window.frame.width - 3 : 3, y: away.y))
                await pause(0.75)
            }
            guard let button = anchor("New Space", in: content), anchor("Add to Sidebar", in: content) == nil,
                  let command = anchor("Command Palette", in: content) else {
                note("Missing direct New Space action"); return false
            }
            let rect = button.convert(button.bounds, to: nil)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let other = command.convert(command.bounds, to: nil)
            guard (rect.midX < other.midX) == (layout == "right") else { note("Footer actions reversed"); return false }
            movePointer(center)
            await pause(0.75)
            let frame = window.convertToScreen(rect)
            guard let hint = window.childWindows?.first(where: { $0.isVisible && $0.ignoresMouseEvents && $0 is NSPanel }),
                  hint.frame.minX <= frame.midX, hint.frame.maxX >= frame.midX else {
                note("Missing New Space hint"); return false
            }
            if cancel {
                let footer = frame.union(window.convertToScreen(other)).union(hint.frame).insetBy(dx: -8, dy: -6)
                _ = await capturePreview(footer.intersection(window.frame), in: window, name: "new-space")
            }
            await Self.clickHoverAction(window, point: center)
            let opened = browser.draftSpace != nil
            movePointer(away)
            await pause(0.65)
            guard browser.draftSpace?.name == "", browser.shownSpaces.map(\.id) == originalIDs,
                  browser.isSidebarPeeking == floating, !hint.isVisible,
                  let editor = window.firstResponder as? NSTextView else {
                note("New Space click \(center), cancel=\(cancel), opened=\(opened), draft=\(browser.draftSpace != nil), peeking=\(browser.isSidebarPeeking), tooltip=\(hint.isVisible), responder=\(String(describing: window.firstResponder))")
                _ = await capturePreview(window.frame, in: window, name: "draft-failure")
                return false
            }
            editor.insertText("Space QA", replacementRange: editor.selectedRange())
            if cancel { sendEscape(to: window) }
            else { editor.insertNewline(nil) }
            await pause(0.85)
            guard browser.draftSpace == nil, !browser.isSidebarPeeking, browser.isSidebarDocked != floating,
                  cancel ? browser.shownSpaces.map(\.id) == originalIDs && browser.currentSpace === offscreen
                         : browser.shownSpaces.count == originalIDs.count + 1 && browser.currentSpace.name == "Space QA" else {
                note("New Space \(cancel ? "cancel" : "submit") changed the wrong state"); return false
            }
        }
        note("PASS \(layout) New Space button, hint, focus, pointer exit, Escape and creation")
        return true
    }

    /// Drives the mounted sidebar probe with trackpad phases and checks the pixels of its in-flight page.
    private func checkSpaceSwipe(_ window: NSWindow, browser: Browser, right: Bool, floating: Bool) async -> Bool {
        if browser.intro != nil { browser.skipIntro() }
        // Cover the compact switcher during floating swipes and the full row when docked.
        if floating {
            for _ in 0..<max(0, 4 - browser.shownSpaces.count) { browser.library.addSpace() }
        }
        let origin = browser.library.addSpace()
        let neighbor = browser.library.addSpace()
        origin.name = "Meadow"
        neighbor.name = "Lunar"
        browser.selectSpace(origin)
        let source = browser.newTab(url: URL(string: "about:blank#swipe-origin"))
        if browser.isSidebarDocked == floating { browser.toggleSidebar() }
        browser.panel = nil
        await pause(0.6)
        if floating {
            browser.sidebarRevealHoldUntil = .now.addingTimeInterval(60)
            browser.isSidebarPeeking = true
            await pause(0.5)
        }
        var sidebarProbe: HorizontalSwipeArea.Probe?
        var lastFrame: CGRect?
        for _ in 0..<30 {
            // Wait for WebKit's first URL and the initial window sizing pass
            // before treating a change in either as a side effect of the swipe.
            let frame = browser.sidebarDragging?.spaceFrames[origin.id]
            if browser.currentTab === source, browser.currentAddress != nil,
               frame != nil, frame == lastFrame, let content = window.contentView,
               let candidate = probe(in: content, sidebarOnly: true),
               candidate.window === window {
                sidebarProbe = candidate
                break
            }
            lastFrame = frame
            await pause(0.1)
        }
        guard let area = sidebarProbe else {
            let split = find(window.contentView)
            note("Sidebar not ready: visible=\(window.isVisible), docked=\(browser.isSidebarDocked), peeking=\(browser.isSidebarPeeking), columns=\(split.map(frames) ?? "none"), probe=\(window.contentView.flatMap { probe(in: $0) } != nil), footerIcons=\(browser.sidebarDragging?.spaceFrames.count ?? -1), intro=\(String(describing: browser.intro))")
            save(window, "missing-swipe-area")
            return false
        }
        let width = area.bounds.width
        let iconRect = browser.sidebarDragging?.spaceFrames[origin.id]
        let initialAddress = browser.currentAddress
        var time = ProcessInfo.processInfo.systemUptime
        @discardableResult func send(_ phase: NSEvent.Phase, _ dx: CGFloat = 0, dy: CGFloat = 0,
                                     after: TimeInterval = 0.02, momentum: NSEvent.Phase = []) -> Bool {
            time += after
            return LayoutSwipeEvent.send(to: area, phase: phase, dx: dx, dy: dy, momentum: momentum, time: time)
        }

        save(window, "swipe-start")
        let restingX = Motion.reduced ? swipeLabelX(origin.name, in: area, window: window) : nil
        send(.began)
        guard !send(.changed, 2, dy: -18), !send(.changed, -width * 0.7, dy: -4) else {
            note("Vertical scroll was intercepted after its horizontal drift"); return false
        }
        send(.ended)
        guard browser.currentSpace === origin else { return false }

        send(.began)
        send(.changed, -width * 0.55)
        await pause(0.15)
        guard browser.currentSpace === origin, browser.currentTab === source, browser.currentAddress == initialAddress,
              let iconRect, iconRect == browser.sidebarDragging?.spaceFrames[origin.id] else {
            note("A partial swipe changed the active page or moved the Space switcher"); return false
        }
        save(window, "swipe-half")
        if Motion.reduced {
            guard let restingX, let currentX = swipeLabelX(origin.name, in: area, window: window),
                  abs(currentX - restingX) <= 2, swipeLabelX(neighbor.name, in: area, window: window) == nil else {
                note("Reduce Motion moved the current title or revealed the neighboring Space"); return false
            }
            note("Reduce Motion kept the origin title stationary and the neighboring title offscreen")
        } else {
            let firstX = swipeLabelX(neighbor.name, in: area, window: window)
            send(.changed, -width * 0.22)
            await pause(0.15)
            let secondX = swipeLabelX(neighbor.name, in: area, window: window)
            guard let firstX, let secondX, firstX - secondX > width * 0.10 else {
                note("Neighboring Space title did not track the swipe: \(String(describing: firstX)) -> \(String(describing: secondX))"); return false
            }
            note("In-flight neighboring Space title moved from x=\(Int(firstX)) to \(Int(secondX))")
        }
        send(.cancelled)
        await pause(0.45)
        guard browser.currentSpace === origin, browser.currentTab === source else { note("Cancelled swipe changed Space"); return false }

        send(.began)
        send(.changed, -width * 0.65)
        send(.changed, width * 0.63)
        send(.ended, after: 0.35)
        await pause(0.45)
        guard browser.currentSpace === origin else { note("Reversed swipe selected another Space"); return false }

        send(.began)
        send(.changed, -width * 0.7)
        send(.ended, after: 0.35)
        await pause(0.45)
        guard browser.currentSpace === neighbor else { note("Released swipe did not select its neighbor"); return false }
        save(window, "swipe-committed")

        // A short, fast flick back commits once. Its inertial tail cannot start another page.
        send(.began)
        send(.changed, width * 0.075, after: 0.012)
        send(.changed, width * 0.075, after: 0.012)
        send(.ended, after: 0.006)
        send([], width, momentum: .began)
        send([], width, momentum: .changed)
        send([], momentum: .ended)
        await pause(0.45)
        guard browser.currentSpace === origin, browser.currentTab === source,
              !floating || browser.isSidebarPeeking else { note("Flick or momentum selected the wrong Space or hid the sidebar"); return false }
        guard let first = browser.shownSpaces.first, let last = browser.shownSpaces.last else { return false }
        for (edge, pull) in [(first, width), (last, -width)] {
            browser.selectSpace(edge)
            await pause(0.25)
            send(.began)
            send(.changed, pull)
            send(.ended)
            await pause(0.45)
            guard browser.currentSpace === edge else { note("Boundary swipe wrapped to another Space"); return false }
        }
        note("First and last Spaces stayed selected after outward swipes")
        note("Swipe release, cancellation, reversal, vertical scrolling and flick passed (floating=\(floating), right=\(right), reduced=\(Motion.reduced))")
        return true
    }

    /// Measured from the sidebar's leading edge in its rendered bitmap, independent of pager state.
    private func swipeLabelX(_ title: String, in area: NSView, window: NSWindow) -> CGFloat? {
        labelBounds(title, in: area, window: window).map { $0.minX * area.bounds.width }
    }

    /// Normalized bounds within the rendered area, with the origin at its lower-left corner.
    private func labelBounds(_ title: String, in area: NSView, window: NSWindow) -> CGRect? {
        guard let view = window.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let full = rep.cgImage else { return nil }
        let frame = area.convert(area.bounds, to: view)
        let scale = CGFloat(full.width) / view.bounds.width
        let top = view.isFlipped ? frame.minY : view.bounds.maxY - frame.maxY
        let rect = CGRect(x: frame.minX * scale, y: top * scale, width: frame.width * scale, height: frame.height * scale)
        guard let sidebar = full.cropping(to: rect.integral) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        do { try VNImageRequestHandler(cgImage: sidebar, options: [:]).perform([request]) }
        catch { note("Could not read sidebar image: \(error)"); return nil }
        return request.results?.first {
            $0.topCandidates(1).first?.string.localizedCaseInsensitiveContains(title) == true
        }?.boundingBox
    }

    private func checkSpaceHover(_ window: NSWindow, browser: Browser, right: Bool, floating: Bool) async -> Bool {
        guard let content = window.contentView, let screen = NSScreen.screens.first,
              let original = CGEvent(source: nil)?.location else { return false }
        let acceptedMoves = window.acceptsMouseMovedEvents
        defer {
            CGWarpMouseCursorPosition(original)
            window.acceptsMouseMovedEvents = acceptedMoves
        }
        window.acceptsMouseMovedEvents = true
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let space = browser.currentSpace
        let other = browser.newTab(url: URL(string: "about:blank#other"))
        let pin = browser.newTab(url: URL(string: "about:blank#child"))
        browser.createFolder(named: "Hover QA", with: [pin, other], in: space)
        guard let folderID = pin.pinFolderID else { note("Missing hover-test folder"); return false }
        if browser.isSidebarDocked == floating { browser.toggleSidebar() }
        await pause(1)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let bounds = content.bounds
        @MainActor func move(_ x: CGFloat, _ y: CGFloat) async {
            let p = window.convertPoint(toScreen: NSPoint(x: x, y: bounds.height - y))
            let target = CGPoint(x: p.x, y: screen.frame.maxY - p.y)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target,
                    mouseButton: .left)?.post(tap: .cghidEventTap)
            await pause(0.5)
        }
        await move(bounds.midX, bounds.midY)
        if floating {
            await move(right ? bounds.maxX - 3 : 3, bounds.midY)
            guard browser.isSidebarPeeking else { note("Floating header did not reveal"); return false }
        }
        guard let dragging = browser.sidebarDragging, let folder = dragging.folderFrames[folderID],
              let row = dragging.rowFrames[pin.id] else { note("Missing expanded header or pin geometry"); return false }
        // The expanded Space header is 36 pt high, with 2 pt between the header and the first folder.
        let x = dragging.originInWindow.x + folder.midX
        let y = dragging.originInWindow.y + folder.minY - 20
        let blankY = bounds.maxY - 65
        @MainActor func sample(_ name: String, centerY: CGFloat) -> Double? {
            guard let view = content.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let image = rep.cgImage else { return nil }
            let scale = CGFloat(image.width) / view.bounds.width
            let header = CGRect(x: (x - folder.width / 2) * scale, y: (centerY - 18) * scale,
                                width: folder.width * scale, height: 36 * scale)
            guard let crop = image.cropping(to: header.integral) else { return nil }
            let pixels = NSBitmapImageRep(cgImage: crop)
            try? pixels.representation(using: .png, properties: [:])?.write(to: directory.appending(path: "space-\(name).png"))
            guard let color = pixels.colorAt(x: pixels.pixelsWide * 2 / 3, y: pixels.pixelsHigh / 2)?.usingColorSpace(.sRGB) else { return nil }
            return Double(color.redComponent + color.greenComponent + color.blueComponent) / 3
        }
        await move(x, blankY)
        let folderY = dragging.originInWindow.y + folder.midY
        guard let idle = sample("idle", centerY: y), let folderIdle = sample("folder-idle", centerY: folderY) else { return false }
        let disclosureX = dragging.originInWindow.x + folder.minX + 18
        let labelX = dragging.originInWindow.x + folder.minX + 58
        await move(labelX, y)
        guard let hover = sample("hover", centerY: y), abs(hover - idle) > 0.025 else {
            let screenPoint = NSEvent.mouseLocation
            let eventWindow = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0)
            note("Windows: target=\(window.windowNumber) top=\(eventWindow) front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "unknown") sheet=\(window.attachedSheet?.className ?? "none")")
            note("Space hover missing: target=\(labelX),\(y) pointer=\(window.mouseLocationOutsideOfEventStream) key=\(window.isKeyWindow) peeking=\(browser.isSidebarPeeking)")
            save(window, "missing-space-hover")
            return false
        }
        await move(disclosureX, y)
        let disclosure = NSPoint(x: disclosureX, y: bounds.height - y)
        await Self.clickHoverAction(window, point: disclosure)
        guard space.pinsCollapsed else { note("Disclosure did not collapse"); return false }
        await Self.clickHoverAction(window, point: disclosure)
        guard !space.pinsCollapsed else { note("Disclosure did not expand"); return false }
        for (name, targetY) in [("child", dragging.originInWindow.y + row.midY), ("blank", blankY)] {
            await move(labelX, y)
            await move(x, targetY)
            guard let after = sample(name, centerY: y), abs(after - idle) < abs(hover - idle) * 0.45 else {
                note("Space header stayed highlighted over \(name)"); return false
            }
        }
        await move(labelX, folderY)
        guard let folderHover = sample("folder-hover", centerY: folderY), abs(folderHover - folderIdle) > 0.025 else {
            note("Folder hover did not appear"); return false
        }
        await move(labelX, dragging.originInWindow.y + row.midY)
        guard let folderAfter = sample("folder-exit", centerY: folderY), abs(folderAfter - folderIdle) < abs(folderHover - folderIdle) * 0.45 else {
            note("Folder stayed highlighted over its child"); return false
        }
        await move(labelX, y)
        await move(bounds.midX, bounds.midY)
        if floating {
            guard !browser.isSidebarPeeking else { note("Sidebar stayed open over page"); return false }
            await move(right ? bounds.maxX - 3 : 3, bounds.midY)
        }
        guard let after = sample("page-exit", centerY: y), abs(after - idle) < abs(hover - idle) * 0.45 else {
            note("Space header stayed highlighted after page exit"); return false
        }
        note("Space and folder hover cleared (floating=\(floating), right=\(right))")
        return true
    }

    private func checkSplitCloses(_ window: NSWindow, browser: Browser, right: Bool) async -> Bool {
        let space = browser.currentSpace
        let control = browser.newTab(url: nil)
        if browser.isSidebarDocked { browser.toggleSidebar(); await pause(1) }
        for count in [2, 3] {
            for index in 0..<count {
                let panes = (0..<count).map { _ in browser.newTab(url: nil) }
                browser.openSidebarSelectionInSplit(panes)
                let ids = panes.map(\.id)
                let target = ids[index]
                let survivors = ids.filter { $0 != target }
                guard browser.activeSplit?.tabs == ids, let focused = browser.currentTab?.id else {
                    note("Failed to set up a \(count)-pane Today split"); return false
                }
                let initialTabs = Set(space.today.map(\.id))
                let passed = await checkEdgeHover(window, browser: browser, right: right) {
                    guard let rowTab = browser.visibleSidebarTodayTabs(in: space).first(where: { ids.contains($0.id) }),
                          let dragging = browser.sidebarDragging, let row = dragging.rowFrames[rowTab.id],
                          let content = window.contentView else { return false }
                    if index == 0 { save(window, "hover-split-\(count)") }
                    // Equal titles give each split member the same width. Each pair of members
                    // has a divider and two 4-point gaps; the close target is 18 points wide.
                    let dividerGap: CGFloat = 9
                    let memberWidth = (row.width - 16 - CGFloat(count - 1) * dividerGap) / CGFloat(count)
                    let closeX = row.minX + 8 + CGFloat(index + 1) * memberWidth + CGFloat(index) * dividerGap - 9
                    let point = NSPoint(x: dragging.originInWindow.x + closeX,
                                        y: content.bounds.height - dragging.originInWindow.y - row.midY)
                    await Self.clickHoverAction(window, point: point)
                    let remaining = browser.activeSplit?.tabs ?? [browser.currentTab?.id].compactMap { $0 }
                    let correctFocus = browser.currentTab.map { survivors.contains($0.id) && (focused == target || $0.id == focused) } ?? false
                    let closedOnlyTarget = Set(space.today.map(\.id)) == initialTabs.subtracting([target])
                    let valid = remaining == survivors && correctFocus && closedOnlyTarget
                    note("Closed pane \(index + 1)/\(count) from hover: survivors and focus correct=\(valid)")
                    return valid
                }
                guard passed else { return false }
                browser.select(control)
                for pane in panes where pane.id != target { browser.close(pane) }
            }
        }
        return true
    }

    private func checkEdgeHover(_ window: NSWindow, browser: Browser, right: Bool,
                                whileRevealed: @MainActor () async -> Bool = { true }) async -> Bool {
        guard let screen = NSScreen.screens.first, let bounds = window.contentView?.bounds,
              let original = CGEvent(source: nil)?.location else { return false }
        let acceptedMouseMoves = window.acceptsMouseMovedEvents
        window.acceptsMouseMovedEvents = true
        defer {
            CGWarpMouseCursorPosition(original)
            window.acceptsMouseMovedEvents = acceptedMouseMoves
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        await pause(0.3)
        func move(to x: CGFloat) {
            let point = window.convertPoint(toScreen: NSPoint(x: x, y: bounds.midY))
            let target = CGPoint(x: point.x, y: screen.frame.maxY - point.y)
            CGWarpMouseCursorPosition(target)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target,
                    mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        move(to: bounds.midX)
        await pause(0.6)
        guard !browser.isSidebarPeeking else { return false }
        move(to: right ? bounds.maxX - 3 : 3)
        await pause(0.6)
        guard browser.isSidebarPeeking else {
            let point = window.mouseLocationOutsideOfEventStream
            note("Hover miss at \(point), window key=\(window.isKeyWindow), front=\(NSApp.isActive), bounds=\(bounds)")
            return false
        }
        guard await whileRevealed() else { return false }
        move(to: bounds.midX)
        await pause(0.7)
        return !browser.isSidebarPeeking
    }

    /// Deliver a click at a window point without changing the physical pointer position.
    private static func clickHoverAction(_ window: NSWindow, point: NSPoint) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                              context: nil, eventNumber: 0, clickCount: 1, pressure: 0) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        try? await Task.sleep(for: .milliseconds(400))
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

    private func checkCollapsedFolder(_ window: NSWindow, browser: Browser, right: Bool, floating: Bool) async -> Bool {
        guard let content = window.contentView, let screen = NSScreen.screens.first,
              let original = CGEvent(source: nil)?.location else { return false }
        defer { CGWarpMouseCursorPosition(original) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if browser.intro != nil { browser.skipIntro() }
        let space = browser.library.addSpace()
        if ProcessInfo.processInfo.environment["ARK_CHECK_FOLDER_GRADIENT"] == "1" {
            space.gradient = .init(colours: ["#186C71", "#803875"], angle: 135, grain: false)
        }
        browser.selectSpace(space)
        let cedar = browser.newTab(url: URL(string: "about:blank#cedar"))
        let orchid = browser.newTab(url: URL(string: "about:blank#orchid"))
        cedar.customTitle = "Cedar"
        orchid.customTitle = "Orchid"
        browser.createFolder(named: "Field notes", with: [cedar, orchid], in: space)
        let outside = browser.newTab(url: URL(string: "about:blank#outside"))
        outside.customTitle = "Outside"
        guard let id = cedar.pinFolderID, orchid.pinFolderID == id else { return false }
        space.togglePinFolder(id)
        cedar.lastActive = Date.now.addingTimeInterval(-7200)
        orchid.lastActive = Date.now.addingTimeInterval(-180)
        if browser.isSidebarDocked == floating { browser.toggleSidebar() }
        await pause(0.8)

        func mouse(_ point: CGPoint, click: Bool = false) {
            let target = CGPoint(x: point.x, y: screen.frame.maxY - point.y)
            for type in click ? [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] : [.mouseMoved] {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: target,
                        mouseButton: .left)?.post(tap: .cghidEventTap)
            }
        }
        func popover() -> NSWindow? {
            window.childWindows?.first { $0.isVisible && $0.className.contains("Popover") }
        }
        func hoverForPreview(at point: CGPoint) async -> NSWindow? {
            mouse(point)
            for _ in 0..<25 {
                await pause(0.1)
                if let panel = popover(), panel.frame.width > 0 { return panel }
            }
            return nil
        }
        func controlTab() async {
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 48, keyDown: down)
                event?.flags = .maskControl
                event?.postToPid(getpid())
            }
            await pause(0.12)
            let release = CGEvent(keyboardEventSource: nil, virtualKey: 59, keyDown: false)
            release?.type = .flagsChanged
            release?.flags = []
            release?.postToPid(getpid())
        }
        func revealFloatingSidebar() async {
            guard floating, !browser.isSidebarPeeking else { return }
            mouse(window.convertPoint(toScreen: CGPoint(x: right ? content.bounds.maxX - 3 : 3, y: content.bounds.midY)))
            await pause(0.8)
            if !browser.isSidebarPeeking {
                note("Sidebar failed to reveal at \(window.mouseLocationOutsideOfEventStream), bounds=\(content.bounds), front=\(NSApp.isActive), key=\(window.isKeyWindow)")
            }
        }
        await revealFloatingSidebar()
        guard let label = labelBounds("Field notes", in: content, window: window) else {
            note("Folder label is not visible"); return false
        }
        let bounds = content.convert(content.bounds, to: nil)
        let heading = window.convertPoint(toScreen: CGPoint(x: bounds.minX + label.midX * bounds.width,
                                                           y: bounds.minY + label.midY * bounds.height))
        let blank = CGPoint(x: heading.x, y: window.frame.minY + 80)
        func visible(_ name: String) -> Bool {
            guard let sidebar = probe(in: content, sidebarOnly: true) else { return false }
            return swipeLabelX(name, in: sidebar, window: window) != nil
        }
        func stillCollapsed() -> Bool { space.pinFolders.first { $0.id == id }?.isCollapsed == true }
        mouse(blank)
        await pause(0.4)
        guard !visible("Cedar"), !visible("Orchid") else { note("Folder did not start collapsed"); return false }
        let responder = window.firstResponder
        guard let panel = await hoverForPreview(at: heading),
              right ? panel.frame.midX < heading.x : panel.frame.midX > heading.x else {
            let children = window.childWindows?.map { "\($0.className) \($0.isVisible) \($0.frame)" } ?? []
            note("No page-facing folder preview at \(heading). Child windows: \(children)")
            return false
        }
        let modes: [NSAppearance.Name] = [.aqua, .darkAqua]
        let mode = panel.effectiveAppearance.bestMatch(from: modes)
        let expected = UserDefaults.standard.string(forKey: ArkAppearance.key)
        guard mode == window.effectiveAppearance.bestMatch(from: modes),
              expected != "light" || mode == .aqua, expected != "dark" || mode == .darkAqua else {
            note("Preview appearance differs from the requested window appearance"); return false
        }
        note("Folder preview appearance=\(mode?.rawValue ?? "unknown"), gradient=\(space.gradient != nil)")
        let labels = [cedar.displayTitle, orchid.displayTitle, cedar.lastActive.formatted(.relative(presentation: .named)),
                      orchid.lastActive.formatted(.relative(presentation: .named))]
        guard await checkFolderPreviewImage(panel, in: window, labels: labels) else { return false }
        guard browser.currentTab === outside else { note("Hover switched the active page"); return false }
        guard window.isKeyWindow, window.firstResponder === responder else {
            note("Hover moved keyboard focus: key=\(window.isKeyWindow), same responder=\(window.firstResponder === responder)")
            return false
        }
        mouse(blank)
        await pause(0.8)
        guard popover() == nil else { note("Preview stayed after exit"); return false }
        await controlTab()
        await pause(0.5)
        guard browser.currentTab === orchid, stillCollapsed(), visible("Orchid"), !visible("Cedar") else {
            note("Control-Tab return: active=\(browser.currentTab?.displayTitle ?? "none"), collapsed=\(stillCollapsed()), Orchid=\(visible("Orchid")), Cedar=\(visible("Cedar"))")
            return false
        }
        save(window, "returned-child")
        await controlTab()
        await pause(0.5)
        guard browser.currentTab === outside, visible("Orchid"), !visible("Cedar") else {
            note("Returned child disappeared on switching away"); return false
        }
        guard let reopened = await hoverForPreview(at: heading) else { note("Preview did not reopen"); return false }
        let lowerRow = CGPoint(x: reopened.frame.midX, y: reopened.frame.minY + 25)
        mouse(lowerRow)
        await pause(0.6)
        guard popover() != nil else { note("Preview closed while crossing into it"); return false }
        mouse(lowerRow, click: true)
        await pause(0.6)
        guard browser.currentTab === cedar, popover() == nil, stillCollapsed() else {
            note("After choosing Cedar: active=\(browser.currentTab?.displayTitle ?? "none"), preview=\(popover() != nil), collapsed=\(stillCollapsed())")
            return false
        }
        await revealFloatingSidebar()
        guard visible("Cedar"), !visible("Orchid") else {
            note("Cedar did not replace Orchid under the collapsed folder"); return false
        }
        // Cedar is the most recent item. Return must choose the filtered match instead.
        func searchField(in view: NSView) -> NSSearchField? {
            if let field = view as? NSSearchField { return field }
            return view.subviews.lazy.compactMap { searchField(in: $0) }.first
        }
        guard let preview = await hoverForPreview(at: heading), let root = preview.contentView,
              let field = searchField(in: root) else { note("Missing folder search field"); return false }
        let search = preview.convertToScreen(field.convert(field.bounds, to: nil))
        mouse(CGPoint(x: search.midX, y: search.midY), click: true)
        await pause(0.3)
        guard preview.isKeyWindow, field.currentEditor() != nil else {
            note("Folder search did not gain keyboard focus after click, key=\(preview.isKeyWindow), editor=\(field.currentEditor() != nil)")
            return false
        }
        func press(_ key: CGKeyCode, text: String = "") {
            let characters = Array(text.utf16)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
                if !characters.isEmpty {
                    event?.keyboardSetUnicodeString(stringLength: characters.count, unicodeString: characters)
                }
                event?.postToPid(getpid())
            }
        }
        press(31, text: "Orch")
        await pause(0.6)
        let filtered = preview.convertToScreen(field.convert(field.bounds, to: nil))
        guard field.stringValue == "Orch", browser.currentTab === cedar, preview.isVisible,
              preview.isKeyWindow, filtered.contains(NSEvent.mouseLocation) else {
            note("Folder search before Return: query=\(field.stringValue), key=\(preview.isKeyWindow), pointer=\(NSEvent.mouseLocation), field=\(search) -> \(filtered)")
            return false
        }
        press(36)
        await pause(0.6)
        await revealFloatingSidebar()
        guard browser.currentTab === orchid, stillCollapsed(), popover() == nil, visible("Orchid"), !visible("Cedar") else {
            note("Folder search after Return: active=\(browser.currentTab?.displayTitle ?? "none"), collapsed=\(stillCollapsed()), panel=\(popover() != nil), peeking=\(browser.isSidebarPeeking), key=\(window.isKeyWindow), Orchid=\(visible("Orchid")), Cedar=\(visible("Cedar"))")
            save(window, "search-return")
            return false
        }
        guard await hoverForPreview(at: heading) != nil else { note("Missing preview before clicking folder"); return false }
        mouse(heading, click: true)
        await pause(0.6)
        guard !stillCollapsed(), popover() == nil, visible("Cedar"), visible("Orchid") else {
            note("Clicking the folder with its preview open did not expand it"); return false
        }
        note("Hover, relative times, dismissal, Control-Tab return, preview selection, search and folder expansion passed (right=\(right), floating=\(floating))")
        return true
    }

    /// Liquid Glass is composited by WindowServer and is missing from an NSView's cached bitmap.
    private func capturePreview(_ region: CGRect, in window: NSWindow, name: String, fullWindow: String? = nil) async -> CGImage? {
        do {
            let content = try await SCShareableContent.currentProcess
            guard let owner = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
                note("QA window unavailable for capture"); return nil
            }
            let filter = SCContentFilter(desktopIndependentWindow: owner)
            let config = SCStreamConfiguration()
            config.includeChildWindows = true
            config.ignoreShadowsSingleWindow = true
            config.showsCursor = false
            let scale = window.backingScaleFactor
            let frame = window.frame
            config.width = Int(frame.width * scale)
            config.height = Int(frame.height * scale)
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let rect = CGRect(x: (region.minX - frame.minX) * scale, y: (frame.maxY - region.maxY) * scale,
                              width: region.width * scale, height: region.height * scale)
            guard let preview = image.cropping(to: rect.integral) else { return nil }
            if let fullWindow {
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                    .write(to: directory.appending(path: "\(fullWindow).png"))
            }
            try NSBitmapImageRep(cgImage: preview).representation(using: .png, properties: [:])?
                .write(to: directory.appending(path: "\(name).png"))
            return preview
        } catch {
            note("Could not capture \(name): \(error)")
            return nil
        }
    }

    private func checkFolderPreviewImage(_ panel: NSWindow, in window: NSWindow, labels: [String]) async -> Bool {
        guard let preview = await capturePreview(panel.frame, in: window, name: "hover-preview",
                                                 fullWindow: "folder-window") else { return false }
        do {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .fast
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: preview).perform([request])
            let text = request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") ?? ""
            let missing = labels.filter { !text.localizedCaseInsensitiveContains($0) }
            if !missing.isEmpty { note("Missing visible preview text: \(missing)") }
            return missing.isEmpty
        } catch {
            note("Could not inspect folder preview: \(error)")
            return false
        }
    }

    private func checkFolderPinHover(_ window: NSWindow, browser: Browser, right: Bool) async -> Bool {
        let space = browser.currentSpace
        let url = directory.appending(path: "folder-pin.html")
        let title = "Folder pin hover check"
        do { try "<title>\(title)</title>".write(to: url, atomically: true, encoding: .utf8) }
        catch { note("Could not create folder-pin fixture: \(error)"); return false }
        let sibling = browser.newTab(url: URL(string: "about:blank#sibling"))
        let pin = browser.newTab(url: url)
        @MainActor func loaded() -> Bool {
            pin.hasLiveMacPage && browser.library.existingController(for: pin)?.page.state.title == title
        }
        for _ in 0..<50 where !loaded() { await pause(0.1) }
        guard loaded(), browser.currentTab === pin else { note("Folder pin did not load"); return false }
        browser.createFolder(named: "Hover QA", with: [sibling, pin], in: space)
        guard let folderID = pin.pinFolderID, sibling.pinFolderID == folderID else { return false }
        let order = space.pinned.map(\.id)
        guard pin.pinnedHomeURL?.absoluteString == url.absoluteString else { note("Missing saved pin address before reveal"); return false }
        if browser.isSidebarDocked { browser.toggleSidebar(); await pause(1) }
        return await checkEdgeHover(window, browser: browser, right: right) {
            @MainActor func point(forAction: Bool) -> NSPoint? {
                guard let dragging = browser.sidebarDragging, let row = dragging.rowFrames[pin.id],
                      let content = window.contentView else { return nil }
                return NSPoint(x: dragging.originInWindow.x + (forAction ? row.maxX - 17 : row.midX),
                               y: content.bounds.height - dragging.originInWindow.y - row.midY)
            }
            guard let minus = point(forAction: true) else { note("Missing active folder-pin row"); return false }
            save(window, "folder-pin-minus")
            await Self.clickHoverAction(window, point: minus)
            for _ in 0..<50 where pin.hasLiveMacPage { await pause(0.1) }
            let samePin = space.pinned.contains { $0 === pin } && pin.isPinned && pin.pinFolderID == folderID
            let sameOrder = space.pinned.map(\.id) == order
            let sameAddress = pin.url?.absoluteString == url.absoluteString && pin.pinnedHomeURL?.absoluteString == url.absoluteString
            let retained = samePin && sameOrder && sameAddress
            let unloaded = !pin.hasLiveMacPage && browser.library.existingController(for: pin) == nil
            note("Folder pin minus unloaded page=\(unloaded), retained pin, folder, order and URL=\(retained)")
            guard unloaded, retained, browser.currentTab !== pin, let row = point(forAction: false) else { return false }
            await Self.clickHoverAction(window, point: row)
            for _ in 0..<50 where !loaded() { await pause(0.1) }
            let reopened = browser.currentTab === pin && loaded()
            note("Folder pin reopened from same row=\(reopened)")
            return reopened
        }
    }

    private func frames(_ split: NSSplitView) -> String {
        split.subviews.enumerated().map { i, v in "[\(i)] x=\(Int(v.frame.minX)) w=\(Int(v.frame.width))\(split.isSubviewCollapsed(v) ? " collapsed" : "")" }
            .joined(separator: " ") + " total=\(Int(split.bounds.width))"
    }

    private func probe(in view: NSView, sidebarOnly: Bool = false) -> HorizontalSwipeArea.Probe? {
        guard !view.isHiddenOrHasHiddenAncestor else { return nil }
        if let area = view as? HorizontalSwipeArea.Probe, !area.visibleRect.isEmpty,
           !sidebarOnly || area.tracksTranslation { return area }
        return view.subviews.lazy.compactMap { self.probe(in: $0, sidebarOnly: sidebarOnly) }.first
    }

    private func find(_ view: NSView?) -> NSSplitView? {
        guard let view else { return nil }
        if let s = view as? WorkspaceSplitView { return s }
        for sub in view.subviews { if let f = find(sub) { return f } }
        return nil
    }

    private func save(_ window: NSWindow, _ name: String) {
        guard let view = window.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: directory.appending(path: "\(name).png"))
    }

    /// Run with ARK_COLUMNS_CHECK=<temporary folder> and ARK_CHECK_NAVIGATION=1.
    /// This uses a disposable library and local pages, with no need for a browser export.
    private func checkNavigation(_ window: NSWindow, browser: Browser) async -> Bool {
        guard !browser.library.persistsSession else { return false }
        if browser.intro != nil { browser.skipIntro() }
        if !browser.isSidebarDocked { browser.toggleSidebar() }
        let spaces = (0..<30).map { Space(name: "Space \($0)") }
        for (index, space) in spaces.dropLast().enumerated() {
            let count = index == 0 ? 700 : 112
            let pins = (0..<count).map {
                BrowserTab(url: URL(string: "about:blank#\(index)-\($0)"), title: "Pin \($0)", isPinned: true)
            }
            space.pinned = pins
            for start in stride(from: 0, to: count / 2, by: 8) {
                guard let folder = space.addPinFolder(named: "Folder \(start)") else { return false }
                for pin in pins.dropFirst(start).prefix(8) { space.setPinFolder(folder.id, for: pin) }
            }
            let groups = stride(from: 0, to: count / 2, by: 2).map { i in
                var pair = TabSplit(first: pins[i].id, second: pins[i + 1].id, focused: pins[i].id)
                pair.isOpen = false
                return pair
            }
            browser.setSplits(groups, in: space)
        }
        browser.library.spaces = spaces
        let large = spaces[0], empty = spaces[29], pin = large.pinned[680]
        browser.selectSpace(empty)
        await pause(0.3)
        func measure(_ label: String, _ change: () -> Void) async {
            let start = CACurrentMediaTime()
            change()
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            await pause(0.001)
            note("\(label) \(Int((CACurrentMediaTime() - start) * 1000)) ms")
            await pause(0.25)
        }
        for _ in 0..<2 {
            await measure("Switch Space") { browser.selectSpace(large) }
            await measure("Open pin") { browser.select(pin) }
            guard browser.currentTab === pin else { return false }
            await measure("Close pin") { browser.closeSidebarRow(pin) }
            guard browser.currentTab !== pin, large.tab(id: pin.id) === pin else { return false }
            await measure("Return") { browser.selectSpace(empty) }
        }
        browser.selectSpace(large)
        await pause(0.3)
        browser.select(pin)
        browser.revealCurrentTab()
        await pause(1)
        guard let sidebar = browser.sidebarDragging, let frame = sidebar.rowFrames[pin.id],
              sidebar.listFrame.intersects(frame), sidebar.rowFrames.count < large.pinned.count / 2,
              let above = sidebar.rowFrames[large.pinned[678].id],
              let index = large.rootPins.firstIndex(where: { $0 === large.pinned[678] }) else { return false }
        let start = CGPoint(x: frame.midX, y: frame.midY)
        sidebar.changed(pin, from: start, to: start, in: large, browser: browser)
        sidebar.changed(pin, from: start, to: CGPoint(x: above.midX, y: above.minY + 1), in: large, browser: browser)
        guard sidebar.target == .pinned(index) else { return false }
        sidebar.ended(pin, in: large, browser: browser)
        await pause(0.3)
        let roots = large.rootPins
        let moved = roots.indices.contains(index) && roots[index] === pin && large.pinned.count == 700
        note("Offscreen pin revealed, drag reordered: \(moved)")
        return moved
    }

    private func note(_ line: String) {
        FileHandle.standardError.write(Data("[columns] \(line)\n".utf8))
    }

    private func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
}
private final class LayoutSwipeEvent: NSEvent, @unchecked Sendable {
    weak var targetWindow: NSWindow?
    var point = NSPoint.zero
    var delta: CGFloat = 0
    var gesturePhase: NSEvent.Phase = []
    var verticalDelta: CGFloat = 0
    var momentum: NSEvent.Phase = []
    var eventTime: TimeInterval = 0

    @discardableResult @MainActor static func send(to probe: HorizontalSwipeArea.Probe, phase: NSEvent.Phase,
        dx: CGFloat, dy: CGFloat = 0, momentum: NSEvent.Phase = [], inside: Bool = true,
        time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        let event = LayoutSwipeEvent()
        event.targetWindow = probe.window
        event.point = inside ? probe.convert(NSPoint(x: probe.bounds.midX, y: probe.bounds.midY), to: nil) : NSPoint(x: -1, y: -1)
        event.delta = dx
        event.verticalDelta = dy
        event.gesturePhase = phase
        event.momentum = momentum
        event.eventTime = time
        return probe.handle(event)
    }

    override var window: NSWindow? { targetWindow }
    override var timestamp: TimeInterval { eventTime }
    override var locationInWindow: NSPoint { point }
    override var phase: NSEvent.Phase { gesturePhase }
    override var momentumPhase: NSEvent.Phase { momentum }
    override var hasPreciseScrollingDeltas: Bool { true }
    override var scrollingDeltaX: CGFloat { delta }
    override var scrollingDeltaY: CGFloat { verticalDelta }
}
#endif

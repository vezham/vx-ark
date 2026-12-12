#if DEBUG
import AppKit
import ScreenCaptureKit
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
        if ProcessInfo.processInfo.environment["ARK_CHECK_FULLSCREEN_CONTROLS"] == "1" {
            func hasVisibleControls(_ view: NSView) -> Bool {
                guard !view.isHiddenOrHasHiddenAncestor else { return false }
                return view is WindowButtonsView || view.subviews.contains(where: hasVisibleControls)
            }
            await pause(1)
            if !browser.isSidebarDocked { browser.toggleSidebar(); await pause(1) }
            for full in [false, true, false] {
                if window.styleMask.contains(.fullScreen) != full { window.toggleFullScreen(nil) }
                var matched = false
                for _ in 0..<50 {
                    await pause(0.2)
                    if let content = window.contentView, browser.isFullScreen == full,
                       window.styleMask.contains(.fullScreen) == full,
                       hasVisibleControls(content) == !full,
                       browser.titleBarButtons.count == 3,
                       browser.titleBarButtons.allSatisfy({ $0.isHidden == !full }) {
                        matched = true; break
                    }
                }
                note("\(layout) fullscreen=\(full) controls matched=\(matched)")
                guard matched else { exit(1) }
                await pause(1)
            }
            exit(0)
        }
        let right = layout == "right"
        if ProcessInfo.processInfo.environment["ARK_CHECK_HOVER_FOLDER"] == "1" {
            let passed = await checkFolderPinHover(window, browser: browser, right: right)
            exit(passed ? 0 : 1)
        }
        if ProcessInfo.processInfo.environment["ARK_CHECK_HOVER_CLOSE"] == "1" {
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
                if !passed { exit(1) }
            }
            exit(0)
        }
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
        await drag(window, split, from: split.convert(edge, from: nil), by: right ? -amount : amount, label: "floating sidebar")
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

    /// Drives the mounted sidebar probe with trackpad phases and checks the pixels of its in-flight page.
    private func checkSpaceSwipe(_ window: NSWindow, browser: Browser, right: Bool, floating: Bool) async -> Bool {
        if browser.intro != nil { browser.skipIntro() }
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
        for _ in 0..<30 {
            if let content = window.contentView,
               let candidate = probe(in: content, sidebarOnly: true),
               browser.sidebarDragging?.spaceFrames[origin.id] != nil {
                sidebarProbe = candidate
                break
            }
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
    private func checkFolderPreviewImage(_ panel: NSWindow, in window: NSWindow, labels: [String]) async -> Bool {
        do {
            let content = try await SCShareableContent.currentProcess
            guard let owner = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
                note("QA window unavailable for capture"); return false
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
            let rect = CGRect(x: (panel.frame.minX - frame.minX) * scale, y: (frame.maxY - panel.frame.maxY) * scale,
                              width: panel.frame.width * scale, height: panel.frame.height * scale)
            guard let preview = image.cropping(to: rect.integral) else { return false }
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: directory.appending(path: "folder-window.png"))
            try NSBitmapImageRep(cgImage: preview).representation(using: .png, properties: [:])?
                .write(to: directory.appending(path: "hover-preview.png"))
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

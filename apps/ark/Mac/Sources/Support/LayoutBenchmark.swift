#if DEBUG || ARK_LAYOUT_BENCHMARK
import AppKit
import BrowserCore
import Suggest
import SwiftUI

/// Exercise a real Mac window with an in-memory library. Use ARK_COLUMNS_CHECK
/// with a fresh temporary home. The test server serves synthetic pages on loopback.
@MainActor
struct LayoutBenchmark {
    #if ARK_LAYOUT_BENCHMARK
    static func start(_ delegate: AppDelegate) async {
        for _ in 0..<80 where delegate.browser?.nsWindow == nil { try? await Task.sleep(for: .milliseconds(250)) }
        guard let browser = delegate.browser, let window = browser.nsWindow,
              let mode = ProcessInfo.processInfo.environment["ARK_LAYOUT_BENCHMARK"],
              let edge = UserDefaults.standard.string(forKey: "ark.sidebar.position") else { exit(1) }
        let test = Self(window: window, browser: browser, layout: edge, floating: mode == "hover")
        exit(await test.run { _ in !browser.horizontalTabDrag.frames.isEmpty } ? 0 : 1)
    }
    #endif

    let window: NSWindow
    let browser: Browser
    let layout: String
    let floating: Bool
    private var horizontal: Bool { layout == "top" || layout == "bottom" }
    private var side: SidebarDragging? { horizontal ? browser.horizontalTabDrag.pinPanel : browser.sidebarDragging }
    private let env = ProcessInfo.processInfo.environment
    private let port = UInt16(ProcessInfo.processInfo.environment["ARK_BENCH_PORT"] ?? "") ?? 39847

    private func log(_ message: String) {
        FileHandle.standardError.write(Data("[layout] \(message)\n".utf8))
    }

    private func wait(_ ms: Int) async {
        try? await Task.sleep(for: .milliseconds(ms))
    }

    /// Includes the synchronous model change, AppKit layout/display and a main loop turn.
    /// Network completion and the settling interval are deliberately excluded.
    private func measure(_ label: String, _ action: () -> Void) async {
        let start = CACurrentMediaTime()
        action()
        let model = CACurrentMediaTime()
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        await wait(1)
        let end = CACurrentMediaTime()
        log("time \(label) \(Int((end - start) * 1000)) model \(Int((model - start) * 1000))")
        await wait(120)
    }

    private func page(_ path: String) -> URL {
        URL(string: "http://127.0.0.1:\(port)/" + path)!
    }

    private func stripReady(for tab: BrowserTab, report: Bool = false) -> Bool {
        guard horizontal else { return true }
        let drag = browser.horizontalTabDrag
        let ids = browser.horizontalTabRows.map(\.id)
        let frames = ids.compactMap { drag.frames[$0] }
        let ordered = zip(frames, frames.dropFirst()).allSatisfy { $0.maxX <= $1.minX + 1 }
        let visible = ids.filter { drag.frames[$0]?.intersects(drag.viewport) == true }
        var ready = frames.count == ids.count && ordered && visible.contains(tab.id)
        #if ARK_LAYOUT_BENCHMARK
        ready = ready && drag.rendered.isSuperset(of: visible)
        #endif
        if report && !ready {
            log("strip frames \(frames.count)/\(ids.count) ordered \(ordered) visible \(visible.count) viewport \(drag.viewport) selected \(String(describing: drag.frames[tab.id]))")
            #if ARK_LAYOUT_BENCHMARK
            log("strip controls missing \(Set(visible).subtracting(drag.rendered).count)")
            #endif
        }
        return ready
    }

    private func makeSpace(_ index: Int, profile: UUID?, folders: Int, tabs: Int) -> Space {
        let space = Space(name: "Space \(index)", colorIndex: index % 5)
        space.websiteProfileID = profile
        var pins = [BrowserTab]()
        var groups = [TabSplit]()
        var parent: UUID?
        for i in 0..<folders {
            if i.isMultiple(of: PinFolder.maxDepth) { parent = nil }
            let folder = space.addPinFolder(named: "Folder \(i)", inside: parent)!
            parent = folder.id
            if i % 16 == 0 { space.togglePinFolder(folder.id) }
            let first = pins.count
            for j in 0..<8 {
                var record = BrowserTab(url: page("pin/\(index)/\(i)/\(j)"), title: "Pin \(i) · \(j)", isPinned: true).record
                record.pinFolderID = folder.id
                pins.append(BrowserTab(record))
            }
            var split = TabSplit(first: pins[first].id, second: pins[first + 1].id, focused: pins[first].id)
            split.isOpen = false
            groups.append(split)
        }
        for i in 0..<(folders * 2) {
            pins.append(BrowserTab(url: page("root/\(index)/\(i)"), title: "Root \(i)", isPinned: true))
        }
        space.pinned = pins
        space.today = (0..<tabs).map { i in
            let tab = BrowserTab(url: page("today/\(index)/\(i)"), title: "Today \(i)")
            tab.windowKey = browser.windowKey
            return tab
        }
        space.selectedTabID = space.today.first?.id
        browser.setSplits(groups, in: space)
        return space
    }

    private func move(_ view: NSView, offset: CGFloat? = nil) {
        // AppKit window coordinates are unflipped. With Bookmarks open the
        // horizontal strip covers only the page column, not the whole window.
        let surface = horizontal ? (browser.horizontalTabDrag.column ?? view) : view
        let b = surface.convert(surface.bounds, to: nil)
        var point = CGPoint(x: b.midX, y: b.midY)
        if let offset {
            if horizontal { point.y = layout == "top" ? b.maxY - offset : offset }
            else { point.x = layout == "left" ? offset : b.maxX - offset }
        }
        let p = window.convertPoint(toScreen: point)
        let target = CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y)
        CGWarpMouseCursorPosition(target)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target, mouseButton: .left)?.postToPid(getpid())
    }

    func run(barVisible: (NSView) -> Bool) async -> Bool {
        let library = browser.library
        guard !library.persistsSession, let view = window.contentView,
              let original = CGEvent(source: nil)?.location, horizontal == Preferences.usesHorizontalTabBar else { return false }
        let folders = Int(env["ARK_BENCH_FOLDERS"] ?? "") ?? 500
        let tabs = Int(env["ARK_BENCH_TABS"] ?? "") ?? 50
        guard (4...1000).contains(folders), folders.isMultiple(of: 4), (10...100).contains(tabs) else { return false }
        if browser.intro != nil { browser.skipIntro() }
        window.acceptsMouseMovedEvents = true
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        browser.setSidebarDocked(!floating)
        defer { CGWarpMouseCursorPosition(original) }
        move(view)
        await wait(500)
        let start = CACurrentMediaTime()
        let profiles = (1...9).compactMap { WebsiteProfile(name: "Profile \($0)") }
        library.settings.websiteProfiles = profiles
        let keys: [UUID?] = [nil] + profiles.map(\.id)
        for (i, id) in keys.enumerated() {
            library.favoritesByProfile[FavoriteProfileKey.key(for: id)] = (0..<12).map { n in
                Favorite(url: page("fav/\(i)/\(n)"), title: "Favourite \(n)", order: n)
            }
        }
        let spaces = (0..<20).map { makeSpace($0, profile: keys[$0 / 2], folders: folders, tabs: tabs) }
        library.spaces = spaces
        browser.selectSpace(spaces[0])
        log("loaded \(layout) hover \(floating) spaces \(spaces.count) profiles \(keys.count) pins \(folders * 200) folders \(folders * 20) splits \(folders * 20) today \(tabs * 20) setup \(Int((CACurrentMediaTime() - start) * 1000))")
        await wait(700)
        if horizontal {
            await measure("bookmarks") { browser.showPanel("bookmarks") }
            await wait(500)
        }
        func shown() -> Bool {
            horizontal ? barVisible(view) : browser.isSidebarDocked || browser.isSidebarPeeking
        }
        if floating {
            guard !shown() else { log("unexpected dock"); return false }
            let before = CACurrentMediaTime()
            for n: CGFloat in [16, 8, 4, 3] { move(view, offset: n); await wait(35) }
            for _ in 0..<60 where !shown() { await wait(30) }
            log("reveal \(Int((CACurrentMediaTime() - before) * 1000))")
            await wait(350)
        }
        guard shown(), side != nil else { log("missing sidebar"); return false }
        log("ready")
        for i in [1, 18, 19, 0, 1, 18, 19, 0, 1, 18, 19, 0] {
            let same = browser.currentSpace.websiteProfileID == spaces[i].websiteProfileID
            await measure(same ? "same" : "cross") { browser.selectSpace(spaces[i]) }
            guard browser.currentSpace === spaces[i], browser.currentTab === spaces[i].today[0],
                  browser.sortedFavorites.first?.url == page("fav/\(i / 2)/0"), shown() else {
                log("switch failed \(i) shown \(shown())"); return false
            }
        }
        let space = spaces[0]
        if env["ARK_BENCH_SWITCHES_ONLY"] == "1" {
            log("PASS switches \(layout) hover \(floating)")
            return true
        }
        if horizontal {
            let drag = browser.horizontalTabDrag
            let ids = space.today.map(\.id)
            guard stripReady(for: space.today[0], report: true), let first = drag.frames[ids[0]], let second = drag.frames[ids[1]],
                  second.intersects(drag.viewport) else { log("missing tab slots"); return false }
            let start = CGPoint(x: first.midX, y: first.midY)
            let end = CGPoint(x: min(second.midX, drag.viewport.maxX - 1), y: second.midY)
            drag.begin(ids[0], at: start, moving: [ids[0]], in: browser, tint: .accentColor)
            drag.update(at: end, in: browser)
            guard drag.insertion?.target == ids[1], drag.insertion?.after == true else {
                drag.clear(in: browser)
                log("wrong strip insertion"); return false
            }
            drag.end(at: end, in: browser)
            await wait(250)
            guard space.today[1].id == ids[0] else { log("strip drop failed"); return false }
            browser.reorderHorizontalTabs([ids[0]], relativeTo: ids[1], after: false)
            await wait(250)
            guard space.today.map(\.id) == ids else { log("strip order mismatch"); return false }
            log("strip drag passed")
        }
        let root = space.pinned.last!
        let nested = space.pinned[folders * 8 - 1]
        let split = space.pinned[folders * 8 - 8]
        for _ in 0..<3 {
            for i in [tabs - 1, 0] {
                await measure("today") { browser.select(space.today[i]) }
                guard browser.currentTab === space.today[i] else { return false }
                for _ in 0..<30 where !stripReady(for: space.today[i]) { await wait(25) }
                guard stripReady(for: space.today[i], report: true) else { log("tab \(i) failed to reveal"); return false }
            }
            await measure("pin-open") { browser.select(root) }
            guard browser.currentTab === root else { return false }
            await measure("pin-close") { browser.closeSidebarRow(root) }
            guard browser.currentTab !== root, space.pinned.last === root else { return false }
            await measure("split") { browser.select(split) }
            guard browser.activeSplit?.contains(split.id) == true else { log("split failed"); return false }
            await measure("split-close") { browser.closeSidebarRow(split) }
            guard browser.activeSplit == nil else { return false }
        }
        for tab in [nested, root] {
            await measure(tab === root ? "root" : "nested") { browser.select(tab) }
            let begin = CACurrentMediaTime()
            browser.revealCurrentTab()
            for _ in 0..<100 {
                await wait(30)
                if let side, let frame = side.rowFrames[tab.id], frame.intersects(side.listFrame) { break }
            }
            let latency = Int((CACurrentMediaTime() - begin) * 1000)
            await wait(250)
            guard let side, let frame = side.rowFrames[tab.id], frame.intersects(side.listFrame) else {
                log("lost reveal \(tab === root ? "root" : "nested") rows \(side?.rowFrames.count ?? -1)"); return false
            }
            log("visible \(tab === root ? "root" : "nested") \(latency) rows \(side.rowFrames.count)")
        }
        if let side, let frame = side.rowFrames[root.id], let above = side.rowFrames[space.pinned[space.pinned.count - 3].id] {
            let point = CGPoint(x: frame.midX, y: frame.midY)
            side.changed(root, from: point, to: point, in: space, browser: browser)
            await measure("drag") {
                side.changed(root, from: point, to: CGPoint(x: above.midX, y: above.minY + 1), in: space, browser: browser)
            }
            guard side.target == .pinned(folders * 2 - 3) else { log("wrong drag target \(String(describing: side.target))"); return false }
            side.ended(root, in: space, browser: browser)
            await wait(300)
            guard space.rootPins[folders * 2 - 3] === root else { log("wrong drop"); return false }
        } else { log("missing drag rows"); return false }
        guard let favorite = browser.sortedFavorites.first else { return false }
        await measure("favorite") { browser.open(favorite) }
        guard let favTab = browser.currentTab, favTab.favoriteID == favorite.id else { log("favorite failed"); return false }
        browser.closeSidebarRow(favTab)
        await wait(250)
        if env["ARK_BENCH_VISIT_ALL"] == "1" {
            guard let encoded = try? JSONEncoder().encode(browser.splitBySpace) else { return false }
            for selected in [spaces.first!, spaces.last!] {
                let data = WindowSplitSession.fallback(space: selected.id, encodedSplits: encoded)
                guard let session = try? JSONDecoder().decode(WindowSplitSession.self, from: data),
                      session.splits == browser.splitBySpace, session.space == selected.id else {
                    log("split session round trip failed")
                    return false
                }
            }
            log("split session round trip passed")
            for tab in space.today {
                await measure("visit") { browser.select(tab) }
                for _ in 0..<150 where tab.isLoading || tab.title != "Local performance page" { await wait(40) }
                guard !tab.isLoading, tab.title == "Local performance page" else {
                    log("loopback page failed to load")
                    return false
                }
            }
            log("visited \(tabs) pages live \(library.livePageTabs.count)")
            for other in spaces {
                await measure("tour") { browser.selectSpace(other) }
                guard browser.currentSpace === other, browser.currentTab?.windowKey == browser.windowKey,
                      browser.sortedFavorites.first?.url == page("fav/\(keys.firstIndex(of: other.websiteProfileID)!)/0")
                else { log("profile tour failed"); return false }
            }
        }
        guard spaces.allSatisfy({ $0.pinned.count == folders * 10 && $0.pinFolders.count == folders &&
            browser.splits(in: $0).count == folders && browser.listedToday(in: $0).count == tabs }),
            library.regularSpaces.count == 20, browser.isSidebarDocked != floating,
            !horizontal || browser.panel == "bookmarks" else { log("library or layout mismatch"); return false }
        log("PASS \(layout) hover \(floating) live \(library.livePageTabs.count)")
        return true
    }
}
#endif

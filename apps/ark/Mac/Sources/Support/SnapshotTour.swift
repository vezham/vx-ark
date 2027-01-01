#if DEBUG
import VxShortcuts
import AppKit
import SwiftUI
import VxWorkspace
import BrowserCore
import BrowserEngine
import Extensibility
import Suggest
import WebKit
import WebKitEngine

@MainActor
private enum SnapshotTourWindows {
    static var retained: [NSWindow] = []
}

/// Debug only: with ARK_SNAPSHOT=<folder> set, walks through the main screens and saves a PNG of
/// the window at each step, then quits. For checking layouts on a Mac nobody is looking at.
@MainActor
struct SnapshotTour {
    let directory: URL
    let delegate: AppDelegate

    func run() async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Wait for the first window, and say so (and quit) if it never comes, rather than hang.
        var waited = 0.0
        while delegate.browser == nil, waited < 20 { await pause(0.5); waited += 0.5 }
        await pause(2)
        guard let browser = delegate.browser else {
            note("no browser window after 20s; windows: \(NSApp.windows.map { $0.className })")
            NSApp.terminate(nil)
            return
        }
        note("tour started after \(waited)s")
        if let phase = ProcessInfo.processInfo.environment["ARK_FOLDER_SYNC_CHECK"] {
            do { try await checkFolderRelaunch(browser.library, phase: phase) }
            catch { note("folder check failed: \(error)") }
            NSApp.terminate(nil)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_SYNC_CHECK"] == "1" {
            await checkSessionSync(browser)
            NSApp.terminate(nil)
            return
        }
        if let raw = ProcessInfo.processInfo.environment["ARK_EXIT_SHORTCUT_CHECK"], let url = URL(string: raw),
           let window = browser.nsWindow {
            await checkPreviewExit(browser, window: window, url: url)
            NSApp.terminate(nil)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_NUMBERED_SHORTCUT_CHECK"] == "1", let window = browser.nsWindow {
            await checkNumberedShortcuts(browser, window: window)
            NSApp.terminate(nil)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_SETTINGS_PREVIEW_ONLY"] == "1" {
            await settingsPreviews(browser, window: browser.nsWindow!)
            NSApp.terminate(nil)
            return
        }
        if let fixture = ProcessInfo.processInfo.environment["ARK_SPLIT_PREVIEW_URL"], let url = URL(string: fixture),
           let window = browser.nsWindow {
            await nestedSplitPreview(browser, window: window, url: url)
            NSApp.terminate(nil)
            return
        }
        if let fixture = ProcessInfo.processInfo.environment["ARK_SNAPSHOT_FEATURE_URL"], let url = URL(string: fixture) {
            await featurePreviews(browser, base: url)
            note("feature preview branch returned")
            NSApp.terminate(nil)
            return
        }
        let library = delegate.library
        // Fetch the favourites' icons first, so the shots show them rather than letters.
        for fav in browser.favorites {
            _ = try? await URLSession.shared.data(from: URL(string: "https://icons.duckduckgo.com/ip3/\(URLNormalizer.displayHost(fav.url)).ico")!)
        }
        save("1-launch")

        browser.newTab(url: URL(string: "https://www.apple.com")!)
        await pause(6)
        save("2-page")
        await savePage(browser, "2-page-content")

        browser.showCommandBar(.newTab)
        await pause(1)
        save("3-command-bar-empty")
        if let editor = window?.firstResponder as? NSTextView {
            editor.insertText("github", replacementRange: editor.selectedRange())
        }
        await pause(2)
        save("4-command-bar-github")
        browser.commandBar = nil

        browser.newTab(url: URL(string: "https://en.wikipedia.org/wiki/Arc_(web_browser)")!)
        await pause(5)
        browser.zoom(1)
        await pause(1)
        save("5-zoomed")
        browser.zoom(0)
        await pause(1)

        browser.toggleReader()
        await pause(3)
        note("reader showing: \(browser.isReaderShowing) title: \(browser.reader?.article.title ?? "-")")
        save("11-reader")
        if let page = browser.reader?.page { await saveImage(await page.snapshot(), "11-reader-content") }
        browser.zoom(1)
        await pause(1)
        if let page = browser.reader?.page { await saveImage(await page.snapshot(), "11-reader-larger") }
        browser.zoom(0)
        browser.closeReader()
        await pause(1)

        // A second window: its own space and tab, the first window's tabs untouched.
        let firstWindow = browser.nsWindow
        library.openWindow()
        await pause(3)
        let second = library.windows.first { $0 !== browser }
        note("windows: \(library.windows.count), second shows tab: \(second?.currentTab?.displayTitle ?? "none"), command bar: \(String(describing: second?.commandBar))")
        save("12-second-window", in: second?.nsWindow)
        if let second, let tab = browser.currentTab {
            // Moving the first window's tab over: the first window moves on to another tab.
            second.commandBar = nil
            browser.openInNewWindow(tab)
            await pause(3)
            note("after move: windows \(library.windows.count), first shows \(browser.currentTab?.displayTitle ?? "none")")
            save("12-tab-in-window", in: library.window(showing: tab)?.nsWindow)
        }
        for w in library.windows where w !== browser { w.nsWindow?.performClose(nil) }
        await pause(2)
        note("after closing: windows \(library.windows.count)")
        firstWindow?.makeKeyAndOrderFront(nil)
        await pause(1)

        withAnimation(Motion.spring) { browser.selectAdjacentSpace(1) }
        await pause(1)
        save("6-second-space")
        withAnimation(Motion.spring) { browser.selectAdjacentSpace(-1) }

        // The same screens in light mode.
        NSApp.appearance = NSAppearance(named: .aqua)
        await pause(1)
        save("9-light")
        browser.showCommandBar(.newTab)
        await pause(1)
        if let editor = window?.firstResponder as? NSTextView {
            editor.insertText("wiki", replacementRange: editor.selectedRange())
        }
        await pause(2)
        save("10-light-command-bar")
        browser.commandBar = nil
        NSApp.appearance = nil
        await pause(1)

        browser.toggleSidebar()
        await pause(1)
        save("7-sidebar-hidden")
        await savePage(browser, "7-page-content")
        withAnimation(Motion.peek) { browser.isSidebarPeeking = true }
        await pause(1)
        save("8-sidebar-peeking")
        browser.isSidebarPeeking = false
        browser.toggleSidebar()
        await pause(1)

        // Settings › Browsing › Audio & Video, light and dark, in a window of its own (SwiftUI's Settings scene can't be opened from here).
        UserDefaults.standard.set("audio", forKey: "settingsTab")
        let settings = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 460), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        settings.title = "Audio & Video"
        settings.contentView = NSHostingView(rootView: SettingsView().environment(delegate.library).environment(delegate.updates))
        settings.center()
        settings.makeKeyAndOrderFront(nil)
        await pause(2)
        save("13-settings-audio-light", in: settings)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        await pause(1)
        save("14-settings-audio-dark", in: settings)
        settings.close()

        await verifySleepingInnerScroll(browser, library: library)
        browser.saveNow()
        NSApp.terminate(nil)
    }

    private func verifySleepingInnerScroll(_ browser: Browser, library: Library) async {
        let fixture = directory.appending(path: "nested-scroll-fixture.html")
        let content = """
        <!doctype html><meta charset="utf-8"><title>Nested scroll fixture</title>
        <style>body{font:16px sans-serif}#feed{height:600px;width:800px;overflow:auto;border:1px solid}
        #items{height:5000px;background:repeating-linear-gradient(#fff 0 39px,#ddd 40px)}</style>
        <div id="feed"><div id="items">Nested scroll restoration fixture</div></div>
        """
        do { try content.write(to: fixture, atomically: true, encoding: .utf8) }
        catch { note("nested scroll fixture write failed: \(error)"); return }
        guard let url = URL(string: fixture.absoluteString + "?target") else { return }
        let space = browser.currentSpace
        let target = library.insertTab(url: url, in: space, for: browser)
        browser.select(target)
        for _ in 0..<40 {
            if let page = library.existingController(for: target)?.page, !page.state.isLoading,
               page.state.url == url { break }
            await pause(0.1)
        }
        guard let page = library.existingController(for: target)?.page else {
            note("nested scroll fixture target has no page")
            return
        }
        let positioned = try? await page.evaluate("return (() => { const feed = document.querySelector('#feed'); if (!feed) return 'missing'; feed.scrollTop = 1200; return String(feed.scrollTop); })()", inWorld: "page") as? String
        guard positioned == "1200" else {
            note("nested scroll fixture failed to position target page: url=\(String(describing: page.state.url)) loading=\(page.state.isLoading) result=\(String(describing: positioned))")
            return
        }
        await library.unloadForDebugCheck(target.id)
        let didUnload = library.existingController(for: target) == nil
        guard didUnload else { note("nested scroll fixture did not evict its target page"); return }
        browser.select(target)
        for _ in 0..<80 {
            if let page = library.existingController(for: target)?.page, !page.state.isLoading,
               page.state.url == url { break }
            await pause(0.1)
        }
        await pause(2)
        let restored = try? await library.existingController(for: target)?.page.evaluate("return (() => { const feed = document.querySelector('#feed'); return feed ? String(feed.scrollTop) : 'missing'; })()", inWorld: "page") as? String
        note("nested scroll after sleeping-page restore: \(restored ?? "missing") (expected 1200)")
    }

    private var window: NSWindow? {
        delegate.browser?.nsWindow ?? NSApp.windows.first { $0.isVisible && $0.contentView != nil && !($0 is NSPanel) }
    }

    private func checkDownloadDrop(_ browser: Browser, base: URL) async {
        guard let window = browser.nsWindow else { return }
        let tab = browser.newTab(url: base)
        let sample = directory.appending(path: "Ark upload check.txt")
        guard (try? Data("Ark drop fixture".utf8).write(to: sample)) != nil else { return }
        let download = EngineDownload(filename: sample.lastPathComponent, sourceURL: base)
        download.fileURL = sample
        download.status = .finished
        browser.library.downloads.insert(download, at: 0)
        browser.showPanel("downloads")
        await pause(2)
        guard let page = browser.library.existingController(for: tab)?.page,
              let web = page.view as? WKWebView else { return }
        func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView, table.numberOfRows > 0 { return table }
            return view.subviews.lazy.compactMap { table(in: $0) }.first
        }
        guard let content = window.contentView, let table = table(in: content),
              let top = NSScreen.screens.first?.frame.maxY else { note("Downloads table unavailable"); return }
        let js = """
        window.addEventListener('dragover', e => { e.preventDefault(); e.dataTransfer.dropEffect = 'copy'; });
        window.addEventListener('drop', async e => {
            e.preventDefault();
            const file = e.dataTransfer.files[0];
            window.arkDropResult = file ? await file.text() : 'missing';
        });
        return true;
        """
        guard (try? await page.evaluate(js, inWorld: "page") as? Bool) == true else { return }
        func point(_ view: NSView, _ rect: CGRect) -> [Double] {
            let p = window.convertPoint(toScreen: view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil))
            return [p.x, top - p.y]
        }
        // The fixture is the first download under the Today section heading.
        guard table.numberOfRows >= 2 else { note("Downloads file row unavailable"); return }
        let points = [point(table, table.rect(ofRow: 1)), point(web, web.bounds)]
        if let data = try? JSONEncoder().encode(points) {
            try? data.write(to: directory.appending(path: "drop-coordinates.json"), options: .atomic)
        }
        for _ in 0..<150 {
            let received = try? await page.evaluate("return window.arkDropResult || ''", inWorld: "page") as? String
            if received == "Ark drop fixture" { note("Downloads file dropped into WebKit with its original contents: true"); return }
            await pause(0.1)
        }
        note("Downloads file dropped into WebKit with its original contents: false")
    }

    private func checkBrowsaPort(_ browser: Browser, base: URL) async {
        let library = browser.library
        let originalFolder = library.engine.downloadsDirectory
        library.engine.downloadsDirectory = directory
        defer { library.engine.downloadsDirectory = originalFolder }
        let tab = browser.newTab(url: base)
        await pause(1.5)
        browser.captureVisiblePage(markup: true)
        for _ in 0..<50 where !NSApp.windows.contains(where: { $0 is CaptureEditorWindow && $0.isVisible }) {
            await pause(0.1)
        }
        if let editor = NSApp.windows.compactMap({ $0 as? CaptureEditorWindow }).first(where: { $0.isVisible }),
           let model = editor.model {
            model.document.add(Annotation(shape: .rectangle(CGRect(x: 4, y: 4, width: 24, height: 24)),
                                          color: .red, lineWidth: 2))
            model.undo()
            let undone = model.document.isEmpty
            model.redo()
            let restored = !model.document.isEmpty
            model.savePDF()
            let exported = library.downloads.first?.fileURL.flatMap { try? Data(contentsOf: $0) }
            note("Visible page markup, undo/redo and PDF export: \(undone && restored && exported?.starts(with: Data("%PDF".utf8)) == true)")
        } else { note("Visible page markup editor: false") }

        library.setTabMirroringEnabled(false)
        library.openWindow()
        await pause(1.5)
        guard let other = browser.moveDestinations(for: tab).first else {
            note("Existing window destination: false")
            return
        }
        browser.move(tab, toWindow: other)
        note("Existing window receives live Today tab: \(other.currentTab === tab && !browser.lists(tab) && other.lists(tab))")
        library.setTabMirroringEnabled(true)
        note("Mirrored tabs suppress window move: \(other.moveDestinations(for: tab).isEmpty)")
        let nextURL = base.appending(path: "shared-navigation")
        other.currentController?.load(nextURL, source: .link)
        await pause(1.5)
        let copy = other.currentSpace.today.first { $0.windowKey == browser.windowKey && $0.mirroredTabID != nil && $0.mirroredTabID == tab.mirroredTabID }
        if let copy {
            browser.select(copy)
            await pause(1)
            note("Live navigation followed in the other window: \(copy !== tab && copy.url == nextURL && browser.currentController?.page.state.url == nextURL)")
        } else { note("Live navigation followed in the other window: false") }
        let little = library.showLinkPreview(base, destination: other.currentSpace)
        let second = library.showLinkPreview(base, destination: other.currentSpace)
        if let firstFrame = little.window?.frame, let secondFrame = second.window?.frame, let screen = second.window?.screen {
            note("Little Ark windows cascade within usable screen: \(firstFrame.origin != secondFrame.origin && screen.visibleFrame.contains(secondFrame))")
        }
        second.close()
        await pause(1)
        little.keep()
        note("Little Ark promotes the live tab: \(library.windows.contains { $0.currentTab === little.tab })")
    }

    private func checkPreviewExit(_ browser: Browser, window: NSWindow, url: URL) async {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        let shortcuts = Shortcuts.shared
        let flags: NSEvent.ModifierFlags = [.control, .option, .command]
        let chord = KeyCombo("b", [.control, .option, .command])
        guard shortcuts.isAvailable(chord), shortcuts.overrides[ShortcutAction.exitContext.rawValue] == nil else {
            note("Exit fixture requires default Exit and a free test chord")
            return
        }
        func press(_ key: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags) async {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                               context: nil, characters: key, charactersIgnoringModifiers: key,
                                               isARepeat: false, keyCode: code) else { return }
            NSApp.postEvent(event, atStart: true)
            await pause(0.8)
        }
        let tab = browser.newTab(url: url)
        browser.commandBar = nil
        browser.openGlance(url, profile: .standard, source: tab)
        await pause(1)
        window.makeFirstResponder(nil)
        await press("\u{1b}", 53, [])
        note("Default Escape dismisses Peek: \(browser.glance == nil)")
        shortcuts.set(.exitContext, to: chord)
        defer { shortcuts.reset(.exitContext) }
        browser.openGlance(url, profile: .standard, source: tab)
        await pause(1)
        window.makeFirstResponder(nil)
        await press("\u{1b}", 53, [])
        note("Old Escape leaves remapped Peek open: \(browser.glance != nil)")
        await press("b", 11, flags)
        note("Custom Exit dismisses Peek and retains source: \(browser.glance == nil && browser.currentTab === tab)")
        await press("b", 11, flags)
        note("Custom Exit retains ordinary tab and window: \(browser.currentTab === tab && window.isVisible)")
    }

    private func checkNumberedShortcuts(_ browser: Browser, window: NSWindow) async {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        let shortcuts = Shortcuts.shared
        let chord = KeyCombo("b", [.control, .option, .command])
        guard shortcuts.isAvailable(chord), shortcuts.overrides[ShortcutAction.sidebarItem1.rawValue] == nil else {
            note("Numbered shortcut fixture needs two unassigned QA bindings")
            return
        }
        let start = browser.currentSpace
        while browser.shownSpaces.count < 12 { browser.library.addSpace() }
        let target = browser.shownSpaces[11]
        let named = ShortcutTarget.space(target.id)
        shortcuts.set(named, to: chord, in: browser.shownSpaces)
        defer {
            shortcuts.reset(.sidebarItem1)
            shortcuts.reset(named, in: browser.shownSpaces)
        }
        func press() async {
            window.makeFirstResponder(nil)
            guard let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option, .control],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, characters: "b", charactersIgnoringModifiers: "b",
                                             isARepeat: false, keyCode: 11) else { return }
            NSApp.postEvent(key, atStart: true)
            await pause(0.4)
        }
        await press()
        note("Custom shortcut selects twelfth Space: \(browser.currentSpace === target)")
        target.name = "Renamed Space QA"
        browser.selectSpace(start)
        browser.library.moveSpace(target.id, to: start.id)
        await press()
        note("Custom shortcut follows same Space after rename and reorder: \(browser.currentSpace === target)")
        let menu = NSApp.mainMenu?.item(withTitle: "Spaces")?.submenu
        let item = menu?.items.first { $0.title == target.name }
        note("Native Spaces menu shows renamed target and custom key: \(item?.keyEquivalent == "b" && item?.keyEquivalentModifierMask == [.command, .control, .option])")
        let first = browser.newTab(url: nil)
        let second = browser.newTab(url: nil)
        guard let row = browser.numberedSidebarItems.first else { note("No numbered sidebar item"); return }
        browser.select(row.id == first.id ? second : first)
        let taken = shortcuts.set(.command(.sidebarItem1), to: chord, in: browser.shownSpaces)
        await press()
        note("Moving Space shortcut to first sidebar item selects correct tab: \(taken == named && browser.currentTab?.id == row.id)")
        browser.library.deleteSpace(target)
        note("Deleting Space clears its override and preserves reassigned chord: \(shortcuts.overrides[named.id] == nil && shortcuts.keys(for: .sidebarItem1) == [chord])")
    }

    private func checkTabSwitcher(_ browser: Browser, in window: NSWindow, base: URL) async {
        let first = base.appending(path: "atlas.html")
        let second = base.appending(path: "field-notes.html")
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: Preferences.controlTabRecentOrderKey)
        defer {
            if let saved { defaults.set(saved, forKey: Preferences.controlTabRecentOrderKey) }
            else { defaults.removeObject(forKey: Preferences.controlTabRecentOrderKey) }
        }
        defaults.set(true, forKey: Preferences.controlTabRecentOrderKey)
        let firstTab = browser.newTab(url: first)
        let secondTab = browser.newTab(url: second)
        browser.select(firstTab)
        await pause(0.3)
        func post(_ type: NSEvent.EventType, _ key: UInt16, _ flags: NSEvent.ModifierFlags, _ characters: String, in target: NSWindow) {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber,
                                               context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: key) else { return }
            NSApp.postEvent(event, atStart: true)
        }
        post(.keyDown, 48, .control, "\t", in: window)
        await pause(0.25)
        let cycle = browser.recentTabCycle
        let highlights = cycle.map { $0.tabs[$0.index] === secondTab } == true && browser.currentTab === firstTab
        post(.flagsChanged, 59, [], "", in: window)
        await pause(0.25)
        note("Control-Tab through the browser window highlights the previous tab and selects it on release: \(highlights && browser.currentTab === secondTab && browser.recentTabCycle == nil)")
        let preview = browser.library.showLinkPreview(first, destination: browser.currentSpace)
        guard let small = preview.window else { note("Link Preview window missing"); return }
        await pause(0.35)
        post(.keyDown, 48, .control, "\t", in: small)
        await pause(0.2)
        save("preview-control-tab", in: small)
        let fromSmall = browser.recentTabCycle
        let mainHighlighted = fromSmall.map { $0.originPreviewID == preview.tab.id && $0.tabs[$0.index] === secondTab } == true
        post(.keyDown, 53, .control, "\u{1B}", in: small)
        await pause(0.1)
        note("Escape cancels the preview switcher and keeps its window: \(mainHighlighted && browser.recentTabCycle == nil && small.isVisible)")
        post(.keyDown, 48, .control, "\t", in: small)
        await pause(0.1)
        post(.flagsChanged, 59, [], "", in: small)
        await pause(0.2)
        let returned = window.isKeyWindow && browser.currentTab === secondTab
        note("Preview release focused the main window: \(returned)")
        post(.keyDown, 48, [.control, .shift], "\u{19}", in: window)
        await pause(0.15)
        let reverse = browser.recentTabCycle
        let previewHighlighted = reverse.map { $0.tabs[$0.index] === preview.tab } == true
        note("Reverse Control-Tab highlighted the preview: \(previewHighlighted)")
        post(.flagsChanged, 59, [], "", in: window)
        await pause(0.2)
        note("Control-Tab from preview to main and reverse to preview preserves the main selection: \(returned && previewHighlighted && small.isKeyWindow && browser.currentTab === secondTab)")
        // Exercise independent bindings only when the chosen chords are free in this profile.
        let shortcuts = Shortcuts.shared
        let forward = KeyCombo(";", .command)
        let backward = KeyCombo(";", [.command, .shift])
        if shortcuts.isAvailable(forward), shortcuts.isAvailable(backward),
           shortcuts.overrides[ShortcutAction.tabSwitcherForward.rawValue] == nil, shortcuts.overrides[ShortcutAction.tabSwitcherBackward.rawValue] == nil {
            shortcuts.set(.tabSwitcherForward, to: forward)
            shortcuts.set(.tabSwitcherBackward, to: backward)
            defer {
                shortcuts.reset(.tabSwitcherForward)
                shortcuts.reset(.tabSwitcherBackward)
            }
            post(.keyDown, 48, .control, "\t", in: small)
            await pause(0.15)
            note("Reassigned Control-Tab leaves Little Ark selected: \(small.isKeyWindow && browser.recentTabCycle == nil)")
            post(.keyDown, 41, .command, ";", in: small)
            await pause(0.15)
            let previewCycle = browser.recentTabCycle
            post(.flagsChanged, 55, [], "", in: small)
            await pause(0.2)
            note("Custom forward from Little Ark commits on Command release: \(previewCycle?.originPreviewID == preview.tab.id && window.isKeyWindow && browser.recentTabCycle == nil)")
            post(.keyDown, 48, [.control, .shift], "\u{19}", in: window)
            await pause(0.15)
            note("Reassigned reverse Control-Tab leaves the browser selected: \(window.isKeyWindow && browser.recentTabCycle == nil)")
            post(.keyDown, 41, [.command, .shift], ":", in: window)
            await pause(0.15)
            post(.flagsChanged, 56, .command, "", in: window)
            await pause(0.1)
            let pending = browser.recentTabCycle
            post(.flagsChanged, 55, [], "", in: window)
            await pause(0.2)
            note("Custom reverse waits for Command after Shift release and focuses Little Ark: \(pending.map { $0.tabs[$0.index] === preview.tab } == true && small.isKeyWindow && browser.recentTabCycle == nil)")
        }
        preview.close()
        var pages: [BrowserTab] = []
        for index in 1...6 {
            pages.append(browser.newTab(url: base.appending(path: "cycle-\(index).html")))
            await pause(0.05)
        }
        for (flags, expected) in [(NSEvent.ModifierFlags.control, 4), (.control, 5), ([.control, .shift], 1)] {
            post(.keyDown, 48, flags, flags.contains(.shift) ? "\u{19}" : "\t", in: window)
            await pause(0.15)
            let five = browser.recentTabCycle?.tabs.count == 5
            post(.flagsChanged, 59, [], "", in: window)
            await pause(0.15)
            note("Six-tab cycle selects page \(expected + 1) from five candidates: \(five && browser.currentTab === pages[expected])")
        }
        post(.keyDown, 48, .control, "\t", in: window)
        await pause(0.15)
        let highlighted = browser.recentTabCycle.map { $0.tabs[$0.index] }
        let origin = browser.currentTab
        post(.keyDown, 13, .control, "w", in: window)
        await pause(0.15)
        let closed = highlighted.map { browser.library.space(containing: $0) == nil } == true
        note("Control-W closes the highlighted tab while keeping the origin selected: \(closed && browser.currentTab === origin && browser.recentTabCycle?.tabs.count == 4)")
        post(.keyDown, 53, .control, "\u{1B}", in: window)
    }

    private func checkSiteControls(_ browser: Browser, base: URL) async {
        let library = browser.library
        let host = "capture-check.invalid"
        let original = library.settings.sitePermissions[host]
        defer { library.settings.sitePermissions[host] = original }
        let tab = browser.newTab(url: base)
        let controller = browser.controller(for: tab)
        library.settings.sitePermissions[host] = [EnginePermission.cameraAndMicrophone.rawValue: true]
        library.setSitePermission(EnginePermission.camera.rawValue, false, for: host, isPrivate: false)
        func allowed(_ kind: EnginePermission) async -> Bool {
            await controller.page(controller.page, requestPermission: kind, host: host)
        }
        let camera = await allowed(.camera)
        let mic = await allowed(.microphone)
        let both = await allowed(.cameraAndMicrophone)
        note("A camera block overrides a legacy combined grant without blocking the mic: \(!camera && mic && !both)")
        library.setSitePermission(EnginePermission.camera.rawValue, true, for: host, isPrivate: false)
        let granted = await allowed(.cameraAndMicrophone)
        library.setSitePermission(EnginePermission.microphone.rawValue, false, for: host, isPrivate: false)
        let blocked = await allowed(.cameraAndMicrophone)
        note("Combined capture requires both grants: \(granted && !blocked)")
        library.setSitePermission(EnginePermission.microphone.rawValue, true, for: host, isPrivate: true)
        library.forgetPermissions(for: host, isPrivate: true)
        let isolated = library.sitePermissions(for: host, isPrivate: true).isEmpty &&
            library.sitePermissions(for: host, isPrivate: false)[EnginePermission.microphone.rawValue] == false
        library.forgetPermissions(for: host)
        note("Private and regular permission resets are independent: \(isolated && library.sitePermissions(for: host, isPrivate: false).isEmpty)")

        let downloads = (0..<7).map { EngineDownload(filename: "File \($0)", sourceURL: nil) }
        downloads[1].isPrivate = true
        let regular = SidebarCommandButton.recent(downloads, isPrivate: false).map(\.filename)
        let onlyPrivate = SidebarCommandButton.recent(downloads, isPrivate: true).map(\.filename)
        note("Downloads preview is private and keeps newest five in order: \(regular == [0, 2, 3, 4, 5].map { "File \($0)" } && onlyPrivate == ["File 1"])")

        let store = WKWebsiteDataStore.nonPersistent()
        for domain in ["example.com", ".example.com", "other.org"] {
            guard let cookie = HTTPCookie(properties: [.domain: domain, .path: "/", .name: domain, .value: "test"]) else { return }
            await store.httpCookieStore.setCookie(cookie)
        }
        let site = URL(string: "https://example.com")!
        let usage = await SiteDetailsPage.measure(in: store, site: site, web: nil)
        await SiteDetailsPage.clearData(in: store, host: "example.com", cookies: false)
        let cached = await store.httpCookieStore.allCookies()
        await SiteDetailsPage.deleteData(in: store, domain: usage.domain)
        let remaining = await store.httpCookieStore.allCookies()
        note("Usage counts cookies, cache clearing keeps them and data deletion spares unrelated sites: \(usage.cookies == 2 && usage.bytes == nil && cached.count == 3 && remaining.map(\.domain) == ["other.org"])")
        for _ in 0..<60 where tab.isLoading { await pause(0.1) }
        await pause(0.6)
        save("developer-toolbar")
        browser.openSiteSettings(for: base)
        await pause(1)
        save("site-settings")
    }

    private func featurePreviews(_ browser: Browser, base: URL) async {
        guard let window = browser.nsWindow else { note("missing window"); return }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        if ProcessInfo.processInfo.environment["ARK_SITE_CONTROLS_CHECK"] == "1" {
            await checkSiteControls(browser, base: base)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_INPUT_SOURCE_SHORTCUT_CHECK"] == "1" {
            let first = browser.newTab(url: base)
            let second = browser.newTab(url: base.deletingLastPathComponent().appending(path: "middle.html"))
            let pair = browser.orderedTabs.filter { $0 === first || $0 === second }
            guard pair.count == 2 else { return }
            // Posted events test keyboard-layout translation. Real keypresses exercise
            // the website's trusted-event observer in a separate check.
            let keys = Shortcuts.shared
            let alternates: [ShortcutAction] = [.nextTabAlternate, .previousTabAlternate]
            let saved = alternates.map { ($0, keys.conflictPreference(for: $0)) }
            for action in alternates { keys.setConflictPreference(.browser, for: action) }
            defer { for (action, priority) in saved { keys.setConflictPreference(priority, for: action) } }
            browser.select(pair[0])
            await pause(0.5)
            for (code, expected) in [(UInt16(30), pair[1]), (UInt16(33), pair[0])] {
                // Let the active macOS layout supply the characters from the virtual key.
                guard let cg = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) else { return }
                cg.flags = [.maskCommand, .maskShift]
                guard let systemEvent = NSEvent(cgEvent: cg),
                      let plain = systemEvent.characters(byApplyingModifiers: []),
                      let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
                                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil,
                                                   characters: systemEvent.characters ?? plain, charactersIgnoringModifiers: plain,
                                                   isARepeat: false, keyCode: code) else { return }
                note("Layout key \(code) produced \(plain), command \(Shortcuts.shared.action(for: event)?.rawValue ?? "none")")
                NSApp.postEvent(event, atStart: true)
                await pause(0.5)
                note("Active layout switched tabs with key \(code): \(browser.currentTab === expected)")
            }
            return
        }
        if ProcessInfo.processInfo.environment["ARK_PRESENTATION_KEYS_CHECK"] == "1" {
            let tab = browser.newTab(url: base)
            guard let web = browser.controller(for: tab).page.view as? WKWebView else { return }
            for _ in 0..<60 where web.window == nil || web.url == nil || web.isLoading { await pause(0.1) }
            func send(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags, in window: NSWindow) async {
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                   context: nil, characters: key, charactersIgnoringModifiers: key,
                                                   isARepeat: false, keyCode: code) else { return }
                NSApp.postEvent(event, atStart: true)
                await pause(0.6)
            }
            window.makeFirstResponder(web)
            let source = try? await web.takeSnapshot(configuration: nil)
            let plainWidth = source?.cgImage(forProposedRect: nil, context: nil, hints: nil)?.width
            let initialHeight = web.bounds.height
            let initiallyShown = browser.showsPageToolbar
            await send("D", 2, [.command, .shift], in: window)
            let toggled = browser.showsPageToolbar != initiallyShown
                && (initiallyShown ? web.bounds.height > initialHeight : web.bounds.height < initialHeight)
            await send("D", 2, [.command, .shift], in: window)
            let restored = browser.showsPageToolbar == initiallyShown && web.bounds.height == initialHeight
            note("Toolbar shortcut toggles and restores the page toolbar: \(toggled && restored)")
            let keys = Shortcuts.shared
            let combo = KeyCombo("b", [.control, .option, .command])
            guard keys.isAvailable(combo) else { return }
            keys.set(.capturePortrait, to: combo)
            defer { keys.reset(.capturePortrait) }
            await send("b", 11, [.control, .option, .command], in: window)
            for _ in 0..<40 where !NSApp.windows.contains(where: { $0 is CaptureEditorWindow && $0.isVisible }) { await pause(0.1) }
            let editor = NSApp.windows.compactMap { $0 as? CaptureEditorWindow }.first { $0.isVisible }
            let widened = editor?.model.map { $0.image.width == (plainWidth ?? -1) + 2 * Int((24 * window.backingScaleFactor).rounded()) }
            note("Portrait shortcut opens an editor containing the framed page: \(widened == true)")
            editor?.close()
            let little = browser.library.showLinkPreview(base, destination: browser.currentSpace)
            guard let preview = little.window else { return }
            for _ in 0..<40 where little.tab.url == nil { await pause(0.1) }
            await send("O", 31, [.command, .shift], in: preview)
            let picker = NSApp.windows.contains { $0.isVisible && $0.className.contains("Popover") }
            note("Little Ark destination shortcut opens its picker: \(picker)")
            if let popup = NSApp.windows.first(where: { $0.isVisible && $0.className.contains("Popover") }) {
                await send("\u{1b}", 53, [], in: popup)
            }
            preview.makeKeyAndOrderFront(nil)
            await send("o", 31, .command, in: preview)
            note("Little Ark keep shortcut promotes the same live tab: \(browser.library.windows.contains { $0.currentTab === little.tab })")
            return
        }
        if ProcessInfo.processInfo.environment["ARK_SELECTION_SHORTCUT_CHECK"] == "1" {
            let tab = browser.newTab(url: base)
            guard let web = browser.controller(for: tab).page.view as? WKWebView else { return }
            for _ in 0..<50 where web.url == nil || web.isLoading { await pause(0.1) }
            window.makeFirstResponder(web)
            _ = try? await web.evaluateJavaScript("""
                document.body.replaceChildren();
                document.body.style.height = '6000px';
                const target = document.body.appendChild(document.createElement('p'));
                target.id = 'selection-target';
                target.style.marginTop = '3000px';
                target.textContent = 'Ark selection';
                getSelection().selectAllChildren(target);
                scrollTo(0, 0);
                window.arkReplaceKeys = 0;
                addEventListener('keydown', e => {
                  if (e.code === 'KeyF' && e.altKey && e.metaKey) {
                    e.preventDefault(); window.arkReplaceKeys++;
                  }
                });
                void 0;
                """)
            func press(_ key: String, code: UInt16, flags: NSEvent.ModifierFlags) async {
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                   context: nil, characters: key, charactersIgnoringModifiers: key,
                                                   isARepeat: false, keyCode: code) else { return }
                NSApp.postEvent(event, atStart: true)
                await pause(0.8)
            }
            let visible = "document.getElementById('selection-target').getBoundingClientRect().top < innerHeight && document.getElementById('selection-target').getBoundingClientRect().bottom > 0"
            let startedOffscreen = (try? await web.evaluateJavaScript(visible)) as? Bool == false
            await press("j", code: 38, flags: .command)
            let jumped = (try? await web.evaluateJavaScript(visible)) as? Bool == true
            note("Jump to Selection brings the offscreen range into view: \(startedOffscreen && jumped)")
            await press("f", code: 3, flags: [.option, .command])
            let count = (try? await web.evaluateJavaScript("window.arkReplaceKeys")) as? Int
            note("Find and Replace reaches the website handler once: \(count == 1 && browser.find == nil)")
            return
        }
        if ProcessInfo.processInfo.environment["ARK_COOKIE_SHORTCUT_CHECK"] == "1" {
            guard base.host == "127.0.0.1", let profile = WebsiteProfile(name: "Cookie shortcut QA") else { return }
            let space = browser.currentSpace
            let previousProfile = space.websiteProfileID
            browser.library.settings.websiteProfiles.append(profile)
            space.websiteProfileID = profile.id
            let keys = Shortcuts.shared
            let combo = KeyCombo("b", [.control, .option, .command])
            defer {
                keys.reset(.clearCookiesAndRefresh)
                space.websiteProfileID = previousProfile
                browser.library.settings.websiteProfiles.removeAll { $0.id == profile.id }
            }
            guard keys.keys(for: .clearCookiesAndRefresh).isEmpty, keys.isAvailable(combo) else { return }
            let tab = browser.newTab(url: base)
            guard let web = browser.controller(for: tab).page.view as? WKWebView else { return }
            for _ in 0..<60 where web.url == nil || web.isLoading { await pause(0.1) }
            guard web.url?.host == base.host else { note("Cookie fixture unavailable"); return }
            let jar = web.configuration.websiteDataStore.httpCookieStore
            for domain in ["127.0.0.1", "example.invalid"] {
                guard let cookie = HTTPCookie(properties: [.name: "ark-shortcut", .value: "qa", .domain: domain, .path: "/"]) else { return }
                await jar.setCookie(cookie)
            }
            let before = await jar.allCookies().filter { $0.name == "ark-shortcut" }.count
            _ = try? await web.evaluateJavaScript("window.arkBeforeCookieReload = true")
            keys.set(.clearCookiesAndRefresh, to: combo)
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option, .command],
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, characters: "b", charactersIgnoringModifiers: "b",
                                                isARepeat: false, keyCode: 11) else { return }
            NSApp.postEvent(event, atStart: true)
            var reloaded = false
            for _ in 0..<50 {
                await pause(0.1)
                reloaded = (try? await web.evaluateJavaScript("typeof window.arkBeforeCookieReload === 'undefined'")) as? Bool == true
                if reloaded && !web.isLoading { break }
            }
            let retained = await jar.allCookies().filter { $0.name == "ark-shortcut" }
            note("Custom Clear Cookies and Refresh reloads only the QA page and preserves other-site cookies: \(before == 2 && reloaded && web.url == base && retained.map(\.domain) == ["example.invalid"])")
            for cookie in retained { await jar.deleteCookie(cookie) }
            return
        }
        if ProcessInfo.processInfo.environment["ARK_FOLDER_SHORTCUT_CHECK"] == "1" {
            let space = browser.currentSpace
            guard let parent = space.addPinFolder(named: "Shortcut Parent"),
                  let child = space.addPinFolder(named: "Shortcut Child", inside: parent.id) else { return }
            let original = browser.newTab(url: base)
            let keys = Shortcuts.shared
            let combo = KeyCombo("b", [.control, .option, .command])
            let actions: [ShortcutAction] = [.collapseFolders, .expandFolders, .duplicateTab, .newFolder, .newSpace, .renameCurrentTab, .findSelection]
            guard actions.allSatisfy({ keys.keys(for: $0).isEmpty }), keys.isAvailable(combo) else {
                note("Folder shortcut check needs a clean QA profile")
                return
            }
            defer { for action in actions { keys.reset(action) } }
            for action in actions {
                keys.set(action, to: combo)
                if action == .findSelection, let web = browser.currentController?.page.view as? WKWebView {
                    window.makeFirstResponder(web)
                    _ = try? await web.evaluateJavaScript("""
                        const label = document.body.appendChild(document.createElement('p'));
                        label.textContent = 'Ark selected words';
                        getSelection().selectAllChildren(label);
                        void 0;
                        """)
                }
                await pause(0.4)
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                                                  modifierFlags: [.control, .option, .command],
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil,
                                                  characters: "b", charactersIgnoringModifiers: "b",
                                                  isARepeat: false, keyCode: 11) else { return }
                NSApp.postEvent(event, atStart: true)
                await pause(0.5)
                let folders = space.pinFolders.filter { $0.id == parent.id || $0.id == child.id }
                let passed: Bool
                switch action {
                case .collapseFolders: passed = folders.count == 2 && folders.allSatisfy(\.isCollapsed)
                case .expandFolders: passed = folders.count == 2 && folders.allSatisfy { !$0.isCollapsed }
                case .duplicateTab: passed = browser.currentTab?.id != original.id && browser.currentTab?.url == original.url
                case .newFolder:
                    passed = browser.newFolderSpaceID == space.id
                    browser.newFolderSpaceID = nil
                case .newSpace:
                    passed = browser.draftSpace != nil
                    browser.dismissSpaceCreation()
                case .renameCurrentTab:
                    if let sheet = window.attachedSheet, let editor = sheet.firstResponder as? NSTextView {
                        editor.selectAll(nil)
                        editor.insertText("Renamed shortcut fixture", replacementRange: editor.selectedRange())
                        sheet.defaultButtonCell?.performClick(nil)
                        await pause(0.4)
                    }
                    passed = browser.currentTab?.customTitle == "Renamed shortcut fixture"
                    if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
                case .findSelection:
                    passed = browser.find?.text == "Ark selected words" && browser.find?.found == true
                    browser.closeFind()
                default: passed = false
                }
                note("Configured \(action.title) dispatched: \(passed)")
            }
            return
        }
        await editorPreviews(browser, window: window, base: base)
    }

    private func editorPreviews(_ browser: Browser, window: NSWindow, base: URL) async {
        if ProcessInfo.processInfo.environment["ARK_TAB_EDITOR_UNDO_CHECK"] == "1" {
            let edited = browser.newTab(url: base)
            guard let web = browser.controller(for: edited).page.view as? WKWebView else { return }
            for _ in 0..<60 where web.window == nil || web.isLoading { await pause(0.1) }
            window.makeFirstResponder(web)
            let closedShadow = ProcessInfo.processInfo.environment["ARK_CLOSED_SHADOW_EDITOR"] == "1"
            let field = closedShadow ? "window.arkFixtureInput" : "document.querySelector('input')"
            if closedShadow {
                _ = try? await web.evaluateJavaScript("""
                    const host = document.body.appendChild(document.createElement('div'));
                    window.arkFixtureInput = host.attachShadow({mode:'closed'}).appendChild(document.createElement('input'));
                    void 0;
                    """)
            }
            let insert = "\(field).focus(); document.execCommand('insertText', false, 'abc')"
            guard (try? await web.evaluateJavaScript(insert)) as? Bool == true else {
                note("Could not edit fixture input")
                return
            }
            let other = browser.newTab(url: URL(string: "about:blank"))
            await pause(0.4)
            browser.close(other)
            await pause(0.4)
            _ = try? await web.evaluateJavaScript("\(field).focus()")
            await pause(0.15)
            func postEditorKey(redo: Bool) async {
                var flags: NSEvent.ModifierFlags = redo ? [.command, .shift] : .command
                if ProcessInfo.processInfo.environment["ARK_UNDO_CAPS_LOCK"] == "1" { flags.insert(.capsLock) }
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil,
                                                   characters: redo ? "Z" : "z", charactersIgnoringModifiers: "z",
                                                   isARepeat: false, keyCode: 6) else { return }
                NSApp.postEvent(event, atStart: true)
                await pause(0.3)
            }
            for redo in [false, true] {
                await postEditorKey(redo: redo)
                let value = (try? await web.evaluateJavaScript("\(field).value")) as? String
                let correct = browser.currentTab === edited && browser.currentController?.page.state.isEditingText == true && value == (redo ? "abc" : "")
                note("Editor \(redo ? "Redo" : "Undo") after closing another tab: \(correct); selected=\(browser.currentTab === edited) length=\(value?.count ?? -1)")
            }

            let space = browser.currentSpace
            guard let source = space.addPinFolder(named: "Before move"),
                  let folder = space.addPinFolder(named: "After move"),
                  space.addPinnedLink(URL(string: "https://example.invalid/first")!, toFolder: source.id),
                  let first = space.pinned.last,
                  space.addPinnedLink(URL(string: "https://example.invalid/second")!, toFolder: source.id),
                  let second = space.pinned.last else { note("Could not prepare sidebar Undo fixture"); return }
            browser.moveSelectedPins([first, second], into: folder.id)
            guard browser.canUndoSidebarPinMove else { note("Sidebar Undo fixture move failed"); return }
            await postEditorKey(redo: false)
            await postEditorKey(redo: false)
            let text = (try? await web.evaluateJavaScript("\(field).value")) as? String
            note("Empty editor Undo preserves pending sidebar move: \(text == "" && browser.canUndoSidebarPinMove && first.pinFolderID == folder.id && second.pinFolderID == folder.id)")
            _ = try? await web.evaluateJavaScript("\(field).blur()")
            for _ in 0..<20 where browser.currentController?.page.state.isEditingText == true { await pause(0.05) }
            await postEditorKey(redo: false)
            note("Undo after leaving editor restores both pins: \(!browser.canUndoSidebarPinMove && first.pinFolderID == source.id && second.pinFolderID == source.id && browser.currentTab === edited)")
            _ = try? await web.evaluateJavaScript(insert)
            let closedURL = base.appendingPathComponent("closed-tab")
            let closed = browser.newTab(url: closedURL)
            await pause(0.4)
            browser.close(closed)
            await pause(0.4)
            window.makeFirstResponder(web)
            _ = try? await web.evaluateJavaScript("document.body.appendChild(document.createElement('button')).focus()")
            for _ in 0..<20 where browser.currentController?.page.state.isEditingText == true { await pause(0.05) }
            let hasTextUndo = web.undoManager?.canUndo == true
            await postEditorKey(redo: false)
            note("Undo on a page button reopens the closed tab despite editor history: \(hasTextUndo && browser.currentTab?.url == closedURL)")
            return
        }
        if ProcessInfo.processInfo.environment["ARK_SHORTCUT_OBSERVATION_CHECK"] == "1" {
            let tab = browser.newTab(url: base)
            for _ in 0..<60 where tab.isLoading || tab.url == nil { await pause(0.1) }
            await pause(0.5)
            guard let page = browser.currentController?.page, let view = page.view as? WKWebView else {
                note("Shortcut observation: no page")
                return
            }
            window.makeFirstResponder(view)
            let id = UUID().uuidString
            let armScript = "window.__arkShortcutObserver.arm('\(id)', 'KeyF', 1); return true;"
            var armed: Bool?
            if ProcessInfo.processInfo.environment["ARK_SHORTCUT_OBSERVATION_FRAME"] == "1",
               let webPage = page as? WebKitPage {
                for _ in 0..<30 where webPage.registeredFrameIDs.count < 2 { await pause(0.1) }
                for frame in webPage.registeredFrameIDs {
                    let isMain = try? await webPage.evaluate("return window === window.top;", inFrame: frame,
                                                              inWorld: "ark.shortcut-observation") as? Bool
                    guard isMain == false else { continue }
                    _ = try? await webPage.evaluate("document.querySelector('input')?.focus();", inFrame: frame, inWorld: "page")
                    armed = try? await webPage.evaluate(armScript, inFrame: frame, inWorld: "ark.shortcut-observation") as? Bool
                    break
                }
            } else {
                _ = try? await view.evaluateJavaScript("document.querySelector('input')?.focus()")
                armed = try? await page.evaluate(armScript, inWorld: "ark.shortcut-observation") as? Bool
            }
            note("Shortcut observation ready: id=\(id) armed=\(armed == true)")
            await pause(25)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_SHORTCUT_REPEAT_CHECK"] == "1" {
            browser.commandBar = nil
            let defaults = UserDefaults.standard
            let oldOverrides = defaults.data(forKey: "shortcutOverrides")
            defer {
                if let oldOverrides { defaults.set(oldOverrides, forKey: "shortcutOverrides") }
                else { defaults.removeObject(forKey: "shortcutOverrides") }
            }
            let shortcuts = Shortcuts.shared
            shortcuts.set(.sidebar, to: KeyCombo("b", [.control, .option, .command]))
            shortcuts.set(.panel, to: KeyCombo("v", [.control, .option, .command]))
            func post(_ key: String, code: UInt16, repeatKey: Bool) {
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                                                modifierFlags: [.control, .option, .command],
                                                timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil,
                                                characters: key, charactersIgnoringModifiers: key,
                                                isARepeat: repeatKey, keyCode: code) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
            let sidebarStart = browser.isSidebarDocked
            post("b", code: 11, repeatKey: false)
            await pause(0.4)
            let sidebarAfterPress = browser.isSidebarDocked
            post("b", code: 11, repeatKey: true)
            await pause(0.4)
            let sidebarAfterRepeat = browser.isSidebarDocked
            post("b", code: 11, repeatKey: false)
            await pause(0.4)
            note("Custom sidebar shortcut: first press toggles=\(sidebarAfterPress != sidebarStart), repeat ignored=\(sidebarAfterRepeat == sidebarAfterPress), next press toggles=\(browser.isSidebarDocked == sidebarStart)")
            let panelStart = browser.panel
            post("v", code: 9, repeatKey: false)
            await pause(0.4)
            let panelAfterPress = browser.panel
            post("v", code: 9, repeatKey: true)
            await pause(0.4)
            let panelAfterRepeat = browser.panel
            post("v", code: 9, repeatKey: false)
            await pause(0.4)
            note("Custom panel shortcut: first press toggles=\(panelAfterPress != panelStart), repeat ignored=\(panelAfterRepeat == panelAfterPress), next press toggles=\(browser.panel == panelStart)")
            return
        }
        if ProcessInfo.processInfo.environment["ARK_DOWNLOAD_DROP_CHECK_ONLY"] == "1" {
            await checkDownloadDrop(browser, base: base)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_BROWSA_PORT_CHECK_ONLY"] == "1" {
            await checkBrowsaPort(browser, base: base)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_PAGE_CLOSE_CHECK_ONLY"] == "1" {
            let tab = browser.newTab(url: URL(string: "about:blank"))
            guard let controller = browser.library.existingController(for: tab),
                  let view = controller.page.view as? WKWebView else { note("Page close: page unavailable"); return }
            let oldSetting = view.configuration.preferences.javaScriptCanOpenWindowsAutomatically
            defer { view.configuration.preferences.javaScriptCanOpenWindowsAutomatically = oldSetting; browser.close(tab) }
            view.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
            view.loadHTMLString("<!doctype html><title>Opener</title>", baseURL: nil)
            await pause(0.5)
            view.uiDelegate?.webViewDidClose?(view)
            note("Page close preserves a user-opened tab: \(browser.library.space(containing: tab) != nil)")
            let before = Set(browser.currentSpace.today.map(\.id))
            _ = try? await view.evaluateJavaScript("window.open('about:blank', '_blank');")
            await pause(0.5)
            if let popup = browser.currentSpace.today.first(where: { !before.contains($0.id) }),
               let child = browser.library.existingController(for: popup)?.page.view as? WKWebView {
                _ = try? await child.evaluateJavaScript("window.close();")
                await pause(0.5)
                note("Page close removes page-opened popup and preserves opener: \(browser.library.space(containing: popup) == nil && browser.library.space(containing: tab) != nil)")
                if browser.library.space(containing: popup) != nil { browser.close(popup) }
            } else { note("Page close: popup was not created") }
            return
        }
        if ProcessInfo.processInfo.environment["ARK_FAVORITE_HOVER_CHECK_ONLY"] == "1" {
            let checkAddressChange = ProcessInfo.processInfo.environment["ARK_CHANGE_HOVER_ADDRESS"] == "1"
            let url = URL(string: checkAddressChange ? "https://linear.app/" : "https://preview-fixture.example/")!
            let pageURL = url.appending(path: "recent")
            browser.addFavorite(url: url, title: "Fixture Favorite")
            await browser.library.profileHistory.store(for: browser.currentSpace.websiteProfileID).recordVisit(url: pageURL, title: "Fixture Recent Page", source: .typed)
            guard let favorite = browser.favorites.first(where: { $0.url == url }) else { note("Favorite preview: favorite missing"); return }
            if checkAddressChange {
                let replacement = URL(string: "https://figma.com/")!
                await browser.library.profileHistory.store(for: browser.currentSpace.websiteProfileID).recordVisit(
                    url: replacement.appending(path: "new-page"), title: "Updated Recent Page", source: .typed)
                func anchor(hovered: Bool) -> some View {
                    let address = browser.favorites.first { $0.id == favorite.id }?.url
                    let source = MacRecentPageSource(id: favorite.id, url: address, kind: .favorite, recentPagesEnabled: true)
                    return Text("Fixture Favorite").modifier(MacRecentPagesPreview(source: source, hovered: hovered,
                                                                                  suspended: false)).environment(browser)
                }
                let host = NSHostingView(rootView: anchor(hovered: false))
                let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 100),
                                     styleMask: [.titled], backing: .buffered, defer: false)
                panel.isReleasedWhenClosed = false
                panel.contentView = host
                panel.center()
                panel.makeKeyAndOrderFront(nil)
                defer { panel.close(); browser.removeFavorite(favorite) }
                await pause(0.2)
                let existing = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
                host.rootView = anchor(hovered: true)
                await pause(0.1)
                guard browser.library.updateFavoriteAddress(favorite.id, address: replacement.absoluteString,
                                                           profileID: browser.currentSpace.websiteProfileID) else {
                    note("Favorite address edit failed"); return
                }
                host.rootView = anchor(hovered: true)
                await pause(1)
                guard let popover = NSApp.windows.first(where: { $0.isVisible && !existing.contains($0.windowNumber) && $0.className.contains("Popover") }) else {
                    note("Edited Favorite preview missing"); return
                }
                saveVisible("favorite-preview-edited", in: popover)
                note("Captured the edited Favorite preview")
                return
            }
            for _ in 0..<30 where browser.sidebarDragging?.tileFrames[favorite.id] == nil { await pause(0.1) }
            guard let dragging = browser.sidebarDragging, let frame = dragging.tileFrames[favorite.id] else { note("Favorite preview: tile frame missing"); return }
            let point = NSPoint(x: frame.midX + dragging.originInWindow.x,
                                y: (window.contentView?.bounds.height ?? window.frame.height) - frame.midY - dragging.originInWindow.y)
            let before = Set(NSApp.windows.map(\.windowNumber))
            let oldMouse = window.acceptsMouseMovedEvents
            window.acceptsMouseMovedEvents = true
            if let screen = NSScreen.screens.first, let oldPosition = CGEvent(source: nil)?.location {
                let screenPoint = window.convertPoint(toScreen: point)
                let target = CGPoint(x: screenPoint.x, y: screen.frame.maxY - screenPoint.y)
                let moved = CGWarpMouseCursorPosition(target) == .success
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target, mouseButton: .left)?.post(tap: .cghidEventTap)
                await pause(1.5)
                let popovers = NSApp.windows.filter { $0.isVisible && !before.contains($0.windowNumber) }
                note("Favorite preview pointer moved: \(moved), hover opened additional windows: \(popovers.count), classes: \(popovers.map(\.className))")
                if let popover = popovers.first { saveVisible("favorite-preview", in: popover) }
                CGWarpMouseCursorPosition(oldPosition)
            }
            window.acceptsMouseMovedEvents = oldMouse
            browser.removeFavorite(favorite)
            return
        }
        await videoPreviews(browser, window: window, base: base)
    }

    private func videoPreviews(_ browser: Browser, window: NSWindow, base: URL) async {
        if ProcessInfo.processInfo.environment["ARK_VIDEO_KEYS_CHECK_ONLY"] == "1" {
            guard let engine = browser.engine as? WebKitEngine else { note("Video keys: engine unavailable"); return }
            let previous = engine.videoKeyControls
            defer { engine.videoKeyControls = previous }
            engine.videoKeyControls = true
            let tab = browser.newTab(url: base)
            guard let page = browser.library.existingController(for: tab)?.page else { note("Video keys: page unavailable"); return }
            for _ in 0..<50 where page.state.isLoading || page.state.url?.host() != base.host() { await pause(0.1) }
            let initialState = try? await page.evaluate("return JSON.stringify({installed: window.__arkVideoKeys, off: window.__arkVideoKeysOff});", inWorld: "ark.video-keys") as? String
            let result = try? await page.evaluate("""
                const video = document.createElement('video');
                video.src = '/apps/ark/Mac/Resources/ark-film.mp4'; video.controls = true; video.muted = true;
                document.body.append(video);
                await new Promise((resolve, reject) => { video.onloadedmetadata = resolve; video.onerror = reject; });
                video.currentTime = 10;
                await new Promise(resolve => video.onseeked = resolve);
                const event = new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true, cancelable: true });
                video.dispatchEvent(event);
                return JSON.stringify({time: video.currentTime, prevented: event.defaultPrevented});
                """, inWorld: "ark.video-key-check") as? String
            note("Video keys initial listener: \(initialState ?? "unavailable"), event result: \(result ?? "unavailable")")
            engine.videoKeyControls = false
            await pause(1)
            let offState = try? await page.evaluate("return String(window.__arkVideoKeysOff);", inWorld: "ark.video-keys") as? String
            let disabled = try? await page.evaluate("""
                const video = document.querySelector('video'); const before = video.currentTime;
                const event = new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true, cancelable: true });
                video.dispatchEvent(event);
                return JSON.stringify({ before, after: video.currentTime, prevented: event.defaultPrevented });
                """, inWorld: "ark.video-key-check") as? String
            note("Video keys disabled on existing page: flag \(offState ?? "unavailable"), times \(disabled ?? "unavailable")")
            if let webPage = page as? WebKitPage, var iframeURL = URLComponents(url: base, resolvingAgainstBaseURL: false) {
                iframeURL.host = "localhost"
                if let address = iframeURL.url?.absoluteString,
                   let encoded = try? JSONEncoder().encode(address), let literal = String(data: encoded, encoding: .utf8) {
                    engine.videoKeyControls = true
                    _ = try? await page.evaluate("const frame = document.createElement('iframe'); frame.src = \(literal); document.body.append(frame);", inWorld: "page")
                    var frameID: String?
                    for _ in 0..<50 {
                        for id in webPage.registeredFrameIDs {
                            let host = try? await webPage.evaluate("return location.hostname;", inFrame: id, inWorld: "ark.video-keys") as? String
                            if host == "localhost" { frameID = id; break }
                        }
                        if frameID != nil { break }
                        await pause(0.1)
                    }
                    if let frameID {
                        let before = try? await webPage.evaluate("return String(window.__arkVideoKeysOff);", inFrame: frameID, inWorld: "ark.video-keys") as? String
                        engine.videoKeyControls = false
                        await pause(0.7)
                        let after = try? await webPage.evaluate("return String(window.__arkVideoKeysOff);", inFrame: frameID, inWorld: "ark.video-keys") as? String
                        note("Cross-origin iframe video keys disabled live: \(before == "false" && after == "true") (before: \(before ?? "unavailable"), after: \(after ?? "unavailable"))")
                        engine.videoKeyControls = true
                        let known = Set(webPage.registeredFrameIDs)
                        _ = try? await page.evaluate("const late = document.createElement('iframe'); late.src = \(literal); document.body.append(late);", inWorld: "page")
                        engine.videoKeyControls = false
                        var lateID: String?
                        for _ in 0..<50 {
                            lateID = webPage.registeredFrameIDs.first { !known.contains($0) }
                            if lateID != nil { break }
                            await pause(0.1)
                        }
                        await pause(0.5)
                        if let lateID {
                            let lateState = try? await webPage.evaluate("return String(window.__arkVideoKeysOff);", inFrame: lateID, inWorld: "ark.video-keys") as? String
                            note("Late iframe reconciles disabled video keys: \(lateState == "true") (flag: \(lateState ?? "unavailable"))")
                        } else { note("Late iframe video keys: frame unavailable") }
                    } else { note("Cross-origin iframe video keys: frame unavailable") }
                }
            }
            browser.close(tab)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_CLEAN_MENU_CHECK_ONLY"] == "1" {
            let tab = browser.newTab(url: URL(string: "about:blank"))
            await pause(0.5)
            if let view = browser.library.existingController(for: tab)?.page.view {
                note("Clean link menu fixture: \(await PageMenuItems.checkCleanLinkMenu(in: view))")
            } else { note("Clean link menu fixture: page missing") }
            browser.close(tab)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_BOOST_PICKER_CHECK_ONLY"] == "1" {
            let tab = browser.newTab(url: base)
            guard let view = browser.library.existingController(for: tab)?.page.view as? WKWebView else { return }
            for _ in 0..<100 where view.isLoading || view.url?.host != base.host { await pause(0.1) }
            guard let coords = try? await view.evaluateJavaScript("""
                (() => { const h = document.querySelector('h1'); h.scrollIntoView(); const r = h.getBoundingClientRect();
                    return [r.x + r.width / 2, r.y + r.height / 2]; })()
                """) as? [Double], coords.count == 2, let picker = browser.selectSiteElementToHide() else {
                note("Boost picker unavailable on loaded page"); return
            }
            let point = NSPoint(x: coords[0], y: coords[1])
            let accessible = picker.isAccessibilityElement() && picker.accessibilityLabel()?.contains("hide") == true
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = captureMouseEvent(type, at: point, in: picker, window: window) else { return }
                NSApp.sendEvent(event)
            }
            let hidden = "getComputedStyle(document.querySelector('h1')).display === 'none'"
            for _ in 0..<40 {
                if (try? await view.evaluateJavaScript(hidden) as? Bool) == true { break }
                await pause(0.1)
            }
            let before = (try? await view.evaluateJavaScript(hidden) as? Bool) == true
            _ = try? await view.evaluateJavaScript("const h = document.querySelector('h1'); h.replaceWith(h.cloneNode(true))")
            await pause(0.5)
            let after = (try? await view.evaluateJavaScript(hidden) as? Bool) == true
            note("Boost picker on \(base.host ?? ""): accessible instructions \(accessible), clicked heading hidden \(before), replacement hidden \(after)")
            return
        }
        if ProcessInfo.processInfo.environment["ARK_BOOST_DYNAMIC_CHECK_ONLY"] == "1" {
            let url = URL(string: "https://boost-fixture.ark.local/")!
            let tab = browser.newTab(url: url)
            guard let view = browser.library.existingController(for: tab)?.page.view as? WKWebView else { note("Boost dynamic fixture: page missing"); return }
            view.loadHTMLString("<!doctype html><main><div class='card'>Other</div><div class='card'>Target</div></main>", baseURL: url)
            for _ in 0..<50 where view.isLoading || view.url?.host() != url.host() { await pause(0.1) }
            let world = WKContentWorld.world(name: "ark.site-style")
            _ = try? await view.callAsyncJavaScript("""
                const NativeObserver = MutationObserver;
                globalThis.arkObserverCounts = { starts: 0, stops: 0 };
                globalThis.MutationObserver = class extends NativeObserver {
                    observe(...args) { globalThis.arkObserverCounts.starts++; return super.observe(...args); }
                    disconnect() { globalThis.arkObserverCounts.stops++; return super.disconnect(); }
                };
                """, arguments: [:], in: nil, contentWorld: world)
            let styles = SiteStyles(fileURL: nil)
            let rule = HiddenSiteElement(selector: "main > div:nth-child(2)", label: "Target", fingerprint: "div\n\nTarget", family: "div.card")
            do {
                try styles.hide(rule, for: "boost-fixture.ark.local")
                await styles.apply(to: view, on: "boost-fixture.ark.local")
                let before = (try? await view.evaluateJavaScript("getComputedStyle(document.querySelectorAll('.card')[1]).display")) as? String
                _ = try? await view.evaluateJavaScript("document.querySelector('main').prepend(document.querySelectorAll('.card')[1])")
                await pause(0.3)
                let moved = (try? await view.evaluateJavaScript("JSON.stringify([...document.querySelectorAll('.card')].map(x => [x.textContent, getComputedStyle(x).display]))")) as? String
                try styles.restore(rule.selector, for: "boost-fixture.ark.local")
                await styles.apply(to: view, on: "boost-fixture.ark.local", includingRemoval: true)
                let restored = (try? await view.evaluateJavaScript("getComputedStyle(document.querySelector('.card')).display")) as? String
                let counts = (try? await view.callAsyncJavaScript("return JSON.stringify(globalThis.arkObserverCounts)", arguments: [:], in: nil, contentWorld: world)) as? String
                try styles.hide(rule, for: "boost-fixture.ark.local")
                await styles.apply(to: view, on: "boost-fixture.ark.local")
                let rehidden = (try? await view.evaluateJavaScript("getComputedStyle(document.querySelector('.card')).display")) as? String
                let reconnected = (try? await view.callAsyncJavaScript("return JSON.stringify(globalThis.arkObserverCounts)", arguments: [:], in: nil, contentWorld: world)) as? String
                note("Boost dynamic guard: initial \(before ?? "nil"), reordered \(moved ?? "nil"), restored \(restored ?? "nil"), observers \(counts ?? "nil"), rehidden \(rehidden ?? "nil"), observers after reapply \(reconnected ?? "nil")")
            } catch { note("Boost dynamic fixture failed: \(error)") }
            browser.close(tab)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_PIP_VIDEO_CHECK_ONLY"] == "1" {
            let previous = UserDefaults.standard.object(forKey: Preferences.automaticVideoPiPKey)
            let previousSpaceSetting = UserDefaults.standard.object(forKey: Preferences.automaticVideoPiPOnSpaceSwitchKey)
            let previousDisabledHosts = browser.settings.automaticPiPDisabledHosts
            defer {
                if let previous { UserDefaults.standard.set(previous, forKey: Preferences.automaticVideoPiPKey) }
                else { UserDefaults.standard.removeObject(forKey: Preferences.automaticVideoPiPKey) }
                if let previousSpaceSetting { UserDefaults.standard.set(previousSpaceSetting, forKey: Preferences.automaticVideoPiPOnSpaceSwitchKey) }
                else { UserDefaults.standard.removeObject(forKey: Preferences.automaticVideoPiPOnSpaceSwitchKey) }
                browser.settings.automaticPiPDisabledHosts = previousDisabledHosts
                browser.library.videoPictureInPicture.stop()
            }
            UserDefaults.standard.set(true, forKey: Preferences.automaticVideoPiPKey)
            if let host = base.host()?.lowercased() { browser.settings.automaticPiPDisabledHosts.remove(host) }
            let videoTab = browser.newTab(url: base)
            guard let page = browser.library.existingController(for: videoTab)?.page else { note("PiP video fixture: page missing"); return }
            for _ in 0..<50 where page.state.isLoading || page.state.url?.host() != base.host() { await pause(0.1) }
            let setup = """
                document.body.innerHTML = '<video controls muted playsinline style="width:640px;height:360px" src="/apps/ark/Mac/Resources/ark-film.mp4"></video>';
                const video = document.querySelector('video');
                try { await video.play(); video.muted = false; return true; } catch (_) { return false; }
                """
            var started = false
            do { started = (try await page.evaluate(setup, inWorld: "ark.pip-video-check") as? Bool) == true }
            catch { note("PiP video setup error: \(error.localizedDescription), URL: \(page.state.url?.absoluteString ?? "nil")") }
            await pause(1)
            let state = try? await page.evaluate("const v = document.querySelector('video'); return JSON.stringify({ready: v.readyState, paused: v.paused, muted: v.muted, duration: v.duration});", inWorld: "ark.pip-video-check") as? String
            let other = browser.newTab(url: URL(string: "about:blank"))
            await pause(2)
            note("PiP real video playback started: \(started), state: \(state ?? "unavailable"), floated after tab switch: \(browser.library.videoPictureInPicture.isFloating(videoTab.id))")
            browser.select(videoTab)
            await pause(1)
            if let host = base.host()?.lowercased() { browser.settings.automaticPiPDisabledHosts.insert(host) }
            browser.select(other)
            await pause(2)
            let disabledHostStayedInline = !browser.library.videoPictureInPicture.isFloating(videoTab.id)
            let disabledHostState = try? await page.evaluate("return document.querySelector('video').webkitPresentationMode", inWorld: "ark.pip-video-check") as? String
            note("PiP disabled host stayed inline: \(disabledHostStayedInline && disabledHostState == "inline") (mode: \(disabledHostState ?? "unavailable"))")
            browser.select(videoTab)
            await pause(1)
            if let host = base.host()?.lowercased() { browser.settings.automaticPiPDisabledHosts.remove(host) }
            let originalSpace = browser.currentSpace
            let nextSpace = browser.library.addSpace()
            UserDefaults.standard.set(false, forKey: Preferences.automaticVideoPiPOnSpaceSwitchKey)
            browser.selectSpace(nextSpace)
            await pause(2)
            let spaceDisabledState = try? await page.evaluate("return document.querySelector('video').webkitPresentationMode", inWorld: "ark.pip-video-check") as? String
            note("PiP disabled Space switch stayed inline: \(!browser.library.videoPictureInPicture.isFloating(videoTab.id) && spaceDisabledState == "inline") (mode: \(spaceDisabledState ?? "unavailable"))")
            browser.selectSpace(originalSpace)
            browser.select(videoTab)
            await pause(1)
            UserDefaults.standard.set(true, forKey: Preferences.automaticVideoPiPOnSpaceSwitchKey)
            browser.selectSpace(nextSpace)
            await pause(2)
            note("PiP enabled Space switch floated: \(browser.library.videoPictureInPicture.isFloating(videoTab.id))")
            browser.selectSpace(originalSpace)
            browser.select(videoTab)
            await pause(1)
            browser.close(other)
            browser.close(videoTab)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_PIP_SPACE_TRACK_CHECK_ONLY"] == "1" {
            let pip = browser.library.videoPictureInPicture
            let initial = browser.currentSpace.id
            let registered = pip.trackedSpace(for: browser) == initial
            let next = browser.library.addSpace()
            browser.selectSpace(next)
            await pause(0.5)
            let advanced = pip.trackedSpace(for: browser) == next.id
            pip.registerWindow(browser)
            let retained = pip.trackedSpace(for: browser) == next.id
            pip.unregisterWindow(browser)
            let cleared = pip.trackedSpace(for: browser) == nil
            note("PiP Space tracking registered, advanced by SwiftUI, retained and cleared: \(registered && advanced && retained && cleared) (registered: \(registered), advanced: \(advanced), retained: \(retained), cleared: \(cleared))")
            return
        }
        if ProcessInfo.processInfo.environment["ARK_PIP_PROBE_CHECK_ONLY"] == "1" {
            let tab = browser.newTab(url: URL(string: "about:blank"))
            guard let page = browser.library.existingController(for: tab)?.page else { note("PiP probe page missing"); return }
            await pause(1)
            let source = VideoPictureInPicture.debugProbeScript
            let fixture = """
                const original = document.querySelectorAll.bind(document);
                const parent = { tagName: 'DIV', className: 'video-preview', parentElement: document.body };
                const video = { tagName: 'VIDEO', parentElement: parent, duration: 30, readyState: 4,
                    paused: false, ended: false, muted: false, volume: 1, srcObject: null,
                    hasAttribute: () => false, getBoundingClientRect: () => ({left:0, top:0, right:640, bottom:360}),
                    webkitSupportsPresentationMode: () => true };
                document.querySelectorAll = selector => selector === 'video' ? [video] : original(selector);
                const run = new Function('automatic', \(String(reflecting: source)));
                const result = { previewAuto: run(true).state, previewManual: run(false).state };
                parent.className = 'player'; video.duration = 5;
                result.shortAuto = run(true).state; result.shortManual = run(false).state;
                video.duration = Infinity; result.liveAuto = run(true).state;
                document.querySelectorAll = original;
                return JSON.stringify(result);
                """
            let result = try? await page.evaluate(fixture, inWorld: "ark.pip-probe") as? String
            note("WebKit PiP candidate fixture: \(result ?? "unavailable")")
            browser.close(tab)
            return
        }
        await commandFieldPreviews(browser, window: window, base: base)
    }

    private func commandFieldPreviews(_ browser: Browser, window: NSWindow, base: URL) async {
        if ProcessInfo.processInfo.environment["ARK_COMMAND_FIELD_CHECK_ONLY"] == "1" {
            browser.showCommandBar(.newTab)
            await pause(1)
            let editor = window.firstResponder as? NSTextView
            editor?.insertText("https://example.com/", replacementRange: NSRange(location: 0, length: (editor?.string as NSString?)?.length ?? 0))
            await pause(0.5)
            if let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                            windowNumber: window.windowNumber, context: nil, characters: "\r",
                                            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) {
                NSApp.sendEvent(enter)
            }
            await pause(2)
            note("command field takes focus and Return opens address: \(editor != nil && browser.commandBar == nil && browser.currentTab?.url?.host() == "example.com") (editor: \(editor != nil), address: \(browser.currentTab?.url?.absoluteString ?? "nil"))")
            return
        }
        if ProcessInfo.processInfo.environment["ARK_PIN_UNREAD_CHECK_ONLY"] == "1" {
            let cases = TabRow.unreadCount(title: "(3) Messages", host: "example.com") == "3"
                && TabRow.unreadCount(title: "Inbox (1,234) – Mail", host: "mail.google.com") == "99+"
                && TabRow.unreadCount(title: "Inbox (3) – Mail", host: "example.com") == nil
                && TabRow.unreadCount(title: "(0) Messages", host: "example.com") == nil
                && TabRow.unreadCount(title: "(12+) Messages", host: "example.com") == "12+"
            note("pinned preview title unread parsing: \(cases)")
            return
        }
        if ProcessInfo.processInfo.environment["ARK_PASTE_GO_CHECK_ONLY"] == "1" {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let field = WorkspaceCommandField.FocusingField(frame: NSRect(x: 20, y: 20, width: 200, height: 30))
            field.pasteboard = board
            var opened: URL?
            field.pasteAction = .pasteAndGo { opened = $0 }
            window.contentView?.addSubview(field)
            window.makeFirstResponder(field)
            await pause(0.3)
            board.clearContents()
            board.setString("https://example.com/path", forType: .string)
            let event = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 30, y: 30), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            let menu = event.flatMap { field.currentEditor()?.menu(for: $0) }
            let action = menu?.items.first { $0.title == "Paste and Go" }
            if let action, let selector = action.action { _ = NSApp.sendAction(selector, to: action.target, from: action) }
            note("Paste and Go native editor and action: \(field.currentEditor() is WorkspaceCommandField.Editor && action != nil && opened?.absoluteString == "https://example.com/path")")
            let before = browser.currentSpace.allTabs.count
            field.pasteAction = .pasteAndGo { browser.perform(.open($0), mode: .newTab, rememberTypedAddress: true) }
            if let action, let selector = action.action { _ = NSApp.sendAction(selector, to: action.target, from: action) }
            await pause(2)
            note("Paste and Go opens expected URL in a new tab: \(browser.currentSpace.allTabs.count == before + 1 && browser.currentTab?.url?.absoluteString == "https://example.com/path") (tabs: \(before) -> \(browser.currentSpace.allTabs.count), URL: \(browser.currentTab?.url?.absoluteString ?? "nil"))")
            board.clearContents()
            board.setString("javascript:alert(1)", forType: .string)
            let unsafeMenu = event.flatMap { field.currentEditor()?.menu(for: $0) }
            note("Paste and Go excludes unsafe clipboard scheme: \(unsafeMenu?.items.contains { $0.title == "Paste and Go" } == false)")
            field.removeFromSuperview()
            return
        }
        if ProcessInfo.processInfo.environment["ARK_MINI_PLAYER_PREVIEW"] == "1" {
            await miniPlayerPreview(browser, base: base)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_PIP_FRAME_CHECK_ONLY"] == "1" {
            await pictureInPictureFrameCheck(browser, base: base)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_FOLDER_SEARCH_ICONS"] == "1" {
            let space = browser.currentSpace
            guard let folder = space.addPinFolder(named: "Field guide"),
                  let child = space.addPinFolder(named: "Notes", inside: folder.id) else { return }
            for (name, icon, destination) in [("Field notes", "emoji:🧭", child.id), ("Coastal atlas", "symbol:map.fill", folder.id)] {
                let url = base.appending(path: name)
                guard space.addPinnedLink(url, toFolder: destination), let pin = space.pinned.last else { return }
                pin.customTitle = name
                pin.customIcon = icon
            }
            browser.commandFolderID = folder.id
            await pause(1)
            guard let sheet = window.attachedSheet else { note("Folder search sheet missing"); return }
            saveVisible("folder-search-site-icons", in: sheet)
            func press(_ code: UInt16, _ text: String, flags: NSEvent.ModifierFlags = []) async {
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber,
                                                    context: nil, characters: text, charactersIgnoringModifiers: text,
                                                    isARepeat: false, keyCode: code) { NSApp.sendEvent(event) }
                }
                await pause(0.2)
            }
            await press(125, "\u{F701}", flags: [.numericPad, .function])
            saveVisible("folder-search-keyboard", in: sheet)
            await press(36, "\r")
            note("Down and Return selected the nested Field notes pin: \(browser.currentTab?.customTitle == "Field notes" && browser.commandFolderID == nil)")
            browser.commandFolderID = nil
            return
        }
        if ProcessInfo.processInfo.environment["ARK_PAGE_SPLIT_DRAG_CHECK_ONLY"] == "1" {
            await pageSplitDrag(browser, window: window, base: base)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_MULTI_DRAG_CHECK_ONLY"] == "1" {
            await multiDragRoundTrip(browser, base: base)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_PIN_FOLDER_CHECK_ONLY"] == "1" {
            browser.newTab(url: base.appending(path: "field-notes.html"))
            await pause(0.8)
            await pinFolderPreview(browser, window: window, base: base)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_FIND_SITE_PRIORITY_CHECK"] == "1" {
            let custom = ProcessInfo.processInfo.environment["ARK_FIND_CUSTOM_SHORTCUT_CHECK"] == "1"
            let defaults = UserDefaults.standard
            let oldOverrides = defaults.data(forKey: "shortcutOverrides")
            defer {
                if let oldOverrides { defaults.set(oldOverrides, forKey: "shortcutOverrides") }
                else { defaults.removeObject(forKey: "shortcutOverrides") }
            }
            if custom { Shortcuts.shared.set(.find, to: KeyCombo("b", [.control, .option, .command])) }
            for claimed in [true, false] {
                let url = URL(string: claimed ? base.absoluteString : base.absoluteString + "?unclaimed")!
                let tab = browser.newTab(url: url)
                for _ in 0..<60 where tab.isLoading || tab.url == nil { await pause(0.1) }
                await pause(0.5)
                guard let view = browser.currentController?.page.view as? WKWebView else { note("Find fixture missing web view"); return }
                window.makeKeyAndOrderFront(nil)
                window.makeFirstResponder(view)
                _ = try? await view.evaluateJavaScript("document.querySelector('input').focus()")
                await pause(0.2)
                let flags: NSEvent.ModifierFlags = custom ? [.control, .option, .command] : .command
                let key = custom ? "b" : "f"
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, characters: key, charactersIgnoringModifiers: key,
                                                isARepeat: false, keyCode: custom ? 11 : 3) { NSApp.postEvent(event, atStart: true) }
                await pause(0.8)
                let text = (try? await view.evaluateJavaScript("document.querySelector('#status').textContent")) as? String
                note("Find custom=\(custom) claimed=\(claimed) page=\(text ?? "missing") findOpen=\(browser.find != nil)")
                if browser.find != nil { browser.closeFind() }
            }
            return
        }
        if ProcessInfo.processInfo.environment["ARK_NEW_NOTE_SPLIT_CHECK"] == "1" {
            guard let profile = WebsiteProfile(name: "New Note fixture") else { note("New Note fixture profile failed"); return }
            let originalProfileID = browser.currentSpace.websiteProfileID
            browser.library.settings.websiteProfiles.append(profile)
            browser.currentSpace.websiteProfileID = profile.id
            let profileID = browser.currentSpace.websiteProfileID
            let previous = browser.library.settings.newDocumentProvider(for: profileID)
            _ = browser.library.settings.setNewDocumentProvider(.googleDocs, for: profileID)
            defer {
                _ = browser.library.settings.setNewDocumentProvider(previous, for: profileID)
                browser.currentSpace.websiteProfileID = originalProfileID
                browser.library.settings.websiteProfiles.removeAll { $0.id == profile.id }
                browser.library.scheduleSave()
            }
            let source = browser.newTab(url: base.appending(path: "field-notes.html"))
            for _ in 0..<50 where source.isLoading || source.url == nil { await pause(0.1) }
            await pause(0.5)
            guard let view = browser.currentController?.page.view as? WKWebView else { note("New Note split fixture missing web view"); return }
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view)
            _ = try? await view.evaluateJavaScript("const i=document.createElement('input'); i.id='ark-test-input'; document.body.append(i); i.focus();")
            await pause(0.3)
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: "\u{0e}", charactersIgnoringModifiers: "n",
                                            isARepeat: false, keyCode: 45) { NSApp.postEvent(event, atStart: true) }
            await pause(1)
            let split = browser.activeSplit
            let other = browser.currentTab
            let value = try? await view.evaluateJavaScript("document.getElementById('ark-test-input').value") as? String
            note("New Note split shortcut from web input: \(split?.contains(source.id) == true && other?.id != source.id && other.map { split?.contains($0.id) == true } == true && value == "")")
            note("New Note split uses the Space profile: \(other.map { browser.library.browsingProfile(for: $0) == .named(profile.id) } == true)")
            for _ in 0..<8 where browser.canAddSplitPane {
                browser.addBlankSplitPane()
                browser.commandBar = nil
            }
            let panesBefore = browser.activeSplit?.tabs.count
            let tabsBefore = browser.currentSpace.today.count
            let atLimit = !browser.canAddSplitPane
            browser.newDocument(inSplit: true)
            note("New Note at split limit leaves tabs and panes intact: \(atLimit && browser.activeSplit?.tabs.count == panesBefore && browser.currentSpace.today.count == tabsBefore)")
            return
        }
        if ProcessInfo.processInfo.environment["ARK_FULL_CAPTURE_SHORTCUT_CHECK"] == "1" {
            let defaults = UserDefaults.standard
            let oldOverrides = defaults.data(forKey: "shortcutOverrides")
            defer {
                if let oldOverrides { defaults.set(oldOverrides, forKey: "shortcutOverrides") }
                else { defaults.removeObject(forKey: "shortcutOverrides") }
            }
            Shortcuts.shared.set(.captureFullPage, to: KeyCombo("b", [.control, .option, .command]))
            let tab = browser.newTab(url: base.appending(path: "field-notes.html"))
            for _ in 0..<50 where tab.isLoading || tab.url == nil { await pause(0.1) }
            await pause(0.5)
            window.makeKeyAndOrderFront(nil)
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option, .command],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: "b", charactersIgnoringModifiers: "b",
                                            isARepeat: false, keyCode: 11) { NSApp.postEvent(event, atStart: true) }
            for _ in 0..<80 where !NSApp.windows.contains(where: { $0 is CaptureEditorWindow && $0.isVisible }) { await pause(0.1) }
            let editor = NSApp.windows.compactMap { $0 as? CaptureEditorWindow }.first { $0.isVisible }
            note("Custom full-page capture shortcut opens editor: \(editor?.model != nil)")
            editor?.close()
            await pause(0.3)
            let available = browser.availableCommands().contains { $0.id == ShortcutAction.captureFullPage.rawValue }
            browser.run(command: ShortcutAction.captureFullPage.rawValue)
            for _ in 0..<80 where !NSApp.windows.contains(where: { $0 is CaptureEditorWindow && $0.isVisible }) { await pause(0.1) }
            let commandEditor = NSApp.windows.compactMap { $0 as? CaptureEditorWindow }.first { $0.isVisible }
            note("Full-page capture command is available and opens editor: \(available && commandEditor?.model != nil)")
            commandEditor?.close()
            return
        }
        if ProcessInfo.processInfo.environment["ARK_SEPARATE_SPLIT_SHORTCUT_CHECK"] == "1" {
            let defaults = UserDefaults.standard
            let oldOverrides = defaults.data(forKey: "shortcutOverrides")
            defer {
                if let oldOverrides { defaults.set(oldOverrides, forKey: "shortcutOverrides") }
                else { defaults.removeObject(forKey: "shortcutOverrides") }
            }
            Shortcuts.shared.set(.separateSplitPane, to: KeyCombo("b", [.control, .option, .command]))
            let first = browser.newTab(url: base.appending(path: "field-notes.html"))
            browser.addBlankSplitPane(on: .sideBySide, beside: first)
            guard let middle = browser.currentTab, middle.id != first.id else { note("Separate fixture could not add second pane"); return }
            browser.commandBar = nil
            browser.addBlankSplitPane(on: .sideBySide, beside: middle)
            guard let selected = browser.currentTab, selected.id != middle.id else { note("Separate fixture could not add third pane"); return }
            browser.commandBar = nil
            let before = browser.activeSplit?.tabs.count == 3
            window.makeKeyAndOrderFront(nil)
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option, .command],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: "b", charactersIgnoringModifiers: "b",
                                            isARepeat: false, keyCode: 11) { NSApp.postEvent(event, atStart: true) }
            await pause(0.5)
            let remaining = browser.split(containing: first.id, in: browser.currentSpace)
            let intact = Set(remaining?.tabs ?? []) == Set([first.id, middle.id])
            let detached = browser.split(containing: selected.id, in: browser.currentSpace) == nil
            let retained = browser.currentSpace.allTabs.contains { $0.id == selected.id }
            note("Custom shortcut separates selected pane and preserves other panes: \(before && intact && detached && retained)")
            let commandAvailable = browser.availableCommands().contains { $0.id == ShortcutAction.separateSplitPane.rawValue }
            let selectedBeforeCommand = browser.currentTab?.id
            browser.run(command: ShortcutAction.separateSplitPane.rawValue)
            let splitRemoved = browser.split(containing: first.id, in: browser.currentSpace) == nil
            let allRetained = [first.id, middle.id, selected.id].allSatisfy { id in browser.currentSpace.allTabs.contains { $0.id == id } }
            let absent = !browser.availableCommands().contains { $0.id == ShortcutAction.separateSplitPane.rawValue }
            note("Separate pane command available in split and preserves tabs: \(commandAvailable && selectedBeforeCommand != nil && splitRemoved && allRetained && absent)")
            browser.select(first)
            browser.clickSidebarTab(first, modifiers: .option)
            guard let copy = browser.currentTab, copy !== first, copy.url == first.url,
                  browser.activeSplit?.tabs == [first.id, copy.id], browser.commandBar == nil else {
                note("Option-click did not duplicate the active page in a split"); return
            }
            browser.addToSplit(middle, on: .stacked, beside: copy)
            let originalTabs = browser.currentSpace.today.map(\.id)
            let expandable = browser.activeSplit?.tabs.count == 3 &&
                browser.availableCommands().contains { $0.id == "expand-current-split" }
            browser.run(command: "expand-current-split")
            let expanded = browser.visibleTabIDs == [copy.id] && browser.activeSplit == nil &&
                browser.currentSpace.today.map(\.id) == originalTabs &&
                !browser.availableCommands().contains { $0.id == "expand-current-split" }
            note("Option-click duplicates the page and Expand keeps the selected pane and all tabs: \(expandable && expanded)")
            browser.clickSidebarTab(first, modifiers: .option)
            let paired = browser.activeSplit?.tabs == [copy.id, first.id]
            browser.clickSidebarTab(first, modifiers: .option, groupedSplit: true)
            note("Option-click pairs another tab and separates a grouped split: \(paired && browser.activeSplit == nil && browser.currentSpace.today.map(\.id) == originalTabs)")
            return
        }
        await pinShortcutPreviews(browser, window: window, base: base)
    }

    private func pinShortcutPreviews(_ browser: Browser, window: NSWindow, base: URL) async {
        if ProcessInfo.processInfo.environment["ARK_RESET_PIN_SHORTCUT_CHECK"] == "1" {
            let space = browser.currentSpace
            guard let folder = space.addPinFolder(named: "Reset fixture"),
                  space.addPinnedLink(base.appending(path: "field-notes.html"), toFolder: folder.id),
                  let tab = space.pinned.last else { note("Reset shortcut fixture setup failed"); return }
            let defaults = UserDefaults.standard
            let oldOverrides = defaults.data(forKey: "shortcutOverrides")
            defer {
                if let oldOverrides { defaults.set(oldOverrides, forKey: "shortcutOverrides") }
                else { defaults.removeObject(forKey: "shortcutOverrides") }
            }
            let keys = Shortcuts.shared
            keys.set(.resetPinnedTab, to: KeyCombo("b", [.control, .option, .command]))
            browser.select(tab)
            let home = base.appending(path: "field-notes.html")
            let target = base.appending(path: "middle.html")
            browser.library.controller(for: tab).load(target, source: .typed)
            for _ in 0..<50 where tab.url != target { await pause(0.1) }
            let ready = tab.url == target && tab.canReturnToPinnedPage
            window.makeKeyAndOrderFront(nil)
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option, .command],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: "b", charactersIgnoringModifiers: "b",
                                            isARepeat: false, keyCode: 11) {
                NSApp.postEvent(event, atStart: true)
            }
            for _ in 0..<50 where tab.url != home { await pause(0.1) }
            note("Custom reset shortcut restores pinned home: \(ready && tab.url == home && !tab.canReturnToPinnedPage)")
            let absentAtHome = !browser.availableCommands().contains { $0.id == ShortcutAction.resetPinnedTab.rawValue }
            browser.library.controller(for: tab).load(target, source: .typed)
            for _ in 0..<50 where tab.url != target { await pause(0.1) }
            let presentAway = browser.availableCommands().contains { $0.id == ShortcutAction.resetPinnedTab.rawValue }
            browser.run(command: ShortcutAction.resetPinnedTab.rawValue)
            for _ in 0..<50 where tab.url != home { await pause(0.1) }
            let absentAfterReset = !browser.availableCommands().contains { $0.id == ShortcutAction.resetPinnedTab.rawValue }
            note("Reset command appears away, restores home and disappears: \(absentAtHome && presentAway && tab.url == home && absentAfterReset)")
            if space.addPinnedLink(home, toFolder: folder.id), let sleeping = space.pinned.last {
                sleeping.url = target
                sleeping.interactionState = Data([1])
                browser.library.controller(for: tab).load(target, source: .typed)
                for _ in 0..<50 where tab.url != target { await pause(0.1) }
                let today = browser.newTab(url: target)
                keys.set(.resetSpacePins, to: KeyCombo("b", [.control, .option, .command]))
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option, .command],
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11) {
                    NSApp.postEvent(event, atStart: true)
                }
                for _ in 0..<50 where tab.url != home || sleeping.url != home { await pause(0.1) }
                note("Custom Space reset restores live and sleeping pins and preserves Today selection: \(tab.url == home && sleeping.url == home && sleeping.interactionState == nil && browser.library.existingController(for: sleeping) == nil && browser.currentTab === today && today.url == target)")
                keys.set(.resetPinnedTab, to: KeyCombo("b", [.control, .option, .command]))
                browser.select(tab)
            }
            browser.library.controller(for: tab).load(target, source: .typed)
            for _ in 0..<50 where tab.url != target { await pause(0.1) }
            browser.showCommandBar(.newTab)
            await pause(0.5)
            let barOpened = browser.commandBar != nil
            window.makeKeyAndOrderFront(nil)
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option, .command],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: "b", charactersIgnoringModifiers: "b",
                                            isARepeat: false, keyCode: 11) { NSApp.postEvent(event, atStart: true) }
            await pause(0.8)
            note("Reset shortcut with command bar open: barOpened=\(barOpened) barStillOpen=\(browser.commandBar != nil) restored=\(tab.url == home)")
            return
        }
        if ProcessInfo.processInfo.environment["ARK_REVEAL_TAB_CHECK_ONLY"] == "1" {
            let space = browser.currentSpace
            guard let parent = space.addPinFolder(named: "Reveal parent"),
                  let child = space.addPinFolder(named: "Reveal child", inside: parent.id) else {
                note("Reveal fixture could not create folders"); return
            }
            for index in 0..<30 {
                _ = space.addPinnedLink(base.appending(path: "atlas.html"), toFolder: child.id)
                space.pinned.last?.customTitle = "Reveal filler \(index)"
            }
            guard space.addPinnedLink(base.appending(path: "field-notes.html"), toFolder: child.id),
                  let tab = space.pinned.last else { note("Reveal fixture could not create its pin"); return }
            browser.select(tab)
            await pause(0.5)
            space.togglePinFolder(child.id)
            space.togglePinFolder(parent.id)
            space.pinsCollapsed = true
            let before = browser.revealCurrentTabRequest
            window.makeKeyAndOrderFront(nil)
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control,
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: " ", charactersIgnoringModifiers: " ",
                                            isARepeat: false, keyCode: 49) {
                NSApp.postEvent(event, atStart: true)
                await pause(1.0)
            }
            let foldersOpen = space.pinFolders.filter { $0.id == parent.id || $0.id == child.id }.allSatisfy { !$0.isCollapsed }
            let horizontal = Preferences.usesHorizontalTabBar
            let pinsVisible = horizontal ? browser.panel == "bookmarks" && space.pinsCollapsed : !space.pinsCollapsed
            note("Reveal Current Tab shortcut opens nested folders and pinned section: \(browser.revealCurrentTabRequest == before + 1 && pinsVisible && foldersOpen)")
            note("Reveal diagnostic: requests=\(before)->\(browser.revealCurrentTabRequest), pinnedCollapsed=\(space.pinsCollapsed), foldersOpen=\(foldersOpen), selected=\(browser.currentTab?.id == tab.id), shortcut=\(Shortcuts.shared.display(.revealCurrentTab) ?? "none")")
            let layout = UserDefaults.standard.string(forKey: "ark.sidebar.position") ?? "left"
            if horizontal {
                let pins = browser.horizontalTabDrag.pinPanel
                let visible = pins?.rowFrames[tab.id].map { pins?.listFrame.intersects($0) == true } ?? false
                note("Selected pin visible in Bookmarks only: \(visible && !browser.horizontalTabRows.contains { $0.contains(tab.id) })")
            } else if let dragging = browser.sidebarDragging, let frame = dragging.rowFrames[tab.id] {
                note("Revealed pin row in sidebar viewport: \(dragging.listFrame.intersects(frame)); row=\(frame), viewport=\(dragging.listFrame)")
            } else {
                note("Revealed pin row in sidebar viewport: unavailable")
            }
            saveVisible("reveal-current-tab", in: window)
            guard space.addPinnedLink(base.appending(path: "middle.html"), toFolder: child.id),
                  let partner = space.pinned.last else { note("Reveal split fixture could not create partner"); return }
            browser.select(tab)
            browser.splitWith(partner)
            browser.select(partner)
            await pause(0.5)
            let splitReady = browser.activeSplit?.tabs.contains(partner.id) == true
            space.togglePinFolder(child.id)
            space.togglePinFolder(parent.id)
            space.pinsCollapsed = true
            if browser.isSidebarDocked { browser.toggleSidebar() }
            await pause(0.4)
            let splitRequest = browser.revealCurrentTabRequest
            window.makeKeyAndOrderFront(nil)
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control,
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: " ", charactersIgnoringModifiers: " ",
                                            isARepeat: false, keyCode: 49) {
                NSApp.postEvent(event, atStart: true)
            }
            await pause(0.7)
            let splitFoldersOpen = space.pinFolders.filter { $0.id == parent.id || $0.id == child.id }.allSatisfy { !$0.isCollapsed }
            if horizontal {
                let pins = browser.horizontalTabDrag.pinPanel
                let splitRow = pins?.rowFrames[tab.id] ?? pins?.rowFrames[partner.id]
                let revealed = browser.revealCurrentTabRequest == splitRequest + 1 && splitReady && splitFoldersOpen
                    && browser.panel == "bookmarks" && space.pinsCollapsed && !browser.isSidebarDocked
                    && splitRow.map { pins?.listFrame.intersects($0) == true } == true
                    && !browser.horizontalTabRows.contains { $0.contains(partner.id) || $0.contains(tab.id) }
                note("Reveal shortcut targets the pinned split in Bookmarks with the \(layout) tab bar hidden: \(revealed)")
                saveVisible("reveal-split-hidden-sidebar", in: window)
                return
            }
            var rowVisible = false
            for _ in 0..<20 {
                let representative = browser.visibleSidebarPinnedTabs(in: space).first { row in
                    browser.sidebarSplitMembers(containing: partner, in: space.pinned, space: space).contains { $0.id == row.id }
                }
                rowVisible = representative.flatMap { browser.sidebarDragging?.rowFrames[$0.id] }.map {
                    browser.sidebarDragging?.listFrame.intersects($0) == true
                } ?? false
                if rowVisible { break }
                await pause(0.1)
            }
            note("Reveal hidden sidebar shortcut for selected split pane: \(browser.revealCurrentTabRequest == splitRequest + 1 && splitReady && splitFoldersOpen && browser.isSidebarPeeking && rowVisible); request=\(splitRequest)->\(browser.revealCurrentTabRequest), split=\(splitReady), folders=\(splitFoldersOpen), peeking=\(browser.isSidebarPeeking), visible=\(rowVisible)")
            saveVisible("reveal-split-hidden-sidebar", in: window)
            return
        }
        let first = base.appending(path: "atlas.html")
        let second = base.appending(path: "field-notes.html")
        await importPreviews(browser, window: window, base: base, first: first, second: second)
    }

    private func importPreviews(_ browser: Browser, window: NSWindow, base: URL, first: URL, second: URL) async {
        if ProcessInfo.processInfo.environment["ARK_IMPORT_SOURCES_CHECK_ONLY"] == "1" {
            let root = directory.appending(path: "browser-import-fixture", directoryHint: .isDirectory)
            let bookmarks = """
                {"roots":{"bookmark_bar":{"children":[{"type":"url","name":"Fixture","url":"https://example.com/fixture"}]}}}
                """
            do {
                for path in ["com.ardia.browser/Chromium/Default", "Yab/Chromium/Default"] {
                    let profile = root.appending(path: path, directoryHint: .isDirectory)
                    try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
                    try Data(bookmarks.utf8).write(to: profile.appending(path: "Bookmarks"))
                }
                let session = """
                    {"profiles":{"default":{"name":"Work","dataId":"default"},"parked":{"name":"Parked","dataId":"default"}},"profileOrder":["default","parked"],"windows":[{"id":"w","tabIds":["t","open"]}],"windowOrder":["w"],"tabs":[{"id":"t","profileId":"default","url":"https://example.com/pin","title":"Pin","pin":{"as":"row"}},{"id":"open","profileId":"default","url":"https://example.com/open","title":"Open"}],"groups":[{"id":"g","name":"Folder","pinned":true,"tabIds":["t"]},{"id":"inner","name":"Inner","parentId":"g","pinned":true,"tabIds":["t"]}],"parkedPins":{"parked":{"tabs":[{"id":"p","title":"Parked Pin","url":"https://example.com/parked","pin":{"as":"row"},"groupId":"pg"}],"groups":[{"id":"pg","name":"Parked Folder"}]}}}
                    """
                try Data(session.utf8).write(to: root.appending(path: "com.ardia.browser/session.json"))
                let sources = BrowserImport.detect(supportRoot: root)
                var imported = true
                for id in ["ardia", "yab"] {
                    guard let source = sources.first(where: { $0.id == id }) else { imported = false; continue }
                    var options = ImportOptions()
                    options.history = false
                    let data = try await BrowserImport.read(source, options: options)
                    imported = imported && data.bookmarks.contains { $0.url.absoluteString == "https://example.com/fixture" }
                    if id == "ardia" {
                        let work = data.spaces.first { $0.name == "Work" }
                        let parked = data.spaces.first { $0.name == "Parked" }
                        note("Ardia Spaces import nested and parked pins and open tab: \(data.spaces.count == 2 && work?.pinned.first?.folderID == "inner" && work?.folders.map(\.name) == ["Folder", "Inner"] && work?.open.first?.url.absoluteString == "https://example.com/open" && parked?.pinned.first?.url.absoluteString == "https://example.com/parked")")
                    }
                }
                note("Ardia and Yab Chromium bookmarks detected and read: \(imported)")
                let malformed = """
                    {"profiles":{"default":{"name":"Work","dataId":"default"}},"profileOrder":["default","default"],"windows":[{"id":"w","tabIds":["t","bad"]}],"windowOrder":["w","w"],"tabs":[{"id":"t","profileId":"default","pinnedUrl":"javascript:bad","url":"https://example.com/safe","pin":{}},{"id":"bad","profileId":"default","url":"https://user:pass@example.com/","pin":{}}]}
                    """
                let safe = BrowserImport.ardiaSpaces(Data(malformed.utf8), profile: "Default")
                note("Ardia malformed entries are bounded and safe URL fallback works: \(safe.count == 1 && safe.first?.pinned.count == 1 && safe.first?.pinned.first?.url.absoluteString == "https://example.com/safe")")
                let yab = root.appending(path: "Yab", directoryHint: .isDirectory)
                let yabSpaces = """
                    [{"id":"00000000-0000-0000-0000-000000000001","name":"Yab Work"}]
                    """
                let yabSession = """
                    {"tabs":[{"name":"Pinned","home":"https://example.com/yab-pin","kept":true,"folder":"f","folderName":"Folder"},{"title":"Open","url":"https://example.com/yab-open"}]}
                    """
                try Data(yabSpaces.utf8).write(to: yab.appending(path: "spaces.json"))
                try Data(yabSession.utf8).write(to: yab.appending(path: "session.json"))
                let yabResult = BrowserImport.yabSpaces(in: yab, profile: "Default", sharedOverride: false)
                note("Yab Space imports folder, pin and open tab: \(yabResult.count == 1 && yabResult.first?.pinned.first?.folderID == "f" && yabResult.first?.folders.first?.name == "Folder" && yabResult.first?.open.first?.url.absoluteString == "https://example.com/yab-open")")
                let namedID = "11111111-1111-1111-1111-111111111111"
                let physicalID = "22222222-2222-2222-2222-222222222222"
                let multi = """
                    [{"id":"00000000-0000-0000-0000-000000000001","name":"Shared"},{"id":"\(namedID)","name":"Named","ownSignIns":true}]
                    """
                let sharedSession = """
                    {"tabs":[{"pin":"tile","name":"Shared Tile","home":"https://example.com/shared"}]}
                    """
                let ownSession = """
                    {"tabs":[{"pin":"tile","name":"Own Tile","home":"https://example.com/own"}]}
                    """
                try Data(multi.utf8).write(to: yab.appending(path: "spaces.json"))
                try Data(sharedSession.utf8).write(to: yab.appending(path: "session-00000000-0000-0000-0000-000000000A11.json"))
                try Data(ownSession.utf8).write(to: yab.appending(path: "session-\(namedID).json"))
                let receipts = yab.appending(path: "ChromiumProfiles", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: receipts, withIntermediateDirectories: true)
                try Data("{\"physical\":\"\(physicalID)\"}".utf8).write(to: receipts.appending(path: "\(namedID)-named.json"))
                let shared = BrowserImport.yabSpaces(in: yab, profile: "Default", sharedOverride: true)
                let named = BrowserImport.yabSpaces(in: yab, profile: "space-\(physicalID)", sharedOverride: true)
                note("Yab shared tiles and named profiles stay separate: \(shared.count == 1 && shared.first?.favorites.map(\.url.absoluteString) == ["https://example.com/shared"] && named.count == 1 && named.first?.favorites.map(\.url.absoluteString) == ["https://example.com/own"])")
                let badSpaces = """
                    [{"id":"../../outside","name":"Bad"},{"id":"00000000-0000-0000-0000-000000000001","name":"Safe"},{"id":"00000000-0000-0000-0000-000000000001","name":"Duplicate"}]
                    """
                let badSession = """
                    {"tabs":[{"kept":true,"home":"javascript:bad","url":"https://example.com/fallback"},{"kept":true,"url":"https://user:pass@example.com/"}]}
                    """
                try Data(badSpaces.utf8).write(to: yab.appending(path: "spaces.json"))
                try Data(badSession.utf8).write(to: yab.appending(path: "session.json"))
                let safeYab = BrowserImport.yabSpaces(in: yab, profile: "Default", sharedOverride: false)
                note("Yab rejects malformed IDs and unsafe URLs, and deduplicates Spaces: \(safeYab.count == 1 && safeYab.first?.pinned.map(\.url.absoluteString) == ["https://example.com/fallback"])")
            } catch { note("Ardia and Yab import fixture failed: \(error)") }
            return
        }
        if ProcessInfo.processInfo.environment["ARK_CONTROL_TAB_CHECK_ONLY"] == "1" {
            await checkTabSwitcher(browser, in: window, base: base)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_PRIVATE_SHAPE_CHECK_ONLY"] == "1" {
            let url = base.appending(path: "boost-shape.html")
            let tab = browser.newTab(url: url, isPrivate: true)
            await pause(3)
            guard let view = browser.currentController?.page.view as? WKWebView,
                  let picker = browser.selectSiteElementToShape(),
                  let down = captureMouseEvent(.leftMouseDown, at: NSPoint(x: 30, y: 30), in: picker, window: window),
                  let up = captureMouseEvent(.leftMouseUp, at: NSPoint(x: 70, y: 50), in: picker, window: window) else {
                note("private shape picker unavailable"); return
            }
            picker.mouseDown(with: down); picker.mouseUp(with: up)
            await pause(2)
            let host = SiteStyles.host(of: url) ?? ""
            let privateShape = browser.library.privateSiteShapes[tab.id]?.hiddenElements(for: host).first?.shape
            let regularEmpty = browser.library.siteStyles.hiddenElements(for: host).isEmpty
            let applied = (try? await view.evaluateJavaScript("getComputedStyle(document.querySelector('#box')).translate")) as? String
            note("private shape applied without changing regular store: \(privateShape?.dx == 40 && regularEmpty && applied == "40px 20px")")
            view.reload()
            await pause(3)
            let reloaded = (try? await view.evaluateJavaScript("getComputedStyle(document.querySelector('#box')).translate")) as? String
            note("private shape reapplied after reload: \(reloaded == "40px 20px")")
            if let undo = browser.toastActions.first(where: { $0.title == "Undo" }) {
                browser.runToastAction(undo)
                await pause(1)
                let undone = (try? await view.evaluateJavaScript("getComputedStyle(document.querySelector('#box')).translate")) as? String
                note("private shape Undo removes change: \(undone == "none")")
            } else { note("private shape Undo unavailable") }
            let secondPrivate = browser.newTab(url: url, isPrivate: true)
            await pause(2)
            if let secondView = browser.currentController?.page.view as? WKWebView,
               let secondPicker = browser.selectSiteElementToShape(),
               let secondDown = captureMouseEvent(.leftMouseDown, at: NSPoint(x: 30, y: 30), in: secondPicker, window: window),
               let secondUp = captureMouseEvent(.leftMouseUp, at: NSPoint(x: 50, y: 40), in: secondPicker, window: window) {
                secondPicker.mouseDown(with: secondDown); secondPicker.mouseUp(with: secondUp)
                await pause(2)
                let secondValue = (try? await secondView.evaluateJavaScript("getComputedStyle(document.querySelector('#box')).translate")) as? String
                let firstValue = (try? await view.evaluateJavaScript("getComputedStyle(document.querySelector('#box')).translate")) as? String
                note("private tabs keep separate shape changes: \(secondValue == "20px 10px" && firstValue == "none")")
            } else { note("second private shape picker unavailable") }
            browser.close(tab)
            note("private shape store removed on tab close: \(browser.library.privateSiteShapes[tab.id] == nil && browser.library.privateSiteShapes[secondPrivate.id] != nil)")
            browser.library.closePrivateSpace()
            note("closing Private Space clears all temporary shape stores: \(browser.library.privateSiteShapes.isEmpty && browser.library.privateSpace == nil)")
            return
        }
        if ProcessInfo.processInfo.environment["ARK_BOOST_SHAPE_CHECK_ONLY"] == "1" {
            let tab = browser.newTab(url: base.appending(path: "boost-shape.html"))
            await pause(2)
            guard let view = browser.currentController?.page.view as? WKWebView else { note("shape fixture missing web view"); return }
            await pause(1)
            let probe = await PageCaptureImage.selection(at: NSPoint(x: 30, y: 30), in: view)
            note("shape selection probe: \(probe?.selector ?? "nil") fingerprint: \(probe?.fingerprint != nil), host: \(browser.editableSiteStyleHost ?? "nil")")
            guard let picker = browser.selectSiteElementToShape(),
                  let down = captureMouseEvent(.leftMouseDown, at: NSPoint(x: 30, y: 30), in: picker, window: window),
                  let up = captureMouseEvent(.leftMouseUp, at: NSPoint(x: 70, y: 50), in: picker, window: window) else {
                note("shape picker unavailable"); return
            }
            picker.mouseDown(with: down)
            picker.mouseUp(with: up)
            await pause(2)
            let transform = (try? await view.evaluateJavaScript("getComputedStyle(document.querySelector('#box')).translate")) as? String
            let host = SiteStyles.host(of: tab.url) ?? ""
            let record = browser.library.siteStyles.hiddenElements(for: host).first
            note("Boost drag stored and applied translation: \(record?.shape?.dx == 40 && record?.shape?.dy == 20 && transform == "40px 20px") (translate: \(transform ?? "nil"))")
            if let record {
                let storeFile = directory.appending(path: "shape-store/site-styles.json")
                let store = SiteStyles(fileURL: storeFile)
                do {
                    try store.shape(record, for: host)
                    let reloaded = SiteStyles(fileURL: storeFile)
                    note("Boost shape persists across store reload: \(reloaded.hiddenElements(for: host).first?.shape == record.shape)")
                    try store.set("body { color: red; }", for: host)
                    var invalid = record
                    invalid.shape = .init(width: -5)
                    let badFile = SharedSiteStyle(host: host, css: "body { color: blue; }", font: .original, accent: nil, hiddenElements: [invalid])
                    let rejected = try store.importData(JSONEncoder().encode(badFile)) == nil
                    note("invalid imported shape leaves existing style unchanged: \(rejected && store[host] == "body { color: red; }" && store.hiddenElements(for: host).first?.shape == record.shape)")
                } catch { note("Boost shape persistence failed: \(error)") }
                try? browser.restoreSiteElement(record.selector, for: host)
                await pause(1)
                let restored = (try? await view.evaluateJavaScript("getComputedStyle(document.querySelector('#box')).translate")) as? String
                note("Boost restore removes translation: \(restored == "none")")
            }
            if let resizePicker = browser.selectSiteElementToShape() {
                let a = resizePicker.convert(NSPoint(x: 30, y: 30), to: nil)
                let b = resizePicker.convert(NSPoint(x: 50, y: 45), to: nil)
                if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: a, modifierFlags: [.option], timestamp: 0,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1),
                   let up = NSEvent.mouseEvent(with: .leftMouseUp, location: b, modifierFlags: [.option], timestamp: 0,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0) {
                    resizePicker.mouseDown(with: down)
                    resizePicker.mouseUp(with: up)
                    await pause(2)
                    let size = (try? await view.evaluateJavaScript("(() => { const r=document.querySelector('#box').getBoundingClientRect(); return [r.width,r.height] })()")) as? [Double]
                    note("Boost Option-drag resizes page element: \(size == [120, 75]) (size: \(size ?? []))")
                    view.reload()
                    await pause(3)
                    let afterReload = (try? await view.evaluateJavaScript("(() => { const r=document.querySelector('#box').getBoundingClientRect(); return [r.width,r.height] })()")) as? [Double]
                    note("Boost shape reapplied after page reload: \(afterReload == [120, 75]) (size: \(afterReload ?? []))")
                    if let movePicker = browser.selectSiteElementToShape(),
                       let moveDown = captureMouseEvent(.leftMouseDown, at: NSPoint(x: 30, y: 30), in: movePicker, window: window),
                       let moveUp = captureMouseEvent(.leftMouseUp, at: NSPoint(x: 40, y: 35), in: movePicker, window: window) {
                        movePicker.mouseDown(with: moveDown); movePicker.mouseUp(with: moveUp)
                        await pause(1)
                        let shape = browser.library.siteStyles.hiddenElements(for: host).first?.shape
                        note("Boost move preserves prior resize: \(shape?.width == 120 && shape?.height == 75 && shape?.dx == 10 && shape?.dy == 5)")
                        if let undo = browser.toastActions.first(where: { $0.title == "Undo" }) {
                            browser.runToastAction(undo)
                            await pause(1)
                            let undone = browser.library.siteStyles.hiddenElements(for: host).first?.shape
                            let translation = (try? await view.evaluateJavaScript("getComputedStyle(document.querySelector('#box')).translate")) as? String
                            note("Boost Undo restores previous resized shape: \(undone?.width == 120 && undone?.height == 75 && undone?.dx == nil && translation == "none")")
                        } else { note("Boost Undo action unavailable") }
                    } else { note("Boost repeat move picker unavailable") }
                    view.pageZoom = 2
                    await pause(0.5)
                    if let zoomPicker = browser.selectSiteElementToShape(),
                       let zoomDown = captureMouseEvent(.leftMouseDown, at: NSPoint(x: 30, y: 30), in: zoomPicker, window: window),
                       let zoomUp = captureMouseEvent(.leftMouseUp, at: NSPoint(x: 50, y: 40), in: zoomPicker, window: window) {
                        zoomPicker.mouseDown(with: zoomDown); zoomPicker.mouseUp(with: zoomUp)
                        await pause(1)
                        let shape = browser.library.siteStyles.hiddenElements(for: host).first?.shape
                        note("Boost drag converts zoomed points to CSS pixels: \(shape?.dx == 10 && shape?.dy == 5)")
                    } else { note("Boost zoom picker unavailable") }
                    if let zoomResize = browser.selectSiteElementToShape() {
                        let a = zoomResize.convert(NSPoint(x: 50, y: 40), to: nil)
                        let b = zoomResize.convert(NSPoint(x: 70, y: 50), to: nil)
                        if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: a, modifierFlags: [.option], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1),
                           let up = NSEvent.mouseEvent(with: .leftMouseUp, location: b, modifierFlags: [.option], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0) {
                            zoomResize.mouseDown(with: down); zoomResize.mouseUp(with: up)
                            await pause(1)
                            let shape = browser.library.siteStyles.hiddenElements(for: host).first?.shape
                            note("Boost resize converts zoomed dimensions correctly: \(shape?.width == 130 && shape?.height == 80 && shape?.dx == 10 && shape?.dy == 5) (shape: \(String(describing: shape)))")
                        } else { zoomResize.cancelOperation(nil); note("Boost zoom resize events unavailable") }
                    } else { note("Boost zoom resize picker unavailable") }
                    view.pageZoom = 1
                    view.reload()
                    await pause(3)
                    let zoomReload = (try? await view.evaluateJavaScript("(() => { const r=document.querySelector('#box').getBoundingClientRect(); return [r.width,r.height,r.x,r.y] })()")) as? [Double]
                    note("Boost zoomed resize and move survive reload: \(zoomReload == [130, 80, 10, 5]) (bounds: \(zoomReload ?? []))")
                    saveVisible("boost-shaped-element", in: window)
                    for (start, end, expectedWidth, expectedHeight, label) in [
                        (NSPoint(x: 137, y: 30), NSPoint(x: 157, y: 45), 150.0, 80.0, "right"),
                        (NSPoint(x: 40, y: 82), NSPoint(x: 60, y: 92), 150.0, 90.0, "bottom")
                    ] {
                        guard let edgePicker = browser.selectSiteElementToShape(),
                              let down = NSEvent.mouseEvent(with: .leftMouseDown, location: edgePicker.convert(start, to: nil), modifierFlags: [.option], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1),
                              let up = NSEvent.mouseEvent(with: .leftMouseUp, location: edgePicker.convert(end, to: nil), modifierFlags: [.option], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0) else { note("Boost \(label) edge picker unavailable"); continue }
                        edgePicker.mouseDown(with: down); edgePicker.mouseUp(with: up)
                        await pause(1)
                        let shape = browser.library.siteStyles.hiddenElements(for: host).first?.shape
                        note("Boost \(label) edge changes only its axis: \(shape?.width == expectedWidth && shape?.height == expectedHeight)")
                    }
                    if let otherURL = URL(string: "http://localhost:47931/boost-shape.html") {
                        browser.newTab(url: otherURL)
                        await pause(2)
                        let other = browser.currentController?.page.view as? WKWebView
                        let otherSize = (try? await other?.evaluateJavaScript("(() => { const r=document.querySelector('#box').getBoundingClientRect(); return [r.width,r.height] })()")) as? [Double]
                        note("Boost shape does not cross hosts: \(otherSize == [100, 60]) (size: \(otherSize ?? []))")
                    }
                } else { resizePicker.cancelOperation(nil); note("resize events unavailable") }
            } else { note("resize picker unavailable") }
            return
        }
        await lastTabPreviews(browser, window: window, base: base, first: first, second: second)
    }

    private func lastTabPreviews(_ browser: Browser, window: NSWindow, base: URL, first: URL, second: URL) async {
        if ProcessInfo.processInfo.environment["ARK_LAST_TAB_CHECK_ONLY"] == "1" {
            let defaults = UserDefaults.standard
            let oldNew = defaults.object(forKey: Preferences.newTabAfterLastKey)
            let oldBack = defaults.object(forKey: Preferences.closeTabGoesBackKey)
            defer {
                defaults.set(oldNew, forKey: Preferences.newTabAfterLastKey)
                defaults.set(oldBack, forKey: Preferences.closeTabGoesBackKey)
            }
            defaults.set(false, forKey: Preferences.closeTabGoesBackKey)
            defaults.set(false, forKey: Preferences.newTabAfterLastKey)
            let original = browser.newTab(url: first)
            browser.library.togglePinned(original)
            let ordinary = browser.newTab(url: second)
            await pause(1)
            browser.close(ordinary)
            await pause(0.5)
            note("closing last ordinary tab selects the existing pin: \(browser.currentTab === original)")
            defaults.set(true, forKey: Preferences.newTabAfterLastKey)
            let another = browser.newTab(url: second)
            browser.close(another)
            note("closing last ordinary tab shows empty Space: \(browser.currentTab == nil && browser.today(in: browser.currentSpace).isEmpty)")
            browser.select(original)
            _ = browser.library.controller(for: original)
            let openedBlank = browser.newTab(url: nil)
            browser.close(openedBlank)
            note("closing blank tab returns to previously viewed live pin: \(browser.currentTab === original)")
            defaults.set(false, forKey: Preferences.newTabAfterLastKey)
            defaults.set(true, forKey: Preferences.newTabAfterLastKey)
            browser.select(original)
            let splitTab = browser.newTab(url: second)
            await pause(2)
            browser.splitWith(original)
            let copiedPin = browser.currentSpace.today.first { $0 !== splitTab && browser.activeSplit?.contains($0.id) == true }
            browser.close(splitTab)
            let stayedInToday = copiedPin != nil && browser.currentTab === copiedPin && copiedPin?.url == original.url
            note("Closing a mixed split pane keeps its Today partner and the original pin: \(stayedInToday && original.isPinned)")
            if let copiedPin { browser.close(copiedPin) }
            browser.library.openWindow()
            await pause(2)
            if let other = browser.library.windows.first(where: { $0 !== browser }) {
                let otherTab = other.newTab(url: second)
                browser.select(original)
                let ownTab = browser.newTab(url: first)
                browser.close(ownTab)
                note("empty Space keeps another window's tab: \(browser.currentTab == nil && other.currentTab === otherTab && browser.library.space(containing: otherTab) != nil)")
                other.nsWindow?.performClose(nil)
            } else { note("last-tab second window unavailable") }
            defaults.set(false, forKey: Preferences.newTabAfterLastKey)
            if let tab = browser.currentTab, !tab.isPinned { browser.close(tab) }
            browser.select(original)
            defaults.set(true, forKey: Preferences.newTabAfterLastKey)
            defaults.set(true, forKey: Preferences.closeTabGoesBackKey)
            let backTab = browser.newTab(url: second)
            browser.close(backTab)
            note("go-back preference takes precedence over blank tab: \(browser.currentTab === original)")
            defaults.set(false, forKey: Preferences.closeTabGoesBackKey)
            let privateTab = browser.newTab(url: first, isPrivate: true)
            browser.close(privateTab)
            note("closing last private tab does not create a replacement: \(browser.library.privateSpace == nil)")
            return
        }
        if ProcessInfo.processInfo.environment["ARK_CAPTURE_FILE_CHECK_ONLY"] == "1" {
            let data = Data([0x89, 0x50, 0x4e, 0x47])
            let regular = directory.appending(path: "regular-capture.png")
            let privateFile = directory.appending(path: "private-capture.png")
            let before = browser.library.downloads.count
            do {
                try browser.writePageCapture(data, to: regular, isPrivate: false)
                let entry = browser.library.downloads.first
                let listed = browser.library.downloads.count == before + 1 && entry?.fileURL == regular && entry?.status == .finished
                try browser.writePageCapture(data, to: privateFile, isPrivate: true)
                let privateUnlisted = browser.library.downloads.count == before + 1
                let regularData = try Data(contentsOf: regular)
                let privateData = try Data(contentsOf: privateFile)
                let written = regularData == data && privateData == data
                note("saved capture file is listed and private file excluded: \(listed && privateUnlisted && written)")
            } catch { note("capture file audit failed: \(error)") }
            return
        }
        if ProcessInfo.processInfo.environment["ARK_RELOAD_CACHE_CHECK_ONLY"] == "1" {
            browser.newTab(url: first)
            await pause(2)
            let initiallyOff = !browser.reloadWithoutCacheForCurrentSite
            browser.toggleReloadWithoutCacheForCurrentSite()
            let enabled = browser.reloadWithoutCacheForCurrentSite
            browser.reload()
            await pause(2)
            let stillEnabled = browser.reloadWithoutCacheForCurrentSite
            browser.toggleReloadWithoutCacheForCurrentSite()
            note("site reload cache preference toggles and reloads: \(initiallyOff && enabled && stillEnabled && !browser.reloadWithoutCacheForCurrentSite)")
            browser.toggleReloadWithoutCacheForCurrentSite()
            let privateTab = browser.newTab(url: first, isPrivate: true)
            await pause(2)
            let isolated = !browser.reloadWithoutCacheForCurrentSite
            browser.toggleReloadWithoutCacheForCurrentSite()
            let privateEnabled = browser.reloadWithoutCacheForCurrentSite
            let key = "\(privateTab.id.uuidString):127.0.0.1"
            browser.close(privateTab)
            await pause(0.5)
            let cleaned = !browser.library.privateReloadWithoutCacheSites.contains(key)
            note("private reload preference isolated and removed on close: \(isolated && privateEnabled && cleaned && browser.library.reloadWithoutCacheHosts.contains("127.0.0.1"))")
            let privateOne = browser.newTab(url: first, isPrivate: true)
            await pause(1)
            browser.toggleReloadWithoutCacheForCurrentSite()
            let privateTwo = browser.newTab(url: first, isPrivate: true)
            await pause(1)
            browser.toggleReloadWithoutCacheForCurrentSite()
            let keysBefore = browser.library.privateReloadWithoutCacheSites.count == 2 && privateOne.id != privateTwo.id
            browser.library.closePrivateSpace()
            note("closing private space clears all private reload preferences: \(keysBefore && browser.library.privateReloadWithoutCacheSites.isEmpty && browser.library.reloadWithoutCacheHosts.contains("127.0.0.1"))")
            return
        }
        if ProcessInfo.processInfo.environment["ARK_WEBREQUEST_CHECK_ONLY"] == "1" {
            guard let engine = browser.library.engine as? WebKitEngine else { note("webRequest fixture: no WebKit engine"); return }
            let fixture = directory.appending(path: "request-extension", directoryHint: .isDirectory)
            do {
                try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
                let manifest = """
                    {"manifest_version":3,"name":"Ark Request Audit","description":"Local request audit","version":"1.0","permissions":["webRequest"],"host_permissions":["http://127.0.0.1/*"],"action":{"default_popup":"popup.html"}}
                    """
                try Data(manifest.utf8).write(to: fixture.appending(path: "manifest.json"))
                try Data("<html><body>Request audit</body></html>".utf8).write(to: fixture.appending(path: "popup.html"))
                let errors = await engine.loadInstalledExtensions(folders: [ExtensionFolder(id: "ark-request-audit", url: fixture)], includeApps: false)
                guard errors.isEmpty, let popup = engine.debugExtensionPopups().first(where: { $0.name == "Ark Request Audit" })?.popup,
                      let extensionPage = browser.library.openExtensionTab(url: popup, windowID: browser.id, active: false) else {
                    note("webRequest fixture failed to load: \(errors)"); return
                }
                await pause(1)
                let setup = """
                    globalThis.arkRequestLines = [];
                    globalThis.arkRequestListener = d => arkRequestLines.push(d.statusLine || '');
                    chrome.webRequest.onCompleted.addListener(arkRequestListener, {urls:['http://127.0.0.1/*']});
                    return chrome.webRequest.onCompleted.hasListener(arkRequestListener);
                    """
                let registered = (try await extensionPage.evaluate(setup, inWorld: "page") as? Bool) == true
                let tab = browser.newTab(url: first)
                await pause(2)
                let lines = try await extensionPage.evaluate("return JSON.stringify(globalThis.arkRequestLines)", inWorld: "page") as? String
                let removed = (try await extensionPage.evaluate("chrome.webRequest.onCompleted.removeListener(arkRequestListener); return !chrome.webRequest.onCompleted.hasListener(arkRequestListener);", inWorld: "page") as? Bool) == true
                note("webRequest real extension listener: registered \(registered), removed \(removed), status lines \(lines ?? "nil")")
                browser.close(tab)
                browser.library.closeExtensionTab(extensionPage)
                engine.unloadExtensions()
            } catch { note("webRequest fixture error: \(error)") }
            return
        }
        if ProcessInfo.processInfo.environment["ARK_GITHUB_FILTER_CHECK_ONLY"] == "1" {
            let space = browser.currentSpace
            let folderID = UUID()
            let json = """
                [{"id":"\(folderID.uuidString)","name":"Pull Requests","isCollapsed":false,
                  "feed":{"source":"https://github.com/_ark/live-pull-requests","title":"Pull Requests","articles":[
                    {"title":"Work review","url":"https://github.com/acme/project/pull/1"},
                    {"title":"Personal review","url":"https://github.com/personal/project/pull/2"}]}}]
                """
            do {
                space.restorePinFolders(try JSONDecoder().decode([PinFolder].self, from: Data(json.utf8)))
                await pause(1)
                saveVisible("github-filter-all", in: window)
                space.setGitHubOwner("acme", shown: false, in: folderID)
                await pause(1)
                saveVisible("github-filter-hidden", in: window)
                let folder = space.pinFolders.first { $0.id == folderID }
                note("GitHub filter keeps cached items and hides selected owner: \(folder?.feed?.articles.count == 2 && folder?.visibleArticles.map(\.title) == ["Personal review"]) (owners: \(folder?.githubOwners.joined(separator: ",") ?? "nil"))")
                space.setGitHubOwner("acme", shown: true, in: folderID)
                note("GitHub owner restores without refresh: \(space.pinFolders.first { $0.id == folderID }?.visibleArticles.count == 2)")
            } catch { note("GitHub filter fixture failed: \(error)") }
            return
        }
        if ProcessInfo.processInfo.environment["ARK_EXTENSION_PIN_CHECK_ONLY"] == "1" {
            let original = browser.currentTab
            guard let page = browser.library.openExtensionTab(url: first, windowID: browser.id, active: false, pinned: true) else {
                note("extension pin creation failed"); return
            }
            let created = browser.library.isExtensionTabPinned(page)
                && browser.currentSpace.pinned.contains { browser.library.existingController(for: $0)?.page === page }
                && browser.currentTab === original
            let unpinned = browser.library.setExtensionTabPinned(page, pinned: false) && !browser.library.isExtensionTabPinned(page)
            let repinned = browser.library.setExtensionTabPinned(page, pinned: true) && browser.library.isExtensionTabPinned(page)
            browser.library.closeExtensionTab(page)
            note("extension-created background pin and pin updates: \(created && unpinned && repinned) (created: \(created), unpinned: \(unpinned), repinned: \(repinned))")
            guard let engine = browser.library.engine as? WebKitEngine else { return }
            let fixture = directory.appending(path: "pin-extension", directoryHint: .isDirectory)
            do {
                try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
                let manifest = """
                    {"manifest_version":3,"name":"Ark Pin Audit","description":"Local pin API audit","version":"1.0","permissions":["tabs"],"action":{"default_popup":"popup.html"}}
                    """
                try Data(manifest.utf8).write(to: fixture.appending(path: "manifest.json"))
                try Data("<html><body>Pin audit</body></html>".utf8).write(to: fixture.appending(path: "popup.html"))
                let errors = await engine.loadInstalledExtensions(folders: [ExtensionFolder(id: "ark-pin-audit", url: fixture)], includeApps: false)
                guard errors.isEmpty, let popup = engine.debugExtensionPopups().first(where: { $0.name == "Ark Pin Audit" })?.popup,
                      let extensionPage = browser.library.openExtensionTab(url: popup, windowID: browser.id, active: false) else {
                    note("extension pin API fixture failed to load: \(errors)"); return
                }
                await pause(1)
                let script = """
                    const tab = await chrome.tabs.create({url: \(String(reflecting: first.absoluteString)), active: false, pinned: true});
                    const created = tab.pinned === true;
                    const off = await chrome.tabs.update(tab.id, {pinned: false});
                    const on = await chrome.tabs.update(tab.id, {pinned: true});
                    await chrome.tabs.remove(tab.id);
                    return JSON.stringify({created, unpinned: off.pinned === false, repinned: on.pinned === true});
                    """
                let result = try await extensionPage.evaluate(script, inWorld: "page") as? String
                note("extension pin API result: \(result ?? "nil")")
                let blankID = try await extensionPage.evaluate("const tab = await chrome.tabs.create({active: true}); globalThis.arkBlankID = tab.id; return tab.id;", inWorld: "page") as? NSNumber
                let blankTab = browser.currentTab
                let beforeCount = browser.currentSpace.allTabs.count
                let openedEditor = blankID != nil && blankTab?.url == nil && browser.commandBar == .editCurrent
                browser.perform(.open(first), mode: .editCurrent)
                await pause(1)
                let reused = browser.currentTab === blankTab && browser.currentSpace.allTabs.count == beforeCount && browser.currentTab?.url == first
                note("extension blank tab opens editor and reuses tab: \(openedEditor && reused) (editor: \(openedEditor), reused: \(reused))")
                _ = try await extensionPage.evaluate("await chrome.tabs.remove(globalThis.arkBlankID); return true;", inWorld: "page")
                let selectedBeforeBackground = browser.currentTab
                let backgroundID = try await extensionPage.evaluate("const tab = await chrome.tabs.create({active: false}); globalThis.arkBackgroundID = tab.id; return tab.id;", inWorld: "page") as? NSNumber
                let backgroundOK = backgroundID != nil && browser.currentTab === selectedBeforeBackground && browser.commandBar == nil
                _ = try await extensionPage.evaluate("await chrome.tabs.remove(globalThis.arkBackgroundID); return true;", inWorld: "page")
                let pinnedID = try await extensionPage.evaluate("const tab = await chrome.tabs.create({active: true, pinned: true}); globalThis.arkPinnedID = tab.id; return tab.id;", inWorld: "page") as? NSNumber
                let pinnedOK = pinnedID != nil && browser.currentTab?.isPinned == true && browser.commandBar == nil
                _ = try await extensionPage.evaluate("await chrome.tabs.remove(globalThis.arkPinnedID); return true;", inWorld: "page")
                note("extension background and pinned blank tabs skip editor: \(backgroundOK && pinnedOK) (background: \(backgroundOK), pinned: \(pinnedOK))")
                if let manualPage = browser.library.openExtensionTab(url: first, windowID: browser.id, active: false) {
                    await pause(1)
                    let watch = """
                        globalThis.arkPinEvents = [];
                        chrome.tabs.onUpdated.addListener((id, change) => { if ('pinned' in change) arkPinEvents.push(change.pinned); });
                        return true;
                        """
                    let watching = try await extensionPage.evaluate(watch, inWorld: "page") as? Bool ?? false
                    let changed = browser.library.setExtensionTabPinned(manualPage, pinned: true)
                    await pause(1)
                    let events = try await extensionPage.evaluate("return JSON.stringify(globalThis.arkPinEvents)", inWorld: "page") as? String
                    note("manual pin notification to extension: \(watching && changed && events == "[true]") (events: \(events ?? "nil"))")
                    browser.library.closeExtensionTab(manualPage)
                }
                browser.library.openWindow(.privateTab(nil))
                for _ in 0..<50 where !browser.library.windows.contains(where: { $0.isPrivateWindow }) { await pause(0.1) }
                guard let privateWindow = browser.library.windows.first(where: { $0.isPrivateWindow }) else {
                    note("Private window did not open"); return
                }
                defer { privateWindow.nsWindow?.performClose(nil) }
                let privateSpace = privateWindow.currentSpace
                let visibleWithoutAccess = try await extensionPage.evaluate(
                    "return (await chrome.windows.getAll()).some(w => w.incognito);", inWorld: "page") as? Bool
                note("extension without private access excludes private windows: \(visibleWithoutAccess == false)")
                engine.setExtension(id: "ark-pin-audit", allowedInPrivate: true)
                let privateScript = """
                    const target = (await chrome.windows.getAll()).find(w => w.incognito);
                    if (!target) throw Error('Private window not visible');
                    let createError = '', updateError = '';
                    try { await chrome.tabs.create({windowId: target.id, url: \(String(reflecting: first.absoluteString)), active: false, pinned: true}); }
                    catch (error) { createError = String(error); }
                    const tab = await chrome.tabs.create({windowId: target.id, url: \(String(reflecting: first.absoluteString)), active: false, pinned: false});
                    try { await chrome.tabs.update(tab.id, {pinned: true}); }
                    catch (error) { updateError = String(error); }
                    await chrome.tabs.remove(tab.id);
                    return JSON.stringify({createError, updateError});
                    """
                let privateResult = try await extensionPage.evaluate(privateScript, inWorld: "page") as? String
                note("private-enabled extension pin API: \(privateResult ?? "nil"); private pins: \(privateSpace.pinned.count)")

                let count = privateSpace.allTabs.count
                let rejected = browser.library.openExtensionTab(url: first, windowID: privateWindow.id, active: false, pinned: true) == nil
                    && privateSpace.allTabs.count == count
                if let privatePage = browser.library.openExtensionTab(url: first, windowID: privateWindow.id, active: false) {
                    let unpinOK = browser.library.setExtensionTabPinned(privatePage, pinned: false)
                    let pinRejected = !browser.library.setExtensionTabPinned(privatePage, pinned: true)
                        && !browser.library.isExtensionTabPinned(privatePage)
                    note("private extension pin requests rejected without creating a pin: \(rejected && unpinOK && pinRejected)")
                    browser.library.closeExtensionTab(privatePage)
                } else { note("private extension pin fixture could not open an unpinned tab") }
                engine.setExtension(id: "ark-pin-audit", allowedInPrivate: false)
                browser.library.closeExtensionTab(extensionPage)
                engine.unloadExtensions()
            } catch { note("extension pin API fixture error: \(error)") }
            return
        }
        await captureProfilePreviews(browser, window: window, base: base, first: first, second: second)
    }

    private func captureProfilePreviews(_ browser: Browser, window: NSWindow, base: URL, first: URL, second: URL) async {
        if ProcessInfo.processInfo.environment["ARK_CAPTURE_PROFILE_CHECK_ONLY"] == "1" {
            let tab = browser.newTab(url: first)
            await pause(2)
            guard let profile = WebsiteProfile(name: "Capture Audit") else { return }
            browser.library.settings.websiteProfiles.append(profile)
            let clipboard = NSPasteboard.withUniqueName()
            defer { clipboard.releaseGlobally() }
            clipboard.clearContents()
            clipboard.setString("unchanged", forType: .string)
            browser.copyFullPageImage(to: clipboard)
            let started = browser.isCapturingPage
            browser.library.assignWebsiteProfile(profile.id, to: browser.currentSpace)
            await pause(3)
            note("profile switch cancels pending capture: \(started && !browser.isCapturingPage && clipboard.string(forType: .string) == "unchanged" && clipboard.data(forType: .png) == nil); tab unchanged: \(browser.currentTab === tab)")
            browser.library.assignWebsiteProfile(nil, to: browser.currentSpace)
            await pause(2)
            guard let board = browser.library.easels.addBoard() else { note("Easel creation failed"); return }
            browser.captureCurrentPage(toEasel: board.id)
            let easelStarted = browser.isCapturingPage
            browser.library.assignWebsiteProfile(profile.id, to: browser.currentSpace)
            await pause(3)
            let boardCards = browser.library.easels.boards.first(where: { $0.id == board.id })?.cards.count
            note("profile switch cancels pending Easel capture: \(easelStarted && !browser.isCapturingPage && boardCards == 0) (cards: \(boardCards.map(String.init) ?? "nil"))")
            for mode in ["area", "element"] {
                browser.library.assignWebsiteProfile(nil, to: browser.currentSpace)
                await pause(2)
                let picker = mode == "area" ? browser.selectPageArea(to: clipboard) : browser.selectPageElement(to: clipboard)
                guard let picker else { note("\(mode) profile-switch picker unavailable"); continue }
                let start = NSPoint(x: 60, y: 60)
                let end = NSPoint(x: 140, y: 120)
                guard let down = captureMouseEvent(.leftMouseDown, at: start, in: picker, window: window),
                      let up = captureMouseEvent(.leftMouseUp, at: mode == "area" ? end : start, in: picker, window: window) else {
                    picker.cancelOperation(nil); continue
                }
                let validSelection = picker.visibleRect.contains(start) && picker.visibleRect.contains(mode == "area" ? end : start)
                picker.mouseDown(with: down)
                browser.library.assignWebsiteProfile(profile.id, to: browser.currentSpace)
                picker.mouseUp(with: up)
                await pause(2)
                note("profile switch cancels \(mode) picker capture: \(validSelection && !browser.isCapturingPage && clipboard.string(forType: .string) == "unchanged" && clipboard.data(forType: .png) == nil)")
            }
            for mode in ["area", "element"] {
                browser.library.assignWebsiteProfile(nil, to: browser.currentSpace)
                await pause(2)
                let picker = mode == "area" ? browser.selectPageArea(to: clipboard) : browser.selectPageElement(to: clipboard)
                guard let picker else { note("\(mode) in-flight picker unavailable"); continue }
                let start = NSPoint(x: 60, y: 60)
                let end = NSPoint(x: 140, y: 120)
                guard let down = captureMouseEvent(.leftMouseDown, at: start, in: picker, window: window),
                      let up = captureMouseEvent(.leftMouseUp, at: mode == "area" ? end : start, in: picker, window: window) else {
                    picker.cancelOperation(nil); continue
                }
                picker.mouseDown(with: down)
                picker.mouseUp(with: up)
                let started = browser.isCapturingPage
                browser.library.assignWebsiteProfile(profile.id, to: browser.currentSpace)
                await pause(2)
                note("profile switch cancels in-flight \(mode) capture: \(started && !browser.isCapturingPage && clipboard.string(forType: .string) == "unchanged" && clipboard.data(forType: .png) == nil)")
            }
            return
        }
        if ProcessInfo.processInfo.environment["ARK_ERROR_KEY_CHECK_ONLY"] == "1" {
            let tab = browser.newTab(url: first)
            await pause(2)
            guard let view = browser.library.existingController(for: tab)?.page?.view as? WKWebView else {
                note("failed-page shortcut fixture has no web view"); return
            }
            tab.loadError = LoadError(url: first, error: NSError(domain: "ArkAudit", code: 1))
            await pause(0.5)
            let focused = window.makeFirstResponder(view)
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: "", charactersIgnoringModifiers: "",
                                            isARepeat: false, keyCode: 113) {
                NSApp.postEvent(event, atStart: true)
                await pause(0.3)
            }
            var responder = window.firstResponder as? NSView
            while let current = responder, !(current is WKWebView) { responder = current.superview }
            let released = responder == nil
            _ = window.makeFirstResponder(view)
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: "t", charactersIgnoringModifiers: "t",
                                            isARepeat: false, keyCode: 17) {
                NSApp.postEvent(event, atStart: true)
                await pause(0.8)
            }
            note("simulated failed-page focus released: \(focused && released); command-T opened: \(browser.commandBar != nil)")
            return
        }
        if ProcessInfo.processInfo.environment["ARK_GLANCE_BOOST_CHECK_ONLY"] == "1" {
            browser.newTab(url: first)
            await pause(1)
            guard let host = SiteStyles.host(of: first) else { note("Glance Boost fixture has no host"); return }
            do {
                try browser.saveSiteStyle("body { background-color: rgb(12, 34, 56) !important; }", for: host)
                browser.openGlance(second, profile: .standard)
                await pause(2)
                let page = browser.glance?.page
                let initial = try await page?.evaluate("return getComputedStyle(document.body).backgroundColor", inWorld: "Ark Glance Audit") as? String
                try browser.saveSiteStyle("body { background-color: rgb(65, 43, 21) !important; }", for: host)
                await pause(0.5)
                let updated = try await page?.evaluate("return getComputedStyle(document.body).backgroundColor", inWorld: "Ark Glance Audit") as? String
                note("Glance Boost after load and update: \(initial == "rgb(12, 34, 56)" && updated == "rgb(65, 43, 21)") (initial: \(initial ?? "nil"), updated: \(updated ?? "nil"))")
                page?.load(first)
                await pause(2)
                let navigated = try await page?.evaluate("return getComputedStyle(document.body).backgroundColor", inWorld: "Ark Glance Audit") as? String
                note("Glance Boost after navigation: \(navigated == "rgb(65, 43, 21)") (\(navigated ?? "nil"))")
                browser.library.openWindow()
                await pause(1)
                if let other = browser.library.windows.first(where: { $0 !== browser }) {
                    other.openGlance(second, profile: .standard)
                    await pause(2)
                    try browser.saveSiteStyle("body { background-color: rgb(21, 43, 65) !important; }", for: host)
                    await pause(0.5)
                    let otherColor = try await other.glance?.page.evaluate("return getComputedStyle(document.body).backgroundColor", inWorld: "Ark Glance Audit") as? String
                    note("Glance Boost update across windows: \(otherColor == "rgb(21, 43, 65)") (\(otherColor ?? "nil"))")
                    other.closeGlance()
                    other.nsWindow?.performClose(nil)
                } else { note("Glance Boost cross-window fixture could not open a window") }
                if host == "127.0.0.1", var otherHost = URLComponents(url: first, resolvingAgainstBaseURL: false) {
                    otherHost.host = "localhost"
                    if let url = otherHost.url {
                        page?.load(url)
                        await pause(2)
                        let otherColor = try await page?.evaluate("return getComputedStyle(document.body).backgroundColor", inWorld: "Ark Glance Audit") as? String
                        note("Glance excludes unrelated host Boost: \(browser.glance?.loadedURL?.host() == "localhost" && otherColor != nil && otherColor != "rgb(21, 43, 65)") (\(otherColor ?? "nil"))")
                    }
                }
                browser.closeGlance()
                browser.openGlance(second, profile: .ephemeral)
                await pause(2)
                let privateColor = try await browser.glance?.page.evaluate("return getComputedStyle(document.body).backgroundColor", inWorld: "Ark Glance Audit") as? String
                note("Private Glance excludes Boost: \(privateColor != nil && privateColor != "rgb(21, 43, 65)") (\(privateColor ?? "nil"))")
                browser.closeGlance()
                let agentTab = browser.library.insertTab(url: first, in: browser.library.agents.agentSpace, source: .link, for: browser)
                browser.openGlance(second, profile: .standard, source: agentTab)
                await pause(2)
                try browser.saveSiteStyle("body { background-color: rgb(45, 67, 89) !important; }", for: host)
                await pause(0.5)
                let agentColor = try await browser.glance?.page.evaluate("return getComputedStyle(document.body).backgroundColor", inWorld: "Ark Glance Audit") as? String
                note("Agent-origin Glance excludes Boost after update: \(agentColor != nil && agentColor != "rgb(45, 67, 89)") (\(agentColor ?? "nil"))")
                browser.closeGlance()
                try browser.library.siteStyles.set("", for: host)
            } catch { note("Glance Boost check failed: \(error)") }
            return
        }
        if ProcessInfo.processInfo.environment["ARK_EASEL_CHECK_ONLY"] == "1" {
            browser.newTab(url: first)
            await pause(1)
            await easelPreview(browser, window: window, page: first)
            return
        }
        if ProcessInfo.processInfo.environment["ARK_PIN_LINK_CHECK_ONLY"] == "1" {
            browser.newTab(url: second)
            await pause(1)
            await pinnedLinkNavigationCheck(browser, sourceURL: second, targetURL: first)
            await pinnedCloseNavigationCheck(browser, sourceURL: second, previousURL: first)
            return
        }
        await generalFeaturePreviews(browser, window: window, base: base, first: first, second: second)
    }

    private func generalFeaturePreviews(_ browser: Browser, window: NSWindow, base: URL, first: URL, second: URL) async {
        await namedProfileCheck()
        note("named profile check returned")
        await spaceProfileCheck(browser)
        note("Space profile check returned; active Space: \(browser.currentSpace.name), current tab: \(browser.currentTab?.displayTitle ?? "none")")
        note("opening first local fixture page")
        browser.newTab(url: first)
        await pause(1)
        note("first local fixture page loaded: \(browser.currentTab?.url?.absoluteString ?? "none")")
        browser.newTab(url: second)
        await pause(1)
        note("second local fixture page loaded: \(browser.currentTab?.url?.absoluteString ?? "none")")
        saveVisible("sidebar-and-tabs", in: window)
        let previousTabURL = browser.lastUsedTab?.url
        note("last-used tab before pinned-link check: \(previousTabURL?.absoluteString ?? "none")")
        guard previousTabURL == first else { note("last-used tab mismatch"); return }
        await pinnedLinkNavigationCheck(browser, sourceURL: second, targetURL: first)
        await commandPreview(browser, query: "last used tab", file: "last-used-tab")
        browser.run(command: "last-used-tab")
        guard browser.currentTab?.url == first else { note("last-used tab did not switch"); return }
        note("last-used tab switched")
        await splitPreview(browser, window: window, partnerURL: second)

        await commandPreview(browser, query: "full page image", file: "copy-full-page-image")
        browser.commandBar = nil
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        browser.copyFullPageImage(to: board)
        for _ in 0..<40 {
            if let png = board.data(forType: .png) {
                try? png.write(to: directory.appending(path: "full-page-image-output.png"))
                note("full-page PNG copied to preview pasteboard")
                break
            }
            await pause(0.15)
        }
        await regionPreview(browser, window: window)
        await elementPreview(browser, window: window)
        await recentTabsPreview(browser, window: window)
        await linkWindowPreview(browser, url: second)
        await pinFolderPreview(browser, window: window, base: base)
        await arcFolderImportCheck(browser, window: window, page: first)
        await liveFolderPreview(browser, window: window, sourcePage: base.appending(path: "live-source.html"))

        await commandPreview(browser, query: "export space links", file: "export-space-links")
        browser.commandBar = nil
        await pause(0.4)
        browser.exportSpaceLinks()
        await pause(0.7)
        if let panel = window.attachedSheet as? NSSavePanel {
            note("space export save dialog opened")
            panel.cancel(nil)
            await pause(0.4)
        }
        await commandPreview(browser, query: "import space links", file: "import-space-links")
        browser.commandBar = nil
        await pause(0.4)
        browser.importSpaceLinks()
        await pause(0.7)
        if let panel = window.attachedSheet as? NSOpenPanel {
            note("space import open dialog opened")
            panel.cancel(nil)
            await pause(0.4)
        }

        guard let host = browser.editableSiteStyleHost else { note("site style unavailable"); return }
        let css = "h1 { color: #a33df5; }\nmain { border-inline-start: 6px solid #a33df5; }"
        do { try browser.saveSiteStyle(css, font: .serif, for: host) }
        catch { note("site style could not save"); return }
        await pause(0.5)
        let world = "ark.preview"
        let check = "const h1 = document.querySelector('h1'); const style = getComputedStyle(h1); return JSON.stringify({ color: style.color, font: style.fontFamily });"
        if let style = try? await browser.currentController?.page.evaluate(check, inWorld: world) as? String {
            note("Boost heading after selecting Serif: \(style)")
        }
        browser.run(command: "edit-site-style")
        await pause(0.6)
        saveVisible("site-style-editor", in: window.attachedSheet ?? window)
        browser.closeSiteStyleEditor()
        await pause(0.6)
        browser.reload()
        await pause(1.5)
        if let style = try? await browser.currentController?.page.evaluate(check, inWorld: world) as? String {
            note("Boost font and CSS after reload: \(style)")
        }
        saveVisible("site-style-applied", in: window)

        if var otherHost = URLComponents(url: first, resolvingAgainstBaseURL: false) {
            otherHost.host = "localhost"
            if let url = otherHost.url {
                browser.newTab(url: url)
                await pause(1)
                if let color = try? await browser.currentController?.page.evaluate(check, inWorld: world) as? String {
                    note("heading on other host: \(color)")
                }
            }
        }

        browser.newTab(url: first, isPrivate: true)
        await pause(1)
        if let color = try? await browser.currentController?.page.evaluate(check, inWorld: world) as? String {
            note("heading in private tab: \(color)")
        }
        browser.closePrivateSpace()
        guard let atlas = browser.currentSpace.allTabs.first(where: { $0.url == first }) else { return }
        browser.select(atlas)
        await pause(0.5)
        do { try browser.saveSiteStyle("", for: host) }
        catch { note("site style could not clear") }
        await pause(0.5)
        if let color = try? await browser.currentController?.page.evaluate(check, inWorld: world) as? String {
            note("heading after clearing: \(color)")
        }
        await easelPreview(browser, window: window, page: first)
        await baselinePreviews(browser, window: window, atlas: atlas, otherPage: second)
        await settingsPreviews(browser, window: window)
    }

    private func easelPreview(_ browser: Browser, window: NSWindow, page: URL) async {
        guard let easelID = browser.library.easels.firstBoard?.id ?? browser.library.easels.addBoard()?.id else {
            note("Easel creation failed")
            return
        }
        let addedPage = browser.library.easels.addPage(page, title: "Atlas · Field Guide", to: easelID)
        let badEaselURLs = ["httpx://example.com/", "https://user:secret@example.com/", "https:///missing-host"]
        let rejectedUnsafeURLs = badEaselURLs.allSatisfy { value in
            guard let url = URL(string: value) else { return true }
            return !browser.library.easels.addPage(url, title: "Unsafe", to: easelID)
        }
        note("Easel rejects invalid or credentialed page links: \(rejectedUnsafeURLs)")
        var editedNote = false
        var editDetail = "note was not created"
        if let noteID = browser.library.easels.addNote(to: easelID) {
            let origin = browser.library.easels.boards.first(where: { $0.id == easelID })?.cards.first(where: { $0.id == noteID })
            browser.library.easels.updateText("A collected page.\nLiteral text: \\n", for: noteID, in: easelID)
            browser.library.easels.move(noteID, in: easelID, by: CGSize(width: 48, height: 32))
            if let card = browser.library.easels.boards.first(where: { $0.id == easelID })?.cards.first(where: { $0.id == noteID }) {
                let expectedText = "A collected page.\nLiteral text: \\n"
                editedNote = {
                    card.text == expectedText
                        && card.x == min(2200, (origin?.x ?? .infinity) + 48)
                        && card.y == min(1650, (origin?.y ?? .infinity) + 32)
                }()
                editDetail = "origin \(origin?.x ?? -1),\(origin?.y ?? -1); card \(card.x),\(card.y); text \(card.text == expectedText)"
            }
        }
        var addedDrawing = false
        if let drawingID = browser.library.easels.addDrawing(to: easelID) {
            browser.library.easels.updateStrokes([[.init(x: 20, y: 28), .init(x: 74, y: 56), .init(x: 142, y: 42)], [.init(x: 30, y: 40)]],
                                                 for: drawingID, in: easelID)
            addedDrawing = browser.library.easels.boards.first(where: { $0.id == easelID })?.cards.first(where: { $0.id == drawingID })?.strokes?.count == 2
        }
        if let capture = await browser.currentController?.page.snapshot() {
            let pasteboard = NSPasteboard.withUniqueName()
            let image = NSBitmapImageRep(cgImage: capture)
            if let png = image.representation(using: .png, properties: [:]) {
                pasteboard.setData(png, forType: .png)
                _ = browser.library.easels.addClipboardImage(to: easelID, pasteboard: pasteboard)
                let auditURL = directory.appending(path: "annotation-persistence.json")
                let auditStore = EaselStore(fileURL: auditURL)
                if let boardID = auditStore.firstBoard?.id, auditStore.addImage(png, title: "Fixture", to: boardID),
                   let cardID = auditStore.boards.first?.cards.last?.id {
                    let stroke = [[EaselPoint(x: 0.2, y: 0.3), EaselPoint(x: 0.8, y: 0.7)],
                                  [EaselPoint(x: 0.7, y: 0.2)]]
                    auditStore.updateStrokes(stroke, for: cardID, in: boardID)
                    let reopened = EaselStore(fileURL: auditURL)
                    let persisted = reopened.boards.first?.cards.first(where: { $0.id == cardID })?.strokes == stroke
                    let archive = directory.appending(path: "annotation-preview.zip")
                    let unpacked = directory.appending(path: "annotation-preview", directoryHint: .isDirectory)
                    if await reopened.exportAllAsZip(to: archive) {
                        try? FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
                        let unzip = Process()
                        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
                        unzip.arguments = ["-oq", archive.path(), "-d", unpacked.path()]
                        if (try? unzip.run()) != nil {
                            unzip.waitUntilExit()
                            if unzip.terminationStatus == 0 {
                                let archiveWindow = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 650, height: 400),
                                                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
                                archiveWindow.isReleasedWhenClosed = false
                                let archiveView = WKWebView(frame: NSRect(x: 0, y: 0, width: 650, height: 400))
                                archiveWindow.contentView = archiveView
                                archiveWindow.makeKeyAndOrderFront(nil)
                                archiveView.loadFileURL(unpacked.appending(path: "Ark Easels/easel-1.html"), allowingReadAccessTo: unpacked)
                                await pause(1)
                                let aligned = (try? await archiveView.evaluateJavaScript("""
                                    (() => { const svg = document.querySelector('.image-wrap svg');
                                      const image = svg?.querySelector('image'); const path = svg?.querySelector('path');
                                      if (!image || !path) return false;
                                      const imageBox = image.getBBox(), pathBox = path.getBBox();
                                      return imageBox.width > 0 && imageBox.height > 0 &&
                                        Math.abs(pathBox.x / imageBox.width - 0.2) < 0.001 &&
                                        Math.abs(pathBox.y / imageBox.height - 0.3) < 0.001 &&
                                        Math.abs(pathBox.width / imageBox.width - 0.6) < 0.001 &&
                                        Math.abs(pathBox.height / imageBox.height - 0.4) < 0.001; })()
                                    """) as? Bool) == true
                                note("Easel ZIP renders annotation at expected image-relative bounds: \(aligned)")
                                saveVisible("easel-annotation-zip", in: archiveWindow)
                                archiveWindow.orderOut(nil)
                                window.makeKeyAndOrderFront(nil)
                            }
                        }
                    }
                    if let annotated = reopened.boards.first?.cards.first(where: { $0.id == cardID }) {
                        let preview = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 320, height: 230),
                                               styleMask: [.titled, .closable], backing: .buffered, defer: false)
                        preview.isReleasedWhenClosed = false
                        preview.contentView = easelAuditCardView(card: annotated, boardID: boardID, store: reopened, browser: browser)
                        preview.makeKeyAndOrderFront(nil)
                        await pause(0.5)
                        saveVisible("easel-annotated-card", in: preview)
                        func clickHeader(_ x: CGFloat, _ eventNumber: Int) {
                            for (offset, type) in [NSEvent.EventType.leftMouseDown, .leftMouseUp].enumerated() {
                                if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 213),
                                                                  modifierFlags: [], timestamp: 0, windowNumber: preview.windowNumber,
                                                                  context: nil, eventNumber: eventNumber + offset, clickCount: 1,
                                                                  pressure: type == .leftMouseDown ? 1 : 0) {
                                    NSApp.postEvent(event, atStart: false)
                                }
                            }
                        }
                        clickHeader(258, 10)
                        await pause(0.3)
                        let undone = reopened.boards.first?.cards.first(where: { $0.id == cardID })?.strokes?.count == 1
                        clickHeader(282, 12)
                        await pause(0.3)
                        let clearedByButton = reopened.boards.first?.cards.first(where: { $0.id == cardID })?.strokes?.isEmpty == true
                        note("Easel annotation undo and clear controls update the card: \(undone && clearedByButton) (undo: \(undone), clear: \(clearedByButton))")
                        preview.orderOut(nil)
                        window.makeKeyAndOrderFront(nil)
                    }
                    reopened.updateStrokes([], for: cardID, in: boardID)
                    let cleared = EaselStore(fileURL: auditURL).boards.first?.cards.first(where: { $0.id == cardID })?.strokes?.isEmpty == true
                    note("Easel image annotation persists and clears across store reload: \(persisted && cleared)")
                    if let card = reopened.boards.first?.cards.first(where: { $0.id == cardID }) {
                        let cardWindow = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 320, height: 230),
                                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
                        cardWindow.isReleasedWhenClosed = false
                        cardWindow.contentView = easelAuditCardView(card: card, boardID: boardID, store: reopened, browser: browser)
                        cardWindow.makeKeyAndOrderFront(nil)
                        await pause(0.5)
                        func post(_ type: NSEvent.EventType, _ point: NSPoint, _ number: Int) {
                            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                                              windowNumber: cardWindow.windowNumber, context: nil,
                                                              eventNumber: number, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                                NSApp.postEvent(event, atStart: false)
                            }
                        }
                        post(.leftMouseDown, NSPoint(x: 282, y: 213), 1)
                        post(.leftMouseUp, NSPoint(x: 282, y: 213), 2)
                        await pause(0.2)
                        let canPostInput = CGPreflightPostEventAccess()
                        note("Easel audit has input-posting access: \(canPostInput)")
                        func postDrag(_ type: CGEventType, _ point: NSPoint) {
                            let screen = cardWindow.convertPoint(toScreen: point)
                            guard let top = NSScreen.screens.first?.frame.maxY,
                                  let event = CGEvent(mouseEventSource: nil, mouseType: type,
                                                      mouseCursorPosition: CGPoint(x: screen.x, y: top - screen.y),
                                                      mouseButton: .left) else { return }
                            if canPostInput { event.post(tap: .cghidEventTap) }
                            else { event.postToPid(getpid()) }
                        }
                        postDrag(.leftMouseDown, NSPoint(x: 100, y: 120))
                        await pause(0.1)
                        postDrag(.leftMouseDragged, NSPoint(x: 180, y: 100))
                        await pause(0.1)
                        postDrag(.leftMouseUp, NSPoint(x: 200, y: 90))
                        await pause(0.5)
                        let drawn = reopened.boards.first?.cards.first(where: { $0.id == cardID })?.strokes?.isEmpty == false
                        saveVisible("easel-image-annotation", in: cardWindow)
                        post(.leftMouseDown, NSPoint(x: 282, y: 213), 6)
                        post(.leftMouseUp, NSPoint(x: 282, y: 213), 7)
                        await pause(0.4)
                        let clearedByButton = reopened.boards.first?.cards.first(where: { $0.id == cardID })?.strokes?.isEmpty == true
                        note("Easel image card accepts drawing and clear-button events: \(drawn && clearedByButton) (drawn: \(drawn), cleared: \(clearedByButton))")
                        var controlDrag = false
                        cardWindow.contentView = NSHostingView(rootView: Rectangle().fill(Color.blue)
                            .contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onEnded { _ in controlDrag = true }))
                        await pause(0.3)
                        postDrag(.leftMouseDown, NSPoint(x: 100, y: 120))
                        await pause(0.1)
                        postDrag(.leftMouseDragged, NSPoint(x: 180, y: 100))
                        await pause(0.1)
                        postDrag(.leftMouseUp, NSPoint(x: 200, y: 90))
                        await pause(0.3)
                        note("Easel audit synthetic drag reaches plain SwiftUI control: \(controlDrag)")
                        cardWindow.orderOut(nil)
                        window.makeKeyAndOrderFront(nil)
                    }
                } else {
                    note("Easel annotation persistence fixture could not create an image")
                }
            }
            pasteboard.releaseGlobally()
        }
        if let image = browser.library.easels.boards.first(where: { $0.id == easelID })?.cards.last(where: { $0.kind == .image }) {
            browser.library.easels.updateStrokes([[.init(x: 0.15, y: 0.25), .init(x: 0.5, y: 0.7), .init(x: 0.85, y: 0.25)]],
                                                 for: image.id, in: easelID)
            note("Easel image fixture stored normalized annotation: \(browser.library.easels.boards.first(where: { $0.id == easelID })?.cards.first(where: { $0.id == image.id })?.strokes?.first?.count == 3)")
        } else {
            note("Easel image fixture could not create an image")
        }
        browser.openLibrary("easels")
        await pause(1)
        saveVisible("easels", in: window)
        note("Easels preview fixture: page card, editable note, and page capture")
        let pngURL = directory.appending(path: "easel-export.png")
        let zipURL = directory.appending(path: "easels-export.zip")
        let exportedPNG = browser.library.easels.exportPNG(easelID, to: pngURL)
            && FileManager.default.fileExists(atPath: pngURL.path())
        let sharedURL = browser.library.easels.sharePNGURL(for: easelID)
        let sharedPNG = sharedURL.map { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) } ?? false
        let exportedZip = await browser.library.easels.exportAllAsZip(to: zipURL)
            && FileManager.default.fileExists(atPath: zipURL.path())
        let sharedPath = sharedURL?.path(percentEncoded: false) ?? "none"
        if let sharedURL { try? FileManager.default.removeItem(at: sharedURL) }
        note("Easels edit, move, doodle, PNG export, ZIP export, and share preparation: \(addedPage && editedNote && addedDrawing && exportedPNG && exportedZip && sharedPNG) (page \(addedPage), edit \(editedNote), doodle \(addedDrawing), png \(exportedPNG), zip \(exportedZip), share \(sharedPNG)); \(editDetail); share URL \(sharedPath)")
    }

    /// Exercises the optional pinned-link behavior against the same local fixture used by this tour.
    /// Restores both the preference and tab state afterward.
    private func pinnedLinkNavigationCheck(_ browser: Browser, sourceURL: URL, targetURL: URL) async {
        note("pinned-link check started")
        guard let source = browser.currentTab, source.url == sourceURL,
              let page = browser.currentController?.page else {
            note("pinned-link check: fixture tab unavailable")
            return
        }
        note("pinned-link source and WebKit page resolved")
        let originalAction = UserDefaults.standard.object(forKey: Preferences.pinnedLinkActionKey)
        let originalLegacySetting = UserDefaults.standard.object(forKey: Preferences.pinnedLinksOpenInNewTabKey)
        let wasPinned = source.isPinned
        defer {
            if let originalAction {
                UserDefaults.standard.set(originalAction, forKey: Preferences.pinnedLinkActionKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Preferences.pinnedLinkActionKey)
            }
            if let originalLegacySetting {
                UserDefaults.standard.set(originalLegacySetting, forKey: Preferences.pinnedLinksOpenInNewTabKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Preferences.pinnedLinksOpenInNewTabKey)
            }
            if let opened = browser.currentTab, opened.id != source.id, !opened.isPinned { browser.close(opened) }
            browser.select(source)
            if !wasPinned, source.isPinned { browser.togglePinned(source) }
        }
        if !wasPinned {
            browser.togglePinned(source)
            note("pinned-link source pin toggled")
        }
        UserDefaults.standard.set(PinnedLinkAction.today.rawValue, forKey: Preferences.pinnedLinkActionKey)
        guard let targetData = try? JSONEncoder().encode(targetURL.absoluteString),
              let target = String(data: targetData, encoding: .utf8) else {
            note("pinned-link check: could not encode target URL")
            return
        }
        _ = try? await page.evaluate("""
        const link = document.createElement('a'); link.href = \(target); link.textContent = 'Ark pinned-link fixture';
        document.body.append(link); link.click(); return true;
        """, inWorld: "page")
        note("pinned-link Today click returned from WebKit")
        await pause(1.5)
        let opened = browser.currentTab
        let passed = opened?.id != source.id && opened?.url == targetURL && source.isPinned && source.url == sourceURL
        note("pinned-link check: \(passed ? "opened Today tab and kept pin at source" : "did not meet expected tab/pin state")")

        if let opened, opened.id != source.id { browser.close(opened) }
        browser.select(source)
        guard var glanceTarget = URLComponents(url: targetURL, resolvingAgainstBaseURL: false) else {
            note("pinned-link Glance check: could not create a cross-host fixture URL")
            return
        }
        glanceTarget.host = glanceTarget.host == "localhost" ? "127.0.0.1" : "localhost"
        guard let glanceURL = glanceTarget.url,
              let glanceData = try? JSONEncoder().encode(glanceURL.absoluteString),
              let encodedGlanceURL = String(data: glanceData, encoding: .utf8) else {
            note("pinned-link Glance check: could not encode fixture URL")
            return
        }
        UserDefaults.standard.set(PinnedLinkAction.glance.rawValue, forKey: Preferences.pinnedLinkActionKey)
        _ = try? await page.evaluate("""
        const link = document.createElement('a'); link.href = \(encodedGlanceURL); link.textContent = 'Ark pinned-link Glance fixture';
        document.body.append(link); link.click(); return true;
        """, inWorld: "page")
        note("pinned-link Glance click returned from WebKit")
        await pause(1.5)
        let previewed = browser.glance?.url == glanceURL && browser.currentTab?.id == source.id && source.isPinned && source.url == sourceURL
        note("pinned-link Glance check: \(previewed ? "opened cross-host link in Glance and kept pin at source" : "did not meet expected Glance/pin state")")
        browser.closeGlance()

        browser.library.controller(for: source).load(targetURL, source: .typed)
        for _ in 0..<50 where source.url != targetURL { await pause(0.1) }
        let wandered = source.url == targetURL && source.canReturnToPinnedPage
        browser.returnToPinnedPage(source)
        for _ in 0..<50 where source.url != sourceURL { await pause(0.1) }
        note("pinned-home navigation: \(wandered && source.url == sourceURL && !source.canReturnToPinnedPage)")

        let sample = BrowserTab(url: URL(string: "http://example.com:8081/home#part"), isPinned: true)
        sample.pinnedHomeURL = URL(string: "http://example.com:8080/home")
        let differentPort = sample.canReturnToPinnedPage
        sample.url = URL(string: "https://example.com:8080/home")
        let differentScheme = sample.canReturnToPinnedPage
        sample.url = URL(string: "http://example.com:8080/home#part")
        let differentFragment = sample.canReturnToPinnedPage
        sample.url = URL(string: "http://example.com:8080/home/")
        let differentPath = sample.canReturnToPinnedPage
        sample.pinnedHomeURL = URL(string: "https://example.com")
        sample.url = URL(string: "https://example.com/")
        let equivalentRoot = !sample.canReturnToPinnedPage
        note("pinned-home address distinctions: \(differentPort && differentScheme && differentFragment && differentPath && equivalentRoot)")
    }

    /// Checks the opt-in close behavior using the previously selected Today tab.
    private func pinnedCloseNavigationCheck(_ browser: Browser, sourceURL: URL, previousURL: URL) async {
        guard let source = browser.currentTab, source.url == sourceURL else {
            note("pinned-close check: fixture tab unavailable")
            return
        }
        let originalSetting = UserDefaults.standard.object(forKey: Preferences.closeTabGoesBackKey)
        let wasPinned = source.isPinned
        defer {
            if let originalSetting {
                UserDefaults.standard.set(originalSetting, forKey: Preferences.closeTabGoesBackKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Preferences.closeTabGoesBackKey)
            }
            if !wasPinned, source.isPinned { browser.togglePinned(source) }
        }
        if !wasPinned { browser.togglePinned(source) }
        browser.newTab(url: previousURL)
        guard let previous = browser.currentTab else {
            note("pinned-close check: previous tab unavailable")
            return
        }
        browser.select(source)
        Preferences.closeTabGoesBack = true
        browser.close(source)
        let passed = browser.currentTab?.id == previous.id && source.isPinned
        note("pinned-close check: \(passed ? "returned to previous tab and kept pin" : "did not meet expected tab/pin state")")
    }

    private func miniPlayerPreview(_ browser: Browser, base: URL) async {
        let videoTab = browser.newTab(url: base.appending(path: "mini-player.html"))
        let page = browser.library.existingController(for: videoTab)?.page
        let fixtureState = try? await page?.evaluate("""
            const v = document.querySelector('video');
            if (!v) return JSON.stringify({ reason: 'no-video-element', ready: document.readyState,
                url: location.href, title: document.title, body: document.body?.innerText?.slice(0, 160) });
            const r = v.getBoundingClientRect();
            return JSON.stringify({ readyState: v.readyState, paused: v.paused, ended: v.ended,
                videoWidth: v.videoWidth, videoHeight: v.videoHeight, rect: [r.width, r.height],
                duration: v.duration, muted: v.muted, currentSrc: v.currentSrc });
            """, inWorld: "ark.preview") as? String
        note("mini-player fixture video: \(fixtureState ?? "unavailable")")
        var playingBefore = false
        for _ in 0..<60 {
            if let state = try? await page?.evaluate("""
                const v = document.querySelector('video');
                return !!v && v.readyState >= 2 && !v.paused;
                """, inWorld: "ark.preview") as? Bool, state {
                playingBefore = true
                break
            }
            await pause(0.25)
        }
        guard playingBefore else { note("mini-player fixture did not start playback"); return }

        let playingState = try? await page?.evaluate("""
            const v = document.querySelector('video');
            if (!v) return 'no-video-element';
            const r = v.getBoundingClientRect();
            return JSON.stringify({ readyState: v.readyState, paused: v.paused, ended: v.ended,
                videoWidth: v.videoWidth, videoHeight: v.videoHeight, rect: [r.width, r.height],
                duration: v.duration, muted: v.muted, currentSrc: v.currentSrc });
            """, inWorld: "ark.preview") as? String
        note("mini-player playing fixture state: \(playingState ?? "unavailable")")

        note("mini-player fixture selected as current tab: \(browser.currentTab?.id == videoTab.id)")
        browser.run(command: "mini-player")
        for _ in 0..<80 where !browser.library.videoMiniPlayer.isShowing { await pause(0.1) }
        let opened = browser.library.videoMiniPlayer.isShowing
        guard opened else {
            note("mini-player command did not open the panel; toast: \(browser.toast ?? "none"); \(browser.library.videoMiniPlayer.previewFailure ?? "no diagnostic")")
            return
        }
        guard browser.library.videoMiniPlayer.isShowing,
              let panel = browser.library.videoMiniPlayer.previewWindow else {
            note("mini-player command did not open its floating panel; toast: \(browser.toast ?? "none")")
            return
        }
        browser.library.videoMiniPlayer.revealControlsForPreview()
        await pause(5.1)
        // Capture the native panel view tree directly. Avoid WindowServer screen
        // recording permission prompts in this local-only fixture.
        save("mini-player", in: panel)
        await saveImage(await page?.snapshot(), "mini-player-page")
        let floating = try? await page?.evaluate("""
            const v = document.querySelector('video');
            return !!v && document.documentElement.classList.contains('office-floating') && !v.paused;
            """, inWorld: "ark.preview") as? Bool
        let frameState = try? await page?.evaluate("""
            const v = document.querySelector('video');
            if (!v) return 'no-video-element';
            const c = document.createElement('canvas'); c.width = 16; c.height = 9;
            const x = c.getContext('2d'); x.drawImage(v, 0, 0, c.width, c.height);
            const p = x.getImageData(0, 0, c.width, c.height).data;
            const avg = [0, 0, 0];
            for (let i = 0; i < p.length; i += 4) for (let j = 0; j < 3; j++) avg[j] += p[i + j];
            return JSON.stringify({ averageRGB: avg.map(n => Math.round(n / (p.length / 4))),
                visibility: getComputedStyle(v).visibility, opacity: getComputedStyle(v).opacity,
                dimensions: [v.videoWidth, v.videoHeight], currentTime: v.currentTime });
            """, inWorld: "ark.preview") as? String
        note("mini-player rendered frame: \(frameState ?? "unavailable")")

        let otherTab = browser.newTab(url: base.appending(path: "field-notes.html"))
        await pause(0.3)
        browser.select(videoTab)
        var returned = false
        for _ in 0..<40 {
            returned = (try? await page?.evaluate("""
                const v = document.querySelector('video');
                return !!v && !document.documentElement.classList.contains('office-floating') && !v.paused;
                """, inWorld: "ark.preview") as? Bool) == true
            if returned { break }
            await pause(0.1)
        }
        note("mini-player opens playing video: \(floating == true); selecting its tab restores inline playback: \(returned == true)")
        browser.close(otherTab)
    }

    private func pictureInPictureFrameCheck(_ browser: Browser, base: URL) async {
        let tab = browser.newTab(url: base.appending(path: "pip-host.html"))
        guard let page = browser.library.existingController(for: tab)?.page as? WebKitPage,
              let view = page.view as? WKWebView else { note("PiP frame fixture has no WebKit page"); return }
        for _ in 0..<80 {
            if page.registeredFrameIDs.count >= 2 { break }
            await pause(0.1)
        }
        let mainOrigin = tab.url.map { "\($0.scheme ?? "")://\($0.host ?? ""):\($0.port ?? 80)" } ?? ""
        var targetFrame: String?
        var frameOrigins: [String] = []
        for frame in page.registeredFrameIDs {
            guard let value = try? await page.evaluate("return { origin: location.origin, url: location.href, hasVideo: !!document.querySelector('video') };",
                                                        inFrame: frame, inWorld: "ark.pip-frame-check") as? [String: Any],
                  let origin = value["origin"] as? String else { continue }
            frameOrigins.append(origin)
            let expected = URL(string: origin)?.port ?? 80
            if value["hasVideo"] as? Bool == true && "\(URL(string: origin)?.scheme ?? "")://\(URL(string: origin)?.host ?? ""):\(expected)" != mainOrigin {
                targetFrame = frame
            }
        }
        guard let targetFrame else {
            note("cross-origin PiP fixture missing iframe registration/video; origins: \(frameOrigins)")
            return
        }
        for _ in 0..<40 {
            let playing = (try? await page.evaluate("return !!document.querySelector('video') && !document.querySelector('video').paused && document.querySelector('video').readyState >= 2;",
                                                     inFrame: targetFrame, inWorld: "ark.pip-frame-check") as? Bool) == true
            if playing { break }
            await pause(0.2)
        }
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: Preferences.automaticVideoPiPKey)
        defaults.set(true, forKey: Preferences.automaticVideoPiPKey)
        defer {
            if let previous { defaults.set(previous, forKey: Preferences.automaticVideoPiPKey) }
            else { defaults.removeObject(forKey: Preferences.automaticVideoPiPKey) }
        }
        let playing = try? await page.evaluate("const v = document.querySelector('video'); v.muted = false; return !v.paused && !v.muted;",
                                                inFrame: targetFrame, inWorld: "ark.pip-frame-check") as? Bool
        let other = browser.newTab(url: URL(string: "about:blank"))
        for _ in 0..<50 where !browser.library.videoPictureInPicture.isFloating(tab.id) { await pause(0.1) }
        let autoMode = try? await page.evaluate("return document.querySelector('video')?.webkitPresentationMode;",
                                                inFrame: targetFrame, inWorld: "ark.pip-frame-check") as? String
        note("Automatic PiP after tab switch: iframe playing \(playing == true), mode \(autoMode ?? "unknown")")
        browser.select(tab)
        browser.close(other)
        await pause(0.5)
        browser.library.videoPictureInPicture.toggle(for: tab, in: browser)
        for _ in 0..<40 where !browser.library.videoPictureInPicture.isFloating(tab.id) { await pause(0.1) }
        let floating = (try? await page.evaluate("return document.querySelector('video')?.webkitPresentationMode === 'picture-in-picture';",
                                                  inFrame: targetFrame, inWorld: "ark.pip-frame-check") as? Bool) == true
        note("registered \(page.registeredFrameIDs.count) frames; cross-origin video entered system PiP: \(floating)")
        browser.library.videoPictureInPicture.stop()
        await view.closeAllMediaPresentations()
        browser.close(tab)
    }

    private func namedProfileCheck() async {
        let first = UUID()
        let second = UUID()
        await checkNamedStores(first, second)
        for id in [first, second] {
            try? await WKWebsiteDataStore.remove(forIdentifier: id)
        }
    }

    private func checkNamedStores(_ first: UUID, _ second: UUID) async {
        let engine = WebKitEngine()
        let delegate = ProfileCheckDelegate()
        func store(_ profile: BrowsingProfile) -> WKWebsiteDataStore? {
            let page = engine.makePage(options: PageOptions(profile: profile), delegate: delegate)
            defer { page.close() }
            return (page.view as? WKWebView)?.configuration.websiteDataStore
        }
        guard let writer = store(.named(first)), let reader = store(.named(first)),
              let other = store(.named(second)), let standard = store(.standard),
              let ephemeral = store(.ephemeral),
              let cookie = HTTPCookie(properties: [
                .domain: "profile-fixture.invalid", .path: "/", .name: first.uuidString,
                .value: "isolated", .expires: Date.now.addingTimeInterval(600),
              ]) else {
            note("named profile fixture could not create its stores")
            return
        }
        await writer.httpCookieStore.setCookie(cookie)
        func hasFixtureCookie(_ store: WKWebsiteDataStore) async -> Bool {
            await store.httpCookieStore.allCookies().contains { $0.name == cookie.name && $0.value == cookie.value }
        }
        let sameProfile = await hasFixtureCookie(reader)
        let differentProfile = await hasFixtureCookie(other)
        let defaultProfile = await hasFixtureCookie(standard)
        let privateProfile = await hasFixtureCookie(ephemeral)
        note("named store shares cookies only within the same profile: \(sameProfile && !differentProfile && !defaultProfile && !privateProfile)")
        await engine.clearWebsiteData(for: .named(first))
        let cleared = await hasFixtureCookie(reader) == false
        note("named profile website data cleared: \(cleared)")
    }

    private final class ProfileCheckDelegate: EnginePageDelegate {}

    private func spaceProfileCheck(_ browser: Browser) async {
        let library = browser.library
        guard let profile = WebsiteProfile(name: "Research") else { return }
        library.settings.websiteProfiles.append(profile)
        await verifySpaceAssignments(browser, profile: profile)
        library.settings.websiteProfiles.removeAll { $0.id == profile.id }
        try? await WKWebsiteDataStore.remove(forIdentifier: profile.id)
    }

    private func verifySpaceAssignments(_ browser: Browser, profile: WebsiteProfile) async {
        let library = browser.library
        let source = library.addSpace()
        let shared = library.addSpace()
        let standard = library.addSpace()
        source.name = "Projects"
        shared.name = "Reference"
        standard.name = "Reading"
        defer {
            library.deleteSpace(source)
            library.deleteSpace(shared)
            library.deleteSpace(standard)
        }
        let tab = library.insertTab(url: nil, in: source, for: browser)
        let original = library.controller(for: tab)
        library.assignWebsiteProfile(profile.id, to: source)
        library.assignWebsiteProfile(profile.id, to: shared)
        // A profile change closes its former page only after PiP/session cleanup. Resolve the
        // replacement after that lifecycle turn rather than accidentally inspecting the old page.
        await pause(0.3)
        let named = library.controller(for: tab)
        func uses(_ controller: TabController, profileID: UUID?) -> Bool {
            guard let store = (controller.page.view as? WKWebView)?.configuration.websiteDataStore else { return false }
            // A named store's identifier is the profile contract. `isPersistent` is an
            // implementation property rather than an identity guarantee, and named-store
            // persistence is covered by the cookie round-trip above.
            return store.identifier == profileID
        }
        let assigned = named !== original && uses(named, profileID: profile.id)
        library.move(tab, to: shared)
        let keptPage = library.controller(for: tab) === named
        tab.interactionState = Data([1])
        tab.websiteSessionProfileID = profile.id
        library.move(tab, to: standard)
        await pause(0.3)
        let reset = tab.interactionState == nil && tab.websiteSessionProfileID == nil
        let rebuilt = library.controller(for: tab)
        note("space profile assignment rebuilt the page for its named store: \(assigned)")
        note("moving tabs kept the same-profile page and reset cross-profile state: \(keptPage && reset && rebuilt !== named && uses(rebuilt, profileID: nil))")
        let defaults = UserDefaults.standard
        let previousPane = defaults.object(forKey: "settingsTab")
        defer { defaults.set(previousPane, forKey: "settingsTab") }
        defaults.set("spaces", forKey: "settingsTab")
        let settings = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 330),
                                styleMask: [.titled, .closable], backing: .buffered, defer: false)
        settings.title = "Spaces"
        settings.contentView = NSHostingView(rootView: SettingsView().environment(library).environment(delegate.updates))
        settings.center()
        SnapshotTourWindows.retained.append(settings)
        settings.makeKeyAndOrderFront(nil)
        await pause(0.8)
        saveVisible("space-profiles", in: settings)
        // Keep the captured window alive for AppKit, but stop its live SwiftUI tree from observing
        // the temporary Spaces as the rest of this tour moves and deletes them.
        settings.contentView = NSView(frame: settings.contentView?.bounds ?? .zero)
        browser.nsWindow?.makeKeyAndOrderFront(nil)
    }

    private func arcFolderImportCheck(_ browser: Browser, window: NSWindow, page: URL) async {
        let data = Data("""
        {"sidebar":{"containers":[{"spaces":[{
            "id":"coast","title":"Coastal Survey",
            "newContainerIDs":[{"pinned":{}},"pins"],"containerIDs":["pinned","legacy","unpinned","today"]
        }],"items":[
            {"id":"pins","childrenIds":["root","folder","root"]},
            {"id":"folder","title":"Research","isExpanded":true,"data":{"list":{}},"childrenIds":["work","child","folder"]},
            {"id":"child","title":"References","isExpanded":false,"data":{"list":{}},"childrenIds":["nested"]},
            {"id":"today","childrenIds":["open","local"]},
            {"id":"root","data":{"tab":{"savedTitle":"Root","savedURL":"https://example.test/root"}}},
            {"id":"work","title":"Research plan","data":{"tab":{"savedURL":"https://example.test/work"}}},
            {"id":"nested","data":{"tab":{"savedTitle":"Reference","savedURL":"\(page.absoluteString)"}}},
            {"id":"open","data":{"tab":{"savedTitle":"Today","savedURL":"https://example.test/today"}}},
            {"id":"local","data":{"tab":{"savedTitle":"Local","savedURL":"file:///tmp/page"}}}
        ]}]}}
        """.utf8)
        let former = browser.currentSpace
        let formerTab = browser.currentTab
        guard let sidebar = try? ArcSidebarImport(data: data), let source = sidebar.spaces.first else {
            note("Arc folder import fixture found no Space")
            return
        }
        let before = Set(browser.library.regularSpaces.map(\.id))
        _ = await ArcMigrationMerge(into: browser.library, options: .sidebarOnly).apply(ArcMigration(sidebar: sidebar))
        guard let space = browser.library.regularSpaces.first(where: { !before.contains($0.id) && $0.name.hasPrefix(source.name) }) else {
            note("Arc folder fixture did not create a Space")
            return
        }
        defer {
            browser.selectSpace(former)
            if let formerTab { browser.select(formerTab) }
            browser.library.deleteSpace(space)
        }
        let names = space.pinFolders.map { space.pinFolderName($0) }
        let expected = names == ["Research", "Research / References"]
            && !space.pinFolders[0].isCollapsed && space.pinFolders[1].isCollapsed
            && space.pinned.map(\.displayTitle) == ["Root", "Research plan", "Reference"]
            && space.pinned.allSatisfy { $0.pinnedHomeURL == $0.url }
            && space.rootPins.map(\.displayTitle) == ["Root"]
            && space.pinned.last?.pinFolderID == space.pinFolders.last?.id
            && space.today.map(\.displayTitle) == ["Today"]
            && space.today.allSatisfy { $0.windowKey == browser.windowKey }
        note("Arc folder import fixture matched folder hierarchy, pin order, and open tabs: \(expected)")
        if expected, let reference = space.pinned.last {
            browser.select(reference)
            await pause(1.3)
            saveVisible("arc-folder-import", in: window)
        }
    }

    private func liveFolderPreview(_ browser: Browser, window: NSWindow, sourcePage: URL) async {
        let space = browser.currentSpace
        do {
            guard let folder = try await space.addLiveFolder(address: sourcePage.absoluteString),
                  let feed = folder.feed, feed.source.lastPathComponent == "field-feed.xml",
                  feed.articles.map(\.title) == ["Atlas", "Field Notes"] else {
                note("live folder failed to discover the fixture feed")
                return
            }
            defer { space.removePinFolder(folder.id) }
            let changed = try await space.refreshLiveFolder(folder.id)
            let refreshed = space.pinFolders.first { $0.id == folder.id }?.feed
            let expected = changed && refreshed?.articles.map(\.title) == ["Atlas revised", "Field Notes"]
                && refreshed?.articles.map(\.id) == feed.articles.map(\.id)
            note("live folder discovered and refreshed with stable article IDs: \(expected)")
            guard expected else { return }
            await pause(0.6)
            saveVisible("live-folder", in: window)
            let failed: Bool
            do {
                _ = try await space.refreshLiveFolder(folder.id)
                failed = false
            } catch {
                failed = true
            }
            note("live folder kept cached data after request failed: \(failed && space.pinFolders.first { $0.id == folder.id }?.feed == refreshed)")
            if let archive = SpaceLinkArchive(space: space) {
                let imported = try SpaceLinkArchive(data: archive.encoded()).makeSpace(colorIndex: space.colorIndex)
                if let importedFolder = imported.pinFolders.first(where: { $0.feed?.source == feed.source }) {
                    let ignored = try await imported.refreshLiveFolder(importedFolder.id, allowActivation: false)
                    let wasPaused = !ignored && importedFolder.feed?.articles.isEmpty == true
                    let resumed = try await imported.refreshLiveFolder(importedFolder.id)
                    note("imported live folder fetched only after resume: \(wasPaused && resumed && imported.pinFolders.first { $0.id == importedFolder.id }?.feed == refreshed)")
                }
            }
        } catch {
            note("live folder fixture error: \(error.localizedDescription)")
        }
    }

    static var measuredSplitPanes: [UUID: CGRect] = [:]

    private func pageSplitDrag(_ browser: Browser, window: NSWindow, base: URL) async {
        let rightSidebar = ProcessInfo.processInfo.environment["ARK_QA_RIGHT_SIDEBAR"] == "1"
        UserDefaults.standard.set(rightSidebar ? "right" : "left", forKey: "ark.sidebar.position")
        let main = browser.newTab(url: base.appending(path: "main"))
        let left = browser.newTab(url: base.appending(path: "left"))
        let top = browser.newTab(url: base.appending(path: "top"))
        browser.select(main)
        await pause(0.8)
        guard await focusForSidebarClick(window), let dragging = browser.sidebarDragging else { return }
        let page = browser.splitDropPageFrame
        note("Requested sidebar placement active: \(rightSidebar ? dragging.originInWindow.x >= page.maxX - 1 : dragging.originInWindow.x < page.minX)")
        func drag(_ tab: BrowserTab, to end: CGPoint, checksPagePreview: Bool = true) async {
            guard let row = dragging.rowFrames[tab.id], let content = window.contentView else { return }
            let page = browser.splitDropPageFrame
            let start = CGPoint(x: dragging.originInWindow.x + row.midX, y: dragging.originInWindow.y + row.midY)

            func post(_ type: NSEvent.EventType, _ fraction: CGFloat) {
                let point = CGPoint(x: start.x + fraction * (end.x - start.x),
                                    y: content.bounds.height - start.y - fraction * (end.y - start.y))
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                  context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
            post(.leftMouseDown, 0)
            for step in 1...18 {
                await pause(0.025)
                post(.leftMouseDragged, CGFloat(step) / 18)
            }
            await pause(0.15)
            let preview = browser.sidebarPageDrop?.preview.offsetBy(dx: page.minX, dy: page.minY)
            post(.leftMouseUp, 1)
            await pause(0.4)
            guard checksPagePreview else { return }
            if let preview {
                let landed = SnapshotTour.measuredSplitPanes[tab.id] ?? .zero
                let error = [abs(landed.minX - preview.minX), abs(landed.maxX - preview.maxX),
                             abs(landed.minY - preview.minY), abs(landed.maxY - preview.maxY)].max() ?? .infinity
                note("Preview matched rendered pane within one point: \(error <= 1), error \(error)")
            } else { note("Drop finished without page preview") }
        }
        if ProcessInfo.processInfo.environment["ARK_QA_FOLDER_ROUND_TRIP"] == "1" {
            let space = browser.currentSpace
            guard let folder = space.addPinFolder(named: "Folder drop check") else { return }
            space.togglePinFolder(folder.id)
            await pause(0.4)
            func point(_ rect: CGRect, y: CGFloat) -> CGPoint {
                CGPoint(x: rect.midX + dragging.originInWindow.x,
                        y: y + dragging.originInWindow.y)
            }
            guard let header = dragging.folderFrames[folder.id] else { return }
            await drag(main, to: point(header, y: header.midY), checksPagePreview: false)
            note("Today tab dropped into collapsed folder: \(main.isPinned && main.pinFolderID == folder.id && !space.today.contains { $0 === main })")
            space.togglePinFolder(folder.id)
            await pause(0.4)
            // Aim below the listed tabs. Their frames shift upward when the folder pin lifts.
            guard let last = space.today.compactMap({ dragging.rowFrames[$0.id] }).max(by: { $0.maxY < $1.maxY }) else { return }
            await drag(main, to: point(last, y: last.maxY + 12), checksPagePreview: false)
            note("Folder pin returned to Today: \(!main.isPinned && main.pinFolderID == nil && space.today.last === main)")
            return
        }
        if ProcessInfo.processInfo.environment["ARK_QA_FOLDER_SPLIT"] == "1" {
            let space = browser.currentSpace
            guard let destination = space.addPinFolder(named: "Split destination"),
                  let source = space.addPinFolder(named: "Source pins") else { return }
            for tab in [main, left] { browser.move(tab, before: nil, pinned: true, folderID: destination.id) }
            browser.openSidebarSelectionInSplit([main, left])
            var expected = [main, left]
            func checkDrop(_ tab: BrowserTab, onto pane: BrowserTab, before: Bool, allowed: Bool) async -> Bool {
                await pause(0.5)
                guard let rowTab = browser.visibleSidebarPinnedTabs(in: space).first(where: { $0.pinFolderID == destination.id }),
                      let frame = dragging.rowFrames[rowTab.id], let index = expected.firstIndex(where: { $0 === pane }),
                      let old = browser.split(containing: pane.id, in: space) else { note("Missing target folder row"); return false }
                let oldPins = space.pinned.map(\.id), oldToday = space.today.map(\.id)
                let oldFolder = tab.pinFolderID
                let fraction = (CGFloat(index) + (before ? 0.25 : 0.75)) / CGFloat(expected.count)
                let point = CGPoint(x: dragging.originInWindow.x + frame.minX + fraction * frame.width,
                                    y: dragging.originInWindow.y + frame.midY)
                await drag(tab, to: point)
                guard let group = browser.split(containing: pane.id, in: space) else { return false }
                if allowed && oldFolder == nil {
                    guard let working = browser.activeSplit,
                          let members = browser.splitMembers(of: working, in: space),
                          members.allSatisfy({ !$0.isPinned }), browser.currentTab === tab,
                          oldPins == space.pinned.map(\.id), group.layout == old.layout else { return false }
                    var addresses = expected.map(\.url)
                    addresses.insert(tab.url, at: index + (before ? 0 : 1))
                    guard members.map(\.url) == addresses else { return false }
                    browser.closeSplitRow(working)
                    browser.select(pane)
                    note("Today drop created an independent working split and preserved the folder row")
                    return browser.activeSplit?.tabs == old.tabs
                }
                if allowed { expected.insert(tab, at: index + (before ? 0 : 1)) }
                let orderOK = group.tabs == expected.map(\.id)
                let pass = allowed ? orderOK && tab.pinFolderID == destination.id && tab.isPinned && browser.currentTab === tab :
                    group.layout == old.layout && oldPins == space.pinned.map(\.id) && oldToday == space.today.map(\.id) && tab.pinFolderID == oldFolder
                note("Folder split \(allowed ? "accepted" : "rejected") \(oldFolder == nil ? "Today tab" : "folder pin"), order and membership: \(pass), layout \(group.layout.dimensions)")
                return pass
            }
            func makePin() -> BrowserTab {
                let tab = browser.newTab(url: base.appending(path: UUID().uuidString))
                browser.move(tab, before: nil, pinned: true, folderID: source.id)
                return tab
            }
            guard await checkDrop(top, onto: left, before: true, allowed: true) else { return }
            let middlePin = makePin()
            guard await checkDrop(middlePin, onto: left, before: true, allowed: true) else { return }
            let firstPin = makePin()
            guard await checkDrop(firstPin, onto: main, before: false, allowed: true) else { return }
            let next = browser.newTab(url: base.appending(path: "extra"))
            guard await checkDrop(next, onto: firstPin, before: true, allowed: false),
                  await checkDrop(makePin(), onto: middlePin, before: false, allowed: true) else { return }
            let secondPin = makePin()
            guard await checkDrop(secondPin, onto: left, before: true, allowed: true) else { return }
            let overflow = browser.newTab(url: base.appending(path: "overflow"))
            guard await checkDrop(overflow, onto: main, before: true, allowed: false),
                  await checkDrop(makePin(), onto: left, before: false, allowed: false) else { return }
            note("Folder split limit checks complete")
            return
        }
        await drag(left, to: CGPoint(x: page.minX + 0.72 * page.width, y: page.midY))
        note("Right drop ordered and focused: \(browser.activeSplit?.tabs == [main.id, left.id] && browser.currentTab === left)")
        await drag(top, to: CGPoint(x: page.minX + 0.25 * page.width, y: page.minY + 0.85 * page.height))
        let below = SnapshotTour.measuredSplitPanes[top.id] ?? .zero
        let above = SnapshotTour.measuredSplitPanes[main.id] ?? .zero
        note("Bottom drop below intended pane: \(below.minY > above.maxY && above.width == below.width && browser.currentTab === top)")
        let blank = browser.newTab(url: nil)
        browser.commandBar = nil
        await pause(0.5)
        let ids = [main.id, top.id, left.id]
        guard let representative = browser.visibleSidebarTodayTabs(in: browser.currentSpace).first(where: { ids.contains($0.id) }),
              let row = dragging.rowFrames[representative.id] else { note("Missing split row"); return }
        await drag(blank, to: CGPoint(x: dragging.originInWindow.x + row.minX + row.width * 0.92,
                                      y: dragging.originInWindow.y + row.midY))
        note("Blank tab extended background split in requested order: \(browser.activeSplit?.tabs == ids + [blank.id] && browser.currentTab === blank)")
    }

    private func multiDragRoundTrip(_ browser: Browser, base: URL) async {
        let space = browser.currentSpace
        let ordinary = browser.newTab(url: base.appending(path: "atlas.html"))
        let anchor = browser.newTab(url: base.appending(path: "middle.html"))
        let a = browser.newTab(url: base.appending(path: "atlas.html"))
        let b = browser.newTab(url: base.appending(path: "field-notes.html"))
        browser.openSidebarSelectionInSplit([b, a])
        guard let folder = space.addPinFolder(named: "Round trip"),
              let dragging = browser.sidebarDragging,
              let splitRow = browser.visibleSidebarTodayTabs(in: space).first(where: { $0 === a || $0 === b }) else {
            note("Round trip fixture unavailable")
            return
        }
        browser.select(ordinary)
        browser.clickSidebarTab(splitRow, modifiers: .command, groupedSplit: true)
        let expected = browser.selectedSidebarTabs.map(\.id)
        let retained = space.today.map(\.id).filter { !expected.contains($0) }
        func drop(_ sourceTab: BrowserTab, destination: () -> CGPoint?) async -> Bool {
            guard let frame = dragging.rowFrames[sourceTab.id] else { return false }
            let start = CGPoint(x: frame.midX, y: frame.midY)
            dragging.changed(sourceTab, from: start, to: start, in: space, browser: browser)
            await pause(0.2)
            guard let end = destination() else { return false }
            dragging.changed(sourceTab, from: start, to: end, in: space, browser: browser)
            dragging.ended(sourceTab, in: space, browser: browser)
            await pause(0.4)
            return true
        }
        await pause(0.5)
        guard expected.count == 3, await drop(ordinary, destination: {
            dragging.folderFrames[folder.id].map { CGPoint(x: $0.midX, y: $0.midY) }
        }) else { note("Failed to drag selected Today rows"); return }
        let folderOrder = space.pinned.filter { $0.pinFolderID == folder.id }.map(\.id)
        let inFolder = folderOrder == expected && space.today.map(\.id) == retained
            && browser.selectedSidebarTabs.map(\.id) == expected && browser.split(containing: a.id, in: space)?.tabs == [b.id, a.id]
        note("Multi-drag into folder preserved row order, split order, and selection: \(inFolder)")
        guard inFolder, let pinnedSplit = browser.visibleSidebarPinnedTabs(in: space).first(where: { $0 === a || $0 === b }),
              await drop(pinnedSplit, destination: {
                  dragging.rowFrames[anchor.id].map { CGPoint(x: $0.midX, y: $0.minY + 1) }
              }), let index = retained.firstIndex(of: anchor.id) else { return }
        var wanted = retained
        wanted.insert(contentsOf: expected, at: index)
        let returned = space.today.map(\.id) == wanted && !space.pinned.contains { expected.contains($0.id) }
            && browser.selectedSidebarTabs.map(\.id) == expected && browser.split(containing: a.id, in: space)?.tabs == [b.id, a.id]
        note("Multi-drag back to Today before anchor preserved order, split, and selection: \(returned)")
        guard returned, let nested = space.addPinFolder(named: "Nested", inside: folder.id),
              let source = space.addPinFolder(named: "Source pins") else { return }
        // Deliberately interleave the stored pins and reverse their pane order.
        // The visible rows are the [b, a] split followed by the ordinary pin.
        for tab in [a, ordinary, b] {
            browser.library.moveSingle(tab, before: nil, pinned: true, fallback: space, folderID: source.id)
        }
        func addPin(to id: UUID) -> BrowserTab {
            let tab = browser.newTab(url: base.appending(path: "middle.html"))
            browser.move(tab, before: nil, pinned: true, folderID: id)
            return tab
        }
        let untouched = addPin(to: source.id)
        let nestedPin = addPin(to: nested.id)
        let firstPin = addPin(to: folder.id)
        let lastPin = addPin(to: folder.id)
        func pins(_ id: UUID) -> [UUID] {
            space.pinned.filter { $0.pinFolderID == id }.map(\.id)
        }
        func selectRows() -> Bool {
            browser.select(ordinary)
            browser.clearSidebarPinSelection()
            guard let row = browser.visibleSidebarPinnedTabs(in: space).first(where: { $0 === a || $0 === b }) else { return false }
            browser.clickSidebarTab(row, modifiers: .command, groupedSplit: true)
            return browser.selectedSidebarTabs.map(\.id) == [b.id, a.id, ordinary.id]
        }
        space.togglePinFolder(nested.id)
        await pause(0.5)
        let movedIDs = [b.id, a.id, ordinary.id]
        guard selectRows(), await drop(ordinary, destination: {
            dragging.folderFrames[nested.id].map { CGPoint(x: $0.midX, y: $0.midY) }
        }) else { note("Collapsed folder drag fixture failed"); return }
        let collapsed = space.pinFolders.first { $0.id == nested.id }?.isCollapsed == true
        let appended = pins(nested.id) == [nestedPin.id] + movedIDs && pins(source.id) == [untouched.id]
        note("Collapsed nested folder kept closed and appended the selected rows in pane order: \(collapsed && appended)")
        guard collapsed && appended else { return }
        space.togglePinFolder(nested.id)
        await pause(0.5)
        guard selectRows(), await drop(b, destination: {
            dragging.rowFrames[lastPin.id].map { CGPoint(x: $0.midX, y: $0.minY + 1) }
        }) else { note("Expanded folder drag fixture failed"); return }
        let inserted = pins(folder.id) == [firstPin.id] + movedIDs + [lastPin.id]
        let intact = browser.split(containing: a.id, in: space)?.tabs == [b.id, a.id]
            && browser.selectedSidebarTabs.map(\.id) == movedIDs
        note("Expanded folder received rows between existing pins with split and order intact: \(inserted && intact && pins(nested.id) == [nestedPin.id] && pins(source.id) == [untouched.id])")

    }

    private func pinFolderPreview(_ browser: Browser, window: NSWindow, base: URL) async {
        let space = browser.currentSpace
        guard let tab = browser.currentTab, !tab.isPinned,
              let folder = space.addPinFolder(named: "Coastal Survey"),
              let child = space.addPinFolder(named: "Reference Pages", inside: folder.id) else { return }
        var secondTab: BrowserTab?
        var bulkFolderID: UUID?
        defer {
            if let bulkFolderID { space.removePinFolder(bulkFolderID) }
            space.removePinFolder(child.id)
            space.removePinFolder(folder.id)
            if tab.isPinned { browser.togglePinned(tab) }
            if let secondTab, secondTab.isPinned { browser.togglePinned(secondTab) }
        }
        await pause(0.8)
        let nested = await drag(tab, into: child.id, in: space, browser: browser)
        note("drag from Today into nested pin folder: \(nested)")
        guard nested else { return }
        saveVisible("pinned-folders", in: window)
        let second = browser.newTab(url: base.appending(path: "atlas.html"))
        secondTab = second
        await pause(0.4)
        let secondNested = await drag(second, into: child.id, in: space, browser: browser)
        note("add second pin to folder for reorder and selection checks: \(secondNested)")
        guard secondNested else { return }
        let initialFolderOrder = space.pinned.filter { $0.pinFolderID == child.id }.map(\.id)
        let reordered = await dragToEndOfFolder(tab, after: second, folderID: child.id, in: space, browser: browser)
        let expectedOrder = [second.id, tab.id]
        let finalFolderOrder = space.pinned.filter { $0.pinFolderID == child.id }.map(\.id)
        note("drag reorders pins within folder: target and order \(reordered), started correctly \(initialFolderOrder == [tab.id, second.id]), order \(finalFolderOrder == expectedOrder)")

        let bulkFolder = space.addPinFolder(named: "Selected Pins")
        bulkFolderID = bulkFolder?.id
        if let bulkFolder {
            let orderBeforeBulkMove = space.pinned.map(\.id)
            let childPinIDsBeforeBulkMove = Set(space.pinned.filter { $0.pinFolderID == child.id }.map(\.id))
            let firstClick = await clickSidebarRow(second, modifiers: .command, browser: browser, window: window)
            let secondClick = await clickSidebarRow(tab, modifiers: .command, browser: browser, window: window)
            let selected = browser.selectedSidebarPinIDs == Set([second.id, tab.id])
            browser.moveSelectedPins(browser.selectedSidebarTabs, into: bulkFolder.id)
            let moved = selected && space.pinned.filter { $0.pinFolderID == bulkFolder.id }.map(\.id) == expectedOrder
                && browser.canUndoSidebarPinMove
            let movedOrder = space.pinned.filter { $0.pinFolderID == bulkFolder.id }.map(\.id)
            let moveUndoAvailable = browser.canUndoSidebarPinMove
            // Keep a real native editor focused while the sidebar move is undoable.
            // Its Undo must not consume the pending sidebar operation.
            if let content = window.contentView {
                let editor = NSTextView(frame: NSRect(x: 20, y: 20, width: 180, height: 30))
                editor.allowsUndo = true
                content.addSubview(editor)
                window.makeFirstResponder(editor)
                editor.insertText("undo fixture", replacementRange: editor.selectedRange())
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, characters: "z", charactersIgnoringModifiers: "z",
                                                isARepeat: false, keyCode: 6) {
                    NSApp.postEvent(event, atStart: true)
                    await pause(0.25)
                }
                note("Native text Undo takes priority over pending sidebar move: \(editor.string.isEmpty && browser.canUndoSidebarPinMove)")
                window.makeFirstResponder(nil)
                editor.removeFromSuperview()
            }
            if let web = browser.currentController?.page.view as? WKWebView {
                window.makeFirstResponder(web)
                let inserted = (try? await web.evaluateJavaScript("""
                    const field = document.createElement('textarea');
                    field.id = 'ark-undo-fixture';
                    document.body.appendChild(field);
                    field.focus();
                    document.execCommand('insertText', false, 'web undo fixture');
                    field.value;
                    """)) as? String ?? "<failed>"
                _ = try? await web.evaluateJavaScript("document.getElementById('ark-undo-fixture')?.blur()")
                await pause(0.1)
                let canUndoWhenBlurred = window.firstResponder?.undoManager?.canUndo ?? false
                let editingWhenBlurred = browser.currentController?.page.state.isEditingText ?? false
                _ = try? await web.evaluateJavaScript("document.getElementById('ark-undo-fixture')?.focus()")
                await pause(0.1)
                let editingWhenFocused = browser.currentController?.page.state.isEditingText ?? false
                let responderBeforeUndo = String(describing: window.firstResponder)
                let canUndoBefore = window.firstResponder?.undoManager?.canUndo ?? false
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, characters: "z", charactersIgnoringModifiers: "z",
                                                isARepeat: false, keyCode: 6) {
                    NSApp.postEvent(event, atStart: true)
                    await pause(0.3)
                }
                let afterUndo = (try? await web.evaluateJavaScript("document.getElementById('ark-undo-fixture')?.value")) as? String ?? "<failed>"
                let undone = inserted == "web undo fixture" && afterUndo.isEmpty
                note("Web text Undo takes priority over pending sidebar move: \(undone && browser.canUndoSidebarPinMove); inserted=\(inserted), after=\(afterUndo), responder=\(responderBeforeUndo), canUndo=\(canUndoBefore), canUndoWhenBlurred=\(canUndoWhenBlurred), sidebarPending=\(browser.canUndoSidebarPinMove)")
                note("Web text focus tracks focus and blur: \(editingWhenFocused && !editingWhenBlurred)")
                _ = try? await web.evaluateJavaScript("document.getElementById('ark-undo-fixture')?.remove()")
                _ = try? await web.evaluateJavaScript("""
                    (() => { const frame = document.createElement('iframe');
                    frame.id = 'ark-undo-frame';
                    frame.srcdoc = '<textarea id="field"></textarea>';
                    document.body.appendChild(frame);
                    return true; })();
                    """)
                await pause(0.3)
                let frameInserted = (try? await web.evaluateJavaScript("""
                    (() => { const frame = document.getElementById('ark-undo-frame');
                    const field = frame.contentDocument.getElementById('field');
                    frame.contentWindow.focus(); field.focus();
                    frame.contentDocument.execCommand('insertText', false, 'frame undo fixture');
                    return field.value; })();
                    """)) as? String ?? "<failed>"
                await pause(0.2)
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, characters: "z", charactersIgnoringModifiers: "z",
                                                isARepeat: false, keyCode: 6) {
                    NSApp.postEvent(event, atStart: true)
                    await pause(0.3)
                }
                let frameAfter = (try? await web.evaluateJavaScript("document.getElementById('ark-undo-frame')?.contentDocument?.getElementById('field')?.value")) as? String ?? "<failed>"
                note("Embedded web text Undo preserves sidebar move: \(frameInserted == "frame undo fixture" && frameAfter.isEmpty && browser.canUndoSidebarPinMove)")
                _ = try? await web.evaluateJavaScript("document.getElementById('ark-undo-frame')?.remove()")
                let shadowInserted = (try? await web.evaluateJavaScript("""
                    (() => { const host = document.createElement('div'); host.id = 'ark-undo-shadow';
                    document.body.appendChild(host);
                    const field = host.attachShadow({mode: 'open'}).appendChild(document.createElement('input'));
                    field.focus(); document.execCommand('insertText', false, 'shadow undo fixture');
                    return field.value; })();
                    """)) as? String ?? "<failed>"
                await pause(0.2)
                let shadowEditing = browser.currentController?.page.state.isEditingText ?? false
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, characters: "z", charactersIgnoringModifiers: "z",
                                                isARepeat: false, keyCode: 6) {
                    NSApp.postEvent(event, atStart: true)
                    await pause(0.3)
                }
                let shadowAfter = (try? await web.evaluateJavaScript("document.getElementById('ark-undo-shadow')?.shadowRoot?.querySelector('input')?.value")) as? String ?? "<failed>"
                _ = try? await web.evaluateJavaScript("document.getElementById('ark-undo-shadow')?.shadowRoot?.querySelector('input')?.blur()")
                await pause(0.2)
                let shadowBlurred = !(browser.currentController?.page.state.isEditingText ?? true)
                note("Shadow DOM text Undo preserves sidebar move and tracks focus: \(shadowInserted == "shadow undo fixture" && shadowAfter.isEmpty && shadowEditing && shadowBlurred && browser.canUndoSidebarPinMove)")
                _ = try? await web.evaluateJavaScript("document.getElementById('ark-undo-shadow')?.remove()")
                window.makeFirstResponder(nil)
            }
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: "z", charactersIgnoringModifiers: "z",
                                            isARepeat: false, keyCode: 6) {
                NSApp.postEvent(event, atStart: true)
                await pause(0.25)
            }
            let shortcutUndid = !browser.canUndoSidebarPinMove
            let restoredOrder = space.pinned.map(\.id) == orderBeforeBulkMove
            let restoredFolderPins = Set(space.pinned.filter { $0.pinFolderID == child.id }.map(\.id)) == childPinIDsBeforeBulkMove
            let restoredFolderExists = space.pinFolders.contains(where: { $0.id == bulkFolder.id })
            let restoredDestinationEmpty = space.pinned.filter { $0.pinFolderID == bulkFolder.id }.isEmpty
            note("Command-clicks selected both rows: \(firstClick && secondClick && selected); bulk move \(moved) to expected order \(movedOrder == expectedOrder), undo available \(moveUndoAvailable), ⌘Z handled \(shortcutUndid), restore order \(restoredOrder), source folder assignments \(restoredFolderPins), destination folder exists \(restoredFolderExists), destination empty \(restoredDestinationEmpty)")
            if browser.canUndoSidebarPinMove { browser.undoSidebarPinMove() }
            browser.clearSidebarPinSelection()
            let shiftAnchor = await clickSidebarRow(second, modifiers: .command, browser: browser, window: window)
            let shiftRange = await clickSidebarRow(tab, modifiers: .shift, browser: browser, window: window)
            note("Shift-click selected the visible range of two pins: \(shiftAnchor && shiftRange && browser.selectedSidebarPinIDs == Set([second.id, tab.id]))")
            browser.clearSidebarPinSelection()
        }
        browser.select(tab)
        let moved = await drag(tab, into: folder.id, in: space, browser: browser)
        let returned = moved ? await drag(tab, into: child.id, in: space, browser: browser) : false
        note("drag a pin between folders in both directions: \(moved && returned)")
        let todayBeforeOpenAll = Set(space.today.map(\.id))
        let selectedBeforeOpenAll = browser.currentTab?.id
        let expectedOpenAll = space.pinned.filter { $0.pinFolderID == child.id }.compactMap(\.url)
        if await focusForSidebarClick(window), let dragging = browser.sidebarDragging, let frame = dragging.folderFrames[folder.id] {
            let point = CGPoint(x: frame.midX + dragging.originInWindow.x,
                                y: (window.contentView?.bounds.height ?? window.frame.height) - frame.midY - dragging.originInWindow.y)
            if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: .command,
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
               let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: .command,
                                          timestamp: ProcessInfo.processInfo.systemUptime + 0.01, windowNumber: window.windowNumber,
                                          context: nil, eventNumber: 0, clickCount: 1, pressure: 0) {
                let collapsed = space.pinFolders.first { $0.id == folder.id }?.isCollapsed
                NSApp.postEvent(down, atStart: false)
                NSApp.postEvent(up, atStart: false)
                await pause(0.7)
                let opened = space.today.filter { !todayBeforeOpenAll.contains($0.id) }
                note("Command-click folder opened nested pins without collapsing: \(opened.count == expectedOpenAll.count && space.pinFolders.first { $0.id == folder.id }?.isCollapsed == collapsed && browser.currentTab?.id == selectedBeforeOpenAll) (opened: \(opened.count), expected: \(expectedOpenAll.count))")
                for openedTab in opened { browser.close(openedTab) }
            }
        } else { note("Command-click folder fixture: heading not available") }
        if let parent = space.pinFolders.first(where: { $0.id == folder.id }) {
            let todayCountBeforeOpenAll = space.today.count
            browser.openAllPinnedTabs(in: parent, space: space)
            let opened = space.today.filter { !todayBeforeOpenAll.contains($0.id) }
            for _ in 0..<40 where opened.contains(where: { $0.url == nil }) { await pause(0.1) }
            let openedInOrder = opened.compactMap(\.url) == expectedOpenAll
            let keptSelection = browser.currentTab?.id == selectedBeforeOpenAll
            note("Open All nested order/count \(openedInOrder)/\(opened.count == expectedOpenAll.count); keeps selection \(keptSelection); folder no-feed \(parent.feed == nil), today count \(todayCountBeforeOpenAll)->\(space.today.count); expected \(expectedOpenAll.map(\.absoluteString)), opened \(opened.compactMap(\.url).map(\.absoluteString))")
            for openedTab in opened { browser.close(openedTab) }
        }
        space.togglePinFolder(folder.id)
        if space.pinFolders.contains(where: { $0.id == folder.id && $0.isCollapsed }),
           space.selectedTabID == tab.id, space.rootPins.allSatisfy({ $0.id != tab.id }) {
            note("collapse kept the nested pin selected without adding it to the root")
        }

        let a = browser.newTab(url: base.appending(path: "atlas.html"))
        let middle = browser.newTab(url: base.appending(path: "middle.html"))
        let b = browser.newTab(url: base.appending(path: "field-notes.html"))
        browser.select(b)
        await pause(0.5)
        let command = await clickSidebarRow(a, modifiers: .command, browser: browser, window: window)
        note("Today Command-click selected active and clicked tabs: \(command && browser.selectedSidebarTodayIDs == Set([a.id, b.id]) && browser.currentTab === b)")
        browser.clearSidebarPinSelection()
        let range = await clickSidebarRow(a, modifiers: .shift, browser: browser, window: window)
        note("Today Shift-click selected all three tabs: \(range && browser.selectedSidebarTodayIDs == Set([a.id, middle.id, b.id]) && browser.currentTab === b)")
        browser.clearSidebarPinSelection()
        browser.close(middle)
        await pause(0.5)
        guard let dragging = browser.sidebarDragging, let aFrame = dragging.rowFrames[a.id],
              let bFrame = dragging.rowFrames[b.id] else { return }
        let source = CGPoint(x: aFrame.midX, y: aFrame.midY)
        let edgeY = aFrame.midY < bFrame.midY ? bFrame.maxY - 1 : bFrame.minY + 1
        let oldOrder = space.today.map(\.id)
        dragging.changed(a, from: source, to: source, in: space, browser: browser)
        dragging.changed(a, from: source, to: CGPoint(x: bFrame.midX, y: edgeY), in: space, browser: browser)
        dragging.ended(a, in: space, browser: browser)
        note("Active tab edge reordered Today without splitting: \(space.today.map(\.id) != oldOrder && browser.split(containing: a.id, in: space) == nil)")

        guard let sourceFolder = space.addPinFolder(named: "Split source") else { return }
        browser.move(a, before: nil, pinned: true, folderID: sourceFolder.id)
        await pause(0.5)
        guard let pinFrame = dragging.rowFrames[a.id] else { return }
        let pinStart = CGPoint(x: pinFrame.midX, y: pinFrame.midY)
        dragging.changed(a, from: pinStart, to: pinStart, in: space, browser: browser)
        await pause(0.2)
        guard let activeFrame = dragging.rowFrames[b.id] else { return }
        dragging.changed(a, from: pinStart, to: CGPoint(x: activeFrame.midX, y: activeFrame.midY), in: space, browser: browser)
        dragging.ended(a, in: space, browser: browser)
        guard let pair = browser.sidebarSplitGroups(in: browser.listedToday(in: space), space: space)
            .first(where: { $0.count == 2 && $0.first === b }),
              let copy = pair.last, copy !== a, copy.url == a.url, !copy.isPinned,
              a.isPinned, a.pinFolderID == sourceFolder.id else {
            note("Folder pin dropped on Today did not form an independent split")
            return
        }
        note("Folder pin dropped on Today formed one split row and kept the source pin")
        guard let row = browser.visibleSidebarTodayTabs(in: space).first(where: { $0 === copy || $0 === b }),
              let destination = space.addPinFolder(named: "Split destination") else {
            note("Split folder check missing row or folder")
            return
        }
        browser.select(row)
        await pause(0.5)
        let dropped = await drag(row, into: destination.id, in: space, browser: browser)
        let keptSplit = browser.split(containing: copy.id, in: space)?.contains(b.id) == true
        note("Dragged both split tabs into one folder: \(dropped && keptSplit && [copy, b].allSatisfy { $0.pinFolderID == destination.id })")
        let closed = browser.close(copy)
        note("Closed one pinned split member and preserved the sibling: \(closed && browser.split(containing: b.id, in: space) == nil && b.pinFolderID == destination.id && space.pinned.contains { $0 === b } && a.pinFolderID == sourceFolder.id)")

    }

    private func drag(_ tab: BrowserTab, into folderID: UUID, in space: Space, browser: Browser) async -> Bool {
        guard let dragging = browser.sidebarDragging, let row = dragging.rowFrames[tab.id],
              let heading = dragging.folderFrames[folderID] else { return false }
        let source = CGPoint(x: row.midX, y: row.midY)
        let destination = CGPoint(x: heading.midX, y: heading.midY)
        dragging.changed(tab, from: source, to: source, in: space, browser: browser)
        await pause(0.2)
        dragging.changed(tab, from: source, to: destination, in: space, browser: browser)
        let targeted = dragging.target?.folderID == folderID
        if let split = browser.split(containing: tab.id, in: space), let window = browser.nsWindow {
            await pause(0.25)
            note("Split drag preview retained pane order: \(dragging.lift?.paneMembers.map(\.id) == split.tabs)")
            saveVisible("split-tab-drag-preview", in: window)
        }
        dragging.ended(tab, in: space, browser: browser)
        await pause(0.8)
        return targeted && !dragging.isLifted(tab.id) && tab.isPinned && tab.pinFolderID == folderID
            && !space.today.contains { $0.id == tab.id } && browser.currentTab === tab
    }

    private func dragToEndOfFolder(_ tab: BrowserTab, after sibling: BrowserTab, folderID: UUID,
                                   in space: Space, browser: Browser) async -> Bool {
        guard let dragging = browser.sidebarDragging,
              let sourceFrame = dragging.rowFrames[tab.id],
              dragging.rowFrames[sibling.id] != nil else { return false }
        let source = CGPoint(x: sourceFrame.midX, y: sourceFrame.midY)
        dragging.changed(tab, from: source, to: source, in: space, browser: browser)
        let expectedCount = space.pinned.filter { $0.pinFolderID == folderID && $0.id != tab.id }.count
        var targetedEnd = false
        for _ in 0..<24 {
            await pause(0.04)
            guard let frame = dragging.rowFrames[sibling.id] else { continue }
            let destination = CGPoint(x: frame.midX, y: frame.maxY - 1)
            dragging.changed(tab, from: source, to: destination, in: space, browser: browser)
            if dragging.target == .folderSlot(folderID, expectedCount) { targetedEnd = true; break }
        }
        note("within-folder drag reached the append slot: \(targetedEnd)")
        dragging.ended(tab, in: space, browser: browser)
        for _ in 0..<40 where dragging.isLifted(tab.id) { await pause(0.1) }
        await pause(0.3)
        return targetedEnd && !dragging.isLifted(tab.id)
            && space.pinned.filter { $0.pinFolderID == folderID }.map(\.id).last == tab.id
    }

    private func focusForSidebarClick(_ window: NSWindow) async -> Bool {
        if !NSApp.isActive || !window.isKeyWindow {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            for _ in 0..<30 {
                if NSApp.isActive && window.isKeyWindow { break }
                await pause(0.1)
            }
        }
        let ready = NSApp.isActive && window.isKeyWindow
        if !ready { note("Sidebar click unavailable: QA window could not obtain keyboard focus") }
        return ready
    }

    private func clickSidebarRow(_ tab: BrowserTab, modifiers: NSEvent.ModifierFlags,
                                 browser: Browser, window: NSWindow) async -> Bool {
        guard await focusForSidebarClick(window), let dragging = browser.sidebarDragging,
              let frame = dragging.rowFrames[tab.id] else { return false }
        let layoutPoint = CGPoint(x: frame.midX + dragging.originInWindow.x,
                                  y: frame.midY + dragging.originInWindow.y)
        let point = CGPoint(x: layoutPoint.x,
                            y: (window.contentView?.bounds.height ?? window.frame.height) - layoutPoint.y)
        guard let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: modifiers,
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
              let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: modifiers,
                                          timestamp: ProcessInfo.processInfo.systemUptime + 0.01, windowNumber: window.windowNumber,
                                          context: nil, eventNumber: 0, clickCount: 1, pressure: 0) else { return false }
        NSApp.postEvent(down, atStart: false)
        NSApp.postEvent(up, atStart: false)
        await pause(0.25)
        let selected = (tab.isPinned ? browser.selectedSidebarPinIDs : browser.selectedSidebarTodayIDs).contains(tab.id)
        if !selected {
            note("Click diagnostics: app active \(NSApp.isActive), window key \(window.isKeyWindow), visible row \(dragging.listFrame.contains(CGPoint(x: frame.midX, y: frame.midY))), Command opens pin \(UserDefaults.standard.bool(forKey: "ark.pins.commandOpensTab"))")
        }
        note("\(modifiers.contains(.shift) ? "Shift" : "Command")-click row selected \(tab.displayTitle): \(selected); current tab is row: \(browser.currentTab?.id == tab.id)")
        return selected
    }

    private func linkWindowPreview(_ browser: Browser, url: URL) async {
        let library = browser.library
        guard let firstTab = browser.currentTab else { return }
        let destination = library.regularSpaces.first { $0.id != browser.currentSpace.id }
        let originalDestination = library.settings.externalLinksSpaceID
        library.settings.externalLinksSpaceID = destination?.id
        defer { library.settings.externalLinksSpaceID = originalDestination }
        library.openExternal(url, inLinkWindow: true)
        guard let preview = library.linkWindows.values.first, let window = preview.window else {
            note("link preview window missing")
            return
        }
        defer {
            if library.space(containing: preview.tab) != nil { browser.close(preview.tab) }
            library.linkWindows[preview.tab.id]?.close()
            browser.select(firstTab)
        }
        for _ in 0..<25 {
            if preview.tab.url == url, !preview.tab.title.isEmpty, !preview.tab.isLoading { break }
            await pause(0.15)
        }
        guard preview.tab.url == url, library.space(containing: preview.tab) == nil, browser.currentTab === firstTab else {
            note("link preview changed the browser before handoff")
            return
        }
        saveVisible("link-preview-window", in: window)
        let original = preview.controller.page
        preview.keep()
        await pause(0.5)
        if browser.currentTab === preview.tab, browser.currentController?.page === original,
           library.linkWindows[preview.tab.id] == nil, destination == nil || browser.currentSpace === destination {
            note("link preview kept its live page when promoted to a tab")
        } else {
            note("link preview did not preserve its page or destination on handoff")
        }
        let disposable = library.showLinkPreview(url)
        disposable.close()
        if library.linkWindows[disposable.tab.id] == nil, library.space(containing: disposable.tab) == nil {
            note("closing a link preview left no tab in the library")
        }
    }

    private func recentTabsPreview(_ browser: Browser, window: NSWindow) async {
        guard let active = browser.currentTab, let previous = browser.lastUsedTab else {
            note("recent tabs fixture is missing its active or previous tab")
            return
        }
        let dormant = browser.newTab(url: nil, select: false)
        dormant.title = "Survey Checklist"
        defer {
            browser.isRecentTabsPresented = false
            browser.close(dormant)
            browser.select(active)
        }
        guard browser.recentTabs.prefix(2).map(\.id) == [active.id, previous.id] else {
            note("recent tabs order did not match active and previously used tabs")
            return
        }
        browser.toast = nil
        browser.run(command: ShortcutAction.recentTabs.rawValue)
        await pause(1.4)
        guard let sheet = window.attachedSheet else {
            note("recent tabs sheet missing")
            return
        }
        saveVisible("recent-tabs", in: sheet)
        if browser.library.existingController(for: dormant) == nil {
            note("recent tabs picker left dormant tab unloaded")
        }
        if let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                      timestamp: 0, windowNumber: sheet.windowNumber, context: nil,
                                      characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}",
                                      isARepeat: false, keyCode: 125) {
            NSApp.sendEvent(down)
            await pause(0.2)
        }
        if let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                       timestamp: 0, windowNumber: sheet.windowNumber, context: nil,
                                       characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) {
            NSApp.sendEvent(enter)
        }
        await pause(0.5)
        if browser.currentTab === dormant, window.attachedSheet == nil {
            note("recent tabs picker selected the next result with Down and Return")
        } else {
            note("recent tabs keyboard selected \(browser.currentTab?.displayTitle ?? "no tab")")
        }
    }

    private func regionPreview(_ browser: Browser, window: NSWindow) async {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        guard let picker = browser.selectPageArea(to: board) else {
            note("area picker missing")
            return
        }
        guard window.firstResponder === picker else {
            note("area picker did not receive focus")
            picker.cancelOperation(nil)
            return
        }
        let start = NSPoint(x: max(36, (picker.bounds.width - 860) / 2 + 36), y: 230)
        let end = NSPoint(x: start.x + 300, y: start.y + 180)
        guard let down = captureMouseEvent(.leftMouseDown, at: start, in: picker, window: window),
              let drag = captureMouseEvent(.leftMouseDragged, at: end, in: picker, window: window),
              let up = captureMouseEvent(.leftMouseUp, at: end, in: picker, window: window) else { return }
        NSApp.sendEvent(down)
        NSApp.sendEvent(drag)
        await pause(0.5)
        saveVisible("copy-page-area", in: window)
        NSApp.sendEvent(up)
        for _ in 0..<40 {
            if let png = board.data(forType: .png), let bitmap = NSBitmapImageRep(data: png) {
                note("page area: \(bitmap.pixelsWide)×\(bitmap.pixelsHigh) pixels")
                try? png.write(to: directory.appending(path: "page-area-output.png"))
                break
            }
            await pause(0.15)
        }
        let changeCount = board.changeCount
        if let cancel = browser.selectPageArea(to: board) {
            cancel.cancelOperation(nil)
            if cancel.superview == nil, board.changeCount == changeCount { note("area picker cancelled without copying") }
        }
    }

    private func elementPreview(_ browser: Browser, window: NSWindow) async {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        guard let element = try? await browser.currentController?.page.evaluate("""
            const rect = document.querySelector("h1").getBoundingClientRect();
            return [rect.x + 32, rect.y + rect.height / 2, rect.width, rect.height];
            """, inWorld: "Ark Capture Fixture") as? [NSNumber], element.count == 4,
              let picker = browser.selectPageElement(to: board) else {
            note("element fixture could not start")
            return
        }
        await pause(0.35)
        saveVisible("copy-page-element", in: window)
        let point = NSPoint(x: element[0].doubleValue, y: element[1].doubleValue)
        guard let down = captureMouseEvent(.leftMouseDown, at: point, in: picker, window: window),
              let up = captureMouseEvent(.leftMouseUp, at: point, in: picker, window: window) else { return }
        NSApp.sendEvent(down)
        NSApp.sendEvent(up)
        for _ in 0..<40 {
            if let png = board.data(forType: .png), let bitmap = NSBitmapImageRep(data: png) {
                let scale = window.backingScaleFactor
                let matches = abs(Double(bitmap.pixelsWide) / scale - element[2].doubleValue) <= 2
                    && abs(Double(bitmap.pixelsHigh) / scale - element[3].doubleValue) <= 2
                note("page element: \(bitmap.pixelsWide)×\(bitmap.pixelsHigh) pixels, bounds match: \(matches)")
                if matches { try? png.write(to: directory.appending(path: "page-element-output.png")) }
                return
            }
            await pause(0.15)
        }
        note("element fixture did not copy a PNG")
    }

    private func captureMouseEvent(_ type: NSEvent.EventType, at point: NSPoint,
                                   in picker: NSView, window: NSWindow) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: picker.convert(point, to: nil),
                           modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    /// Run seed, return, withdraw and final as separate processes in one disposable ARK_SNAPSHOT.
    private func checkFolderRelaunch(_ library: Library, phase: String) async throws {
        let folder = directory.appending(path: "shared", directoryHint: .isDirectory)
        let identity = directory.appending(path: "pin-id")
        let peer = BrowserSyncCoordinator(configurationURL: directory.appending(path: "peer.json"))
        let sync = library.syncCoordinator
        let remoteURL = URL(string: "https://peer.invalid/review")!
        let pinURL = URL(string: "https://pin.invalid/")!
        let localURL = URL(string: "https://local.invalid/")!
        if phase == "seed" {
            guard !sync.isConfigured, !peer.isConfigured, let profile = WebsiteProfile(name: "Folder QA")
            else { note("folder check requires a clean fixture"); return }
            let source = library.regularSpaces[0]
            if library.regularSpaces.count < 2 { _ = library.addSpace() }
            library.settings.websiteProfiles.append(profile)
            library.assignWebsiteProfile(profile.id, to: source)
            let pin = BrowserTab(url: pinURL, title: "QA pin")
            source.today.append(pin)
            library.togglePinned(pin)
            pin.syncPinID = UUID()
            source.today.append(BrowserTab(url: localURL, title: "Local Today"))
            try Data(pin.id.uuidString.utf8).write(to: identity)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try sync.selectFolder(folder)
            try peer.selectFolder(folder)
            sync.setSharingOpenTabs(true)
            peer.setSharingOpenTabs(true)
        }
        await library.syncNow()
        let spaces = library.regularSpaces
        guard sync.isConfigured, peer.isConfigured, spaces.count >= 2, spaces[0].websiteProfileID != nil,
              let pin = spaces.flatMap(\.pinned).first(where: { $0.url == pinURL }),
              pin.id.uuidString == (try String(contentsOf: identity, encoding: .utf8))
        else { note("folder check lost state or pin identity"); return }
        var remote = BrowserSnapshot(spaces: spaces.map(\.record), selectedSpaceID: spaces[0].id,
                                     favorites: library.favorites(for: nil), archive: [], settings: library.settings,
                                     saved: nil, profileFavorites: library.favoritesByProfile)
        for i in remote.spaces.indices { remote.spaces[i].today = [] }
        remote.spaces[0].today = [BrowserTab(url: remoteURL, title: "Remote review").record]
        if phase == "seed" {
            _ = await peer.synchronize(remote)
            await library.syncNow()
        }
        func validTabs(_ shared: Bool) -> Bool {
            let urls = sync.otherDevices.flatMap(\.spaces).flatMap(\.tabs).map(\.url)
            let today = library.regularSpaces.flatMap(\.today).map(\.url)
            return urls.filter { $0 == remoteURL }.count == (shared ? 1 : 0)
                && !today.contains(remoteURL) && today.filter { $0 == localURL }.count == 1
        }
        func validPin(_ index: Int) -> Bool {
            let all = library.regularSpaces.flatMap(\.pinned).filter { $0.url == pinURL }
            guard all.count == 1, all.first === pin, library.space(containing: pin) === spaces[index],
                  let view = library.controller(for: pin).page.view as? WKWebView else { return false }
            return view.configuration.websiteDataStore.identifier == spaces[index].websiteProfileID
        }
        await library.syncNow()
        let from = phase == "return" ? 1 : 0
        note("\(phase) restored peer visibility, local Today and correct pin store: \(validTabs(phase != "final") && validPin(from))")
        if phase == "seed" || phase == "return" {
            let original = library.controller(for: pin)
            guard let i = remote.spaces[from].pinned.firstIndex(where: { $0.id == pin.id }) else { return }
            let moved = remote.spaces[from].pinned.remove(at: i)
            remote.spaces[1 - from].pinned.append(moved)
            _ = await peer.synchronize(remote)
            await library.syncNow()
            await pause(0.5)
            note("\(phase) moved one pin, replaced WebView and kept peer visible: \(validPin(1 - from) && library.controller(for: pin) !== original && pin.interactionState == nil && validTabs(true))")
        } else if phase == "withdraw" {
            peer.setSharingOpenTabs(false)
            _ = await peer.synchronize(remote)
            await library.syncNow()
            note("withdraw cleared only the peer listing: \(validTabs(false) && validPin(0))")
        }
        note("\(phase) persisted: \(library.saveNow(sync: false))")
    }

    private func settingsPreviews(_ browser: Browser, window: NSWindow) async {
        let defaults = UserDefaults.standard
        let previousPane = defaults.object(forKey: "settingsTab")
        defer { defaults.set(previousPane, forKey: "settingsTab") }
        if ProcessInfo.processInfo.environment["ARK_SPACES_BACKUP_CHECK"] == "1" {
            let library = browser.library
            if let path = ProcessInfo.processInfo.environment["ARK_SEARCH_ENCODER_FILE"] {
                do {
                    let before = Set(library.regularSpaces.map(\.id))
                    try browser.restoreAllSpacesBackup(Data(contentsOf: URL(fileURLWithPath: path)))
                    let space = library.regularSpaces.first { !before.contains($0.id) && $0.name == "Encoder Space" }
                    let favorite = space?.websiteProfileID.map { id in library.favorites(for: id).contains { $0.title == "Actual Shared" } } ?? false
                    let folder = space?.pinFolders.first { $0.name == "Actual Folder" }
                    note("Search encoder output imports favorite, folder, pin and tab: \(favorite && folder != nil && space?.pinned.first?.pinFolderID == folder?.id && space?.today.first?.url?.absoluteString == "https://example.com/tab")")
                } catch { note("Search encoder output import failed: \(error)") }
            }
            let searchFeed = ProcessInfo.processInfo.environment["ARK_SEARCH_FEED_CHECK"] == "1"
                ? "http://127.0.0.1:47931/search-feed.xml" : "https://example.com/feed.xml"
            let searchFixture = """
                {"format":"search-spaces","version":1,"profiles":[{"name":"Search Audit","everySpace":[{"title":"Shared","url":"https://example.com/shared","listed":false}],"spaces":[{"name":"Search Space","colour":2,"icon":"star.fill","pins":[{"title":"Pinned","url":"https://example.com/pin","listed":true,"folder":"folder"}],"folders":[{"id":"folder","name":"Folder"},{"id":"feed","name":"Feed","parent":"folder","feed":"https://example.com/feed.xml","items":[{"title":"Old","url":"https://example.com/old"}]}],"tabs":[{"title":"Open","url":"https://example.com/open"}],"groups":[]}]}]}
                """.replacingOccurrences(of: "https://example.com/feed.xml", with: searchFeed)
            do {
                let before = Set(library.regularSpaces.map(\.id))
                try browser.restoreAllSpacesBackup(Data(searchFixture.utf8))
                let space = library.regularSpaces.first { !before.contains($0.id) && $0.name == "Search Space" }
                let favorite = space?.websiteProfileID.map { id in library.favorites(for: id).contains { $0.url.absoluteString == "https://example.com/shared" } } ?? false
                let restored = space.map { $0.symbol == "star.fill" && $0.pinned.count == 1 && $0.today.count == 1 && $0.pinFolders.count == 2 && $0.pinned.first?.pinFolderID == $0.pinFolders.first?.id && $0.pinned.first?.pinnedHomeURL?.absoluteString == "https://example.com/pin" } ?? false
                note("Search Spaces JSON restores profile favorite, folder, pin and open tab: \(restored && favorite)")
                let feed = space?.pinFolders.first { $0.name == "Feed" }
                let subscription = feed?.feed?.source.absoluteString == searchFeed && feed?.feed?.articles.isEmpty == true
                let nested = feed?.parentID == space?.pinFolders.first(where: { $0.name == "Folder" })?.id
                let paused: Bool
                if let space, let feed {
                    paused = (try? await space.refreshLiveFolder(feed.id, allowActivation: false)) == false
                } else { paused = false }
                note("Search live folder imports nested and paused without cached items: \(subscription && nested && paused)")
                if ProcessInfo.processInfo.environment["ARK_SEARCH_FEED_CHECK"] == "1", let space, let feed {
                    let activated = try await space.refreshLiveFolder(feed.id)
                    let articles = space.pinFolders.first { $0.id == feed.id }?.feed?.articles ?? []
                    note("Search imported feed fetches after activation: \(activated && articles.map(\.title) == ["Fixture Article"])")
                }
            } catch { note("Search Spaces JSON import failed: \(error)") }
            let multipleSearchProfiles = """
                {"format":"search-spaces","version":1,"exported":"2026-11-26T00:00:00Z","profiles":[
                  {"name":"Personal","everySpace":[{"title":"One","url":"https://example.com/one","listed":false}],"spaces":[{"name":"Personal Space","colour":1,"pins":[{"title":"Unsafe","url":"javascript:alert(1)","listed":true}],"folders":[],"tabs":[],"groups":[]}]},
                  {"name":"Club","everySpace":[{"title":"Two","url":"https://example.com/two","listed":false}],"spaces":[{"name":"Club Space","colour":2,"pins":[],"folders":[],"tabs":[{"title":"Open","url":"https://example.com/club","group":"G1"}],"groups":[{"id":"G1","name":"Research"}]}]}]}
                """
            do {
                let before = Set(library.regularSpaces.map(\.id))
                try browser.restoreAllSpacesBackup(Data(multipleSearchProfiles.utf8))
                let added = library.regularSpaces.filter { !before.contains($0.id) }
                let personal = added.first { $0.name == "Personal Space" }
                let club = added.first { $0.name == "Club Space" }
                let personalFavorites = personal?.websiteProfileID.map { library.favorites(for: $0).map(\.url.absoluteString) } ?? []
                let clubFavorites = club?.websiteProfileID.map { library.favorites(for: $0).map(\.url.absoluteString) } ?? []
                note("Search multiple profiles retain separate favorites and reject unsafe links: \(added.count == 2 && personal?.websiteProfileID != club?.websiteProfileID && personalFavorites == ["https://example.com/one"] && clubFavorites == ["https://example.com/two"] && personal?.pinned.isEmpty == true && club?.today.count == 1)")
            } catch { note("Search multiple profiles import failed: \(error)") }
            let cyclicSearch = """
                {"format":"search-spaces","version":1,"profiles":[{"name":"Cycle","everySpace":[],"spaces":[{"name":"Cycle","colour":0,"pins":[],"folders":[{"id":"A","name":"A","parent":"B"},{"id":"B","name":"B","parent":"A"}],"tabs":[],"groups":[]}]}]}
                """
            let beforeCycleSpaces = library.regularSpaces.count
            let beforeCycleProfiles = library.settings.websiteProfiles.count
            do {
                try browser.restoreAllSpacesBackup(Data(cyclicSearch.utf8))
                note("Search cyclic folder import unexpectedly succeeded")
            } catch {
                note("Search cyclic folders rejected without changes: \(library.regularSpaces.count == beforeCycleSpaces && library.settings.websiteProfiles.count == beforeCycleProfiles)")
            }
            let initialSpaceCount = library.regularSpaces.count
            browser.exportAllSpacesBackup()
            await pause(0.4)
            let savePanel = window.attachedSheet as? NSSavePanel
            let saveOpened = savePanel != nil && !(savePanel is NSOpenPanel)
            savePanel?.cancel(nil)
            await pause(0.4)
            browser.importAllSpacesBackup()
            await pause(0.4)
            let openPanel = window.attachedSheet as? NSOpenPanel
            let openOpened = openPanel != nil
            openPanel?.cancel(nil)
            await pause(0.4)
            note("all-Spaces backup panels open and cancel without changes: \(saveOpened && openOpened && library.regularSpaces.count == initialSpaceCount)")
            if let profile = WebsiteProfile(name: "Backup Audit") {
                library.settings.websiteProfiles.append(profile)
                let one = library.addSpace(); one.name = "Backup One"
                let middle = library.addSpace(); middle.name = "Backup Middle"
                let two = library.addSpace(); two.name = "Backup Two"
                one.symbol = "star.fill"; one.colorIndex = 3; one.themeHue = 120; one.themeShade = 0.4; one.appearance = "dark"
                library.assignWebsiteProfile(profile.id, to: one)
                library.assignWebsiteProfile(profile.id, to: two)
                let url = URL(string: "https://example.com/backup-favorite")!
                library.addFavorite(url: url, title: "Backup Favorite", profileID: profile.id)
                do {
                    let data = try browser.allSpacesBackupData()
                    let beforeIDs = Set(library.regularSpaces.map(\.id))
                    let beforeProfiles = Set(library.settings.websiteProfiles.map(\.id))
                    try browser.restoreAllSpacesBackup(data)
                    let imported = library.regularSpaces.filter { !beforeIDs.contains($0.id) && ["Backup One", "Backup Two"].contains($0.name) }
                    let profileIDs = Set(imported.compactMap(\.websiteProfileID))
                    let shared = imported.count == 2 && profileIDs.count == 1 && profileIDs.first.map { !beforeProfiles.contains($0) } == true
                    let favorite = profileIDs.first.map { id in library.favorites(for: id).contains { $0.url == url } } ?? false
                    let themed = imported.first(where: { $0.name == "Backup One" }).map {
                        $0.symbol == "star.fill" && $0.colorIndex == 3 && $0.themeHue == 120 && $0.themeShade == 0.4 && $0.appearance == "dark"
                    } ?? false
                    let importedOrder = library.regularSpaces.filter { !beforeIDs.contains($0.id) && ["Backup One", "Backup Middle", "Backup Two"].contains($0.name) }.map(\.name)
                    note("all-Spaces backup retains order across profiles: \(importedOrder == [one.name, middle.name, two.name])")
                    let profileCount = library.settings.websiteProfiles.count
                    try browser.restoreAllSpacesBackup(data)
                    let secondImportNames = library.settings.websiteProfiles.dropFirst(profileCount).map(\.name)
                    let allNames = library.settings.websiteProfiles.map { $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) }
                    note("repeated backup import creates distinct profile names: \(!secondImportNames.isEmpty && Set(allNames).count == allNames.count)")
                    let countBeforeInvalid = library.regularSpaces.count
                    let rejected: Bool
                    do { try browser.restoreAllSpacesBackup(Data("{}".utf8)); rejected = false } catch { rejected = true }
                    note("all-Spaces backup restores shared profile, favorite and appearance, rejects invalid input: \(shared && favorite && themed && rejected && library.regularSpaces.count == countBeforeInvalid)")
                    let legacy = """
                        {"format":"ark-spaces","version":1,"profiles":[{"name":null,"favorites":[],"spaces":[{"version":1,"name":"Legacy Backup","pinned":[{"title":"Old pin","url":"https://example.com/old-pin"}],"today":[]}]}]}
                        """
                    try browser.restoreAllSpacesBackup(Data(legacy.utf8))
                    let legacyRestored = library.regularSpaces.contains { $0.name == "Legacy Backup" && $0.pinned.first?.pinnedHomeURL?.absoluteString == "https://example.com/old-pin" }
                    let invalidInputs = [
                        """
                        {"format":"ark-spaces","version":1,"profiles":[{"name":null,"favorites":[{"title":"Bad","url":"javascript:alert(1)"}],"spaces":[]}]}
                        """,
                        """
                        {"format":"ark-spaces","version":1,"profiles":[{"name":null,"favorites":[],"spaces":[{"links":{"version":1,"name":"Bad","pinned":[],"today":[]},"themeHue":999}]}]}
                        """,
                    ].map { Data($0.utf8) } + [Data(repeating: 0, count: 10 * 1024 * 1024 + 1)]
                    let counts = (library.regularSpaces.count, library.settings.websiteProfiles.count, library.favorites(for: nil).count)
                    let refused = invalidInputs.allSatisfy { data in
                        do { try browser.restoreAllSpacesBackup(data); return false } catch { return true }
                    }
                    let unchanged = counts.0 == library.regularSpaces.count && counts.1 == library.settings.websiteProfiles.count
                        && counts.2 == library.favorites(for: nil).count
                    note("legacy backup imports and unsafe or oversized inputs leave data unchanged: \(legacyRestored && refused && unchanged)")
                    let orphan = library.addSpace()
                    orphan.websiteProfileID = UUID()
                    let orphanRejected: Bool
                    do { _ = try browser.allSpacesBackupData(); orphanRejected = false } catch { orphanRejected = true }
                    orphan.websiteProfileID = nil
                    library.deleteSpace(orphan)
                    note("backup refuses to silently omit a Space with an unknown profile: \(orphanRejected)")
                } catch { note("all-Spaces backup audit error: \(error)") }
            }
        }
        if ProcessInfo.processInfo.environment["ARK_HANDOFF_CHECK"] == "1" {
            let existing = browser.newTab(url: nil)
            let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
            activity.webpageURL = URL(string: "https://example.com/ark-handoff-audit")!
            let handled = delegate.application(NSApp, continue: activity) { _ in }
            await pause(0.5)
            let kept = browser.currentSpace.allTabs.contains { $0 === existing }
            let opened = browser.currentSpace.allTabs.contains { $0.url == activity.webpageURL }
            let invalid = NSUserActivity(activityType: "ark.invalid")
            let rejected = !delegate.application(NSApp, continue: invalid) { _ in }
            note("webpage handoff keeps existing tabs and rejects unrelated activity: \(handled && kept && opened && rejected)")
        }
        if ProcessInfo.processInfo.environment["ARK_AGENT_STAGE_CHECK"] == "1" {
            let stage = AgentStage()
            let view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
            stage.host(view)
            let stageWindow = view.window
            stageWindow?.setFrameOrigin(NSPoint(x: 100, y: 100))
            await pause(0.2)
            note("agent stage returns offscreen after moving: \(stageWindow?.frame.origin == NSPoint(x: -40_000, y: -40_000))")
            view.removeFromSuperview()
            await pause(0.2)
            note("empty agent stage is hidden: \(stageWindow?.isVisible == false)")
        }
        if ProcessInfo.processInfo.environment["ARK_REDIRECT_CHECK"] == "1" {
            let fieldSource = URL(string: "http://localhost:48191/redirect-command-field")!
            browser.showCommandBar(.newTab)
            await pause(0.8)
            let editor = window.firstResponder as? NSTextView
            editor?.insertText(fieldSource.absoluteString, replacementRange: NSRange(location: 0, length: (editor?.string as NSString?)?.length ?? 0))
            await pause(0.8)
            if let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                            windowNumber: window.windowNumber, context: nil, characters: "\r",
                                            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) {
                NSApp.sendEvent(enter)
            }
            for _ in 0..<50 where browser.currentTab?.url?.host() != "127.0.0.1" || browser.currentTab?.isLoading == true { await pause(0.1) }
            await pause(0.5)
            let fieldVisits = await browser.library.profileHistory.store(for: nil).recentVisits(forHost: "localhost", limit: 20)
            note("command field Return records typed redirect: \(editor != nil && browser.commandBar == nil && browser.currentTab?.url?.host() == "127.0.0.1" && fieldVisits.contains { $0.url == fieldSource })")
            if let fieldTab = browser.currentTab { browser.close(fieldTab) }
            let source = URL(string: "http://localhost:48191/redirect-typed")!
            browser.perform(.open(source), mode: .newTab, rememberTypedAddress: true)
            let tab = browser.currentTab
            for _ in 0..<50 where tab?.url?.host() != "127.0.0.1" || tab?.isLoading == true { await pause(0.1) }
            await pause(0.5)
            let profileID = tab.flatMap { browser.library.space(containing: $0)?.websiteProfileID }
            let history = browser.library.profileHistory.store(for: profileID)
            let visits = await history.recentVisits(forHost: "localhost", limit: 20)
            note("typed cross-host redirect retains original address: \(tab?.url?.host() == "127.0.0.1" && visits.contains { $0.url == source })")
            if let tab { browser.close(tab) }
            let suggestions = await browser.suggest.localResults(for: "redirect-typed", lastEditWasInsertion: true, includeRemote: false)
            note("typed redirect appears in local address suggestions: \(suggestions.local.contains { $0.action == .open(source) })")
            let previousCleanLinks = browser.settings.cleanLinks
            browser.settings.cleanLinks = true
            let trackedSource = URL(string: "http://localhost:48191/redirect-tracked?utm_source=audit")!
            let cleanedSource = URL(string: "http://localhost:48191/redirect-tracked")!
            browser.perform(.open(trackedSource), mode: .newTab, rememberTypedAddress: true)
            let cleanTab = browser.currentTab
            for _ in 0..<50 where cleanTab?.url?.host() != "127.0.0.1" || cleanTab?.isLoading == true { await pause(0.1) }
            await pause(0.5)
            let cleanVisits = await browser.library.profileHistory.store(for: nil).recentVisits(forHost: "localhost", limit: 20)
            note("typed redirect history respects link cleaning: \(cleanTab?.url?.host() == "127.0.0.1" && cleanVisits.contains { $0.url == cleanedSource } && !cleanVisits.contains { $0.url == trackedSource })")
            if let cleanTab { browser.close(cleanTab) }
            browser.settings.cleanLinks = previousCleanLinks
            if let profile = WebsiteProfile(name: "Redirect audit") {
                browser.library.settings.websiteProfiles.append(profile)
                let profileSpace = browser.library.addSpace()
                browser.library.assignWebsiteProfile(profile.id, to: profileSpace)
                let namedSource = URL(string: "http://localhost:48191/redirect-named")!
                let namedTab = browser.newTab(url: namedSource, in: profileSpace)
                browser.library.controller(for: namedTab).rememberTypedAddress(namedSource)
                for _ in 0..<50 where namedTab.url?.host() != "127.0.0.1" || namedTab.isLoading { await pause(0.1) }
                await pause(0.5)
                let namedVisits = await browser.library.profileHistory.store(for: profile.id).recentVisits(forHost: "localhost", limit: 20)
                let defaultVisits = await browser.library.profileHistory.store(for: nil).recentVisits(forHost: "localhost", limit: 20)
                note("typed redirect stays in its named profile: \(namedVisits.contains { $0.url == namedSource } && !defaultVisits.contains { $0.url == namedSource })")
                browser.library.close(namedTab)
                browser.library.deleteSpace(profileSpace)
                browser.library.settings.websiteProfiles.removeAll { $0.id == profile.id }
                try? await WKWebsiteDataStore.remove(forIdentifier: profile.id)
            }
            let privateSource = URL(string: "http://localhost:48191/redirect-private")!
            let privateTab = browser.newTab(url: privateSource, isPrivate: true)
            browser.library.controller(for: privateTab).rememberTypedAddress(privateSource)
            for _ in 0..<50 where privateTab.url?.host() != "127.0.0.1" || privateTab.isLoading { await pause(0.1) }
            await pause(0.5)
            let afterPrivate = await browser.library.profileHistory.store(for: nil).recentVisits(forHost: "localhost", limit: 20)
            note("private typed redirect is not recorded in default history: \(!afterPrivate.contains { $0.url == privateSource })")
            browser.library.close(privateTab)
            let agentSource = URL(string: "http://localhost:48191/redirect-agent")!
            let agentTab = browser.newTab(url: agentSource, in: browser.library.agents.agentSpace, select: false)
            browser.library.controller(for: agentTab).rememberTypedAddress(agentSource)
            for _ in 0..<50 where agentTab.url?.host() != "127.0.0.1" || agentTab.isLoading { await pause(0.1) }
            await pause(0.5)
            let afterAgent = await browser.library.profileHistory.store(for: nil).recentVisits(forHost: "localhost", limit: 20)
            note("agent typed redirect source is not recorded: \(agentTab.url?.host() == "127.0.0.1" && !afterAgent.contains { $0.url == agentSource })")
            browser.library.close(agentTab)
            // Simulate the navigation decision separately from the page load so this check
            // covers the guard even when the loopback server responds immediately.
            let superseded = URL(string: "http://localhost:48191/superseded-typed")!
            let destination = URL(string: "http://127.0.0.1:48191/destination")!
            let nextTab = browser.newTab(url: nil)
            let nextController = browser.library.controller(for: nextTab)
            nextController.rememberTypedAddress(superseded)
            _ = await nextController.page(nextController.page, decide: NavigationRequest(
                url: destination, kind: .link, isMainFrame: true, method: "GET"))
            nextController.page.load(destination)
            for _ in 0..<50 where nextTab.url?.host() != "127.0.0.1" || nextTab.isLoading { await pause(0.1) }
            await pause(0.5)
            let afterLink = await browser.library.profileHistory.store(for: nil).recentVisits(forHost: "localhost", limit: 20)
            note("superseding link clears typed redirect source: \(nextTab.url?.host() == "127.0.0.1" && !afterLink.contains { $0.url == superseded })")
            let stopped = URL(string: "http://localhost:48191/stopped-typed")!
            nextController.rememberTypedAddress(stopped)
            browser.stopLoading()
            let afterStopURL = URL(string: "http://127.0.0.1:48191/destination?after-stop")!
            nextController.page.load(afterStopURL)
            for _ in 0..<50 where nextTab.url != afterStopURL || nextTab.isLoading { await pause(0.1) }
            await pause(0.5)
            let afterStop = await browser.library.profileHistory.store(for: nil).recentVisits(forHost: "localhost", limit: 20)
            note("stop clears typed redirect source: \(nextTab.url == afterStopURL && !afterStop.contains { $0.url == stopped })")
            browser.library.close(nextTab)
            let slowSource = URL(string: "http://localhost:48191/slow-redirect")!
            browser.perform(.open(slowSource), mode: .newTab, rememberTypedAddress: true)
            let slowTab = browser.currentTab
            for _ in 0..<30 where slowTab?.isLoading != true { await pause(0.1) }
            let wasLoading = slowTab?.isLoading == true
            browser.stopLoading()
            let afterCancelURL = URL(string: "http://127.0.0.1:48191/destination?after-cancel")!
            if let slowTab { browser.library.controller(for: slowTab).page.load(afterCancelURL) }
            for _ in 0..<50 where slowTab?.url != afterCancelURL || slowTab?.isLoading == true { await pause(0.1) }
            await pause(2.5)
            let afterCancel = await browser.library.profileHistory.store(for: nil).recentVisits(forHost: "localhost", limit: 20)
            note("stopped in-flight redirect stays out of history: \(wasLoading && slowTab?.url == afterCancelURL && !afterCancel.contains { $0.url == slowSource })")
            let scriptSource = URL(string: "http://localhost:48191/slow-redirect-script")!
            let scriptDestination = URL(string: "http://127.0.0.1:48191/destination?script-navigation")!
            browser.perform(.open(scriptSource), mode: .editCurrent, rememberTypedAddress: true)
            for _ in 0..<30 where slowTab?.isLoading != true { await pause(0.1) }
            let scriptWasLoading = slowTab?.isLoading == true
            let scriptRan = (try? await slowTab.flatMap { browser.library.existingController(for: $0) }?.page.evaluate(
                "location.href = 'http://127.0.0.1:48191/destination?script-navigation'; return true;", inWorld: "page") as? Bool) == true
            for _ in 0..<50 where slowTab?.url != scriptDestination || slowTab?.isLoading == true { await pause(0.1) }
            await pause(2.5)
            let afterScript = await browser.library.profileHistory.store(for: nil).recentVisits(forHost: "localhost", limit: 20)
            note("script navigation supersedes in-flight typed redirect: \(scriptWasLoading && scriptRan && slowTab?.url == scriptDestination && !afterScript.contains { $0.url == scriptSource }) (loading: \(scriptWasLoading), script: \(scriptRan), destination: \(slowTab?.url == scriptDestination), recorded: \(afterScript.contains { $0.url == scriptSource }))")
            if let slowTab { browser.close(slowTab) }
        }
        let exportSpace = browser.library.addSpace()
        exportSpace.name = "Audit & Space"
        let exportPin = BrowserTab(url: URL(string: "https://example.com/pin?a=1&b=2")!, isPinned: true)
        exportSpace.pinned.append(exportPin)
        if let folder = exportSpace.addPinFolder(named: "Nested <Pins>") { exportSpace.setPinFolder(folder.id, for: exportPin) }
        let exportToday = BrowserTab(url: URL(string: "https://example.com/open")!)
        let unsafeTab = BrowserTab(url: URL(string: "https://user:secret@example.com/private")!)
        let privateTab = BrowserTab(url: URL(string: "https://example.com/private-fixture")!, isPrivate: true)
        exportSpace.today.append(contentsOf: [exportToday, unsafeTab, privateTab])
        let originalFavorites = browser.library.favoritesByProfile
        let originalProfiles = browser.library.settings.websiteProfiles
        let firstProfile = WebsiteProfile(name: "Work & Projects")!
        let secondProfile = WebsiteProfile(name: "Personal")!
        browser.library.settings.websiteProfiles = [firstProfile, secondProfile]
        browser.library.favoritesByProfile[firstProfile.id.uuidString] = [
            Favorite(url: URL(string: "https://work.example/project")!, title: "Work only", order: 0)
        ]
        browser.library.favoritesByProfile[secondProfile.id.uuidString] = [
            Favorite(url: URL(string: "https://personal.example/home")!, title: "Personal only", order: 0)
        ]
        browser.library.favoritesByProfile[FavoriteProfileKey.default] = [
            Favorite(url: URL(string: "https://example.com/favorite")!, title: "Favorite & test", order: 0),
            Favorite(url: URL(string: "https://user:secret@example.com/favorite")!, title: "Unsafe", order: 1)
        ]
        let bookmarks = browser.allSpacesBookmarksHTML()
        browser.library.favoritesByProfile = originalFavorites
        browser.library.settings.websiteProfiles = originalProfiles
        let workSection = bookmarks.components(separatedBy: "<DT><H3>Favorites (Work &amp; Projects)</H3>").dropFirst().first?.components(separatedBy: "</DL><p>").first ?? ""
        let personalSection = bookmarks.components(separatedBy: "<DT><H3>Favorites (Personal)</H3>").dropFirst().first?.components(separatedBy: "</DL><p>").first ?? ""
        note("All-Spaces export keeps named-profile favorites separate: \(workSection.contains("work.example/project") && !workSection.contains("personal.example") && personalSection.contains("personal.example/home") && !personalSection.contains("work.example"))")
        let checks = [bookmarks.contains("Audit &amp; Space"), bookmarks.contains("Nested &lt;Pins&gt;"),
                      bookmarks.contains("pin?a=1&amp;b=2"), bookmarks.contains("https://example.com/open"),
                      !bookmarks.contains("user:secret"), !bookmarks.contains("private-fixture"),
                      bookmarks.contains("Favorites (Default)"), bookmarks.contains("Favorite &amp; test")]
        note("All-Spaces bookmarks preserve folders and exclude private links: \(checks.allSatisfy { $0 }) (checks: \(checks))")
        browser.library.deleteSpace(exportSpace)
        let closePreview = browser.library.showLinkPreview(nil)
        if let webView = closePreview.controller.page.view as? WKWebView, let uiDelegate = webView.uiDelegate {
            uiDelegate.webViewDidClose?(webView)
            await pause(0.2)
            note("WebKit close callback removed Link Preview without creating a tab: \(browser.library.linkWindows[closePreview.tab.id] == nil && browser.library.space(containing: closePreview.tab) == nil)")
        } else {
            note("WebKit close callback fixture missing Link Preview delegate")
            closePreview.close()
        }
        let parent = browser.library.showLinkPreview(nil)
        if let webView = parent.controller.page.view as? WKWebView {
            webView.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
            webView.loadHTMLString("<!doctype html><title>Popup opener</title>", baseURL: nil)
            await pause(0.5)
            let existing = Set(browser.library.linkWindows.keys)
            _ = try? await webView.evaluateJavaScript("window.open('about:blank', '_blank');")
            await pause(0.5)
            if let child = browser.library.linkWindows.first(where: { !existing.contains($0.key) })?.value,
               let childView = child.controller.page.view as? WKWebView {
                _ = try? await childView.evaluateJavaScript("window.close();")
                await pause(0.5)
                note("script-opened Link Preview closed itself without closing its opener: \(browser.library.linkWindows[child.tab.id] == nil && browser.library.linkWindows[parent.tab.id] != nil)")
                browser.library.linkWindows[child.tab.id]?.close()
            } else {
                note("script-opened Link Preview fixture did not create a popup")
            }
        }
        parent.close()
        let glanceURL = URL(string: "https://glance-fixture.invalid/")!
        browser.openGlance(glanceURL, profile: .standard)
        if let glance = browser.glance {
            let request = Task { @MainActor in await glance.page(glance.page, requestPermission: .screen, host: "glance-fixture.invalid") }
            await pause(0.1)
            let queued = browser.activePrompt?.tabID == glance.id
            browser.closeGlance()
            let approved = await request.value
            note("closing Glance cancels its pending screen permission: \(queued && !approved && browser.activePrompt == nil)")
        }
        browser.openGlance(glanceURL, profile: .standard)
        if let glance = browser.glance {
            let request = Task { @MainActor in await glance.page(glance.page, requestPermission: .screen, host: "glance-fixture.invalid") }
            await pause(0.1)
            let queued = browser.activePrompt?.tabID == glance.id
            glance.page(glance.page, didCommit: glanceURL)
            let approved = await request.value
            note("navigating Glance cancels its pending screen permission: \(queued && !approved && browser.activePrompt == nil)")
            browser.closeGlance()
        }
        browser.openGlance(glanceURL, profile: browser.library.browsingProfile(in: browser.currentSpace))
        if let glance = browser.glance {
            glance.page.loadHTML("<!doctype html><title>Glance fixture</title>", baseURL: glanceURL)
            for _ in 0..<30 where glance.loadedURL != glanceURL || glance.page.state.isLoading { await pause(0.1) }
            let request = Task { @MainActor in await glance.page(glance.page, requestPermission: .screen, host: "glance-fixture.invalid") }
            await pause(0.1)
            let queued = browser.activePrompt?.tabID == glance.id
            let originalPage = glance.page
            browser.expandGlance()
            let approved = await request.value
            let kept = browser.currentController?.page === originalPage
            note("promoting Glance cancels its pending screen permission and keeps its page: \(queued && !approved && browser.activePrompt == nil && kept) (queued: \(queued), approved: \(approved), prompt cleared: \(browser.activePrompt == nil), kept: \(kept), loaded: \(glance.loadedURL == glanceURL))")
            if let promoted = browser.currentTab { browser.close(promoted) }
        }
        browser.settings.blockContent = true
        SpaceRouter.shared.isEnabled = true
        let pageURL = URL(string: "https://reference.ark.local/design")!
        let noteHTML = "<!doctype html><meta charset='utf-8'><title>Design reference</title><body style='margin:0;background:#202126;color:#e9e9eb'><main style='font: 24px -apple-system; max-width: 720px; margin: 12vh auto'><h1 style='color:#202126'>Collect design references</h1><p>A page-bound note stays attached to its source.</p></main></body>"
        let noteTab = browser.newTab(url: pageURL)
        browser.select(noteTab)
        browser.library.existingController(for: noteTab)?.page.loadHTML(noteHTML, baseURL: pageURL)
        await pause(0.5)
        if let view = browser.currentController?.page.view as? WKWebView {
            view.loadHTMLString("""
                <!doctype html><style>body{margin:0}.related-card{height:60px;background:#d9e7f5}</style>
                <div class="related-card">First</div><div class="related-card">Second</div><div class="related-card">Third</div>
                """, baseURL: pageURL)
            await pause(0.5)
            let previousMouseMoves = window.acceptsMouseMovedEvents
            if let picker = browser.selectSiteElementToHide(),
               let move = NSEvent.mouseEvent(with: .mouseMoved, location: picker.convert(NSPoint(x: 30, y: 30), to: nil),
                                             modifierFlags: [.option], timestamp: 0, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
                NSApp.postEvent(move, atStart: false)
                await pause(0.5)
                let value = picker.accessibilityValue() as? String
                note("Boost Option-hover shows three related elements: \(value == "Hide 3 related elements") (value: \(value ?? "nil"))")
                saveVisible("boost-related-count", in: window)
                let location = picker.convert(NSPoint(x: 30, y: 30), to: nil)
                if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [.option],
                                                 timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                 eventNumber: 1, clickCount: 1, pressure: 1),
                   let up = NSEvent.mouseEvent(with: .leftMouseUp, location: location, modifierFlags: [.option],
                                               timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                               eventNumber: 2, clickCount: 1, pressure: 0) {
                    NSApp.postEvent(down, atStart: false)
                    NSApp.postEvent(up, atStart: false)
                    await pause(0.8)
                    let hidden = (try? await view.evaluateJavaScript("(() => { const e = [...document.querySelectorAll('.related-card')]; return e.length === 3 && e.every(x => getComputedStyle(x).display === 'none'); })()") as? Bool) == true
                    try? browser.restoreSiteElement("div.related-card", for: "reference.ark.local")
                    await pause(0.5)
                    let restored = (try? await view.evaluateJavaScript("(() => { const e = [...document.querySelectorAll('.related-card')]; return e.length === 3 && e.every(x => getComputedStyle(x).display !== 'none'); })()") as? Bool) == true
                    note("Boost Option-click hides and restores the three previewed elements: \(hidden && restored)")
                } else {
                    picker.cancelOperation(nil)
                    note("Boost Option-click fixture could not create events")
                }
                note("Boost picker restores mouse-move setting on dismissal: \(window.acceptsMouseMovedEvents == previousMouseMoves)")
            } else {
                note("Boost Option-hover fixture could not open picker")
            }
            view.loadHTMLString(noteHTML, baseURL: pageURL)
            await pause(0.5)
        }
        browser.library.margin.add(MarginNote(url: pageURL, pageTitle: "Design reference",
                                              anchor: .init(quote: "Collect design references"),
                                              body: "Keep this reference with the source page."))
        browser.showPanel("notes")
        await pause(0.6)
        saveVisible("notes-panel", in: window)
        browser.panel = nil
        let syncFolder = directory.appending(path: "sync-fixture", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: syncFolder, withIntermediateDirectories: true)
            try browser.library.syncCoordinator.selectFolder(syncFolder)
            browser.library.syncCoordinator.setOptions(.init(today: .otherDevices))
            await browser.library.syncNow()
            note("sync settings fixture: folder selected, state \(browser.library.syncCoordinator.state)")

            let peer = BrowserSyncCoordinator(configurationURL: directory.appending(path: "peer-sync.json"))
            try peer.selectFolder(syncFolder)
            peer.setSharingOpenTabs(true)
            let remoteTab = BrowserTab(url: URL(string: "https://tabs.ark.local/review")!, title: "Remote review")
            let currentRecords = browser.library.regularSpaces.map(\.record)
            let remoteSpaces = currentRecords.map { source -> SpaceRecord in
                guard source.id == browser.currentSpace.id else { return source }
                var space = source
                space.today = [remoteTab.record]
                return space
            }
            let peerSnapshot = BrowserSnapshot(
                spaces: remoteSpaces, selectedSpaceID: browser.currentSpace.id,
                favorites: browser.library.favorites(for: nil), archive: browser.library.archive.map(\.record),
                settings: browser.library.settings, saved: nil,
                profileFavorites: browser.library.favoritesByProfile
            )
            _ = await peer.synchronize(peerSnapshot)
            await browser.library.syncNow()
            let received = browser.library.syncCoordinator.otherDevices.contains { device in
                device.spaces.contains { space in
                    space.id == browser.currentSpace.id && space.tabs.contains { $0.url == remoteTab.url }
                }
            }
            await browser.library.syncNow()
            let retained = browser.library.syncCoordinator.otherDevices.contains { device in
                device.spaces.contains { space in space.tabs.contains { $0.url == remoteTab.url } }
            }
            peer.setSharingOpenTabs(false)
            _ = await peer.synchronize(peerSnapshot)
            await browser.library.syncNow()
            let withdrawn = !browser.library.syncCoordinator.otherDevices.contains { device in
                device.spaces.contains { space in space.tabs.contains { $0.url == remoteTab.url } }
            }
            note("shared-folder tab index arrived, survived another device sync, and cleared on opt-out: \(received && retained && withdrawn)")

            if let profile = WebsiteProfile(name: "Sync profile fixture") {
                let library = browser.library
                let space = browser.currentSpace
                let original = library.controller(for: noteTab)
                var remote = peerSnapshot
                remote.spaces = library.regularSpaces.map(\.record).map { record in
                    var updated = record
                    if updated.id == space.id { updated.websiteProfileID = profile.id }
                    return updated
                }
                var remoteSettings = library.settings
                remoteSettings.websiteProfiles.append(profile)
                remote.settings = remoteSettings
                _ = await peer.synchronize(remote)
                await library.syncNow()
                await pause(0.5)
                let replacement = library.controller(for: noteTab)
                let store = (replacement.page.view as? WKWebView)?.configuration.websiteDataStore
                note("remote profile sync replaced the WebView and selected the named store: \(space.websiteProfileID == profile.id && replacement !== original && store?.identifier == profile.id && noteTab.interactionState == nil)")

                let destination = library.addSpace()
                library.togglePinned(noteTab)
                await library.syncNow()
                var moved = BrowserSnapshot(spaces: library.regularSpaces.map(\.record), selectedSpaceID: space.id,
                                            favorites: library.favorites(for: nil), archive: library.archive.map(\.record),
                                            settings: library.settings, saved: nil, profileFavorites: library.favoritesByProfile)
                _ = await peer.synchronize(moved)
                if let sourceIndex = moved.spaces.firstIndex(where: { $0.id == space.id }),
                   let targetIndex = moved.spaces.firstIndex(where: { $0.id == destination.id }),
                   let pinIndex = moved.spaces[sourceIndex].pinned.firstIndex(where: { $0.id == noteTab.id }) {
                    let pin = moved.spaces[sourceIndex].pinned.remove(at: pinIndex)
                    moved.spaces[targetIndex].pinned.append(pin)
                    _ = await peer.synchronize(moved)
                    await library.syncNow()
                    await pause(0.5)
                    let movedPage = library.controller(for: noteTab)
                    let movedStore = (movedPage.page.view as? WKWebView)?.configuration.websiteDataStore
                    note("remote pin move replaced the page across Space profiles: \(library.space(containing: noteTab)?.id == destination.id && movedPage !== replacement && movedStore?.identifier == nil && noteTab.interactionState == nil)")
                } else {
                    note("remote pin move fixture could not prepare its Spaces")
                }
            }
        } catch {
            note("sync settings fixture failed: \(error.localizedDescription)")
        }
        for (pane, file) in [("spaces", "shared-collections"), ("routing", "space-routing"), ("shortcuts", "custom-shortcuts"), ("privacy", "ad-blocker"), ("tabs", "idle-page-unloading"), ("sync", "sync-settings")] {
            // Host the real settings view directly: the Settings scene may not
            // have a registered open action during a standalone Debug launch.
            defaults.set(pane, forKey: "settingsTab")
            let settings = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 620),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: false)
            settings.title = SettingsView.panes.first { $0.id == pane }?.title ?? pane
            settings.contentView = NSHostingView(rootView: SettingsView()
                .environment(browser.library).environment(delegate.updates))
            SnapshotTourWindows.retained.append(settings)
            settings.center()
            settings.makeKeyAndOrderFront(nil)
            await pause(0.8)
            saveVisible(file, in: settings)
            settings.contentView = NSView(frame: settings.contentView?.bounds ?? .zero)
            settings.orderOut(nil)
        }
    }

    private func nestedSplitPreview(_ browser: Browser, window: NSWindow, url: URL) async {
        func waitForSites(_ expected: Int) async -> Bool {
            for _ in 0..<80 {
                if let split = browser.activeSplit, let tabs = browser.splitMembers(of: split, in: browser.currentSpace),
                   tabs.count == expected, tabs.allSatisfy({ tab in
                       guard let view = browser.library.existingController(for: tab)?.page.view as? WKWebView else { return false }
                       return view.window === window && view.url?.host == url.host && !view.isLoading && view.title?.isEmpty == false
                   }) {
                    window.displayIfNeeded()
                    await pause(0.4)
                    return true
                }
                await pause(0.25)
            }
            return false
        }
        let first = browser.newTab(url: url.appending(queryItems: [URLQueryItem(name: "pane", value: "1")]))
        func add(_ axis: TabSplit.Axis, beside tab: BrowserTab) -> BrowserTab? {
            browser.addBlankSplitPane(on: axis, beside: tab)
            guard let new = browser.currentTab, new.id != tab.id, new.url == nil else { return nil }
            browser.commandBar = nil
            let count = browser.activeSplit?.tabs.count ?? 1
            browser.navigate(to: url.appending(queryItems: [URLQueryItem(name: "pane", value: String(count))]), replacing: true, source: .link)
            return new
        }
        guard let middle = add(.sideBySide, beside: first),
              let last = add(.sideBySide, beside: middle),
              add(.stacked, beside: first) != nil else { note("failed to split selected pane"); return }
        browser.equaliseSplit()
        guard await waitForSites(4), browser.activeSplit?.layout.dimensions.columns == 3,
              browser.activeSplit?.layout.dimensions.rows == 2 else { note("mixed split failed to mount"); return }
        let paneActions: [ShortcutAction] = [.focusSplitPane1, .focusSplitPane2, .focusSplitPane3, .focusSplitPane4]
        let paneCodes: [UInt16] = [18, 19, 20, 21]
        let paneKeys = ["1", "2", "3", "4"]
        if let paneIDs = browser.activeSplit?.tabs, paneIDs.count == 4,
           zip(paneActions, paneKeys).allSatisfy({ Shortcuts.shared.keys(for: $0.0).contains(KeyCombo($0.1, [.control, .shift])) }) {
            func send(_ code: UInt16, _ key: String) async {
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .shift],
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, characters: key, charactersIgnoringModifiers: key,
                                                isARepeat: false, keyCode: code) {
                    NSApp.postEvent(event, atStart: true)
                    await pause(0.2)
                }
            }
            var direct = true
            for index in 0..<4 {
                await send(paneCodes[index], paneKeys[index])
                direct = direct && browser.currentTab?.id == paneIDs[index]
            }
            await send(33, "[")
            let previous = browser.currentTab?.id == paneIDs[2]
            await send(30, "]")
            let next = browser.currentTab?.id == paneIDs[3]
            note("Split keyboard shortcuts select panes 1–4 and adjacent panes: \(direct && previous && next)")
            browser.run(command: ShortcutAction.focusSplitPane1.rawValue)
            note("Split pane command selects its pane: \(browser.currentTab?.id == paneIDs[0])")
        } else {
            note("Split shortcut check skipped: a default shortcut is customized or the split is unavailable")
        }
        saveVisible("split-view-nested", in: window)
        guard add(.stacked, beside: middle) != nil, add(.stacked, beside: last) != nil,
              let full = browser.activeSplit, full.tabs.count == 6 else { note("six-pane split failed"); return }
        guard await waitForSites(6), let tabs = browser.splitMembers(of: full, in: browser.currentSpace),
              tabs.allSatisfy({ !browser.canSplitPane($0, on: .sideBySide) && !browser.canSplitPane($0, on: .stacked) })
        else { note("six-pane mount or limit failed"); return }
        saveVisible("split-view-six-sites", in: window)
        note("verified mixed split, six mounted pages, and both directional limits")
    }

    private func splitPreview(_ browser: Browser, window: NSWindow, partnerURL: URL) async {
        guard let first = browser.currentTab, let second = browser.splitCandidates.first(where: { $0.url == partnerURL }) else {
            note("split candidates missing")
            return
        }
        browser.splitWith(second)
        await pause(1)
        guard browser.visibleTabIDs == [first.id, second.id],
              browser.library.window(showing: second) === browser,
              browser.library.existingController(for: first)?.page.view.window === window,
              browser.library.existingController(for: second)?.page.view.window === window else {
            note("split did not mount both panes")
            browser.separateSplit()
            return
        }
        if let secondView = browser.library.existingController(for: second)?.page.view,
           let click = NSEvent.mouseEvent(with: .leftMouseDown,
                                          location: secondView.convert(NSPoint(x: 30, y: 30), to: nil),
                                          modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                          context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
            PageHost.focusClickedPane(click)
        }
        browser.resizeSplit(to: 0.58)
        guard browser.currentTab === second, browser.activeSplit?.focused == second.id else {
            note("split pane did not receive focus")
            browser.separateSplit()
            browser.select(first)
            return
        }
        await saveSplitPreview("split-view", browser: browser, window: window, first: first, second: second)
        browser.setSplitAxis(.stacked)
        await saveSplitPreview("split-view-stacked", browser: browser, window: window, first: first, second: second)
        if let data = try? JSONEncoder().encode(browser.splitBySpace),
           (try? JSONDecoder().decode([UUID: SpaceSplitGroups].self, from: data)) == browser.splitBySpace {
            note("split width, axis, membership, and focus round-tripped")
        }
        let originalLayout = browser.activeSplit?.layout
        browser.moveSplitPane(second, by: -1)
        let moved = browser.activeSplit?.tabs == [second.id, first.id]
            && browser.activeSplit?.layout == originalLayout?.reversed()
        browser.moveSplitPane(second, by: 1)
        note("split pane reorder preserves its share: \(moved && browser.activeSplit?.tabs == [first.id, second.id])")
        let removable = browser.newTab(url: partnerURL, in: browser.currentSpace, select: false)
        browser.addToSplit(removable)
        browser.removeSplitPane(removable)
        note("removing a split pane keeps its tab and other panes: \(browser.activeSplit?.tabs == [first.id, second.id] && browser.currentSpace.allTabs.contains { $0 === removable })")
        browser.close(removable)
        let oldActivity = first.lastActive
        first.lastActive = .distantPast
        browser.library.archiveStaleTabs()
        if browser.visibleTabIDs.contains(first.id) { note("unfocused pane protected from archive") }
        first.lastActive = oldActivity
        let partner = browser.newTab(url: partnerURL, in: browser.currentSpace, select: false)
        await pause(0.7)
        browser.select(partner)
        if browser.activeSplit == nil, browser.visibleTabIDs == [partner.id] {
            browser.select(second)
            if browser.visibleTabIDs == [first.id, second.id] { note("selecting a split tab reopened its pair") }
        }
        browser.splitWith(partner)
        browser.focusSplitPane(partner)
        browser.close(partner)
        if browser.activeSplit == nil, browser.currentTab === second { note("closing a split pane kept its partner") }
        browser.select(first)
    }

    private func saveSplitPreview(_ name: String, browser: Browser, window: NSWindow,
                                  first: BrowserTab, second: BrowserTab) async {
        await pause(0.8)
        for tab in [first, second] {
            if let page = browser.library.existingController(for: tab)?.page, let image = await page.snapshot() {
                note("\(name), \(tab.displayTitle): \(image.width)×\(image.height) viewport")
            }
        }
        window.displayIfNeeded()
        await pause(0.5)
        saveVisible(name, in: window)
    }

    private func baselinePreviews(_ browser: Browser, window: NSWindow, atlas: BrowserTab, otherPage: URL) async {
        browser.togglePinned(atlas)
        await pause(0.7)
        saveVisible("pinned-tab", in: window)
        browser.openGlance(otherPage, profile: .standard)
        await pause(1)
        saveVisible("glance-link-preview", in: window)
        browser.closeGlance()
        await pause(0.4)
        let stale = browser.newTab(url: otherPage, select: false)
        stale.title = "Survey Checklist"
        stale.lastActive = .now.addingTimeInterval(-(browser.settings.archiveAfterHours + 24) * 3_600)
        browser.library.archiveStaleTabs()
        guard browser.archive.contains(where: { $0.id == stale.id }) else { note("fixture tab was not archived"); return }
        browser.showPanel("archive")
        await pause(0.7)
        saveVisible("auto-archive", in: window.attachedSheet ?? window)
        browser.panel = nil
        await pause(0.7)
        browser.openLibrary()
        await pause(0.7)
        saveVisible("extension-library", in: window)
    }

    private func commandPreview(_ browser: Browser, query: String, file: String) async {
        browser.commandBar = nil
        await pause(0.4)
        browser.showCommandBar(.commands)
        await pause(0.5)
        if let editor = browser.nsWindow?.firstResponder as? NSTextView {
            editor.insertText(query, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        }
        await pause(0.45)
        if let window = browser.nsWindow { saveVisible(file, in: window) }
    }

    private func saveVisible(_ name: String, in window: NSWindow) {
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        let target = directory.appending(path: "\(name).png")
        capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), target.path]
        if (try? capture.run()) != nil {
            capture.waitUntilExit()
            if capture.terminationStatus == 0 { return }
        }
        save(name, in: window)
    }

    private func checkSessionSync(_ browser: Browser) async {
        let library = browser.library
        let space = browser.currentSpace
        do {
            let folder = directory.appending(path: "shared")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let peer = BrowserSyncCoordinator(configurationURL: directory.appending(path: "peer.json"))
            var options = BrowserSyncOptions()
            options.history = true
            for client in [library.syncCoordinator, peer] {
                try client.selectFolder(folder)
                client.setOptions(options)
            }
            let tabs = ["First", "Second", "Third", "Archive"].map { title in
                BrowserTab(url: URL(string: "https://\(title.lowercased()).example/"), title: title).record
            }
            var record = space.record
            record.today = Array(tabs.prefix(3))
            let ids = record.today.map(\.id)
            let layout = BrowserSyncSplit(tabs: ids, dividers: [.init(leftCount: 1, stacked: false, fraction: 0.4),
                                                               .init(leftCount: 1, stacked: true, fraction: 0.6)])
            var archived = tabs[3]
            archived.archiveInfo = TabArchiveInfo(date: .now, automatic: false, spaceID: space.id)
            var remote = BrowserSnapshot(spaces: [record], selectedSpaceID: space.id, favorites: [],
                                         archive: [archived], settings: library.settings, saved: [])
            remote.syncLayouts = [space.id: [layout]]
            _ = await peer.synchronize(remote, activeTabs: [tabs[0].id])
            await library.syncNow()
            let arrived = ids.allSatisfy { id in browser.today(in: space).contains { $0.id == id } }
            let splitMatch = browser.splits(in: space).contains { $0.syncLayout == layout }
            let protected = library.syncCoordinator.protectsFromArchive(ids[0], now: .now)
            note("Today arrived \(arrived), split matched \(splitMatch), active pane protected \(protected)")
            let stale = BrowserTab(url: URL(string: "https://stale.example/"), title: "Stale")
            let expired = Date.now.addingTimeInterval(-48 * 3600)
            stale.lastActive = expired
            stale.archiveTimerStartedAt = expired
            space.today.append(stale)
            for tab in space.today where ids.contains(tab.id) {
                tab.lastActive = expired
                tab.archiveTimerStartedAt = expired
            }
            library.archiveStaleTabs()
            let swept = library.archive.contains { $0.id == stale.id }
                && Set(space.today.map(\.id)).isSuperset(of: ids)
            note("Archived stale tab and kept active split \(swept)")
            library.archive.removeAll { $0.id == stale.id }
            browser.showPanel("archive")
            await pause(0.5)
            if let window = browser.nsWindow { saveVisible("sync-archive", in: window) }
            guard let tab = library.archive.first(where: { $0.id == archived.id }) else {
                note("FAIL missing archive")
                return
            }
            library.takeFromArchive(tab, into: space, for: browser)
            await library.syncNow()
            let returned = await peer.synchronize(remote)
            let restored = returned?.archive.isEmpty == true &&
                returned?.spaces.first(where: { $0.id == space.id })?.today.first?.id == tab.id
            note("Archive restored on peer \(restored)")
            let independent = await checkIndependentTabs(library, peer: peer, snapshot: returned ?? remote, space: space)
            note(arrived && splitMatch && protected && swept && restored && independent ? "PASS" : "FAIL")
        } catch { note("FAIL \(error.localizedDescription)") }
    }

    private func checkIndependentTabs(_ library: Library, peer: BrowserSyncCoordinator,
                                      snapshot: BrowserSnapshot, space: Space) async -> Bool {
        let original = space.today.map(\.id)
        var remote = snapshot
        guard let index = remote.spaces.firstIndex(where: { $0.id == space.id }) else { return false }
        let link = BrowserTab(url: URL(string: "https://links.example/"), title: "Other device")
        remote.spaces[index].today = [link.record]
        peer.setOptions(.init(today: .otherDevices))
        library.syncCoordinator.setOptions(.init(today: .otherDevices))
        _ = await peer.synchronize(remote)
        await library.syncNow()
        let linked = library.syncCoordinator.otherDevices.contains { device in
            device.spaces.contains { $0.tabs.contains { $0.id == link.id } }
        } && space.today.map(\.id) == original
        library.syncCoordinator.setOptions(.init(today: .local))
        await library.syncNow()
        _ = await peer.synchronize(remote)
        let local = library.syncCoordinator.otherDevices.isEmpty && peer.otherDevices.isEmpty
            && space.today.map(\.id) == original
        note("Other-device links without mirroring \(linked), local-only withdrawal \(local)")
        return linked && local
    }

    /// A line in report.txt, for things a picture can't show.
    private func note(_ line: String) {
        let url = directory.appending(path: "report.txt")
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// The window's views drawn into a bitmap. Web content may come out blank this way.
    private func save(_ name: String, in target: NSWindow? = nil) {
        let window = target ?? self.window
        guard let view = window?.contentView?.superview ?? window?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: directory.appending(path: "\(name).png"))
    }

    /// The page itself, from the engine, since window captures can miss it.
    private func savePage(_ browser: Browser, _ name: String) async {
        await saveImage(await browser.currentController?.page.snapshot(), name)
    }

    private func saveImage(_ image: CGImage?, _ name: String) async {
        guard let image else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: directory.appending(path: "\(name).png"))
    }
}
#endif

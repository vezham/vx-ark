import SwiftUI
import AppKit
import WebKit
import WebKitEngine
import BrowserCore

@main
struct ArkMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        // AppKit may scan the window's entire native view tree to guess whether Ark's own fields are
        // password fields. Browser-page password handling belongs to WebKit, so keep that guess off
        // for Ark's native controls; registration is in-memory and a user's explicit default wins.
        UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicsEnabled": false])
        Scrollbars.apply(UserDefaults.standard.bool(forKey: Scrollbars.preference))
        // (Ark's own WebKit, if any, was taken up before main(): PatchedWebKitStart.c.)
        // Before anything opens a store: bring data over from the old sandbox container, once.
        SandboxMigration.runIfNeeded()
    }

    var body: some Scene {
        WindowGroup(id: "browser") {
            WindowRoot(library: appDelegate.library)
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        // A new window fills the screen's free space (inside the menu bar and Dock), not a small box.
        // Restored windows get the same treatment in WindowSizing until the person sizes one.
        .defaultWindowPlacement { _, context in
            #if DEBUG
            if ProcessInfo.processInfo.environment["ARK_SNAPSHOT_FEATURE_URL"] != nil {
                let screen = context.defaultDisplay.visibleRect
                let size = CGSize(width: min(1_000, screen.width), height: min(650, screen.height))
                return WindowPlacement(CGPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2), size: size)
            }
            #endif
            return WindowPlacement(context.defaultDisplay.visibleRect.origin, size: context.defaultDisplay.visibleRect.size)
        }
        // Left to itself, SwiftUI answers a link from another app by opening a new window. Claim no
        // external events here, so links reach the app delegate and open as tabs instead.
        .handlesExternalEvents(matching: [])
        .commands { BrowserCommands(library: appDelegate.library, updates: appDelegate.updates) }

        Settings {
            SettingsView()
                .environment(appDelegate.library)
                .environment(appDelegate.updates)
        }
        .windowToolbarStyle(.unified)
    }
}

/// One window: makes its `Browser` when it appears and lets it go when it closes.
private struct WindowRoot: View {
    let library: Library
    @State private var browser: Browser?
    @State private var showingUpdateNotes = false
    /// The window's key, kept by SwiftUI with the window so it comes back with its own tabs.
    @SceneStorage("windowKey") private var windowKey = ""
    @SceneStorage("splitView") private var savedSplits = Data()
    @SceneStorage("splitViewSpace") private var splitSpace = ""
    @SceneStorage("foldedTodayGroups") private var savedFoldedGroups = Data()
    @SceneStorage("standaloneWindow") private var standaloneWindow = false
    @SceneStorage("standaloneSpace") private var standaloneSpace = ""
    /// macOS does not always restore a scene after Quit. Keep the first window's state as a
    /// fallback for the next normal launch; restored scenes still use their own state.
    private struct SplitSession: Codable {
        let splits: [UUID: SpaceSplitGroups]
        let space: UUID
    }
    @AppStorage("ark.window.firstSplitSession") private var firstSplitSession = Data()
    @AppStorage("ark.window.foldedTodayGroups") private var firstWindowFoldedGroups = Data()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Group {
            if let browser {
                BrowserWindow()
                    .environment(browser)
                    .focusedSceneValue(\.browser, browser)
                    .focusedSceneValue(\.browserCopyMenuState, BrowserCopyMenuState(browser))
            } else {
                Color.clear
            }
        }
        .frame(minWidth: 640, minHeight: 420)
        .sheet(isPresented: $showingUpdateNotes) { ArkReleaseNotes { browser?.openReleaseNotesTab() } }
        .onAppear {
            if browser == nil, library.startedFresh, !windowKey.isEmpty, !library.windows.isEmpty {
                dismiss()
                return
            }
            library.openWindowAction = { [openWindow] in openWindow(id: "browser") }
            library.openSettingsAction = { [openSettings] in openSettings() }
            if browser == nil {
                let saved = UUID(uuidString: windowKey).flatMap { key in library.windows.contains { $0.windowKey == key } ? nil : key }
                let mirror = library.takeMirroredWindowSession(sceneKey: saved)
                let key = mirror?.key ?? saved ?? UUID()
                windowKey = key.uuidString
                let fallback = saved == nil && library.persistsSession && library.windows.isEmpty && !library.startedFresh
                    ? try? JSONDecoder().decode(SplitSession.self, from: firstSplitSession) : nil
                let splits = saved == nil ? fallback?.splits ?? [:]
                    : (try? JSONDecoder().decode([UUID: SpaceSplitGroups].self, from: savedSplits)) ?? [:]
                let foldedData = saved != nil ? savedFoldedGroups
                    : (library.windows.isEmpty && !library.startedFresh ? firstWindowFoldedGroups : Data())
                let folded = (try? JSONDecoder().decode(Set<UUID>.self, from: foldedData)) ?? []
                browser = Browser(library: library, windowKey: key, isNewWindow: saved == nil,
                                  splits: mirror?.splits ?? splits, splitSpace: mirror?.space ?? fallback?.space ?? UUID(uuidString: splitSpace),
                                  foldedGroups: mirror?.folded ?? folded, restoredWindow: mirror,
                                  restoredStandalone: saved != nil && library.persistsSession && standaloneWindow,
                                  standaloneSpaceID: UUID(uuidString: standaloneSpace))
                standaloneWindow = browser?.isStandaloneWindow == true
                standaloneSpace = browser?.isStandaloneWindow == true ? browser?.currentSpace.id.uuidString ?? "" : ""
                library.reopenMissingMirroredWindows()
                showNotesAfterUpdateIfNeeded()
            }
        }
        .onChange(of: browser?.splitBySpace) { _, splits in
            savedSplits = (try? JSONEncoder().encode(splits ?? [:])) ?? Data()
            saveFirstSplitSession()
        }
        .onChange(of: browser?.foldedTodayGroupIDs) { _, _ in
            savedFoldedGroups = (try? JSONEncoder().encode(browser?.restorableFoldedTodayGroupIDs ?? [])) ?? Data()
            if let browser, library.windows.first === browser { firstWindowFoldedGroups = savedFoldedGroups }
        }
        .onChange(of: browser?.selectedSpaceID) { _, id in
            splitSpace = browser?.currentSpace.isPrivate == false ? id?.uuidString ?? "" : ""
            if browser?.isStandaloneWindow == true { standaloneSpace = id?.uuidString ?? "" }
            saveFirstSplitSession()
        }
        .onDisappear {
            if let browser { library.unregister(browser) }
        }
    }

    private func saveFirstSplitSession() {
        guard library.persistsSession, let browser, !browser.currentSpace.isPrivate, library.windowsByAge.first === browser else { return }
        firstSplitSession = browser.splitBySpace.isEmpty ? Data()
            : (try? JSONEncoder().encode(SplitSession(splits: browser.splitBySpace, space: browser.selectedSpaceID))) ?? Data()
    }

    private func showNotesAfterUpdateIfNeeded() {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !version.isEmpty else { return }
        let defaults = UserDefaults.standard
        let key = "ark.releaseNotes.lastSeenVersion"
        let previous = defaults.string(forKey: key)
        guard previous != version else { return }
        defaults.set(version, forKey: key)
        let enabled = defaults.object(forKey: "ark.releaseNotes.showAfterUpdates") as? Bool ?? true
        if previous != nil && enabled { showingUpdateNotes = true }
    }
}

extension FocusedValues {
    /// The browser in the key window, for the menu bar.
    @Entry var browser: Browser?
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// WebKit is the only engine for now. Another one plugs in here (see Apple Docs under /docs/ark/engines).
    lazy var library = AppDelegate.makeLibrary()
    /// Sparkle, in release builds only. Made with the delegate so it starts as the app launches.
    let updates = Updates()
    /// The window in use, for the debug tour.
    var browser: Browser? { library.activeWindow }
    private var isClearingForQuit = false
    private weak var fullscreenWindowBeforeDeactivation: NSWindow?

    private func holdsFullscreenPage(_ window: NSWindow) -> Bool {
        fullscreenPage(in: window) != nil
    }

    private func fullscreenPage(in window: NSWindow) -> WKWebView? {
        guard !library.windows.contains(where: { $0.nsWindow === window }) else { return nil }
        for tab in library.allTabs {
            guard let view = library.existingController(for: tab)?.page.view as? WKWebView else { continue }
            if view.window === window && view.fullscreenState == .inFullscreen { return view }
        }
        return nil
    }

    private static func makeLibrary() -> Library {
        #if SPIKE
        SpikeHarness.willMakeLibrary()
        #endif
        #if DEBUG
        // The snapshot tour starts from a fresh state and leaves the real one alone.
        if ProcessInfo.processInfo.environment["ARK_SNAPSHOT"] != nil || ProcessInfo.processInfo.environment["ARK_COLUMNS_CHECK"] != nil
            || ProcessInfo.processInfo.environment["ARK_EXT_COMPAT_CHECK"] != nil
            || ProcessInfo.processInfo.environment["ARK_DROP_CHECK"] != nil
            || ProcessInfo.processInfo.environment["ARK_AGENT_GATE_CHECK"] != nil
            || ProcessInfo.processInfo.environment["ARK_RADAR_CHECK"] != nil
            // tools/audio-bench: a fresh session, nothing restored or saved. A bench page left in the last session came
            // back and played alongside the new one (2026-11-16, "double looping").
            || AudioBench.isEnabled {
            return Library(engine: WebKitEngine(), history: HistoryStore(fileURL: nil), snapshotURL: nil)
        }
        #endif
        // Before WebKit starts its processes.
        #if DEBUG || ARK_CALL_RECORDING
        CallRecordings.applyAtLaunch()
        #endif
        let engine = WebKitEngine()
        let library = Library(engine: engine)
        // Calls (Meet, Zoom, Teams) run in ordinary WebKit tabs: on Ark's WebKit where it's present, with its call
        // audio in the capture unit; elsewhere on Apple's WebKit. Closing one mid-call asks first.
        CallGuards.install(in: library)
        // Leaving a call's tab floats the call in a small window that follows you; see CallPiP.
        CallPiP.install(in: library)
        return library
    }
    private var keyMonitor: Any?
    private var archiveTimer: Timer?
    // WebKit can return an unhandled event through AppKit even after a slow page
    // has timed out. Physical key timestamps increase; a replay keeps its timestamp.
    private let deliveredShortcutTimes = NSMapTable<NSWindow, NSMutableDictionary>.weakToStrongObjects()
    private var shortcutQueues: [UUID: (id: UUID, task: Task<Void, Never>)] = [:]
    private var shortcutConflictSequence: [UUID: (page: UUID, navigation: UInt, selection: UInt, settings: UInt, action: ShortcutTarget)] = [:]

    private func routePageShortcut(_ event: NSEvent, action: ShortcutTarget, priority: ShortcutConflictPolicy.Priority,
                                   browser: Browser, window: NSWindow) -> Bool {
        let glance = browser.glance
        let controller = browser.currentController
        guard browser.commandBar == nil, browser.find == nil, !browser.isReaderShowing,
              glance == nil || action == .command(.exitContext),
              let page = (glance?.page ?? controller?.page) as? WebKitPage,
              let web = page.view as? WKWebView, let responder = window.firstResponder as? NSView,
              responder === web || responder.isDescendant(of: web) else { return false }
        if event.isARepeat { return true }
        if priority == .browser {
            browser.performShortcut(action, flags: event.modifierFlags)
            return true
        }
        guard let code = WebKitPage.shortcutDOMCode(for: event.keyCode) else { return false }
        let id = UUID(), generation = glance?.navigationGeneration ?? controller?.navigationGeneration ?? 0
        let selectionGeneration = browser.shortcutSelectionGeneration
        let settingsGeneration = Shortcuts.shared.shortcutSettingsGeneration
        let flags = event.modifierFlags
        let modifiers = (flags.contains(.command) ? 1 : 0) | (flags.contains(.shift) ? 2 : 0) |
                        (flags.contains(.option) ? 4 : 0) | (flags.contains(.control) ? 8 : 0)
        let windowID = browser.windowKey
        let previous = shortcutQueues[windowID]?.task
        let task = Task { @MainActor [weak self, weak browser, weak window, weak controller, weak page, weak web, weak glance] in
            await previous?.value
            guard let self else { return }
            defer {
                if self.shortcutQueues[windowID]?.id == id { self.shortcutQueues[windowID] = nil }
            }
            guard let browser, let window, let page, let web else { return }
            @MainActor func valid() -> Bool {
                guard window.isKeyWindow, NSApp.isActive, self.library.window(for: window) === browser,
                      browser.currentController === controller, (glance?.page ?? controller?.page) === page,
                      (glance?.navigationGeneration ?? controller?.navigationGeneration) == generation,
                      browser.shortcutSelectionGeneration == selectionGeneration, browser.commandBar == nil,
                      browser.find == nil, browser.glance === glance, !browser.isReaderShowing,
                      window.attachedSheet == nil, web.window === window, !web.isHiddenOrHasHiddenAncestor,
                      Shortcuts.shared.shortcutSettingsGeneration == settingsGeneration,
                      Shortcuts.shared.keys(for: action, in: browser.shownSpaces).contains(where: { $0 == KeyCombo(event: event) }),
                      let current = window.firstResponder as? NSView else { return false }
                return current === web || current.isDescendant(of: web)
            }
            @MainActor func invalidateSequence() {
                let prior = self.shortcutConflictSequence[windowID]
                if prior?.page == page.id && prior?.navigation == generation && prior?.selection == selectionGeneration &&
                    prior?.settings == settingsGeneration {
                    self.shortcutConflictSequence[windowID] = nil
                }
            }
            guard valid() else { invalidateSequence(); return }
            var result: Bool?
            await page.armShortcutObservation(id: id, code: code, modifiers: modifiers) { claimed in result = claimed }
            guard valid() else { page.cancelShortcutObservation(); invalidateSequence(); return }
            let times = self.deliveredShortcutTimes.object(forKey: window) ?? NSMutableDictionary()
            times[NSNumber(value: event.keyCode)] = NSNumber(value: event.timestamp)
            self.deliveredShortcutTimes.setObject(times, forKey: window)
            if !web.performKeyEquivalent(with: event) { web.keyDown(with: event) }
            // Do not arm the next event until this one has reported or expired: both the
            // native and isolated-world observers currently support one outstanding arm.
            for _ in 0..<50 where result == nil && valid() {
                try? await Task.sleep(for: .milliseconds(10))
            }
            guard valid(), let claimed = result else { page.cancelShortcutObservation(); invalidateSequence(); return }
            let prior = self.shortcutConflictSequence[windowID]
            let second = prior?.page == page.id && prior?.navigation == generation &&
                         prior?.selection == selectionGeneration && prior?.settings == settingsGeneration && prior?.action == action
            switch ShortcutConflictPolicy.decide(priority: priority, observation: claimed ? .claimed : .unclaimed,
                                                secondPress: second) {
            case .browser:
                // Arc counts successive claimed presses. An unclaimed press runs
                // the browser shortcut without using up the pending claimed press.
                if claimed { self.shortcutConflictSequence[windowID] = nil }
                browser.performShortcut(action, flags: event.modifierFlags)
            case .awaitSecondPress:
                self.shortcutConflictSequence[windowID] = (page.id, generation, selectionGeneration, settingsGeneration, action)
            case .website:
                self.shortcutConflictSequence[windowID] = nil
            }
        }
        shortcutQueues[windowID] = (id, task)
        return true
    }

    /// tools/audio-bench: open its page once a window is up (it can take a moment, and longer while the
    /// screen is locked). Progress goes to stderr, which the bench keeps.
    private func openAudioBenchPage(_ url: URL, attempt: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            let hasWindow = self.library.activeWindow != nil
            FileHandle.standardError.write(Data("AudioBench: attempt \(attempt), window \(hasWindow)\n".utf8))
            if let window = self.library.activeWindow {
                // A bench page from an earlier run comes back with the session: close it, or two pages play.
                for old in self.library.allTabs where old.url?.path == url.path && ["localhost", "127.0.0.1"].contains(old.url?.host ?? "") {
                    self.library.close(old)
                }
                // Make the page now: tabs normally get theirs when their view first draws, which doesn't
                // happen while the screen is locked.
                let tab = window.newTab(url: url, source: .link)
                _ = self.library.controller(for: tab)
                FileHandle.standardError.write(Data("AudioBench: opened \(url.absoluteString)\n".utf8))
            } else if attempt >= 20 {
                FileHandle.standardError.write(Data("AudioBench: no window, gave up\n".utf8))
            } else {
                self.openAudioBenchPage(url, attempt: attempt + 1)
            }
        }
    }

    /// tools/audio-bench: every `every` seconds, show a blank tab for 2 s and go back, as you might mid-call,
    /// to check the call's audio carries on when its tab isn't in front.
    private func scheduleAudioBenchTabSwitch(every: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + every) { [weak self] in
            guard let self, let window = self.library.activeWindow, let back = window.currentTab else { self?.scheduleAudioBenchTabSwitch(every: every); return }
            let blank = window.newTab(url: URL(string: "about:blank"), source: .link)
            FileHandle.standardError.write(Data("AudioBench: switched away from the call tab\n".utf8))
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                window.select(back)
                self.library.close(blank)
                FileHandle.standardError.write(Data("AudioBench: back on the call tab\n".utf8))
                self.scheduleAudioBenchTabSwitch(every: every)
            }
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleIncomingURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL)
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(didFinishRestoringWindows),
            name: NSApplication.didFinishRestoringWindowsNotification, object: NSApp
        )
    }

    @objc private func didFinishRestoringWindows(_ notification: Notification) {
        // Let restored SwiftUI windows register their visible tabs before the first archive sweep.
        DispatchQueue.main.async { [weak self] in
            self?.library.archiveStaleTabs()
        }
    }

    @objc private func windowMenuItemAdded(_ note: Notification) {
        guard let menu = note.object as? NSMenu, menu.supermenu === NSApp.mainMenu,
              let index = note.userInfo?["NSMenuItemIndex"] as? Int, menu.items.indices.contains(index) else { return }
        Shortcuts.shared.updateWindowMenuKey(menu.items[index])
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationCenter.default.addObserver(self, selector: #selector(windowMenuItemAdded(_:)),
                                               name: NSMenu.didAddItemNotification, object: nil)
        DispatchQueue.main.async { Shortcuts.shared.refreshWindowMenuKeys() }
        ArkAppearance.apply()
        AddressLauncher.shared.start(library: library)
        SiteNotifications.shared.start(library: library)
        Task { await library.syncNow() }
        // tools/audio-bench opens its page at launch (test builds only; see AudioBench).
        if let url = AudioBench.launchURL { openAudioBenchPage(url, attempt: 0) }
        if let every = AudioBench.tabSwitchSeconds { scheduleAudioBenchTabSwitch(every: every) }
        // Sign-ins from the sandbox days, once. Pages that loaded before they're in reload.
        CookieImport.runIfNeeded { [weak self] in
            guard let library = self?.library else { return }
            for tab in library.allTabs { library.existingController(for: tab)?.page.reload() }
        }
        // Keys menus can't take: Cmd-= zooms (the menu shows Cmd-+), Close Tab's key closes the tab
        // rather than the window while a tab is open, and actions' second keys.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                if event.type == .keyUp { return FullscreenEscape.shared.keyUp(event) }
                guard event.type == .keyDown else {
                    if let window = event.window, let browser = self?.library.window(for: window) {
                        browser.clearSidebarMoveUndo()
                        browser.immediatePeekUndoID = nil
                    }
                    PageHost.focusClickedPane(event)
                    return false
                }
                return self?.handle(event) ?? false
            }
            return handled ? nil : event
        }
        #if SPIKE
        SpikeHarness.start(delegate: self)
        #endif
        #if DEBUG
        if let dir = ProcessInfo.processInfo.environment["ARK_EXT_COMPAT_CHECK"] {
            Task { @MainActor in await ExtensionCompatCheck(directory: URL(fileURLWithPath: dir), delegate: self).run() }
        }
        if let dir = ProcessInfo.processInfo.environment["ARK_PILL_CHECK"] {
            Task { @MainActor in await PillCheck(directory: URL(fileURLWithPath: dir), delegate: self).run() }
        }
        if let dir = ProcessInfo.processInfo.environment["ARK_DROP_CHECK"] {
            Task { @MainActor in await DropCheck(directory: URL(fileURLWithPath: dir), delegate: self).run() }
        }
        if let dir = ProcessInfo.processInfo.environment["ARK_COLUMNS_CHECK"] {
            Task { @MainActor in await ColumnsCheck(directory: URL(fileURLWithPath: dir), delegate: self).run() }
        }
        if let mode = ProcessInfo.processInfo.environment["ARK_MIGRATION_CHECK"] {
            Task { @MainActor in await MigrationCheck(mode: mode, delegate: self).run() }
        }
        if let dir = ProcessInfo.processInfo.environment["ARK_RADAR_CHECK"] {
            Task { @MainActor in await RadarCheck(directory: URL(fileURLWithPath: dir), delegate: self).run() }
        }
        if let dir = ProcessInfo.processInfo.environment["ARK_AGENT_GATE_CHECK"] {
            Task { @MainActor in await AgentGateCheck(directory: URL(fileURLWithPath: dir), delegate: self).run() }
        }
        if let dir = ProcessInfo.processInfo.environment["ARK_SNAPSHOT"] {
            Task { @MainActor in await SnapshotTour(directory: URL(fileURLWithPath: dir), delegate: self).run() }
        }
        #endif
        archiveTimer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let library = self?.library else { return }
                library.archiveStaleTabs()
                // Each extension is checked at most once every 20 hours.
                Task { await library.updateExtensions() }
            }
        }
        Task { await library.updateExtensions() }
    }

    private func handle(_ event: NSEvent) -> Bool {
        // A replay can return after focus, tabs, or windows have changed. Suppress it
        // before routing based on the current responder or browser selection.
        if let window = event.window,
           let delivered = deliveredShortcutTimes.object(forKey: window)?[NSNumber(value: event.keyCode)] as? NSNumber,
           event.timestamp <= delivered.doubleValue { return true }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers ?? ""
        if flags.isEmpty, event.keyCode == 53, PointerLock.shared.escape(in: event.window) { return false }
        if flags.isEmpty, event.keyCode == 53, UserDefaults.standard.bool(forKey: FullscreenEscape.preferenceKey),
           let window = event.window, let page = fullscreenPage(in: window) {
            return FullscreenEscape.shared.keyDown(event, in: window, page: page)
        }
        if let window = event.window, let page = fullscreenPage(in: window),
           let tab = library.allTabs.first(where: { library.existingController(for: $0)?.page.view === page }),
           let browser = library.window(showing: tab) ?? library.owner(of: tab) {
            let modifiers = flags.intersection([.control, .shift, .command, .option])
            let action = Shortcuts.shared.action(for: event)
            if action == .exitContext, event.keyCode != 53 {
                if !event.isARepeat { page.evaluateJavaScript("if (document.fullscreenElement) document.exitFullscreen(); void 0") }
                return true
            }
            let number = action?.sidebarItemNumber
            let shortcut = action.map { [.newTab, .nextTab, .previousTab, .lastUsedTab].contains($0.primaryAction) } ?? false
            let cycle = action?.tabSwitcherDirection
            if cycle != nil || shortcut || (number.map { (1...9).contains($0) } ?? false) {
                guard !event.isARepeat else { return true }
                page.evaluateJavaScript("if (document.fullscreenElement) document.exitFullscreen(); void 0")
                browser.nsWindow?.makeKeyAndOrderFront(nil)
                if let cycle { browser.controlTab(cycle, modifiers: modifiers) }
                else if let number, (1...9).contains(number) { browser.selectTab(number: number) }
                else if let action { browser.perform(action) }
                return true
            }
        }
        // Sheets, the settings window and other windows keep their own keys.
        guard let window = event.window, window.attachedSheet == nil,
              let browser = library.window(for: window) else { return false }
        let isUndo = flags == .command && key.lowercased() == "z"
        let isRedo = flags == [.command, .shift] && key.lowercased() == "z"
        let shortcuts = Shortcuts.shared
        let hasCommandModifier = !flags.intersection([.command, .control, .option]).isEmpty
        let candidate = hasCommandModifier || event.keyCode == 111 || event.keyCode == 53 ? shortcuts.target(for: event, in: browser.shownSpaces) : nil
        let target: ShortcutTarget?
        if candidate == .command(.exitContext) {
            // Leave ordinary Escape to the editor, command bar, find field or native sheet.
            let canExit = browser.commandBar == nil && browser.find == nil && browser.recentTabCycle == nil &&
                !browser.isReaderShowing && browser.selectedSidebarPinIDs.isEmpty && browser.selectedSidebarTodayIDs.isEmpty &&
                (browser.glance != nil || (window.styleMask.contains(.fullScreen) && browser.panel == nil))
            target = canExit ? candidate : nil
            if canExit, flags.isEmpty, event.keyCode == 53, browser.glance == nil, UserDefaults.standard.bool(forKey: FullscreenEscape.preferenceKey) {
                return FullscreenEscape.shared.keyDown(event, in: window, page: nil)
            }
        } else { target = candidate }
        let action: ShortcutAction?
        if case .command(let command) = target { action = command } else { action = nil }
        // Preview-only equivalents belong to the preview window's own monitor.
        if action == .keepPreview || action == .previewDestination { return false }
        // Keyboard and accessibility focus can move into another pane without a mouse click.
        if (target != nil || isUndo || isRedo), browser.commandBar == nil, browser.find == nil,
           browser.glance == nil, !browser.isReaderShowing, let split = browser.activeSplit,
           let responder = window.firstResponder as? NSView,
           let panes = browser.splitMembers(of: split, in: browser.currentSpace),
           let focused = panes.first(where: { tab in
               guard let view = library.existingController(for: tab)?.page?.view else { return false }
               return view === responder || responder.isDescendant(of: view)
           }), focused.id != browser.currentTab?.id {
            browser.focusSplitPane(focused)
        }
        let pagePriority = target.flatMap { shortcuts.pagePriority(for: $0) }
        // Dismissing the address field can leave the window itself as responder,
        // even after an accessibility click has focused a control in the page.
        if window.firstResponder === window, window.isKeyWindow, browser.commandBar == nil,
           browser.find == nil, browser.glance == nil, !browser.isReaderShowing,
           isUndo || isRedo || pagePriority != nil,
           let tab = browser.currentTab, tab.loadError == nil,
           let web = library.existingController(for: tab)?.page?.view as? WKWebView,
           web.window === window, !web.isHiddenOrHasHiddenAncestor {
            window.makeFirstResponder(web)
        }
        // An active native text editor owns Undo, even when a sidebar move or Peek
        // dismissal is still eligible for Ark's immediate undo action.
        if isUndo, window.firstResponder is NSText || window.firstResponder is NSTextField {
            return false
        }
        if !isUndo {
            browser.immediatePeekUndoID = nil
            browser.immediateClosedTabUndoID = nil
        }
        // A failed page can retain first responder behind Ark's error overlay. Release it so
        // menu shortcuts and the retry control do not wait for a dead WebKit process.
        var responder = window.firstResponder as? NSView
        while let view = responder, !(view is WKWebView) { responder = view.superview }
        if responder is WKWebView, browser.commandBar != nil,
           let field = browser.commandField, field.window === window {
            window.makeFirstResponder(field)
            return false
        }
        if let webView = responder as? WKWebView, library.allTabs.contains(where: { tab in
            guard tab.loadError != nil, let pageView = library.existingController(for: tab)?.page?.view else { return false }
            return webView === pageView || webView.isDescendant(of: pageView)
        }) {
            window.makeFirstResponder(nil)
        }
        // Command-arrows belong to the focused editor even if the tab has history.
        if (action?.primaryAction == .back || action?.primaryAction == .forward), flags.intersection([.command, .control, .option, .shift]) == .command,
           event.keyCode == 123 || event.keyCode == 124 {
            if window.firstResponder is NSText || window.firstResponder is NSTextField { return false }
            if let web = responder as? WKWebView,
               web === browser.currentController?.page.view, browser.currentController?.page.state.isEditingText == true {
                return false
            }
        }
        if !isUndo, !isRedo, let target, let pagePriority,
           routePageShortcut(event, action: target, priority: pagePriority, browser: browser, window: window) {
            return true
        }
        if action == .exitContext {
            if !event.isARepeat { browser.perform(.exitContext) }
            return true
        }
        if let target, case .space = target, browser.commandBar == nil {
            if !event.isARepeat { browser.performShortcut(target, flags: flags) }
            return true
        }
        if let number = action?.sidebarItemNumber, browser.commandBar == nil {
            if !event.isARepeat { browser.selectTab(number: number) }
            return true
        }
        if let direction = action?.tabSwitcherDirection {
            if !event.isARepeat { browser.controlTab(direction, modifiers: flags) }
            return true
        }
        // Browser reload takes precedence over a page's own key handler, while an
        // unassigned shortcut and Ark's native controls keep their normal behavior.
        if browser.commandBar == nil, let webView = responder as? WKWebView,
           let tab = browser.currentTab, let pageView = library.existingController(for: tab)?.page?.view,
           (webView === pageView || webView.isDescendant(of: pageView)),
           Shortcuts.shared.matches(.reload, event) {
            browser.reload()
            return true
        }
        if isUndo || isRedo, let web = responder as? WKWebView,
           let page = browser.currentController?.page, page.view === web, page.state.isEditingText,
           let history = web.undoManager {
            if isUndo && history.canUndo { history.undo(); return true }
            if isRedo && history.canRedo { history.redo(); return true }
            return false // An empty editor history still belongs to the editor.
        }
        if isUndo, browser.undoHorizontalTabMove() { return true }
        if isUndo, browser.canUndoSidebarPinMove {
            browser.undoSidebarPinMove()
            return true
        }
        if isUndo, browser.undoPeekDismissal(in: window) { return true }
        if isUndo, let id = browser.immediateClosedTabUndoID,
           browser.recentlyClosed.last?.id == id, browser.commandBar == nil, browser.find == nil,
           window.firstResponder?.undoManager?.canUndo != true, window.undoManager?.canUndo != true,
           !(window.firstResponder is NSText), !(window.firstResponder is NSTextField) {
            browser.immediateClosedTabUndoID = nil
            if !event.isARepeat { browser.reopenClosedTab() }
            return true
        }
        browser.immediateClosedTabUndoID = nil
        browser.immediatePeekUndoID = nil
        browser.clearSidebarMoveUndo()
        // Mount the native editor before WebKit can receive the next keystroke.
        if shortcuts.matches(.newTab, event) { browser.perform(.newTab); return true }
        if shortcuts.matches(.openLocation, event) { browser.perform(.openLocation); return true }
        if shortcuts.matches(.commands, event) { browser.perform(.commands); return true }
        if browser.commandBar == nil, browser.currentAddress != nil, shortcuts.matches(.extensionsMenu, event) {
            if !event.isARepeat { browser.openExtensionsMenu() }
            return true
        }
        // SwiftUI can retain a menu's old key equivalent after Settings reassigns it.
        if browser.commandBar == nil, let action,
           [.duplicateTab, .collapseFolders, .expandFolders, .sharePage, .clearArchive,
            .networkInspector, .manageSpaces, .newFolder, .newSpace, .resetSpacePins, .clearCookiesAndRefresh,
            .renameCurrentTab, .findSelection, .toolbar, .capturePortrait].contains(action) {
            if !event.isARepeat { browser.perform(action) }
            return true
        }
        // Option-N is a dead key on common keyboard layouts and may not reach the menu.
        if shortcuts.matches(.littleArk, event) {
            if !event.isARepeat { browser.perform(.littleArk) }
            return true
        }
        // WebKit and AppKit can consume the element-picker key as a text/style command before
        // SwiftUI's menu sees it. Respect the configured shortcut when a page is active.
        if browser.commandBar == nil, browser.currentTab?.url != nil,
           shortcuts.matches(.inspectElement, event) {
            if !event.isARepeat { browser.perform(.inspectElement) }
            return true
        }
        // Repeated reopen commands can move from a just-restored batch to a Peek
        // before SwiftUI has revalidated its native menu items.
        if shortcuts.matches(.reopen, event), browser.reopenCommand != nil {
            if !event.isARepeat { browser.reopenClosedTab() }
            return true
        }
        if browser.activeSplit != nil, browser.commandBar == nil {
            if shortcuts.matches(.separateSplitPane, event), let tab = browser.currentTab {
                if !event.isARepeat { browser.removeSplitPane(tab) }
                return true
            }
            if shortcuts.matches(.focusPreviousSplitPane, event) { browser.focusAdjacentSplitPane(-1); return true }
            if shortcuts.matches(.focusNextSplitPane, event) { browser.focusAdjacentSplitPane(1); return true }
            for (action, number) in [(ShortcutAction.focusSplitPane1, 1), (.focusSplitPane2, 2), (.focusSplitPane3, 3), (.focusSplitPane4, 4)] {
                if shortcuts.matches(action, event) { browser.focusSplitPane(number: number); return true }
            }
            if shortcuts.matches(.focusOtherSplitPane, event) { browser.focusOtherSplitPane(); return true }
            if shortcuts.matches(.reverseSplitPanes, event) { browser.reverseSplitPanes(); return true }
        }
        // Pages that take ⌘S for themselves (Save in Docs, Notion, Figma…) would otherwise swallow
        // it before the menu sees it, so the sidebar and panel shortcuts are caught here first.
        if shortcuts.matches(.sidebar, event), browser.commandBar == nil {
            if !event.isARepeat { browser.toggleSidebar() }   // no withAnimation: see toggleSidebar
            return true
        }
        if shortcuts.matches(.panel, event) {
            if !event.isARepeat { browser.togglePanel() }
            return true
        }
        if action == .revealCurrentTab || action == .revealTabInSidebar {
            if !event.isARepeat { browser.revealCurrentTab() }
            return true
        }
        if shortcuts.matches(.resetPinnedTab, event), let tab = browser.currentTab, tab.canReturnToPinnedPage {
            if !event.isARepeat { browser.returnToPinnedPage(tab) }
            return true
        }
        if browser.commandBar == nil, browser.currentTab?.url != nil, shortcuts.matches(.captureFullPage, event) {
            if !event.isARepeat { browser.perform(.captureFullPage) }
            return true
        }
        // Control-Option-N can be consumed by a page editor before the menu receives it.
        if browser.commandBar == nil, shortcuts.matches(.newNoteInSplit, event) {
            if !event.isARepeat { browser.perform(.newNoteInSplit) }
            return true
        }
        if let action, action.primaryAction != action || action == .back || action == .forward {
            if !event.isARepeat { browser.perform(action) }
            return true
        }
        // A menu item shows one key; an action's other keys (⇧⌘] beside ⌥⌘↓) are handled here.
        if let action = shortcuts.isAlternate(event), action != .close {
            browser.perform(action)
            return true
        }
        if shortcuts.matches(.close, event) {
            if browser.commandBar != nil { browser.commandBar = nil; return true }
            if let tab = browser.currentTab {
                withAnimation(Motion.snappy) { browser.close(tab) }
                return true
            }
            return false
        }
        if flags.isEmpty, event.keyCode == 53 {   // Escape
            if !browser.selectedSidebarPinIDs.isEmpty || !browser.selectedSidebarTodayIDs.isEmpty {
                browser.clearSidebarPinSelection()
                return true
            }
            if browser.find != nil { browser.closeFind(); return true }
            if browser.isReaderShowing, browser.commandBar == nil { browser.closeReader(); return true }
            if browser.currentTab?.isLoading == true, browser.commandBar == nil { browser.stopLoading(); return false }
            if browser.commandBar == nil, browser.panel == nil, window.styleMask.contains(.fullScreen),
               UserDefaults.standard.bool(forKey: FullscreenEscape.preferenceKey) {
                return FullscreenEscape.shared.keyDown(event, in: window, page: nil)
            }
        }
        return false
    }

    static func requestQuit() {
        if UserDefaults.standard.bool(forKey: "ark.confirmQuit") {
            let alert = NSAlert()
            alert.messageText = "Quit Ark?"
            alert.informativeText = "Your browser windows will close."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Quit")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        NSApplication.shared.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private var littleArkWindows: [LinkPreviewWindow] {
        library.linkWindows.values.filter { !$0.isPopup }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
        }
        let previews = littleArkWindows
        let visible = previews.contains { $0.window?.isVisible == true && $0.window?.isMiniaturized == false }
        add("New Window", #selector(newDockWindow))
        add("New Private Window", #selector(newDockPrivateWindow))
        if visible {
            add("Hide Little Ark Windows", #selector(hideLittleArkWindows))
        } else {
            add("Show Little Ark Windows", #selector(showLittleArkWindows), enabled: !previews.isEmpty)
        }
        add("Close Little Ark Windows", #selector(closeLittleArkWindows), enabled: !previews.isEmpty)
        return menu
    }

    @objc private func newDockWindow() {
        NSApp.activate()
        library.openWindow()
    }

    @objc private func newDockPrivateWindow() {
        NSApp.activate()
        library.openWindow(.privateTab(nil))
    }

    @objc private func hideLittleArkWindows() {
        for preview in littleArkWindows { preview.window?.orderOut(nil) }
    }

    @objc private func showLittleArkWindows() {
        NSApp.activate()
        for preview in littleArkWindows.sorted(by: { $0.tab.lastActive < $1.tab.lastActive }) {
            guard let window = preview.window else { continue }
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
    }

    @objc private func closeLittleArkWindows() {
        for preview in littleArkWindows { preview.window?.performClose(nil) }
    }

    /// A Dock click should restore an Ark browser window even when a Mini Player or Link Preview
    /// is the only visible app window. AppKit's `hasVisibleWindows` includes those auxiliary
    /// windows, so choose based on Ark's registered browser windows instead.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        if library.windows.compactMap(\.nsWindow).contains(where: {
            $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible)
        }) {
            // AppKit can bring the visible browser forward with the app.
            return true
        }
        if let window = library.windows.compactMap(\.nsWindow).first {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            // The app remains alive after its last browser window closes; the first WindowRoot
            // leaves this SwiftUI action installed for reopening the WindowGroup.
            library.openWindow()
        }
        return true
    }

    /// The URL Apple event carries the originating PID before AppKit converts it to `open urls`.
    @objc private func handleIncomingURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: text) else { return }
        let sender = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value
        let sourceApp = sender.flatMap { $0 > 0 ? NSRunningApplication(processIdentifier: $0)?.bundleIdentifier : nil }
        openIncomingURLs([url], sourceApp: sourceApp)
    }

    /// AppKit still delivers files and other open requests through the delegate.
    func application(_ application: NSApplication, open urls: [URL]) {
        let sender = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value
        let sourceApp = sender.flatMap { $0 > 0 ? NSRunningApplication(processIdentifier: $0)?.bundleIdentifier : nil }
        openIncomingURLs(urls, sourceApp: sourceApp)
    }

    private func openIncomingURLs(_ urls: [URL], sourceApp: String?) {
        for url in urls {
            if url.scheme?.lowercased() == "mailto" {
                if let compose = Webmail.composeURL(for: url) {
                    library.openExternal(compose, sourceApp: sourceApp, inLinkWindow: false)
                } else {
                    MailLinkHandler.openInMailApp(url)
                }
            } else {
                library.openExternal(url, sourceApp: sourceApp)
            }
        }
        // Launched to open a link (clicked in another app while Ark was closed), SwiftUI makes no window of its own,
        // and only a window can ask it for one: the link waited for a window that never came. A reopen (what clicking
        // the Dock icon sends) makes SwiftUI open one, which then picks the link up.
        library.requestFirstWindowIfNeeded()
    }

    /// Continue a webpage handed off by another device in the existing browser window.
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard userActivity.activityType == NSUserActivityTypeBrowsingWeb,
              let url = userActivity.webpageURL, WebpageHandoff.accepts(url) else { return false }
        library.openExternal(url, sourceApp: nil)
        library.requestFirstWindowIfNeeded()
        return true
    }

    static func askForFirstWindow() {
        let me = NSAppleEventDescriptor(processIdentifier: ProcessInfo.processInfo.processIdentifier)
        let reopen = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
                                            targetDescriptor: me, returnID: AEReturnID(kAutoGenerateReturnID),
                                            transactionID: AETransactionID(kAnyTransactionID))
        if let desc = reopen.aeDesc { _ = AESendMessage(desc, nil, AESendMode(kAENoReply), kAEDefaultTimeout) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Cmd-Q in the middle of a meeting would just drop you from it.
        if !isClearingForQuit, !CallGuards.confirmLeaving(CallGuards.tabsInCall(in: library), quitting: true) { return .terminateCancel }
        if !isClearingForQuit, library.easels.hasUnsavedChanges, !library.easels.save() {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Easel changes aren’t saved"
            alert.informativeText = "Keep Ark open to retry saving. Quitting now will discard those changes."
            alert.addButton(withTitle: "Keep Ark Open")
            alert.addButton(withTitle: "Quit Without Saving")
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        // From here the app is going: windows that close keep their tabs for next launch.
        library.saveMirroredWindowsForQuit()
        library.isTerminating = true
        guard library.clearDataOnQuit, !isClearingForQuit else { return .terminateNow }
        // Clearing is asynchronous; quit once it's done (or after a few seconds regardless).
        isClearingForQuit = true
        Task { @MainActor in
            await library.clearHistory()
            await library.clearWebsiteData()
            replyToQuit()
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            replyToQuit()
        }
        return .terminateLater
    }

    private var hasRepliedToQuit = false

    private func replyToQuit() {
        guard !hasRepliedToQuit else { return }
        hasRepliedToQuit = true
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        CaptureEditors.shared.saveOpenCaptures()
        if library.clearDataOnQuit { library.forgetDownloadSources() }
        else { library.saveDownloadHistory() }
        library.saveNow()
        library.margin.saveNow()
        library.agents.stop()
    }

    func applicationDidResignActive(_ notification: Notification) {
        library.saveNow()
    }

    func applicationWillResignActive(_ notification: Notification) {
        fullscreenWindowBeforeDeactivation = NSApp.keyWindow.flatMap { holdsFullscreenPage($0) ? $0 : nil }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task { await library.syncNow() }
        #if DEBUG
        if ProcessInfo.processInfo.environment["ARK_SNAPSHOT"] == nil { library.screenshotMonitor.refreshLocationIfChanged() }
        #else
        library.screenshotMonitor.refreshLocationIfChanged()
        #endif
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            defer { self.fullscreenWindowBeforeDeactivation = nil }
            if UserDefaults.standard.bool(forKey: "ark.fullscreen.keepBrowserWindow") { return }
            guard NSEvent.pressedMouseButtons == 0, let window = self.fullscreenWindowBeforeDeactivation,
                  window.isVisible, window !== NSApp.keyWindow, self.holdsFullscreenPage(window) else { return }
            window.makeKeyAndOrderFront(nil)
        }
    }
}

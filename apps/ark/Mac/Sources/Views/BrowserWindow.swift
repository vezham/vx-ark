import VxUI
import SwiftUI
import AppKit
import WebKit
import BrowserCore

/// The window: sidebar and page on the space's tinted material, the command bar on top.
@MainActor
struct BrowserWindow: View {
    @Environment(Browser.self) private var browser
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(Preferences.automaticVideoPiPKey) private var automaticVideoPiP = false
    @AppStorage("ark.sidebar.position") private var sidebarPosition = "left"

    private var windowColumns: some View {
        let docked = browser.isSidebarDocked
        let horizontal = sidebarPosition == "top" || sidebarPosition == "bottom"
        // Resolve actor-bound state before passing concrete views to SwiftUI modifiers.
        let themeSpace = browser.displayedThemeSpace
        let backgroundSurface = SpacePalette.surface(for: themeSpace, dark: colorScheme == .dark)
        let backgroundSpaceID = themeSpace.id
        let isIntroHoldingSidebar = browser.isIntroHoldingSidebar
        let windowBackground = BrowserWindowBackground(
            gradient: themeSpace.isPrivate ? nil : themeSpace.gradient,
            color: Color(nsColor: backgroundSurface.color), opacity: backgroundSurface.opacity,
            spaceID: backgroundSpaceID, isIntroHoldingSidebar: isIntroHoldingSidebar,
            presentation: docked && !browser.isSidebarPeeking ? .docked : .plain
        )
        return WindowColumns(browser: browser, sidebarDocked: docked && !horizontal, panelOpen: browser.panel != nil,
                      sidebarOnRight: sidebarPosition == "right")
        // Only the left/right column order requires a new split controller. Moving the tab bar
        // above or below the page should not tear down the page's hosting view.
        .id(sidebarPosition == "right")
        .modifier(WebpageHandoff(tab: browser.currentTab, space: browser.currentSpace))
        .background(windowBackground.ignoresSafeArea())
        .containerBackground(.clear, for: .window)
        .overlay(SidebarPeekOverlay(docked: docked && !horizontal, revealAtEdge: !horizontal, onRight: sidebarPosition == "right"),
                 alignment: sidebarPosition == "right" ? .trailing : .leading)
        // Render the lift once across both AppKit columns so it can follow
        // the cursor from the pin panel to the page or horizontal tab strip.
        .overlay(alignment: .topLeading) {
            let drag = browser.horizontalTabDrag
            if horizontal, drag.draggingFromPanel, let panel = drag.pinPanel, let origin = drag.panelOrigin {
                LiftedTabRow().environment(panel)
                    .modifier(SpaceDropTint())
                    .offset(x: origin.x, y: origin.y)
                    .allowsHitTesting(false)
            }
        }
        .allowsHitTesting(!browser.presentsSetup)
        .accessibilityHidden(browser.presentsSetup)
        .overlay {
            if browser.presentsSetup {
                ArkSetupScreen(m: browser.setupFlow)
                    .id(ObjectIdentifier(browser.setupFlow))
                    .environment(browser)
            }
        }
        .overlay(BrowserCommandBarOverlay(browser: browser))
        .overlay(BrowserIntroOverlay(browser: browser))
        .overlay {
            if let cycle = browser.recentTabCycle, cycle.originPreviewID == nil {
                RecentTabCycleOverlay(cycle: cycle, space: browser.displayedThemeSpace)
            }
        }
    }

    var body: some View {
        @Bindable var browser = browser
        windowColumns
        // A hover sidebar can disappear as the pointer moves to a dialog.
        .confirmSpaceDeletion($browser.spacePendingDeletion, in: browser.library)
        .confirmProfileChange($browser.pendingProfileChange, in: browser.library)
        .editWebsiteProfile($browser.websiteProfileDraft, in: browser.library)
        .popover(item: $browser.spaceThemeFromMenu, attachmentAnchor: .point(.top), arrowEdge: .top) { space in
            SpaceThemeEditor(space: space) { browser.scheduleSave() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            if let window = note.object as? NSWindow, window === browser.nsWindow {
                browser.cancelRecentTabCycle()
                browser.horizontalTabDrag.cancel(in: browser)
            }
        }
        .overlay(alignment: .bottomLeading) {
            Color.clear.frame(width: 1, height: 1)
                .popover(isPresented: $browser.downloadsPopoverVisible, arrowEdge: .top) {
                    DownloadsPanel().environment(browser).frame(width: 360, height: 420)
                }
                .padding(.leading, 26)
                .padding(.bottom, 32)
        }
        .animation(Motion.snappy, value: browser.commandBar)
        .animation(Motion.dock, value: browser.isSidebarDocked)
        .ignoresSafeArea()
        .background(WindowAccessor { window in configure(window) })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if let window = note.object as? NSWindow, window === browser.nsWindow {
                browser.library.markActive(browser)
                browser.returnFromFullscreenPlaceholder()
            }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)) { _ in
            browser.returnFromFullscreenPlaceholder()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            browser.library.videoPictureInPicture.applicationActivityChanged(in: browser, active: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            browser.library.videoPictureInPicture.applicationActivityChanged(in: browser, active: true)
        }
        // Full screen swaps the sidebar's traffic lights for the title bar's, and AppKit rebuilds the
        // title bar on the way in and out.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { note in
            fullScreenChanged(note, to: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
            fullScreenChanged(note, to: true)
        }
        // Let AppKit finish returning the title bar before restoring the bar's controls.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            fullScreenChanged(note, to: false)
        }
        .sheet(item: Binding(get: { browser.commandFolder }, set: { browser.commandFolderID = $0?.id })) { folder in
            VStack(alignment: .trailing) {
                FolderPreviewContent(space: browser.currentSpace, folder: folder) { tab in
                    guard browser.commandFolder?.id == folder.id else { return }
                    browser.commandFolderID = nil
                    browser.select(tab)
                }
                Button("Done") { browser.commandFolderID = nil }
                    .keyboardShortcut(.cancelAction)
                    .padding([.bottom, .trailing], 12)
            }
        }
        .sheet(item: $browser.editingPinnedPage) { tab in
            PinnedPageEditor(tab: tab).environment(browser)
        }
        .sheet(item: $browser.groupEdit) { request in
            TodayGroupEditor(request: request, save: {
                browser.scheduleSave()
                browser.library.tabMirroringDidChange(in: request.space, from: browser)
            })
        }
        .sheet(isPresented: $browser.translationPresented) {
            if let web = browser.currentController?.page.view as? WKWebView, let state = ArkPageTranslation.existing(web) {
                PageTranslationSheet(page: state).frame(minWidth: 320, minHeight: 180)
            }
        }
        .sheet(item: $browser.activePrompt) { prompt in
            PromptSheet(prompt: prompt)
                .environment(browser)
        }
        .sheet(isPresented: $browser.isSplitPickerPresented) {
            SplitTabPicker().environment(browser)
        }
        .sheet(isPresented: $browser.isRecentTabsPresented) {
            RecentTabsPicker(tabs: browser.recentTabs, currentID: browser.currentTab?.id)
                .environment(browser)
        }
        .sheet(isPresented: $browser.isSiteStyleEditorPresented, onDismiss: {
            browser.closeSiteStyleEditor()
        }) {
            if let host = browser.siteStyleHost {
                SiteStyleEditor(host: host, css: browser.library.siteStyles[host] ?? "",
                                hiddenElements: browser.library.siteStyles.hiddenElements(for: host),
                                font: browser.library.siteStyles.font(for: host),
                                accent: browser.library.siteStyles.accent(for: host))
                    .environment(browser)
            }
        }
        .environment(\.folderPreviewTabIcon, { AnyView(TabIcon(tab: $0)) })
        .onChange(of: sidebarPosition) {
            let horizontal = sidebarPosition == "top" || sidebarPosition == "bottom"
            browser.library.workbench.showsPinPanel = horizontal
            if !horizontal, browser.panel == "bookmarks" { browser.panel = nil }
            browser.sidebarSiteMenu = nil
            browser.updateSpaceCreationSidebar()
        }
        .onChange(of: browser.selectedSpaceID) {
            browser.commandFolderID = nil
        }
        // Include the Space even when both Spaces have the same visible tabs (or neither
        // has one), so PiP's per-window Space tracking never lags behind selection.
        .onChange(of: [browser.selectedSpaceID] + browser.visibleTabIDs) { previous, current in
            browser.library.videoPictureInPicture.visibleTabsChanged(in: browser, from: Array(previous.dropFirst()), to: Array(current.dropFirst()))
        }
        .onChange(of: automaticVideoPiP) { if !automaticVideoPiP { browser.library.videoPictureInPicture.stop() } }
        // A space set to Light or Dark switches the window as you move to it, or as you change its theme.
        .onChange(of: SpacePalette.appearance(for: browser.displayedThemeSpace)?.name) {
            if let window = browser.nsWindow { configure(window) }
        }
    }

    private func configure(_ window: NSWindow) {
        if browser.nsWindow !== window {
            if browser.isPrivateWindow {
                window.isRestorable = false
                let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Ark"
                window.title = "🕶︎  " + appName
                window.setAccessibilityTitle("Private window, " + appName)
            }
            browser.nsWindow = window
            // SwiftUI may exclude a WindowGroup's first window from the Window menu and Dock
            // window list. Every Ark browser window should be discoverable there.
            if window.isExcludedFromWindowsMenu { window.isExcludedFromWindowsMenu = false }
            // Each window keeps its own place; SwiftUI restores the frames.
            window.tabbingMode = .disallowed
            // Closing the window is what archives its tabs. SwiftUI's onDisappear can come late or
            // not at all, so listen to AppKit directly.
            browser.closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak browser] _ in
                MainActor.assumeIsolated {
                    browser?.cancelRecentTabCycle()
                    if let browser { browser.library.unregister(browser) }
                }
            }
            let other = browser.library.windows.first { $0 !== browser }?.nsWindow
            #if DEBUG
            if ProcessInfo.processInfo.environment["ARK_SNAPSHOT_FEATURE_URL"] == nil {
                WindowSizing.attach(window, isNew: browser.isNewWindow, like: other, drop: browser.detachedTabPosition)
            }
            #else
            WindowSizing.attach(window, isNew: browser.isNewWindow, like: other, drop: browser.detachedTabPosition)
            #endif
        }
        // Only what changed: this runs on every update of the window's view, and resetting title bar
        // properties makes AppKit lay the title bar out again (in full screen, a visible flicker).
        if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
        if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
        if window.isMovableByWindowBackground { window.isMovableByWindowBackground = false }
        // Windowed controls belong to the sidebar or strip. Only the system's drop-down
        // title bar owns them in full screen. AppKit rebuilds that bar on the way in and out.
        let fullScreen = window.styleMask.contains(.fullScreen) || browser.isFullScreen
        // Found while in a window, and kept: full screen moves the same buttons elsewhere.
        if !window.styleMask.contains(.fullScreen) {
            let found = WindowButtonsView.titleBarButtons(of: window)
            if found.count == 3 { browser.titleBarButtons = found }
        }
        for button in browser.titleBarButtons where button.isHidden == fullScreen {
            button.isHidden = !fullScreen
        }
        // A space set to Light or Dark keeps the whole window that way, sites included (WebKit follows
        // the view's appearance for prefers-color-scheme). Set on the content view, not the window: SwiftUI
        // resets NSWindow.appearance on its next update, which left a space stuck in Dark after going back
        // to Auto (the window read nil again, so nothing changed, while the views kept the dark scheme).
        let appearance = SpacePalette.appearance(for: browser.displayedThemeSpace)
        guard let content = window.contentView else { return }
        if content.appearance?.name != appearance?.name {
            // Cross-fade rather than snap, moving between a light space and a dark one.
            if window.isVisible, let layer = window.contentView?.superview?.layer ?? window.contentView?.layer {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.3
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layer.add(fade, forKey: "appearance")
            }
            content.appearance = appearance
        }
    }

    private func fullScreenChanged(_ note: Notification, to fullScreen: Bool) {
        guard let window = note.object as? NSWindow, window === browser.nsWindow else { return }
        if browser.isFullScreen != fullScreen { browser.isFullScreen = fullScreen }
        configure(window)
        // AppKit finishes moving the title bar after the notification; check the buttons once more.
        DispatchQueue.main.async { configure(window) }
    }
}

@MainActor
private struct SidebarPeekOverlay: View {
    @Environment(Browser.self) private var browser
    @Environment(\.colorScheme) private var scheme
    @State private var peekReveal: Task<Void, Never>?
    @State private var editingSpaceName = false
    let docked: Bool
    let revealAtEdge: Bool
    var onRight = false

    var body: some View {
        if !docked { peekingSidebar }
    }

    /// With the sidebar hidden, pointing at its window edge slides it over the page.
    private var peekingSidebar: some View {
        ZStack(alignment: onRight ? .trailing : .leading) {
            // The overlay can swallow the old gutter's exit event. Create a fresh tracking
            // area each time the sidebar closes, entirely outside the clickable page.
            if revealAtEdge && !browser.isSidebarPeeking {
                Color.clear
                    .frame(width: PageCard.inset)
                    .contentShape(.rect)
                    .background {
                        MacHoverArea { inside in
                            peekReveal?.cancel()
                            guard inside, !browser.isSidebarPeeking else { return }
                            peekReveal = Task { @MainActor in
                                try? await Task.sleep(for: .seconds(SidebarPeek.revealDwell))
                                guard !Task.isCancelled, NSEvent.pressedMouseButtons == 0,
                                      pointerInside(width: PageCard.inset) else { return }
                                withAnimation(Motion.peek) { browser.isSidebarPeeking = true }
                            }
                        }
                        .id(browser.isFullScreen)
                    }
            }
            if browser.isSidebarPeeking {
                let space = browser.displayedThemeSpace
                let surface = SpacePalette.surface(for: space, dark: scheme == .dark)
                Sidebar(isFloating: true)
                    .spaceContrast()
                    .frame(width: browser.floatingSidebarWidth)
                    .background(BrowserWindowBackground(
                        gradient: space.isPrivate ? nil : space.gradient,
                        color: Color(nsColor: surface.color), opacity: surface.opacity,
                        spaceID: space.id, isIntroHoldingSidebar: browser.isIntroHoldingSidebar,
                        presentation: .floating
                    ))
                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.2), radius: 16, x: onRight ? -4 : 4)
                    .overlay(alignment: onRight ? .leading : .trailing) {
                        FloatingSidebarDivider(onDrag: { delta in
                            browser.floatingSidebarResizeDelta = onRight ? -delta : delta
                        }, onEnd: { delta in
                            browser.floatingSidebarResizeDelta = onRight ? -delta : delta
                            browser.sidebarWidth = browser.floatingSidebarWidth
                            browser.floatingSidebarResizeDelta = 0
                        }, onReset: { browser.sidebarWidth = Sidebar.defaultWidth })
                            .frame(width: PageCard.inset)
                            .accessibilityHidden(true)
                    }
                    .padding(6)
                    .contentShape(.rect)
                    // Move the laid-out panel as a unit, including the lazy Favorites grid.
                    .geometryGroup()
                    .transition(.move(edge: onRight ? .trailing : .leading))
            }
        }
        .frame(maxHeight: .infinity)
        // The Rename menu item can leave the pointer beyond the sidebar's edge.
        .onPreferenceChange(SpaceNameEditingKey.self) { editingSpaceName = $0 }
        .onDisappear {
            peekReveal?.cancel()
            browser.floatingSidebarResizeDelta = 0
        }
        .task(id: browser.isSidebarPeeking) {
            guard browser.isSidebarPeeking else { return }
            var away: TimeInterval = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(SidebarPeek.checkEvery))
                guard !Task.isCancelled, browser.isSidebarPeeking else { return }
                let holds = SidebarPeek.Holds(pointerInside: pointerInside(width: browser.floatingSidebarWidth + 12),
                    popoverOpen: sidebarPopoverOpen || browser.sidebarMenuPresented,
                    tracking: RunLoop.main.currentMode == .eventTracking || NSEvent.pressedMouseButtons != 0,
                    heldOpen: editingSpaceName || browser.newFolderSpaceID != nil || browser.spacePendingDeletion != nil || browser.websiteProfileDraft != nil
                        || browser.draftSpace != nil
                        || browser.isIntroHoldingSidebar || Date() < browser.sidebarRevealHoldUntil)
                away = SidebarPeek.away(after: holds, previous: away, step: SidebarPeek.checkEvery)
                if SidebarPeek.shouldHide(away: away) {
                    withAnimation(Motion.peek) { browser.isSidebarPeeking = false }
                    return
                }
            }
        }
    }

    /// Where the pointer really is, rather than what the last hover event said.
    private func pointerInside(width: CGFloat) -> Bool {
        guard let window = browser.nsWindow, let content = window.contentView else { return false }
        let p = window.mouseLocationOutsideOfEventStream
        let inHorizontalRange = onRight ? p.x >= content.bounds.width - width && p.x <= content.bounds.width + 1
                                        : p.x >= -1 && p.x <= width
        return inHorizontalRange && p.y >= 0 && p.y <= content.bounds.height
    }

    private var sidebarPopoverOpen: Bool {
        browser.nsWindow?.childWindows?.contains {
            $0.isVisible && String(describing: type(of: $0)).contains("Popover")
        } == true
    }
}

private struct FloatingSidebarDivider: NSViewRepresentable {
    var onDrag: (CGFloat) -> Void
    var onEnd: (CGFloat) -> Void
    var onReset: () -> Void

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.divider = self }

    final class Handle: NSView {
        var divider: FloatingSidebarDivider?
        private var startX: CGFloat?

        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                startX = nil
                divider?.onReset()
            } else {
                startX = event.locationInWindow.x
            }
        }

        override func mouseDragged(with event: NSEvent) {
            if let startX { divider?.onDrag(event.locationInWindow.x - startX) }
        }

        override func mouseUp(with event: NSEvent) {
            if let startX { divider?.onEnd(event.locationInWindow.x - startX) }
            startX = nil
        }
    }
}

@MainActor
private struct BrowserCommandBarOverlay: View {
    let browser: Browser

    var body: some View {
        if let mode = browser.commandBar {
            CommandBar(mode: mode)
                .environment(browser)
                .id(mode == .editCurrent ? browser.currentTab?.id : nil)
                .id(mode)
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
        }
    }
}

@MainActor
private struct BrowserIntroOverlay: View {
    let browser: Browser

    var body: some View {
        if let phase = browser.intro {
            IntroOverlay(phase: phase)
                .environment(browser)
                .transition(.identity)
        }
    }
}

/// A concrete background view avoids a builder closure that captures actor-bound AppKit values
/// while SwiftUI updates the window graph.
@MainActor
struct BrowserWindowBackground: View {
    enum Presentation { case docked, plain, floating }
    @AppStorage(SpacePalette.sidebarGlassKey) private var glass = true
    @AppStorage(SpacePalette.tintEnabledKey) private var tintEnabled = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let gradient: SpaceGradient?
    let color: Color
    let opacity: Double
    let spaceID: UUID
    let isIntroHoldingSidebar: Bool
    let presentation: Presentation

    var body: some View {
        ZStack {
            if !glass || reduceTransparency || presentation == .plain {
                Color(nsColor: .windowBackgroundColor)
            } else {
                // Regular glass adapts to the backdrop behind the sidebar labels.
                Color.clear.glassEffect(.regular, in: .rect(cornerRadius: presentation == .floating ? 12 : 0))
                // A bright desktop can still show through dark glass (and vice versa).
                // Give the labels a stable base while letting the Space tint show above it.
                if scheme == .dark { Color.black.opacity(0.42) }
                else { Color.white.opacity(0.42) }
            }
            Group {
                if let gradient { gradient.surface.opacity(0.22) }
                else { color.opacity(opacity) }
            }
                .opacity(isIntroHoldingSidebar || !tintEnabled ? 0 : 1)
                .animation(Motion.spring, value: spaceID)
                .animation(.easeInOut(duration: 0.5), value: isIntroHoldingSidebar)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A new window (⌘N) takes the size of the window you were using, nudged down and right like a
/// cascade, or fills the screen's free space when no other window is open. Restored windows fill
/// the screen until the person sizes a window themselves; after that, SwiftUI's saved frames stand.
@MainActor
enum WindowSizing {
    private static let key = "windowSizedByPerson"
    private static var observing = false

    static func attach(_ window: NSWindow, isNew: Bool, like other: NSWindow?, drop: CGPoint? = nil) {
        if !observing {
            observing = true
            NotificationCenter.default.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: nil, queue: .main) { _ in
                UserDefaults.standard.set(true, forKey: key)
            }
        }
        guard drop != nil || isNew || !UserDefaults.standard.bool(forKey: key) else { return }
        // After SwiftUI has put back the saved frame (or placed the new window).
        Task { @MainActor in
            guard !window.styleMask.contains(.fullScreen) else { return }
            if let drop, let screen = NSScreen.screens.first(where: { $0.frame.contains(drop) }) {
                let bounds = screen.visibleFrame
                let size = other?.frame.size ?? window.frame.size
                let width = min(size.width, bounds.width), height = min(size.height, bounds.height)
                let below = UserDefaults.standard.string(forKey: "ark.sidebar.position") == "bottom"
                let x = min(max(bounds.minX, drop.x - width / 2), bounds.maxX - width)
                let y = min(max(bounds.minY, drop.y + (below ? -21 : 21 - height)), bounds.maxY - height)
                window.setFrame(CGRect(x: x, y: y, width: width, height: height), display: true, animate: false)
                return
            }
            if isNew, let other, other !== window, !other.styleMask.contains(.fullScreen), let screen = other.screen {
                var frame = other.frame.offsetBy(dx: 24, dy: -24)
                if !screen.visibleFrame.contains(frame) { frame = other.frame }
                window.setFrame(frame, display: true, animate: false)
                return
            }
            guard let screen = other?.screen ?? window.screen ?? NSScreen.main else { return }
            window.setFrame(screen.visibleFrame, display: true, animate: false)
        }
    }
}

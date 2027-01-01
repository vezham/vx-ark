import SwiftUI
import VxUpdates
import Observation
import WebKit
import BrowserCore
import WebKitEngine

struct BrowserCopyMenuState: Equatable {
    let selectionCount: Int
    let canCopyLink: Bool
    let canCopyMarkdown: Bool

    @MainActor init(_ browser: Browser) {
        let selection = browser.selectedSidebarTabs
        selectionCount = selection.count
        let hasPage = browser.glance != nil || browser.currentAddress != nil
        canCopyMarkdown = hasPage
        canCopyLink = selection.isEmpty ? hasPage : selection.contains { $0.url != nil || $0.loadError?.url != nil }
    }
}

extension FocusedValues {
    @Entry var browserCopyMenuState: BrowserCopyMenuState?
}

@MainActor
private final class SpaceMenuModel: NSObject, ObservableObject {
    @Published private(set) var spaces: [Space] = []
    private weak var library: Library?
    nonisolated(unsafe) private var windowObserver: NSObjectProtocol?
    private var observationGeneration: UInt = 0

    init(library: Library) {
        self.library = library
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(menuBeganTracking(_:)),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        windowObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.observe() }
        }
        observe()
    }

    deinit {
        if let windowObserver { NotificationCenter.default.removeObserver(windowObserver) }
    }

    @objc private func menuBeganTracking(_ note: Notification) {
        if let menu = note.object as? NSMenu, menu.title == "Spaces" { refresh(menu) }
    }

    private func observe() {
        guard let library else { return }
        observationGeneration &+= 1
        let generation = observationGeneration
        let visible = withObservationTracking {
            let spaces = library.activeWindow?.shownSpaces ?? library.regularSpaces
            _ = library.activeWindow?.selectedSpaceID
            for space in spaces {
                _ = space.name
                _ = space.symbol
            }
            _ = Shortcuts.shared.overrides
            return spaces
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.observationGeneration == generation else { return }
                self.observe()
            }
        }
        // Selection usually changes only the checkmark. Keep the command
        // hierarchy intact unless the displayed list or its order changed.
        if !spaces.elementsEqual(visible, by: { $0 === $1 }) { spaces = visible }
        DispatchQueue.main.async { [weak self] in
            if let menu = NSApp.mainMenu?.item(withTitle: "Spaces")?.submenu { self?.refresh(menu) }
        }
    }

    /// SwiftUI can retain an old Commands menu after a Space is renamed, reordered or added.
    /// Identify the Space section by its surrounding dividers, so duplicate names are safe.
    private func refresh(_ menu: NSMenu) {
        let dividers = menu.items.indices.filter { menu.items[$0].isSeparatorItem }
        guard let first = dividers.first, dividers.count >= 2 else { return }
        let rows = Array(menu.items[(first + 1)..<dividers[1]])
        let ids = spaces.map(\.id)
        if rows.compactMap({ $0.representedObject as? UUID }) != ids || rows.count != spaces.count {
            for item in rows { menu.removeItem(item) }
            for (index, space) in spaces.enumerated() {
                let item = NSMenuItem(title: space.name, action: #selector(selectSpace(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = space.id
                menu.insertItem(item, at: first + 1 + index)
            }
        }
        for (index, space) in spaces.enumerated() {
            let item = menu.items[first + 1 + index]
            item.title = space.name
            item.image = SpaceSymbolView(space.symbol).menuIcon
            #if compiler(>=6.4)
            if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
            #endif
            item.state = library?.activeWindow?.selectedSpaceID == space.id ? .on : .off
            Shortcuts.shared.applyKey(Shortcuts.shared.keys(for: .space(space.id), in: spaces).first, to: item)
        }
    }

    @objc private func selectSpace(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID, let browser = library?.activeWindow,
              let space = browser.shownSpaces.first(where: { $0.id == id }) else { return }
        browser.selectSpace(space)
    }
}

/// The menu bar. Keys come from `Shortcuts` (Settings › Shortcuts): Arc's by default, or Chrome's
/// or Safari's, plus your own changes. Menus act on the key window's browser; with no window
/// open, the ones that need one are off.
struct BrowserCommands: Commands {
    let library: Library
    let updates: VxUpdater
    #if DEBUG
    private let unavailableUpdates = VxUpdateMenuItems.Unavailable.openSettings
    #else
    private let unavailableUpdates = VxUpdateMenuItems.Unavailable.hidden
    #endif
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @FocusedValue(\.browser) private var focused
    @FocusedValue(\.browserCopyMenuState) private var focusedCopyMenu
    @AppStorage("ark.sidebar.position") private var sidebarPosition = "left"
    @AppStorage(Preferences.ninthTabKey) private var ninthTab = false
    @AppStorage(Preferences.spacesOnCommandKey) private var spacesOnCommand = false
    @AppStorage(WebKitEngine.systemAutoFillKey) private var preferSystemAutoFill = false
    @StateObject private var spaceMenu: SpaceMenuModel

    init(library: Library, updates: VxUpdater) {
        self.library = library
        self.updates = updates
        _spaceMenu = StateObject(wrappedValue: SpaceMenuModel(library: library))
    }

    private var browser: Browser? { focused ?? library.activeWindow }
    private var tab: BrowserTab? { browser?.currentTab }
    private var typingView: WKWebView? {
        library.controllers.values.lazy.compactMap { $0.page?.view as? WKWebView }.first
    }
    private var hasPage: Bool { tab?.url != nil }
    private var keys: Shortcuts { Shortcuts.shared }
    private var canOrganizeSpace: Bool {
        guard let browser else { return false }
        return !browser.isStandaloneWindow && !browser.currentSpace.isPrivate && browser.draftSpace == nil
    }
    private var closeTitle: String {
        guard let tab, !tab.isPrivate else { return "Close Tab" }
        if tab.isPinned { return "Unload Tab" }
        return tab.url == nil ? "Close Tab" : "Archive Tab"
    }

    // A split is saved as a unit, independently of any favourite for a single pane's URL.
    private var favouriteCommand: (title: String, enabled: Bool) {
        guard let browser, let tab, browser.canManageFavorite(for: tab), let url = tab.url else {
            return ("Add to Favourites", false)
        }
        if let split = browser.activeSplit {
            if browser.favorites.contains(where: { $0.id == split.favoriteID }) {
                return ("Remove Split from Favourites", true)
            }
            return ("Add Split to Favourites", browser.savedFavoriteSplit(split) != nil)
        }
        return (browser.isFavorite(url) ? "Remove from Favourites" : "Add to Favourites", true)
    }

    var body: some Commands {
        @Bindable var typing = library.pageTyping
        CommandGroup(replacing: .appTermination) {
            Button(ShortcutAction.quit.title) { AppDelegate.requestQuit() }
                .keyboardShortcut(keys.shortcut(.quit))
        }
        CommandGroup(replacing: .appSettings) {
            Button(ShortcutAction.preferences.title, systemImage: "gearshape") { openSettings() }
                .labelStyle(.titleAndIcon)
                .keyboardShortcut(keys.shortcut(.preferences))
        }
        CommandGroup(replacing: .appVisibility) {
            Button(ShortcutAction.hideArk.title) { NSApp.hide(nil) }
                .keyboardShortcut(keys.shortcut(.hideArk))
            Button("Hide Others") { NSApp.hideOtherApplications(nil) }
                .keyboardShortcut(keys.shortcut(.hideOthers))
            Button("Show All") { NSApp.unhideAllApplications(nil) }
        }
        CommandGroup(replacing: .appInfo) {
            Button(AboutArk.product.aboutTitle) { openWindow(id: AboutArk.windowID) }
            VxUpdateMenuItems(updates: updates, unavailable: unavailableUpdates) {
                browser?.nsWindow?.isKeyWindow == true ? browser?.windowKey : nil
            }
        }

        CommandGroup(replacing: .newItem) {
            Button("New Tab…") { newTab(.newTab) }
                .keyboardShortcut(keys.shortcut(.newTab))
            Button("New Window") { library.openWindow() }
                .keyboardShortcut(keys.shortcut(.newWindow))
            Button("Blank Window") { library.openWindow(.blank(browser?.currentSpace.id)) }
                .keyboardShortcut(keys.shortcut(.blankWindow))
            Button("New Private Window") { library.openWindow(.privateTab(nil)) }
                .keyboardShortcut(keys.shortcut(.privateTab))
            Button("New Little Ark Window") { library.showLinkPreview(nil, destination: browser?.currentSpace) }
                .keyboardShortcut(keys.shortcut(.littleArk))
            Button(browser?.reopenCommand?.title ?? "Reopen Closed Tab") { browser?.reopenClosedTab() }
                .keyboardShortcut(keys.shortcut(.reopen))
                .disabled(browser?.reopenCommand == nil)
            Button("Open Location…") { newTab(.editCurrent) }
                .keyboardShortcut(keys.shortcut(.openLocation))
            Button("Open Command Bar") { newTab(.commands) }
                .keyboardShortcut(keys.shortcut(.commands))
            Divider()
            Button("New Easel") { browser?.createEasel() }
                .keyboardShortcut(keys.shortcut(.newEasel))
                .disabled(browser == nil || browser?.currentSpace.isPrivate == true)
            Menu("New Document") {
                Button(ShortcutAction.newNote.title) { browser?.newDocument(inSplit: false) }
                    .keyboardShortcut(keys.shortcut(.newNote))
                    .disabled(browser == nil)
                Button(ShortcutAction.newNoteInSplit.title) { browser?.newDocument(inSplit: true) }
                    .keyboardShortcut(keys.shortcut(.newNoteInSplit))
                    .disabled(browser == nil)
                Button(ShortcutAction.chatGPTMessage.title) { browser?.perform(.chatGPTMessage) }
                    .keyboardShortcut(keys.shortcut(.chatGPTMessage))
                    .disabled(browser == nil)
            }
            Divider()
            Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut(keys.shortcut(.closeWindow))
            Button(closeTitle) {
                guard let window = NSApp.keyWindow else { return }
                if let preview = window.windowController as? LinkPreviewWindow {
                    preview.close()
                } else if let owner = library.window(for: window), let current = owner.currentTab {
                    _ = withAnimation(Motion.snappy) { owner.close(current) }
                } else {
                    window.performClose(nil)
                }
            }
            .keyboardShortcut(keys.shortcut(.close))
            Divider()
            Button(ShortcutAction.sharePage.title) { browser?.perform(.sharePage) }
                .keyboardShortcut(keys.shortcut(.sharePage))
                .disabled(browser?.shareablePageLink == nil)
            Menu("Capture and Mark Up") {
                Button("Select Area…") { browser?.selectPageArea(markup: true) }
                    .keyboardShortcut(keys.shortcut(.capture))
                Button(ShortcutAction.capturePortrait.title) { browser?.perform(.capturePortrait) }
                    .keyboardShortcut(keys.shortcut(.capturePortrait))
                Button("Visible Page") { browser?.captureVisiblePage(markup: true) }
                Button("Full Page") { browser?.copyFullPageImage(markup: true) }
                    .keyboardShortcut(keys.shortcut(.captureFullPage))
                Divider()
                Button("Copy Full Page Image") { browser?.copyFullPageImage() }
                    .disabled(!hasPage)
                Button("Capture Page to Easel") { browser?.capturePageToEasel() }
                    .disabled(tab?.isPrivate != false || !["http", "https"].contains(tab?.url?.scheme?.lowercased() ?? "") || browser?.isCapturingPage != false)
                Button("Copy Page Area…") { browser?.selectPageArea() }
                    .disabled(!hasPage)
                Button("Copy Page Element…") { browser?.selectPageElement() }
                    .disabled(!hasPage)
                Button("Save Full Page Image…") { browser?.copyFullPageImage(save: true) }
                    .disabled(!hasPage)
                Button("Save Page Area…") { browser?.selectPageArea(save: true) }
                    .disabled(!hasPage)
                Button("Save Page Element…") { browser?.selectPageElement(save: true) }
                    .disabled(!hasPage)
            }
            .disabled(!hasPage)
            Button("Save Page As…") { browser?.saveCurrentPage() }
                .keyboardShortcut(keys.shortcut(.savePage))
                .disabled(browser?.currentController?.page.view is WKWebView == false)
            Button("Print…") { browser?.printCurrentPage() }
                .keyboardShortcut(keys.shortcut(.printPage))
                .disabled(browser?.currentController?.page.view is WKWebView == false)
            Button("Translate Page…") { browser?.translationPresented = true }
                .disabled(!(browser?.currentController?.page.view is WKWebView) || !["https", "http"].contains(tab?.url?.scheme?.lowercased()))
            Button(browser?.currentPageInReadingList == true ? "Remove from Reading List" : "Save for Later") { browser?.toggleSavedSite() }
                .disabled(browser?.currentSpace.isPrivate != false || tab?.isPrivate != false
                          || !["http", "https"].contains(tab?.url?.scheme?.lowercased() ?? ""))
            Divider()
            Menu("Import and Export") {
                Button("Export Space Links…") { browser?.exportSpaceLinks() }
                    .disabled(browser?.canExportSpaceLinks != true)
                Button("Export All Spaces as Bookmarks…") { browser?.exportAllSpacesBookmarks() }
                    .disabled(browser == nil)
                Button("Export All Spaces Backup…") { browser?.exportAllSpacesBackup() }
                    .disabled(browser == nil)
                Button("Import Spaces Backup…") { browser?.importAllSpacesBackup() }
                    .disabled(browser == nil)
                Button("Import Arc Sidebar File…") { browser?.importArcSidebarFile() }
                    .disabled(browser?.canExportSpaceLinks != true)
                Button("Import Shared Link…") { browser?.importSharedLink() }
                    .disabled(browser?.canExportSpaceLinks != true)
                Button("Import Space Links or Bookmarks…") { browser?.importSpaceLinks() }
                    .disabled(browser == nil)
            }
        }

        CommandGroup(after: .pasteboard) {
            Button("Paste and Match Style") {
                NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: nil, from: nil)
            }
            .keyboardShortcut(keys.shortcut(.pasteMatchStyle))
            Divider()
            Button(ShortcutAction.pasteURLAsNewTab.title) { browser?.pasteURLAsNewTab() }
                .keyboardShortcut(keys.shortcut(.pasteURLAsNewTab))
                .disabled(browser == nil)
            let copy = focusedCopyMenu ?? browser.map(BrowserCopyMenuState.init)
            Button((copy?.selectionCount ?? 0) > 1 ? "Copy Links" : "Copy Link") { browser?.copySidebarLinksOrCurrent() }
                .keyboardShortcut(keys.shortcut(.copyLink))
                .disabled(copy?.canCopyLink != true)
            Button("Copy URL as Quote") { browser?.copyCurrentLinkAsQuote() }
                .keyboardShortcut(keys.shortcut(.copyQuote))
                .disabled(copy?.canCopyLink != true)
            Button("Copy Link as Markdown") { browser?.copyCurrentLinkAsMarkdown() }
                .keyboardShortcut(keys.shortcut(.copyMarkdown))
                .disabled(copy?.canCopyMarkdown != true)
        }

        CommandGroup(after: .textEditing) {
            Menu("Substitutions") {
                Button("Show Substitutions") { NSSpellChecker.shared.substitutionsPanel.orderFront(nil) }
                Divider()
                ForEach(PageSubstitution.allCases, id: \.self) { option in
                    Toggle(option.title, isOn: Binding(
                        get: { typing.substitutions.contains(option) },
                        set: { typing.setSubstitution(option, enabled: $0, in: typingView) }
                    ))
                    .id(typing.substitutions.contains(option))
                }
            }
            Menu("Spelling and Grammar") {
                Toggle("Correct Spelling Automatically", isOn: Binding(
                    get: { typing.correctSpelling },
                    set: { typing.setSpellingCorrection($0, in: typingView) }
                ))
                .id(typing.correctSpelling)
                Toggle("Show Inline Predictions", isOn: $typing.showInlinePredictions)
                    .id(typing.showInlinePredictions)
            }
            Divider()
            Button("Find…") { browser?.showFind() }
                .keyboardShortcut(keys.shortcut(.find))
                .disabled(!hasPage)
            Button(ShortcutAction.jumpToSelection.title) { browser?.perform(.jumpToSelection) }
                .keyboardShortcut(keys.shortcut(.jumpToSelection))
                .disabled(!hasPage)
            Button(ShortcutAction.findAndReplace.title) { browser?.perform(.findAndReplace) }
                .keyboardShortcut(keys.shortcut(.findAndReplace))
                .disabled(browser == nil)
            Button(ShortcutAction.findSelection.title) { browser?.perform(.findSelection) }
                .keyboardShortcut(keys.shortcut(.findSelection))
                .disabled(!hasPage)
            Button("Find Next") { browser?.findNext() }
                .keyboardShortcut(keys.shortcut(.findNext))
                .disabled(!hasPage)
            Button("Find Previous") { browser?.findNext(backwards: true) }
                .keyboardShortcut(keys.shortcut(.findPrevious))
                .disabled(!hasPage)
        }

        CommandGroup(replacing: .toolbar) {
            Button(browser?.sidebarToggleWillHide == false ? "Show Sidebar" : "Hide Sidebar") {
                guard let browser else { return }
                browser.toggleSidebar()
            }
            .keyboardShortcut(keys.shortcut(.sidebar))
            .disabled(browser == nil)
            Button(browser?.showsPageToolbar == false ? "Show Toolbar" : "Hide Toolbar") { browser?.perform(.toolbar) }
                .keyboardShortcut(keys.shortcut(.toolbar))
                .disabled(browser?.canTogglePageToolbar != true)
            if sidebarPosition == "left" || sidebarPosition == "right" {
                Button(browser?.currentSpace.pinsCollapsed == true ? "Expand Pinned Tabs" : "Collapse Pinned Tabs") {
                    browser?.togglePinnedSection()
                }
                .disabled(!canOrganizeSpace)
            }
            Button(browser?.panel == nil ? "Show Panel" : "Hide Panel") { browser?.togglePanel() }
                .keyboardShortcut(keys.shortcut(.panel))
                .disabled(browser == nil)
            Button("Notes") { browser?.showPanel("notes", toggles: true) }
                .keyboardShortcut(keys.shortcut(.notes))
                .disabled(browser == nil)
            Menu("Folders and Groups") {
                Button(ShortcutAction.collapseFolders.title) { browser?.perform(.collapseFolders) }
                    .keyboardShortcut(keys.shortcut(.collapseFolders))
                    .disabled(browser?.currentSpace.pinFolders.contains(where: { !$0.isCollapsed }) != true)
                Button(ShortcutAction.expandFolders.title) { browser?.perform(.expandFolders) }
                    .keyboardShortcut(keys.shortcut(.expandFolders))
                    .disabled(browser?.currentSpace.pinFolders.contains(where: { $0.isCollapsed }) != true)
                Button("Fold All Groups") { browser?.setAllTodayGroupsFolded(true) }
                    .disabled(browser?.canFoldAllTodayGroups != true)
                Button("Unfold All Groups") { browser?.setAllTodayGroupsFolded(false) }
                    .disabled(browser?.canUnfoldAllTodayGroups != true)
            }
            Divider()
            Button("Stop Loading") { browser?.stopLoading() }
                .keyboardShortcut(keys.shortcut(.stop))
                .disabled(browser?.glance.map { !$0.page.state.isLoading } ?? (tab?.isLoading != true))
            Button("Refresh the Page") { browser?.reload() }
                .keyboardShortcut(keys.shortcut(.reload))
                .disabled(browser?.glance.map { $0.url == nil } ?? !hasPage)
            Button("Force Refresh the Page") { browser?.reloadFromOrigin() }
                .keyboardShortcut(keys.shortcut(.hardReload))
                .disabled(browser?.glance.map { $0.url == nil } ?? !hasPage)
            Button(ShortcutAction.clearCookiesAndRefresh.title) { browser?.perform(.clearCookiesAndRefresh) }
                .keyboardShortcut(keys.shortcut(.clearCookiesAndRefresh))
                .disabled(browser?.canEmptyVisibleSiteCache != true)
            Button("Clear Cache and Refresh") { browser?.clearVisibleSiteDataAndReload(cookies: false) }
                .disabled(browser?.canEmptyVisibleSiteCache != true)
            Button(browser?.reloadWithoutCacheForVisiblePage == true ? "Use Cache for Site Reloads" : "Reload This Site Without Cache") {
                browser?.toggleReloadWithoutCacheForVisiblePage()
            }
            .disabled(browser?.canToggleReloadCache != true)
            Divider()
            Button("Add Split View") { browser?.addBlankSplitPane() }
                .keyboardShortcut(keys.shortcut(.addSplitPane))
                .disabled(browser?.canAddSplitPane != true)
            Button("Close This Split Pane") {
                if let browser, browser.activeSplit != nil, let tab = browser.currentTab { browser.close(tab) }
            }
            .keyboardShortcut(keys.shortcut(.closeSplitPane))
            .disabled(browser?.activeSplit == nil)
            Button(ShortcutAction.separateSplitPane.title) {
                if let browser, let tab = browser.currentTab { browser.removeSplitPane(tab) }
            }
            .keyboardShortcut(keys.shortcut(.separateSplitPane))
            .disabled(browser?.activeSplit == nil)
            Button("Expand Current Split") { browser?.expandCurrentSplit() }
                .disabled(browser?.activeSplit == nil)
            Menu("More Split Options") {
                Button("Split View With…") { browser?.isSplitPickerPresented = true }
                    .disabled(browser?.canChooseSplitPartner != true)
                Button(ShortcutAction.focusPreviousSplitPane.title) { browser?.focusAdjacentSplitPane(-1) }
                    .keyboardShortcut(keys.shortcut(.focusPreviousSplitPane))
                    .disabled(browser?.activeSplit == nil)
                Button(ShortcutAction.focusNextSplitPane.title) { browser?.focusAdjacentSplitPane(1) }
                    .keyboardShortcut(keys.shortcut(.focusNextSplitPane))
                    .disabled(browser?.activeSplit == nil)
                ForEach(Array([ShortcutAction.focusSplitPane1, .focusSplitPane2, .focusSplitPane3, .focusSplitPane4].enumerated()), id: \.offset) { index, action in
                    Button(action.title) { browser?.focusSplitPane(number: index + 1) }
                        .keyboardShortcut(keys.shortcut(action))
                        .disabled((browser?.activeSplit?.tabs.count ?? 0) <= index)
                }
                Button(ShortcutAction.focusOtherSplitPane.title) { browser?.focusOtherSplitPane() }
                    .keyboardShortcut(keys.shortcut(.focusOtherSplitPane))
                    .disabled(browser?.activeSplit == nil)
                Button(ShortcutAction.reverseSplitPanes.title) { browser?.reverseSplitPanes() }
                    .keyboardShortcut(keys.shortcut(.reverseSplitPanes))
                    .disabled(browser?.activeSplit == nil)
                Button("Separate Split Tabs") { browser?.separateSplit() }
                    .disabled(browser?.activeSplit == nil)
            }
            Divider()
            Button("Zoom In") { browser?.zoom(1) }
                .keyboardShortcut(keys.shortcut(.zoomIn))
            Button("Zoom Out") { browser?.zoom(-1) }
                .keyboardShortcut(keys.shortcut(.zoomOut))
            Button(browser?.isReaderShowing == true ? "Actual Size" : PageZoom.resetTitle) { browser?.zoom(0) }
                .keyboardShortcut(keys.shortcut(.zoomReset))
            Divider()
            Button("Picture in Picture") {
                if let browser, let tab = browser.currentTab {
                    browser.library.videoPictureInPicture.toggle(for: tab, in: browser)
                }
            }
            .keyboardShortcut(keys.shortcut(.pictureInPicture))
            .disabled(!hasPage)
            Button("Mini Player") {
                if let browser, let tab = browser.currentTab {
                    browser.library.videoMiniPlayer.toggle(for: tab, in: browser)
                }
            }
            .disabled(!hasPage)
            Button(browser?.isReaderShowing == true ? "Hide Reader" : "Show Reader") { browser?.toggleReader() }
                .keyboardShortcut(keys.shortcut(.reader))
                .disabled(!hasPage)
            Button(ShortcutAction.extensionsMenu.title) { browser?.openExtensionsMenu() }
                .keyboardShortcut(keys.shortcut(.extensionsMenu))
                .disabled(browser?.currentAddress == nil)
            Menu("Page Tools") {
                Button("Fill My Contact Details…") { browser?.fillMyContactDetails() }
                    .disabled(!hasPage)
                if !preferSystemAutoFill {
                    Button("Save Password from Page…") { browser?.savePasswordFromPage() }
                        .disabled(!hasPage)
                }
                Menu("Dark Page for This Site") {
                    Button("Automatic") { (browser?.currentController?.page as? WebKitPage)?.setDarkPageChoice(nil) }
                    Button("Always Darken") { (browser?.currentController?.page as? WebKitPage)?.setDarkPageChoice(true) }
                    Button("Keep Site Appearance") { (browser?.currentController?.page as? WebKitPage)?.setDarkPageChoice(false) }
                }
                .disabled((browser?.engine as? WebKitEngine)?.darkPagesEnabled != true || browser?.currentTab?.url == nil)
                Button("Edit Boosts…") { browser?.editSiteStyle() }
                    .disabled(browser?.editableSiteStyleHost == nil)
                Button("Hide Page Element…") { browser?.selectSiteElementToHide() }
                    .disabled(browser?.editableSiteStyleHost == nil)
                Button("Move or Resize Page Element…") { browser?.selectSiteElementToShape() }
                    .disabled(browser?.shapeableSiteHost == nil)
            }
            Button(browser?.blockingDisabledForCurrentSite == true ? "Turn Blockers On for This Site" : "Turn Blockers Off for This Site") {
                browser?.toggleBlockingForCurrentSite()
            }
            .disabled(!hasPage)
            Menu("Developer") {
                Button("View Page Source") { browser?.viewPageSource() }
                    .keyboardShortcut(keys.shortcut(.viewSource))
                    .disabled(!hasPage)
                Button("Web Inspector") { browser?.showWebInspector() }
                    .keyboardShortcut(keys.shortcut(.inspector))
                    .disabled(!hasPage)
                Button(ShortcutAction.networkInspector.title) { browser?.perform(.networkInspector) }
                    .keyboardShortcut(keys.shortcut(.networkInspector))
                    .disabled(!hasPage)
                Button("JavaScript Console") { browser?.showWebInspector(.console) }
                    .keyboardShortcut(keys.shortcut(.console))
                    .disabled(!hasPage)
                Button("Inspect Element") { browser?.showWebInspector(.element) }
                    .keyboardShortcut(keys.shortcut(.inspectElement))
                    .disabled(!hasPage)
                Button(browser?.developerModeForCurrentSite == true ? "Hide Developer Controls for This Site" : "Show Developer Controls for This Site") {
                    browser?.toggleDeveloperModeForCurrentSite()
                }
                .keyboardShortcut(keys.shortcut(.developerMode))
                .disabled(!hasPage)
            }
            Divider()
        }

        CommandGroup(replacing: .sidebar) { }
        browserMenus
    }

    // SwiftUI in the macOS 26 SDK accepts up to ten entries per CommandsBuilder.
    @CommandsBuilder private var browserMenus: some Commands {
        CommandMenu("Spaces") {
            Button("New Space…", systemImage: SpaceSymbolView.newSpaceIcon) {
                if let browser { browser.presentSpaceCreation() }
                else { library.openWindow(.createSpace) }
            }
            .labelStyle(.titleAndIcon)
            .keyboardShortcut(keys.shortcut(.newSpace))
            .disabled(browser?.currentSpace.isPrivate == true)
            Button("Edit Theme…") { browser?.spaceThemeFromMenu = browser?.currentSpace }
                .disabled(!canOrganizeSpace)
            Button("Rename Space…") { renameCurrentSpace() }
                .disabled(!canOrganizeSpace)
            if let browser, canOrganizeSpace, browser.currentSpace.id != Preferences.agentSpaceID {
                Menu("Change Profile") {
                    SpaceProfileChoices(browser: browser, space: browser.currentSpace)
                }
            }
            if sidebarPosition == "top" || sidebarPosition == "bottom" {
                Button(ShortcutAction.changeSpace.title) { browser?.perform(.changeSpace) }
                    .keyboardShortcut(keys.shortcut(.changeSpace))
                    .disabled(browser == nil || browser?.isStandaloneWindow == true || browser?.isPrivateWindow == true)
            }
            Button("Next Space") { browser?.selectAdjacentSpace(1) }
                .keyboardShortcut(keys.shortcut(.nextSpace))
            Button("Previous Space") { browser?.selectAdjacentSpace(-1) }
                .keyboardShortcut(keys.shortcut(.previousSpace))
            Divider()
            ForEach(spaceMenu.spaces) { space in
                Button { browser?.performShortcut(.space(space.id), flags: []) } label: {
                    SpaceSymbolView(space.symbol).menuLabel(space.name)
                }
                .keyboardShortcut(keys.keys(for: .space(space.id), in: spaceMenu.spaces).first?.keyboardShortcut)
            }
            Divider()
            Button(ShortcutAction.manageSpaces.title) { browser?.perform(.manageSpaces) }
                .keyboardShortcut(keys.shortcut(.manageSpaces))
                .disabled(browser == nil)
            Button("Close Private Tabs") { if let browser { browser.closePrivateSpace() } else { library.closePrivateSpace() } }
                .disabled(browser?.privateSpace == nil)
        }

        CommandMenu("Tabs") {
            Button("New Tab…") { newTab(.newTab) }
            let pinTargets = if let browser, let tab { browser.pinTargets(for: tab) } else { [BrowserTab]() }
            let pinAction = tab?.isPinned == true ? "Unpin" : "Pin"
            Button(pinTargets.count > 1 ? "\(pinAction) \(pinTargets.count) Tabs" : "\(pinAction) Tab") {
                if let browser, let tab { withAnimation(Motion.snappy) { browser.pinTabs(from: tab) } }
            }
            .keyboardShortcut(keys.shortcut(.pin))
            .disabled(pinTargets.isEmpty)
            Button(ShortcutAction.newFolder.title) { browser?.perform(.newFolder) }
                .keyboardShortcut(keys.shortcut(.newFolder))
                .disabled(!canOrganizeSpace)
            let favourite = favouriteCommand
            Button(favourite.title) { browser?.toggleFavoriteForCurrentTab() }
                .keyboardShortcut(keys.shortcut(.favourite))
                .disabled(!favourite.enabled)
            Divider()
            Button("Next Tab") { browser?.selectAdjacentTab(1) }
                .keyboardShortcut(keys.shortcut(.nextTab))
            Button("Previous Tab") { browser?.selectAdjacentTab(-1) }
                .keyboardShortcut(keys.shortcut(.previousTab))
            let reveal = tab?.isPinned == true ? "Reveal Tab in Bookmarks" : "Reveal Tab in Tab Bar"
            Button(Preferences.usesHorizontalTabBar ? reveal : ShortcutAction.revealTabInSidebar.title) { browser?.revealCurrentTab() }
                .keyboardShortcut(keys.shortcut(.revealTabInSidebar) ?? keys.shortcut(.revealCurrentTab))
                .disabled(tab == nil)
            Menu("Switch Tab") {
                Button(ShortcutAction.tabSwitcherForward.title) { browser?.controlTab(1) }
                    .keyboardShortcut(keys.shortcut(.tabSwitcherForward))
                Button(ShortcutAction.tabSwitcherBackward.title) { browser?.controlTab(-1) }
                    .keyboardShortcut(keys.shortcut(.tabSwitcherBackward))
                Button(ShortcutAction.lastUsedTab.title) { browser?.selectLastUsedTab() }
                    .keyboardShortcut(keys.shortcut(.lastUsedTab))
                    .disabled(browser?.lastUsedTab == nil)
                Button(ShortcutAction.recentTabs.title) { browser?.showRecentTabs() }
                    .keyboardShortcut(keys.shortcut(.recentTabs))
                    .disabled((browser?.orderedTabs.count ?? 0) < 2)
                Divider()
                ForEach(1...9, id: \.self) { n in
                    Button(n == 9 && !ninthTab ? "Last Tab" : "Tab \(n)") { browser?.selectTab(number: n) }
                        .keyboardShortcut(keys.shortcut(ShortcutAction.sidebarItems[n - 1]))
                }
            }
            Divider()
            Button(ShortcutAction.duplicateTab.title) { browser?.perform(.duplicateTab) }
                .keyboardShortcut(keys.shortcut(.duplicateTab))
                .disabled(tab == nil)
            Button("Move Tab to New Window") { if let tab { browser?.openInNewWindow(tab) } }
                .disabled(tab == nil)
            Button("Add Page to New Tab Sites") {
                if let browser, let tab { browser.addPageToNewTabTiles(tab) }
            }
            .disabled(!hasPage || tab?.isPrivate != false)
            Button("Reset Tab to Original URL") {
                if let browser, let tab = browser.currentTab { browser.returnToPinnedPage(tab) }
            }
            .keyboardShortcut(keys.shortcut(.resetPinnedTab))
            .disabled(tab?.canReturnToPinnedPage != true)
            Divider()
            Button("Close Other Tabs") { if let browser, let tab { browser.closeOtherTabs(than: tab) } }
                .keyboardShortcut(keys.shortcut(.closeOthers))
                .disabled(tab.map { browser?.otherTodayTabs(than: $0).isEmpty != false } ?? true)
            Button("Clear Today") { if let browser { withAnimation(Motion.snappy) { browser.clearToday() } } }
                .keyboardShortcut(keys.shortcut(.clearToday))
                .disabled(browser.map { $0.clearableTodayTabs(in: $0.currentSpace).isEmpty } != false)
            Button(ShortcutAction.resetSpacePins.title) { browser?.perform(.resetSpacePins) }
                .keyboardShortcut(keys.shortcut(.resetSpacePins))
                .disabled(!canOrganizeSpace || browser?.currentSpace.pinned.contains(where: \.canReturnToPinnedPage) != true)
        }

        CommandMenu("Archive") {
            Button("Go Back") { browser?.goBack() }
                .keyboardShortcut(keys.historyMenuShortcut(for: .back))
                .disabled(browser?.glance.map { !$0.page.state.canGoBack } ?? (tab?.canGoBack != true && browser?.isReaderShowing != true))
            Button("Go Forward") { browser?.goForward() }
                .keyboardShortcut(keys.historyMenuShortcut(for: .forward))
                .disabled(browser?.glance.map { !$0.page.state.canGoForward } ?? (tab?.canGoForward != true))
            Divider()
            Button("View History") { browser?.openHistoryTab() }
                .keyboardShortcut(keys.shortcut(.history))
                .disabled(browser?.isPrivateWindow != false)
            Button("View Storage…") { browser?.showPanel("archive") }
                .keyboardShortcut(keys.shortcut(.archive))
                .disabled(browser?.isPrivateWindow != false)
            Button(ShortcutAction.clearArchive.title) { browser?.perform(.clearArchive) }
                .keyboardShortcut(keys.shortcut(.clearArchive))
                .disabled(browser?.hasClosedTabsInProfile != true)
        }

        if Set(library.regularSpaces.map(\.websiteProfileID)).count > 1 {
            CommandMenu("Profiles") {
                Button("Next Profile") { browser?.selectAdjacentWebsiteProfile(1) }
                    .keyboardShortcut(keys.shortcut(.nextProfile))
                Button("Previous Profile") { browser?.selectAdjacentWebsiteProfile(-1) }
                    .keyboardShortcut(keys.shortcut(.previousProfile))
            }
        }

        CommandGroup(replacing: .help) {
            Button("Welcome to Ark") { browser?.openWelcome(playingIntro: true) }
                .disabled(browser == nil)
        }

        CommandGroup(before: .windowList) {
            Button("Library") { browser?.openLibrary() }
                .keyboardShortcut(keys.shortcut(.library))
                .disabled(browser == nil)
            Button("Downloads") { browser?.openDownloads(toggles: true) }
                .keyboardShortcut(keys.shortcut(.downloads))
                .disabled(browser == nil)
            Divider()
        }
    }

    private func renameCurrentSpace() {
        guard canOrganizeSpace, let browser, let window = browser.nsWindow else { return }
        let space = browser.currentSpace
        let field = NSTextField(string: space.name)
        field.frame.size = NSSize(width: 260, height: 24)
        let alert = NSAlert()
        alert.messageText = "Rename Space"
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard response == .alertFirstButtonReturn, !name.isEmpty, name != space.name,
                  browser.library.spaces.contains(where: { $0 === space }) else { return }
            space.name = name
            browser.scheduleSave()
        }
    }

    /// Cmd-T and friends. With every window closed they open a fresh one.
    private func newTab(_ mode: CommandBarMode) {
        if let browser { browser.showCommandBar(mode) } else { library.openWindow() }
    }
}

enum PageSubstitution: String, CaseIterable {
    case quotes = "WebAutomaticQuoteSubstitutionEnabled"
    case dashes = "WebAutomaticDashSubstitutionEnabled"
    case replacement = "WebAutomaticTextReplacementEnabled"

    var title: String {
        switch self {
        case .quotes: "Smart Quotes"
        case .dashes: "Smart Dashes"
        case .replacement: "Text Replacement"
        }
    }

    var action: Selector {
        switch self {
        case .quotes: NSSelectorFromString("toggleAutomaticQuoteSubstitution:")
        case .dashes: NSSelectorFromString("toggleAutomaticDashSubstitution:")
        case .replacement: NSSelectorFromString("toggleAutomaticTextReplacement:")
        }
    }
}

@MainActor
@Observable final class PageTyping {
    static let spellingKey = "WebAutomaticSpellingCorrectionEnabled"
    static let predictionsKey = "NSAutomaticInlinePredictionEnabled"

    private(set) var correctSpelling = UserDefaults.standard.object(forKey: PageTyping.spellingKey) as? Bool
        ?? NSSpellChecker.isAutomaticSpellingCorrectionEnabled
    var showInlinePredictions = UserDefaults.standard.object(forKey: predictionsKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(showInlinePredictions, forKey: Self.predictionsKey) }
    }

    private(set) var substitutions: Set<PageSubstitution>

    init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            PageSubstitution.quotes.rawValue: false,
            PageSubstitution.dashes.rawValue: false,
            PageSubstitution.replacement.rawValue: NSSpellChecker.isAutomaticTextReplacementEnabled
        ])
        substitutions = Set(PageSubstitution.allCases.filter { defaults.bool(forKey: $0.rawValue) })
    }

    func setSubstitution(_ option: PageSubstitution, enabled: Bool, in view: WKWebView?) {
        setWebKitPreference(option.rawValue, action: option.action, enabled: enabled, in: view)
        if enabled { substitutions.insert(option) } else { substitutions.remove(option) }
    }

    func setSpellingCorrection(_ enabled: Bool, in view: WKWebView?) {
        setWebKitPreference(Self.spellingKey, action: NSSelectorFromString("toggleAutomaticSpellingCorrection:"),
                            enabled: enabled, in: view)
        correctSpelling = enabled
    }

    private func setWebKitPreference(_ key: String, action: Selector, enabled: Bool, in existingView: WKWebView?) {
        let defaults = UserDefaults.standard
        let view = existingView ?? WKWebView(frame: .zero)
        if view.responds(to: action) {
            // WebKit caches this setting. Its menu action writes the resulting value back.
            defaults.removeObject(forKey: key)
            view.perform(action, with: nil)
            if let current = defaults.object(forKey: key) as? Bool, current != enabled {
                view.perform(action, with: nil)
            }
        }
        defaults.set(enabled, forKey: key)
    }
}

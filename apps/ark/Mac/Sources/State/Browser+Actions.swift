import VxCommands
import AppKit
import SwiftUI
import WebKit
import BrowserCore
import BrowserEngine
import WebKitEngine
import Suggest
import UniformTypeIdentifiers

extension Browser {
    // MARK: Command bar

    func showCommandBar(_ mode: CommandBarMode) {
        if pendingSplit != nil, mode != .editCurrent { dismissCommandBar() }
        // Install the native field before returning to AppKit's key event loop.
        defer { nsWindow?.contentView?.layoutSubtreeIfNeeded() }
        extensionNewTabFocusWatch = nil
        if mode == .newTab, !currentSpace.isPrivate {
            let selected = UserDefaults.standard.string(forKey: "ark.newTabExtension") ?? ""
            if !selected.isEmpty,
               let extensionPage = library.extensions.first(where: { $0.id == selected })?.newTabURL {
                let tab = newTab(url: extensionPage)
                extensionNewTabFocusWatch = ExtensionNewTabFocusWatch(tabID: tab.id)
                commandBar = .editCurrent
                return
            }
        }
        // Editing needs a page; with none it's just a new tab.
        commandBar = mode == .editCurrent && currentTab == nil ? .newTab : mode
    }

    /// A picked suggestion, favourite or Return in the command bar.
    func perform(_ action: SuggestionAction, mode: CommandBarMode, source: Frecency.VisitSource = .typed,
                 rememberTypedAddress: Bool = false, guessedAddress: Bool = false) {
        switch action {
        case .open, .search: commandBar = nil
        case .switchToTab, .openFavorite, .command: dismissCommandBar()
        }
        switch action {
        case .switchToTab(let id, _):
            if let tab = spaces.flatMap(\.allTabs).first(where: { $0.id == id }) { select(tab) }
            else if let tab = archive.first(where: { $0.id == id }) { restoreFromArchive(tab) }
        case .openFavorite(let id, _):
            if let favorite = favorites.first(where: { $0.id == id }) { open(favorite) }
        case .open(let url):
            navigate(to: url, replacing: mode == .editCurrent, source: source, rememberTypedAddress: rememberTypedAddress,
                     guessedAddress: guessedAddress)
        case .search(let q):
            // "!yt cats" goes straight to YouTube, even when it arrives as a plain search.
            let url = settings.searchShortcuts.lazy.compactMap { $0.resolve(q) }.first
                ?? Bangs.resolve(q)?.url ?? settings.searchEngine.searchURL(for: q)
            navigate(to: url, replacing: mode == .editCurrent, source: source)
        case .command(let id):
            run(command: id)
        }
    }

    /// A deliberately typed URL for another installed app (for example `vnc://` or `ssh://`).
    /// Keep unknown schemes as web searches unless Launch Services identifies a different app.
    /// Page initiated handoffs use the separate permission flow in `Browser.handOff`.
    func handOffTypedAppAddress(_ typed: String) -> Bool {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace),
              let delimiter = text.range(of: "://") else { return false }
        let scheme = String(text[..<delimiter.lowerBound]).lowercased()
        let webKitSchemes: Set<String> = ["http", "https", "file", "about", "data", "ark"]
        guard !webKitSchemes.contains(scheme), !["javascript", "blob"].contains(scheme),
              scheme.first?.isLetter == true,
              scheme.allSatisfy({ $0.isLetter || $0.isNumber || "+-.".contains($0) }),
              let url = URL(string: text), url.scheme?.lowercased() == scheme,
              let appURL = NSWorkspace.shared.urlForApplication(toOpen: url),
              Bundle(url: appURL)?.bundleIdentifier != Bundle.main.bundleIdentifier,
              NSWorkspace.shared.open(url) else { return false }
        commandBar = nil
        return true
    }

    @discardableResult
    func navigate(to url: URL, replacing: Bool, source: Frecency.VisitSource, rememberTypedAddress: Bool = false,
                  guessedAddress: Bool = false) -> BrowserTab? {
        if let site = SiteDetailsPage.site(for: url) { openSiteSettings(for: site); return nil }
        if let page = ArkInfoPage(url) { openInfoTab(page); return nil }
        if BrowsingHistoryPage.matches(url) { openHistoryTab(); return nil }
        if url == DownloadsPresentation.tabURL { openDownloadsTab(); return nil }
        if LibraryPage.isLibrary(url) { openLibrary(LibraryPage.target(url)); return nil }
        let reuseStartupTab = privateStartupTab.map { tab in
            tab === currentTab && tab.isPrivate && tab.url == nil && !tab.isLoading && tab.loadError == nil
                && tab.customTitle == nil && split(containing: tab.id, in: currentSpace) == nil
                && currentSpace.today.filter(lists).count == 1
        } ?? false
        privateStartupTab = nil
        if replacing || reuseStartupTab, let tab = currentTab {
            if isReaderShowing { closeReader() }
            controller(for: tab).load(url, source: source, rememberTypedAddress: rememberTypedAddress, guessedAddress: guessedAddress)
            return tab
        } else {
            let tab = newTab(url: url, source: source)
            if rememberTypedAddress { controller(for: tab).rememberTypedAddress(url, guessed: guessedAddress) }
            return tab
        }
    }

    /// Return a pinned tab to the URL it had when first pinned.
    func returnToPinnedPage(_ tab: BrowserTab, keepingCurrentPage: Bool = false) {
        guard tab.canReturnToPinnedPage, let home = tab.pinnedHomeURL, let space = space(containing: tab) else { return }
        select(tab)
        if keepingCurrentPage, let current = tab.url {
            let inSplit = space.splitPair?.contains(tab.id) == true ||
                library.windows.contains { $0.split(containing: tab.id, in: space) != nil }
            if !inSplit, !tab.isPrivate, tab.favoriteID == nil {
                let owner = library.window(showing: tab) ?? self
                owner.commandClickPin(tab)
                return
            }
            // A split keeps its pin's identity so returning home preserves its pane and layout.
            library.openInNewTab(current, from: tab, foreground: false)
        }
        library.controller(for: tab).load(home, source: .typed)
    }

    /// Commands that make sense right now, matched by what you type in the command bar.
    func availableCommands() -> [BrowserCommand] {
        let paste = ShortcutAction.pasteURLAsNewTab
        var out = [BrowserCommand(id: paste.rawValue, title: paste.title, keywords: ["clipboard", "link", "address"])]
        let selected = selectedSidebarTabs
        if !selected.isEmpty {
            out.append(BrowserCommand(id: "copy-link", title: selected.count > 1 ? "Copy Links" : "Copy Link",
                                      subtitle: "Sidebar selection", keywords: ["urls", "addresses", "share"]))
        }
        if let link = visibleLinkForCopy {
            if selected.isEmpty {
                let copied = link.preserveURL ? link.url : linkForCopy(link.url)
                out.append(BrowserCommand(id: "copy-link", title: "Copy Link", subtitle: copied.absoluteString, keywords: ["url", "share"]))
            }
            out.append(BrowserCommand(id: "copy-markdown", title: "Copy Link as Markdown", keywords: ["url", "md", "share"]))
        }
        if let tab = currentTab {
            out.append(BrowserCommand(id: ShortcutAction.renameCurrentTab.rawValue, title: ShortcutAction.renameCurrentTab.title, keywords: ["name", "tab"]))
            out.append(BrowserCommand(id: ShortcutAction.revealCurrentTab.rawValue, title: ShortcutAction.revealCurrentTab.title,
                                      keywords: ["sidebar", "locate", "show tab"]))
            if tab.canReturnToPinnedPage {
                out.append(BrowserCommand(id: ShortcutAction.resetPinnedTab.rawValue, title: ShortcutAction.resetPinnedTab.title,
                                          keywords: ["pin", "home", "restore", "address"]))
            }
            if !tab.isPrivate && !isStandaloneWindow {
                out.append(BrowserCommand(id: "pin", title: tab.isPinned ? "Unpin Tab" : "Pin Tab", keywords: ["tab"]))
            }
            if let group = activeSplit, !isStandaloneWindow {
                if savedFavoriteSplit(group) != nil && !favorites.contains(where: { $0.id == group.favoriteID }) {
                    out.append(BrowserCommand(id: "favorite-split", title: "Add Split to Favourites", keywords: ["favorite", "star"]))
                }
            } else if canManageFavorite(for: tab), let url = tab.url, !isFavorite(url) {
                out.append(BrowserCommand(id: "favourite", title: "Add to Favourites", subtitle: tab.displayTitle,
                                          keywords: ["favorite", "star", "bookmark"]))
            }
            out.append(BrowserCommand(id: "close", title: "Close Tab", keywords: ["tab"]))
            if let url = tab.url {
                out.append(BrowserCommand(id: ShortcutAction.savePage.rawValue, title: "Save Page As…", keywords: ["archive", "offline", "webarchive"]))
                out.append(BrowserCommand(id: ShortcutAction.capturePortrait.rawValue, title: ShortcutAction.capturePortrait.title, keywords: ["screenshot", "frame"]))
                out.append(BrowserCommand(id: ShortcutAction.captureFullPage.rawValue, title: ShortcutAction.captureFullPage.title, keywords: ["capture", "screenshot", "markup"]))
                out.append(BrowserCommand(id: "copy-page-image", title: "Copy Full Page Image", keywords: ["capture", "screenshot", "png"]))
                out.append(BrowserCommand(id: "copy-page-area", title: "Copy Page Area…", keywords: ["capture", "region", "screenshot", "png"]))
                out.append(BrowserCommand(id: "copy-page-element", title: "Copy Page Element…", keywords: ["capture", "element", "screenshot", "png"]))
                out.append(BrowserCommand(id: "save-page-image", title: "Save Full Page Image…", keywords: ["capture", "screenshot", "png"]))
                if !tab.isPrivate, ["http", "https"].contains(url.scheme?.lowercased() ?? ""), !isCapturingPage {
                    out.append(BrowserCommand(id: "capture-page-to-easel", title: "Capture Page to Easel", keywords: ["capture", "screenshot", "board"]))
                }
                out.append(BrowserCommand(id: "save-page-area", title: "Save Page Area…", keywords: ["capture", "region", "screenshot", "png"]))
                out.append(BrowserCommand(id: "save-page-element", title: "Save Page Element…", keywords: ["capture", "element", "screenshot", "png"]))
                out.append(BrowserCommand(id: "find", title: "Find on Page", keywords: ["search", "text"]))
                out.append(BrowserCommand(id: "reader", title: isReaderShowing ? "Hide Reader" : "Show Reader",
                                          keywords: ["article", "reading", "clean"]))
                out.append(BrowserCommand(id: ShortcutAction.pictureInPicture.rawValue,
                                          title: ShortcutAction.pictureInPicture.title,
                                          keywords: ["video", "float", "mini player", "pip"]))
                out.append(BrowserCommand(id: "mini-player", title: "Mini Player",
                                          keywords: ["video", "float", "mini player", "controls"]))
                out.append(BrowserCommand(id: "tab-window", title: "Move Tab to New Window", keywords: ["window", "detach"]))
                out.append(BrowserCommand(id: "zoom-in", title: "Zoom In", keywords: ["bigger", "larger", "text size"]))
                out.append(BrowserCommand(id: "zoom-out", title: "Zoom Out", keywords: ["smaller", "text size"]))
                out.append(BrowserCommand(id: "zoom-reset", title: isReaderShowing ? "Actual Size" : PageZoom.resetTitle, keywords: ["zoom", "reset"]))
                out.append(BrowserCommand(id: "blockers", title: blockingDisabledForCurrentSite ? "Turn Blockers On for This Site" : "Turn Blockers Off for This Site",
                                          keywords: ["ads", "adblock", "trackers", "content blocker"]))
                if shareablePageLink != nil {
                    out.append(BrowserCommand(id: "share", title: "Share…", keywords: ["send"]))
                }
                if library.developerTools {
                    out.append(BrowserCommand(id: "inspector", title: "Web Inspector", keywords: ["developer", "devtools", "inspect", "console"]))
                }
            }
            for s in regularSpaces where s.id != selectedSpaceID && !tab.isPrivate {
                out.append(BrowserCommand(id: "move:" + s.id.uuidString, title: "Move Tab to \(s.name)", subtitle: "Space", keywords: ["space"]))
            }
        }
        if (glance == nil ? currentTab?.url : glance?.url) != nil {
            out.append(BrowserCommand(id: "reload", title: "Reload Page", keywords: ["refresh"]))
        }
        if canToggleReloadCache {
            out.append(BrowserCommand(id: ShortcutAction.clearCookiesAndRefresh.rawValue, title: ShortcutAction.clearCookiesAndRefresh.title, keywords: ["site", "reload"]))
            out.append(BrowserCommand(id: "toggle-reload-cache", title: reloadWithoutCacheForVisiblePage ? "Use Cache for Site Reloads" : "Reload This Site Without Cache", keywords: ["developer", "cache", "refresh"]))
        }
        if let currentTab, !otherTodayTabs(than: currentTab).isEmpty {
            out.append(BrowserCommand(id: "close-others", title: "Close Other Tabs", keywords: ["tabs", "clean"]))
        }
        if canFoldAllTodayGroups {
            out.append(BrowserCommand(id: "fold-all-groups", title: "Fold All Groups", keywords: ["collapse", "tabs"]))
        }
        if canUnfoldAllTodayGroups {
            out.append(BrowserCommand(id: "unfold-all-groups", title: "Unfold All Groups", keywords: ["expand", "tabs"]))
        }
        if lastUsedTab != nil {
            out.append(BrowserCommand(id: ShortcutAction.lastUsedTab.rawValue, title: ShortcutAction.lastUsedTab.title, keywords: ["previous", "recent", "switch"]))
        }
        if orderedTabs.count > 1 {
            out.append(BrowserCommand(id: ShortcutAction.recentTabs.rawValue, title: ShortcutAction.recentTabs.title,
                                      keywords: ["switch", "preview", "tab"]))
        }
        if canExportSpaceLinks {
            out.append(BrowserCommand(id: "export-space-links", title: "Export Space Links…", keywords: ["save", "tabs", "bookmarks", "json"]))
        }
        out.append(BrowserCommand(id: "export-all-spaces", title: "Export All Spaces as Bookmarks…", keywords: ["save", "tabs", "bookmarks", "html"]))
        if !currentSpace.isPrivate && !isStandaloneWindow {
            for folder in currentSpace.pinFolders where folder.feed == nil {
                let path = currentSpace.pinFolderName(folder)
                out.append(BrowserCommand(id: "open-folder:" + folder.id.uuidString, title: "Open " + folder.name,
                                          subtitle: currentSpace.name + " / " + path, keywords: ["folder", path]))
            }
            out.append(BrowserCommand(id: "github-pull-requests", title: "GitHub Pull Requests Live Folder", subtitle: "Sidebar", keywords: ["github", "pull", "review", "live folder"]))
        }
        if canExportSpaceLinks { out.append(BrowserCommand(id: "import-arc-sidebar-file", title: "Import Arc Sidebar File…", keywords: ["migration", "markdown", "json", "Arc Data Export"])) }
        out.append(BrowserCommand(id: "import-space-links", title: "Import Space Links or Bookmarks…", keywords: ["restore", "tabs", "bookmarks", "json"]))
        if let host = editableSiteStyleHost {
            out.append(BrowserCommand(id: "edit-site-style", title: "Edit Boosts…", subtitle: host, keywords: ["css", "site style", "customize"]))
            out.append(BrowserCommand(id: "hide-site-element", title: "Hide Page Element…", keywords: ["boost", "element", "customize"]))
        }
        if shapeableSiteHost != nil { out.append(BrowserCommand(id: "shape-site-element", title: "Move or Resize Page Element…", keywords: ["boost", "element", "customize"])) }
        if currentAddress != nil {
            if Preferences.usesHorizontalTabBar {
                out.append(BrowserCommand(id: "site-controls", title: "Site Controls", keywords: ["permissions", "developer mode", "site settings"]))
            }
            out.append(BrowserCommand(id: ShortcutAction.extensionsMenu.rawValue, title: ShortcutAction.extensionsMenu.title, keywords: ["extension", "toolbar", "add-on"]))
        }
        if canAddSplitPane {
            out.append(BrowserCommand(id: ShortcutAction.addSplitPane.rawValue, title: ShortcutAction.addSplitPane.title,
                                      keywords: ["new", "pane", "split", "side by side"]))
        }
        if canChooseSplitPartner {
            out.append(BrowserCommand(id: "split-view", title: "Split View With…", keywords: ["pane", "side by side", "stack"]))
        }
        if let split = activeSplit {
            let paneActions: [ShortcutAction] = [.focusSplitPane1, .focusSplitPane2, .focusSplitPane3, .focusSplitPane4]
            for action in paneActions.prefix(split.tabs.count) {
                out.append(BrowserCommand(id: action.rawValue, title: action.title, keywords: ["focus", "split", "pane"]))
            }
            out.append(BrowserCommand(id: ShortcutAction.focusOtherSplitPane.rawValue, title: ShortcutAction.focusOtherSplitPane.title, keywords: ["next", "cycle", "pane"]))
            out.append(BrowserCommand(id: ShortcutAction.reverseSplitPanes.rawValue, title: ShortcutAction.reverseSplitPanes.title, keywords: ["swap", "order", "pane"]))
            out.append(BrowserCommand(id: "expand-current-split", title: "Expand Current Split", keywords: ["maximize", "pane", "unsplit"]))
            out.append(BrowserCommand(id: ShortcutAction.separateSplitPane.rawValue, title: ShortcutAction.separateSplitPane.title, keywords: ["detach", "pane", "unsplit"]))
            out.append(BrowserCommand(id: "separate-split", title: "Separate Split Tabs", keywords: ["pane", "unsplit"]))
        }
        if !clearableTodayTabs(in: currentSpace).isEmpty {
            out.append(BrowserCommand(id: "clear-today", title: "Clear Today's Tabs", keywords: ["tabs", "clean", "close all"]))
        }
        if let reopen = reopenCommand {
            out.append(BrowserCommand(id: "reopen", title: reopen.title, subtitle: reopen.subtitle, keywords: ["undo", "restore"]))
        }
        if canTogglePageToolbar {
            out.append(BrowserCommand(id: ShortcutAction.toolbar.rawValue, title: showsPageToolbar ? "Hide Toolbar" : "Show Toolbar", keywords: ["page", "header"]))
        }
        out.append(BrowserCommand(id: "sidebar", title: sidebarToggleWillHide ? "Hide Sidebar" : "Show Sidebar", keywords: ["toggle"]))
        out.append(BrowserCommand(id: "new-window", title: "New Window", keywords: ["window"]))
        out.append(BrowserCommand(id: ShortcutAction.newNote.rawValue, title: ShortcutAction.newNote.title, keywords: ["document", "write"]))
        out.append(BrowserCommand(id: ShortcutAction.newNoteInSplit.rawValue, title: ShortcutAction.newNoteInSplit.title, keywords: ["document", "write", "pane"]))
        out.append(BrowserCommand(id: "blank-window", title: "Blank Window", keywords: ["window", "standalone"]))
        out.append(BrowserCommand(id: ShortcutAction.closeWindow.rawValue, title: "Close Window", keywords: ["window"]))
        out.append(BrowserCommand(id: "little-ark", title: "New Little Ark Window", keywords: ["mini", "quick lookup"]))
        out.append(BrowserCommand(id: "private", title: "New Private Window", keywords: ["incognito", "private tab"]))
        if let p = privateSpace {
            out.append(BrowserCommand(id: "close-private", title: "Close Private Tabs", subtitle: "\(today(in: p).count) tabs",
                                      keywords: ["incognito", "private", "clear"]))
        }
        for favorite in favorites where favorite.split != nil {
            out.append(BrowserCommand(id: "open-split:" + favorite.id.uuidString, title: favorite.displayName,
                                      subtitle: "Saved Split View", keywords: ["favorite", "split"]))
        }
        if canChangeSpaceFromToolbar {
            out.append(BrowserCommand(id: ShortcutAction.changeSpace.rawValue, title: ShortcutAction.changeSpace.title,
                                      keywords: ["switch", "filter", "spaces"]))
        }
        for s in spaces where s.id != selectedSpaceID {
            out.append(BrowserCommand(id: "space:" + s.id.uuidString, title: "Switch to \(s.name)", subtitle: "Space", keywords: ["space"]))
        }
        if !currentSpace.isPrivate {
            if currentSpace.pinned.contains(where: \.canReturnToPinnedPage) {
                out.append(BrowserCommand(id: ShortcutAction.resetSpacePins.rawValue, title: ShortcutAction.resetSpacePins.title, keywords: ["pins", "original URLs"]))
            }
            if !isStandaloneWindow {
                out.append(BrowserCommand(id: ShortcutAction.newFolder.rawValue, title: ShortcutAction.newFolder.title, keywords: ["pins", "organize"]))
            }
            out.append(BrowserCommand(id: "new-space", title: "New Space…", keywords: ["space", "profile"]))
        }
        out.append(BrowserCommand(id: "downloads", title: "Show Downloads", keywords: ["files"]))
        if !isPrivateWindow {
            out.append(BrowserCommand(id: "view-history", title: "View History", keywords: ["visited", "browsing history"]))
            out.append(BrowserCommand(id: "archive", title: "Show Storage", subtitle: "Archive and Trash", keywords: ["history", "archive", "trash", "closed"]))
        }
        out.append(BrowserCommand(id: "library", title: "Library", keywords: ["extensions", "plugins", "add-ons", "packs", "manage extensions"]))
        out.append(BrowserCommand(id: "settings", title: "Settings", keywords: ["preferences", "search engine"]))
        out.append(BrowserCommand(id: "panel", title: panel == nil ? "Show Panel" : "Hide Panel", keywords: ["right", "side", "tools"]))
        // Every extension with a toolbar button.
        let page = currentController?.page
        for ext in library.actionExtensions {
            let badge = library.actionState(ext, for: page)?.badgeText ?? ""
            out.append(BrowserCommand(id: "ext:" + ext.id, title: "Extension: \(ext.name)", subtitle: badge.isEmpty ? nil : badge,
                                      keywords: ["extension", "add-on"]))
        }
        // Tools add their own: "Open Radar", "Stop All Agents"…
        for (tool, command) in library.workbench.commands {
            out.append(BrowserCommand(id: Workbench.commandID(tool, command), title: command.title,
                                      subtitle: command.subtitle, keywords: command.keywords + [tool.title, tool.id]))
        }
        return out
    }

    /// The icon a command row shows: the tool's own, or a generic one.
    func symbol(forCommand id: String) -> String {
        if id.hasPrefix("open-folder:") { return "folder" }
        if id.hasPrefix("open-split:") { return "rectangle.split.2x1" }
        if id.hasPrefix("tool:") {
            let parts = id.split(separator: ":", maxSplits: 2).map(String.init)
            if parts.count == 3, let entry = library.workbench.commands.first(where: { $0.tool.id == parts[1] && $0.command.id == parts[2] }) {
                return entry.command.symbol ?? entry.tool.symbol
            }
        }
        return Self.commandSymbols[id.split(separator: ":").first.map(String.init) ?? id] ?? "command"
    }

    private static let commandSymbols: [String: String] = [
        "pin": "pin", "favourite": "star", "close": "xmark", "copy-link": "link", "copy-text": "equal.circle", "reload": "arrow.clockwise",
        "find": "text.magnifyingglass", "reader": "doc.plaintext", "tab-window": "macwindow.badge.plus",
        "new-window": "macwindow", "blank-window": "macwindow", "zoom-in": "plus.magnifyingglass", "zoom-out": "minus.magnifyingglass",
        "zoom-reset": "1.magnifyingglass", "blockers": "shield", "share": "square.and.arrow.up",
        "close-others": "xmark.square", "reopen": "arrow.uturn.backward", "sidebar": "sidebar.left",
        "panel": "sidebar.right", "private": "eye.slash", "close-private": "eye.slash", "new-space": SpaceSymbolView.newSpaceIcon,
        "downloads": "arrow.down.circle", "archive": "archivebox", "settings": "gearshape", "library": "square.grid.2x2", "space": "square.stack",
        "move": "arrow.right.square", "restore": "archivebox", "ext": "puzzlepiece.extension",
        "copy-markdown": "link.badge.plus", "copy-page-image": "camera.viewfinder", "copy-page-area": "viewfinder",
        "copy-page-element": "scope", "site-controls": "slider.horizontal.3",
        "expand-current-split": "arrow.up.left.and.arrow.down.right",
        "clear-today": "xmark.circle", "inspector": "hammer", "mini-player": "pip.enter",
    ]

    func run(command id: String) {
        commandBar = nil
        if library.workbench.run(commandID: id, in: self) { return }
        if id.hasPrefix("open-folder:") {
            guard !currentSpace.isPrivate, let folderID = UUID(uuidString: String(id.dropFirst("open-folder:".count))),
                  currentSpace.pinFolders.contains(where: { $0.id == folderID && $0.feed == nil }) else { return }
            commandFolderID = folderID
            return
        }
        if id.hasPrefix("open-split:"), let uuid = UUID(uuidString: String(id.dropFirst("open-split:".count))),
           let favorite = favorites.first(where: { $0.id == uuid && $0.split != nil }) {
            open(favorite)
            return
        }
        if id.hasPrefix("copy-text:") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(String(id.dropFirst("copy-text:".count)), forType: .string)
            showToast("Copied \(id.dropFirst("copy-text:".count))")
            return
        }
        if id.hasPrefix("ext:"), let ext = library.actionExtensions.first(where: { $0.id == String(id.dropFirst(4)) }) {
            runExtension(ext, anchor: nil)
            return
        }
        switch id {
        case ShortcutAction.changeSpace.rawValue: perform(.changeSpace)
        case ShortcutAction.renameCurrentTab.rawValue: perform(.renameCurrentTab)
        case ShortcutAction.resetSpacePins.rawValue: perform(.resetSpacePins)
        case ShortcutAction.clearCookiesAndRefresh.rawValue: perform(.clearCookiesAndRefresh)
        case "favorite-split": if let group = activeSplit { favoriteSplit(group) }
        case "panel": togglePanel()
        case "fold-all-groups": setAllTodayGroupsFolded(true)
        case "unfold-all-groups": setAllTodayGroupsFolded(false)
        case "pin": if let t = currentTab { pinTabs(from: t) }
        case "favourite": if let t = currentTab { addFavorite(from: t) }
        case "close": if let t = currentTab { close(t) }
        case ShortcutAction.revealCurrentTab.rawValue: revealCurrentTab()
        case ShortcutAction.resetPinnedTab.rawValue: if let tab = currentTab { returnToPinnedPage(tab) }
        case ShortcutAction.closeWindow.rawValue: nsWindow?.performClose(nil)
        case ShortcutAction.newNote.rawValue: newDocument(inSplit: false)
        case ShortcutAction.newNoteInSplit.rawValue: newDocument(inSplit: true)
        case ShortcutAction.pasteURLAsNewTab.rawValue: pasteURLAsNewTab()
        case "copy-link": copySidebarLinksOrCurrent()
        case "copy-markdown": copyCurrentLinkAsMarkdown()
        case ShortcutAction.capturePortrait.rawValue: perform(.capturePortrait)
        case ShortcutAction.captureFullPage.rawValue: copyFullPageImage(markup: true)
        case "copy-page-image": copyFullPageImage()
        case "capture-page-to-easel": capturePageToEasel()
        case "copy-page-area": selectPageArea()
        case "copy-page-element": selectPageElement()
        case "toggle-reload-cache": toggleReloadWithoutCacheForVisiblePage()
        case "save-page-image": copyFullPageImage(save: true)
        case ShortcutAction.savePage.rawValue: saveCurrentPage()
        case "save-page-area": selectPageArea(save: true)
        case "save-page-element": selectPageElement(save: true)
        case ShortcutAction.lastUsedTab.rawValue: selectLastUsedTab()
        case ShortcutAction.recentTabs.rawValue: showRecentTabs()
        case "export-space-links": exportSpaceLinks()
        case "export-all-spaces": exportAllSpacesBookmarks()
        case "import-arc-sidebar-file": importArcSidebarFile()
        case "import-space-links": importSpaceLinks()
        case "github-pull-requests": refreshGitHubPullRequests()
        case "edit-site-style": editSiteStyle()
        case "hide-site-element": selectSiteElementToHide()
        case "shape-site-element": selectSiteElementToShape()
        case "site-controls": openSiteControls()
        case ShortcutAction.extensionsMenu.rawValue: openExtensionsMenu()
        case "split-view": isSplitPickerPresented = true
        case ShortcutAction.separateSplitPane.rawValue: if let tab = currentTab { removeSplitPane(tab) }
        case ShortcutAction.addSplitPane.rawValue: addBlankSplitPane()
        case ShortcutAction.focusSplitPane1.rawValue: focusSplitPane(number: 1)
        case ShortcutAction.focusSplitPane2.rawValue: focusSplitPane(number: 2)
        case ShortcutAction.focusSplitPane3.rawValue: focusSplitPane(number: 3)
        case ShortcutAction.focusSplitPane4.rawValue: focusSplitPane(number: 4)
        case ShortcutAction.focusOtherSplitPane.rawValue: focusOtherSplitPane()
        case ShortcutAction.reverseSplitPanes.rawValue: reverseSplitPanes()
        case "expand-current-split": expandCurrentSplit()
        case "separate-split": separateSplit()
        case "clear-today": withAnimation(Motion.snappy) { clearToday() }
        case "inspector": showWebInspector()
        case "reload": reload()
        case "find": showFind()
        case "reader": toggleReader()
        case "tab-window": if let t = currentTab { openInNewWindow(t) }
        case "new-window": library.openWindow()
        case "blank-window": library.openWindow(.blank(currentSpace.id))
        case "zoom-in": zoom(1)
        case "zoom-out": zoom(-1)
        case "zoom-reset": zoom(0)
        case "blockers": toggleBlockingForCurrentSite()
        case ShortcutAction.pictureInPicture.rawValue:
            if let tab = currentTab { library.videoPictureInPicture.toggle(for: tab, in: self) }
        case "mini-player":
            if let tab = currentTab { library.videoMiniPlayer.toggle(for: tab, in: self) }
        case "share": shareCurrentPage()
        case "close-others": if let t = currentTab { closeOtherTabs(than: t) }
        case "reopen": reopenClosedTab()
        case "sidebar": toggleSidebar()
        case ShortcutAction.toolbar.rawValue: perform(.toolbar)
        case "private": library.openWindow(.privateTab(nil))
        case "little-ark": library.showLinkPreview(nil, destination: currentSpace)
        case "close-private": closePrivateSpace()
        case ShortcutAction.newFolder.rawValue: perform(.newFolder)
        case "new-space": presentSpaceCreation()
        case "downloads": openDownloads()
        case "view-history": openHistoryTab()
        case "archive": showPanel("archive")
        case "library": openLibrary()
        case "settings": library.openSettings()
        default:
            if id.hasPrefix("space:"), let uuid = UUID(uuidString: String(id.dropFirst(6))),
               let s = spaces.first(where: { $0.id == uuid }) {
                selectSpace(s)
            } else if id.hasPrefix("move:"), let uuid = UUID(uuidString: String(id.dropFirst(5))),
                      let s = spaces.first(where: { $0.id == uuid }), let t = currentTab {
                move(t, to: s)
                showToast("Moved to \(s.name)")
            } else if id.hasPrefix("restore:"), let uuid = UUID(uuidString: String(id.dropFirst(8))),
                      let t = archive.first(where: { $0.id == uuid }) {
                restoreFromArchive(t)
            }
        }
    }

    // MARK: Page actions

    /// The URL the user should see or copy. WebKit can keep showing the last
    /// committed page after a provisional navigation fails.
    var currentAddress: URL? {
        if let failed = currentTab?.loadError?.url,
           let scheme = failed.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            return failed
        }
        return currentTab?.url
    }

    func goBack() {
        if let glance { glance.page.goBack(); return }
        if isReaderShowing { closeReader(); return }
        currentController?.page.goBack()
    }
    func goForward() {
        if let glance { glance.page.goForward(); return }
        currentController?.page.goForward()
    }

    enum HistoryDirection { case back, forward }

    func openHistoryInNewTab(_ direction: HistoryDirection) {
        guard let opener = currentTab,
              let webView = (glance?.page ?? currentController?.page)?.view as? WKWebView else { return }
        let history = webView.backForwardList
        let item = direction == .back ? history.backItem : history.forwardItem
        guard let url = item?.url else { return }
        library.openInNewTab(url, from: opener, foreground: false)
    }

    func reload() {
        reload(useSitePreference: true)
    }

    func reload(useSitePreference: Bool) {
        if let glance {
            if useSitePreference && reloadWithoutCacheForGlance { glance.page.reloadFromOrigin() }
            else { glance.page.reload() }
            return
        }
        guard let c = currentController else { return }
        if let failedURL = c.tab.loadError?.url {
            c.load(failedURL, source: .typed)
            return
        }
        c.tab.loadError = nil
        if useSitePreference && reloadWithoutCacheForCurrentSite { c.page.reloadFromOrigin() }
        else { c.page.reload() }
    }

    var canEmptyVisibleSiteCache: Bool {
        canToggleReloadCache && (glance?.page.view ?? currentController?.page.view) is WKWebView
    }

    func clearVisibleSiteDataAndReload(cookies: Bool) {
        guard let web = (glance?.page.view ?? currentController?.page.view) as? WKWebView,
              let url = web.url, let host = url.host?.lowercased(),
              let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme) else { return }
        let store = web.configuration.websiteDataStore
        Task { @MainActor [weak self, weak web] in
            await SiteDetailsPage.clearData(in: store, host: host, cookies: cookies)
            guard let self, let web, web.url == url,
                  (self.glance?.page.view ?? self.currentController?.page.view) === web else { return }
            if cookies { self.reload() } else { self.reloadFromOrigin() }
        }
    }

    private var currentReloadHost: String? {
        guard let url = currentTab?.url, let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        return host
    }

    var reloadWithoutCacheForCurrentSite: Bool {
        guard let tab = currentTab, let host = currentReloadHost else { return false }
        return tab.isPrivate ? library.privateReloadWithoutCacheSites.contains("\(tab.id.uuidString):\(host)") : library.reloadWithoutCacheHosts.contains(host)
    }

    private var glanceReloadHost: String? {
        guard let url = glance?.url, let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        return host
    }

    var reloadWithoutCacheForGlance: Bool {
        guard let glance, let host = glanceReloadHost else { return false }
        return glance.isPrivate ? library.privateReloadWithoutCacheSites.contains("\(glance.id.uuidString):\(host)") : library.reloadWithoutCacheHosts.contains(host)
    }

    var canToggleReloadCache: Bool { glance == nil ? currentReloadHost != nil : glanceReloadHost != nil }

    var reloadWithoutCacheForVisiblePage: Bool {
        glance == nil ? reloadWithoutCacheForCurrentSite : reloadWithoutCacheForGlance
    }

    func toggleReloadWithoutCacheForVisiblePage() {
        guard let glance else { toggleReloadWithoutCacheForCurrentSite(); return }
        guard let host = glanceReloadHost else { return }
        if glance.isPrivate {
            let key = "\(glance.id.uuidString):\(host)"
            if !library.privateReloadWithoutCacheSites.insert(key).inserted { library.privateReloadWithoutCacheSites.remove(key) }
        } else if !library.reloadWithoutCacheHosts.insert(host).inserted {
            library.reloadWithoutCacheHosts.remove(host)
        }
    }

    var developerModeForCurrentSite: Bool {
        guard let tab = currentTab, let host = currentReloadHost else { return false }
        if tab.isPrivate, let choice = library.privateDeveloperModeSites["\(tab.id.uuidString):\(host)"] { return choice }
        if library.settings.developerModeDisabledHosts.contains(host) { return false }
        return library.settings.developerModeHosts.contains(host) || (library.settings.developerModeLocalSites && Self.isLocalDeveloperHost(host))
    }

    static func isLocalDeveloperHost(_ host: String) -> Bool {
        var value = host.lowercased()
        if value.hasPrefix("["), value.hasSuffix("]") { value = String(value.dropFirst().dropLast()) }
        if value.hasSuffix(".") { value.removeLast() }
        if ["localhost", "::1", "0.0.0.0"].contains(value) || value.hasSuffix(".localhost") || value.hasSuffix(".test") { return true }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts[0] == "127" && parts.allSatisfy { !$0.isEmpty && $0.count <= 3 && $0.allSatisfy(\.isASCII) && UInt8($0) != nil }
    }

    func toggleDeveloperModeForCurrentSite() {
        guard let tab = currentTab, let host = currentReloadHost else { return }
        let enabled = !developerModeForCurrentSite
        if tab.isPrivate {
            let key = "\(tab.id.uuidString):\(host)"
            library.privateDeveloperModeSites[key] = enabled
        } else {
            if enabled {
                library.settings.developerModeDisabledHosts.remove(host)
                library.settings.developerModeHosts.insert(host)
            } else {
                library.settings.developerModeHosts.remove(host)
                library.settings.developerModeDisabledHosts.insert(host)
            }
        }
    }

    func toggleReloadWithoutCacheForCurrentSite() {
        guard let tab = currentTab, let host = currentReloadHost else { return }
        if tab.isPrivate {
            let key = "\(tab.id.uuidString):\(host)"
            if !library.privateReloadWithoutCacheSites.insert(key).inserted { library.privateReloadWithoutCacheSites.remove(key) }
        } else {
            if !library.reloadWithoutCacheHosts.insert(host).inserted { library.reloadWithoutCacheHosts.remove(host) }
        }
    }

    func visitAnyway() { currentController?.visitAnyway() }

    func reloadFromOrigin() {
        if let glance { glance.page.reloadFromOrigin(); return }
        currentController?.page.reloadFromOrigin()
    }
    func stopLoading() {
        if let glance { glance.page.stopLoading(); return }
        currentController?.stopLoading()
    }

    /// Cmd-+ / Cmd-- / Cmd-0. Remembered per site.
    func zoom(_ direction: Int) {
        if isReaderShowing { reader?.zoom(by: direction); return }
        guard engine.info.capabilities.contains(.pageZoom), currentTab?.url != nil else { return }
        currentController?.zoom(by: direction)
    }

    /// Read from the tab, which is observable, so the address bar's badge follows ⌘+ and ⌘− without a redraw.
    var currentZoom: Double { currentTab?.pageZoom ?? 1 }

    var visibleLinkForCopy: (url: URL, title: String, preserveURL: Bool)? {
        if let glance {
            let url = glance.url ?? glance.requestedURL
            let title = glance.page.state.title
            return (url, title.isEmpty ? URLNormalizer.displayHost(url) : title, false)
        }
        guard let tab = currentTab, let url = currentAddress else { return nil }
        return (url, tab.displayTitle, tab.loadError?.url == url)
    }

    func copySidebarLinksOrCurrent() {
        let selected = selectedSidebarTabs
        if !selected.isEmpty {
            copySidebarLinks(selected)
        } else if let link = visibleLinkForCopy {
            copyPageAddress(link.url, preserveURL: link.preserveURL)
        }
    }

    /// Resolve the clicked tab even if it isn't focused or a failed navigation left another page loaded.
    func sidebarLink(_ tab: BrowserTab) -> URL? {
        if let failed = tab.loadError?.url, ["http", "https"].contains(failed.scheme?.lowercased() ?? "") { return failed }
        return (tab.url ?? tab.pinnedHomeURL).map(linkForCopy)
    }

    func copySidebarLinks(_ tabs: [BrowserTab]) {
        copyLinks(tabs.compactMap(sidebarLink))
    }

    func copyLinks(_ urls: [URL], to pasteboard: NSPasteboard = .general) {
        guard !urls.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(urls.map(\.absoluteString).joined(separator: "\n"), forType: .string)
        showToast(urls.count == 1 ? "Link copied" : "\(urls.count) links copied")
    }

    func copyCurrentLink() {
        guard let url = currentAddress else { return }
        copyPageAddress(url, preserveURL: currentTab?.loadError?.url == url)
    }

    private func copyPageAddress(_ url: URL, preserveURL: Bool) {
        if preserveURL {
            copyLinkExactly(url)
            showToast("Address copied", symbol: "checkmark.circle.fill")
            return
        }
        copyLink(url)
        showToast("Link copied", symbol: "checkmark.circle.fill")
    }

    func pasteURLAsNewTab(from pasteboard: NSPasteboard = .general) {
        guard let url = pasteboard.singleWebURL else {
            showToast("Copy a web address first")
            return
        }
        _ = newTab(url: url, in: currentSpace, isPrivate: currentSpace.isPrivate || currentTab?.isPrivate == true)
    }

    private func copyLinkExactly(_ url: URL, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(url.absoluteString, forType: .string)
    }

    func copyLink(_ url: URL, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(linkForCopy(url).absoluteString, forType: .string)
    }

    private func selectedText(in web: WKWebView, page: any EnginePage) async -> String {
        var selection = (try? await web.evaluateJavaScript("String(window.getSelection())")) as? String ?? ""
        if selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let webKitPage = page as? WebKitPage {
            // Frame registrations include cross-origin documents. Only inspect a frame with
            // focus so a stale selection from another frame cannot become the quote.
            for frame in webKitPage.registeredFrameIDs {
                let result = try? await webKitPage.evaluate(
                    "return document.hasFocus() ? String(window.getSelection() || '') : ''",
                    inFrame: frame, inWorld: "ark.activity") as? String
                if let result, !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    selection = result
                    break
                }
            }
        }
        return selection
    }

    private func findSelectedText() {
        guard !isReaderShowing, glance == nil, let page = currentController?.page,
              let web = page.view as? WKWebView else { return }
        let url = web.url
        Task { @MainActor in
            let selection = await selectedText(in: web, page: page)
            guard currentController?.page.view === web, web.url == url else { return }
            showFind()
            if !selection.isEmpty {
                find?.text = selection
                findNext()
            }
        }
    }

    func copyCurrentLinkAsQuote() {
        guard let link = visibleLinkForCopy,
              let page = glance?.page ?? (isReaderShowing ? reader?.page : currentController?.page),
              let web = page.view as? WKWebView else { return }
        let originalURL = web.url
        Task { @MainActor [weak self, weak web] in
            guard let self, let web else { return }
            let selection = await self.selectedText(in: web, page: page)
            let visibleView = self.glance?.page.view ?? (self.isReaderShowing ? self.reader?.page.view : self.currentController?.page.view)
            guard visibleView === web, web.url == originalURL else { return }
            let text = selection.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { self.showToast("Select text to copy a quote"); return }
            let cleanURL = link.preserveURL ? link.url : self.linkForCopy(link.url)
            guard var parts = URLComponents(url: cleanURL, resolvingAgainstBaseURL: false) else { return }
            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "&,+-")
            let start = String(text.prefix(100))
            let end = String(text.suffix(100))
            guard let encodedStart = start.addingPercentEncoding(withAllowedCharacters: allowed) else { return }
            let fragment = text.count > 200
                ? encodedStart + "," + (end.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
                : (text.addingPercentEncoding(withAllowedCharacters: allowed) ?? encodedStart)
            let previous = parts.percentEncodedFragment?.components(separatedBy: ":~:").first ?? ""
            parts.percentEncodedFragment = previous + ":~:text=" + fragment
            guard let quotedURL = parts.url else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("\"\(text)\"\n\n\(quotedURL.absoluteString)", forType: .string)
            self.showToast("Quote link copied")
        }
    }

    /// `[Title](url)`, like Arc's ⌥⇧⌘C.
    func copyCurrentLinkAsMarkdown() {
        guard let link = visibleLinkForCopy else { return }
        copyLinkAsMarkdown(link.url, title: link.title, preserveURL: link.preserveURL)
    }

    func copyLinkAsMarkdown(_ url: URL, title: String, preserveURL: Bool = false) {
        let title = title.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
            .replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        let copied = preserveURL ? url : linkForCopy(url)
        let link = copied.absoluteString.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("[\(title)](\(link))", forType: .string)
        showToast("Markdown link copied")
    }

    private func linkForCopy(_ url: URL) -> URL {
        settings.cleanedLinkForSharing(url)
    }

    /// ⌥⌘I. WebKit has no public call to open the inspector, so this uses the one Safari's
    /// Develop menu uses, and does nothing if it's ever gone.
    enum InspectorTool { case inspector, console, network, element }

    func showWebInspector(_ tool: InspectorTool = .inspector) {
        guard currentTab?.url != nil, let view = currentController?.page.view else { return }
        if !library.developerTools {
            guard developerModeForCurrentSite, currentTab?.isPrivate == false else {
                showToast("Turn on Inspect Element in Settings › Advanced")
                return
            }
            library.developerTools = true
            showToast("Inspect Element enabled in Settings › Advanced")
        }
        let getter = NSSelectorFromString("_inspector"), show = NSSelectorFromString("show")
        guard view.responds(to: getter),
              let inspector = view.perform(getter)?.takeUnretainedValue() as? NSObject,
              inspector.responds(to: show) else { return }
        if tool == .network || tool == .console {
            let frontend = NSSelectorFromString("inspectorWebView")
            guard inspector.responds(to: frontend) else { inspector.perform(show); return }
            let wasVisible = (inspector.value(forKey: "visible") as? Bool) == true
            inspector.perform(show)
            // The frontend loads asynchronously the first time Web Inspector opens.
            Task { @MainActor in
                for _ in 0..<25 {
                    guard currentController?.page.view === view else { return }
                    if let panel = inspector.perform(frontend)?.takeUnretainedValue() as? WKWebView {
                        let name = tool == .network ? "network" : "console"
                        let open = tool == .network ? "showNetworkTab" : "showConsoleTab"
                        let script = """
                        (() => {
                            if (!window.WI?.tabBrowser || typeof WI.\(open) !== 'function') return 'loading';
                            if (\(wasVisible) && WI.tabBrowser.selectedTabContentView?.type === '\(name)') return 'close';
                            WI.\(open)(); return 'opened';
                        })()
                        """
                        let result = try? await panel.evaluateJavaScript(script) as? String
                        if result == "close" { inspector.perform(NSSelectorFromString("hide")); return }
                        if result == "opened" { return }
                    }
                    try? await Task.sleep(for: .milliseconds(80))
                }
                if tool == .console, inspector.responds(to: NSSelectorFromString("showConsole")) {
                    inspector.perform(NSSelectorFromString("showConsole"))
                } else { showToast("Network panel unavailable in this WebKit version") }
            }
        } else if tool == .element, inspector.responds(to: NSSelectorFromString("toggleElementSelection")) {
            inspector.perform(show)
            // The picker cannot activate until the inspector frontend has connected.
            Task { @MainActor in
                let frontend = NSSelectorFromString("inspectorWebView")
                for _ in 0..<50 {
                    guard currentController?.page.view === view else { return }
                    if inspector.responds(to: frontend),
                       let panel = inspector.perform(frontend)?.takeUnretainedValue() as? WKWebView,
                       (try? await panel.evaluateJavaScript("!!window.WI?.tabBrowser")) as? Bool == true {
                        inspector.perform(NSSelectorFromString("toggleElementSelection"))
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(80))
                }
                showToast("Inspect Element is unavailable")
            }
        } else if tool == .inspector, (inspector.value(forKey: "visible") as? Bool) == true {
            inspector.perform(NSSelectorFromString("hide"))
        } else { inspector.perform(show) }
    }

    var canChangeSpaceFromToolbar: Bool { Preferences.usesHorizontalTabBar && !isStandaloneWindow && !isPrivateWindow }

    func openSiteControls() {
        guard currentAddress != nil else { return }
        if Preferences.usesHorizontalTabBar {
            sidebarSiteMenu = .horizontalSiteControls
        } else {
            if !isSidebarDocked { isSidebarPeeking = true }
            sidebarSiteMenu = .siteControls
        }
    }

    func openExtensionsMenu() {
        guard currentAddress != nil else { return }
        if !isSidebarDocked || Preferences.usesHorizontalTabBar { isSidebarPeeking = true }
        sidebarSiteMenu = sidebarSiteMenu == .extensions ? nil : .extensions
    }

    /// An action's extra keys (⇧⌘] beside ⌥⌘↓, say), which the menu can't show, land here.
    func performShortcut(_ target: ShortcutTarget, flags: NSEvent.ModifierFlags) {
        switch target {
        case .space(let id):
            if let space = shownSpaces.first(where: { $0.id == id }) { selectSpace(space) }
        case .command(let action):
            if let direction = action.tabSwitcherDirection { controlTab(direction, modifiers: flags) }
            else { perform(action) }
        }
    }

    func perform(_ action: ShortcutAction) {
        switch action {
        case .sidebarItem1, .sidebarItem2, .sidebarItem3, .sidebarItem4, .sidebarItem5, .sidebarItem6, .sidebarItem7, .sidebarItem8, .sidebarItem9:
            selectTab(number: action.sidebarItemNumber!)
        case .exitContext:
            if glance != nil { dismissGlance() }
            else if nsWindow?.styleMask.contains(.fullScreen) == true { nsWindow?.toggleFullScreen(nil) }
        case .minimizeWindow: nsWindow?.performMiniaturize(nil)
        case .windowFullscreen: nsWindow?.toggleFullScreen(nil)
        case .preferences: library.openSettings()
        case .hideArk: NSApp.hide(nil)
        case .hideOthers: NSApp.hideOtherApplications(nil)
        case .quit: AppDelegate.requestQuit()
        case .chatGPTMessage: showCommandBar(.chatGPTMessage)
        case .duplicateTab:
            let selection = selectedSidebarTabs
            if !selection.isEmpty { duplicateSidebarTabs(selection) }
            else if let tab = currentTab { duplicateSidebarTabs([tab]) }
        case .clearArchive:
            guard hasClosedTabsInProfile else { return }
            showPanel("archive")
            confirmingArchiveClear = true
        case .collapseFolders, .expandFolders:
            let collapsed = action == .collapseFolders
            for folder in currentSpace.pinFolders where folder.isCollapsed != collapsed {
                currentSpace.togglePinFolder(folder.id)
            }
            scheduleSave()
        case .changeSpace:
            guard canChangeSpaceFromToolbar else { return }
            commandBar = nil
            sidebarSiteMenu = nil
            isSpacePickerPresented.toggle()
        case .newSpace: presentSpaceCreation()
        case .newFolder:
            guard !isStandaloneWindow, !currentSpace.isPrivate else { return }
            let selected = selectedSidebarTabs
            if canCreateFolder(with: selected, in: currentSpace) { beginFolder(with: selected); return }
            if Preferences.usesHorizontalTabBar {
                showPanel("bookmarks")
            } else if !isSidebarDocked { isSidebarPeeking = true }
            newFolderSpaceID = currentSpace.id
        case .manageSpaces: library.openSettings(pane: "spaces")
        case .networkInspector: showWebInspector(.network)
        case .sharePage: shareCurrentPage()
        case .newTab: showCommandBar(.newTab)
        case .openLocation: showCommandBar(.editCurrent)
        case .commands: showCommandBar(.commands)
        case .newWindow: library.openWindow()
        case .blankWindow: library.openWindow(.blank(currentSpace.id))
        case .privateTab: run(command: "private")
        case .littleArk: run(command: "little-ark")
        case .close: if let t = currentTab { withAnimation(Motion.snappy) { close(t) } }
        case .closeWindow: nsWindow?.performClose(nil)
        case .reopen: reopenClosedTab()
        case .closeOthers: if let t = currentTab { closeOtherTabs(than: t) }
        case .clearToday: withAnimation(Motion.snappy) { clearToday() }
        case .tabSwitcherForward: controlTab(1, modifiers: NSEvent.modifierFlags)
        case .tabSwitcherBackward: controlTab(-1, modifiers: NSEvent.modifierFlags)
        case .nextTab, .nextTabAlternate: selectAdjacentTab(1)
        case .previousTab, .previousTabAlternate: selectAdjacentTab(-1)
        case .lastUsedTab: selectLastUsedTab()
        case .recentTabs: showRecentTabs()
        case .addSplitPane: addBlankSplitPane()
        case .closeSplitPane:
            if activeSplit != nil, let tab = currentTab { close(tab) }
        case .separateSplitPane:
            if let tab = currentTab { removeSplitPane(tab) }
        case .newEasel: createEasel()
        case .newNote: newDocument(inSplit: false)
        case .newNoteInSplit: newDocument(inSplit: true)
        case .focusPreviousSplitPane: focusAdjacentSplitPane(-1)
        case .focusNextSplitPane: focusAdjacentSplitPane(1)
        case .focusSplitPane1: focusSplitPane(number: 1)
        case .focusSplitPane2: focusSplitPane(number: 2)
        case .focusSplitPane3: focusSplitPane(number: 3)
        case .focusSplitPane4: focusSplitPane(number: 4)
        case .focusOtherSplitPane: focusOtherSplitPane()
        case .reverseSplitPanes: reverseSplitPanes()
        case .pin: if let t = currentTab, !t.isPrivate { withAnimation(Motion.snappy) { pinTabs(from: t) } }
        case .resetPinnedTab: if let t = currentTab { returnToPinnedPage(t) }
        case .favourite: toggleFavoriteForCurrentTab()
        case .archive: showPanel("archive")
        case .history: openHistoryTab()
        case .library: openLibrary()
        case .nextSpace: selectAdjacentSpace(1)
        case .previousSpace: selectAdjacentSpace(-1)
        case .nextProfile: selectAdjacentWebsiteProfile(1)
        case .previousProfile: selectAdjacentWebsiteProfile(-1)
        case .sidebar: toggleSidebar()
        case .toolbar: showsPageToolbar.toggle()
        case .revealCurrentTab, .revealTabInSidebar: revealCurrentTab()
        case .panel: togglePanel()
        case .notes: showPanel("notes", toggles: true)
        case .downloads: openDownloads(toggles: true)
        case .back, .backAlternate: goBack()
        case .forward, .forwardAlternate: goForward()
        case .reload: reload()
        case .hardReload: reloadFromOrigin()
        case .renameCurrentTab:
            if let tab = currentTab { promptToRename(tab) }
        case .keepPreview: if glance != nil { expandGlance() }
        case .previewDestination: break // Handled by the Little Ark window that owns the menu.
        case .jumpToSelection:
            if let editor = nsWindow?.firstResponder as? NSTextView {
                editor.centerSelectionInVisibleArea(nil)
            } else if let view = (glance?.page ?? currentController?.page)?.view {
                _ = view.tryToPerform(#selector(NSTextView.centerSelectionInVisibleArea(_:)), with: nil)
            }
        case .findAndReplace:
            if let editor = nsWindow?.firstResponder as? NSTextView, editor.isEditable {
                let item = NSMenuItem()
                item.tag = NSTextFinder.Action.showReplaceInterface.rawValue
                editor.performTextFinderAction(item)
            }
        case .findSelection: findSelectedText()
        case .resetSpacePins: library.resetPinnedPages(in: currentSpace)
        case .clearCookiesAndRefresh: clearVisibleSiteDataAndReload(cookies: true)
        case .stop: stopLoading()
        case .find: showFind()
        case .findNext: findNext()
        case .findPrevious: findNext(backwards: true)
        case .pasteURLAsNewTab: pasteURLAsNewTab()
        case .pasteMatchStyle: NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: nil, from: nil)
        case .copyLink: copySidebarLinksOrCurrent()
        case .copyMarkdown: copyCurrentLinkAsMarkdown()
        case .copyQuote: copyCurrentLinkAsQuote()
        case .reader: toggleReader()
        case .extensionsMenu: openExtensionsMenu()
        case .inspector, .inspectorAlternate: showWebInspector()
        case .viewSource: viewPageSource()
        case .developerMode: toggleDeveloperModeForCurrentSite()
        case .console: showWebInspector(.console)
        case .inspectElement: showWebInspector(.element)
        case .capture: selectPageArea(markup: true)
        case .captureFullPage: copyFullPageImage(markup: true)
        case .capturePortrait: captureVisiblePage(markup: true, portrait: true)
        case .zoomIn: zoom(1)
        case .zoomOut: zoom(-1)
        case .zoomReset: zoom(0)
        case .savePage: saveCurrentPage()
        case .printPage: printCurrentPage()
        case .pictureInPicture:
            if let tab = currentTab { library.videoPictureInPicture.toggle(for: tab, in: self) }
        }
    }

    func viewPageSource() {
        let view = glance?.page.view ?? currentController?.page.view
        guard let web = view as? WKWebView, let url = web.url else { return }
        // WKWebArchive serializes the modified DOM. WebKit's main-resource SPI returns the
        // response bytes already loaded by this view, without repeating an authenticated request.
        let selector = NSSelectorFromString("_getMainResourceDataWithCompletionHandler:")
        guard web.responds(to: selector) else { showToast("Page source is unavailable"); return }
        let sourceSpace = currentSpace
        web.evaluateJavaScript("document.characterSet") { [weak self, weak web] charset, _ in
            guard let self, let web, web.url == url else { return }
            let encodingName = charset as? String ?? "UTF-8"
            typealias Completion = @convention(block) (NSData?, NSError?) -> Void
            typealias Method = @convention(c) (AnyObject, Selector, Completion) -> Void
            let method = unsafeBitCast(web.method(for: selector), to: Method.self)
            let completion: Completion = { [weak self, weak web] bytes, _ in
                guard let self, let web, web.url == url, self.currentSpace === sourceSpace,
                      (self.glance?.page.view ?? self.currentController?.page.view) === web else { return }
                let cfEncoding = CFStringConvertIANACharSetNameToEncoding(encodingName as CFString)
                let encoding = cfEncoding == kCFStringEncodingInvalidId ? String.Encoding.utf8
                    : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
                guard let bytes = bytes as Data?, let text = String(data: bytes, encoding: encoding) else {
                    self.showToast("Couldn’t read page source")
                    return
                }
                let id = UUID()
                let address = URL(string: "ark://page-source/\(id.uuidString)")!
                let retained = self.library.spaces.flatMap(\.allTabs).map(\.url)
                    + self.library.recentlyClosed.map(\.url)
                    + self.library.windows.flatMap { $0.closedPrivateTabs.map(\.tab.url) }
                let ids = Set(retained.compactMap { $0 }.filter(PageSourceView.matches).compactMap { UUID(uuidString: $0.lastPathComponent) })
                self.library.pageSourceSnapshots = self.library.pageSourceSnapshots.filter { ids.contains($0.key) }
                self.library.pageSourceSnapshots[id] = PageSourceSnapshot(url: url, text: text,
                                                                         privateWindowKey: sourceSpace.isPrivate ? self.windowKey : nil)
                let tab = self.library.insertTab(url: address, in: sourceSpace, for: self, deferLoad: true)
                tab.title = "Source: \(url.host() ?? url.absoluteString)"
                self.select(tab)
            }
            method(web, selector, completion)
        }
    }

    func saveCurrentPage() {
        let view = glance?.page.view ?? (isReaderShowing ? reader?.page.view : currentController?.page.view)
        guard let web = view as? WKWebView, let window = web.window else { return }
        let name = (web.title?.isEmpty == false ? web.title : web.url?.host()) ?? "Page"
        web.createWebArchiveData { [weak self, weak window] result in
            guard let self, let window else { return }
            switch result {
            case .failure:
                self.showToast("Couldn’t save the page")
            case .success(let data):
                let archive = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
                let resource = archive?["WebMainResource"] as? [String: Any]
                let mime = (resource?["WebResourceMIMEType"] as? String)?.lowercased()
                let html = ["text/html", "application/xhtml+xml"].contains(mime ?? "")
                    ? resource?["WebResourceData"] as? Data : nil
                let panel = NSSavePanel()
                panel.nameFieldStringValue = name + ".webarchive"
                let formats = PageSaveFormats(panel: panel, allowsHTML: html != nil)
                panel.accessoryView = formats
                panel.beginSheetModal(for: window) { [weak self] response in
                    guard response == .OK, let url = panel.url, let self else { return }
                    let format = formats.selection
                    Task { @MainActor in
                        do {
                            let contents: Data
                            switch format {
                            case .webArchive: contents = data
                            case .html: guard let html else { throw PageSaveError.invalidArchive }; contents = html
                            case .mhtml:
                                contents = try await Task.detached { try MHTMLArchive.encode(data) }.value
                            }
                            try contents.write(to: url, options: .atomic)
                            self.showToast("Page saved")
                        } catch {
                            self.showToast("Couldn’t save the page")
                        }
                    }
                }
            }
        }
    }

    func printCurrentPage() {
        let view = glance?.page.view ?? (isReaderShowing ? reader?.page.view : currentController?.page.view)
        guard let web = view as? WKWebView, let window = web.window else { return }
        let operation = web.printOperation(with: NSPrintInfo.shared.copy() as! NSPrintInfo)
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    func createEasel() {
        guard !currentSpace.isPrivate else { return }
        guard let board = library.easels.addBoard() else {
            showToast("Couldn’t create the Easel")
            return
        }
        library.easels.rememberSelection(board.id)
        openLibrary("easels")
    }

    var shareablePageLink: URL? {
        // File → Share follows the visible page, including a Peek overlay or the focused pane.
        guard let link = visibleLinkForCopy, SpaceLinkArchive.Link.isSafeWebURL(link.url) else { return nil }
        return link.preserveURL ? link.url : linkForCopy(link.url)
    }

    func shareCurrentPage() {
        guard let url = shareablePageLink, let view = glance?.page.view ?? currentController?.page.view else { return }
        let anchor = view.window == nil ? nsWindow?.contentView : view
        guard let anchor else { return }
        let picker = NSSharingServicePicker(items: [url])
        let y = anchor.isFlipped ? anchor.bounds.minY + 1 : anchor.bounds.maxY - 1
        picker.show(relativeTo: NSRect(x: anchor.bounds.midX, y: y, width: 1, height: 1), of: anchor, preferredEdge: .minY)
    }

    func toggleFavoriteForCurrentTab() {
        guard let tab = currentTab, canManageFavorite(for: tab), let url = tab.url else { return }
        let key = URLNormalizer.key(for: url)
        if let group = activeSplit {
            if let existing = favorites.first(where: { $0.id == group.favoriteID }) {
                removeFavorite(existing)
                showToast("Removed Split from Favourites")
            } else if favoriteSplit(group) != nil {
                showToast("Added Split to Favourites")
            }
            return
        }
        if let f = favorites.first(where: { $0.split == nil && URLNormalizer.key(for: $0.url) == key }) {
            removeFavorite(f)
            showToast("Removed from Favourites")
        } else {
            addFavorite(from: tab)
            showToast("Added to Favourites")
        }
    }

    func addPageToNewTabTiles(_ tab: BrowserTab) {
        guard !tab.isPrivate, let space = library.space(containing: tab), !space.isPrivate, let url = tab.url else { return }
        let key = FavoriteProfileKey.key(for: space.websiteProfileID)
        if (library.newTabTilesByProfile[key] ?? []).contains(where: { URLNormalizer.key(for: $0.url) == URLNormalizer.key(for: url) }) {
            showToast("Already in New Tab sites")
            return
        }
        if library.saveNewTabTile(id: nil, name: tab.displayTitle, address: url.absoluteString, profileID: space.websiteProfileID) {
            showToast(UserDefaults.standard.bool(forKey: "ark.newTabTiles.enabled") ? "Added to New Tab sites" : "Added to New Tab sites. Enable site tiles in Settings.")
        } else {
            showToast("Couldn't add this page to New Tab sites")
        }
    }

    // MARK: Find

    func showFind() {
        guard currentTab?.url != nil, !isReaderShowing else { return }
        if find == nil { find = FindState() }
        findFocusRequest = UUID()
    }

    func findNext(backwards: Bool = false) {
        // With the bar closed, Find Next opens it; with it open and empty, there's nothing to do.
        guard let text = find?.text else { showFind(); return }
        guard !text.isEmpty, let page = currentController?.page else { return }
        findPage = page
        Task { @MainActor in
            let found = await page.find(text, backwards: backwards)
            let matches = found ? await page.findMatches(text) : nil
            if find?.text == text {
                find?.found = found
                find?.matches = matches
            }
        }
    }

    func closeFind() {
        currentController?.page.clearFind()
        find = nil
    }

    /// Closes find when the page it searched goes away (tab or space switch). The marks stay on that
    /// page otherwise, so clear them on the page find was showing on.
    func dismissFind() {
        guard find != nil else { return }
        findPage?.clearFind()
        find = nil
    }
}

/// The archive is a single-file WebKit format; HTML omits dependent resources.
@MainActor
private final class PageSaveFormats: NSView {
    enum Format: Int { case webArchive, mhtml, html }
    private weak var panel: NSSavePanel?
    private let selector = NSPopUpButton(frame: .zero, pullsDown: false)
    var selection: Format { Format(rawValue: selector.indexOfSelectedItem) ?? .webArchive }

    init(panel: NSSavePanel, allowsHTML: Bool) {
        self.panel = panel
        super.init(frame: NSRect(x: 0, y: 0, width: 320, height: 28))
        let label = NSTextField(labelWithString: "Format:")
        label.frame = NSRect(x: 0, y: 4, width: 55, height: 20)
        selector.frame = NSRect(x: 60, y: 1, width: 250, height: 26)
        selector.addItem(withTitle: "Web Archive (single file)")
        selector.addItem(withTitle: "MHTML (single file)")
        if allowsHTML { selector.addItem(withTitle: "HTML only") }
        selector.target = self
        selector.action = #selector(changeFormat)
        addSubview(label)
        addSubview(selector)
        changeFormat()
    }

    required init?(coder: NSCoder) { nil }

    @objc private func changeFormat() {
        let contentType: UTType
        switch selection {
        case .webArchive: contentType = UTType(filenameExtension: "webarchive") ?? .data
        case .mhtml: contentType = UTType(filenameExtension: "mhtml") ?? .data
        case .html: contentType = .html
        }
        guard let panel else { return }
        let filename = panel.nameFieldStringValue as NSString
        let previousExtension = panel.allowedContentTypes.first?.preferredFilenameExtension
        panel.allowedContentTypes = [contentType]
        if let previousExtension, filename.pathExtension.lowercased() == previousExtension.lowercased(),
           let suffix = contentType.preferredFilenameExtension {
            panel.nameFieldStringValue = filename.deletingPathExtension + "." + suffix
        }
    }
}

private enum PageSaveError: Error { case invalidArchive }

/// Distinguishes an automatic new-tab field from a later explicit address-bar request.
struct ExtensionNewTabFocusWatch {
    let tabID: UUID
    let requestID = UUID()
}

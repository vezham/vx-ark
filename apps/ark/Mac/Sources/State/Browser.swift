import AppKit
import Observation
import BrowserCore
import BrowserEngine
import WebKit
import WebKitEngine
import Suggest
import SwiftUI

@MainActor @Observable
final class WebsiteProfileDraft {
    let space: Space
    let renamingID: UUID?
    var name: String

    init(for space: Space, renaming profile: WebsiteProfile? = nil) {
        self.space = space
        renamingID = profile?.id
        name = profile?.name ?? ""
    }
}

/// Snapshot the selection so a delayed confirmation cannot replace a newer assignment.
@MainActor
struct SpaceProfileChange {
    let space: Space
    let sourceID: UUID?
    let targetID: UUID?

    init?(_ space: Space, to profileID: UUID?) {
        guard !space.isPrivate, space.id != Preferences.agentSpaceID, space.websiteProfileID != profileID else { return nil }
        self.space = space
        sourceID = space.websiteProfileID
        targetID = profileID
    }

    func apply(in library: Library) {
        guard library.regularSpaces.contains(where: { $0 === space }), space.websiteProfileID == sourceID else { return }
        library.assignWebsiteProfile(targetID, to: space)
    }
}

/// One Ark window: which space and tab it shows, and the transient UI around them.
/// Spaces, tabs, favourites and settings live in the shared `Library`.
@MainActor @Observable
final class Browser {
    let library: Library
    /// Stable for the window's life, for extensions.
    let id = UUID()
    /// Retain the private Space through AppKit teardown, even after the library removes its last tab.
    private let privateWindowSpace: Space?
    var isPrivateWindow: Bool { privateWindowSpace != nil }
    /// A standalone window uses the selected profile but owns an independent Today list.
    let isStandaloneWindow: Bool
    /// Names the window across launches so each window gets its own Today tabs back.
    let windowKey: UUID
    /// Opened just now rather than restored from the last launch, so it takes its size from the
    /// window in use (see `WindowSizing`).
    let isNewWindow: Bool
    var selectedSpaceID: UUID {
        didSet {
            if selectedSpaceID != oldValue { shortcutSelectionGeneration &+= 1 }
        }
    }
    /// Invalidates asynchronous shortcuts even if selection later returns to the same tab.
    @ObservationIgnored private(set) var shortcutSelectionGeneration: UInt = 0
    /// Pins selected with Command-click or Shift-click in the Mac sidebar.
    var selectedSidebarPinIDs: Set<UUID> = []
    @ObservationIgnored private var sidebarSelectionAnchor: UUID?
    private var selectionUsesHorizontalRows = false
    /// Today group fold state belongs to this window; private groups are never restored.
    var foldedTodayGroupIDs: Set<UUID> = []
    /// Changes on every reveal request, including repeated requests for the same tab.
    var revealCurrentTabRequest = 0
    // The sidebar can mount after the shortcut opens it. A later selection must
    // invalidate that request even if the window returns to the same Space.
    @ObservationIgnored private var revealSelectionGeneration: UInt?
    var hasCurrentTabReveal: Bool { revealSelectionGeneration == shortcutSelectionGeneration }
    var newFolderSpaceID: UUID?
    var spacePendingDeletion: Space?
    var pendingProfileChange: SpaceProfileChange?
    var spaceThemeFromMenu: Space?
    var websiteProfileDraft: WebsiteProfileDraft?
    var sidebarRevealHoldUntil: Date = .distantPast
    /// Today tabs selected for a bulk action in this window.
    var selectedSidebarTodayIDs: Set<UUID> = []
    @ObservationIgnored private var pinMoveUndo: PinMoveUndo?
    @ObservationIgnored private var horizontalMoveUndo: (space: UUID, today: TabOrderChange)?
    /// The tab this window shows in each space it has visited. Two windows never show the same tab.
    private var tabSelection: [UUID: UUID] = [:] {
        didSet {
            if tabSelection != oldValue { shortcutSelectionGeneration &+= 1 }
        }
    }
    /// Each collapsed folder remembers the last individual pin and the splits visited in this window.
    var revealedFolderTabs: [UUID: Set<UUID>] = [:]
    private var lastUsedTabIDs: [UUID: UUID] = [:]
    private var backgroundLinksBySpace: [UUID: [UUID]] = [:]
    /// Links opened consecutively from one page stay in click order.
    @ObservationIgnored private var backgroundLinkRun: (opener: UUID, url: URL?, opened: Set<UUID>)?

    func backgroundLinkInsertionIndex(from opener: BrowserTab, in space: Space) -> Int {
        let tabs = space.today
        let splitEnd = split(containing: opener.id, in: space).flatMap { split -> Int? in
            let members = Set(split.tabs)
            return tabs.indices.filter { members.contains(tabs[$0].id) }.max()
        }
        if let run = backgroundLinkRun, run.opener == opener.id, run.url == opener.url,
           let last = tabs.lastIndex(where: { run.opened.contains($0.id) && $0.todayGroup?.id == opener.todayGroup?.id }),
           tabs.firstIndex(where: { $0.id == opener.id }).map({ last > $0 }) ?? opener.isPinned {
            return max(last, splitEnd ?? last) + 1
        }
        let index = tabs.firstIndex(where: { $0.id == opener.id })
        if let splitEnd { return splitEnd + 1 }
        return index.map { $0 + 1 } ?? 0
    }

    func rememberBackgroundLink(_ tab: BrowserTab, from opener: BrowserTab) {
        var opened: Set<UUID> = []
        if let run = backgroundLinkRun, run.opener == opener.id, run.url == opener.url {
            opened = run.opened
        }
        opened.insert(tab.id)
        backgroundLinkRun = (opener.id, opener.url, opened)
    }
    func openedBackgroundLink(_ tab: BrowserTab, in space: Space) {
        let live = Set(space.allTabs.map(\.id))
        let knownSpaces = Set(spaces.map(\.id))
        backgroundLinksBySpace = backgroundLinksBySpace.filter { knownSpaces.contains($0.key) }
        backgroundLinksBySpace[space.id, default: []].removeAll { !live.contains($0) || $0 == tab.id }
        backgroundLinksBySpace[space.id, default: []].insert(tab.id, at: 0)
    }

    private(set) var recentTabCycle: RecentTabCycle?
    @ObservationIgnored private var recentTabCycleMonitor: Any?
    /// Only regular Spaces participate in scene and first-window restoration.
    var splitBySpace: [UUID: SpaceSplitGroups]
    var privateSplitGroups: [TabSplit] = []
    @ObservationIgnored var splitDropPageFrame: CGRect = .zero
    var sidebarPageDrop: SidebarPageDrop?
    let horizontalTabDrag = HorizontalTabDrag()
    @ObservationIgnored var detachedTabPosition: CGPoint?
    var isSplitPickerPresented = false
    var isRecentTabsPresented = false
    var isSiteStyleEditorPresented = false
    /// The AppKit window, for focusing and for matching key events to this browser.
    @ObservationIgnored weak var nsWindow: NSWindow?
    #if DEBUG || ARK_LAYOUT_BENCHMARK
    @ObservationIgnored weak var sidebarDragging: SidebarDragging?
    #endif
    /// The window's own traffic lights, hidden while the sidebar shows its copies, and shown in the
    /// title bar that drops down in full screen.
    @ObservationIgnored var titleBarButtons: [NSButton] = []
    /// Listens for the window closing (see `BrowserWindow.configure`); removed when it closes.
    @ObservationIgnored var closeObserver: NSObjectProtocol?

    // MARK: Transient UI state

    /// The floating command bar, when it's open.
    var groupEdit: TodayGroupEdit?
    var translationPresented = false
    @ObservationIgnored weak var commandField: NSTextField?
    @ObservationIgnored var pendingSplit: PendingSplit?
    /// Only the untouched placeholder created by this particular Private window can be reused.
    @ObservationIgnored weak var privateStartupTab: BrowserTab?
    var commandBar: CommandBarMode? {
        didSet { if commandBar != .editCurrent { pendingSplit = nil } }
    }
    var draftProfileName = ""
    private(set) var draftSpace: Space?
    var displayedThemeSpace: Space { draftSpace ?? currentSpace }
    var tabMovingToNewSpace: BrowserTab?
    var tabsMovingToNewSpace: [BrowserTab] = []
    var folderMovingToNewSpace: (spaceID: UUID, folderID: UUID)?
    var editingPinnedPage: BrowserTab?
    /// The automatic command bar over an extension new-tab page, until its focus is resolved.
    var extensionNewTabFocusWatch: ExtensionNewTabFocusWatch?
    /// Sidebar docked beside the page. Off, it slides over the page when the pointer reaches the edge.
    var isSidebarDocked: Bool { didSet { Preferences.sidebarDocked = isSidebarDocked } }
    private var sidebarOpenedForSpaceCreation = false
    /// The tab bar and the temporary sidebar can both be visible. Only one owns the popover.
    enum SidebarSiteMenu { case siteControls, extensions, horizontalSiteControls }
    var sidebarSiteMenu: SidebarSiteMenu?
    var isSpacePickerPresented = false
    var sidebarMenuPresented: Bool { sidebarSiteMenu == .siteControls || sidebarSiteMenu == .extensions }
    /// The undocked sidebar is showing over the page.
    var isSidebarPeeking = false
    var commandFolderID: UUID?
    var commandFolder: PinFolder? {
        guard let commandFolderID, !currentSpace.isPrivate else { return nil }
        return currentSpace.pinFolders.first { $0.id == commandFolderID && $0.feed == nil }
    }
    // View > Show Toolbar is a per-window override. Showing it on a regular
    // page should never change the controls for a developer site or split.
    private var regularToolbarVisible = false
    private var paneToolbarVisible = true
    var canTogglePageToolbar: Bool { currentAddress != nil || activeSplit != nil }
    var showsPageToolbar: Bool {
        get {
            if activeSplit != nil || developerModeForCurrentSite { return paneToolbarVisible }
            return currentAddress != nil && regularToolbarVisible
        }
        set {
            if activeSplit != nil || developerModeForCurrentSite { paneToolbarVisible = newValue }
            else if currentAddress != nil { regularToolbarVisible = newValue }
        }
    }
    /// The window is in macOS full screen, where the traffic lights also drop down with the menu bar
    /// and minimise is greyed out.
    var isFullScreen = false
    /// True while the sidebar docks or hides. The page keeps one size meanwhile and resizes once.
    private(set) var isSidebarMoving = false
    var sidebarWidth: CGFloat { didSet { Preferences.sidebarWidth = sidebarWidth } }
    /// Shared by the floating sidebar and page overlays. Only the final width is saved.
    var floatingSidebarResizeDelta: CGFloat = 0
    var floatingSidebarWidth: CGFloat {
        min(Sidebar.maximumWidth, max(Sidebar.minimumWidth, sidebarWidth + floatingSidebarResizeDelta))
    }
    /// Find on page, when the find bar is open.
    var find: FindState?
    /// The page find last searched, so its marks can be cleared after a tab switch.
    @ObservationIgnored weak var findPage: (any EnginePage)?
    /// Bumped to put the cursor in the find field.
    var findFocusRequest: UUID?
    var toastSymbol = "info.circle.fill"
    var toast: String?
    /// Buttons on the toast, e.g. "Keep in Personal" after Space Routing moved a tab.
    var toastActions: [ToastAction] = []
    @ObservationIgnored var isCapturingPage = false
    /// A link opened for a quick look over the page using the configured click modifier, not yet a tab.
    var glance: GlanceSession?
    var parkedGlance: GlanceSession?
    var closedPeeks: [ClosedPeek] = []
    /// Private tab undo is scoped to this window and never enters history or session storage.
    struct ClosedPrivateTab {
        let tab: BrowserTab
        let index: Int
        let batchID: UUID?
        let split: TabSplit?
        let closedAt: Date
    }
    var closedPrivateTabs: [ClosedPrivateTab] = []
    /// IDs only: the tab data stays in the regular archive, scoped here for Undo.
    var closedStandaloneTabs: [(id: UUID, closedAt: Date)] = []
    @ObservationIgnored var immediatePeekUndoID: UUID?
    @ObservationIgnored var immediateClosedTabUndoID: UUID?
    /// Set to nil by SwiftUI when a person dismisses a prompt with Escape. The observer below
    /// completes that request so its WebKit or agent continuation never waits forever.
    var activePrompt: Prompt? {
        didSet {
            if activePrompt == nil, let dismissed = oldValue { cancelPrompt(id: dismissed.id) }
        }
    }
    var siteStyleHost: String?
    /// Reader, when it's showing over the current tab.
    var reader: ReaderSession?
    /// A page to show in the Library (a plugin, pack or extension id), from a ark://library/… link.
    var libraryTarget: String?
    /// Bumped with each request, so asking for the same page twice still opens it.
    var libraryRequest = 0
    var confirmingArchiveClear = false
    private var windowPanel: String?
    var panelWidth: CGFloat { didSet { Preferences.panelWidth = panelWidth } }
    /// Setup navigation belongs to this window. Earned progress is shared across windows.
    var setupFlow = ArkSetup()
    /// The first-launch intro's current phase, while it plays.
    var intro: IntroPhase?
    @ObservationIgnored var introTask: Task<Void, Never>?
    /// The page card's view, so the intro can settle exactly onto it.
    @ObservationIgnored weak var pageCardView: NSView?

    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var sidebarMoveTask: Task<Void, Never>?
    @ObservationIgnored var promptQueue: [(Prompt, CheckedContinuation<EngineDialogResponse, Never>)] = []
    @ObservationIgnored private var spaceBeforePrivate: UUID?
    @ObservationIgnored var lastCookieToastURL: URL?

    init(library: Library, windowKey: UUID = UUID(), isNewWindow: Bool = true, splits: [UUID: SpaceSplitGroups] = [:],
         splitSpace: UUID? = nil, foldedGroups: Set<UUID> = [], restoredWindow: Library.MirroredWindowSession? = nil,
         restoredStandalone: Bool = false, standaloneSpaceID: UUID? = nil) {
        self.library = library
        self.windowKey = windowKey
        self.isNewWindow = isNewWindow
        splitBySpace = splits
        let savedGroupIDs = Set(library.regularSpaces.flatMap { $0.today.compactMap { $0.todayGroup?.id } })
        foldedTodayGroupIDs = foldedGroups.intersection(savedGroupIDs)
        isSidebarDocked = Preferences.sidebarDocked
        sidebarWidth = max(Preferences.sidebarWidth, Sidebar.minimumWidth)
        panelWidth = Preferences.panelWidth
        let request = library.takeWindowRequest()
        let requestedStandaloneSpace: UUID?
        switch request {
        case .blank(let id):
            isStandaloneWindow = true
            requestedStandaloneSpace = id
        case nil:
            isStandaloneWindow = restoredStandalone
            requestedStandaloneSpace = restoredStandalone ? standaloneSpaceID : nil
        default:
            isStandaloneWindow = false
            requestedStandaloneSpace = nil
        }
        switch request {
        case .privateTab:
            privateWindowSpace = library.openPrivateSpace()
        case .tab(let tab) where tab.isPrivate, .split(let tab, _, _) where tab.isPrivate,
             .detached(let tab, _, _, _) where tab.isPrivate:
            privateWindowSpace = library.openPrivateSpace()
        default:
            privateWindowSpace = nil
        }
        let isFirst = library.windows.isEmpty
        let fresh = library.needsFreshWindow
        let launch = library.regularSpaces.first { $0.id == library.launchSpaceID } ?? library.regularSpaces[0]
        let nearby = library.activeWindow.map { $0.currentSpace }.flatMap { $0.isPrivate ? nil : $0 }
        let restored = splitSpace.flatMap { id in splits[id] == nil && restoredWindow == nil ? nil : library.regularSpaces.first { $0.id == id } }
        let standalone = requestedStandaloneSpace.flatMap { id in library.regularSpaces.first { $0.id == id } }
        selectedSpaceID = privateWindowSpace?.id ?? standalone?.id ?? (fresh ? launch.id : (restored ?? (isFirst ? launch : nearby ?? launch)).id)
        library.register(self)
        if let id = restoredWindow?.selectedTab, currentSpace.allTabs.contains(where: { $0.id == id && lists($0) }) {
            tabSelection[selectedSpaceID] = id
        }

        if fresh {
            for (id, stored) in splits {
                guard let space = library.regularSpaces.first(where: { $0.id == id }) else {
                    splitBySpace[id] = nil
                    continue
                }
                let kept = stored.groups.compactMap { split -> TabSplit? in
                    guard splitMembers(of: split, in: space) != nil else { return nil }
                    var kept = split
                    kept.isOpen = false
                    return kept
                }
                setSplits(kept, in: space)
            }
        }

        switch request {
        case .tab(let tab):
            if let space = library.space(containing: tab) {
                library.window(showing: tab)?.moveOff(tab, in: space)
                takeWindowOwnership(of: tab, in: space)
                select(tab)
            }
        case .split(let tab, let sourceKey, let paneIDs):
            if let source = library.windows.first(where: { $0.windowKey == sourceKey }),
               let space = space(containing: tab), let split = source.split(containing: tab.id, in: space),
               Set(split.tabs) == paneIDs, source.canShowSplit(split, in: space),
               let members = source.splitMembers(of: split, in: space),
               let focused = members.first(where: { $0.id == split.focused }) {
                source.moveOffPinnedGroup(split, in: space)
                source.setSplits(source.splits(in: space).filter { !$0.contains(tab.id) }, in: space)
                for member in members { takeWindowOwnership(of: member, in: space) }
                storeSplit(split, in: space)
                select(focused)
            }
        case .detached(let tab, let sourceKey, let ids, let position):
            if let source = library.windows.first(where: { $0.windowKey == sourceKey }) {
                receiveDetachedTabs(ids, focusing: tab, from: source, at: position)
            }
        case .info(let page): openInfoTab(page)
        case .createSpace: presentSpaceCreation()
        case .externalLink(let url, let spaceID):
            newTab(url: url, in: regularSpaces.first { $0.id == spaceID }, source: .link)
        case .privateTab(let url):
            let tab = newTab(url: url, isPrivate: true, source: url == nil ? .typed : .link)
            if url == nil {
                privateStartupTab = tab
                showCommandBar(.editCurrent)
            }
        case .blank:
            commandBar = .newTab
        case .receiveStandalone(let tabs, let destinationID, let sourceKey):
            if let source = library.windows.first(where: { $0.windowKey == sourceKey }),
               let destination = library.regularSpaces.first(where: { $0.id == destinationID }) {
                source.transferStandaloneTabs(tabs, to: destination, receiver: self, selectDestination: true)
            }
        case nil:
            if isStandaloneWindow {
                resolveSelection(in: currentSpace)
                if currentTab == nil { commandBar = .newTab }
            } else if isFirst {
                // The first window picks up where Ark left off. The very first launch says hello.
                if !fresh { resolveSelection(in: currentSpace) }
                let env = ProcessInfo.processInfo.environment
                if env["ARK_WELCOME"] == "1" || (!Preferences.hasSeenWelcome && env["ARK_SNAPSHOT"] == nil) {
                    openWelcome(playingIntro: true)
                }
            } else {
                if !splits.isEmpty || restoredWindow?.selectedTab != nil { resolveSelection(in: currentSpace) }
                if currentTab == nil { commandBar = .newTab }
            }
        }
        if !isPrivateWindow, isFirst {
            for link in library.takeQueuedExternalLinks() {
                newTab(url: link.url, in: regularSpaces.first { $0.id == link.spaceID }, source: .link)
            }
        }
    }

    // MARK: Shared state, as this window sees it

    var spaces: [Space] {
        if let privateWindowSpace { return [privateWindowSpace] }
        if isStandaloneWindow {
            return [library.regularSpaces.first { $0.id == selectedSpaceID } ?? library.regularSpaces[0]]
        }
        return library.spaces.filter { !$0.isPrivate || $0.today.contains { $0.windowKey == windowKey } }
    }
    var regularSpaces: [Space] { isPrivateWindow ? [] : library.regularSpaces }
    var privateSpace: Space? { spaces.first { $0.isPrivate } }
    var favorites: [Favorite] { currentSpace.isPrivate || isStandaloneWindow ? [] : library.favorites(for: currentSpace.websiteProfileID) }
    var sortedFavorites: [Favorite] { currentSpace.isPrivate || isStandaloneWindow ? [] : library.sortedFavorites(for: currentSpace.websiteProfileID) }
    var archive: [BrowserTab] { isPrivateWindow ? [] : library.archive }
    var settings: BrowserSettings {
        get { library.settings }
        set { library.settings = newValue }
    }
    var downloadsPopoverVisible = false
    var showingPrivateContent: Bool { isPrivateWindow || currentSpace.isPrivate || currentTab?.isPrivate == true }
    var hasClosedTabsInProfile: Bool {
        guard !showingPrivateContent else { return false }
        let profile = currentSpace.websiteProfileID
        return archive.contains { !$0.isPrivate && $0.archiveInfo?.needsProfile != true && $0.websiteSessionProfileID == profile }
            || recentlyClosed.contains { !$0.isPrivate && $0.websiteSessionProfileID == profile }
    }
    var downloads: [EngineDownload] {
        let privateMode = showingPrivateContent
        return library.downloads.filter { $0.isPrivate == privateMode }
    }
    var filterStatus: FilterStatus { library.filterStatus }
    var recentlyClosed: [BrowserTab] {
        if isPrivateWindow || currentSpace.isPrivate || currentTab?.isPrivate == true { return closedPrivateTabs.map(\.tab) }
        if isStandaloneWindow {
            let ids = Set(closedStandaloneTabs.map(\.id))
            return library.recentlyClosed.filter { ids.contains($0.id) }
        }
        return library.recentlyClosed
    }
    var engine: any BrowserEngine { library.engine }
    var history: HistoryStore { library.history }
    var suggest: SuggestEngine { library.makeSuggestEngine(for: self) }

    func space(containing tab: BrowserTab) -> Space? { library.space(containing: tab) }

    // WebKit clears its pause flag before it reports sound again. Keep the same
    // controls mounted through that gap, without claiming the page is playing.
    private var resumingAudio: [UUID: UUID] = [:]

    func toggleBackgroundPlayback(_ tab: BrowserTab) {
        guard let page = library.existingController(for: tab)?.page, page.supportsBackgroundPlaybackControl else { return }
        guard tab.isBackgroundPlaybackPaused else {
            page.setBackgroundPlaybackPaused(true)
            return
        }
        let id = tab.id, request = UUID()
        resumingAudio[id] = request
        page.setBackgroundPlaybackPaused(false)
        Task { [weak self, weak tab] in
            // Drop the row if a site refuses to resume or the page goes away.
            for _ in 0..<30 {
                try? await Task.sleep(for: .milliseconds(50))
                guard self?.resumingAudio[id] == request else { return }
                guard let tab, tab.hasLiveMacPage, !tab.isPlayingAudio else { break }
            }
            self?.resumingAudio[id] = nil
        }
    }

    /// Sounding tabs outside this window's visible panes, newest first. Private Spaces stay
    /// separate from regular Spaces even when both are open in the same browser session.
    var backgroundAudioTabs: [(space: Space, tab: BrowserTab)] {
        let visible = Set(visibleTabIDs)
        return library.livePageTabs
            .compactMap { tab -> (space: Space, tab: BrowserTab)? in
                guard tab.isPlayingAudio || tab.isBackgroundPlaybackPaused || resumingAudio[tab.id] != nil,
                      !visible.contains(tab.id), !isPrivateWindow || lists(tab),
                      let space = space(containing: tab), space.isPrivate == currentSpace.isPrivate else { return nil }
                return (space, tab)
            }
            .sorted {
                let first = $0.tab.audioStartedAt ?? $0.tab.lastActive
                let second = $1.tab.audioStartedAt ?? $1.tab.lastActive
                return first == second ? $0.tab.lastActive > $1.tab.lastActive : first > second
            }
    }
    func controller(for tab: BrowserTab) -> TabController { library.controller(for: tab) }
    func canManageFavorite(for tab: BrowserTab?) -> Bool {
        guard let tab else { return false }
        return !isStandaloneWindow && !currentSpace.isPrivate && !tab.isPrivate && tab.url != nil
    }

    func isFavorite(_ url: URL) -> Bool {
        !currentSpace.isPrivate && library.isFavorite(url, profileID: currentSpace.websiteProfileID)
    }
    func addFavorite(url: URL, title: String) {
        guard !currentSpace.isPrivate else { return }
        library.addFavorite(url: url, title: title, profileID: currentSpace.websiteProfileID)
    }
    func addFavorite(from tab: BrowserTab) {
        guard canManageFavorite(for: tab), let url = tab.url, !isFavorite(url) else { return }
        addFavorite(url: url, title: tab.displayTitle)
        let key = URLNormalizer.key(for: url)
        guard let favorite = favorites.first(where: { $0.split == nil && URLNormalizer.key(for: $0.url) == key }) else { return }
        let profileID = currentSpace.websiteProfileID
        if let name = tab.customTitle { library.renameFavorite(favorite.id, to: name, profileID: profileID) }
        if let icon = tab.customIcon { library.setFavoriteIcon(favorite.id, icon: icon, profileID: profileID) }
    }
    func removeFavorite(_ fav: Favorite, moving: Bool = false) {
        guard !currentSpace.isPrivate else { return }
        library.removeFavorite(fav, profileID: currentSpace.websiteProfileID, moving: moving)
    }
    func moveFavorite(_ fav: Favorite, before target: Favorite?) { library.moveFavorite(fav, before: target, profileID: currentSpace.websiteProfileID) }
    func togglePinned(_ tab: BrowserTab) { library.togglePinned(tab) }
    func move(_ tab: BrowserTab, to space: Space) {
        if isStandaloneWindow { moveSidebarTabs([tab], to: space) }
        else { library.move(tab, to: space) }
    }

    func canMoveSidebarRow(_ tab: BrowserTab, to destination: Space) -> Bool {
        guard let source = space(containing: tab) else { return false }
        return (isStandaloneWindow || source.id != destination.id) && !source.isPrivate && !destination.isPrivate && !tab.isPrivate
    }

    func moveSidebarRow(_ tab: BrowserTab, to destination: Space) {
        moveSidebarTabs(sidebarMoveTargets(tab, groupRow: true), to: destination)
    }

    func sidebarMoveTargets(_ tab: BrowserTab, groupRow: Bool) -> [BrowserTab] {
        guard groupRow, let source = space(containing: tab) else { return [tab] }
        let siblings = tab.isPinned ? source.pinned.filter { $0.pinFolderID == tab.pinFolderID } : listedToday(in: source)
        let members = sidebarSplitMembers(containing: tab, in: siblings, space: source)
        return members.isEmpty ? [tab] : members
    }

    func moveSidebarTabs(_ tabs: [BrowserTab], to destination: Space) {
        guard let first = tabs.first, let source = space(containing: first),
              tabs.allSatisfy({ !$0.isPrivate && space(containing: $0) === source }),
              canMoveSidebarRow(first, to: destination) else { return }
        if isStandaloneWindow {
            guard tabs.allSatisfy({ lists($0) && !$0.isPinned && $0.favoriteID == nil }) else { return }
            if let receiver = library.windows.first(where: { !$0.isPrivateWindow && !$0.isStandaloneWindow }) {
                transferStandaloneTabs(tabs, to: destination, receiver: receiver, selectDestination: false)
            } else {
                library.openWindow(.receiveStandalone(tabs, destination.id, windowKey))
            }
            return
        }
        let ids = Set(tabs.map(\.id))
        let groups = splits(in: source).filter { $0.tabs.allSatisfy(ids.contains) }
        // Pins append to the destination. Today tabs insert at the front.
        for tab in tabs where tab.isPinned { library.move(tab, to: destination) }
        for tab in tabs.reversed() where !tab.isPinned { library.move(tab, to: destination) }
        for group in groups { storeMovedSplit(group, from: source, to: destination) }
        selectedSidebarPinIDs.subtract(ids)
        selectedSidebarTodayIDs.subtract(ids)
        if let anchor = sidebarSelectionAnchor, ids.contains(anchor) { sidebarSelectionAnchor = nil }
        library.scheduleSave()
    }

    func transferStandaloneTabs(_ tabs: [BrowserTab], to destination: Space, receiver: Browser,
                                selectDestination: Bool) {
        guard isStandaloneWindow, !receiver.isStandaloneWindow, !receiver.isPrivateWindow,
              let first = tabs.first, let source = space(containing: first),
              tabs.allSatisfy({ lists($0) && space(containing: $0) === source }) else { return }
        let active = currentTab
        let ids = Set(tabs.map(\.id))
        let groups = splits(in: source).filter { $0.tabs.allSatisfy(ids.contains) }
        for tab in tabs.reversed() {
            if source === destination { moveOff(tab, in: source) }
            else { library.move(tab, to: destination) }
            tab.windowKey = receiver.windowKey
        }
        setSplits(splits(in: source).filter { group in !group.tabs.contains(where: ids.contains) }, in: source)
        for group in groups { receiver.storeMovedSplit(group, from: source, to: destination) }
        selectedSidebarPinIDs.subtract(ids)
        selectedSidebarTodayIDs.subtract(ids)
        library.tabMirroringDidChange(in: destination, from: receiver)
        if selectDestination {
            receiver.selectSpace(destination)
            if let tab = active.flatMap({ ids.contains($0.id) ? $0 : nil }) ?? tabs.first { receiver.select(tab) }
        }
        library.scheduleSave()
    }
    func move(_ tab: BrowserTab, before target: BrowserTab?, pinned: Bool, folderID: UUID? = nil) {
        let space = currentSpace
        if let split = split(containing: tab.id, in: space),
           let members = splitMembers(of: split, in: space),
           members.allSatisfy({ $0.isPinned == tab.isPinned && $0.pinFolderID == tab.pinFolderID && $0.favoriteID == nil }) {
            guard target.map({ target in !members.contains(where: { $0.id == target.id }) }) ?? true else { return }
            let pinningSplit = pinned && !tab.isPinned
            let memberIDs = Set(members.map(\.id))
            let ordered = (tab.isPinned ? space.pinned : space.today).filter { memberIDs.contains($0.id) }
            for member in ordered {
                library.moveSingle(member, before: target, pinned: pinned, fallback: space, folderID: folderID)
                if pinningSplit && member.isPinned { member.pinAsRow = true }
            }
            if pinningSplit { library.scheduleSave() }
        } else {
            library.move(tab, before: target, pinned: pinned, fallback: space, folderID: folderID)
        }
    }
    func closePrivateSpace() {
        if isPrivateWindow { closePrivateWindow() }
        else { library.closePrivateSpace() }
    }

    @ObservationIgnored private var closingPrivateWindow = false

    func closePrivateWindow() {
        guard !closingPrivateWindow else { return }
        closingPrivateWindow = true
        DispatchQueue.main.async { [weak self] in self?.nsWindow?.performClose(nil) }
    }
    func forgetPermissions(for host: String) { library.forgetPermissions(for: host) }
    func updateFilters(force: Bool) async { await library.updateFilters(force: force) }
    func scheduleSave() { library.scheduleSave() }
    func saveNow() { library.saveNow() }

    // MARK: Selection

    private struct PinAssignment: Equatable {
        let tabID: UUID
        let folderID: UUID?
    }

    private struct PromotedTodayTab {
        let tab: BrowserTab
        let index: Int
        let group: TodayTabGroup?
        let mirrorID: UUID?
        let windowKey: UUID?
        let archiveStart: Date?
    }

    private struct PinMoveUndo {
        var promoted: [PromotedTodayTab] = []
        var afterTodayIDs: [UUID]?
        let space: Space
        let tabs: [BrowserTab]
        let folders: [PinFolder]
        let assignments: [PinAssignment]
        let afterTabIDs: [UUID]
        let afterFolders: [PinFolder]
        let afterAssignments: [PinAssignment]
    }

    /// Plain click keeps Ark's normal single-tab behavior. Command-click toggles a pin in the
    /// selection; Shift-click selects the range between the last anchor and this pin.
    func clickSidebarTab(_ tab: BrowserTab, modifiers: NSEvent.ModifierFlags, horizontal: Bool = false, groupedSplit: Bool = false) {
        let flags = modifiers.intersection(.deviceIndependentFlagsMask)
        if flags.intersection([.command, .shift, .option, .control]) == .option {
            clearSidebarPinSelection()
            if groupedSplit, split(containing: tab.id, in: currentSpace) != nil {
                separateSplit(containing: tab)
            } else if activeSplit?.contains(tab.id) == true {
                removeSplitPane(tab)
            } else if currentTab?.id == tab.id {
                duplicateCurrentTabInSplit()
            } else if activeSplit != nil, additionalSplitCandidates.contains(where: { $0 === tab }) {
                addToSplit(tab)
            } else if activeSplit == nil, splitCandidates.contains(where: { $0 === tab }) {
                splitWith(tab)
            } else {
                select(tab)
            }
            return
        }
        guard (horizontal || tab.favoriteID == nil), flags.contains(.command) || flags.contains(.shift) else {
            select(tab)
            return
        }
        guard space(containing: tab)?.id == currentSpace.id, lists(tab) else { return }
        if tab.isPinned, flags.contains(.command), !flags.contains(.shift),
           UserDefaults.standard.bool(forKey: "ark.pins.commandOpensTab") {
            commandClickPin(tab)
            return
        }
        let rows: [BrowserTab]
        let targetID: UUID
        let activeID: UUID?
        if horizontal {
            let strip = horizontalTabRows
            guard let target = strip.first(where: { $0.contains(tab.id) }) else { return }
            if target.split == nil && tab.favoriteID != nil { select(tab); return }
            rows = strip.filter { $0.tab.favoriteID == nil || $0.split != nil }.map(\.first)
            targetID = target.id
            activeID = currentTab.flatMap { current in strip.first { $0.contains(current.id) }?.id }
        } else {
            rows = visibleSidebarPinnedTabs(in: currentSpace) + visibleSidebarTodayTabs(in: currentSpace)
            targetID = tab.id
            activeID = currentTab?.id
        }
        guard let target = rows.firstIndex(where: { $0.id == targetID }) else { return }
        if selectionUsesHorizontalRows != horizontal { clearSidebarPinSelection() }
        selectionUsesHorizontalRows = horizontal
        var selected = selectedSidebarPinIDs.union(selectedSidebarTodayIDs)
        let anchor = sidebarSelectionAnchor.flatMap { id in rows.firstIndex { $0.id == id } }
            ?? rows.firstIndex { $0.id == activeID } ?? target
        if flags.contains(.shift) {
            selected = Set(rows[min(anchor, target)...max(anchor, target)].map(\.id))
        } else {
            if selected.isEmpty, anchor != target { selected.insert(rows[anchor].id) }
            if !selected.insert(targetID).inserted { selected.remove(targetID) }
        }
        sidebarSelectionAnchor = selected.isEmpty ? nil : rows[anchor].id
        selectedSidebarPinIDs = Set(rows.filter { $0.isPinned && selected.contains($0.id) }.map(\.id))
        selectedSidebarTodayIDs = selected.subtracting(selectedSidebarPinIDs)
    }

    /// The selected rows in display order. A collapsed split contributes each of its panes once.
    var selectedSidebarTabs: [BrowserTab] {
        let ids = selectedSidebarPinIDs.union(selectedSidebarTodayIDs)
        guard !ids.isEmpty else { return [] }
        if selectionUsesHorizontalRows {
            return horizontalTabRows.filter { ids.contains($0.id) }.flatMap { $0.members ?? [$0.tab] }
        }
        let space = currentSpace
        let rows = visibleSidebarPinnedTabs(in: space) + visibleSidebarTodayTabs(in: space)
        let visible = Set(rows.map(\.id))
        let groups = sidebarSplitGroups(in: space.allTabs, space: space)
        return rows.filter { ids.contains($0.id) }.flatMap { row -> [BrowserTab] in
            guard let group = groups.first(where: { $0.contains { $0 === row } }),
                  group.filter({ visible.contains($0.id) }).count == 1 else { return [row] }
            return group
        }
    }

    func makeSidebarCopy(of source: BrowserTab, in space: Space) -> BrowserTab {
        let live = library.existingController(for: source)
        let state = live == nil ? source.interactionState : live?.page.sessionState()
        let copy = BrowserTab(url: source.url, title: source.title, isPinned: source.isPinned,
                              interactionState: state, isPrivate: source.isPrivate)
        copy.websiteSessionProfileID = live == nil ? source.websiteSessionProfileID : space.websiteProfileID
        if let web = live?.page.view as? WKWebView, let draft = DuplicatedPageDraft(source: web, url: source.url) {
            library.duplicatedDrafts.setObject(draft, forKey: copy)
        }
        copy.windowKey = windowKey
        copy.customTitle = source.customTitle
        copy.customIcon = source.customIcon
        copy.todayGroup = source.todayGroup
        copy.pinAsRow = source.pinAsRow
        copy.pinnedHomeURL = source.pinnedHomeURL
        return copy
    }

    func duplicateSidebarTabs(_ sources: [BrowserTab]) {
        let space = currentSpace
        guard let first = sources.first,
              sources.allSatisfy({ lists($0) && $0.isPrivate == space.isPrivate && self.space(containing: $0) === space }) else { return }
        var copies: [UUID: BrowserTab] = [:]
        for source in sources {
            copies[source.id] = makeSidebarCopy(of: source, in: space)
        }
        func insertingCopies(_ tabs: [BrowserTab]) -> [BrowserTab] {
            tabs.flatMap { tab in copies[tab.id].map { [$0, tab] } ?? [tab] }
        }
        space.pinned = insertingCopies(space.pinned)
        space.today = insertingCopies(space.today)
        for source in sources {
            if let folder = source.pinFolderID, let copy = copies[source.id] { space.setPinFolder(folder, for: copy) }
        }
        duplicateSplitGroups(for: copies.mapValues(\.id), in: space)
        let focused = currentTab.flatMap { copies[$0.id] } ?? copies[first.id]
        if let focused { select(focused) }
        library.tabMirroringDidChange(in: space, from: self)
        scheduleSave()
    }

    /// Keep a wandered page and its controller alive while the saved pin returns home.
    func commandClickPin(_ tab: BrowserTab) {
        guard tab.isPinned, !tab.isPrivate, tab.favoriteID == nil,
              let space = space(containing: tab),
              let index = space.pinned.firstIndex(where: { $0 === tab }),
              let home = tab.pinnedHomeURL ?? tab.url else { return }
        clearSidebarPinSelection()
        guard tab.canReturnToPinnedPage else {
            library.openInNewTab(home, from: tab, foreground: false)
            return
        }

        // A saved split references its pin by ID, including in background windows.
        // Keep that pane at home and open the wandered address in Today.
        if let current = tab.url, space.splitPair?.contains(tab.id) == true ||
            library.windows.contains(where: { $0.split(containing: tab.id, in: space) != nil }) {
            library.openInNewTab(current, from: tab, foreground: false)
            library.controller(for: tab).load(home, source: .typed)
            return
        }

        let owner = library.window(showing: tab) ?? self
        let wasCurrent = currentTab === tab
        var pinRecord = tab.record
        pinRecord.id = UUID()
        pinRecord.syncPinID = tab.syncPinID ?? tab.id
        pinRecord.url = home
        pinRecord.interactionState = nil
        pinRecord.websiteSessionProfileID = nil
        let replacement = BrowserTab(pinRecord)
        space.pinned[index] = replacement

        space.setPinFolder(nil, for: tab)
        tab.isPinned = false
        tab.pinnedHomeURL = nil
        tab.customTitle = nil
        tab.windowKey = owner.windowKey
        space.today.insert(tab, at: 0)
        if let page = library.existingController(for: tab)?.page { library.engine.pagePinDidChange(page) }
        library.controller(for: replacement).load(home, source: .typed)
        if wasCurrent { select(replacement) }
        library.scheduleSave()
    }

    func pinTargets(for tab: BrowserTab) -> [BrowserTab] {
        guard !isStandaloneWindow, !tab.isPrivate else { return [] }
        let selection = selectedSidebarTabs
        guard selection.count > 1, selection.contains(where: { $0 === tab }) else {
            let members = sidebarSplitMembers(containing: tab, in: currentSpace.allTabs, space: currentSpace)
            return members.isEmpty ? [tab] : members
        }
        return selection.allSatisfy { $0.isPinned == tab.isPinned } && canCreateFolder(with: selection, in: currentSpace)
            ? selection : []
    }

    func pinTabs(from tab: BrowserTab) {
        let targets = pinTargets(for: tab)
        if targets.count > 1 {
            setSidebarPins(targets, pinned: !tab.isPinned)
        } else if let target = targets.first {
            togglePinned(target)
            clearSidebarPinSelection()
        }
    }

    func setSidebarPins(_ tabs: [BrowserTab], pinned: Bool, asRows: Bool = false) {
        let space = currentSpace
        guard !isStandaloneWindow, !space.isPrivate, !tabs.isEmpty, tabs.allSatisfy({
            !$0.isPrivate && $0.isPinned != pinned && lists($0) && self.space(containing: $0) === space
        }) else { return }
        // Today inserts at the front, so unpin in reverse display order.
        for tab in pinned ? tabs : Array(tabs.reversed()) {
            togglePinned(tab)
            if pinned && (asRows || split(containing: tab.id, in: space) != nil) { tab.pinAsRow = true }
        }
        clearSidebarPinSelection()
        library.tabMirroringDidChange(in: space, from: self)
        scheduleSave()
    }

    func sidebarSplitGroups(in tabs: [BrowserTab], space: Space) -> [[BrowserTab]] {
        guard tabs.count >= 2, !splits(in: space).isEmpty else { return [] }
        let ids = Set(tabs.map(\.id))
        let groups = space.isPrivate ? splits(in: space) : splitBySpace[space.id]?.groups(intersecting: ids) ?? []
        return groups.compactMap { split in
            guard split.tabs.allSatisfy(ids.contains) else { return nil }
            return sidebarMembers(of: split, in: space)
        }
    }

    private func sidebarMembers(of split: TabSplit, in space: Space) -> [BrowserTab]? {
        guard let members = splitMembers(of: split, in: space), let first = members.first,
              members.allSatisfy({ $0.isPinned == first.isPinned && (!$0.isPinned || $0.pinFolderID == first.pinFolderID) })
        else { return nil }
        return members
    }

    func sidebarSplitMembers(containing tab: BrowserTab, in tabs: [BrowserTab], space: Space) -> [BrowserTab] {
        guard let group = split(containing: tab.id, in: space),
              let members = sidebarMembers(of: group, in: space),
              members.allSatisfy({ member in tabs.contains { $0.id == member.id } }) else { return [] }
        return members
    }

    func sidebarRows(_ tabs: [BrowserTab], groups: [[BrowserTab]]) -> [BrowserTab] {
        guard !groups.isEmpty else { return tabs }
        var groupForTab: [UUID: Int] = [:]
        for (index, members) in groups.enumerated() {
            for member in members { groupForTab[member.id] = index }
        }
        var shown = Set<Int>()
        return tabs.filter { tab in
            guard let index = groupForTab[tab.id] else { return true }
            return shown.insert(index).inserted
        }
    }

    func togglePinnedSection() {
        let space = currentSpace
        guard !space.isPrivate else { return }
        space.pinsCollapsed.toggle()
        if space.pinsCollapsed {
            if let anchor = sidebarSelectionAnchor, selectedSidebarPinIDs.contains(anchor) { sidebarSelectionAnchor = nil }
            selectedSidebarPinIDs.removeAll()
        }
        scheduleSave()
    }

    func visibleSidebarPinnedTabs(in space: Space) -> [BrowserTab] {
        // Bookmarks is independent of the vertical sidebar's disclosure state.
        let inPanel = panel == "bookmarks" && library.workbench.showsPinPanel
        guard inPanel || !space.pinsCollapsed else { return [] }
        if !inPanel, UserDefaults.standard.object(forKey: Preferences.showPinnedRowsKey) != nil,
           !UserDefaults.standard.bool(forKey: Preferences.showPinnedRowsKey) {
            return space.pinned
        }
        let folderRows = space.sidebarFolderRows(includeArticles: false, revealedTabs: revealedFolderTabs) {
            sidebarSplitGroups(in: $0, space: space)
        }
        var visible = folderRows.compactMap { row -> BrowserTab? in
            if case .tab(let tab, _, _) = row { return tab }
            return nil
        }
        let rootPins = space.rootPins
        visible.append(contentsOf: sidebarRows(rootPins, groups: sidebarSplitGroups(in: rootPins, space: space)))
        return visible
    }

    func moveSelectedPins(_ tabs: [BrowserTab], into folderID: UUID?) {
        let space = currentSpace
        guard tabs.count > 1, !space.isPrivate, tabs.allSatisfy({ $0.isPinned && self.space(containing: $0) === space }) else { return }
        let beforeTabs = space.pinned
        let beforeFolders = space.pinFolders
        let beforeAssignments = Self.pinAssignments(in: space)
        guard space.movePinnedTabs(tabs.map(\.id), into: folderID) != nil else { return }
        finishPinMoveUndo(space: space, beforeTabs: beforeTabs, beforeFolders: beforeFolders,
                          beforeAssignments: beforeAssignments)
        selectedSidebarPinIDs.removeAll()
        sidebarSelectionAnchor = nil
        library.scheduleSave()
        showToast("Moved \(tabs.count) pinned tabs · ⌘Z to undo")
    }

    func canCreateFolder(with tabs: [BrowserTab], in space: Space) -> Bool {
        !isStandaloneWindow && tabs.count > 1 && Set(tabs.map(\.id)).count == tabs.count && !space.isPrivate && tabs.allSatisfy { tab in
            !tab.isPrivate && lists(tab) && self.space(containing: tab) === space && tab.favoriteID == nil
        }
    }

    func beginFolder(with tabs: [BrowserTab]) {
        let space = currentSpace
        guard canCreateFolder(with: tabs, in: space), let window = nsWindow else { return }
        let nameField = NSTextField(string: "")
        nameField.placeholderString = "Folder name"
        nameField.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        let alert = NSAlert()
        alert.messageText = "New Pin Folder"
        alert.informativeText = "Keep the selected tabs together as pins in this folder."
        alert.accessoryView = nameField
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = nameField
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.createFolder(named: nameField.stringValue, with: tabs, in: space)
        }
    }

    func createFolder(named name: String, with tabs: [BrowserTab], in space: Space, inside parent: UUID? = nil) {
        organizeTabs(tabs, in: space) { space.addPinFolder(named: name, inside: parent) }
    }

    func dropSidebarSelection(_ tabs: [BrowserTab], before remainingRows: ArraySlice<BrowserTab>, pinned: Bool, folderID: UUID?) {
        let ids = Set(tabs.map(\.id))
        let before = remainingRows.first { !ids.contains($0.id) }
        for tab in tabs {
            library.moveSingle(tab, before: before, pinned: pinned, fallback: currentSpace, folderID: folderID)
        }
    }

    func selectMovedSidebarRows(_ tabs: [BrowserTab]) {
        let ids = Set(tabs.map(\.id))
        let pins = visibleSidebarPinnedTabs(in: currentSpace).map(\.id).filter(ids.contains)
        let today = visibleSidebarTodayTabs(in: currentSpace).map(\.id).filter(ids.contains)
        selectionUsesHorizontalRows = false
        selectedSidebarPinIDs = Set(pins)
        selectedSidebarTodayIDs = Set(today)
        sidebarSelectionAnchor = pins.first ?? today.first
    }

    func moveSelection(_ tabs: [BrowserTab], toFolder id: UUID, in space: Space) {
        organizeTabs(tabs, in: space) { space.pinFolders.first { $0.id == id && $0.feed == nil } }
    }

    private func organizeTabs(_ tabs: [BrowserTab], in space: Space, destination: () -> PinFolder?) {
        guard currentSpace === space, canCreateFolder(with: tabs, in: space) else { return }
        let beforeTabs = space.pinned
        let beforeFolders = space.pinFolders
        let beforeAssignments = Self.pinAssignments(in: space)
        guard let folder = destination() else { return }
        let selected = Set(tabs.map(\.id))
        let promoted = space.today.enumerated().compactMap { index, tab -> PromotedTodayTab? in
            guard selected.contains(tab.id) else { return nil }
            return PromotedTodayTab(tab: tab, index: index, group: tab.todayGroup, mirrorID: tab.mirroredTabID,
                                    windowKey: tab.windowKey, archiveStart: tab.archiveTimerStartedAt)
        }
        for tab in tabs where !tab.isPinned { togglePinned(tab) }
        _ = space.movePinnedTabs(tabs.map(\.id), into: folder.id)
        if !promoted.isEmpty { library.tabMirroringDidChange(in: space, from: self) }
        finishPinMoveUndo(space: space, beforeTabs: beforeTabs, beforeFolders: beforeFolders,
                          beforeAssignments: beforeAssignments)
        pinMoveUndo?.promoted = promoted
        if !promoted.isEmpty { pinMoveUndo?.afterTodayIDs = space.today.map(\.id) }
        clearSidebarPinSelection()
        library.scheduleSave()
        showToast("Moved \(tabs.count) tabs into \(folder.name) · ⌘Z to undo")
    }

    var canUndoSidebarPinMove: Bool {
        guard let undo = pinMoveUndo, undo.space.pinned.map(\.id) == undo.afterTabIDs,
              undo.afterTodayIDs.map({ $0 == undo.space.today.map(\.id) }) ?? true,
              undo.space.pinFolders == undo.afterFolders,
              Self.pinAssignments(in: undo.space) == undo.afterAssignments else { return false }
        return true
    }

    func undoSidebarPinMove() {
        guard canUndoSidebarPinMove, let undo = pinMoveUndo else { pinMoveUndo = nil; return }
        for item in undo.promoted {
            togglePinned(item.tab)
            item.tab.windowKey = item.windowKey
            item.tab.todayGroup = item.group
            item.tab.mirroredTabID = item.mirrorID
            item.tab.archiveTimerStartedAt = item.archiveStart
        }
        if !undo.promoted.isEmpty {
            let returned = Set(undo.promoted.map { $0.tab.id })
            undo.space.today.removeAll { returned.contains($0.id) }
            for item in undo.promoted { undo.space.today.insert(item.tab, at: min(item.index, undo.space.today.count)) }
            library.tabMirroringDidChange(in: undo.space, from: self)
        }
        guard undo.space.restorePinnedOrganization(undo.tabs, folders: undo.folders,
                                                   folderIDs: Self.folderMap(undo.assignments)) else {
            pinMoveUndo = nil
            return
        }
        pinMoveUndo = nil
        selectedSidebarPinIDs.removeAll()
        sidebarSelectionAnchor = nil
        library.scheduleSave()
        showToast("Pin move undone")
    }

    func clearSidebarMoveUndo() {
        pinMoveUndo = nil
        horizontalMoveUndo = nil
    }

    func clearSidebarPinSelection() {
        selectionUsesHorizontalRows = false
        selectedSidebarPinIDs.removeAll()
        selectedSidebarTodayIDs.removeAll()
        sidebarSelectionAnchor = nil
    }

    private func finishPinMoveUndo(space: Space, beforeTabs: [BrowserTab], beforeFolders: [PinFolder],
                                   beforeAssignments: [PinAssignment]) {
        pinMoveUndo = PinMoveUndo(space: space, tabs: beforeTabs, folders: beforeFolders,
                                  assignments: beforeAssignments, afterTabIDs: space.pinned.map(\.id),
                                  afterFolders: space.pinFolders, afterAssignments: Self.pinAssignments(in: space))
    }

    private static func pinAssignments(in space: Space) -> [PinAssignment] {
        space.pinned.map { PinAssignment(tabID: $0.id, folderID: $0.pinFolderID) }
    }

    private static func folderMap(_ assignments: [PinAssignment]) -> [UUID: UUID?] {
        var result: [UUID: UUID?] = [:]
        for assignment in assignments { result.updateValue(assignment.folderID, forKey: assignment.tabID) }
        return result
    }

    var currentSpace: Space {
        // Avoid an actor-isolated predicate passed through Sequence.first(where:). In the SwiftUI
        // window builder that closure can cross the dynamic executor check before BrowserWindow's
        // body has finished evaluating. This lookup is small and synchronous; iterate in place.
        if let privateWindowSpace { return privateWindowSpace }
        for space in spaces where space.id == selectedSpaceID { return space }
        return regularSpaces[0]
    }

    var currentTab: BrowserTab? {
        let space = currentSpace
        guard let id = tabSelection[space.id] else { return nil }
        guard let tab = space.tab(id: id), lists(tab) else { return nil }
        return tab
    }

    /// Whether this window's sidebar lists a tab: pinned and favourite tabs in every window,
    /// Today tabs only in the window they belong to (see `Library.owner(of:)`).
    func lists(_ tab: BrowserTab) -> Bool {
        if isPrivateWindow { return tab.isPrivate && tab.windowKey == windowKey }
        if isStandaloneWindow { return !tab.isPrivate && !tab.isPinned && tab.favoriteID == nil && tab.windowKey == windowKey }
        if library.tabMirroringEnabled, !tab.isPinned, tab.favoriteID == nil,
           tab.windowKey != windowKey, let mirrorID = tab.mirroredTabID,
           let space = space(containing: tab),
           space.today.contains(where: { $0.windowKey == windowKey && $0.mirroredTabID == mirrorID }) {
            return false
        }
        return tab.isPinned || tab.favoriteID != nil || library.owner(of: tab) === self
    }

    /// This window's Today tabs in a space, without the ones favourite tiles hold.
    func visibleSidebarTodayTabs(in space: Space) -> [BrowserTab] {
        let tabs = listedToday(in: space)
        let groups = sidebarSplitGroups(in: tabs, space: space)
        let rows = space.sidebarTodayRows(tabs, foldedGroups: foldedTodayGroupIDs, visibleTabs: Set(visibleTabIDs))
        return sidebarRows(rows, groups: groups)
    }

    var currentTodayGroupIDs: Set<UUID> {
        Set(listedToday(in: currentSpace).compactMap { $0.todayGroup?.id })
    }

    var restorableFoldedTodayGroupIDs: Set<UUID> {
        let savedGroupIDs = Set(library.regularSpaces.flatMap { $0.today.compactMap { $0.todayGroup?.id } })
        return foldedTodayGroupIDs.intersection(savedGroupIDs)
    }

    var canFoldAllTodayGroups: Bool { !currentTodayGroupIDs.subtracting(foldedTodayGroupIDs).isEmpty }
    var canUnfoldAllTodayGroups: Bool { !currentTodayGroupIDs.intersection(foldedTodayGroupIDs).isEmpty }

    func setAllTodayGroupsFolded(_ folded: Bool) {
        let ids = currentTodayGroupIDs
        if folded { foldedTodayGroupIDs.formUnion(ids) }
        else { foldedTodayGroupIDs.subtract(ids) }
        selectedSidebarTodayIDs.formIntersection(visibleSidebarTodayTabs(in: currentSpace).map(\.id))
    }

    func listedToday(in space: Space) -> [BrowserTab] {
        let groups = splits(in: space)
        let tabs = space.listedToday.filter(lists)
        guard groups.contains(where: { $0.favoriteID != nil }) else { return tabs }
        let tiles = Set(library.favorites(for: space.websiteProfileID).filter { $0.split != nil }.map(\.id))
        let held = Set(groups.filter { $0.favoriteID.map(tiles.contains) == true }.flatMap(\.tabs))
        return tabs.filter { !held.contains($0.id) }
    }

    /// This window's Today tabs in a space, favourite tabs included.
    func today(in space: Space) -> [BrowserTab] { space.today.filter(lists) }

    var currentController: TabController? { currentTab.map(controller(for:)) }

    /// The tab this window shows (or last showed) in a space.
    func selectedTabID(in space: Space) -> UUID? { tabSelection[space.id] }

    private var lastFullscreenReturn: TimeInterval = 0

    private func frontFullscreenVideo(for tab: BrowserTab) -> Bool {
        guard let view = library.existingController(for: tab)?.page.view as? WKWebView,
              view.fullscreenState == .inFullscreen, let window = view.window,
              window.isVisible, window !== NSApp.keyWindow,
              !library.windows.contains(where: { $0.nsWindow === window }) else { return false }
        window.makeKeyAndOrderFront(nil)
        return true
    }

    func returnFromFullscreenPlaceholder() {
        guard let window = nsWindow, window.isKeyWindow, NSApp.isActive else { return }
        if UserDefaults.standard.bool(forKey: "ark.fullscreen.keepBrowserWindow"), window.isOnActiveSpace { return }
        if let event = NSApp.currentEvent, event.window === window,
           [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type),
           ProcessInfo.processInfo.systemUptime - event.timestamp < 1 { return }
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, window.isKeyWindow, NSApp.isActive, window.attachedSheet == nil,
                  let tab = self.currentTab else { return }
            if UserDefaults.standard.bool(forKey: "ark.fullscreen.keepBrowserWindow"), window.isOnActiveSpace { return }
            let now = ProcessInfo.processInfo.systemUptime
            if now - self.lastFullscreenReturn > 1, self.frontFullscreenVideo(for: tab) {
                self.lastFullscreenReturn = now
            }
        }
    }

    /// Shows a tab. If another window already shows it, that window comes forward instead, like Arc.
    func select(_ tab: BrowserTab) {
        guard !isPrivateWindow || lists(tab) else { return }
        if isStandaloneWindow && !lists(tab) {
            if let owner = library.owner(of: tab), owner !== self {
                owner.select(tab)
                owner.nsWindow?.makeKeyAndOrderFront(nil)
            }
            return
        }
        if recentTabCycle != nil { cancelRecentTabCycle() }
        if currentTab?.id == tab.id, frontFullscreenVideo(for: tab) { return }
        if currentTab?.id != tab.id { library.catchUpMirroredTab(tab) }
        let previouslyVisible = currentTab
        newFolderSpaceID = nil
        clearSidebarPinSelection()
        if let other = library.window(showing: tab), other !== self {
            other.nsWindow?.makeKeyAndOrderFront(nil)
            return
        }
        // Another window's Today tab opens over there.
        if library.isOwnedElsewhere(tab, than: self), let owner = library.owner(of: tab), owner !== self {
            owner.select(tab)
            owner.nsWindow?.makeKeyAndOrderFront(nil)
            return
        }
        guard let space = space(containing: tab) else { return }
        if previouslyVisible?.id != tab.id {
            let continuesRun = Preferences.foregroundLinksBeside && backgroundLinkRun.map { run in
                [previouslyVisible?.id, tab.id].allSatisfy { id in
                    id == run.opener || id.map { run.opened.contains($0) } == true
                }
            } == true
            if !continuesRun { backgroundLinkRun = nil }
        }
        // A Today tab no open window owns becomes this window's.
        if !tab.isPinned, tab.favoriteID == nil, tab.windowKey != windowKey { tab.windowKey = windowKey }
        if previouslyVisible !== tab { previouslyVisible?.restartArchiveTimer() }
        if space.id != selectedSpaceID { selectSpace(space, resolving: false) }
        backgroundLinksBySpace[space.id]?.removeAll { $0 == tab.id }
        setSelection(tab, in: space)
        documentPiPSwitched(from: previouslyVisible)
        tab.lastActive = .now
        dismissFind()
        reader = nil
        library.existingController(for: tab)?.recoverIfNeeded()
        scheduleSave()
    }

    func selectSpace(_ space: Space) { selectSpace(space, resolving: true) }

    /// If the originating Space is deleted elsewhere, preserve this window's tabs in a
    /// remaining Space rather than deleting them along with the Space's pinned content.
    func relocateStandaloneTabs(from source: Space, to destination: Space) {
        guard isStandaloneWindow, selectedSpaceID == source.id, source !== destination else { return }
        let active = currentTab
        let tabs = source.today.filter { $0.windowKey == windowKey && !$0.isPrivate }
        let ids = Set(tabs.map(\.id))
        let groups = splits(in: source).filter { $0.tabs.allSatisfy(ids.contains) }
        for tab in tabs.reversed() {
            library.move(tab, to: destination)
            tab.windowKey = windowKey
        }
        selectedSpaceID = destination.id
        for group in groups { storeMovedSplit(group, from: source, to: destination) }
        if let active, destination.today.contains(where: { $0 === active }) { select(active) }
        library.scheduleSave()
    }

    private func selectSpace(_ space: Space, resolving: Bool) {
        guard !isPrivateWindow, !isStandaloneWindow, space.id != selectedSpaceID, spaces.contains(where: { $0 === space }) else { return }
        backgroundLinkRun = nil
        if recentTabCycle != nil { cancelRecentTabCycle() }
        let previouslyVisible = currentTab
        clearSidebarPinSelection()
        closeGlance()
        if library.browsingProfile(in: currentSpace) != library.browsingProfile(in: space) {
            commandBar = nil
        }
        if space.isPrivate, !currentSpace.isPrivate { spaceBeforePrivate = selectedSpaceID }
        selectedSpaceID = space.id
        if resolving {
            previouslyVisible?.restartArchiveTimer()
            resolveSelection(in: space)
        }
        if let tab = currentTab { library.existingController(for: tab)?.page.handoffBackgroundPlayback() }
        if resolving { documentPiPSwitched(from: previouslyVisible) }
        dismissFind()
        reader = nil
        toast = nil
        scheduleSave()
    }

    private func documentPiPSwitched(from previous: BrowserTab?) {
        let selected = currentTab
        guard previous?.id != selected?.id else { return }
        if let selected { library.existingController(for: selected)?.returnFromAutomaticDocumentPiP() }
        if let previous { library.existingController(for: previous)?.beginAutomaticDocumentPiP() }
    }

    /// Keep local-only splits intact and place mirrored groups in the window that owns their tabs.
    func applySyncedSplits(_ layouts: [BrowserSyncSplit], in space: Space) {
        let old = splits(in: space)
        let ids = Set(space.allTabs.filter(lists).map(\.id))
        let eligible = Set(space.allTabs.filter { tab in
            guard let url = tab.url, tab.favoriteID == nil else { return false }
            return ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.user == nil && url.password == nil
        }.map(\.id))
        var groups = old.filter { ids.isSuperset(of: $0.tabs) && ($0.favoriteID != nil || !eligible.isSuperset(of: $0.tabs)) }
        var used = Set(groups.flatMap(\.tabs))
        for layout in layouts where ids.isSuperset(of: layout.tabs) && used.isDisjoint(with: layout.tabs) {
            let existing = old.first { $0.tabs == layout.tabs }
            if space.pinned.contains(where: { layout.tabs.contains($0.id) }) && existing == nil,
               !space.today.contains(where: { layout.tabs.contains($0.id) }),
               library.windowsByAge.first(where: { !$0.isPrivateWindow && !$0.isStandaloneWindow }) !== self { continue }
            if let group = TabSplit(synced: layout, existing: existing, selected: tabSelection[space.id]) {
                groups.append(group)
                used.formUnion(group.tabs)
            }
        }
        setSplits(groups, in: space)
        if let selected = tabSelection[space.id], !ids.contains(selected) {
            tabSelection[space.id] = nil
            if selectedSpaceID == space.id { resolveSelection(in: space) }
        }
    }

    /// Show the tab the Space last had unless another window has it.
    private func resolveSelection(in space: Space) {
        defer { revealFolderPin(currentTab, in: space) }
        if let remembered = tabSelection[space.id] {
            let busy = library.windows.contains { $0 !== self && $0.isShowing(remembered) }
            if var pair = split(containing: remembered, in: space), pair.isOpen, !canShowSplit(pair, in: space) {
                pair.isOpen = false
                storeSplit(pair, in: space)
            }
            if !busy { return }
            tabSelection[space.id] = nil
        }
        let valid = splits(in: space).filter { splitMembers(of: $0, in: space) != nil }
        setSplits(valid, in: space)
        if let pair = valid.first(where: { $0.isOpen && canShowSplit($0, in: space) }) {
            tabSelection[space.id] = pair.contains(pair.focused) ? pair.focused : pair.first
            return
        }
        // The space's last tab if it's this window's, else this window's most recent one there.
        let mine = { (t: BrowserTab) in t.isPinned || t.favoriteID != nil || t.windowKey == self.windowKey }
        let candidates = [space.selectedTab].compactMap { $0 }.filter(mine)
            + today(in: space).filter { $0.windowKey == windowKey }.sorted { $0.lastActive > $1.lastActive }
            + [space.selectedTab].compactMap { $0 }.filter(lists)
        guard let tab = candidates.first(where: { library.window(showing: $0) == nil }) else { return }
        tabSelection[space.id] = tab.id
    }

    private func revealFolderPin(_ tab: BrowserTab?, in space: Space, preservingReturnedPins: Bool = false) {
        guard let tab else { return }
        var collapsed: [UUID] = []
        var id = tab.pinFolderID
        while let folderID = id, let folder = space.pinFolders.first(where: { $0.id == folderID }) {
            if folder.isCollapsed { collapsed.append(folderID) }
            id = folder.parentID
        }
        guard !collapsed.isEmpty else { return }
        let groups = sidebarSplitGroups(in: space.pinned, space: space)
        let selectedGroup = groups.first { $0.contains { $0.id == tab.id } }
        let splitPinIDs = Set(groups.joined().map(\.id))
        for folderID in collapsed {
            let previous = revealedFolderTabs[folderID] ?? []
            let returned: Set<UUID>
            if let selectedGroup {
                returned = previous.union(selectedGroup.map(\.id))
            } else if preservingReturnedPins {
                // A two-pane row became a single pin. Its surviving pane is still
                // part of the same visit, so retain the other returned child too.
                returned = previous.union([tab.id])
            } else {
                // Each collapsed ancestor keeps its returned splits and its most recent individual pin.
                returned = previous.intersection(splitPinIDs).union([tab.id])
            }
            if returned != previous { revealedFolderTabs[folderID] = returned }
        }
    }

    private func setSelection(_ tab: BrowserTab?, in space: Space, preservingReturnedPins: Bool = false) {
        if tab != nil, tabSelection[space.id] == nil {
            closedPeeks.removeAll { $0.spaceID == space.id && $0.sourceID == nil }
            if space.id == selectedSpaceID, let glance, glance.sourceTabID == nil { closeGlance() }
        }
        if let previous = tabSelection[space.id], previous != tab?.id {
            lastUsedTabIDs[space.id] = previous
        }
        revealFolderPin(tab, in: space, preservingReturnedPins: preservingReturnedPins)
        tabSelection[space.id] = tab?.id
        library.videoMiniPlayer.selected(tab, in: self)
        var groups = splits(in: space)
        if groups.contains(where: \.isOpen) || tab.flatMap({ split(containing: $0.id, in: space) }) != nil {
            for index in groups.indices {
                let selected = tab.map { groups[index].contains($0.id) } ?? false
                guard groups[index].isOpen || selected else { continue }
                let open = selected && canShowSplit(groups[index], in: space)
                groups[index].isOpen = open
                if let tab, open { groups[index].focused = tab.id }
            }
            setSplits(groups, in: space)
        }
        // Remembered with the space, for the next launch.
        space.selectedTabID = tab?.id
        if let tab, let c = library.existingController(for: tab) {
            c.page.handoffBackgroundPlayback()
            engine.pageDidBecomeActive(c.page)
        }
        if selectedSpaceID == space.id { followGlance() }
    }

    private func hideReturnedPins(_ ids: Set<UUID>) {
        for (folderID, pins) in revealedFolderTabs where !pins.isDisjoint(with: ids) {
            let remaining = pins.subtracting(ids)
            revealedFolderTabs[folderID] = remaining.isEmpty ? nil : remaining
        }
    }

    /// Unloading a pinned row closes its live pages but keeps its saved pane layout.
    func moveOffPinnedGroup(_ group: TabSplit, in space: Space) {
        // Every collapsed ancestor remembers the row, even in a background window.
        hideReturnedPins(Set(group.tabs))
        guard let selected = selectedTabID(in: space) else { return }
        let overlaps = split(containing: selected, in: space).map { $0.isOpen && $0.tabs.contains(where: group.contains) } ?? false
        guard group.contains(selected) || overlaps else { return }
        if selectedSpaceID == space.id {
            dismissFind()
            reader = nil
            if Preferences.previousTabScope.includes(isPrivate: space.isPrivate), let previous = lastUsedTab, !group.contains(previous.id),
               split(containing: previous.id, in: space)?.tabs.contains(where: group.contains) != true {
                setSelection(previous, in: space)
                return
            }
        }
        setSelection(nil, in: space)
    }

    /// `tab` is going away from this window (closed, moved, or opened in another window).
    /// Arc moves to the tab below, then above.
    func moveOff(_ tab: BrowserTab, in space: Space, closing: Bool = false) {
        if tab.isPinned { hideReturnedPins([tab.id]) }
        let partner = detachSplit(containing: tab, in: space)
        guard tabSelection[space.id] == tab.id else { return }
        if selectedSpaceID == space.id { dismissFind(); reader = nil }
        if let partner {
            setSelection(partner, in: space, preservingReturnedPins: closing && tab.isPinned)
            return
        }
        if closing, tab.url == nil, library.existingController(for: tab) == nil,
           let previous = lastUsedTab, previous.isPinned,
           library.existingController(for: previous) != nil {
            select(previous)
            return
        }
        if closing, Preferences.previousTabScope.includes(isPrivate: space.isPrivate), let previous = lastUsedTab {
            select(previous)
            return
        }
        let list = today(in: space)
        guard !tab.isPinned, let i = list.firstIndex(where: { $0.id == tab.id }) else {
            // Leaving a pinned tab only unloads it, like Arc.
            setSelection(nil, in: space)
            return
        }
        if closing, list.count == 1, !tab.isPrivate, !Preferences.previousTabScope.includes(isPrivate: space.isPrivate),
           Preferences.newTabAfterLast || (Preferences.keepWindowScope.includes(isPrivate: false) && !space.pinned.contains { library.existingController(for: $0) != nil }) {
            setSelection(nil, in: space)
            return
        }
        let elsewhere = Set(library.windows.filter { $0 !== self }.flatMap(\.visibleTabIDs))
        let free = { (t: BrowserTab) in !elsewhere.contains(t.id) && t.id != tab.id }
        let next = list[(i + 1)...].first(where: free)
            ?? list[..<i].reversed().first(where: free)
            ?? space.pinned.last(where: free)
        setSelection(next, in: space)
    }

    /// A tab this window showed was dragged into another space.
    func tabLeft(_ tab: BrowserTab, space: Space) {
        closeGlanceIfSource(tab.id)
        let partner = detachSplit(containing: tab, in: space)
        guard tabSelection[space.id] == tab.id else { return }
        let elsewhere = Set(library.windows.filter { $0 !== self }.flatMap(\.visibleTabIDs))
        setSelection(partner ?? space.allTabs.first { !elsewhere.contains($0.id) && lists($0) }, in: space)
    }

    /// The space this window shows was deleted or closed.
    func leaveSpace() {
        if isPrivateWindow { closePrivateWindow(); return }
        tabSelection[selectedSpaceID] = nil
        lastUsedTabIDs[selectedSpaceID] = nil
        splitBySpace[selectedSpaceID] = nil
        let back = regularSpaces.first { $0.id == spaceBeforePrivate && $0.id != selectedSpaceID }
            ?? regularSpaces.first { $0.id != selectedSpaceID } ?? regularSpaces[0]
        selectedSpaceID = back.id
        spaceBeforePrivate = nil
        resolveSelection(in: back)
        dismissFind()
        reader = nil
    }

    /// Keep the recent-tab switcher's pin eligibility independent of the tab bar.
    var orderedTabs: [BrowserTab] {
        let space = currentSpace
        return (isStandaloneWindow || space.pinsCollapsed ? [] : space.pinned) + today(in: space)
    }

    /// Numbered and adjacent navigation follow the visible tab list.
    private var tabNavigationOrder: [BrowserTab] {
        library.workbench.showsPinPanel ? today(in: currentSpace) : orderedTabs
    }

    struct HorizontalTabRow: Identifiable {
        let first: BrowserTab
        let tab: BrowserTab
        let split: TabSplit?
        let members: [BrowserTab]?
        let id: UUID

        @MainActor init(first: BrowserTab, tab: BrowserTab, split: TabSplit?, members: [BrowserTab]?) {
            self.first = first
            self.tab = tab
            self.split = split
            self.members = members
            id = first.id
        }

        func contains(_ id: UUID) -> Bool { self.id == id || split?.contains(id) == true }
    }

    /// Drawing, range selection and bulk commands all use the order visible on the tab strip.
    var horizontalTabRows: [HorizontalTabRow] {
        let space = currentSpace
        let tabs = today(in: space)
        let ids = Set(tabs.map(\.id))
        var grouped: [UUID: (TabSplit, [BrowserTab])] = [:]
        let groups = space.isPrivate ? splits(in: space) : splitBySpace[space.id]?.groups(intersecting: ids) ?? []
        for split in groups where split.tabs.allSatisfy(ids.contains) && canShowSplit(split, in: space) {
            guard let members = splitMembers(of: split, in: space) else { continue }
            for member in members { grouped[member.id] = (split, members) }
        }
        var shown = Set<UUID>()
        return tabs.compactMap { tab in
            guard let (split, members) = grouped[tab.id] else {
                return HorizontalTabRow(first: tab, tab: tab, split: nil, members: nil)
            }
            guard shown.insert(split.first).inserted else { return nil }
            let focused = members.first { $0.id == split.focused } ?? tab
            return HorizontalTabRow(first: tab, tab: focused, split: split, members: members)
        }
    }

    /// Both the insertion marker and the eventual drop use the same ordering rules.
    func horizontalTabPlacement(in rows: [HorizontalTabRow], moving rowIDs: Set<UUID>, relativeTo targetID: UUID,
                                after: Bool) -> (moving: [HorizontalTabRow], following: ArraySlice<HorizontalTabRow>)? {
        let moving = rows.filter { rowIDs.contains($0.id) }
        var remaining = rows.filter { !rowIDs.contains($0.id) }
        guard !moving.isEmpty, moving.count == rowIDs.count,
              let target = remaining.firstIndex(where: { $0.id == targetID }) else { return nil }
        let insertion = target + (after ? 1 : 0)
        let following = remaining[insertion...]
        remaining.insert(contentsOf: moving, at: insertion)
        guard remaining.map(\.id) != rows.map(\.id) else { return nil }
        return (moving, following)
    }

    private struct TabOrderChange {
        let before: [UUID]
        let after: [UUID]

        @MainActor func restored(in stored: [BrowserTab]) -> [BrowserTab]? {
            guard before != after else { return stored }
            let ids = Set(after)
            let visible = stored.filter { ids.contains($0.id) }
            guard visible.map(\.id) == after else { return nil }
            let byID = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, $0) })
            var order = before.compactMap { byID[$0] }.makeIterator()
            return stored.map { ids.contains($0.id) ? order.next() ?? $0 : $0 }
        }
    }

    func undoHorizontalTabMove() -> Bool {
        guard let undo = horizontalMoveUndo else { return false }
        horizontalMoveUndo = nil
        let space = currentSpace
        guard undo.space == space.id, let today = undo.today.restored(in: space.today) else { return false }
        space.today = today
        library.tabMirroringDidChange(in: space, from: self)
        scheduleSave()
        return true
    }

    /// Reorder this window's Today slots, keeping split rows together and other windows' slots in place.
    func reorderHorizontalTabs(_ rowIDs: Set<UUID>, relativeTo targetID: UUID, after: Bool) {
        let rows = horizontalTabRows
        guard let placement = horizontalTabPlacement(in: rows, moving: rowIDs, relativeTo: targetID, after: after) else { return }
        var rowForTab: [UUID: UUID] = [:]
        for row in rows {
            for tab in row.members ?? [row.tab] { rowForTab[tab.id] = row.id }
        }
        let space = currentSpace
        let visible = today(in: space)
        let groups = Dictionary(grouping: visible) { rowForTab[$0.id] }
        let lifted = placement.moving.flatMap { groups[$0.id] ?? [] }
        var ordered = visible.filter { tab in rowForTab[tab.id].map(rowIDs.contains) != true }
        let next = placement.following.lazy.compactMap { groups[$0.id]?.first }.first
        let index = next.flatMap { tab in ordered.firstIndex { $0.id == tab.id } } ?? ordered.endIndex
        ordered.insert(contentsOf: lifted, at: index)
        horizontalMoveUndo = (space.id, TabOrderChange(before: visible.map(\.id), after: ordered.map(\.id)))
        var iterator = ordered.makeIterator()
        space.today = space.today.map { tab in rowForTab[tab.id] != nil ? iterator.next() ?? tab : tab }
        library.tabMirroringDidChange(in: space, from: self)
        scheduleSave()
    }

    /// Search-style numbered targets: a folded Today group is one place and a split is one row.
    /// The default remains Ark's existing tab order unless this is explicitly enabled.
    var numberedTabTargets: [(id: UUID, tab: BrowserTab)] {
        guard UserDefaults.standard.bool(forKey: "ark.tabs.groupedNumbers") else {
            return tabNavigationOrder.map { ($0.id, $0) }
        }
        let space = currentSpace
        if library.workbench.showsPinPanel {
            return horizontalTabRows.map { ($0.id, $0.tab) }
        }
        let pins = visibleSidebarPinnedTabs(in: space)
        let todayTabs = today(in: space).filter { $0.favoriteID == nil }
        let rows = sidebarRows(todayTabs, groups: sidebarSplitGroups(in: todayTabs, space: space))
        let selectedID = currentTab?.id
        var groups: [UUID] = []
        var byGroup: [UUID: [BrowserTab]] = [:]
        var loose: [BrowserTab] = []
        for tab in rows {
            guard let group = tab.todayGroup?.id else { loose.append(tab); continue }
            if byGroup[group] == nil { groups.append(group) }
            byGroup[group, default: []].append(tab)
        }
        var targets = pins.map { (id: $0.id, tab: $0) }
        for group in groups {
            let members = byGroup[group] ?? []
            if foldedTodayGroupIDs.contains(group) {
                let current = members.first { $0.id == selectedID }
                let recentLive = members.filter(\.hasLiveMacPage).max { $0.lastActive < $1.lastActive }
                if let representative = current ?? recentLive { targets.append((id: group, tab: representative)) }
            } else {
                targets.append(contentsOf: members.filter { $0.hasLiveMacPage || $0.id == selectedID }.map { (id: $0.id, tab: $0) })
            }
        }
        targets.append(contentsOf: loose.map { (id: $0.id, tab: $0) })
        return targets
    }

    enum NumberedSidebarItem {
        case favorite(Favorite)
        case tab(id: UUID, tab: BrowserTab)

        var id: UUID {
            switch self {
            case .favorite(let favorite): favorite.id
            case .tab(let id, _): id
            }
        }
    }

    var numberedSidebarItems: [NumberedSidebarItem] {
        let includeFavorites = UserDefaults.standard.bool(forKey: Preferences.numberFavoritesKey)
        let favorites = includeFavorites ? sortedFavorites : []
        let favoriteIDs = Set(favorites.map(\.id))
        let tabs = numberedTabTargets.compactMap { target -> NumberedSidebarItem? in
            if let owner = target.tab.favoriteID, favoriteIDs.contains(owner) { return nil }
            return .tab(id: target.id, tab: target.tab)
        }
        return favorites.map(NumberedSidebarItem.favorite) + tabs
    }

    func selectTab(number n: Int) {
        let items = numberedSidebarItems
        let i = n == 9 && !UserDefaults.standard.bool(forKey: Preferences.ninthTabKey) ? items.count - 1 : n - 1
        guard items.indices.contains(i) else { return }
        switch items[i] {
        case .favorite(let favorite): open(favorite)
        case .tab(_, let tab): select(tab)
        }
    }

    func selectAdjacentTab(_ delta: Int) {
        let tabs = tabNavigationOrder
        guard let first = tabs.first else { return }
        guard let cur = currentTab, let i = tabs.firstIndex(where: { $0.id == cur.id }) else {
            let hiddenPin = currentTab?.isPinned == true
            guard tabs.count > 1 || hiddenPin else { return }
            select(hiddenPin && delta < 0 ? tabs.last ?? first : first)
            return
        }
        guard tabs.count > 1 else { return }
        select(tabs[(i + delta + tabs.count) % tabs.count])
    }

    // MARK: Control-Tab

    struct RecentTabCycle {
        var tabs: [BrowserTab]
        let previewIDs: Set<UUID>
        let originPreviewID: UUID?
        var index: Int
    }

    func controlTab(_ delta: Int, from preview: LinkPreviewWindow? = nil, modifiers: NSEvent.ModifierFlags = []) {
        guard Preferences.controlTabRecentOrder else {
            selectAdjacentTab(delta)
            return
        }
        var cycle: RecentTabCycle
        if let existing = recentTabCycle {
            cycle = existing
        } else {
            let profile = library.browsingProfile(in: currentSpace)
            let previews = library.linkWindows.values.filter { $0.profile == (preview?.profile ?? profile) }
                .map(\.tab).sorted { $0.lastActive > $1.lastActive }
            let mainTabs = preview == nil || preview?.profile == profile ? switcherTabs(prioritizePrevious: false) : []
            // Keep browser and Little Ark ordering within their groups. When the cycle
            // is full, discard the older tail, keeping the originating tab eligible.
            var main = mainTabs[...]
            var small = previews.filter { $0 !== preview?.tab }[...]
            let limit = preview == nil ? 5 : 4
            while main.count + small.count > limit {
                if let oldestPreview = small.last,
                   main.last.map({ $0 === currentTab || oldestPreview.lastActive <= $0.lastActive }) ?? true {
                    small.removeLast()
                } else {
                    main.removeLast()
                }
            }
            let tabs = preview.map { [$0.tab] + small + main } ?? Array(main + small)
            let origin = preview?.tab.id ?? currentTab?.id
            guard !tabs.isEmpty, tabs.count > 1 || tabs.first?.id != origin else { return }
            let index = tabs.firstIndex { $0.id == origin } ?? (delta > 0 ? -1 : 0)
            cycle = .init(tabs: tabs, previewIDs: Set(previews.map(\.id)), originPreviewID: preview?.tab.id, index: index)
        }
        cycle.index = (cycle.index + delta + cycle.tabs.count) % cycle.tabs.count
        recentTabCycle = cycle
        let holdModifiers: [NSEvent.ModifierFlags] = [.control, .command, .option, .shift]
        guard let hold = holdModifiers.first(where: { modifiers.contains($0) }) else {
            finishRecentTabCycle()
            return
        }
        if recentTabCycleMonitor == nil {
            recentTabCycleMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
                if event.type == .flagsChanged, !event.modifierFlags.contains(hold) {
                    self?.finishRecentTabCycle()
                } else if event.type == .keyDown, event.charactersIgnoringModifiers?.lowercased() == "w",
                          event.modifierFlags.intersection([.control, .shift, .option, .command]) == .control,
                          self?.recentTabCycle != nil {
                    if !event.isARepeat { self?.closeHighlightedRecentTab() }
                    return nil
                } else if event.type == .keyDown, event.keyCode == 53 {
                    self?.cancelRecentTabCycle()
                    return nil
                }
                return event
            }
        }
    }

    private func closeHighlightedRecentTab() {
        guard var cycle = recentTabCycle else { return }
        let target = cycle.tabs[cycle.index]
        if let preview = library.linkWindows[target.id] {
            preview.close()
        } else if switcherTabs(prioritizePrevious: false).contains(where: { $0 === target }) {
            guard close(target) else { return }
        }
        guard recentTabCycle != nil else { return }
        cycle.tabs.remove(at: cycle.index)
        guard cycle.tabs.count > 1 else {
            cancelRecentTabCycle()
            return
        }
        cycle.index = min(cycle.index, cycle.tabs.count - 1)
        recentTabCycle = cycle
    }

    func cancelRecentTabCycle() {
        if let recentTabCycleMonitor { NSEvent.removeMonitor(recentTabCycleMonitor) }
        recentTabCycleMonitor = nil
        recentTabCycle = nil
    }

    private func finishRecentTabCycle() {
        guard let cycle = recentTabCycle else { return }
        let tab = cycle.tabs[cycle.index]
        cancelRecentTabCycle()
        if let preview = library.linkWindows[tab.id] {
            preview.window?.makeKeyAndOrderFront(nil)
        } else if switcherTabs(prioritizePrevious: false).contains(where: { $0 === tab }) {
            if cycle.originPreviewID != nil { nsWindow?.makeKeyAndOrderFront(nil) }
            if currentTab !== tab { select(tab) }
        }
    }

    var lastUsedTab: BrowserTab? {
        let space = currentSpace
        guard let id = lastUsedTabIDs[space.id], tabSelection[space.id] != id else { return nil }
        guard let previous = space.allTabs.first(where: { $0.id == id && lists($0) }) else { return nil }
        if let owner = library.window(showing: previous), owner !== self { return nil }
        return previous
    }

    func selectLastUsedTab() {
        if let lastUsedTab { select(lastUsedTab) }
    }

    private func switcherTabs(prioritizePrevious: Bool) -> [BrowserTab] {
        let active = currentTab?.id
        let previous = prioritizePrevious ? lastUsedTab?.id : nil
        let skipPins = UserDefaults.standard.bool(forKey: Preferences.switcherSkipPinsKey)
        let behindFirst = UserDefaults.standard.bool(forKey: Preferences.switcherBackgroundFirstKey)
        let backgroundOrder = behindFirst ? backgroundLinksBySpace[currentSpace.id] ?? [] : []
        let background = Dictionary(uniqueKeysWithValues: backgroundOrder.enumerated().map { ($0.element, $0.offset) })
        let elsewhere = Set(library.windows.filter { $0 !== self }.flatMap(\.visibleTabIDs))
        let ranked = orderedTabs.filter {
            $0.id == active || (!elsewhere.contains($0.id) && !(skipPins && ($0.isPinned || $0.favoriteID != nil)))
        }.sorted { left, right in
            if (left.id == active) != (right.id == active) { return left.id == active }
            if behindFirst {
                let l = background[left.id] ?? Int.max
                let r = background[right.id] ?? Int.max
                if l != r { return l < r }
            }
            if (left.id == previous) != (right.id == previous) { return left.id == previous }
            return left.lastActive > right.lastActive
        }
        let groups = splits(in: currentSpace).filter { canShowSplit($0, in: currentSpace) }
        let rows = sidebarRows(ranked, groups: groups.compactMap { splitMembers(of: $0, in: currentSpace) })
        return rows.map { row in
            guard let group = groups.first(where: { $0.contains(row.id) }),
                  let focused = ranked.first(where: { $0.id == group.focused }) else { return row }
            return focused
        }
    }

    var recentTabs: [BrowserTab] { Array(switcherTabs(prioritizePrevious: true).prefix(8)) }

    func showRecentTabs() {
        guard recentTabs.contains(where: { $0.id != currentTab?.id }) else { return }
        commandBar = nil
        isRecentTabsPresented = true
    }

    func chooseRecentTab(_ id: UUID) {
        guard let tab = recentTabs.first(where: { $0.id == id }) else { return }
        isRecentTabsPresented = false
        select(tab)
    }

    func adjacentSpace(_ delta: Int) -> Space? {
        let spaces = shownSpaces
        guard spaces.count > 1, let i = spaces.firstIndex(where: { $0.id == selectedSpaceID }),
              spaces.indices.contains(i + delta) else { return nil }
        return spaces[i + delta]
    }

    func selectAdjacentSpace(_ delta: Int) {
        if let space = adjacentSpace(delta) { selectSpace(space) }
    }

    func selectSpace(number n: Int) {
        let spaces = shownSpaces
        if spaces.indices.contains(n - 1) { selectSpace(spaces[n - 1]) }
    }

    /// Cycles through website profiles that are assigned to regular Spaces.
    func selectAdjacentWebsiteProfile(_ delta: Int) {
        var profileIDs: [UUID?] = []
        if regularSpaces.contains(where: { $0.websiteProfileID == nil }) { profileIDs.append(nil) }
        profileIDs.append(contentsOf: library.settings.websiteProfiles
            .map(\.id)
            .filter { id in regularSpaces.contains(where: { $0.websiteProfileID == id }) })
        guard profileIDs.count > 1,
              let index = profileIDs.firstIndex(where: { $0 == currentSpace.websiteProfileID }) else { return }
        let next = profileIDs[(index + delta + profileIDs.count) % profileIDs.count]
        guard let space = regularSpaces.first(where: { $0.websiteProfileID == next }) else { return }
        selectSpace(space)
    }

    /// The spaces the switcher shows: the Agent space only while it's in use (or you're in it).
    var shownSpaces: [Space] {
        spaces.filter { $0.id == selectedSpaceID || (!$0.isPrivate && library.agents.showsInSidebar($0)) }
    }

    // MARK: Opening tabs

    @discardableResult
    func newTab(url: URL?, in space: Space? = nil, isPrivate: Bool = false,
                source: Frecency.VisitSource = .typed, select shouldSelect: Bool = true,
                promoting glance: GlanceSession? = nil) -> BrowserTab {
        privateStartupTab = nil
        // Space Routing: a site with a rule opens in its Space, unless a Space was asked for or the tab is private.
        var target = privateWindowSpace ?? space ?? currentSpace
        var routed: SpaceRouter.Match?
        if space == nil, !isPrivate, !currentSpace.isPrivate, let match = SpaceRouter.shared.match(for: url, in: regularSpaces),
           match.space.id != currentSpace.id {
            target = match.space
            routed = match
        }
        let from = currentSpace
        if isPrivate || target.isPrivate { target = library.openPrivateSpace() }
        let index = UserDefaults.standard.string(forKey: Preferences.newTabPositionKey) == "bottom" ? target.today.count : 0
        let tab = library.insertTab(url: url, in: target, isPrivate: isPrivate, source: source, at: index, for: self, promoting: glance)
        if shouldSelect { select(tab) }
        if let routed { announceRoute(routed, tab: tab, from: from, quiet: shouldSelect) }
        return tab
    }

    /// Opens the pinned pages in a folder and its nested folders behind the current tab, in sidebar order.
    func openAllPinnedTabs(in folder: PinFolder, space: Space) {
        let urls = space.pinnedAddresses(inFolder: folder.id)
        guard !urls.isEmpty else { return }
        if UserDefaults.standard.bool(forKey: Preferences.lazyBackgroundLinksKey) {
            let tabs = urls.map { url in
                let tab = BrowserTab(url: url)
                tab.windowKey = windowKey
                return tab
            }
            space.today.insert(contentsOf: tabs, at: 0)
            library.scheduleSave()
            library.tabMirroringDidChange(in: space, from: self)
        } else {
            for url in urls.reversed() {
                _ = library.insertTab(url: url, in: space, source: .bookmark, for: self)
            }
        }
        showToast(urls.count == 1 ? "Opened 1 tab in background" : "Opened \(urls.count) tabs in background")
    }

    /// Says where a routed tab went. The first time a site moves, with a way to keep it where you were.
    private func announceRoute(_ match: SpaceRouter.Match, tab: BrowserTab, from: Space, quiet: Bool) {
        let first = SpaceRouter.shared.shouldAnnounce(match.pattern)
        guard first || !quiet else { return }
        guard first else { showToast("Opened in \(match.space.name)"); return }
        showToast("Opened \(match.pattern) in \(match.space.name)", actions: [
            ToastAction(title: "Keep in \(from.name)") { [weak self] in
                guard let self else { return }
                SpaceRouter.shared.stop(match)
                self.move(tab, to: from)
                self.select(tab)
            },
        ])
    }

    func matchingTab(for favorite: Favorite, in tabs: [BrowserTab]) -> BrowserTab? {
        guard favorite.split == nil else { return nil }
        if let owned = tabs.first(where: { $0.favoriteID == favorite.id }) { return owned }
        let key = URLNormalizer.key(for: favorite.url)
        return tabs.first { $0.favoriteID == nil && $0.url.map(URLNormalizer.key(for:)) == key }
    }

    /// Favourites are shared by the profile and open in the current Space; routing never moves them.
    /// The tile holds its own tab, kept out of Today. One click returns to it, selects an existing
    /// tab for the site, or opens a new one in this Space.
    func open(_ favorite: Favorite) {
        if let saved = favorite.split { openFavoriteSplit(favorite, saved: saved); return }
        // A saved split owns its panes even when a standalone Favorite has the same URL.
        let savedPanes = Set(splits(in: currentSpace).filter { $0.favoriteID != nil }.flatMap(\.tabs))
        let candidates = currentSpace.allTabs.filter { lists($0) && !savedPanes.contains($0.id) }
        if let existing = matchingTab(for: favorite, in: candidates) {
            if !existing.isPinned && existing.favoriteID == nil {
                existing.favoriteID = favorite.id
                scheduleSave()
            }
            select(existing)
        } else {
            let tab = newTab(url: favorite.url, in: currentSpace, source: .bookmark)
            tab.favoriteID = favorite.id
            scheduleSave()
        }
    }

    /// Registration may have already created a mirror for the destination. Leave that
    /// copy in the original window so the live page can move without duplicating a row.
    private func takeWindowOwnership(of tab: BrowserTab, in space: Space) {
        guard !tab.isPinned, tab.favoriteID == nil else { return }
        if let mirrorID = tab.mirroredTabID, let oldKey = tab.windowKey, oldKey != windowKey,
           let original = space.today.firstIndex(where: { $0 === tab }),
           let copy = space.today.firstIndex(where: { $0.windowKey == windowKey && $0.mirroredTabID == mirrorID }) {
            space.today[copy].windowKey = oldKey
            space.today.swapAt(original, copy)
        }
        tab.windowKey = windowKey
    }

    func openSplitInNewWindow(_ tab: BrowserTab, split: TabSplit) {
        guard let space = space(containing: tab), canShowSplit(split, in: space) else { return }
        library.openWindow(.split(tab, source: windowKey, panes: Set(split.tabs)))
    }

    /// Window creation is asynchronous. Recheck that the complete rows are still available
    /// before transferring any live pages, including panes of inactive splits.
    private func receiveDetachedTabs(_ ids: Set<UUID>, focusing tab: BrowserTab, from source: Browser, at point: CGPoint) {
        let space = source.currentSpace
        let rows = source.horizontalTabRows
        let moving = rows.filter { ids.contains($0.id) }
        let tabs = moving.flatMap { $0.members ?? [$0.tab] }
        guard source.isPrivateWindow == isPrivateWindow, space.isPrivate == isPrivateWindow,
              tabs.contains(where: { $0 === tab }), Set(tabs.map(\.id)) == ids,
              !library.windows.contains(where: { $0 !== source && !ids.isDisjoint(with: $0.visibleTabIDs) }) else { return }
        let groups = source.splits(in: space).filter { !ids.isDisjoint(with: $0.tabs) }
        guard groups.allSatisfy({ ids.isSuperset(of: $0.tabs) }) else { return }

        if let selected = source.currentTab, ids.contains(selected.id),
           let index = rows.firstIndex(where: { $0.contains(selected.id) }) {
            let neighbors = rows.dropFirst(index + 1) + rows.prefix(index).reversed()
            let next = neighbors.first { !ids.contains($0.id) && library.window(showing: $0.tab) == nil }
            source.dismissFind()
            source.reader = nil
            source.setSelection(next?.tab, in: space)
        }
        source.clearSidebarPinSelection()
        source.setSplits(source.splits(in: space).filter { ids.isDisjoint(with: $0.tabs) }, in: space)
        for member in tabs { takeWindowOwnership(of: member, in: space) }
        for group in groups { storeMovedSplit(group, from: space, to: space) }
        detachedTabPosition = point
        select(tab)
    }

    func moveDestinations(for tab: BrowserTab) -> [Browser] {
        guard !library.tabMirroringEnabled, !isPrivateWindow, !tab.isPrivate, !tab.isPinned,
              tab.favoriteID == nil, let space = space(containing: tab), !space.isPrivate,
              lists(tab), split(containing: tab.id, in: space) == nil else { return [] }
        return library.windows.filter { $0 !== self && !$0.isPrivateWindow }
    }

    func move(_ tab: BrowserTab, toWindow destination: Browser) {
        guard moveDestinations(for: tab).contains(where: { $0 === destination }),
              let space = space(containing: tab) else { return }
        moveOff(tab, in: space)
        destination.takeWindowOwnership(of: tab, in: space)
        destination.select(tab)
        destination.nsWindow?.makeKeyAndOrderFront(nil)
        scheduleSave()
    }

    /// Moves a tab out into a window of its own.
    func openInNewWindow(_ tab: BrowserTab) {
        library.openWindow(.tab(tab))
    }

    // MARK: Closing

    /// Closing a collapsed sidebar split row closes or unloads every pane it represents.
    func closeSidebarRow(_ tab: BrowserTab) {
        guard let space = space(containing: tab) else { return }
        // sidebarMembers already validates pin status and folder membership.
        // Only Today needs the additional window-specific listing check.
        guard let split = split(containing: tab.id, in: space),
              let members = sidebarMembers(of: split, in: space) else { close(tab); return }
        if !tab.isPinned {
            let listed = listedToday(in: space)
            guard members.allSatisfy({ member in listed.contains { $0.id == member.id } }) else { close(tab); return }
        }
        closeSplitRow(split)
    }

    func closeSplitRow(_ displayed: TabSplit) {
        let space = currentSpace
        guard var split = split(containing: displayed.first, in: space),
              Set(split.tabs) == Set(displayed.tabs), canShowSplit(split, in: space),
              let members = splitMembers(of: split, in: space) else { return }
        // A call prompt may be cancelled on any pane. Keep the whole row untouched
        // until every pane is approved, then recheck it after the modal event loop.
        guard library.approveClose(members), currentSpace === space,
              self.split(containing: displayed.first, in: space) == split,
              canShowSplit(split, in: space),
              members.allSatisfy({ member in space.allTabs.contains { $0 === member } }) else { return }
        let batchID = UUID()
        split.isOpen = true // Reopening an explicitly closed row focuses it.
        for member in members { closeAfterApproval(member, batchID: batchID, sidebarSplit: split) }
    }

    @discardableResult
    func close(_ tab: BrowserTab, batchID: UUID? = nil, sidebarSplit: TabSplit? = nil) -> Bool {
        guard library.approveClose([tab]) else { return false }
        closeAfterApproval(tab, batchID: batchID, sidebarSplit: sidebarSplit)
        return true
    }

    private func closeAfterApproval(_ tab: BrowserTab, batchID: UUID?, sidebarSplit: TabSplit?) {
        let closingRegularTab = !tab.isPrivate && !tab.isPinned && currentSpace.today.contains { $0 === tab } && lists(tab)
        let privatePosition = tab.isPrivate && !tab.isPinned && lists(tab)
            ? currentSpace.today.firstIndex(where: { $0 === tab }) : nil
        library.closeAfterApproval(tab, batchID: batchID, sidebarSplit: sidebarSplit, archiveOnClose: true)
        // When the last private tab closes, the ephemeral browsing session is destroyed.
        // Do not retain its tab or session state past that privacy boundary.
        if let privatePosition, library.privateSpace?.allTabs.isEmpty == false,
           tab.url != nil || sidebarSplit != nil {
            closedPrivateTabs.append(ClosedPrivateTab(tab: tab, index: privatePosition, batchID: batchID,
                                                      split: sidebarSplit, closedAt: .now))
            if closedPrivateTabs.count > 100 { closedPrivateTabs.removeFirst(closedPrivateTabs.count - 100) }
        }
        if isStandaloneWindow, library.recentlyClosed.last?.id == tab.id {
            closedStandaloneTabs.append((tab.id, .now))
            if closedStandaloneTabs.count > 100 { closedStandaloneTabs.removeFirst(closedStandaloneTabs.count - 100) }
        }
        immediateClosedTabUndoID = recentlyClosed.last?.id == tab.id ? tab.id : nil
        if closingRegularTab, !Preferences.keepWindowScope.includes(isPrivate: false), currentTab == nil,
           !(Preferences.newTabAfterLast && !isStandaloneWindow && !currentSpace.pinned.isEmpty),
           !spaces.contains(where: { $0.today.contains(where: lists) || (!isStandaloneWindow && $0.pinned.contains { library.existingController(for: $0) != nil }) }) {
            nsWindow?.performClose(nil)
        }
    }

    func otherTodayTabs(than keep: BrowserTab) -> [BrowserTab] {
        guard space(containing: keep) === currentSpace, lists(keep) else { return [] }
        let kept = Set(split(containing: keep.id, in: currentSpace)?.tabs ?? [keep.id])
        return listedToday(in: currentSpace).filter { !kept.contains($0.id) }
    }

    func closeOtherTabs(than keep: BrowserTab) {
        // The entire split is one tab row, even when only one pane has focus.
        let targets = otherTodayTabs(than: keep)
        guard !targets.isEmpty else { return }
        select(keep)
        closeTodayBatch(targets)
    }

    enum SidebarArchiveScope { case selected, others, above, below }

    /// A menu opened on a selection uses its full extent, including discontiguous rows.
    func sidebarArchiveTargets(_ selection: [BrowserTab], scope: SidebarArchiveScope) -> [BrowserTab] {
        let space = currentSpace
        guard !selection.isEmpty, !space.isPrivate else { return [] }
        let selectedIDs = Set(selection.map(\.id))
        let tabs = listedToday(in: space)
        guard selectedIDs.isSubset(of: Set(tabs.map(\.id))) else { return [] }
        switch scope {
        case .selected:
            return selection.allSatisfy { $0.url != nil } ? selection : []
        case .others:
            return tabs.filter { !selectedIDs.contains($0.id) && $0.url != nil }
        case .above, .below:
            break
        }
        let rows = visibleSidebarTodayTabs(in: space)
        var splitRowIDs: [UUID: UUID] = [:]
        for members in sidebarSplitGroups(in: tabs, space: space) {
            let ids = Set(members.map(\.id))
            if let row = rows.first(where: { ids.contains($0.id) }) {
                for id in ids { splitRowIDs[id] = row.id }
            }
        }
        func rowID(for candidate: BrowserTab) -> UUID? {
            if let rowID = splitRowIDs[candidate.id] { return rowID }
            if let group = candidate.todayGroup?.id, foldedTodayGroupIDs.contains(group) {
                return rows.first { $0.todayGroup?.id == group }?.id
            }
            return candidate.id
        }
        let anchors = Set(selection.compactMap(rowID))
        let indices = rows.indices.filter { anchors.contains(rows[$0].id) }
        guard let first = indices.first, let last = indices.last else { return [] }
        let outside = scope == .above ? rows[..<first] : rows[(last + 1)...]
        let outsideIDs = Set(outside.map(\.id))
        return tabs.filter { $0.url != nil && rowID(for: $0).map(outsideIDs.contains) == true }
    }

    func archiveSidebarTabs(_ selection: [BrowserTab], scope: SidebarArchiveScope) {
        let targets = sidebarArchiveTargets(selection, scope: scope)
        guard !targets.isEmpty else { return }
        if scope == .others, let first = selection.first,
           !selection.contains(where: { $0 === currentTab }) { select(first) }
        for candidate in targets { library.archiveTab(candidate) }
    }

    func clearableTodayTabs(in space: Space) -> [BrowserTab] {
        let shown = Set(library.windows.flatMap(\.visibleTabIDs))
        let candidates = listedToday(in: space).filter { !shown.contains($0.id) && !library.hasArchiveProtectedMedia($0) }
        let splits = library.windows.flatMap { $0.splits(in: space).map(\.tabs) }
        guard !splits.isEmpty else { return candidates }
        let ids = BrowserSettings.wholeSplitCandidates(Set(candidates.map(\.id)), splits: splits)
        return candidates.filter { ids.contains($0.id) }
    }

    /// Clears Today in the current Space while keeping visible tabs, active media and their split partners.
    func clearToday() {
        closeTodayBatch(clearableTodayTabs(in: currentSpace))
    }

    func closeTodayBatch(_ tabs: [BrowserTab]) {
        guard !tabs.isEmpty, tabs.allSatisfy({ !$0.isPinned && $0.favoriteID == nil && lists($0) && space(containing: $0) === currentSpace }) else { return }
        let batch = UUID()
        let ids = Set(tabs.map(\.id))
        var layouts: [UUID: TabSplit] = [:]
        for var group in splits(in: currentSpace) where group.tabs.allSatisfy(ids.contains) {
            group.isOpen = false
            for id in group.tabs { layouts[id] = group }
        }
        for tab in tabs {
            close(tab, batchID: batch, sidebarSplit: layouts[tab.id])
        }
    }

    func reopenClosedTab(id: UUID? = nil) {
        if id == nil, let peek = nextClosedPeek, reopen(peek) { return }
        if isPrivateWindow || currentSpace.isPrivate || currentTab?.isPrivate == true {
            guard let latest = closedPrivateTabs.last, currentSpace.isPrivate else { return }
            var entries: [ClosedPrivateTab] = []
            while let next = closedPrivateTabs.last {
                if !entries.isEmpty, latest.batchID == nil || latest.batchID != next.batchID { break }
                entries.append(closedPrivateTabs.removeLast())
            }
            for entry in entries {
                entry.tab.windowKey = windowKey
                currentSpace.today.insert(entry.tab, at: min(max(0, entry.index), currentSpace.today.count))
            }
            let restoredIDs = Set(entries.map { $0.tab.id })
            if let entry = entries.first(where: { entry in
                guard let split = entry.split else { return false }
                return entry.tab.id == split.focused && split.tabs.allSatisfy(restoredIDs.contains)
                    && canShowSplit(split, in: currentSpace)
            }), let split = entry.split {
                storeSplit(split, in: currentSpace)
                if split.isOpen { select(entry.tab) }
            } else if latest.batchID == nil {
                latest.tab.lastActive = .now
                select(latest.tab)
            }
            return
        }
        let targetID = id ?? (isStandaloneWindow ? recentlyClosed.last?.id : nil)
        let closed = targetID.map { library.popRecentlyClosedStep(containing: $0) } ?? library.popRecentlyClosed()
        guard let closed else { return }
        if isStandaloneWindow {
            let ids = Set(closed.tabs.map { $0.tab.id })
            closedStandaloneTabs.removeAll { ids.contains($0.id) }
        }
        for entry in closed.tabs {
            let tab = entry.tab
            let target = (isStandaloneWindow ? currentSpace : regularSpaces.first { $0.id == entry.spaceID })
                ?? (currentSpace.isPrivate ? regularSpaces[0] : currentSpace)
            tab.windowKey = windowKey
            target.today.insert(tab, at: min(max(0, entry.index ?? 0), target.today.count))
        }
        let restoredIDs = Set(closed.tabs.map { $0.tab.id })
        var focus: BrowserTab?
        for entry in closed.tabs {
            guard let split = entry.split, entry.tab.id == split.focused,
                  split.tabs.allSatisfy(restoredIDs.contains),
                  let space = space(containing: entry.tab), canShowSplit(split, in: space) else { continue }
            storeSplit(split, in: space)
            if split.isOpen { focus = entry.tab }
        }
        if let focus { select(focus) }
        else if !closed.isBatch, let tab = closed.tabs.first?.tab {
            tab.lastActive = .now
            select(tab)
        } else {
            library.scheduleSave()
        }
    }

    // MARK: Spaces

    func presentSpaceCreation(name: String = "", moving tab: BrowserTab? = nil, movingTabs: [BrowserTab] = [],
                              movingFolder: (spaceID: UUID, folderID: UUID)? = nil) {
        guard !currentSpace.isPrivate else { return }
        commandBar = nil
        tabMovingToNewSpace = tab
        tabsMovingToNewSpace = movingTabs
        folderMovingToNewSpace = movingFolder
        let used = Set(library.spaces.map(\.colorIndex))
        let index = SpacePalette.colors.indices.first { !used.contains($0) } ?? library.spaces.count
        draftProfileName = ""
        let draft = Space(name: name, symbol: "circle.fill", colorIndex: index)
        draft.websiteProfileID = currentSpace.websiteProfileID
        draftSpace = draft
        if !isSidebarPeeking { updateSpaceCreationSidebar() }
    }

    /// Keep an open editor visible when changing layouts or sidebar settings.
    func updateSpaceCreationSidebar() {
        sidebarOpenedForSpaceCreation = draftSpace != nil && (!isSidebarDocked || Preferences.usesHorizontalTabBar)
        isSidebarPeeking = sidebarOpenedForSpaceCreation
    }

    func dismissSpaceCreation() {
        if sidebarOpenedForSpaceCreation {
            isSidebarPeeking = false
            sidebarOpenedForSpaceCreation = false
        }
        draftSpace = nil
        draftProfileName = ""
        tabMovingToNewSpace = nil
        tabsMovingToNewSpace = []
        folderMovingToNewSpace = nil
    }

    // MARK: Archive

    func restoreFromArchive(_ tab: BrowserTab) {
        guard !isPrivateWindow, archive.contains(where: { $0 === tab }) else { return }
        let original = regularSpaces.first { $0.id == tab.archiveInfo?.spaceID && $0.websiteProfileID == tab.websiteSessionProfileID }
        let fallback = currentSpace.isPrivate ? regularSpaces.first : currentSpace
        guard let target = original ?? fallback else { return }
        let switchesSpace = target.id != selectedSpaceID
        library.takeFromArchive(tab, into: target, for: self)
        select(tab)
        if switchesSpace { showToast("Restored to " + target.name) }
    }

    // MARK: Sidebar

    /// In Top and Bottom, the tab strip can be docked while the Space editor floats.
    private var hasFloatingSpaceEditor: Bool { draftSpace != nil && isSidebarPeeking }
    var sidebarToggleWillHide: Bool { isSidebarDocked || hasFloatingSpaceEditor }

    /// Hiding the editor must also release the theme preview that covers the page.
    func closeSidebarOverlay() {
        if draftSpace != nil { dismissSpaceCreation() }
        isSidebarPeeking = false
    }

    func revealCurrentTab() {
        guard let tab = currentTab else { return }
        let space = currentSpace
        let horizontal = library.workbench.showsPinPanel
        if tab.isPinned {
            if horizontal { showPanel("bookmarks") }
            else { space.pinsCollapsed = false }
            var folderID = tab.pinFolderID
            var visited = Set<UUID>()
            while let id = folderID, visited.insert(id).inserted,
                  let folder = space.pinFolders.first(where: { $0.id == id }) {
                if folder.isCollapsed { space.togglePinFolder(id) }
                folderID = folder.parentID
            }
            scheduleSave()
        }
        if let group = tab.todayGroup { foldedTodayGroupIDs.remove(group.id) }
        if !isSidebarDocked, !horizontal {
            sidebarRevealHoldUntil = Date().addingTimeInterval(2)
            isSidebarPeeking = true
        }
        revealSelectionGeneration = shortcutSelectionGeneration
        revealCurrentTabRequest &+= 1
    }

    /// Call it without `withAnimation`: the split view animates the column itself, and the window's
    /// `.animation(value:)` covers the rest. `withAnimation` first flushes any pending SwiftUI update,
    /// and a change made during that flush was sometimes dropped, so ⌘S (or the button) did nothing.
    func toggleSidebar() {
        if hasFloatingSpaceEditor {
            closeSidebarOverlay()
            return
        }
        setSidebarDocked(!isSidebarDocked)
    }

    func setSidebarDocked(_ docked: Bool) {
        guard isSidebarDocked != docked else { return }
        // The page holds its width while the sidebar moves, then resizes once (see PageHost).
        sidebarMoveTask?.cancel()
        isSidebarMoving = true
        sidebarMoveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(Motion.dockDuration * 1000) + 40))
            guard !Task.isCancelled else { return }
            self?.isSidebarMoving = false
        }
        isSidebarDocked = docked
        if isSidebarDocked { updateSpaceCreationSidebar() }
        else { closeSidebarOverlay() }
    }

    // MARK: Toast

    func showToast(_ text: String, symbol: String = "info.circle.fill", actions: [ToastAction] = []) {
        toastTask?.cancel()
        toastSymbol = symbol
        toast = text
        toastActions = actions
        toastTask = Task { [weak self] in
            // Long enough to reach a button when there is one.
            try? await Task.sleep(for: .seconds(actions.isEmpty ? 1.8 : 6))
            guard !Task.isCancelled else { return }
            self?.toast = nil
            self?.toastActions = []
        }
    }

    func dismissToast() {
        toastTask?.cancel()
        toast = nil
        toastActions = []
    }

    func runToastAction(_ action: ToastAction) {
        dismissToast()
        action.run()
    }

    // MARK: Blocking

    var blockingDisabledForCurrentSite: Bool { settings.blockingDisabled(for: currentTab?.url?.host()) }

    func toggleBlockingForCurrentSite() {
        guard let tab = currentTab else { return }
        toggleBlocking(for: tab)
    }

    func toggleBlocking(for tab: BrowserTab) {
        guard let host = tab.url?.host()?.lowercased() else { return }
        toggleBlocking(forHost: host, reload: [tab])
    }

    func toggleBlocking(forHost host: String, reload tabs: [BrowserTab]) {
        let site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if settings.blockingDisabled(for: host) {
            settings.blockingDisabledHosts = settings.blockingDisabledHosts.filter { host != $0 && !host.hasSuffix("." + $0) }
            showToast("Blockers on for \(site)")
        } else {
            settings.blockingDisabledHosts.insert(site)
            showToast("Blockers off for \(site)")
        }
        Task { @MainActor in
            await library.blockingApplied()
            for tab in tabs where tab.url?.host?.lowercased() == host {
                library.existingController(for: tab)?.page.reload()
            }
        }
    }

    func clearWebsiteData() async {
        await library.clearWebsiteData()
        showToast("Website data cleared")
    }
}

// MARK: - Small types

enum CommandBarMode: Equatable {
    /// Cmd-T: opens what you pick in a new tab.
    case newTab
    /// Cmd-L or a click on the address: replaces the current page.
    case editCurrent
    case chatGPTMessage
    /// Cmd-K: tools and commands first, the web only as a fallback.
    case commands
}

struct FindState: Equatable {
    var text = ""
    var found: Bool?
    /// "3 of 12", when the engine can count.
    var matches: FindMatches?
}

/// What a new window should show first.
enum WindowRequest {
    case info(ArkInfoPage)
    case tab(BrowserTab)
    case split(BrowserTab, source: UUID, panes: Set<UUID>)
    case detached(BrowserTab, source: UUID, tabs: Set<UUID>, at: CGPoint)
    case externalLink(URL, spaceID: UUID)
    case privateTab(URL?)
    case blank(UUID?)
    case receiveStandalone([BrowserTab], UUID, UUID)
    case createSpace
}

enum WindowScope: String, CaseIterable {
    case neither, regular, privateOnly, both

    var title: String {
        switch self {
        case .neither: "Neither"
        case .regular: "Regular only"
        case .privateOnly: "Private only"
        case .both: "Both"
        }
    }

    func includes(isPrivate: Bool) -> Bool {
        self == .both || self == (isPrivate ? .privateOnly : .regular)
    }

    static func stored(for key: String, legacyKey: String) -> Self {
        UserDefaults.standard.string(forKey: key).flatMap(Self.init(rawValue:))
            ?? (UserDefaults.standard.bool(forKey: legacyKey) ? .both : .neither)
    }
}

/// Preferences that aren't part of the synced browser state.
enum Preferences {
    private static var d: UserDefaults { .standard }
    static let mirrorTabsKey = "ark.tabs.mirrorWindows"
    static let showPageLoadingLineKey = "ark.showPageLoadingLine"
    static let askExternalLinkSpaceKey = "ark.links.askSpace"
    static let externalLinksInPreviewKey = "externalLinksInPreview"
    static var externalLinksInPreview: Bool { d.bool(forKey: externalLinksInPreviewKey) }
    static let externalLinksFindExistingTabKey = "externalLinksFindExistingTab"
    static var externalLinksFindExistingTab: Bool { d.bool(forKey: externalLinksFindExistingTabKey) }
    static let automaticVideoPiPKey = "automaticVideoPiP"
    static var automaticVideoPiP: Bool { d.bool(forKey: automaticVideoPiPKey) }
    static let automaticVideoPiPOnSpaceSwitchKey = "automaticVideoPiPOnSpaceSwitch"
    static var automaticVideoPiPOnSpaceSwitch: Bool {
        d.object(forKey: automaticVideoPiPOnSpaceSwitchKey) as? Bool ?? true
    }
    static let videoKeyControlsKey = "videoKeyControls"
    static var videoKeyControls: Bool { d.bool(forKey: videoKeyControlsKey) }
    static let pinnedLinksOpenInNewTabKey = "pinnedLinksOpenInNewTab"
    static let pinnedLinkActionKey = "pinnedLinkAction"
    static var pinnedLinkAction: PinnedLinkAction {
        if let raw = d.string(forKey: pinnedLinkActionKey), let action = PinnedLinkAction(rawValue: raw) {
            return action
        }
        // Keep the prior off-by-default toggle's value when upgrading.
        guard d.object(forKey: pinnedLinksOpenInNewTabKey) != nil else { return .glance }
        return d.bool(forKey: pinnedLinksOpenInNewTabKey) ? .today : .stayInPin
    }
    static let closeTabGoesBackKey = "closeTabGoesBack"
    static let newTabAfterLastKey = "newTabAfterLast"
    static let keepWindowAfterLastKey = "ark.tabs.keepWindowAfterLast"
    static let previewDownloadsKey = "ark.downloads.previewOnHover"
    static let alternateSearchKey = "ark.search.alternate"
    static let alternateCustomKey = "ark.search.alternateCustom"
    static let alternateSearchTemplates = [
        ("Google", "https://www.google.com/search?q=%s"),
        ("DuckDuckGo", "https://duckduckgo.com/?q=%s"),
        ("Bing", "https://www.bing.com/search?q=%s"),
        ("Ecosia", "https://www.ecosia.org/search?q=%s"),
        ("Startpage", "https://www.startpage.com/sp/search?query=%s"),
        ("Kagi", "https://kagi.com/search?q=%s"),
        ("Brave Search", "https://search.brave.com/search?q=%s"),
        ("Qwant", "https://www.qwant.com/?q=%s")
    ]

    static let switcherSkipPinsKey = "ark.switcher.skipPins"
    static let switcherBackgroundFirstKey = "ark.switcher.backgroundFirst"
    static let lazyBackgroundLinksKey = "ark.tabs.lazyBackgroundLinks"
    static let dimSleepingTabsKey = "ark.tabs.dimSleeping"
    static let highContrastTabTextKey = "ark.tabs.highContrastText"
    static let showPinnedRowsKey = "ark.pins.showRows"
    static let pinPreviewsKey = "ark.pins.previewOnHover"
    static let numberFavoritesKey = "ark.tabs.numberFavorites"
    static let ninthTabKey = "ark.tabs.selectNinth"
    static let spacesOnCommandKey = "ark.spaces.commandNumbers"
    static let clickActiveTabRenamesKey = "ark.tabs.clickActiveRenames"
    static let clickActiveTabEditsAddressKey = "ark.tabs.clickActiveEditsAddress"
    static let newTabPositionKey = "ark.tabs.newPosition"
    static let foregroundLinksBesideKey = "ark.tabs.foregroundLinksBeside"
    static var foregroundLinksBeside: Bool {
        d.object(forKey: foregroundLinksBesideKey) as? Bool ?? true
    }
    static let controlTabRecentOrderKey = "controlTabRecentOrder"
    static var newTabAfterLast: Bool { d.object(forKey: newTabAfterLastKey) as? Bool ?? true }
    static let keepWindowScopeKey = "ark.tabs.keepWindowScope"
    static let previousTabScopeKey = "ark.tabs.previousTabScope"
    static var keepWindowScope: WindowScope { .stored(for: keepWindowScopeKey, legacyKey: keepWindowAfterLastKey) }
    static var previousTabScope: WindowScope { .stored(for: previousTabScopeKey, legacyKey: closeTabGoesBackKey) }
    static var controlTabRecentOrder: Bool { d.object(forKey: controlTabRecentOrderKey) as? Bool ?? true }
    static var closeTabGoesBack: Bool {
        get { d.bool(forKey: closeTabGoesBackKey) }
        set { d.set(newValue, forKey: closeTabGoesBackKey) }
    }
    static var linkPreviewModifier: LinkPreviewModifier {
        get { d.string(forKey: "linkPreviewModifier").flatMap(LinkPreviewModifier.init(rawValue:)) ?? .defaultValue }
        set { d.set(newValue.rawValue, forKey: "linkPreviewModifier") }
    }

    /// Set once the welcome tab has opened, so the intro plays on first launch only.
    static var hasSeenWelcome: Bool {
        get { d.bool(forKey: "hasSeenWelcome") }
        set { d.set(newValue, forKey: "hasSeenWelcome") }
    }

    /// Extension ids pinned to the address pill; nil until the user first pins or unpins one.
    static var pinnedExtensions: Set<String>? {
        get { (d.array(forKey: "pinnedExtensions") as? [String]).map(Set.init) }
        set { d.set(newValue.map { Array($0).sorted() }, forKey: "pinnedExtensions") }
    }

    /// The Settings tab to show next, so other places can open Settings on a given tab.
    static var settingsTab: String {
        get { d.string(forKey: "settingsTab") ?? "general" }
        set { d.set(newValue, forKey: "settingsTab") }
    }

    static var panelWidth: CGFloat {
        get { (d.object(forKey: "panelWidth") as? Double).map { CGFloat($0) } ?? 320 }
        set { d.set(Double(newValue), forKey: "panelWidth") }
    }

    static var sidebarDocked: Bool {
        get { d.object(forKey: "sidebarDocked") as? Bool ?? true }
        set { d.set(newValue, forKey: "sidebarDocked") }
    }

    static var sidebarWidth: CGFloat {
        get { (d.object(forKey: "sidebarWidth") as? Double).map { CGFloat($0) } ?? Sidebar.defaultWidth }
        set { d.set(Double(newValue), forKey: "sidebarWidth") }
    }

    /// On by default: asking sites not to sell or share your data costs nothing.
    static var globalPrivacyControl: Bool {
        get { GlobalPrivacyControl.enabled }
        set { d.set(newValue, forKey: GlobalPrivacyControl.preference) }
    }

    static var clearDataOnQuit: Bool {
        get { d.bool(forKey: "clearDataOnQuit") }
        set { d.set(newValue, forKey: "clearDataOnQuit") }
    }

    /// Safari web extensions installed on this Mac (1Password for Safari and the like). On in Debug builds.
    /// Experimental and off: most Safari extensions are companions to a Mac app, and that link
    /// doesn't work in Ark. Settings › Engine has the switch.
    static var useSafariExtensions: Bool {
        get {
            // Everyone starts again with it off, once, including people who had it on.
            if !d.bool(forKey: "safariExtensionsReset1") {
                d.set(true, forKey: "safariExtensionsReset1")
                d.set(false, forKey: "useSafariExtensions")
            }
            return d.bool(forKey: "useSafariExtensions")
        }
        set { d.set(newValue, forKey: "useSafariExtensions") }
    }

    /// Settings › Audio: how Ark processes the mic on calls.
    static var callAudio: CallAudioTuning {
        get {
            var t = (d.data(forKey: "callAudio")).flatMap { try? JSONDecoder().decode(CallAudioTuning.self, from: $0) } ?? CallAudioTuning()
            // The spike's old switch: `defaults write <bundle id> callAudioProcessing -bool NO`.
            if d.data(forKey: "callAudio") == nil, d.object(forKey: "callAudioProcessing") as? Bool == false { t.processing = .system }
            // tools/audio-bench picks the in-page processing per run (test builds only).
            if AudioBench.isEnabled, let v = ProcessInfo.processInfo.environment["ARK_AUDIO_BENCH_CALL_AUDIO"], let p = CallAudioTuning.Processing(rawValue: v) { t.processing = p }
            // The in-page script is retired from Settings: calls get the Ark Audio Engine (inside WebKit) or Apple's
            // processing. Only the test bench can still pick it.
            if !(AudioBench.isEnabled && ProcessInfo.processInfo.environment["ARK_AUDIO_BENCH_CALL_AUDIO"] != nil) { t.processing = .system }
            return t
        }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "callAudio") }
    }

    /// Inspect Element in the page's context menu. On in Debug builds.
    static var developerTools: Bool {
        get {
            #if DEBUG
            d.object(forKey: "developerTools") as? Bool ?? true
            #else
            d.bool(forKey: "developerTools")
            #endif
        }
        set { d.set(newValue, forKey: "developerTools") }
    }

    /// Reader text size, shared by every article.
    static var readerScale: Double {
        get { d.object(forKey: "readerScale") as? Double ?? 1 }
        set { d.set(newValue, forKey: "readerScale") }
    }
}

enum DownloadsPresentation: String, CaseIterable {
    case sidePanel, popover, tab

    static let preference = "ark.downloads.presentation"
    static let tabURL = URL(string: "ark://downloads")!
    static var preferred: Self {
        UserDefaults.standard.string(forKey: preference).flatMap(Self.init(rawValue:)) ?? .sidePanel
    }

    var title: String {
        switch self {
        case .sidePanel: "Side Panel"
        case .popover: "Popover"
        case .tab: "Tab"
        }
    }
}

enum PinnedLinkAction: String, CaseIterable, Identifiable, Sendable {
    case stayInPin
    case today
    case glance

    var id: String { rawValue }
    var title: String {
        switch self {
        case .stayInPin: "Stay in pinned tab"
        case .today: "Open in Today tab"
        case .glance: "Preview in Glance"
        }
    }
}

// MARK: - Right panel

extension Browser {
    /// The tool showing in the right-hand panel, by `Tool.id`, for this window.
    var panel: String? {
        get { windowPanel }
        set {
            guard !isPrivateWindow || newValue == nil || newValue == "downloads" else { return }
            guard newValue != "bookmarks" || library.workbench.showsPinPanel else { return }
            windowPanel = newValue
            if let newValue { Preferences.lastPanelTool = newValue }
        }
    }

    /// ⌥⌘S: shows the tool this window last had (Notes the first time), or hides the panel.
    func togglePanel() {
        withAnimation(Motion.dock) {
            panel = panel == nil ? (library.workbench.tool(Preferences.lastPanelTool)?.id ?? "notes") : nil
        }
    }

    var isShowingDownloads: Bool {
        panel == "downloads" || downloadsPopoverVisible || currentTab?.url == DownloadsPresentation.tabURL
    }

    func openDownloads(toggles: Bool = false) {
        switch DownloadsPresentation.preferred {
        case .sidePanel:
            downloadsPopoverVisible = false
            showPanel("downloads", toggles: toggles)
        case .popover:
            if panel == "downloads" { panel = nil }
            downloadsPopoverVisible = toggles ? !downloadsPopoverVisible : true
        case .tab:
            openDownloadsTab()
        }
    }

    func openDownloadsTab() {
        downloadsPopoverVisible = false
        if panel == "downloads" { panel = nil }
        openNativeTab(url: DownloadsPresentation.tabURL, title: "Downloads")
    }

    func openInfoTab(_ page: ArkInfoPage) {
        openNativeTab(url: page.url, title: page.title)
    }

    func openSiteSettings(for url: URL) {
        guard let address = SiteDetailsPage.address(for: url), let host = url.host else { return }
        openNativeTab(url: address, title: "Site settings for \(host)")
    }

    func openHistoryTab() {
        guard !isPrivateWindow, !currentSpace.isPrivate else { return }
        openNativeTab(url: BrowsingHistoryPage.url, title: "History")
    }

    private func openNativeTab(url: URL, title: String) {
        let space = currentSpace
        if let tab = space.allTabs.first(where: { lists($0) && $0.url == url }) {
            select(tab)
        } else {
            let tab = library.insertTab(url: url, in: space, for: self, deferLoad: true)
            tab.title = title
            select(tab)
        }
    }

    /// Opens a tool in the panel, or hides the panel if that tool is already showing.
    func showPanel(_ id: String, toggles: Bool = false) {
        if panel == nil || (toggles && panel == id) {
            withAnimation(Motion.dock) { panel = panel == nil ? id : nil }
        } else {
            panel = id
        }
    }

    /// An agent is waiting on you: bring up the Agents panel here, without taking the keyboard.
    func showAgentsPanel() {
        if panel != "agents" { showPanel("agents") }
    }
}

extension Preferences {
    static var usesHorizontalTabBar: Bool {
        let position = UserDefaults.standard.string(forKey: "ark.sidebar.position")
        return position == "top" || position == "bottom"
    }

    static var lastPanelTool: String {
        get { UserDefaults.standard.string(forKey: "lastPanelTool") ?? "notes" }
        set { UserDefaults.standard.set(newValue, forKey: "lastPanelTool") }
    }
}

/// A button on a toast.
struct ToastAction: Identifiable {
    let id = UUID()
    let title: String
    let run: @MainActor () -> Void
}

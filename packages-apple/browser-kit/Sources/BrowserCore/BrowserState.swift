#if os(iOS)
import VxCommands
import Foundation
import Observation
import WebKit
import Suggest

/// The single source of truth shared by the folded and unfolded layouts. Folding the phone swaps
/// the layout view only, so tabs and their web views survive untouched.
@MainActor @Observable
public final class BrowserState {
    public static let dimSleepingTabsPreference = "ark.tabs.dimSleeping"
    public var spaces: [Space]
    public var selectedSpaceID: UUID
    private var profileFavorites: [String: [Favorite]]
    private var profileNewTabTiles: [String: [NewTabTile]] = [:]
    public var favorites: [Favorite] {
        get { profileFavorites[FavoriteProfileKey.key(for: currentSpace.websiteProfileID)] ?? [] }
        set { profileFavorites[FavoriteProfileKey.key(for: currentSpace.websiteProfileID)] = newValue }
    }

    public func allSpacesBookmarksHTML() -> String {
        SpaceLinkArchive.bookmarksHTML(spaces: regularSpaces, websiteProfiles: settings.websiteProfiles,
                                      favoritesByProfile: profileFavorites)
    }

    public func allSpacesBackupData() throws -> Data {
        try BrowserSpacesBackup.encode(spaces: regularSpaces, websiteProfiles: settings.websiteProfiles,
                                       favoritesByProfile: profileFavorites)
    }

    public func restoreAllSpacesBackup(_ backup: BrowserSpacesBackup) throws {
        let restored = try backup.restoreWithFavoriteDetails(existingProfiles: settings.websiteProfiles,
                                                      spaceCount: regularSpaces.count)
        settings.websiteProfiles = restored.profiles
        for (favorite, profileID) in restored.favorites {
            let key = FavoriteProfileKey.key(for: profileID)
            if BrowserSpacesBackup.appendFavorite(favorite, to: &profileFavorites[key, default: []]), favorite.split == nil {
                Task { await profileHistory.store(for: profileID).setBookmarked(favorite.url, true) }
            }
        }
        spaces.insert(contentsOf: restored.spaces, at: regularSpaces.count)
        scheduleSave()
    }

    func addFavorite(url: URL, title: String, profileID: UUID?) {
        let key = FavoriteProfileKey.key(for: profileID)
        let items = profileFavorites[key] ?? []
        let normalized = URLNormalizer.key(for: url)
        guard !items.contains(where: { URLNormalizer.key(for: $0.url) == normalized }) else { return }
        profileFavorites[key, default: []].append(Favorite(url: url, title: title, order: (items.map(\.order).max() ?? -1) + 1))
        Task { await profileHistory.store(for: profileID).setBookmarked(url, true) }
        scheduleSave()
    }

    func removeWebsiteProfileReferences(_ profileID: UUID) {
        profileFavorites.removeValue(forKey: FavoriteProfileKey.key(for: profileID))
        profileNewTabTiles.removeValue(forKey: FavoriteProfileKey.key(for: profileID))
        archive.removeAll { $0.websiteSessionProfileID == profileID }
        recentlyClosed.removeAll { $0.websiteSessionProfileID == profileID }
    }

    public var archive: [BrowserTab] = []
    /// Saved sites, newest first.
    public var saved: [SavedSite] = []

    // Transient UI state
    public var isNewTabSheetPresented = false
    /// When the sheet is opened from the address pill to edit the current URL rather than for a new tab.
    public var newTabSheetEditsCurrentTab = false
    public var isTabSwitcherPresented = false
    public var foldedTodayGroupIDs: Set<UUID> = [] {
        didSet { if foldedTodayGroupIDs != oldValue { scheduleSave() } }
    }
    public var groupEdit: TodayGroupEdit?
    public var translationPresented = false
    public var isSettingsPresented = false
    /// Direction of the last swipe between tabs, for push transitions (nil = not a swipe).
    public var lastTabSwipeForward: Bool?
    public var isArchivePresented = false
    public var isDownloadsPresented = false
    public var isSavedPresented = false
    public var isRecentTabPreviewsPresented = false
    public var siteStyleHost: String?
    /// The dialog, permission or login request on screen now (one at a time).
    public internal(set) var activePrompt: WebPrompt?
    /// Short confirmation shown at the top of the screen ("Opened in background").
    public var toast: String?
    /// Set by the app from the posture. Drives desktop vs mobile sites.
    public var isUnfolded = false
    @ObservationIgnored var promptQueue: [(WebPrompt, CheckedContinuation<WebPromptResponse, Never>)] = []
    @ObservationIgnored var promptLog: [UUID: [Date]] = [:]
    @ObservationIgnored var toastTask: Task<Void, Never>?
    @ObservationIgnored var isCapturingPage = false
    var pageCaptureTarget: (id: UUID, url: URL, mode: PageSelectionMode)?
    /// Tabs closed this session, newest last, for Cmd-Shift-T. In memory only, never private tabs.
    @ObservationIgnored private var syncLayouts: [UUID: [BrowserSyncSplit]] = [:]
    @ObservationIgnored private var displayedSplits: [UUID: TabSplitPair] = [:]
    public private(set) var recentlyClosed: [BrowserTab] = []
    /// Small pictures of each tab's page for the tab grid, taken as you leave a tab.
    /// Saved to disk except for private tabs; a tab without one shows its icon.
    public var thumbnails: [UUID: UIImage] = [:]
    /// Filter list download/compile state, for Settings.
    public internal(set) var filterStatus = FilterStatus()
    @ObservationIgnored var blockingTask: Task<Void, Never>?
    @ObservationIgnored var lastCookieToastURL: String?
    /// The article shown in Reader, when it's open.
    public var readerArticle: ReaderArticle?
    /// Live downloads and finished files, newest first.
    public let downloads = DownloadManager()

    public var settings = BrowserSettings() {
        didSet {
            guard settings != oldValue else { return }
            if settings.blockContent != oldValue.blockContent || settings.filterGroups != oldValue.filterGroups
                || settings.declineCookieBanners != oldValue.declineCookieBanners
                || settings.blockingDisabledHosts != oldValue.blockingDisabledHosts {
                applyContentBlocking()
            }
            if !isApplyingSync { scheduleSave() }
        }
    }
    public var searchEngine: SearchEngine { settings.searchEngine }

    /// When and which way the space last changed, so tab lists can cascade in from that side.
    public struct SpaceSwitch: Equatable, Sendable {
        public let at: Date
        public let forward: Bool
    }
    public private(set) var lastSpaceSwitch: SpaceSwitch?
    /// The tab gallery is over the page, so the page's colour shouldn't surround it.
    public var tabGridCoversPage = false
    /// The tab a gallery zoom is growing into, before it becomes the current tab. Its colour
    /// surrounds the page during the zoom, so the colour beside the page doesn't change on landing.
    public var tabGridLandingTab: BrowserTab?
    /// The gallery's zoom picture is over the page, so the address bar waits to come in with the page.
    public var tabGridHidesAddressBar = false

    public let history: HistoryStore
    let profileHistory: ProfileHistoryStores
    public let syncCoordinator: BrowserSyncCoordinator
    @ObservationIgnored private let suggestionSeeds = SeedProvider.bundled()
    @ObservationIgnored let pool = WebViewPool()
    @ObservationIgnored let siteStyles: SiteStyles
    public var suggest: SuggestEngine { makeSuggestEngine(for: currentSpace) }
    @ObservationIgnored private let snapshotURL: URL?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored let thumbnailStore: ThumbnailStore?
    @ObservationIgnored private var thumbnailFileTasks: [UUID: (generation: UUID, task: Task<Void, Never>)] = [:]
    @ObservationIgnored private var discardedThumbnailIDs: Set<UUID>? = []
    @ObservationIgnored private var isApplyingSync = false
    /// The space you were in before going into Private, to go back to when it closes.
    @ObservationIgnored var spaceBeforePrivate: UUID?

    public init(history: HistoryStore = HistoryStore(fileURL: HistoryStore.defaultFileURL()),
                snapshotURL: URL? = BrowserState.defaultSnapshotURL(),
                thumbnailStore: ThumbnailStore? = ThumbnailStore()) {
        self.history = history
        profileHistory = ProfileHistoryStores(defaultStore: history)
        self.snapshotURL = snapshotURL
        syncCoordinator = BrowserSyncCoordinator(
            configurationURL: snapshotURL?.deletingLastPathComponent().appending(path: "sync-folder.json")
        )
        siteStyles = SiteStyles(fileURL: snapshotURL?.deletingLastPathComponent().appending(path: "site-styles.json"))
        self.thumbnailStore = thumbnailStore
        var startedFresh = false
        if let snapshotURL, let data = try? Data(contentsOf: snapshotURL),
           let snap = try? JSONDecoder().decode(BrowserSnapshot.self, from: data), !snap.spaces.isEmpty {
            spaces = snap.spaces.map(Space.init)
            syncLayouts = snap.syncLayouts ?? [:]
            for space in snap.spaces { displayedSplits[space.id] = space.splitPair }
            startedFresh = UserDefaults.standard.bool(forKey: Space.freshLaunchPreference)
            selectedSpaceID = snap.selectedSpaceID ?? snap.spaces[0].id
            profileFavorites = snap.profileFavorites ?? [FavoriteProfileKey.default: snap.favorites]
            profileNewTabTiles = snap.profileNewTabTiles ?? [:]
            archive = snap.archive.map(BrowserTab.init)
            saved = snap.saved ?? []
            let savedGroups = Set(spaces.filter { !$0.isPrivate }.flatMap(\.today).compactMap { $0.todayGroup?.id })
            foldedTodayGroupIDs = (snap.foldedTodayGroupIDs ?? []).intersection(savedGroups)
            if let s = snap.settings { settings = s }
        } else {
            let personal = Space(name: "Personal", symbol: "house.fill", colorIndex: 0)
            spaces = [personal, Space(name: "Work", symbol: "briefcase.fill", colorIndex: 1)]
            selectedSpaceID = personal.id
            profileFavorites = [FavoriteProfileKey.default: []]
        }
        if startedFresh {
            spaces.forEach { $0.prepareForFreshLaunch() }
            saveNow(sync: false)
        }
        applyContentBlocking()
        loadSavedThumbnails()
    }

    private func loadSavedThumbnails() {
        guard let thumbnailStore else { discardedThumbnailIDs = nil; return }
        let ids = Set((spaces.flatMap(\.allTabs) + archive).map(\.id) + saved.map(\.id))
        Task {
            let saved = await Task.detached(priority: .utility) { thumbnailStore.loadAll(keeping: ids) }.value
            for (id, data) in saved where thumbnails[id] == nil && discardedThumbnailIDs?.contains(id) != true {
                thumbnails[id] = UIImage(data: data)
            }
            discardedThumbnailIDs = nil
        }
    }


    public static func defaultSnapshotURL() -> URL {
        AppFolders.support.appending(path: "Browser/state.json")
    }

    // MARK: Selection

    public var currentSpace: Space {
        spaces.first { $0.id == selectedSpaceID } ?? spaces[0]
    }

    public var currentTab: BrowserTab? { currentSpace.selectedTab }

    // MARK: Private space

    /// Every space but Private. Settings, "New Tab in…" and saving only deal with these.
    public var regularSpaces: [Space] { spaces.filter { !$0.isPrivate } }

    /// Private browsing is a space of its own, at the end of the list. It appears with the first
    /// private tab and goes away, with everything its tabs stored, when the last one closes.
    public var privateSpace: Space? { spaces.first { $0.isPrivate } }

    /// Where a tab that isn't private goes when Private is the current space.
    var regularTargetSpace: Space {
        currentSpace.isPrivate ? (regularSpaces.first { $0.id == spaceBeforePrivate } ?? regularSpaces[0]) : currentSpace
    }

    private func openPrivateSpace() -> Space {
        if let privateSpace { return privateSpace }
        let space = Space(name: "Private", symbol: "eye.slash", colorIndex: 0,
                          isSidebarOpen: currentSpace.isSidebarOpen, isPrivate: true)
        spaces.append(space)
        return space
    }

    /// Closes every private tab, which removes the Private space and clears its cookies.
    public func closePrivateSpace() {
        guard let space = privateSpace else { return }
        for tab in space.allTabs {
            cancelPrompts(for: tab.id)
            thumbnails[tab.id] = nil
        }
        let wasCurrent = selectedSpaceID == space.id
        if wasCurrent, let back = regularSpaces.first(where: { $0.id == spaceBeforePrivate }) ?? regularSpaces.first {
            lastSpaceSwitch = SpaceSwitch(at: .now, forward: false)
            selectedSpaceID = back.id
        }
        spaces.removeAll { $0.id == space.id }
        pool.resetPrivateStore()
        spaceBeforePrivate = nil
        scheduleSave()
    }

    public func refreshPageZoom() {
        for session in pool.sessions.values { session.refreshZoom(for: session.webView.url ?? session.tab.url) }
    }

    public func session(for tab: BrowserTab) -> TabSession {
        pool.session(for: tab, browser: self)
    }

    public func select(_ tab: BrowserTab) {
        // Picture the page we're leaving while it's still on screen.
        if let leaving = currentTab, leaving.id != tab.id {
            leaving.restartArchiveTimer()
            captureThumbnail(of: leaving)
        }
        if let space = spaces.first(where: { $0.allTabs.contains { $0.id == tab.id } }) {
            if currentSpace.websiteProfileID != space.websiteProfileID || currentSpace.isPrivate != space.isPrivate {
                isNewTabSheetPresented = false
            }
            selectedSpaceID = space.id
            space.selectedTabID = tab.id
        }
        tab.lastActive = .now
        scheduleSave()
    }

    public func focusSplitPane(_ tab: BrowserTab) {
        guard currentSpace.activeSplitMembers?.contains(where: { $0 === tab }) == true,
              tab.id != currentTab?.id else { return }
        select(tab)
    }

    public func selectSpace(_ space: Space) {
        if selectedSpaceID != space.id { currentTab?.restartArchiveTimer() }
        if currentSpace.websiteProfileID != space.websiteProfileID || currentSpace.isPrivate != space.isPrivate {
            isNewTabSheetPresented = false
        }
        if space.isPrivate, !currentSpace.isPrivate { spaceBeforePrivate = selectedSpaceID }
        if let from = spaces.firstIndex(where: { $0.id == selectedSpaceID }),
           let to = spaces.firstIndex(where: { $0.id == space.id }), from != to {
            lastSpaceSwitch = SpaceSwitch(at: .now, forward: to > from)
        }
        selectedSpaceID = space.id
        scheduleSave()
    }

    // MARK: New tab / navigation

    /// One tap on any plus button.
    public func presentNewTab() {
        newTabSheetEditsCurrentTab = false
        isNewTabSheetPresented = true
    }

    /// Tap on the address pill / field.
    public func presentAddressEditor() {
        newTabSheetEditsCurrentTab = currentTab != nil
        isNewTabSheetPresented = true
    }

    @discardableResult
    public func newTab(url: URL?, in space: Space? = nil, isPrivate: Bool = false,
                       source: Frecency.VisitSource = .typed) -> BrowserTab {
        // A tab opened while you're in Private is private too.
        let requested = space ?? currentSpace
        let wantsPrivate = isPrivate || requested.isPrivate
        if wantsPrivate, !currentSpace.isPrivate { spaceBeforePrivate = selectedSpaceID }
        let target = wantsPrivate ? openPrivateSpace() : requested
        let tab = BrowserTab(url: nil, isPrivate: wantsPrivate)
        target.today.insert(tab, at: 0)
        select(tab)
        if let url { session(for: tab).load(url, source: source) }
        return tab
    }

    /// Handles a tapped suggestion, favourite or Return in the new-tab sheet.
    public func perform(_ action: SuggestionAction, source: Frecency.VisitSource = .typed) {
        let reuseCurrent = newTabSheetEditsCurrentTab
        isNewTabSheetPresented = false
        switch action {
        case .switchToTab(let id, _):
            if let tab = spaces.flatMap(\.allTabs).first(where: { $0.id == id }) { select(tab) }
        case .open(let url), .openFavorite(_, let url):
            navigate(to: url, reuseCurrent: reuseCurrent, source: source)
        case .search(let q):
            let url = settings.searchShortcuts.lazy.compactMap { $0.resolve(q) }.first ?? searchEngine.searchURL(for: q)
            navigate(to: url, reuseCurrent: reuseCurrent, source: source)
        case .command(let id):
            run(command: id)
        }
    }

    /// Opens a Favourite without applying site routing. Favorites are shared within a profile and
    /// should stay in the Space from which the user selected them.
    public func openFavorite(_ url: URL) {
        let reuseCurrent = newTabSheetEditsCurrentTab
        isNewTabSheetPresented = false
        if reuseCurrent, let tab = currentTab {
            session(for: tab).load(url, source: .bookmark)
        } else {
            newTab(url: url, in: currentSpace, source: .bookmark)
        }
    }

    // MARK: Tab management

    public func close(_ tab: BrowserTab) {
        cancelPrompts(for: tab.id)
        var closedPin = false
        if !tab.isPrivate, !tab.isPinned, tab.url != nil {
            pool.existingSession(for: tab.id)?.freeze()
            recentlyClosed.append(tab)
            if recentlyClosed.count > 25 { recentlyClosed.removeFirst() }
        }
        for space in spaces {
            let index = space.today.firstIndex { $0.id == tab.id }
            guard index != nil || (tab.isPinned && space.pinned.contains { $0.id == tab.id }) else { continue }
            if index == nil && tab.isPinned { closedPin = true }
            let splitPartner = space.detachSplitMember(tab.id)
            if let i = index {
                if !tab.isPrivate { tab.websiteSessionProfileID = space.websiteProfileID }
                space.today.remove(at: i)
                if space.selectedTabID == tab.id {
                    let next: BrowserTab? = space.today.indices.contains(i) ? space.today[i] : (space.today.last ?? space.pinned.last)
                    space.selectedTabID = splitPartner ?? next?.id
                }
            } else if space.selectedTabID == tab.id {
                // Closing a pinned tab just unloads it, like Arc.
                space.selectedTabID = splitPartner
            }
        }
        if closedPin { pool.resetSession(for: tab.id) }
        else { pool.remove(tab.id) }
        if closedPin, tab.canReturnToPinnedPage, let home = tab.pinnedHomeURL {
            tab.url = home
            tab.title = ""
            tab.interactionState = nil
        }
        discardTabThumbnail(tab.id)
        if let p = privateSpace, p.allTabs.isEmpty { closePrivateSpace() }
        scheduleSave()
    }

    /// Moves a tab within Today, for drag-to-reorder in the tab grid.
    public func moveTab(_ tab: BrowserTab, before target: BrowserTab) {
        let space = currentSpace
        guard tab.id != target.id, let from = space.today.firstIndex(where: { $0.id == tab.id }),
              let to = space.today.firstIndex(where: { $0.id == target.id }) else { return }
        space.today.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
        scheduleSave()
    }

    /// Snapshots a tab's page if its web view is on screen. Synchronous, so it can run just
    /// before the view is swapped out.
    public func captureThumbnail(of tab: BrowserTab) {
        guard tab.url != nil, let image = pool.existingSession(for: tab.id)?.renderThumbnail() else { return }
        thumbnails[tab.id] = image
        guard !tab.isPrivate, let thumbnailStore, let data = image.jpegData(compressionQuality: 0.7) else { return }
        let id = tab.id
        updateThumbnailFile(id) { thumbnailStore.save(data, for: id) }
    }

    func discardTabThumbnail(_ id: UUID) {
        thumbnails[id] = nil
        discardedThumbnailIDs?.insert(id)
        if let thumbnailStore { updateThumbnailFile(id) { thumbnailStore.remove(id) } }
    }

    /// Keep saves and deletions ordered for each tab even when a profile switch races a save.
    private func updateThumbnailFile(_ id: UUID, _ update: @escaping @Sendable () -> Void) {
        let previous = thumbnailFileTasks[id]?.task
        let generation = UUID()
        let task = Task { [weak self] in
            await previous?.value
            await Task.detached(priority: .utility, operation: update).value
            if self?.thumbnailFileTasks[id]?.generation == generation {
                self?.thumbnailFileTasks[id] = nil
            }
        }
        thumbnailFileTasks[id] = (generation, task)
    }

    /// Clear both local activity lists and notify other opted-in replicas.
    public func clearBrowsingActivity() async {
        syncCoordinator.historyWasCleared()
        recentlyClosed.removeAll()
        archive.removeAll()
        await profileHistory.clearAll(profileIDs: Set(settings.websiteProfiles.map(\.id) + regularSpaces.compactMap(\.websiteProfileID)))
        scheduleSave()
    }

    public func reopenClosedTab(id: UUID) {
        guard let index = recentlyClosed.firstIndex(where: { $0.id == id }) else { return }
        restoreTabInCurrentProfile(recentlyClosed.remove(at: index))
    }

    public func reopenClosedTab() {
        guard let tab = recentlyClosed.popLast() else { return }
        restoreTabInCurrentProfile(tab)
    }

    func restoreTabInCurrentProfile(_ tab: BrowserTab) {
        let space = regularTargetSpace
        if tab.websiteSessionProfileID != space.websiteProfileID {
            tab.interactionState = nil
            tab.websiteSessionProfileID = nil
            discardTabThumbnail(tab.id)
        }
        tab.archiveInfo = nil
        tab.lastActive = .now
        space.today.insert(tab, at: 0)
        select(tab)
    }

    /// Pinned then today, the order the sidebar and the tab strip show.
    public var orderedTabs: [BrowserTab] { currentSpace.pinned + currentSpace.today }

    /// Cmd-1...8 pick that tab; Cmd-9 always picks the last one (as in Safari).
    public func selectTab(number n: Int) {
        let tabs = orderedTabs
        guard !tabs.isEmpty else { return }
        let i = n >= 9 ? tabs.count - 1 : n - 1
        guard tabs.indices.contains(i) else { return }
        select(tabs[i])
    }

    /// Ctrl-Tab / Ctrl-Shift-Tab. Wraps around.
    public func selectAdjacentTab(_ delta: Int) {
        let tabs = orderedTabs
        guard tabs.count > 1, let cur = currentTab, let i = tabs.firstIndex(where: { $0.id == cur.id }) else { return }
        lastTabSwipeForward = delta > 0
        select(tabs[(i + delta + tabs.count) % tabs.count])
    }

    // MARK: Suggest wiring

    private func makeSuggestEngine(for space: Space) -> SuggestEngine {
        let profileID = space.websiteProfileID
        let inPrivate = space.isPrivate
        // The engine runs off the main actor; give it snapshots, never live model objects.
        return SuggestEngine(
            history: profileHistory.store(for: profileID),
            favorites: { [weak self] in
                await MainActor.run { self?.profileFavorites[FavoriteProfileKey.key(for: profileID)] ?? [] }
            },
            openTabs: { [weak self] in
                await MainActor.run {
                    guard let self else { return [] }
                    return self.spaces.filter { $0.websiteProfileID == profileID && (inPrivate || !$0.isPrivate) }
                        .flatMap(\.allTabs)
                        .filter { $0.url != nil && $0.id != self.currentTab?.id }
                        .sorted { $0.lastActive > $1.lastActive }
                        .map { OpenTabSnapshot(id: $0.id, url: $0.url!, title: $0.title) }
                }
            },
            seeds: suggestionSeeds,
            searchEngine: settings.searchEngine,
            remoteSuggestionsEnabled: settings.remoteSuggestions,
            returnOpensTopPlace: settings.returnOpensTopPlace,
            searchShortcuts: settings.searchShortcuts,
            selectedEngineOnly: settings.suggestionsFromSelectedEngineOnly,
            extraProviders: [
                CommandProvider(commands: { [weak self] in
                    await MainActor.run { self?.availableCommands() ?? [] }
                }),
                ArchivedTabsProvider(tabs: { [weak self] in
                    await MainActor.run {
                        (self?.archive ?? []).filter { $0.websiteSessionProfileID == profileID }.compactMap { t in
                            t.url.map { OpenTabSnapshot(id: t.id, url: $0, title: t.title) }
                        }
                    }
                }),
            ])
    }

    // MARK: Persistence

    public func scheduleSave() {
        guard snapshotURL != nil else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    public func saveNow(sync: Bool = true) {
        guard let snapshotURL else { return }
        pool.freezeAll()
        // Private is never saved. Next launch opens in the space you came to it from.
        let selected = currentSpace.isPrivate ? (spaceBeforePrivate ?? regularSpaces.first?.id) : selectedSpaceID
        var snap = BrowserSnapshot(spaces: regularSpaces.map(\.record), selectedSpaceID: selected,
                                   favorites: profileFavorites[FavoriteProfileKey.default] ?? [], archive: archive.map(\.record), settings: settings,
                                   saved: saved, profileFavorites: profileFavorites, profileNewTabTiles: profileNewTabTiles,
                                   foldedTodayGroupIDs: foldedTodayGroupIDs.intersection(Set(regularSpaces.flatMap(\.today).compactMap { $0.todayGroup?.id })))
        snap.captureMobileLayouts(syncLayouts, displayed: displayedSplits)
        guard let data = try? JSONEncoder().encode(snap) else { return }
        try? FileManager.default.createDirectory(at: snapshotURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: snapshotURL, options: .atomic)
        Task { await profileHistory.saveNow() }
        if sync, syncCoordinator.isConfigured {
            Task { [weak self] in await self?.syncNow() }
        }
    }

    /// Pulls the selected shared folder and applies changes while retaining live
    /// WebKit sessions for tabs whose stable ID and URL did not change.
    public func syncNow() async {
        await syncCoordinator.syncSession(history: profileHistory, snapshot: currentSnapshot, activeTabs: {
            var active = Set(currentSpace.activeSplitMembers?.map(\.id) ?? [])
            if let tab = currentTab { active.insert(tab.id) }
            for tab in regularSpaces.flatMap(\.today) where tab.isPlayingAudio || tab.call != nil { active.insert(tab.id) }
            return active
        }, apply: applySyncedSnapshot)
    }

    private func currentSnapshot() -> BrowserSnapshot {
        let selected = currentSpace.isPrivate ? (spaceBeforePrivate ?? regularSpaces.first?.id) : selectedSpaceID
        var snapshot = BrowserSnapshot(spaces: regularSpaces.map(\.record), selectedSpaceID: selected,
                               favorites: profileFavorites[FavoriteProfileKey.default] ?? [],
                               archive: archive.map(\.record), settings: settings, saved: saved,
                               profileFavorites: profileFavorites, profileNewTabTiles: profileNewTabTiles)
        snapshot.captureMobileLayouts(syncLayouts, displayed: displayedSplits)
        return snapshot
    }

    private func applySyncedSnapshot(_ snapshot: BrowserSnapshot) {
        isApplyingSync = true
        defer { isApplyingSync = false }

        let existingSpaces = Dictionary(uniqueKeysWithValues: regularSpaces.map { ($0.id, $0) })
        let existingTabs = Dictionary(uniqueKeysWithValues: regularSpaces.flatMap(\.allTabs).map { ($0.id, $0) })
        let oldTabProfiles = Dictionary(uniqueKeysWithValues: regularSpaces.flatMap { space in
            space.allTabs.map { ($0.id, space.websiteProfileID) }
        })
        var retainedTabIDs: Set<UUID> = []

        func tab(_ record: TabRecord, profileID: UUID?) -> BrowserTab {
            retainedTabIDs.insert(record.id)
            let result = existingTabs[record.id] ?? BrowserTab(record)
            let profileChanged = existingTabs[record.id] != nil && oldTabProfiles[record.id, default: nil] != profileID
            if existingTabs[record.id] != nil, result.url != record.url || profileChanged {
                cancelPrompts(for: record.id)
                cancelPageCapture(of: result)
                pool.resetSession(for: record.id)
                discardTabThumbnail(record.id)
            }
            result.url = record.url
            result.title = record.title
            result.isPinned = record.isPinned
            result.syncPinID = record.isPinned ? record.syncPinID : nil
            result.pinnedHomeURL = record.resolvedPinnedHomeURL
            result.pinAsRow = record.isPinned ? record.pinAsRow : nil
            result.lastActive = record.lastActive
            result.interactionState = profileChanged ? nil : record.interactionState
            result.isPrivate = false
            result.favoriteID = record.favoriteID
            result.windowKey = record.windowKey
            result.mirroredTabID = record.isPinned || record.favoriteID != nil ? nil : record.mirroredTabID
            result.customTitle = record.customTitle
            result.customIcon = record.customIcon
            result.todayGroup = record.isPinned ? nil : record.todayGroup
            if let started = record.archiveTimerStartedAt, started > (result.archiveTimerStartedAt ?? .distantPast) {
                result.archiveTimerStartedAt = started
            }
            result.pinFolderID = record.isPinned ? record.pinFolderID : nil
            result.websiteSessionProfileID = profileChanged ? nil : record.websiteSessionProfileID
            if profileChanged {
                result.loadError = nil
                result.canGoBack = false
                result.canGoForward = false
                result.isLoading = false
                result.isAwaitingFirstPaint = false
                result.isChromeCompact = false
                result.pageBackground = nil
            }
            return result
        }

        let updatedSpaces = snapshot.spaces.map { record -> Space in
            let current = existingSpaces[record.id]
            let space = current ?? Space(id: record.id, name: record.name, symbol: record.symbol,
                                         colorIndex: record.colorIndex, isSyncLocalOnly: record.isSyncLocalOnly)
            if current != nil, space.websiteProfileID != record.websiteProfileID, currentSpace === space {
                readerArticle = nil
                siteStyleHost = nil
                isTabSwitcherPresented = false
                isRecentTabPreviewsPresented = false
                isNewTabSheetPresented = false
            }
            space.name = record.name
            space.symbol = record.symbol
            space.colorIndex = record.colorIndex
            space.gradient = record.gradient
            space.themeHue = record.themeHue
            space.themeShade = record.themeShade
            space.appearance = record.appearance
            space.websiteProfileID = record.websiteProfileID
            space.isSyncLocalOnly = record.isSyncLocalOnly
            space.pinned = record.pinned.map { tab($0, profileID: record.websiteProfileID) }
            space.today = record.today.map { tab($0, profileID: record.websiteProfileID) }
            space.selectedTabID = record.selectedTabID
            space.isSidebarOpen = record.isSidebarOpen
            space.pinsCollapsed = record.pinsCollapsed
            space.restorePinFolders(record.pinFolders ?? [])
            space.splitPair = record.splitPair
            return space
        }

        for id in Set(existingTabs.keys).subtracting(retainedTabIDs) {
            pool.remove(id)
            discardTabThumbnail(id)
        }
        syncLayouts = snapshot.syncLayouts ?? [:]
        displayedSplits = [:]
        for space in snapshot.spaces { displayedSplits[space.id] = space.splitPair }
        let removed = Set(archive.map(\.id)).subtracting(snapshot.archive.map(\.id))
        recentlyClosed.removeAll { retainedTabIDs.contains($0.id) || removed.contains($0.id) }
        spaces = updatedSpaces + spaces.filter(\.isPrivate)
        if !spaces.contains(where: { $0.id == selectedSpaceID }) {
            selectedSpaceID = updatedSpaces.first?.id ?? selectedSpaceID
        }
        profileFavorites = snapshot.profileFavorites ?? [FavoriteProfileKey.default: snapshot.favorites]
        profileNewTabTiles = snapshot.profileNewTabTiles ?? [:]
        archive = snapshot.archive.map(BrowserTab.init)
        saved = snapshot.saved ?? []
        if let syncedSettings = snapshot.settings { settings = syncedSettings }
        saveNow(sync: false)
    }
}
#endif

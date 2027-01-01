import VxCommands
import AppKit
import Observation
import BrowserCore
import BrowserEngine
import WebKitEngine
import Suggest
import Extensibility
import os

private let windowLog = Logger(subsystem: "app.vezham.ark", category: "windows")

private struct DownloadHistoryEntry: Codable {
    let filename: String
    let sourceURL: URL?
    let finalURL: URL?
    let mimeType: String?
    let fileURL: URL
    let startedAt: Date
    let fileSize: Int64
    var checkpoint: Data?
}

/// Everything the windows share: spaces, tabs, favourites, settings, live pages and downloads.
/// Each window is a `Browser` looking into it with its own space and tab.
///
/// Engine-neutral: pages come from `engine`, and nothing here knows it's WebKit.
@MainActor @Observable
final class Library {
    @ObservationIgnored lazy var signInReview = SignInReview()
    /// Source snapshots stay in memory and are never included in persisted tab data.
    var pageSourceSnapshots: [UUID: PageSourceSnapshot] = [:]
    let pageTyping = PageTyping()
    static let openDownloadsOnFinishKey = "ark.openDownloadsOnFinish"
    @ObservationIgnored lazy var screenshotMonitor = ScreenshotMonitor(library: self)

    /// Observe a download without retaining its source window after it closes.
    func watchDownload(_ download: EngineDownload, from window: Browser?) {
        withObservationTracking {
            _ = download.status
        } onChange: { [weak self, weak window, weak download] in
            Task { @MainActor in
                guard let self, let download, self.downloads.contains(where: { $0 === download }) else { return }
                // Keep observing stopped rows too, so a manual retry can finish in this same row.
                if !download.isPrivate { self.scheduleDownloadHistorySave() }
                if download.status != .finished { self.watchDownload(download, from: window) }
                guard let target = window.flatMap({ candidate in
                    self.windows.contains(where: { $0 === candidate }) ? candidate : nil
                }) ?? self.activeWindow, target.showingPrivateContent == download.isPrivate,
                   !target.isShowingDownloads else { return }
                let message: String
                switch download.status {
                case .finished:
                    if UserDefaults.standard.bool(forKey: Self.openDownloadsOnFinishKey), target.panel == nil {
                        target.openDownloads()
                        return
                    }
                    message = "Downloaded \(download.filename)"
                case .failed: message = "Download stopped – \(download.filename)"
                case .cancelled, .running, .stopping, .stopped: return
                }
                target.showToast(message, actions: [ToastAction(title: "Show") { [weak target] in
                    target?.openDownloads()
                }])
            }
        }
    }
    var spaces: [Space]
    /// Private-tab choices are kept separately and never saved.
    var reloadWithoutCacheHosts: Set<String> {
        get { settings.reloadWithoutCacheHosts }
        set { settings.reloadWithoutCacheHosts = newValue }
    }
    var privateReloadWithoutCacheSites: Set<String> = []
    var privateDeveloperModeSites: [String: Bool] = [:]
    /// Saved sites scoped to each website profile, like Search's bookmark stores.
    var favoritesByProfile: [String: [Favorite]]
    var newTabTilesByProfile: [String: [NewTabTile]] = [:]

    func saveNewTabTile(id: UUID?, name: String, address: String, profileID: UUID?) -> Bool {
        guard let url = URLNormalizer.urlIfNavigable(address),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host != nil, url.user == nil, url.password == nil,
              url.absoluteString.utf8.count <= 2048 else { return false }
        let key = FavoriteProfileKey.key(for: profileID)
        var tiles = newTabTilesByProfile[key] ?? []
        guard !tiles.contains(where: { $0.id != id && URLNormalizer.key(for: $0.url) == URLNormalizer.key(for: url) }) else { return false }
        let title = NewTabTile.cleanTitle(name, url: url)
        if let id {
            guard let index = tiles.firstIndex(where: { $0.id == id }) else { return false }
            tiles[index].title = title
            tiles[index].url = url
        } else {
            guard tiles.count < 12 else { return false }
            tiles.append(NewTabTile(url: url, title: title))
        }
        newTabTilesByProfile[key] = tiles
        scheduleSave()
        return true
    }

    func removeNewTabTile(_ id: UUID, profileID: UUID?) {
        let key = FavoriteProfileKey.key(for: profileID)
        newTabTilesByProfile[key]?.removeAll { $0.id == id }
        scheduleSave()
    }

    func moveNewTabTile(_ id: UUID, by offset: Int, profileID: UUID?) {
        let key = FavoriteProfileKey.key(for: profileID)
        guard var tiles = newTabTilesByProfile[key], let index = tiles.firstIndex(where: { $0.id == id }),
              tiles.indices.contains(index + offset) else { return }
        tiles.swapAt(index, index + offset)
        newTabTilesByProfile[key] = tiles
        scheduleSave()
    }

    func moveNewTabTile(_ id: UUID, before target: UUID?, profileID: UUID?) {
        let key = FavoriteProfileKey.key(for: profileID)
        guard var tiles = newTabTilesByProfile[key], id != target,
              let source = tiles.firstIndex(where: { $0.id == id }) else { return }
        if let target, !tiles.contains(where: { $0.id == target }) { return }
        let moved = tiles.remove(at: source)
        let destination = target.flatMap { target in tiles.firstIndex(where: { $0.id == target }) } ?? tiles.endIndex
        tiles.insert(moved, at: destination)
        newTabTilesByProfile[key] = tiles
        scheduleSave()
    }
    let trash: LocalTrash
    var archive: [BrowserTab] = []
    // A shared Space is a restorable snapshot, separate from active Spaces,
    // individual closed tabs and the browser sync payload.
    private(set) var archivedSpaces: [ArchivedArcSpace] = []

    @discardableResult
    func setArchivedSpaces(_ items: [ArchivedArcSpace]) -> Bool {
        if let directory = snapshotURL?.deletingLastPathComponent() {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try JSONEncoder().encode(items).write(to: directory.appending(path: "archived-spaces.json"), options: .atomic)
            } catch { return false }
        }
        archivedSpaces = items
        return true
    }

    var settings = BrowserSettings() {
        didSet {
            guard settings != oldValue else { return }
            if settings.blockContent != oldValue.blockContent || settings.filterGroups != oldValue.filterGroups
                || settings.declineCookieBanners != oldValue.declineCookieBanners
                || settings.blockingDisabledHosts != oldValue.blockingDisabledHosts {
                applyBlocking()
            }
            if settings.sitePermissions != oldValue.sitePermissions { shareNotificationPermissions() }
            if !isApplyingSync { scheduleSave() }
        }
    }
    /// Sends the Global Privacy Control signal (`navigator.globalPrivacyControl`) to every site.
    var globalPrivacyControl: Bool { didSet { Preferences.globalPrivacyControl = globalPrivacyControl; applyBlocking() } }
    /// Forget history, cookies and site data when Ark quits.
    var clearDataOnQuit: Bool { didSet { Preferences.clearDataOnQuit = clearDataOnQuit } }
    /// Inspect Element on every page.
    var developerTools: Bool {
        didSet { Preferences.developerTools = developerTools; engine.developerToolsEnabled = developerTools }
    }
    /// Safari web extensions installed on this Mac, run in every page.
    var useSafariExtensions: Bool {
        didSet { Preferences.useSafariExtensions = useSafariExtensions; reloadExtensions() }
    }
    /// Settings › Browsing › Audio & Video. Live: pages in a call pick changes up within a second.
    var callAudio: CallAudioTuning {
        didSet { Preferences.callAudio = callAudio; (engine as? CallAudioConfigurable)?.callAudio = callAudio }
    }
    /// The latest numbers from a page in a call, for the Audio settings readout.
    var callAudioStats: CallAudioStats?
    /// The extensions running now, for the toolbar.
    private(set) var extensions: [EngineExtension] = []
    var shownExtensionPanels: [String: URL] = [:]
    /// Bumped when pins change or an extension updates its action, so the address pill redraws.
    var extensionPinsRevision = 0
    var extensionActionsRevision = 0
    /// Extensions added from the Chrome Web Store, Firefox Add-ons or a folder (Safari ones come from apps).
    let extensionCatalog: ExtensionCatalog
    @ObservationIgnored let extensionInstaller: ExtensionInstaller
    /// Notes pinned to pages, which agents read too.
    let margin: MarginStore
    /// Every tool that plugs into the window: the right panel, sidebar sections, command bar rows.
    let workbench = Workbench()
    /// Coding agents over MCP. Made after everything else, since it reaches back into the library.
    @ObservationIgnored private(set) var agents: AgentBridge!
    @ObservationIgnored lazy var externalLinkChooser = ExternalLinkChooser(library: self)
    var downloads: [EngineDownload] = [] {
        didSet {
            // Removing a stopped row must also release its partial file and reserved name.
            for item in oldValue where (item.canResume || item.status == .stopping)
                && !downloads.contains(where: { $0 === item }) { item.cancel() }
            scheduleDownloadHistorySave()
        }
    }
    /// Permission answers given in private tabs, by host. Kept in memory and dropped with the private space.
    private var privatePermissions: [String: [String: Bool]] = [:]
    /// Explicit private-session Ask choices mask any saved non-private answer.
    private var privatePermissionAsks: [String: Set<String>] = [:]
    /// Exact certificate approvals made in private tabs; never persisted.
    @ObservationIgnored var privateCertificateExceptions: [String: String] = [:]
    var filterStatus = FilterStatus()
    /// Tabs closed this session, newest last, for Shift-Cmd-T. Never private tabs.
    private(set) var recentlyClosed: [BrowserTab] = [] {
        didSet {
            if recentlyClosed.map(\.id) != oldValue.map(\.id) {
                (engine as? WebKitEngine)?.extensionSessionsChanged()
            }
        }
    }
    /// Original placement for restoring a closed tab. This stays in memory with the tab.
    private(set) var recentlyClosedPositions: [UUID: (spaceID: UUID, index: Int, batchID: UUID?, split: TabSplit?)] = [:]
    private(set) var recentlyClosedAt: [UUID: Date] = [:]
    var latestTabCloseDate: Date? { recentlyClosed.last.flatMap { recentlyClosedAt[$0.id] } }
    private var recentlyClosedStepCount = 0
    /// The open windows, most recently active first.
    private(set) var windows: [Browser] = []
    /// Open windows, oldest first. The oldest one lists Today tabs that no open window owns.
    private(set) var windowsByAge: [Browser] = []
    @ObservationIgnored private let tabMirrorCoordinator = TabMirrorCoordinator()
    @ObservationIgnored private(set) var tabMirroringEnabled = UserDefaults.standard.bool(forKey: Preferences.mirrorTabsKey)
    /// Set once quitting is under way, so the windows going away keep their tabs for next time.
    @ObservationIgnored var isTerminating = false

    let engine: any BrowserEngine
    /// Which engine a tab's page uses for a URL: `engine` (WebKit) unless something else is set up.
    /// The full Ark build sets this for call tabs (Meet, Zoom, Teams run on Chromium).
    @ObservationIgnored var engineChooser: ((BrowserTab, URL?) -> any BrowserEngine)?
    /// Asked before a tab closes; false keeps it open (a call tab asks "Leave the call?").
    @ObservationIgnored var closeGuard: ((BrowserTab) -> Bool)?
    /// Bumped when a tab's page moves to another engine, so views show the new page.
    private(set) var pageSwaps = 0
    /// The call floating in its own window while you're on other tabs (`CallPiP`), and the calls you closed
    /// that window for (the capsule leads back to them instead).
    var pipTabID: UUID?
    var pipClosedFor: Set<UUID> = []
    @ObservationIgnored let videoPictureInPicture = VideoPictureInPicture()
    @ObservationIgnored let videoMiniPlayer = VideoMiniPlayer()
    let history: HistoryStore
    let profileHistory: ProfileHistoryStores
    @ObservationIgnored private let suggestionSeeds = SeedProvider.bundled()
    @ObservationIgnored let siteStyles: SiteStyles
    /// Temporary presentation edits for individual private tabs; never persisted.
    @ObservationIgnored var privateSiteShapes: [UUID: SiteStyles] = [:]
    /// Local Mac canvases; intentionally not part of browser sync yet.
    let easels: EaselStore
    /// Live pages, by tab. The least recently used are unloaded past `capacity`.
    @ObservationIgnored let duplicatedDrafts = NSMapTable<BrowserTab, DuplicatedPageDraft>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)
    @ObservationIgnored private(set) var controllers: [UUID: TabController] = [:] {
        didSet { livePageTabs = controllers.values.map(\.tab) }
    }
    /// Only loaded pages can be playing or capturing media. Track their membership
    /// separately so page creation doesn't invalidate every controller lookup.
    private(set) var livePageTabs: [BrowserTab] = []
    @ObservationIgnored private var lru: [UUID] = []
    /// Inner scroll positions for pages unloaded to save memory. Kept only for open tabs.
    @ObservationIgnored private var sleepingScrollStates: [UUID: String] = [:]
    @ObservationIgnored private let capacity = 24
    @ObservationIgnored private var capacityUnloads: Set<UUID> = []
    /// Unloads requested only because a Today tab was closed can be skipped if it is reopened.
    @ObservationIgnored private var closedTabUnloads: Set<UUID> = []
    @ObservationIgnored private var pinnedCloseUnloads: Set<UUID> = []
    private(set) var startedFresh = false
    @ObservationIgnored private var didOpenFirstWindow = false
    @ObservationIgnored private var firstWindowReopenRequested = false
    var persistsSession: Bool { snapshotURL != nil }
    @ObservationIgnored private let snapshotURL: URL?
    let syncCoordinator: BrowserSyncCoordinator
    @ObservationIgnored private var isApplyingSync = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var savePending = false
    /// All writes share one queue. A synchronous save (including quit and import)
    /// must finish after any already submitted autosave.
    @ObservationIgnored private let snapshotWriter = DispatchQueue(label: "app.vezham.ark.session-writer", qos: .utility)
    @ObservationIgnored private var downloadHistorySaveTask: Task<Void, Never>?
    @ObservationIgnored private var blockingTask: Task<Void, Never>?
    @ObservationIgnored private var idlePageTask: Task<Void, Never>?
    @ObservationIgnored private var memoryPressureSource: DispatchSourceMemoryPressure?
    @ObservationIgnored private var pressureIdleInterval: TimeInterval?
    @ObservationIgnored private var idleUnloads: Set<UUID> = []
    @ObservationIgnored private var unloadCompletions: [UUID: [@MainActor () -> Void]] = [:]
    /// The same local Saved list represented in the iPhone and iPad snapshot format.
    private(set) var savedSites: [SavedSite] = []
    private(set) var savedPreviewImages: [UUID: NSImage] = [:]
    @ObservationIgnored let savedPreviewStore: SavedPreviewStore?
    /// The space the first window opens on.
    @ObservationIgnored private(set) var launchSpaceID: UUID

    init(engine: any BrowserEngine,
         history: HistoryStore = HistoryStore(fileURL: HistoryStore.defaultFileURL()),
         snapshotURL: URL? = Library.defaultSnapshotURL()) {
        self.engine = engine
        engine.linkPreviewModifier = Preferences.linkPreviewModifier
        self.history = history
        profileHistory = ProfileHistoryStores(defaultStore: history)
        self.snapshotURL = snapshotURL
        trash = LocalTrash(file: snapshotURL?.deletingLastPathComponent().appending(path: "trash.json"))
        syncCoordinator = BrowserSyncCoordinator(
            configurationURL: snapshotURL?.deletingLastPathComponent().appending(path: "sync-folder.json"))
        globalPrivacyControl = Preferences.globalPrivacyControl
        clearDataOnQuit = Preferences.clearDataOnQuit
        developerTools = Preferences.developerTools
        useSafariExtensions = Preferences.useSafariExtensions
        callAudio = Preferences.callAudio
        (engine as? WebKitEngine)?.videoKeyControls = Preferences.videoKeyControls
        let support = snapshotURL?.deletingLastPathComponent()
        savedPreviewStore = support.map { SavedPreviewStore(directory: $0.appending(path: "SavedPreviews", directoryHint: .isDirectory)) }
        siteStyles = SiteStyles(fileURL: support?.appending(path: "site-styles.json"))
        easels = EaselStore(fileURL: (support ?? FileManager.default.temporaryDirectory).appending(path: "easels.json"))
        extensionCatalog = ExtensionCatalog(fileURL: support?.appending(path: "extensions.json"))
        extensionInstaller = ExtensionInstaller(
            root: (support ?? FileManager.default.temporaryDirectory).appending(path: "Extensions"),
            fetch: Library.fetch, unzip: Library.unzip, fetchRequest: Library.fetchRequest)
        margin = MarginStore(fileURL: support?.appending(path: "margin.json"))
        if let snapshotURL, let data = try? Data(contentsOf: snapshotURL),
           let snap = try? JSONDecoder().decode(BrowserSnapshot.self, from: data), !snap.spaces.isEmpty {
            spaces = snap.spaces.map(Space.init)
            startedFresh = UserDefaults.standard.bool(forKey: Space.freshLaunchPreference)
            launchSpaceID = snap.selectedSpaceID ?? snap.spaces[0].id
            favoritesByProfile = snap.profileFavorites ?? [FavoriteProfileKey.default: snap.favorites]
            newTabTilesByProfile = snap.profileNewTabTiles ?? [:]
            archive = snap.archive.map(BrowserTab.init)
            savedSites = snap.saved ?? []
            if let s = snap.settings { settings = s }
        } else {
            let personal = Space(name: "Personal", symbol: "house.fill", colorIndex: 0)
            spaces = [personal, Space(name: "Work", symbol: "briefcase.fill", colorIndex: 1)]
            launchSpaceID = personal.id
            favoritesByProfile = [FavoriteProfileKey.default: Self.starterFavorites]
        }
        if let support, let data = try? Data(contentsOf: support.appending(path: "archived-spaces.json")),
           let saved = try? JSONDecoder().decode([ArchivedArcSpace].self, from: data) {
            archivedSpaces = saved
        }
        if let support, let data = try? Data(contentsOf: support.appending(path: "downloads.json")),
           let saved = try? JSONDecoder().decode([DownloadHistoryEntry].self, from: data) {
            downloads = saved.filter { $0.fileURL.isFileURL }.compactMap { entry -> EngineDownload? in
                if let encrypted = entry.checkpoint {
                    guard let data = DownloadCheckpointKey.open(encrypted),
                          let item = (engine as? WebKitEngine)?.restoreStoppedDownload(data) else { return nil }
                    return item
                }
                let item = EngineDownload(filename: entry.filename, sourceURL: entry.sourceURL, startedAt: entry.startedAt)
                item.finalURL = entry.finalURL
                item.mimeType = entry.mimeType
                item.fileURL = entry.fileURL
                item.fileSize = entry.fileSize
                item.bytesReceived = max(0, entry.fileSize)
                item.progress = 1
                item.status = .finished
                return item
            }
        }
        for item in downloads where item.canResume { watchDownload(item, from: nil) }
        if startedFresh {
            spaces.forEach { $0.prepareForFreshLaunch() }
            saveNow(sync: false)
        }
        engine.developerToolsEnabled = developerTools
        shareNotificationPermissions()
        if let calls = engine as? CallAudioConfigurable {
            calls.callAudio = callAudio
            calls.onCallAudioStats = { [weak self] in self?.callAudioStats = $0 }
        }
        applyBlocking()
        engine.extensionHost = self
        reloadExtensions()
        agents = AgentBridge(library: self)
        BuiltInTools.register(in: workbench)
        SpaceRouter.register(in: workbench, library: self)
        NotesUI.installPageMenu(library: self)
        #if DEBUG
        if ProcessInfo.processInfo.environment["ARK_SNAPSHOT"] == nil {
            screenshotMonitor.watch(UserDefaults.standard.bool(forKey: ScreenshotMonitor.preferenceKey))
        }
        #else
        screenshotMonitor.watch(UserDefaults.standard.bool(forKey: ScreenshotMonitor.preferenceKey))
        #endif
        #if !ARK_LAB
        // Ark Lab sets mock servers instead. Radar only looks at this Mac's ports while it's on
        // (it's in the Agent Pack, off for new installs).
        if workbench.isEnabled("radar") { startRadar() }
        workbench.onEnabledChange = { [weak self] id, on in
            guard id == "radar" else { return }
            if on { self?.startRadar() } else { RadarStore.shared.stopLive() }
        }
        #endif
    }

    #if !ARK_LAB
    private func startRadar() {
        RadarStore.shared.startLive(library: self, ownPorts: [Int(AgentBridge.port)])
    }
    #endif

    func reloadExtensions() {
        engine.unloadExtensions()
        extensions = []
        BuiltInTools.sync(extensions: [], in: workbench)
        guard engine.info.capabilities.contains(.webExtensions) else { return }
        let folders = extensionFolders()
        guard useSafariExtensions || !folders.isEmpty else { return }
        Task {
            // Extensions expect a browser window to exist when they start (chrome.windows.getCurrent).
            while windows.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            // What couldn't load is in the engine's log.
            _ = await engine.loadInstalledExtensions(folders: folders, includeApps: useSafariExtensions)
            extensions = engine.extensions
            BuiltInTools.sync(extensions: extensions, in: workbench)
        }
    }

    private static let starterFavorites: [Favorite] = [
        ("https://www.youtube.com", "YouTube"), ("https://github.com", "GitHub"),
        ("https://en.wikipedia.org", "Wikipedia"), ("https://www.apple.com", "Apple"),
    ].enumerated().map { i, f in Favorite(url: URL(string: f.0)!, title: f.1, order: i) }

    static func defaultSnapshotURL() -> URL {
        AppFolders.support.appending(path: "Browser/state.json")
    }

    // MARK: Windows

    var needsFreshWindow: Bool { startedFresh && !didOpenFirstWindow }

    struct MirroredWindowSession: Codable {
        let key: UUID
        let space: UUID
        let selectedTab: UUID?
        let splits: [UUID: SpaceSplitGroups]
        let folded: Set<UUID>
    }

    private static let mirrorSessionKey = "ark.windows.mirroredSession"
    @ObservationIgnored private var pendingMirrorWindows: [MirroredWindowSession] = []
    @ObservationIgnored private var mirrorWindowReopen: Task<Void, Never>?

    func saveMirroredWindowsForQuit() {
        let defaults = UserDefaults.standard
        guard persistsSession, tabMirroringEnabled else {
            defaults.removeObject(forKey: Self.mirrorSessionKey)
            return
        }
        let sessions = windowsByAge.filter { !$0.isPrivateWindow && !$0.isStandaloneWindow && !$0.currentSpace.isPrivate }.map { window in
            MirroredWindowSession(key: window.windowKey, space: window.currentSpace.id,
                                  selectedTab: window.currentTab?.id,
                                  splits: window.splitBySpace.filter { id, _ in regularSpaces.contains { $0.id == id } },
                                  folded: window.restorableFoldedTodayGroupIDs)
        }
        defaults.set(try? JSONEncoder().encode(sessions), forKey: Self.mirrorSessionKey)
    }

    func takeMirroredWindowSession(sceneKey: UUID?) -> MirroredWindowSession? {
        if !didOpenFirstWindow {
            let defaults = UserDefaults.standard
            if persistsSession, tabMirroringEnabled, !startedFresh, let data = defaults.data(forKey: Self.mirrorSessionKey),
               let sessions = try? JSONDecoder().decode([MirroredWindowSession].self, from: data) {
                pendingMirrorWindows = sessions.filter { session in regularSpaces.contains { $0.id == session.space } }
            }
            defaults.removeObject(forKey: Self.mirrorSessionKey)
        }
        guard windowRequests.isEmpty, !pendingMirrorWindows.isEmpty else { return nil }
        if let sceneKey {
            guard let index = pendingMirrorWindows.firstIndex(where: { $0.key == sceneKey }) else { return nil }
            return pendingMirrorWindows.remove(at: index)
        }
        return pendingMirrorWindows.removeFirst()
    }

    /// Let AppKit restore its scenes first. Open any missing mirrored windows one at a time.
    func reopenMissingMirroredWindows() {
        mirrorWindowReopen?.cancel()
        guard !pendingMirrorWindows.isEmpty else { return }
        mirrorWindowReopen = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self, !isTerminating, !pendingMirrorWindows.isEmpty else { return }
            openWindow()
        }
    }

    func register(_ window: Browser) {
        didOpenFirstWindow = true
        firstWindowReopenRequested = false
        videoPictureInPicture.registerWindow(window)
        windows.removeAll { $0 === window }
        windows.insert(window, at: 0)
        let firstWindow = windowsByAge.isEmpty
        if !windowsByAge.contains(where: { $0 === window }) {
            windowsByAge.append(window)
            (engine as? WebKitEngine)?.extensionWindowDidOpen(id: window.id, isPrivate: window.isPrivateWindow)
        }
        if tabMirroringEnabled, !window.isPrivateWindow, !window.isStandaloneWindow {
            if firstWindow && !regularSpaces.contains(where: { space in
                space.today.contains { $0.windowKey == window.windowKey }
            }) {
                for space in regularSpaces {
                    var claimed = Set(space.today.compactMap { tab in
                        tab.windowKey == window.windowKey ? tab.mirroredTabID : nil
                    })
                    for tab in space.today where !tab.isPrivate && !tab.isPinned && tab.favoriteID == nil {
                        guard let id = tab.mirroredTabID, !claimed.contains(id) else { continue }
                        tab.windowKey = window.windowKey
                        claimed.insert(id)
                    }
                }
            }
            for space in regularSpaces { joinTabMirroring(in: space, for: window) }
        }
        startIdlePageEviction()
    }

    func unregister(_ window: Browser) {
        WebShortcutDelivery.shared.forgetWindow(window.windowKey)
        // AppKit's close and SwiftUI's onDisappear both land here; the first one counts.
        guard windowsByAge.contains(where: { $0 === window }) else { return }
        window.closeGlance()
        window.closedPeeks.removeAll()
        window.closedPrivateTabs.removeAll()
        window.closedStandaloneTabs.removeAll()
        pageSourceSnapshots = pageSourceSnapshots.filter { $0.value.privateWindowKey != window.windowKey }
        videoPictureInPicture.unregisterWindow(window)
        windows.removeAll { $0 === window }
        windowsByAge.removeAll { $0 === window }
        (engine as? WebKitEngine)?.extensionWindowDidClose(id: window.id, isPrivate: window.isPrivateWindow)
        if tabMirroringEnabled {
            tabMirrorCoordinator.leave(window: window.windowKey)
            if !windowsByAge.isEmpty && !isTerminating { detachMirroredTabs(of: window) }
        }
        if let observer = window.closeObserver { NotificationCenter.default.removeObserver(observer) }
        window.closeObserver = nil
        // Closing one of several windows archives its Today tabs, like Arc. The last window's tabs,
        // and every window's when quitting, stay put for the next window to pick up.
        if window.isPrivateWindow {
            for tab in privateSpace?.allTabs ?? [] where tab.windowKey == window.windowKey { close(tab) }
            if privateSpace?.allTabs.isEmpty == true, !windows.contains(where: { $0.isPrivateWindow }) {
                closePrivateSpace()
            }
        } else if windows.contains(where: { !$0.isPrivateWindow }), !isTerminating {
            let count = archiveTabs(of: window)
            windowLog.debug("Closed a window: \(count) tabs to the archive")
        } else if windows.isEmpty, !isTerminating {
            for tab in privateSpace?.allTabs ?? [] where tab.windowKey == window.windowKey { close(tab) }
            Task { [weak self] in await self?.unloadIdlePages(after: 0) }
        }
        scheduleSave()
    }

    private func startIdlePageEviction() {
        guard idlePageTask == nil else { return }
        idlePageTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self else { return }
                await self.unloadIdlePages(after: self.pressureIdleInterval)
            }
        }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let pressure = self.memoryPressureSource?.data ?? []
            Task { @MainActor [weak self] in await self?.handleMemoryPressure(pressure) }
        }
        memoryPressureSource = source
        source.resume()
    }

    /// WebKit may discard suspended processes before another warning arrives.
    /// Recheck aging background pages on the normal timer until pressure clears.
    func handleMemoryPressure(_ event: DispatchSource.MemoryPressureEvent) async {
        if event.contains(.normal) { pressureIdleInterval = nil; return }
        guard event.contains(.warning) || event.contains(.critical) else { return }
        let interval: TimeInterval = event.contains(.critical) ? 0 : 60
        pressureIdleInterval = interval
        await unloadIdlePages(after: interval)
    }

    private func canUnloadIdle(_ controller: TabController) -> Bool {
        !controller.tab.isPrivate && !downloads.contains { $0.status == .running }
            && canEvict(controller, visible: Set(windows.flatMap(\.visibleTabIDs)))
    }

    /// Release inactive WebViews without interrupting work the user expects to continue.
    /// Re-selecting a tab rebuilds its page from the saved WebKit session state.
    func unloadIdlePages(after override: TimeInterval? = nil, now: Date = .now) async {
        let configured = min(12.0 * 60 * 60, max(0.0, settings.unloadIdlePagesAfterMinutes * 60))
        guard override != nil || configured > 0 else { return }
        let idleInterval = Motion.savingPower ? min(configured, 10 * 60) : configured
        let wait = max(0, override ?? idleInterval)
        let candidates = lru.sorted { (controllers[$0]?.tab.lastActive ?? .distantFuture) < (controllers[$1]?.tab.lastActive ?? .distantFuture) }
        for id in candidates {
            guard unloadCompletions[id] == nil, let controller = controllers[id],
                  now.timeIntervalSince(controller.tab.lastActive) >= wait, canUnloadIdle(controller) else { continue }

            // Sound, form state, calls, and loads are represented in PageState. This also
            // protects muted video, WebKit PiP, and audio elements WebKit doesn't report as audible.
            guard let mediaActive = try? await controller.page.evaluate("""
                return Boolean(document.pictureInPictureElement)
                    || [...document.querySelectorAll('video, audio')].some(media =>
                        (!media.paused && !media.ended)
                        || media.webkitPresentationMode === 'picture-in-picture');
                """, inWorld: "ark.idle-page-check") as? Bool, !mediaActive else { continue }

            guard controllers[id] === controller, unloadCompletions[id] == nil,
                  now.timeIntervalSince(controller.tab.lastActive) >= wait, canUnloadIdle(controller) else { continue }
            idleUnloads.insert(id)
            unload(id) { [weak self] in self?.idleUnloads.remove(id) }
        }
    }

    /// The window that lists a Today tab: the one it belongs to, or the oldest window when that
    /// one isn't open (or the tab predates per-window tabs). Pinned and favourite tabs show in every window.
    func owner(of tab: BrowserTab) -> Browser? {
        if let key = tab.windowKey, let w = windowsByAge.first(where: { $0.windowKey == key }) { return w }
        return windowsByAge.first { !$0.isPrivateWindow && !$0.isStandaloneWindow }
            ?? windowsByAge.first { !$0.isPrivateWindow }
    }

    /// Whether a tab belongs to another window that's open right now.
    func isOwnedElsewhere(_ tab: BrowserTab, than window: Browser) -> Bool {
        guard !tab.isPinned, tab.favoriteID == nil, let key = tab.windowKey, key != window.windowKey else { return false }
        return windowsByAge.contains { $0.windowKey == key }
    }

    /// Enabling first joins every existing window; disabling leaves its copies independent.
    func setTabMirroringEnabled(_ enabled: Bool) {
        guard tabMirroringEnabled != enabled else { return }
        tabMirroringEnabled = enabled
        tabMirrorCoordinator.reset()
        if enabled {
            for window in windowsByAge {
                for space in regularSpaces { joinTabMirroring(in: space, for: window) }
            }
        } else {
            for space in regularSpaces { for tab in space.today { tab.mirroredTabID = nil } }
            scheduleSave()
        }
    }

    /// Changes must be published from their owner, not whichever window is currently focused.
    func tabMirroringDidChange(in space: Space, from window: Browser?) {
        guard tabMirroringEnabled, !space.isPrivate, let window, !window.isStandaloneWindow else { return }
        if !tabMirrorCoordinator.hasJoined(window: window.windowKey, space: space.id) {
            joinTabMirroring(in: space, for: window)
            for other in windowsByAge where other !== window { joinTabMirroring(in: space, for: other) }
            return
        }
        publishTabMirroring(in: space, from: window)
    }

    func tabMirroringDidChange(_ tab: BrowserTab) {
        guard let space = space(containing: tab) else { return }
        tabMirroringDidChange(in: space, from: owner(of: tab))
    }

    /// Catch up when a previously visible copy is selected again after its peer navigated.
    func catchUpMirroredTab(_ tab: BrowserTab) {
        guard tabMirroringEnabled, !tab.isPrivate, !tab.isPinned, tab.favoriteID == nil,
              let id = tab.mirroredTabID, let space = space(containing: tab),
              let definition = tabMirrorCoordinator.row(in: space.id)?.tabs.first(where: { $0.id == id }),
              definition.url != tab.url else { return }
        resetBrowsingSession(of: tab)
        tab.url = definition.url
        tab.title = definition.title
    }

    /// On window close, discard duplicate instances but preserve a tab if it has no surviving copy.
    private func detachMirroredTabs(of window: Browser) {
        guard let survivor = windowsByAge.first(where: { !$0.isPrivateWindow }) else { return }
        for space in regularSpaces {
            let owned = space.today.filter { $0.windowKey == window.windowKey && !$0.isPrivate && $0.mirroredTabID != nil }
            let otherIDs = Set(space.today.compactMap { tab -> UUID? in
                guard tab.windowKey != window.windowKey, let key = tab.windowKey,
                      windowsByAge.contains(where: { $0.windowKey == key }), !tab.isPrivate else { return nil }
                return tab.mirroredTabID
            })
            for tab in owned {
                if let id = tab.mirroredTabID, otherIDs.contains(id) {
                    space.today.removeAll { $0.id == tab.id }
                    unload(tab.id)
                    sleepingScrollStates[tab.id] = nil
                    if space.selectedTabID == tab.id { space.selectedTabID = nil }
                } else {
                    tab.windowKey = survivor.windowKey
                }
            }
        }
    }

    /// Produces this window's ordinary web tabs, assigning identities only to eligible tabs.
    private func mirrorDefinitions(in space: Space, for window: Browser) -> [MirroredTabDefinition] {
        space.today.compactMap { tab in
            guard tab.windowKey == window.windowKey, !tab.isPrivate, !tab.isPinned,
                  tab.favoriteID == nil, let url = tab.url,
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            let id = tab.mirroredTabID ?? UUID()
            tab.mirroredTabID = id
            return MirroredTabDefinition(id: id, url: url, title: tab.title,
                                         customTitle: tab.customTitle, group: tab.todayGroup, customIcon: tab.customIcon)
        }
    }

    /// Join and publish are separate so a new empty window cannot close other windows' tabs.
    func joinTabMirroring(in space: Space, for window: Browser) {
        guard !window.isPrivateWindow, !window.isStandaloneWindow, !space.isPrivate, windowsByAge.contains(where: { $0 === window }),
              let row = tabMirrorCoordinator.join(window: window.windowKey, space: space.id,
                                                   tabs: mirrorDefinitions(in: space, for: window)) else { return }
        applyMirroredRow(row, in: space)
        scheduleSave()
    }

    func publishTabMirroring(in space: Space, from window: Browser) {
        guard !window.isStandaloneWindow, !space.isPrivate, windowsByAge.contains(where: { $0 === window }),
              tabMirrorCoordinator.hasJoined(window: window.windowKey, space: space.id),
              let row = tabMirrorCoordinator.publish(window: window.windowKey, space: space.id,
                                                      tabs: mirrorDefinitions(in: space, for: window)) else { return }
        applyMirroredRow(row, in: space, except: window)
    }

    private func applyMirroredRow(_ row: TabMirrorCoordinator.Row, in space: Space, except source: Browser? = nil) {
        var changed = false
        for window in windowsByAge where window !== source
            && tabMirrorCoordinator.hasJoined(window: window.windowKey, space: space.id) {
            changed = reconcileMirroredTabs(in: space, for: window, shared: row.tabs, known: row.known) || changed
        }
        if changed { scheduleSave() }
    }

    /// Applies a shared row to one window only. Local-only rows and other windows' tabs stay put.
    /// Callers are responsible for publishing changes and persisting the resulting snapshot.
    @discardableResult
    func reconcileMirroredTabs(in space: Space, for window: Browser,
                               shared: [MirroredTabDefinition], known: Set<UUID>) -> Bool {
        guard !space.isPrivate, windowsByAge.contains(where: { $0 === window }),
              Set(shared.map(\.id)).count == shared.count else { return false }
        let local = space.today.filter { $0.windowKey == window.windowKey && $0.favoriteID == nil }
        let oldIDs = Set(local.map(\.id))
        let localMirrorIDs: [UUID?] = local.map { tab in
            guard !tab.isPrivate, !tab.isPinned, let url = tab.url,
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            return tab.mirroredTabID
        }
        let plan = TabMirrorPlan.reconcile(local: localMirrorIDs, shared: shared.map(\.id), known: known)
        let definitions = Dictionary(uniqueKeysWithValues: shared.map { ($0.id, $0) })
        var changed = !plan.removed.isEmpty
        let visible = Set(windows.flatMap(\.visibleTabIDs))
        let row: [BrowserTab] = plan.order.map { position in
            switch position {
            case .existing(let index):
                let tab = local[index]
                guard let id = localMirrorIDs[index], let definition = definitions[id] else { return tab }
                if tab.customTitle != definition.customTitle { tab.customTitle = definition.customTitle; changed = true }
                if tab.customIcon != definition.customIcon { tab.customIcon = definition.customIcon; changed = true }
                if tab.todayGroup != definition.group { tab.todayGroup = definition.group; changed = true }
                // Never navigate a page a user is actively looking at on another window's behalf.
                if !visible.contains(tab.id), tab.url != definition.url {
                    resetBrowsingSession(of: tab)
                    tab.url = definition.url
                    tab.title = definition.title
                    changed = true
                }
                return tab
            case .create(let index):
                let definition = shared[index]
                let tab = BrowserTab(url: definition.url, title: definition.title)
                tab.windowKey = window.windowKey
                tab.mirroredTabID = definition.id
                tab.customTitle = definition.customTitle
                tab.customIcon = definition.customIcon
                tab.todayGroup = definition.group
                changed = true
                return tab
            }
        }
        if local.map(\.id) != row.map(\.id) { changed = true }
        guard changed else { return false }
        for index in plan.removed {
            let tab = local[index]
            window.moveOff(tab, in: space, closing: true)
            for w in windows { w.closeGlanceIfSource(tab.id); w.cancelPrompts(for: tab.id) }
            unload(tab.id)
            sleepingScrollStates[tab.id] = nil
            if space.selectedTabID == tab.id { space.selectedTabID = nil }
        }
        // Substitute only this window's slots. Extra rows follow its last slot, or append when empty.
        var merged: [BrowserTab] = []
        var next = 0
        let lastLocal = space.today.lastIndex { oldIDs.contains($0.id) }
        for (index, tab) in space.today.enumerated() {
            if oldIDs.contains(tab.id) {
                if next < row.count { merged.append(row[next]); next += 1 }
                if index == lastLocal {
                    merged.append(contentsOf: row.dropFirst(next))
                    next = row.count
                }
            } else {
                merged.append(tab)
            }
        }
        if lastLocal == nil { merged.append(contentsOf: row) }
        space.today = merged
        return true
    }

    /// A closed window's Today tabs go to the archive (private ones just close).
    @discardableResult
    private func archiveTabs(of window: Browser) -> Int {
        var count = 0
        for space in spaces {
            let leaving = space.today.filter { $0.favoriteID == nil && $0.windowKey == window.windowKey }
            guard !leaving.isEmpty else { continue }
            for tab in leaving where tab.isPrivate { close(tab) }
            let kept = leaving.filter { !$0.isPrivate }
            space.today.removeAll { t in kept.contains { $0.id == t.id } }
            if let id = space.selectedTabID, kept.contains(where: { $0.id == id }) { space.selectedTabID = nil }
            for tab in kept { unload(tab.id) }
            recordArchived(kept, spaceID: space.id, profileID: space.websiteProfileID)
            count += kept.count
        }
        return count
    }

    /// The window someone's using, for things that arrive from outside (links, downloads).
    var activeWindow: Browser? {
        windows.first { $0.nsWindow?.isKeyWindow == true } ?? windows.first
    }

    func markActive(_ window: Browser) {
        guard windows.first !== window else { return }
        register(window)
    }

    /// The window showing a tab right now, if any. A tab is on screen in one window at most.
    func window(showing tab: BrowserTab) -> Browser? {
        windows.first { $0.isShowing(tab.id) }
    }

    /// Opens a window through SwiftUI. Set by the first window that appears.
    @ObservationIgnored var openWindowAction: (() -> Void)?
    /// Opens (or brings forward) the Settings window. Set by the first browser window.
    @ObservationIgnored var openSettingsAction: (() -> Void)?
    @ObservationIgnored var openSignInReviewAction: (() -> Void)?

    // An explicit request also exits a filtered search when the same pane is already selected.
    var requestedSettingsPane: String?

    /// Opens Settings, on a given pane ("spaces", "agents"…) if asked.
    func openSettings(pane: String? = nil) {
        if let pane { requestedSettingsPane = pane }
        openSettingsAction?()
        NSApp.activate()
    }
    @ObservationIgnored private var windowRequests: [WindowRequest] = []
    @ObservationIgnored var linkWindows: [UUID: LinkPreviewWindow] = [:]
    var needsFirstWindow: Bool { openWindowAction == nil && !windowRequests.isEmpty }

    func requestFirstWindowIfNeeded() {
        guard needsFirstWindow, !firstWindowReopenRequested else { return }
        firstWindowReopenRequested = true
        AppDelegate.askForFirstWindow()
        // If macOS could not create a window, a later request may retry.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.firstWindowReopenRequested = false
        }
    }

    /// Opens a new window, showing `request` (or a new-tab command bar).
    func openWindow(_ request: WindowRequest? = nil) {
        if let request { windowRequests.append(request) }
        openWindowAction?()
    }

    /// What the window being made should show first.
    func takeWindowRequest() -> WindowRequest? {
        windowRequests.isEmpty ? nil : windowRequests.removeFirst()
    }

    /// Links queued while there was no window belong in the first browser window together.
    func takeQueuedExternalLinks() -> [(url: URL, spaceID: UUID)] {
        var links: [(url: URL, spaceID: UUID)] = []
        windowRequests.removeAll { request in
            guard case let .externalLink(url, spaceID) = request else { return false }
            links.append((url, spaceID))
            return true
        }
        return links
    }

    /// A link from another app, in the window in use, or a new one when none is open.
    func openExternal(_ url: URL, sourceApp: String? = nil, inLinkWindow: Bool = Preferences.externalLinksInPreview) {
        let route = SpaceRouter.shared.externalSpace(for: url, sourceApp: sourceApp, in: regularSpaces)
        let opensPreview = inLinkWindow && LinkPreviewWindow.supports(url)
        let launchSpace = windows.isEmpty && !opensPreview ? regularSpaces.first { $0.id == launchSpaceID } : nil
        let target = route ?? defaultExternalLinkDestination(fallback: launchSpace)
        if route == nil, Preferences.externalLinksFindExistingTab, url.host() != nil,
           ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            let profile = browsingProfile(in: target)
            if let preview = linkWindows.values.first(where: {
                !$0.tab.isPrivate && $0.profile == profile && Self.sameExternalPage(url, $0.tab.url)
            }) {
                preview.showWindow(nil)
                activateForIncomingLink()
                return
            }
            for window in windows {
                guard !window.isPrivateWindow, browsingProfile(in: window.currentSpace) == profile,
                      let tab = window.currentSpace.allTabs.first(where: {
                          window.lists($0) && !$0.isPrivate && Self.sameExternalPage(url, $0.url)
                      }) else { continue }
                window.select(tab)
                window.nsWindow?.makeKeyAndOrderFront(nil)
                activateForIncomingLink()
                return
            }
        }
        if route == nil, UserDefaults.standard.bool(forKey: Preferences.askExternalLinkSpaceKey),
           ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host() != nil,
           externalLinkChooser.eligibleSpaces.count > 1 {
            externalLinkChooser.enqueue(url: url, sourceApp: sourceApp, inLinkWindow: opensPreview, suggested: target.id)
            return
        }
        deliverExternal(url, to: target, inLinkWindow: opensPreview)
    }

    func deliverExternal(_ url: URL, to target: Space, inLinkWindow: Bool) {
        let window = windows.first { !$0.currentSpace.isPrivate }
        if inLinkWindow {
            showLinkPreview(url, destination: target)
            return
        }
        if let window {
            window.commandBar = nil
            window.newTab(url: url, in: target, source: .link)
            window.nsWindow?.makeKeyAndOrderFront(nil)
            activateForIncomingLink()
        } else {
            openWindow(.externalLink(url, spaceID: target.id))
            requestFirstWindowIfNeeded()
        }
    }

    /// Search's incoming-link behavior compares the complete address, ignoring only trailing slashes.
    private static func sameExternalPage(_ one: URL, _ other: URL?) -> Bool {
        guard var other = other?.absoluteString else { return false }
        var one = one.absoluteString
        while one.hasSuffix("/") { one.removeLast() }
        while other.hasSuffix("/") { other.removeLast() }
        return one == other
    }

    func linkWindowHandler(_ kind: LinkWindowKind, in space: Space, from parent: LinkPreviewWindow? = nil) -> ((URL) -> Void)? {
        if space.isPrivate && kind == .compact { return nil }
        return { url in
            guard LinkPreviewWindow.supports(url) else { return }
            switch kind {
            case .compact: self.showLinkPreview(url, from: parent, destination: space)
            case .browser: self.openWindow(space.isPrivate ? .privateTab(url) : .externalLink(url, spaceID: space.id))
            }
        }
    }

    @discardableResult
    func showLinkPreview(_ url: URL?, popup: (any EnginePage)? = nil, from parent: LinkPreviewWindow? = nil,
                         destination: Space? = nil, requestedSize: NSSize? = nil) -> LinkPreviewWindow {
        let target = destination ?? SpaceRouter.shared.externalSpace(for: url, sourceApp: nil, in: regularSpaces)
            ?? defaultExternalLinkDestination()
        let preview = LinkPreviewWindow(url: url, library: self, popup: popup, parent: parent,
                                        target: target, requestedSize: requestedSize)
        linkWindows[preview.tab.id] = preview
        preview.showWindow(nil)
        activateForIncomingLink()
        return preview
    }

    /// An external link can arrive while another app is frontmost. On macOS
    /// 14+, retry activation only if the normal request did not bring Ark up.
    private func activateForIncomingLink() {
        if #available(macOS 14, *) {
            NSApp.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                guard !NSApp.isActive else { return }
                NSApp.activate(ignoringOtherApps: true)
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func defaultExternalLinkDestination(fallback: Space? = nil) -> Space {
        regularSpaces.first { $0.id == settings.externalLinksSpaceID }
            ?? windows.first { !$0.isPrivateWindow }?.currentSpace
            ?? fallback ?? regularSpaces[0]
    }

    func linkPreviewDestination(_ id: UUID, isPrivate: Bool) -> Space? {
        if isPrivate { return privateSpace }
        if let original = regularSpaces.first(where: { $0.id == id }) { return original }
        let eligible = externalLinkChooser.eligibleSpaces
        return eligible.first { $0.id == activeWindow?.currentSpace.id } ?? eligible.first
    }

    func keepLinkPreview(_ controller: TabController, destination: UUID, profile: BrowsingProfile) {
        let source = controller.tab
        guard let target = linkPreviewDestination(destination, isPrivate: source.isPrivate)
                ?? (source.isPrivate ? openPrivateSpace() : nil) else {
            controller.page.close()
            return
        }
        let window = windows.first { $0.currentSpace.id == target.id }
            ?? windows.first { $0.currentSpace.isPrivate == target.isPrivate }
        let sameProfile = browsingProfile(in: target) == profile
        let tab = sameProfile ? source : BrowserTab(url: source.url, isPrivate: target.isPrivate)
        tab.windowKey = window?.windowKey
        target.today.insert(tab, at: 0)
        if sameProfile { adopt(controller) } else { controller.page.close() }
        if let window {
            window.commandBar = nil
            window.select(tab)
            window.nsWindow?.makeKeyAndOrderFront(nil)
        } else {
            openWindow(.tab(tab))
            requestFirstWindowIfNeeded()
        }
        scheduleSave()
    }

    func window(for nsWindow: NSWindow?) -> Browser? {
        guard let nsWindow else { return nil }
        return windows.first { $0.nsWindow === nsWindow }
    }

    // MARK: Lookup

    var regularSpaces: [Space] { spaces.filter { !$0.isPrivate } }
    var privateSpace: Space? { spaces.first { $0.isPrivate } }
    var allTabs: [BrowserTab] { spaces.flatMap(\.allTabs) }

    func isUnloading(_ tabID: UUID) -> Bool { unloadCompletions[tabID] != nil }

    func space(containing tab: BrowserTab) -> Space? {
        spaces.first { $0.tab(id: tab.id) != nil }
    }

    func tab(id: UUID) -> BrowserTab? {
        for space in spaces {
            if let tab = space.tab(id: id) { return tab }
        }
        return nil
    }

    // MARK: Pages

    func browsingProfile(in space: Space?) -> BrowsingProfile {
        if space?.isPrivate == true { return .ephemeral }
        return space?.websiteProfileID.map(BrowsingProfile.named) ?? .standard
    }

    func websiteProfileName(for space: Space) -> String? {
        guard let profileID = space.websiteProfileID else { return nil }
        return settings.websiteProfiles.first { $0.id == profileID }?.name
    }

    func browsingProfile(for tab: BrowserTab) -> BrowsingProfile {
        tab.isPrivate ? .ephemeral : browsingProfile(in: space(containing: tab))
    }

    func assignWebsiteProfile(_ id: UUID?, to space: Space) {
        guard !space.isPrivate, space.id != Preferences.agentSpaceID, space.websiteProfileID != id,
              id.map({ id in settings.websiteProfiles.contains { $0.id == id } }) ?? true else { return }
        for window in windows { window.closedPeeks.removeAll { $0.spaceID == space.id } }
        for tab in space.allTabs {
            detachFavoritePage(tab)
            resetBrowsingSession(of: tab)
        }
        for window in windows where window.selectedSpaceID == space.id {
            window.closeGlance()
            window.reader = nil
            window.commandBar = nil
        }
        space.clearGitHubFoldersForProfileChange()
        space.websiteProfileID = id
        pageSwaps += 1
        scheduleSave()
    }

    func renameWebsiteProfile(_ id: UUID, to name: String) {
        guard let index = settings.websiteProfiles.firstIndex(where: { $0.id == id }) else { return }
        var profile = settings.websiteProfiles[index]
        guard profile.rename(to: name) else { return }
        settings.websiteProfiles[index] = profile
        scheduleSave()
    }

    /// Reorder named profiles without changing their Space assignments or storage.
    func moveWebsiteProfile(_ id: UUID, by offset: Int) {
        guard offset == -1 || offset == 1,
              let index = settings.websiteProfiles.firstIndex(where: { $0.id == id }) else { return }
        let destination = index + offset
        guard settings.websiteProfiles.indices.contains(destination) else { return }
        settings.websiteProfiles.swapAt(index, destination)
        scheduleSave()
    }

    func deleteWebsiteProfile(_ id: UUID) async {
        guard settings.websiteProfiles.contains(where: { $0.id == id }) else { return }
        let affectedSpaces = regularSpaces.filter { $0.websiteProfileID == id }
        let affectedTabs = affectedSpaces.flatMap(\.allTabs)
        for space in affectedSpaces {
            assignWebsiteProfile(nil, to: space)
        }
        for tab in affectedTabs { await unloadAndWait(tab.id) }
        for tab in affectedTabs {
            tab.interactionState = nil
            tab.websiteSessionProfileID = nil
        }
        for item in downloads where item.profileID == id && item.status != .finished {
            item.cancel()
            item.retryHandler = nil
        }
        trash.remove(Set(trash.items(for: id).map(\.id)), profile: id)
        archive.removeAll { $0.websiteSessionProfileID == id }
        if archivedSpaces.contains(where: { $0.profileID == id }) {
            setArchivedSpaces(archivedSpaces.filter { $0.profileID != id })
        }
        recentlyClosed.removeAll { $0.websiteSessionProfileID == id }
        let remainingClosed = Set(recentlyClosed.map(\.id))
        recentlyClosedPositions = recentlyClosedPositions.filter { remainingClosed.contains($0.key) }
        recentlyClosedAt = recentlyClosedAt.filter { remainingClosed.contains($0.key) }
        var previousBatch: UUID?
        recentlyClosedStepCount = 0
        for tab in recentlyClosed {
            let batch = recentlyClosedPositions[tab.id]?.batchID
            if batch == nil || batch != previousBatch { recentlyClosedStepCount += 1 }
            previousBatch = batch
        }
        favoritesByProfile.removeValue(forKey: FavoriteProfileKey.key(for: id))
        newTabTilesByProfile.removeValue(forKey: FavoriteProfileKey.key(for: id))
        settings.websiteProfiles.removeAll { $0.id == id }
        await engine.deleteWebsiteDataStore(for: .named(id))
        await profileHistory.deleteProfile(id)
        scheduleSave()
    }

    private func detachFavoritePage(_ tab: BrowserTab) {
        guard tab.favoriteID != nil else { return }
        tab.windowKey = (window(showing: tab) ?? owner(of: tab) ?? activeWindow)?.windowKey ?? tab.windowKey
        tab.favoriteID = nil
    }

    private func prepareFavoriteMove(_ tab: BrowserTab, from source: Space, to destination: Space) {
        guard source.id != destination.id, let favoriteID = tab.favoriteID else { return }
        if source.websiteProfileID != destination.websiteProfileID ||
            destination.allTabs.contains(where: { $0.favoriteID == favoriteID }) {
            detachFavoritePage(tab)
        }
    }

    private func resetBrowsingSession(of tab: BrowserTab) {
        for window in windows { window.cancelPrompts(for: tab.id) }
        controllers[tab.id]?.discardInnerScrollState()
        sleepingScrollStates[tab.id] = nil
        // Profile changes must never keep presenting the old WebView after its asynchronous
        // PiP/session cleanup completes. The immediate page swap handles the common case;
        // this second one makes the view resolve the newly configured controller afterwards.
        unload(tab.id) { [weak self, weak tab] in
            // `finishUnload` snapshots the former WebView just before it closes. It may have
            // written the old profile ID back while this reset was waiting for PiP cleanup.
            tab?.interactionState = nil
            tab?.websiteSessionProfileID = nil
            self?.pageSwaps += 1
        }
        tab.interactionState = nil
        tab.websiteSessionProfileID = nil
        tab.loadError = nil
    }

    /// The live page for a tab, made (and restored) on first use.
    func controller(for tab: BrowserTab) -> TabController {
        _ = pageSwaps
        touch(tab.id)
        if let c = controllers[tab.id] { return c }
        let native = SiteDetailsPage.site(for: tab.url) != nil || ArkInfoPage(tab.url) != nil
            || BrowsingHistoryPage.matches(tab.url) || PageSourceView.matches(tab.url)
            || Welcome.isWelcome(tab.url) || LibraryPage.isLibrary(tab.url) || tab.url == DownloadsPresentation.tabURL
        let pageEngine = native ? engine : engine(for: tab, url: tab.url)
        if tab.websiteSessionProfileID != space(containing: tab)?.websiteProfileID {
            tab.interactionState = nil
        }
        let c = TabController(tab: tab, library: self, engineID: pageEngine.info.id,
                              usesExtensionConfiguration: tab.url?.scheme == "webkit-extension") { delegate in
            pageEngine.makePage(options: PageOptions(profile: browsingProfile(for: tab),
                                                 // The welcome tab is native; its page starts blank.
                                                 url: native ? nil : tab.url,
                                                 sessionState: tab.interactionState),
                            delegate: delegate)
        }
        if let state = sleepingScrollStates[tab.id] { c.restoreInnerScroll(state) }
        controllers[tab.id] = c
        tab.hasLiveMacPage = true
        evictIfNeeded(keeping: tab.id)
        return c
    }

    func existingController(for tab: BrowserTab) -> TabController? { controllers[tab.id] }

    func canChangeAudioMute(for tab: BrowserTab) -> Bool {
        guard tab.isAudioMuted || tab.isPlayingAudio else { return false }
        return existingController(for: tab)?.canMuteAudio ?? tab.isAudioMuted
    }

    func setAudioMuted(_ muted: Bool, for tab: BrowserTab) {
        guard tab.isAudioMuted != muted, canChangeAudioMute(for: tab) else { return }
        if let controller = existingController(for: tab) {
            controller.setAudioMuted(muted)
        } else {
            tab.isAudioMuted = false
        }
    }

    func discardSleepingScrollState(for tabID: UUID) {
        sleepingScrollStates[tabID] = nil
    }

    func cleanedNavigationURL(_ url: URL, isPrivate: Bool) -> URL? {
        settings.cleanedNavigationURL(url, isPrivate: isPrivate)
    }

    func engine(for tab: BrowserTab, url: URL?) -> any BrowserEngine {
        if case .named = browsingProfile(for: tab) { return engine }
        return engineChooser?(tab, url) ?? engine
    }

    /// Whether going to `url` means the tab's page has to move to another engine.
    func needsEngineSwap(_ controller: TabController, to url: URL) -> Bool {
        // Extension pages use their extension's WebKit configuration. A typed web address
        // must replace that page with the normal profile configuration in the same tab.
        if (controller.usesExtensionConfiguration || controller.page.state.url?.scheme == "webkit-extension"),
           ["http", "https"].contains(url.scheme?.lowercased() ?? "") { return true }
        return engine(for: controller.tab, url: url).info.id != controller.engineID
    }

    /// Moves a tab's page to the engine `url` belongs on, and loads `url` there. The old page goes.
    func swapEngine(of tab: BrowserTab, to url: URL, source: Frecency.VisitSource = .link, rememberTypedAddress: Bool = false,
                    guessedAddress: Bool = false) {
        guard let original = controllers[tab.id] else { return }
        let generation = original.navigationGeneration
        let target = engine(for: tab, url: url)
        videoPictureInPicture.beforeTabUnload(tab.id) { [weak self] in
            guard let self else { return }
            self.videoMiniPlayer.beforeTabUnload(tab.id) {
                guard self.space(containing: tab) != nil, self.controllers[tab.id] === original,
                      original.navigationGeneration == generation else { return }
                self.finishEngineSwap(of: tab, to: url, using: target, source: source, rememberTypedAddress: rememberTypedAddress,
                                      guessedAddress: guessedAddress)
            }
        }
    }

    private func finishEngineSwap(of tab: BrowserTab, to url: URL, using target: any BrowserEngine,
                                  source: Frecency.VisitSource, rememberTypedAddress: Bool, guessedAddress: Bool) {
        if let old = controllers[tab.id] {
            old.cancelPendingDNSRetry()
            old.page.close()
            controllers[tab.id] = nil
            tab.call = nil
        }
        tab.interactionState = nil
        let c = TabController(tab: tab, library: self, engineID: target.info.id) { delegate in
            target.makePage(options: PageOptions(profile: browsingProfile(for: tab)), delegate: delegate)
        }
        controllers[tab.id] = c
        tab.hasLiveMacPage = true
        touch(tab.id)
        c.load(url, source: source, rememberTypedAddress: rememberTypedAddress, guessedAddress: guessedAddress)
        pageSwaps += 1
    }

    private func adopt(_ controller: TabController) {
        controllers[controller.tab.id] = controller
        controller.tab.hasLiveMacPage = true
        touch(controller.tab.id)
        evictIfNeeded(keeping: controller.tab.id)
    }

    private func touch(_ id: UUID) {
        lru.removeAll { $0 == id }
        lru.append(id)
    }

    /// Unloads the least recently used pages past `capacity`. Never one on screen, and never one
    /// that's busy: a call, music or a half-written message would be lost, so those stay loaded
    /// even if that means more than `capacity` live pages for a while.
    private func evictIfNeeded(keeping id: UUID) {
        let excess = lru.count - capacity
        guard excess > 0 else { return }
        var remaining = excess - lru.filter { unloadCompletions[$0] != nil }.count
        guard remaining > 0 else { return }
        let visible = Set(windows.flatMap(\.visibleTabIDs))
        for victim in lru where victim != id && unloadCompletions[victim] == nil {
            guard let controller = controllers[victim], canEvict(controller, visible: visible) else { continue }
            unload(victim, forCapacity: true, then: {})
            remaining -= 1
            if remaining == 0 { break }
        }
    }

    private func canEvict(_ controller: TabController, visible: Set<UUID>) -> Bool {
        let tab = controller.tab
        return !visible.contains(tab.id) && tab.call == nil && videoMiniPlayer.tabID != tab.id
            && !videoPictureInPicture.isFloating(tab.id) && !settings.keepsAwake(tab)
            && !controller.page.state.isPlayingMedia && !agents.isInAgentSpace(tab)
            && !windows.contains(where: { $0.activePrompt?.tabID == tab.id })
            && !controller.page.state.isLoading && !controller.page.state.isBusy && controller.engineID == engine.info.id
    }

    /// Saves a page's back/forward list onto its tab and lets the page go.
    private func unload(_ id: UUID, onlyIfClosed: Bool = false) {
        unload(id, onlyIfClosed: onlyIfClosed, then: {})
    }

    private func unloadAndWait(_ id: UUID) async {
        await withCheckedContinuation { continuation in
            unload(id) { continuation.resume() }
        }
    }

#if DEBUG
    func unloadForDebugCheck(_ id: UUID) async { await unloadAndWait(id) }
#endif

    private func unload(_ id: UUID, forCapacity: Bool = false, onlyIfClosed: Bool = false,
                        then completion: @escaping @MainActor () -> Void) {
        if forCapacity { capacityUnloads.insert(id) } else { capacityUnloads.remove(id) }
        if !onlyIfClosed { closedTabUnloads.remove(id) }
        controllers[id]?.cancelPendingDNSRetry()
        controllers[id]?.closeDocumentPiP()
        if unloadCompletions[id] != nil {
            unloadCompletions[id, default: []].append(completion)
            return
        }
        if onlyIfClosed { closedTabUnloads.insert(id) }
        unloadCompletions[id] = [completion]
        videoPictureInPicture.beforeTabUnload(id) { [weak self] in
            guard let self else { completion(); return }
            self.videoMiniPlayer.beforeTabUnload(id) { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { completion(); return }
                    await self.finishUnload(id)
                    self.closedTabUnloads.remove(id)
                    let wasCapacity = self.capacityUnloads.remove(id) != nil
                    let completions = self.unloadCompletions.removeValue(forKey: id) ?? []
                    completions.forEach { $0() }
                    if wasCapacity, let newest = self.lru.last { self.evictIfNeeded(keeping: newest) }
                }
            }
        }
    }

    private func finishUnload(_ id: UUID) async {
        if let c = controllers[id] {
            if idleUnloads.contains(id), !canUnloadIdle(c) { return }
            guard !closedTabUnloads.contains(id) || space(containing: c.tab) == nil else { return }
            guard !pinnedCloseUnloads.contains(id) || !windows.contains(where: { $0.visibleTabIDs.contains(id) }) else { return }
            let scrollState = await c.captureInnerScroll()
            guard controllers[id] === c else { return }
            // A foreground selection, call or draft can arrive while WebKit
            // is returning the scroll position.
            if idleUnloads.contains(id), !canUnloadIdle(c) { return }
            guard !closedTabUnloads.contains(id) || space(containing: c.tab) == nil else { return }
            guard !pinnedCloseUnloads.contains(id) || !windows.contains(where: { $0.visibleTabIDs.contains(id) }) else { return }
            if capacityUnloads.contains(id) {
                guard lru.count > capacity, lru.last != id,
                      canEvict(c, visible: Set(windows.flatMap(\.visibleTabIDs))) else { return }
            }
            c.freeze()
            if space(containing: c.tab) != nil, let scrollState {
                let openIDs = Set(allTabs.map(\.id))
                sleepingScrollStates = sleepingScrollStates.filter { openIDs.contains($0.key) }
                if sleepingScrollStates[id] == nil, sleepingScrollStates.count >= 64,
                   let oldest = sleepingScrollStates.keys.first {
                    sleepingScrollStates[oldest] = nil
                }
                sleepingScrollStates[id] = scrollState
            } else {
                sleepingScrollStates[id] = nil
            }
            c.page.close()
            c.tab.hasLiveMacPage = false
            c.tab.call = nil
            c.tab.isBackgroundPlaybackPaused = false
            c.tab.isPlayingAudio = false
        }
        controllers[id] = nil
        lru.removeAll { $0 == id }
    }

    // MARK: Opening tabs

    /// A new today tab at the top of a space. Opening into Private makes the Private space.
    @discardableResult
    func insertTab(url: URL?, in space: Space, isPrivate: Bool = false, source: Frecency.VisitSource = .typed,
                   at index: Int = 0, for window: Browser? = nil, deferLoad: Bool = false, promoting glance: GlanceSession? = nil) -> BrowserTab {
        let wantsPrivate = isPrivate || space.isPrivate
        let target = wantsPrivate ? openPrivateSpace() : space
        // vx-bot/NOTE: Extension pages need their context's configuration when the web view is created.
        let extensionURL = url?.scheme == "webkit-extension" ? url : nil
        let tab = BrowserTab(url: deferLoad ? url : extensionURL, isPrivate: wantsPrivate)
        tab.windowKey = (window ?? activeWindow)?.windowKey
        target.today.insert(tab, at: min(index, target.today.count))
        if let url, let glance, glance.loadedURL == url, !glance.page.state.isLoading,
           glance.profile == browsingProfile(for: tab), engine(for: tab, url: url).info.id == engine.info.id,
           cleanedNavigationURL(url, isPrivate: tab.isPrivate) == nil {
            let controller = TabController(tab: tab, library: self) { _ in glance.page }
            adopt(controller)
            controller.registerPromotedPage(url: url, source: source)
        } else {
            glance?.page.close()
            if let url, !deferLoad {
                let controller = controller(for: tab)
                if extensionURL == nil { controller.load(url, source: source) }
            }
        }
        scheduleSave()
        tabMirroringDidChange(in: target, from: window ?? activeWindow)
        return tab
    }

    /// Cmd-click on a link: a new today tab just under the one it came from.
    func openInNewTab(_ url: URL, from opener: BrowserTab, foreground: Bool) {
        let space = space(containing: opener) ?? regularSpaces[0]
        let window = window(showing: opener)
        let owner = window ?? owner(of: opener)
        let immediateAfter = space.today.firstIndex { $0.id == opener.id }.map { $0 + 1 } ?? 0
        let beside = owner?.backgroundLinkInsertionIndex(from: opener, in: space) ?? immediateAfter
        let after = foreground && !Preferences.foregroundLinksBeside ? frontTabIndex(in: space) : beside
        let tab = insertTab(url: url, in: space, isPrivate: opener.isPrivate, source: .link, at: after,
                            for: owner,
                            deferLoad: !foreground && UserDefaults.standard.bool(forKey: Preferences.lazyBackgroundLinksKey))
        if !opener.isPinned { tab.todayGroup = opener.todayGroup }
        tabMirroringDidChange(in: space, from: owner)
        if foreground {
            if Preferences.foregroundLinksBeside { owner?.rememberBackgroundLink(tab, from: opener) }
            window?.select(tab)
        } else {
            owner?.rememberBackgroundLink(tab, from: opener)
            window?.openedBackgroundLink(tab, in: space)
            window?.showToast("Opened in background")
        }
    }

    /// A page opened a window. It becomes a tab beside its opener, in front.
    func openPopup(from opener: BrowserTab, page: any EnginePage, url: URL?, select: Bool = true) -> TabController {
        let space = space(containing: opener) ?? regularSpaces[0]
        let tab = BrowserTab(url: url, isPrivate: opener.isPrivate)
        let window = window(showing: opener) ?? owner(of: opener)
        let beside = window?.backgroundLinkInsertionIndex(from: opener, in: space)
            ?? (space.today.firstIndex { $0.id == opener.id }.map { $0 + 1 } ?? 0)
        let after = Preferences.foregroundLinksBeside ? beside : frontTabIndex(in: space)
        tab.windowKey = window?.windowKey
        if !opener.isPinned { tab.todayGroup = opener.todayGroup }
        space.today.insert(tab, at: after)
        let c = TabController(tab: tab, library: self) { _ in page }
        c.isPageOpenedPopup = true
        adopt(c)
        if Preferences.foregroundLinksBeside { window?.rememberBackgroundLink(tab, from: opener) }
        if select { window?.select(tab) }
        scheduleSave()
        tabMirroringDidChange(in: space, from: window)
        return c
    }

    private func frontTabIndex(in space: Space) -> Int {
        UserDefaults.standard.string(forKey: Preferences.newTabPositionKey) == "bottom" ? space.today.count : 0
    }

    // MARK: Closing

    func approveClose(_ tabs: [BrowserTab]) -> Bool {
        closeGuard.map { tabs.allSatisfy($0) } ?? true
    }

    @discardableResult
    func close(_ tab: BrowserTab, batchID: UUID? = nil, sidebarSplit: TabSplit? = nil, archiveOnClose: Bool = false) -> Bool {
        guard approveClose([tab]) else { return false }
        closeAfterApproval(tab, batchID: batchID, sidebarSplit: sidebarSplit, archiveOnClose: archiveOnClose)
        return true
    }

    /// Only a deletion enters Trash. Moving a pin into Today and unloading a page
    /// leave its content accessible and must not create a second recovery path.
    func trashPinnedItem(_ pins: [BrowserTab]) {
        guard let first = pins.first, let space = space(containing: first),
              pins.allSatisfy({ $0.isPinned && !$0.isPrivate && $0.favoriteID == nil && self.space(containing: $0) === space }),
              closeGuard.map({ pins.allSatisfy($0) }) ?? true else { return }
        deleteBookmarks(pins, in: space)
    }

    func deletePinFolder(_ id: UUID, in space: Space) {
        guard !space.isPrivate, spaces.contains(where: { $0 === space }) else { return }
        let ids = space.pinFolderTreeIDs(id)
        let tabs = space.pinned.filter { $0.pinFolderID.map(ids.contains) == true }
        if let closeGuard, !tabs.allSatisfy(closeGuard) { return }
        deleteBookmarks(tabs, in: space, folderID: id)
    }

    private func deleteBookmarks(_ tabs: [BrowserTab], in space: Space, folderID: UUID? = nil) {
        guard saveDeletedBookmarks(tabs, in: space, folderID: folderID) else {
            activeWindow?.showToast("Couldn’t move bookmarks to Trash")
            return
        }
        for tab in tabs {
            togglePinned(tab)
            closeAfterApproval(tab, batchID: nil, sidebarSplit: nil, archiveOnClose: false, remember: false)
        }
        if let folderID { space.removeEmptyPinFolderTree(folderID) }
        scheduleSave()
    }

    /// Call only for tabs that already passed the close guard, individually or as a batch.
    func closeAfterApproval(_ tab: BrowserTab, batchID: UUID?, sidebarSplit: TabSplit?, archiveOnClose: Bool, remember: Bool = true) {
        guard let space = space(containing: tab) else { return }
        let mirrorOwner = owner(of: tab)
        for w in windows { w.closeGlanceIfSource(tab.id) }
        for w in windows { w.cancelPrompts(for: tab.id) }
        if remember, !space.isPrivate, !tab.isPrivate, !tab.isPinned, tab.url != nil || sidebarSplit != nil {
            tab.websiteSessionProfileID = space.websiteProfileID
            controllers[tab.id]?.freeze()
            let previousBatch = recentlyClosed.last.flatMap { recentlyClosedPositions[$0.id]?.batchID }
            if batchID == nil || batchID != previousBatch { recentlyClosedStepCount += 1 }
            recentlyClosedPositions[tab.id] = (space.id, space.today.firstIndex { $0.id == tab.id } ?? space.today.count, batchID, sidebarSplit)
            recentlyClosedAt[tab.id] = .now
            recentlyClosed.append(tab)
            if recentlyClosedStepCount > 30, let oldest = recentlyClosed.first {
                let oldestBatch = recentlyClosedPositions[oldest.id]?.batchID
                let count = oldestBatch.map { batch in
                    recentlyClosed.prefix { recentlyClosedPositions[$0.id]?.batchID == batch }.count
                } ?? 1
                for removed in recentlyClosed.prefix(count) { recentlyClosedPositions[removed.id] = nil; recentlyClosedAt[removed.id] = nil }
                recentlyClosed.removeFirst(count)
                recentlyClosedStepCount -= 1
            }
        }
        if tab.isPrivate {
            privateSiteShapes[tab.id] = nil
            let prefix = "\(tab.id.uuidString):"
            privateReloadWithoutCacheSites = privateReloadWithoutCacheSites.filter { !$0.hasPrefix(prefix) }
            privateDeveloperModeSites = privateDeveloperModeSites.filter { !$0.key.hasPrefix(prefix) }
        }
        let index = space.today.firstIndex { $0.id == tab.id }
        // Windows showing it move on first, while it's still in the list to measure from.
        for window in windows {
            if tab.isPinned, let sidebarSplit {
                window.moveOffPinnedGroup(sidebarSplit, in: space)
            } else {
                window.moveOff(tab, in: space, closing: true)
            }
        }
        // A pinned split closes once per pane. Avoid invalidating Today for each pin.
        if index != nil { space.today.removeAll { $0.id == tab.id } }
        if archiveOnClose, index != nil, !space.isPrivate {
            recordArchived([tab], spaceID: space.id, profileID: space.websiteProfileID)
        }
        sleepingScrollStates[tab.id] = nil
        if space.selectedTabID == tab.id { space.selectedTabID = nil }
        if index == nil, tab.isPinned {
            // Keep the pin and its identity, but let the live page finish unloading before
            // replacing its session. Do not overwrite a page reopened or navigated meanwhile.
            let tabID = tab.id
            let home = tab.canReturnToPinnedPage ? tab.pinnedHomeURL : nil
            let closedURL = tab.url
            pinnedCloseUnloads.insert(tabID)
            unload(tab.id, then: { [weak self, weak tab] in
                guard let self else { return }
                defer { self.pinnedCloseUnloads.remove(tabID) }
                guard let tab, let home, tab.isPinned, tab.pinnedHomeURL == home,
                      tab.url == closedURL, self.space(containing: tab) != nil,
                      !self.windows.contains(where: { $0.visibleTabIDs.contains(tab.id) }),
                      self.controllers[tab.id] == nil else { return }
                tab.url = home
                tab.title = ""
                tab.interactionState = nil
                self.sleepingScrollStates[tab.id] = nil
                self.scheduleSave()
            })
        } else {
            unload(tab.id, onlyIfClosed: !tab.isPinned)
        }
        if tab.isPrivate, !Preferences.keepWindowScope.includes(isPrivate: true), let owner = windows.first(where: { $0.isPrivateWindow && $0.windowKey == tab.windowKey }),
           !space.today.contains(where: { $0.windowKey == owner.windowKey }) { owner.closePrivateWindow() }
        if tab.isPrivate, privateSpace?.allTabs.isEmpty == true {
            let keepWindows = Preferences.keepWindowScope.includes(isPrivate: true) && windows.contains { $0.isPrivateWindow }
            closePrivateSpace(keepingEmptyWindows: keepWindows)
        }
        scheduleSave()
        tabMirroringDidChange(in: space, from: mirrorOwner)
    }

    func popRecentlyClosed() -> (tabs: [(tab: BrowserTab, spaceID: UUID?, index: Int?, split: TabSplit?)], isBatch: Bool)? {
        guard let latest = recentlyClosed.last else { return nil }
        let placement = recentlyClosedPositions[latest.id]
        let batch = placement?.batchID
        var restored: [(tab: BrowserTab, spaceID: UUID?, index: Int?, split: TabSplit?)] = []
        while let next = recentlyClosed.last {
            if !restored.isEmpty, batch == nil || recentlyClosedPositions[next.id]?.batchID != batch { break }
            let tab = recentlyClosed.removeLast()
            let position = recentlyClosedPositions.removeValue(forKey: tab.id)
            recentlyClosedAt[tab.id] = nil
            restored.append((tab, position?.spaceID, position?.index, position?.split))
        }
        recentlyClosedStepCount -= 1
        let ids = Set(restored.map { $0.tab.id })
        archive.removeAll { ids.contains($0.id) }
        for entry in restored { entry.tab.archiveInfo = nil }
        return (restored, batch != nil)
    }

    func popRecentlyClosedStep(containing id: UUID) -> (tabs: [(tab: BrowserTab, spaceID: UUID?, index: Int?, split: TabSplit?)], isBatch: Bool)? {
        guard recentlyClosed.contains(where: { $0.id == id }) else { return nil }
        let batch = recentlyClosedPositions[id]?.batchID
        let ids = recentlyClosed.filter { tab in
            batch.map { recentlyClosedPositions[tab.id]?.batchID == $0 } ?? (tab.id == id)
        }.map(\.id).reversed()
        var restored: [(tab: BrowserTab, spaceID: UUID?, index: Int?, split: TabSplit?)] = []
        for tabID in ids {
            if let entry = popRecentlyClosed(tabID) { restored.append(entry) }
        }
        guard !restored.isEmpty else { return nil }
        return (tabs: restored, isBatch: batch != nil)
    }

    private func popRecentlyClosed(_ id: UUID) -> (tab: BrowserTab, spaceID: UUID?, index: Int?, split: TabSplit?)? {
        guard let index = recentlyClosed.firstIndex(where: { $0.id == id }) else { return nil }
        let tab = recentlyClosed.remove(at: index)
        archive.removeAll { $0.id == id }
        tab.archiveInfo = nil
        let position = recentlyClosedPositions.removeValue(forKey: id)
        recentlyClosedAt[id] = nil
        if position?.batchID == nil || !recentlyClosed.contains(where: { recentlyClosedPositions[$0.id]?.batchID == position?.batchID }) {
            recentlyClosedStepCount -= 1
        }
        return (tab, position?.spaceID, position?.index, position?.split)
    }

    // MARK: Organising

    @discardableResult
    func movePinFolder(_ id: UUID, from source: Space, to destination: Space) -> Bool {
        guard spaces.contains(where: { $0 === source }), spaces.contains(where: { $0 === destination }) else { return false }
        var folderIDs: Set<UUID> = [id]
        var changed = true
        while changed {
            let count = folderIDs.count
            for folder in source.pinFolders where folder.parentID.map(folderIDs.contains) == true { folderIDs.insert(folder.id) }
            changed = folderIDs.count != count
        }
        let pins = source.pinned.compactMap { tab -> (BrowserTab, UUID)? in
            guard let folderID = tab.pinFolderID, folderIDs.contains(folderID) else { return nil }
            return (tab, folderID)
        }
        let changesProfile = browsingProfile(in: source) != browsingProfile(in: destination)
        guard source.transferPinFolder(id, to: destination, resetGitHubFeeds: changesProfile) else { return false }
        let pinIDs = Set(pins.map { $0.0.id })
        let movedGroups = windows.map { window in
            (window, window.splits(in: source).filter { $0.tabs.allSatisfy(pinIDs.contains) })
        }
        for (tab, folderID) in pins { move(tab, before: nil, pinned: true, fallback: destination, folderID: folderID) }
        let destinationIDs = Set(destination.pinned.map(\.id))
        for (window, groups) in movedGroups {
            for split in groups where split.tabs.allSatisfy(destinationIDs.contains) {
                window.storeMovedSplit(split, from: source, to: destination)
            }
        }
        scheduleSave()
        return true
    }

    func togglePinned(_ tab: BrowserTab) {
        guard !tab.isPrivate, let space = space(containing: tab) else { return }
        if tab.isPinned {
            space.pinned.removeAll { $0.id == tab.id }
            space.setPinFolder(nil, for: tab)
            space.today.insert(tab, at: 0)
            tab.windowKey = (window(showing: tab) ?? activeWindow)?.windowKey
            tab.pinnedHomeURL = nil
        } else {
            space.today.removeAll { $0.id == tab.id }
            space.pinned.append(tab)
            tab.pinnedHomeURL = tab.url
        }
        tab.isPinned.toggle()
        if let page = existingController(for: tab)?.page { engine.pagePinDidChange(page) }
        scheduleSave()
    }

    /// Drag and drop in the sidebar: `tab` lands just before `target`, or at the end of the section in `fallback`.
    func move(_ tab: BrowserTab, before target: BrowserTab?, pinned: Bool, fallback: Space, folderID: UUID? = nil) {
        guard let from = space(containing: tab), !(tab.isPrivate && pinned) else { return }
        let to = target.flatMap(space(containing:)) ?? fallback
        if pinned, from.id == to.id,
           let members = from.splitGroup(in: from.allTabs), members.contains(where: { $0.id == tab.id }),
           members.count > 1 {
            guard target.map({ target in !members.contains(where: { $0.id == target.id }) }) ?? true else { return }
            let ordered = members
            if let target {
                for member in ordered {
                    moveSingle(member, before: target, pinned: true, fallback: fallback, folderID: folderID)
                }
            } else {
                for member in ordered {
                    moveSingle(member, before: nil, pinned: true, fallback: fallback, folderID: folderID)
                }
            }
            return
        }
        moveSingle(tab, before: target, pinned: pinned, fallback: fallback, folderID: folderID)
    }

    func moveSingle(_ tab: BrowserTab, before target: BrowserTab?, pinned: Bool, fallback: Space, folderID: UUID?) {
        guard let from = space(containing: tab), !(tab.isPrivate && pinned) else { return }
        let mirrorOwner = owner(of: tab)
        let to = target.flatMap(space(containing:)) ?? fallback
        guard from.isPrivate == to.isPrivate else { return }
        if let folderID {
            guard pinned, !to.isPrivate, to.pinFolders.contains(where: { $0.id == folderID && $0.feed == nil }) else { return }
        }
        let showingPinnedWindow = tab.isPinned && from.id == to.id ? window(showing: tab) : nil
        prepareFavoriteMove(tab, from: from, to: to)
        if browsingProfile(in: from) != browsingProfile(in: to) {
            resetBrowsingSession(of: tab)
            pageSwaps += 1
        }
        from.pinned.removeAll { $0.id == tab.id }
        from.setPinFolder(nil, for: tab)
        from.today.removeAll { $0.id == tab.id }
        if pinned && !tab.isPinned { tab.pinnedHomeURL = tab.url }
        if !pinned { tab.pinnedHomeURL = nil }
        let pinChanged = tab.isPinned != pinned
        tab.isPinned = pinned
        if pinned {
            let i = target.flatMap { t in to.pinned.firstIndex { $0.id == t.id } } ?? to.pinned.endIndex
            to.pinned.insert(tab, at: i)
            to.setPinFolder(folderID, for: tab)
        } else {
            let i = target.flatMap { t in to.today.firstIndex { $0.id == t.id } } ?? to.today.endIndex
            to.today.insert(tab, at: i)
            // Dropped in Today: it joins the window it was dropped in.
            tab.windowKey = showingPinnedWindow?.windowKey ?? (!pinChanged && from.id == to.id ? tab.windowKey : nil)
                ?? activeWindow?.windowKey ?? target?.windowKey
        }
        if from.id != to.id { for w in windows { w.tabLeft(tab, space: from) } }
        if pinChanged, let page = existingController(for: tab)?.page { engine.pagePinDidChange(page) }
        scheduleSave()
        tabMirroringDidChange(in: from, from: mirrorOwner)
        if from.id != to.id { tabMirroringDidChange(in: to, from: owner(of: tab)) }
    }

    func move(_ tab: BrowserTab, to space: Space) {
        guard let from = self.space(containing: tab), from.id != space.id, !space.isPrivate, !tab.isPrivate else { return }
        let mirrorOwner = owner(of: tab)
        prepareFavoriteMove(tab, from: from, to: space)
        for w in windows { w.moveOff(tab, in: from) }
        if browsingProfile(in: from) != browsingProfile(in: space) {
            resetBrowsingSession(of: tab)
            pageSwaps += 1
        }
        from.pinned.removeAll { $0.id == tab.id }
        from.setPinFolder(nil, for: tab)
        from.today.removeAll { $0.id == tab.id }
        if from.selectedTabID == tab.id { from.selectedTabID = nil }
        if tab.isPinned {
            space.pinned.append(tab)
        } else {
            space.today.insert(tab, at: 0)
        }
        scheduleSave()
        tabMirroringDidChange(in: from, from: mirrorOwner)
        tabMirroringDidChange(in: space, from: owner(of: tab))
    }

    /// Older versions stored a separate answer for requests involving both devices.
    /// Prefer explicit per-device decisions and never leave a combined grant behind after an edit.
    private func savedSitePermissions(for host: String) -> [String: Bool] {
        var saved = settings.sitePermissions[host] ?? [:]
        if let both = saved.removeValue(forKey: EnginePermission.cameraAndMicrophone.rawValue) {
            for device in [EnginePermission.camera, .microphone] where saved[device.rawValue] == nil {
                saved[device.rawValue] = both
            }
        }
        return saved
    }

    /// Site permission answers visible to a tab. Private answers override saved answers but stay in memory.
    func sitePermissions(for host: String, isPrivate: Bool) -> [String: Bool] {
        let saved = savedSitePermissions(for: host)
        guard isPrivate else { return saved }
        var answers = saved.merging(privatePermissions[host] ?? [:]) { _, privateAnswer in privateAnswer }
        for key in privatePermissionAsks[host] ?? [] { answers[key] = nil }
        return answers
    }

    /// Private answers last until the private space closes and are never written to settings.
    func setSitePermission(_ key: String, _ value: Bool?, for host: String, isPrivate: Bool) {
        if key == EnginePermission.cameraAndMicrophone.rawValue {
            for device in [EnginePermission.camera, .microphone] {
                setSitePermission(device.rawValue, value, for: host, isPrivate: isPrivate)
            }
            return
        }
        if isPrivate {
            var answers = privatePermissions[host] ?? [:]
            answers[key] = value
            privatePermissions[host] = answers.isEmpty ? nil : answers
            var asks = privatePermissionAsks[host] ?? []
            if value == nil { asks.insert(key) } else { asks.remove(key) }
            privatePermissionAsks[host] = asks.isEmpty ? nil : asks
        } else {
            var answers = savedSitePermissions(for: host)
            answers[key] = value
            settings.sitePermissions[host] = answers.isEmpty ? nil : answers
        }
    }

    // MARK: Favourites

    private func shareNotificationPermissions() {
        (engine as? WebNotificationsConfigurable)?.notificationPermissions = settings.sitePermissions.compactMapValues { $0[EnginePermission.notifications.rawValue] }
    }

    func favorites(for profileID: UUID?) -> [Favorite] {
        favoritesByProfile[FavoriteProfileKey.key(for: profileID)] ?? []
    }

    func isFavorite(_ url: URL, profileID: UUID? = nil) -> Bool {
        let key = URLNormalizer.key(for: url)
        return favorites(for: profileID).contains { $0.split == nil && URLNormalizer.key(for: $0.url) == key }
    }

    func addFavorite(url: URL, title: String, profileID: UUID? = nil) {
        let key = FavoriteProfileKey.key(for: profileID)
        var items = favorites(for: profileID)
        guard !isFavorite(url, profileID: profileID) else { return }
        items.append(Favorite(url: url, title: title, order: (items.map(\.order).max() ?? -1) + 1))
        favoritesByProfile[key] = items
        Task { await profileHistory.store(for: profileID).setBookmarked(url, true) }
        scheduleSave()
    }

    func removeFavorite(_ fav: Favorite, profileID: UUID? = nil, moving: Bool = false) {
        guard let stored = favorites(for: profileID).first(where: { $0.id == fav.id }) else { return }
        if !moving, !trash.insert(.favorite(stored), title: stored.siteName, profile: profileID) {
            activeWindow?.showToast("Couldn’t move favourite to Trash")
            return
        }
        let key = FavoriteProfileKey.key(for: profileID)
        favoritesByProfile[key, default: []].removeAll { $0.id == fav.id }
        // Its tabs go back to being ordinary Today tabs.
        for tab in allTabs where tab.favoriteID == fav.id { tab.favoriteID = nil }
        if fav.split != nil {
            // A split moved out of Favourites is a regular row again. Leaving
            // its tile ID behind excludes it from the next saved snapshot.
            for window in windows {
                for space in spaces where space.websiteProfileID == profileID {
                    var groups = window.splits(in: space)
                    guard groups.contains(where: { $0.favoriteID == fav.id }) else { continue }
                    for index in groups.indices where groups[index].favoriteID == fav.id { groups[index].favoriteID = nil }
                    window.setSplits(groups, in: space)
                }
            }
        } else {
            Task { await profileHistory.store(for: profileID).setBookmarked(fav.url, false) }
        }
        scheduleSave()
    }

    func renameFavorite(_ id: UUID, to name: String, profileID: UUID?) {
        let key = FavoriteProfileKey.key(for: profileID)
        guard let index = favoritesByProfile[key]?.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        favoritesByProfile[key]?[index].customName = trimmed.isEmpty ? nil : trimmed
        scheduleSave()
    }

    func setFavoriteIcon(_ id: UUID, icon: String?, profileID: UUID?) {
        let key = FavoriteProfileKey.key(for: profileID)
        guard let index = favoritesByProfile[key]?.firstIndex(where: { $0.id == id }) else { return }
        favoritesByProfile[key]?[index].customIcon = icon
        scheduleSave()
    }

    /// Move the saved favorite, but keep any open pages in their original profile.
    @discardableResult
    func moveFavorite(_ id: UUID, from source: UUID?, to destination: UUID?) -> Bool {
        guard source != destination,
              destination.map({ id in settings.websiteProfiles.contains { $0.id == id } }) ?? true else { return false }
        let sourceKey = FavoriteProfileKey.key(for: source)
        let destinationKey = FavoriteProfileKey.key(for: destination)
        guard var sourceItems = favoritesByProfile[sourceKey],
              let index = sourceItems.firstIndex(where: { $0.id == id }) else { return false }
        var favorite = sourceItems[index]
        var destinationItems = favoritesByProfile[destinationKey] ?? []
        guard !destinationItems.contains(where: { $0.id == id || (favorite.split == nil && $0.split == nil && URLNormalizer.key(for: $0.url) == URLNormalizer.key(for: favorite.url)) }) else { return false }
        sourceItems.remove(at: index)
        favorite.order = (destinationItems.map(\.order).max() ?? -1) + 1
        destinationItems.append(favorite)
        favoritesByProfile[sourceKey] = sourceItems
        favoritesByProfile[destinationKey] = destinationItems
        for space in spaces where space.websiteProfileID == source && !space.isPrivate {
            for tab in space.today where tab.favoriteID == id {
                tab.windowKey = (window(showing: tab) ?? owner(of: tab))?.windowKey
                tab.favoriteID = nil
            }
        }
        let url = favorite.url
        if favorite.split == nil {
            Task {
                await profileHistory.store(for: source).setBookmarked(url, false)
                await profileHistory.store(for: destination).setBookmarked(url, true)
            }
        }
        scheduleSave()
        return true
    }

    private func validatedFavoriteAddress(_ id: UUID, address: String, profileID: UUID?) -> URL? {
        guard let url = URLNormalizer.urlIfNavigable(address),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host != nil, url.user == nil, url.password == nil,
              url.absoluteString.utf8.count <= 2048 else { return nil }
        let key = FavoriteProfileKey.key(for: profileID)
        guard let items = favoritesByProfile[key], items.contains(where: { $0.id == id && $0.split == nil }),
              !items.contains(where: { $0.id != id && $0.split == nil && URLNormalizer.key(for: $0.url) == URLNormalizer.key(for: url) }) else { return nil }
        return url
    }

    func canUpdateFavoriteAddress(_ id: UUID, address: String, profileID: UUID?) -> Bool {
        validatedFavoriteAddress(id, address: address, profileID: profileID) != nil
    }

    @discardableResult
    func updateFavoriteAddress(_ id: UUID, address: String, profileID: UUID?) -> Bool {
        guard let url = validatedFavoriteAddress(id, address: address, profileID: profileID) else { return false }
        let key = FavoriteProfileKey.key(for: profileID)
        guard var items = favoritesByProfile[key], let index = items.firstIndex(where: { $0.id == id }) else { return false }
        let oldURL = items[index].url
        guard oldURL != url else { return true }
        items[index].url = url
        favoritesByProfile[key] = items
        for space in spaces where space.websiteProfileID == profileID && !space.isPrivate {
            // A favorite already displaying the new address remains its open tab. Pages
            // at the old address become ordinary tabs instead of following the edit.
            for tab in space.today where tab.favoriteID == id && tab.url != url {
                tab.windowKey = (window(showing: tab) ?? owner(of: tab))?.windowKey
                tab.favoriteID = nil
            }
        }
        Task {
            let history = profileHistory.store(for: profileID)
            await history.setBookmarked(oldURL, false)
            await history.setBookmarked(url, true)
        }
        scheduleSave()
        return true
    }

    func moveFavorite(_ fav: Favorite, before target: Favorite?, profileID: UUID? = nil) {
        var sorted = sortedFavorites(for: profileID)
        guard target?.id != fav.id, let from = sorted.firstIndex(where: { $0.id == fav.id }) else { return }
        let current = sorted.remove(at: from)
        let index: Int
        if let target {
            guard let position = sorted.firstIndex(where: { $0.id == target.id }) else { return }
            index = position
        } else { index = sorted.endIndex }
        sorted.insert(current, at: index)
        for j in sorted.indices { sorted[j].order = j }
        favoritesByProfile[FavoriteProfileKey.key(for: profileID)] = sorted
        scheduleSave()
    }

    func sortedFavorites(for profileID: UUID?) -> [Favorite] { favorites(for: profileID).sorted { $0.order < $1.order } }

    // MARK: Spaces

    @discardableResult
    func addSpace() -> Space {
        let used = Set(spaces.map(\.colorIndex))
        let color = (0..<SpacePalette.colors.count).first { !used.contains($0) } ?? spaces.count
        let space = Space(name: "Space \(regularSpaces.count + 1)", symbol: "circle.fill", colorIndex: color)
        spaces.insert(space, at: spaces.firstIndex { $0.isPrivate } ?? spaces.endIndex)
        scheduleSave()
        return space
    }

    /// Moves a space to where another one is, for dragging spaces into order in Settings. The Private space
    /// stays last.
    func moveSpace(_ id: UUID, to target: UUID) {
        guard id != target, let from = spaces.firstIndex(where: { $0.id == id }), !spaces[from].isPrivate,
              let to = spaces.firstIndex(where: { $0.id == target }), !spaces[to].isPrivate else { return }
        let space = spaces.remove(at: from)
        spaces.insert(space, at: to)
        scheduleSave()
    }

    /// Reorders the regular spaces (as listed in Settings), leaving the Private space where it is.
    func moveSpaces(fromOffsets source: IndexSet, toOffset destination: Int) {
        var regular = regularSpaces
        regular.move(fromOffsets: source, toOffset: destination)
        var next = regular.makeIterator()
        spaces = spaces.map { $0.isPrivate ? $0 : next.next()! }
        scheduleSave()
    }

    func deleteSpace(_ space: Space, discardEmptyDraft: Bool = false) {
        if space.isPrivate { closePrivateSpace(); return }
        guard regularSpaces.count > 1, let i = spaces.firstIndex(where: { $0.id == space.id }) else { return }
        let remaining = regularSpaces.filter { $0 !== space }
        let destination = remaining.first { $0.websiteProfileID == space.websiteProfileID } ?? remaining[0]
        for window in windows where window.isStandaloneWindow && window.selectedSpaceID == space.id {
            window.relocateStandaloneTabs(from: space, to: destination)
        }
        if !(discardEmptyDraft && space.allTabs.isEmpty && space.pinFolders.isEmpty),
           !saveDeletedSpace(space, index: i) {
            activeWindow?.showToast("Couldn’t move Space to Trash")
            return
        }
        for window in windows { window.closedPeeks.removeAll { $0.spaceID == space.id } }
        space.allTabs.forEach { tab in
            for window in windows { window.closeGlanceIfSource(tab.id) }
            unload(tab.id)
        }
        spaces.remove(at: i)
        Shortcuts.shared.forgetSpace(space.id)
        for window in windows { window.splitBySpace[space.id] = nil }
        for w in windows where w.selectedSpaceID == space.id { w.leaveSpace() }
        if settings.externalLinksSpaceID == space.id { settings.externalLinksSpaceID = nil }
        scheduleSave()
    }

    func openPrivateSpace() -> Space {
        if let privateSpace { return privateSpace }
        let space = Space(name: "Private", symbol: "eye.slash", colorIndex: 0, isPrivate: true)
        spaces.append(space)
        return space
    }

    /// Closes every private tab, which removes the Private space and throws its cookies away.
    func closePrivateSpace(keepingEmptyWindows: Bool = false) {
        guard let space = privateSpace else { return }
        // WebKit owns any pending transfers. Forget their UI and URLs with this private session.
        downloads.removeAll(where: \.isPrivate)
        pageSourceSnapshots = pageSourceSnapshots.filter { $0.value.privateWindowKey == nil }
        for window in windows {
            window.closedPrivateTabs.removeAll()
            if window.isPrivateWindow { window.closedPeeks.removeAll() }
        }
        for tab in space.allTabs {
            for w in windows { w.closeGlanceIfSource(tab.id); w.cancelPrompts(for: tab.id) }
            unload(tab.id)
        }
        for w in windows where w.selectedSpaceID == space.id && !(keepingEmptyWindows && w.isPrivateWindow) {
            w.leaveSpace()
        }
        if !keepingEmptyWindows { spaces.removeAll { $0.id == space.id } }
        privateReloadWithoutCacheSites.removeAll()
        privateDeveloperModeSites.removeAll()
        privateSiteShapes.removeAll()
        privatePermissions = [:]
        privatePermissionAsks = [:]
        privateCertificateExceptions = [:]
        engine.resetEphemeralProfile()
        scheduleSave()
    }

    // MARK: Archive

    private func recordArchived(_ tabs: [BrowserTab], spaceID: UUID?, profileID: UUID?,
                                automatically: Bool = false, at date: Date = .now) {
        let entries = tabs.filter { !$0.isPrivate && !$0.isPinned && $0.favoriteID == nil && $0.url != nil }
        guard !entries.isEmpty else { return }
        let info = TabArchiveInfo(date: date, automatic: automatically, spaceID: spaceID)
        for tab in entries {
            tab.archiveInfo = info
            tab.websiteSessionProfileID = profileID
            tab.windowKey = nil
        }
        archive.insert(contentsOf: entries, at: 0)
        if archive.count > TabArchiveInfo.limit { archive.removeLast(archive.count - TabArchiveInfo.limit) }
    }

    func archiveLittleArk(_ tab: BrowserTab, profile: BrowsingProfile) {
        guard !tab.isPrivate, profile != .ephemeral, let url = tab.url, LinkPreviewWindow.supports(url) else { return }
        let profileID: UUID? = if case .named(let id) = profile { id } else { nil }
        recordArchived([tab], spaceID: nil, profileID: profileID)
        scheduleSave()
    }

    /// Archive only the pane or group named by the split menu. Unload and Remove Pin
    /// stay separate actions. Validate the whole selection before changing any pin.
    func archiveSplit(_ displayed: TabSplit, pane: BrowserTab? = nil, in browser: Browser) {
        let space = browser.currentSpace
        guard !space.isPrivate, let split = browser.split(containing: displayed.first, in: space),
              split.tabs == displayed.tabs, browser.canShowSplit(split, in: space),
              let members = browser.splitMembers(of: split, in: space) else { return }
        let targets = members.filter { pane == nil || $0 === pane }
        guard !targets.isEmpty, targets.allSatisfy({ !$0.isPrivate && $0.favoriteID == nil && $0.url != nil }),
              approveClose(targets), browser.currentSpace === space,
              browser.split(containing: displayed.first, in: space) == split,
              browser.canShowSplit(split, in: space),
              targets.allSatisfy({ target in space.allTabs.contains { $0 === target } }) else { return }
        // Preserve the entire Today row before removing the first pane changes the split.
        // Archive entries remain individually accessible in Storage.
        let restoreRow = pane == nil && targets.allSatisfy { !$0.isPinned }
        let batchID = restoreRow ? UUID() : nil
        var layout = split
        layout.isOpen = true
        for tab in targets {
            if tab.isPinned { togglePinned(tab) }
            closeAfterApproval(tab, batchID: batchID, sidebarSplit: restoreRow ? layout : nil,
                               archiveOnClose: false, remember: restoreRow)
        }
        recordArchived(targets, spaceID: space.id, profileID: space.websiteProfileID)
        scheduleSave()
    }

    /// Archive an open Today tab through the normal close path, retaining its profile for restoration.
    func archiveTab(_ tab: BrowserTab) {
        guard !tab.isPrivate, !tab.isPinned, tab.favoriteID == nil,
              let space = space(containing: tab), !space.isPrivate, tab.url != nil else { return }
        let profileID = space.websiteProfileID
        close(tab)
        // A close guard can reject the operation; do not archive a tab that is still open.
        guard self.space(containing: tab) == nil else { return }
        _ = popRecentlyClosed(tab.id)
        recordArchived([tab], spaceID: space.id, profileID: profileID)
        scheduleSave()
    }

    func hasArchiveProtectedMedia(_ tab: BrowserTab) -> Bool {
        let state = controllers[tab.id]?.page.state
        return tab.call != nil || tab.isPlayingAudio || tab.isBackgroundPlaybackPaused
            || state?.isPlayingMedia == true || state?.isCapturing == true
            || state?.isBackgroundPlaybackPaused == true || videoMiniPlayer.tabID == tab.id
            || videoPictureInPicture.isFloating(tab.id)
    }

    /// Today tabs left alone for longer than the setting go to the archive, like Arc.
    func archiveStaleTabs(now: Date = .now) {
        guard settings.automaticArchiveInterval != nil else { return }
        let onScreen = Set(windows.flatMap(\.visibleTabIDs))
        let prompts = Set(windows.compactMap { $0.activePrompt?.tabID })
        for space in spaces where !space.isPrivate {
            let splits = windows.flatMap { $0.splits(in: space).map(\.tabs) }
            let staleIDs = settings.archivableTabIDs(in: space, now: now, splits: splits) { tab in
                syncCoordinator.protectsFromArchive(tab.id, now: now)
                    || onScreen.contains(tab.id) || prompts.contains(tab.id) || hasArchiveProtectedMedia(tab)
                    || controllers[tab.id]?.page.state.isBusy == true
            }
            guard !staleIDs.isEmpty else { continue }
            let stale = space.today.filter { staleIDs.contains($0.id) }
            for window in windows {
                let kept = window.splits(in: space).filter { !$0.tabs.contains(where: staleIDs.contains) }
                window.setSplits(kept, in: space)
            }
            space.today.removeAll { staleIDs.contains($0.id) }
            for tab in stale { unload(tab.id) }
            recordArchived(stale, spaceID: space.id, profileID: space.websiteProfileID, automatically: true, at: now)
        }
        scheduleSave()
    }

    func takeFromArchive(_ tab: BrowserTab, into space: Space, for window: Browser? = nil) {
        guard !space.isPrivate, archive.contains(where: { $0 === tab }) else { return }
        _ = popRecentlyClosed(tab.id)
        archive.removeAll { $0.id == tab.id }
        if tab.archiveInfo?.needsProfile == true { tab.websiteSessionProfileID = space.websiteProfileID }
        tab.archiveInfo = nil
        tab.lastActive = .now
        tab.windowKey = (window ?? activeWindow)?.windowKey
        space.today.insert(tab, at: 0)
        scheduleSave()
    }

    func removeArchivedTab(_ id: UUID) {
        _ = popRecentlyClosed(id)
        archive.removeAll { $0.id == id }
        scheduleSave()
    }

    func clearArchive(profileID: UUID?) {
        let ids = Set((archive + recentlyClosed).filter { $0.archiveInfo?.needsProfile != true && $0.websiteSessionProfileID == profileID }.map(\.id))
        for id in ids { _ = popRecentlyClosed(id) }
        archive.removeAll { ids.contains($0.id) }
        scheduleSave()
    }

    // MARK: Blocking and privacy

    func applyBlocking() {
        let s = settings
        let config = BlockingConfiguration(isEnabled: s.blockContent, ruleGroups: Set(s.filterGroups.map(\.rawValue)),
                                           allowlist: s.blockingDisabledHosts, declineCookieBanners: s.declineCookieBanners,
                                           globalPrivacyControl: globalPrivacyControl)
        blockingTask?.cancel()
        blockingTask = Task { [weak self] in
            guard let self else { return }
            await engine.applyBlocking(config)
            refreshFilterStatus()
            if s.blockContent, !filterStatus.isUpdating { await updateFilters(force: false) }
        }
    }

    /// Waits for blocking settings being applied right now.
    func blockingApplied() async { await blockingTask?.value }

    func updateFilters(force: Bool) async {
        guard ContentBlocker.rulesBaseURL != nil, !filterStatus.isUpdating else { return }
        filterStatus.isUpdating = true
        filterStatus.error = nil
        do {
            _ = try await engine.updateBlockingRules(force: force)
        } catch {
            filterStatus.error = "Couldn't update filters. \(error.localizedDescription)"
        }
        filterStatus.isUpdating = false
        refreshFilterStatus()
    }

    private func refreshFilterStatus() {
        let meta = ContentBlocker.shared.metadata
        filterStatus.lastUpdated = meta.lastUpdated
        filterStatus.ruleCount = settings.filterGroups.reduce(0) { $0 + (meta.ruleCounts[$1.rawValue] ?? 0) }
    }

    func clearCache() async {
        await engine.clearCache(for: .standard)
        for id in Set(settings.websiteProfiles.map(\.id) + regularSpaces.compactMap(\.websiteProfileID)) {
            await engine.clearCache(for: .named(id))
        }
        URLCache.shared.removeAllCachedResponses()
    }

    func clearWebsiteData() async {
        await engine.clearWebsiteData(for: .standard)
        for id in Set(settings.websiteProfiles.map(\.id) + regularSpaces.compactMap(\.websiteProfileID)) {
            await engine.clearWebsiteData(for: .named(id))
        }
        for w in windows where w.currentTab?.isPrivate == false { w.currentController?.page.reload() }
    }

    func clearHistory() async {
        syncCoordinator.historyWasCleared()
        await profileHistory.clearAll(profileIDs: Set(settings.websiteProfiles.map(\.id) + regularSpaces.compactMap(\.websiteProfileID)))
        externalLinkChooser.clearRememberedChoices()
        archive.removeAll()
        if !archivedSpaces.isEmpty { setArchivedSpaces([]) }
        recentlyClosed.removeAll()
        recentlyClosedPositions.removeAll()
        recentlyClosedAt.removeAll()
        recentlyClosedStepCount = 0
        for window in windows { window.closedPeeks.removeAll() }
        if let window = activeWindow, !window.currentSpace.isPrivate, window.currentTab?.isPrivate != true {
            (engine as? WebKitEngine)?.extensionHistoryEvent(kind: "removed", detail: ["allHistory": true, "urls": []])
        }
        forgetDownloadSources()
        scheduleSave()
    }

    private func scheduleDownloadHistorySave() {
        guard snapshotURL != nil else { return }
        downloadHistorySaveTask?.cancel()
        downloadHistorySaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.saveDownloadHistory()
        }
    }

    func forgetDownloadSources() {
        for download in downloads {
            if download.canResume || download.status == .stopping { download.cancel() }
            download.sourceURL = nil
            download.finalURL = nil
        }
        saveDownloadHistory()
    }

    func saveDownloadHistory() {
        guard let folder = snapshotURL?.deletingLastPathComponent() else { return }
        downloadHistorySaveTask?.cancel()
        downloadHistorySaveTask = nil
        let entries = downloads.compactMap { item -> DownloadHistoryEntry? in
            guard !item.isPrivate, let file = item.fileURL, file.isFileURL else { return nil }
            if item.canResume {
                guard let data = (engine as? WebKitEngine)?.downloadCheckpoint(for: item),
                      let encrypted = DownloadCheckpointKey.seal(data) else { return nil }
                return DownloadHistoryEntry(filename: item.filename, sourceURL: nil, finalURL: nil, mimeType: nil,
                                            fileURL: file, startedAt: item.startedAt, fileSize: -1, checkpoint: encrypted)
            }
            guard item.status == .finished else { return nil }
            func safeURL(_ url: URL?) -> URL? {
                guard let url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                      var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
                components.user = nil
                components.password = nil
                return components.url
            }
            return DownloadHistoryEntry(filename: item.filename, sourceURL: safeURL(item.sourceURL),
                                        finalURL: safeURL(item.finalURL), mimeType: item.mimeType, fileURL: file,
                                        startedAt: item.startedAt, fileSize: item.fileSize)
        }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appending(path: "downloads.json"), options: .atomic)
        } catch { windowLog.error("Could not save download history: \(error.localizedDescription, privacy: .public)") }
    }

    func forgetPermissions(for host: String, isPrivate: Bool = false) {
        if isPrivate {
            let keys = sitePermissions(for: host, isPrivate: true).keys
            privatePermissionAsks[host, default: []].formUnion(keys)
            privatePermissions[host] = nil
        } else {
            settings.sitePermissions[host] = nil
        }
    }

    func toggleSavedSite(_ tab: BrowserTab, in space: Space) -> (saved: Bool, id: UUID)? {
        guard !space.isPrivate, !tab.isPrivate, let url = tab.url,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil, url.user == nil, url.password == nil else { return nil }
        let key = URLNormalizer.key(for: url)
        if let existing = savedSites.first(where: { URLNormalizer.key(for: $0.url) == key }) {
            removeSavedSite(existing.id)
            return (false, existing.id)
        }
        let site = SavedSite(url: url, title: tab.displayTitle, isSyncable: true)
        savedSites.insert(site, at: 0)
        reportSavedSiteEvent("added", site: site)
        scheduleSave()
        return (true, site.id)
    }

    func removeSavedSite(_ id: UUID) {
        guard let site = savedSites.first(where: { $0.id == id }) else { return }
        savedSites.removeAll { $0.id == id }
        reportSavedSiteEvent("removed", site: site)
        savedPreviewImages[id] = nil
        if let savedPreviewStore { Task { await savedPreviewStore.remove(id) } }
        scheduleSave()
    }

    func setSavedRead(_ id: UUID, read: Bool) {
        guard let index = savedSites.firstIndex(where: { $0.id == id }), (savedSites[index].isRead ?? false) != read else { return }
        savedSites[index].isRead = read
        savedSites[index].updatedAt = .now
        reportSavedSiteEvent("updated", site: savedSites[index])
        scheduleSave()
    }

    func extensionReadingList(action: String, query: [String: Any]) -> Any? {
        guard let window = activeWindow, !window.currentSpace.isPrivate, window.currentTab?.isPrivate != true,
              query.keys.allSatisfy({ ["url", "title", "hasBeenRead"].contains($0) }),
              query["url"] == nil || query["url"] is String,
              query["title"] == nil || query["title"] is String,
              query["hasBeenRead"] == nil || query["hasBeenRead"] is Bool else { return nil }
        let rawURL = query["url"] as? String
        let title = query["title"] as? String
        let read = query["hasBeenRead"] as? Bool
        guard (rawURL?.count ?? 0) <= 8192, (title?.count ?? 0) <= 4096 else { return nil }
        func safe(_ url: URL) -> Bool {
            ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host != nil && url.user == nil && url.password == nil
        }
        func record(_ site: SavedSite) -> [String: Any] {
            ["url": site.url.absoluteString, "title": site.title, "hasBeenRead": site.isRead ?? false,
             "creationTime": site.savedAt.timeIntervalSince1970 * 1000,
             "lastUpdateTime": (site.updatedAt ?? site.savedAt).timeIntervalSince1970 * 1000]
        }
        if action == "query" {
            return savedSites.filter { site in
                site.isSyncable == true && safe(site.url)
                    && (rawURL == nil || site.url.absoluteString == rawURL)
                    && (title == nil || site.title == title)
                    && (read == nil || (site.isRead ?? false) == read)
            }.map(record)
        }
        guard let rawURL, let url = URL(string: rawURL), safe(url) else { return nil }
        let index = savedSites.firstIndex { $0.isSyncable == true && safe($0.url) && $0.url.absoluteString == rawURL }
        switch action {
        case "add":
            guard index == nil, let title else { return nil }
            let site = SavedSite(url: url, title: title, isSyncable: true, isRead: read ?? false)
            savedSites.insert(site, at: 0)
            reportSavedSiteEvent("added", site: site)
            scheduleSave()
            return true
        case "update":
            guard let index, title != nil || read != nil else { return nil }
            if let title { savedSites[index].title = title }
            if let read { savedSites[index].isRead = read }
            savedSites[index].updatedAt = .now
            reportSavedSiteEvent("updated", site: savedSites[index])
            scheduleSave()
            return true
        case "remove":
            guard let index else { return nil }
            removeSavedSite(savedSites[index].id)
            return true
        default: return nil
        }
    }

    private func reportSavedSiteEvent(_ kind: String, site: SavedSite) {
        guard site.isSyncable == true, ["http", "https"].contains(site.url.scheme?.lowercased() ?? ""),
              site.url.host != nil, site.url.user == nil, site.url.password == nil,
              let window = activeWindow, !window.currentSpace.isPrivate, window.currentTab?.isPrivate != true else { return }
        let detail: [String: Any] = ["url": site.url.absoluteString, "title": site.title,
                                     "hasBeenRead": site.isRead ?? false, "creationTime": site.savedAt.timeIntervalSince1970 * 1000,
                                     "lastUpdateTime": (site.updatedAt ?? site.savedAt).timeIntervalSince1970 * 1000]
        (engine as? WebKitEngine)?.extensionReadingListEvent(kind: kind, detail: detail)
    }

    func loadSavedPreview(_ id: UUID) async {
        guard savedPreviewImages[id] == nil, let savedPreviewStore,
              let data = await savedPreviewStore.load(id), savedSites.contains(where: { $0.id == id }),
              savedPreviewImages[id] == nil, let image = NSImage(data: data) else { return }
        savedPreviewImages[id] = image
    }

    func savePreview(_ data: Data, for id: UUID) async {
        guard savedSites.contains(where: { $0.id == id }), let image = NSImage(data: data) else { return }
        savedPreviewImages[id] = image
        if let savedPreviewStore {
            await savedPreviewStore.save(data, id: id)
            if !savedSites.contains(where: { $0.id == id }) { await savedPreviewStore.remove(id) }
        }
    }

    // MARK: Suggestions

    func makeSuggestEngine(for window: Browser) -> SuggestEngine {
        let profileID = window.currentSpace.websiteProfileID
        let spaceID = window.currentSpace.id
        let inPrivate = window.currentSpace.isPrivate
        let history: any HistoryIndex = inPrivate ? InMemoryHistoryIndex() : profileHistory.store(for: profileID)
        return SuggestEngine(
            history: history,
            favorites: { [weak self] in await MainActor.run { inPrivate ? [] : self?.favorites(for: profileID) ?? [] } },
            openTabs: { [weak self, weak window] in
                await MainActor.run {
                    guard let self, let window else { return [] }
                    return self.spaces.filter { $0.websiteProfileID == profileID && $0.isPrivate == inPrivate }
                        .flatMap(\.allTabs)
                        .filter { $0.url != nil && $0.id != window.currentTab?.id && (!inPrivate || $0.windowKey == window.windowKey) }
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
                BookmarkSuggestions(bookmarks: { [weak self, weak window] in
                    await MainActor.run {
                        guard !inPrivate, let self, let window, window.currentSpace.id == spaceID,
                              !window.currentSpace.isPrivate, window.currentSpace.websiteProfileID == profileID,
                              window.currentTab?.isPrivate != true else { return [] }
                        return self.bookmarkTree(for: profileID)
                    }
                }, isCurrent: { [weak window] in
                    await MainActor.run {
                        guard !inPrivate, let window else { return false }
                        return window.currentSpace.id == spaceID && !window.currentSpace.isPrivate
                            && window.currentSpace.websiteProfileID == profileID && window.currentTab?.isPrivate != true
                    }
                }),
                CommandProvider(commands: { [weak window] in
                    await MainActor.run { window?.availableCommands() ?? [] }
                }),
                ArchivedTabsProvider(tabs: { [weak self] in
                    await MainActor.run {
                        (inPrivate ? [] : self?.archive ?? []).filter { $0.archiveInfo?.needsProfile != true && $0.websiteSessionProfileID == profileID }
                            .compactMap { t in t.url.map { OpenTabSnapshot(id: t.id, url: $0, title: t.title) } }
                    }
                }),
            ])
    }

    func resetPinnedPages(in space: Space) {
        guard !space.isPrivate else { return }
        for tab in space.pinned where tab.canReturnToPinnedPage {
            guard let home = tab.pinnedHomeURL else { continue }
            let previous = tab.url
            let reset = { @MainActor [weak self, weak tab, weak space] in
                guard let self, let tab, let space, self.space(containing: tab) === space,
                      tab.canReturnToPinnedPage, tab.url == previous, tab.pinnedHomeURL == home else { return }
                if let controller = self.existingController(for: tab) {
                    controller.load(home, source: .typed)
                } else {
                    tab.url = home
                    tab.title = ""
                    tab.loadError = nil
                    tab.interactionState = nil
                    self.discardSleepingScrollState(for: tab.id)
                    self.scheduleSave()
                }
            }
            if unloadCompletions[tab.id] != nil { unloadCompletions[tab.id]?.append(reset) }
            else { reset() }
        }
    }

    // MARK: Persistence

    func scheduleSave() {
        scheduleSave(after: .seconds(1))
    }

#if DEBUG
    /// Observe the debounced write without forcing a synchronous save.
    func waitForAutosaveForDebugCheck() async {
        await saveTask?.value
    }
#endif

    /// Moving between existing tabs only changes which page to reopen. Batch
    /// those updates without postponing an edit, or starving a continuous run
    /// of selections. Explicit saves and quit still flush immediately.
    func scheduleSelectionSave() {
        guard !savePending else { return }
        scheduleSave(after: .seconds(5))
    }

    private func scheduleSave(after delay: Duration) {
        guard let snapshotURL else { return }
        saveTask?.cancel()
        savePending = true
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            savePending = false
            let snapshot = sessionSnapshot()
            let saved = await withCheckedContinuation { continuation in
                snapshotWriter.async {
                    continuation.resume(returning: Self.write(snapshot, to: snapshotURL))
                }
            }
            if saved, !Task.isCancelled { didSave(sync: true) }
        }
    }

    @discardableResult
    func saveNow(sync: Bool = true) -> Bool {
        guard let snapshotURL else { return true }
        saveTask?.cancel()
        savePending = false
        let snapshot = sessionSnapshot()
        guard snapshotWriter.sync(execute: { Self.write(snapshot, to: snapshotURL) }) else { return false }
        didSave(sync: sync)
        return true
    }

    private func sessionSnapshot() -> BrowserSnapshot {
        for c in controllers.values { c.freeze() }
        // Next launch opens on the space the active window shows (never Private).
        let shown = activeWindow?.currentSpace
        let selected = shown.flatMap { $0.isPrivate ? nil : $0.id } ?? launchSpaceID
        launchSpaceID = selected
        let spaceRecords = regularSpaces.map { space in
            var record = space.record
            if isTerminating {
                for index in record.pinned.indices {
                    let pin = space.pinned[index]
                    guard pin.canReturnToPinnedPage, let home = pin.pinnedHomeURL else { continue }
                    record.pinned[index].url = home
                    record.pinned[index].title = ""
                    record.pinned[index].interactionState = nil
                }
            }
            return record
        }
        return BrowserSnapshot(spaces: spaceRecords, selectedSpaceID: selected,
                               favorites: favorites(for: nil), archive: archive.map(\.record), settings: settings,
                               saved: savedSites, profileFavorites: favoritesByProfile, profileNewTabTiles: newTabTilesByProfile)
    }

    private nonisolated static func write(_ snapshot: BrowserSnapshot, to snapshotURL: URL) -> Bool {
        do {
            // Compare on the serial writer, against what's actually on disk.
            // Recreate a missing file even when the last in-memory save matched.
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(snapshot)
            if let previous = try? Data(contentsOf: snapshotURL, options: .mappedIfSafe), previous == data {
                return true
            }
            try FileManager.default.createDirectory(at: snapshotURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: snapshotURL, options: .atomic)
            return true
        } catch { return false }
    }

    private func didSave(sync: Bool) {
        Task { await profileHistory.saveNow() }
        if sync, syncCoordinator.isConfigured {
            Task { [weak self] in await self?.syncNow() }
        }
    }

    func syncNow() async {
        await syncCoordinator.syncSession(history: profileHistory, snapshot: currentSnapshot, activeTabs: {
            var active = Set(windows.flatMap(\.visibleTabIDs))
            for tab in regularSpaces.flatMap(\.today) where hasArchiveProtectedMedia(tab) { active.insert(tab.id) }
            return active
        }, apply: applySyncedSnapshot)
    }

    private func currentSnapshot() -> BrowserSnapshot {
        let shown = activeWindow?.currentSpace
        let selected = shown.flatMap { $0.isPrivate ? nil : $0.id } ?? launchSpaceID
        var snapshot = BrowserSnapshot(spaces: regularSpaces.map(\.record), selectedSpaceID: selected,
                               favorites: favorites(for: nil), archive: archive.map(\.record), settings: settings,
                               saved: savedSites, profileFavorites: favoritesByProfile, profileNewTabTiles: newTabTilesByProfile)
        var layouts: [UUID: [BrowserSyncSplit]] = [:]
        for space in regularSpaces {
            var seen: Set<UUID> = []
            for window in windowsByAge {
                for split in window.splits(in: space) where split.favoriteID == nil && seen.isDisjoint(with: split.tabs) {
                    layouts[space.id, default: []].append(split.syncLayout)
                    seen.formUnion(split.tabs)
                }
            }
        }
        snapshot.syncLayouts = layouts
        return snapshot
    }

    private func applySyncedSnapshot(_ snapshot: BrowserSnapshot) {
        isApplyingSync = true
        defer { isApplyingSync = false }

        let oldRegularSpaces = regularSpaces
        let existingSpaces = Dictionary(uniqueKeysWithValues: oldRegularSpaces.map { ($0.id, $0) })
        let existingTabs = Dictionary(uniqueKeysWithValues: regularSpaces.flatMap(\.allTabs).map { ($0.id, $0) })
        let oldTabProfiles = Dictionary(uniqueKeysWithValues: oldRegularSpaces.flatMap { space in
            space.allTabs.map { ($0.id, space.websiteProfileID) }
        })
        var retainedTabIDs: Set<UUID> = []

        func tab(_ record: TabRecord, profileID: UUID?) -> BrowserTab {
            retainedTabIDs.insert(record.id)
            let result = existingTabs[record.id] ?? BrowserTab(record)
            let profileChanged = existingTabs[record.id] != nil && oldTabProfiles[record.id, default: nil] != profileID
            if existingTabs[record.id] != nil, result.url != record.url || profileChanged {
                resetBrowsingSession(of: result)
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
            result.websiteSessionProfileID = profileChanged ? nil : record.websiteSessionProfileID
            return result
        }

        let restored = snapshot.spaces.map { record -> Space in
            let space = existingSpaces[record.id] ?? Space(record)
            if existingSpaces[record.id] != nil, space.websiteProfileID != record.websiteProfileID {
                for window in windows where window.selectedSpaceID == space.id {
                    window.closeGlance()
                    window.reader = nil
                    window.commandBar = nil
                }
            }
            space.name = record.name
            space.symbol = record.symbol
            space.colorIndex = record.colorIndex
            space.gradient = record.gradient
            space.themeHue = record.themeHue
            space.themeShade = record.themeShade
            space.appearance = record.appearance
            space.pinned = record.pinned.map { tab($0, profileID: record.websiteProfileID) }
            for (pinRecord, pin) in zip(record.pinned, space.pinned) {
                space.setPinFolder(pinRecord.pinFolderID, for: pin)
            }
            space.today = record.today.map { tab($0, profileID: record.websiteProfileID) }
            space.selectedTabID = record.selectedTabID
            space.isSidebarOpen = record.isSidebarOpen
            space.pinsCollapsed = record.pinsCollapsed
            space.websiteProfileID = record.websiteProfileID
            space.isSyncLocalOnly = record.isSyncLocalOnly
            space.restorePinFolders(record.pinFolders ?? [])
            return space
        }

        let remoteIDs = Set(restored.map(\.id))
        for space in oldRegularSpaces where !remoteIDs.contains(space.id) {
            for tab in space.allTabs where !retainedTabIDs.contains(tab.id) { unload(tab.id) }
        }
        for tab in existingTabs.values where !retainedTabIDs.contains(tab.id) { unload(tab.id) }

        spaces = restored + spaces.filter(\.isPrivate)
        if syncCoordinator.options.today == .mirror {
            for window in windows where !window.isPrivateWindow {
                for space in restored where !space.isSyncLocalOnly {
                    window.applySyncedSplits(snapshot.syncLayouts?[space.id] ?? [], in: space)
                }
            }
        }
        let archivedIDs = Set(snapshot.archive.map(\.id))
        let removed = Set(archive.map(\.id)).subtracting(archivedIDs)
        for id in removed.union(retainedTabIDs.intersection(recentlyClosed.map(\.id))) { _ = popRecentlyClosed(id) }
        archive = snapshot.archive.map(BrowserTab.init)
        pageSwaps += 1
        for window in windows where !window.isPrivateWindow && !remoteIDs.contains(window.selectedSpaceID) { window.leaveSpace() }
        launchSpaceID = snapshot.selectedSpaceID.flatMap { id in restored.first { $0.id == id }?.id }
            ?? restored.first?.id ?? launchSpaceID
        favoritesByProfile = snapshot.profileFavorites ?? [FavoriteProfileKey.default: snapshot.favorites]
        newTabTilesByProfile = snapshot.profileNewTabTiles ?? [:]
        let oldSaved = Dictionary(savedSites.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let incomingSaved = snapshot.saved ?? []
        let incomingByID = Dictionary(incomingSaved.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let removedSaved = Set(oldSaved.keys).subtracting(incomingByID.keys)
        savedSites = incomingSaved
        for id in removedSaved { if let site = oldSaved[id] { reportSavedSiteEvent("removed", site: site) } }
        for site in incomingSaved {
            if let old = oldSaved[site.id] {
                if old.isSyncable != true && site.isSyncable == true { reportSavedSiteEvent("added", site: site) }
                else if old.isSyncable == true && site.isSyncable != true { reportSavedSiteEvent("removed", site: old) }
                else if old != site { reportSavedSiteEvent("updated", site: site) }
            } else { reportSavedSiteEvent("added", site: site) }
        }
        for id in removedSaved {
            savedPreviewImages[id] = nil
            if let savedPreviewStore { Task { await savedPreviewStore.remove(id) } }
        }
        if let settings = snapshot.settings { self.settings = settings }
        saveNow(sync: false)
    }
}

// MARK: - Extensions

/// Windows and tabs as extensions see them: each window's current space, its live tabs in order.
extension Library: EngineExtensionHost {
    var extensionDownloadItems: [EngineDownload] { downloads.filter { !$0.isPrivate } }

    func removeExtensionBrowsingData(types: Set<String>, since: Date) async -> Bool {
        guard let window = activeWindow, !window.currentSpace.isPrivate, window.currentTab?.isPrivate != true,
              let webEngine = engine as? WebKitEngine else { return false }
        let profileID = window.currentSpace.websiteProfileID
        let profile: BrowsingProfile = profileID.map { .named($0) } ?? .standard
        await webEngine.clearExtensionWebsiteData(types, since: since, for: profile)
        if types.contains("history") {
            if let profileID, !settings.websiteProfiles.contains(where: { $0.id == profileID }) { return false }
            let removed = await profileHistory.store(for: profileID).removeExtensionVisits(start: since)
            reportExtensionHistoryRemoval(removed, profileID: profileID, allHistory: since.timeIntervalSince1970 <= 0)
        }
        return true
    }

    func extensionTopSites() async -> [(url: URL, title: String)] {
        guard let window = activeWindow, !window.currentSpace.isPrivate, window.currentTab?.isPrivate != true else { return [] }
        let spaceID = window.currentSpace.id, profileID = window.currentSpace.websiteProfileID
        let sites = await profileHistory.store(for: profileID).topSites(limit: 10)
        guard activeWindow === window, window.currentSpace.id == spaceID, window.currentSpace.websiteProfileID == profileID,
              !window.currentSpace.isPrivate, window.currentTab?.isPrivate != true else { return [] }
        return sites.compactMap { site in
            guard site.frecency > 0, ["http", "https"].contains(site.url.scheme?.lowercased() ?? ""),
                  var parts = URLComponents(url: site.url, resolvingAgainstBaseURL: false), parts.host != nil else { return nil }
            parts.user = nil; parts.password = nil
            return parts.url.map { (url: $0, title: site.title) }
        }
    }

    func extensionHistory(text: String, start: Date, end: Date, limit: Int) async -> [EngineHistoryEntry] {
        guard let window = activeWindow, !window.currentSpace.isPrivate, window.currentTab?.isPrivate != true else { return [] }
        let spaceID = window.currentSpace.id, profileID = window.currentSpace.websiteProfileID
        let entries = await profileHistory.store(for: profileID).extensionHistory(matching: text, start: start, end: end, limit: limit)
        guard activeWindow === window, window.currentSpace.id == spaceID, window.currentSpace.websiteProfileID == profileID,
              !window.currentSpace.isPrivate, window.currentTab?.isPrivate != true else { return [] }
        return entries.compactMap { entry in
            guard var parts = URLComponents(url: entry.url, resolvingAgainstBaseURL: false),
                  ["http", "https"].contains(parts.scheme?.lowercased() ?? ""), parts.host != nil else { return nil }
            parts.user = nil; parts.password = nil
            return parts.url.map { EngineHistoryEntry(url: $0, title: entry.title, visitCount: entry.visitCount, lastVisit: entry.lastVisit) }
        }
    }

    private func historyProfileIsActive(_ profileID: UUID?) -> Bool {
        guard let window = activeWindow, !window.currentSpace.isPrivate, window.currentTab?.isPrivate != true else { return false }
        return window.currentSpace.websiteProfileID == profileID
    }

    private func extensionHistoryURL(_ url: URL) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""), parts.host != nil else { return nil }
        parts.user = nil; parts.password = nil
        return parts.url
    }

    func reportExtensionHistoryVisit(_ url: URL, profileID: UUID?) async {
        guard (engine as? WebKitEngine)?.hasExtensionHistoryRecipients == true, historyProfileIsActive(profileID),
              let entry = await profileHistory.store(for: profileID).extensionHistoryEntry(for: url),
              historyProfileIsActive(profileID), let clean = extensionHistoryURL(entry.url) else { return }
        (engine as? WebKitEngine)?.extensionHistoryEvent(kind: "visited", detail: ["id": clean.absoluteString,
            "url": clean.absoluteString, "title": entry.title, "lastVisitTime": entry.lastVisit.timeIntervalSince1970 * 1000,
            "visitCount": entry.visitCount, "typedCount": 0])
    }

    func mutateExtensionHistory(_ mutation: EngineHistoryMutation) async -> Bool {
        guard let window = activeWindow, !window.currentSpace.isPrivate, window.currentTab?.isPrivate != true else { return false }
        let profileID = window.currentSpace.websiteProfileID
        let store = profileHistory.store(for: profileID)
        switch mutation {
        case .add(let url):
            await store.recordVisit(url: url, title: "", source: .link)
            await reportExtensionHistoryVisit(url, profileID: profileID)
        case .removeURL(let url):
            let removed = await store.removeExtensionVisits(url: url)
            scheduleSave()
            reportExtensionHistoryRemoval(removed, profileID: profileID, allHistory: false)
        case .removeRange(let start, let end):
            let removed = await store.removeExtensionVisits(start: start, end: end)
            scheduleSave()
            reportExtensionHistoryRemoval(removed, profileID: profileID, allHistory: false)
        case .removeAll:
            let removed = await store.removeExtensionVisits()
            scheduleSave()
            reportExtensionHistoryRemoval(removed, profileID: profileID, allHistory: true)
        }
        return true
    }

    func removeHistoryVisits(_ urls: Set<URL>, profileID: UUID?) async {
        let removed = await profileHistory.store(for: profileID).removeVisits(at: urls)
        scheduleSave()
        reportExtensionHistoryRemoval(removed, profileID: profileID, allHistory: false)
    }

    private func reportExtensionHistoryRemoval(_ urls: [URL], profileID: UUID?, allHistory: Bool) {
        guard !urls.isEmpty, historyProfileIsActive(profileID) else { return }
        let clean = allHistory ? [] : urls.compactMap { extensionHistoryURL($0)?.absoluteString }
        (engine as? WebKitEngine)?.extensionHistoryEvent(kind: "removed", detail: ["allHistory": allHistory, "urls": clean])
    }

    var extensionClosedSessions: [EngineClosedSession] {
        recentlyClosed.reversed().compactMap { tab in
            guard !tab.isPrivate, let url = tab.url,
                  var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  ["http", "https"].contains(parts.scheme?.lowercased() ?? ""), parts.host != nil else { return nil }
            parts.user = nil; parts.password = nil
            guard let clean = parts.url else { return nil }
            return EngineClosedSession(id: tab.id, url: clean, title: tab.displayTitle,
                                       index: recentlyClosedPositions[tab.id]?.index ?? 0, closedAt: recentlyClosedAt[tab.id] ?? .now)
        }
    }

    func restoreExtensionSession(_ id: UUID?) -> EngineClosedSession? {
        guard let window = activeWindow, !window.currentSpace.isPrivate, window.currentTab?.isPrivate != true,
              let session = id.flatMap({ wanted in extensionClosedSessions.first { $0.id == wanted } }) ?? (id == nil ? extensionClosedSessions.first : nil),
              let entry = popRecentlyClosed(session.id) else { return nil }
        let target = regularSpaces.first { $0.id == entry.spaceID } ?? window.currentSpace
        entry.tab.windowKey = window.windowKey
        target.today.insert(entry.tab, at: min(max(0, entry.index ?? 0), target.today.count))
        entry.tab.lastActive = .now
        window.select(entry.tab)
        scheduleSave()
        return session
    }

    func extensionSearchURL(_ text: String) -> URL? {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= 8_192 else { return nil }
        let url = settings.searchEngine.searchURL(for: query)
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return url
    }

    func searchFromExtension(_ text: String, disposition: String) -> Bool {
        guard let url = extensionSearchURL(text), let window = activeWindow,
              !window.currentSpace.isPrivate, window.currentTab?.isPrivate != true else { return false }
        switch disposition {
        case "CURRENT_TAB":
            window.navigate(to: url, replacing: true, source: .link)
        case "NEW_TAB":
            window.newTab(url: url, in: window.currentSpace, source: .link)
        case "NEW_WINDOW":
            openWindow(.externalLink(url, spaceID: window.currentSpace.id))
        default: return false
        }
        return true
    }

    var extensionWindows: [EngineWindowInfo] {
        let focused = activeWindow
        let ordered = focused.map { f in [f] + windows.filter { $0 !== f } } ?? windows
        return ordered.map { w in
            let space = w.currentSpace
            return EngineWindowInfo(id: w.id,
                                    pages: space.allTabs.filter(w.lists).compactMap { existingController(for: $0)?.page },
                                    activePage: w.currentTab.flatMap { existingController(for: $0)?.page },
                                    isFocused: w === focused, isPrivate: space.isPrivate || w.currentTab?.isPrivate == true,
                                    frame: w.nsWindow?.frame ?? .zero)
        }
    }

    /// chrome.sidePanel.open, or a toolbar click on an extension that asked for its panel instead.
    func showExtensionPanel(extensionID: String, pageURL: URL? = nil) -> Bool {
        let id = "ext:" + extensionID
        if workbench.tool(id) == nil, pageURL != nil,
           let ext = (extensions.first(where: { $0.id == extensionID })
                      ?? engine.extensions.first(where: { $0.id == extensionID })) {
            BuiltInTools.registerPanel(for: ext, in: workbench)
        }
        guard workbench.tool(id) != nil, let window = activeWindow else { return false }
        if let pageURL { workbench.setExtensionPanelPage(pageURL, for: extensionID) }
        window.showPanel(id)
        return true
    }

    func openExtensionPanels(extensionID: String) -> [URL] {
        shownExtensionPanels[extensionID].map { [$0] } ?? []
    }

    func focusExtensionWindow(_ id: UUID) {
        windows.first { $0.id == id }?.nsWindow?.makeKeyAndOrderFront(nil)
    }

    func openExtensionTab(url: URL?, windowID: UUID?, active: Bool) -> (any EnginePage)? {
        openExtensionTab(url: url, windowID: windowID, active: active, pinned: false)
    }

    func openExtensionTab(url: URL?, windowID: UUID?, active: Bool, pinned: Bool) -> (any EnginePage)? {
        guard let window = windows.first(where: { $0.id == windowID }) ?? activeWindow else { return nil }
        guard !pinned || !window.currentSpace.isPrivate else { return nil }
        // The page is made with its URL, so an extension page gets the web view setup it needs.
        let tab = BrowserTab(url: url, isPrivate: window.currentSpace.isPrivate)
        tab.windowKey = window.windowKey
        window.currentSpace.today.insert(tab, at: 0)
        if pinned { togglePinned(tab) }
        let page = controller(for: tab).page
        if active {
            window.select(tab)
            // WebKit needs a real tab object to return to the extension. Let the user fill that
            // blank tab through Ark's command bar instead of creating a second tab on submit.
            if url == nil && !pinned { window.showCommandBar(.editCurrent) }
        }
        scheduleSave()
        return page
    }

    func isExtensionTabPinned(_ page: any EnginePage) -> Bool { tab(showing: page)?.isPinned ?? false }

    func setExtensionTabPinned(_ page: any EnginePage, pinned: Bool) -> Bool {
        guard let tab = tab(showing: page), space(containing: tab) != nil else { return false }
        if tab.isPinned == pinned { return true }
        guard !tab.isPrivate else { return false }
        togglePinned(tab)
        return tab.isPinned == pinned
    }

    func activateExtensionTab(_ page: any EnginePage) {
        guard let tab = tab(showing: page) else { return }
        (window(showing: tab) ?? activeWindow)?.select(tab)
    }

    func closeExtensionTab(_ page: any EnginePage) {
        guard let tab = tab(showing: page) else { return }
        (window(showing: tab) ?? activeWindow)?.close(tab)
    }

    private func tab(showing page: any EnginePage) -> BrowserTab? {
        controllers.values.first { $0.page === page }?.tab
    }
}

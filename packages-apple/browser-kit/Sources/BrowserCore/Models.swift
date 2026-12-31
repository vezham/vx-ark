import Foundation
import CoreGraphics
import Observation
import Suggest

@MainActor @Observable
public final class BrowserTab: Identifiable {
    public let id: UUID
    public var url: URL?
    public var title: String
    public var isPinned: Bool {
        didSet {
            if isPinned {
                todayGroup = nil
                mirroredTabID = nil
                // A Today tab can retain the old tab ID after its pin was handed over.
                // A fresh pin therefore needs its own shared identity.
                if !oldValue && syncPinID == nil { syncPinID = UUID() }
            }
            else if oldValue { pinAsRow = nil; syncPinID = nil; restartArchiveTimer() }
        }
    }
    /// Stable shared identity when a pin's live tab has been replaced locally.
    /// Older pins use their tab ID and do not need a separate value.
    public var syncPinID: UUID?
    public var todayGroup: TodayTabGroup? {
        didSet { if oldValue != nil && todayGroup == nil { restartArchiveTimer() } }
    }
    /// The page a pinned tab returns to when its icon is clicked after it wanders elsewhere.
    public var pinnedHomeURL: URL? = nil
    /// Nil uses the platform’s default layout for pins.
    public var pinAsRow: Bool? = nil
    public var lastActive: Date
    /// Separate from recent-tab ordering. Older snapshots use lastActive.
    public var archiveTimerStartedAt: Date?
    public var archiveInfo: TabArchiveInfo?
    public func restartArchiveTimer() { archiveTimerStartedAt = .now }
    /// WKWebView.interactionState (back/forward list + scroll), saved when the web view is evicted.
    public var interactionState: Data?
    public var websiteSessionProfileID: UUID?
    public var isPrivate: Bool
    /// Set when the tab was opened from a favourite: it belongs to that favourite's tile and stays
    /// out of the Today list.
    public var favoriteID: UUID? {
        didSet {
            if favoriteID != nil { mirroredTabID = nil }
            if oldValue != nil && favoriteID == nil { restartArchiveTimer() }
        }
    }
    /// The Mac window this Today tab belongs to, so each window keeps its own Today list (like Arc).
    /// Pinned and favourite tabs ignore it: every window shares those. Nil, or a window that isn't
    /// open, means any window may take the tab. iOS has one window and ignores it.
    public var windowKey: UUID?
    /// Local identity shared by separate Mac window instances of the same ordinary Today tab.
    /// This is session metadata, not a cross-device identity.
    public var mirroredTabID: UUID?
    /// A name you gave the tab (double-click it in the sidebar). Shown instead of the page's title.
    public var customTitle: String? {
        didSet { if oldValue?.isEmpty == false && customTitle?.isEmpty != false { restartArchiveTimer() } }
    }
    /// A user-chosen emoji or symbol for the sidebar tab.
    public var customIcon: String?
    /// A private tab’s keep-awake choice never enters a snapshot.
    public var privateAwakeHost: String?

    public var awakeSiteHost: String? {
        guard let url, ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url.host?.lowercased()
    }
    public internal(set) var pinFolderID: UUID?

    #if os(macOS)
    /// True while the Mac browser owns a page controller for this tab. Never persisted.
    public var hasLiveMacPage = false
    #endif
    #if os(iOS)
    /// True while the mobile WebView pool owns this tab's session. Never persisted.
    public internal(set) var hasLiveMobilePage = false
    #endif

    // Live state mirrored from the web view (not persisted).
    public var estimatedProgress: Double = 0
    public var isLoading = false
    public var canGoBack = false
    public var canGoForward = false
    /// Bottom bar collapsed to a small pill because the page is being scrolled down.
    public var isChromeCompact = false
    /// Set when the last load failed; the page area shows an error page with Retry.
    public var loadError: LoadError?
    /// Whether the current page was requested as the desktop site.
    public var isDesktopSite = false
    /// The colour WebKit shows beyond the page's edges. Nil until the page says.
    public var pageBackground: CGColor?
    /// A new web view hasn't drawn its page yet, so show the tab's last picture over it.
    public var isAwaitingFirstPaint = false
    /// The page has the camera or microphone on: the tab is in a call. Nil otherwise.
    public var call: TabCall?
    /// Live playback state and the user's tab-level mute choice; neither is persisted.
    public var isPlayingAudio = false {
        didSet {
            if isPlayingAudio != oldValue {
                if isPlayingAudio { audioStartedAt = .now }
                else if !isBackgroundPlaybackPaused { audioStartedAt = nil }
            }
        }
    }
    public private(set) var audioStartedAt: Date?
    public var isBackgroundPlaybackPaused = false
    public var isAudioMuted = false
    /// The page's zoom (1 = actual size), for the address bar's zoom badge. The engine's own value
    /// can't be observed, so the Mac app keeps this one in step whenever it zooms.
    public var pageZoom: Double = 1

    public init(id: UUID = UUID(), url: URL?, title: String = "", isPinned: Bool = false,
                lastActive: Date = .now, interactionState: Data? = nil, isPrivate: Bool = false) {
        self.id = id
        self.url = url
        self.title = title
        self.isPinned = isPinned
        self.lastActive = lastActive
        self.interactionState = interactionState
        self.isPrivate = isPrivate
    }

    public var displayTitle: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        if !title.isEmpty { return title }
        if let url { return URLNormalizer.displayHost(url) }
        return "New Tab"
    }

    /// Whether the pin has navigated away from its original address.
    public var canReturnToPinnedPage: Bool {
        guard isPinned, let home = pinnedHomeURL, let url, home.absoluteString != url.absoluteString else { return false }
        func withNormalizedRoot(_ url: URL) -> String {
            guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                return url.absoluteString
            }
            if components.percentEncodedPath == "/" { components.percentEncodedPath = "" }
            return components.string ?? url.absoluteString
        }
        return withNormalizedRoot(home) != withNormalizedRoot(url)
    }
}

/// What a tab in a call is using, for the badge that leads back to it.
public struct TabCall: Equatable, Sendable {
    /// The camera is on.
    public var camera: Bool
    /// The microphone is on (false when it's muted or off).
    public var microphone: Bool

    public init(camera: Bool, microphone: Bool) {
        self.camera = camera
        self.microphone = microphone
    }
}

@MainActor @Observable
public final class Space: Identifiable {
    public let id: UUID
    public var name: String
    /// SF Symbol name
    public var symbol: String
    /// Index into the app's space colour palette.
    public var colorIndex: Int
    /// The Mac's space theme, on top of `colorIndex` (the iPhone app keeps to the palette). Nil fields fall
    /// back to the palette colour's defaults.
    /// The colour's hue in degrees, 0...360.
    public var gradient: SpaceGradient?
    public var themeHue: Double?
    /// How light or dark the colour sits, 0 (lighter) to 1 (darker), within the window's light or dark range.
    public var themeShade: Double?
    /// "light" or "dark" keeps the space's whole window in that appearance. Nil follows Ark's setting.
    public var appearance: String?
    public var pinned: [BrowserTab] {
        didSet {
            pinPositions = nil
            invalidatePinGrouping()
        }
    }
    @ObservationIgnored private var pinPositions: [UUID: Int]?
    public internal(set) var pinFolders: [PinFolder] = []
    @ObservationIgnored var liveFolderRefreshTimes: [UUID: Date] = [:]
    @ObservationIgnored var refreshingLiveFolderIDs: Set<UUID> = []
    public var today: [BrowserTab]
    public var selectedTabID: UUID?
    public private(set) var websiteProfileRevision: UInt64 = 0
    public var websiteProfileID: UUID? {
        didSet { if websiteProfileID != oldValue { websiteProfileRevision &+= 1 } }
    }
    /// A shared Space was removed elsewhere while this device still had local Today tabs open.
    /// The retained Space stays on this device and is omitted from browser sync.
    public var isSyncLocalOnly = false
    public internal(set) var splitPair: TabSplitPair?
    public var isSidebarOpen: Bool
    public var pinsCollapsed = false
    /// The Private space: shows in the spaces list only while it has tabs, and is never saved.
    public let isPrivate: Bool

    public init(id: UUID = UUID(), name: String, symbol: String = "circle.fill", colorIndex: Int = 0,
                pinned: [BrowserTab] = [], today: [BrowserTab] = [], selectedTabID: UUID? = nil, isSidebarOpen: Bool = true,
                isPrivate: Bool = false, isSyncLocalOnly: Bool = false) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.colorIndex = colorIndex
        self.pinned = pinned
        self.today = today
        self.selectedTabID = selectedTabID
        self.isSidebarOpen = isSidebarOpen
        self.isPrivate = isPrivate
        self.isSyncLocalOnly = isSyncLocalOnly
    }

    public var allTabs: [BrowserTab] { pinned + today }

    // The root list and the nested list share a single pass over the pins.
    // Observe membership even on a cache hit. Folder expansion, selection and
    // page navigation don't change this grouping or the order within a folder.
    @ObservationIgnored private var pinGrouping: [UUID?: [BrowserTab]]?

    var pinsByFolder: [UUID?: [BrowserTab]] {
        access(keyPath: \.pinsByFolder)
        if let pinGrouping { return pinGrouping }
        let groups = Dictionary(grouping: pinned, by: \.pinFolderID)
        pinGrouping = groups
        return groups
    }

    func invalidatePinGrouping() {
        guard pinGrouping != nil else { return }
        withMutation(keyPath: \.pinsByFolder) { pinGrouping = nil }
    }

    /// Split panes and the selected tab are resolved many times per frame. Observe the
    /// array even on a cache hit so replacing or moving a pin still updates every view.
    public func tab(id: UUID) -> BrowserTab? {
        let pins = pinned
        if pinPositions == nil {
            var positions = [UUID: Int](minimumCapacity: pins.count)
            for (index, tab) in pins.enumerated() where positions[tab.id] == nil {
                positions[tab.id] = index
            }
            pinPositions = positions
        }
        if let index = pinPositions?[id] { return pins[index] }
        return today.first { $0.id == id }
    }

    /// Today's tabs as the sidebar lists them: without the ones a favourite tile holds.
    public var listedToday: [BrowserTab] { today.filter { $0.favoriteID == nil } }

    public var selectedTab: BrowserTab? {
        selectedTabID.flatMap { tab(id: $0) }
    }

    public func recentTabs(limit: Int) -> [BrowserTab] {
        guard limit > 0 else { return [] }
        let selected = selectedTabID
        return Array(allTabs.sorted { left, right in
            if (left.id == selected) != (right.id == selected) { return left.id == selected }
            return left.lastActive > right.lastActive
        }.prefix(limit))
    }

    public var splitCandidates: [BrowserTab] {
        guard let current = selectedTab, isSplittable(current) else { return [] }
        return allTabs.filter { $0.id != current.id && isSplittable($0) }
    }

    public var activeSplitTabs: (BrowserTab, BrowserTab)? {
        guard let members = activeSplitMembers, members.count == 2 else { return nil }
        return (members[0], members[1])
    }

    public var activeSplitMembers: [BrowserTab]? {
        guard let pair = splitPair, let selectedTabID, pair.contains(selectedTabID) else { return nil }
        return splitTabs(for: pair)
    }

    public var additionalSplitCandidates: [BrowserTab] {
        guard let split = splitPair, activeSplitMembers != nil, split.tabs.count < TabSplitPair.maxPanes else { return [] }
        return splitCandidates.filter { !split.contains($0.id) }
    }

    /// A split can be represented as one sidebar row only while every member is visible in the
    /// same list. Pinned members must also belong to the same folder.
    public func splitMembers(in list: [BrowserTab]) -> [BrowserTab]? {
        guard let members = splitGroup(in: list),
              let first = members.first,
              members.allSatisfy({ member in
                  member.favoriteID == nil && member.isPinned == first.isPinned
                      && member.url?.scheme.map { ["http", "https"].contains($0.lowercased()) } == true
                      && (!first.isPinned || member.pinFolderID == first.pinFolderID)
              }) else { return nil }
        return members
    }

    /// Returns every live split pane in pair order, including panes currently in different lists.
    public func splitGroup(in list: [BrowserTab]) -> [BrowserTab]? {
        guard let splitPair, splitPair.tabs.count > 1, Set(splitPair.tabs).count == splitPair.tabs.count else { return nil }
        let members = splitPair.tabs.compactMap { id in list.first { $0.id == id } }
        guard members.count == splitPair.tabs.count,
              members.allSatisfy({ isSplittable($0) }) else { return nil }
        return members
    }

    /// Keeps the first visible pane as the row and hides the other pane rows.
    public func sidebarRowsCollapsingSplit(_ list: [BrowserTab]) -> [BrowserTab] {
        guard let members = splitMembers(in: list), let firstVisible = list.first(where: { tab in members.contains { $0.id == tab.id } }) else {
            return list
        }
        let ids = Set(members.map(\.id))
        return list.filter { !ids.contains($0.id) || $0.id == firstVisible.id }
    }

    /// A folded group keeps its visible panes, or its first listed tab when it is in the background.
    public func sidebarTodayRows(_ list: [BrowserTab], foldedGroups: Set<UUID>, visibleTabs: Set<UUID>) -> [BrowserTab] {
        let rows = sidebarRowsCollapsingSplit(list)
        var visible = visibleTabs
        guard !foldedGroups.isEmpty else { return rows }
        if let members = splitMembers(in: list), members.contains(where: { visible.contains($0.id) }) {
            visible.formUnion(members.map(\.id))
        }
        return todayRows(rows, foldedGroups: foldedGroups, visibleTabs: visible)
    }

    /// Mobile shows split panes as individual cards, including when their group is folded.
    public func mobileTodayRows(foldedGroups: Set<UUID>) -> [BrowserTab] {
        guard !foldedGroups.isEmpty else { return today }
        let visible = activeSplitMembers?.map(\.id) ?? selectedTabID.map { [$0] } ?? []
        return todayRows(today, foldedGroups: foldedGroups, visibleTabs: Set(visible))
    }

    private func todayRows(_ rows: [BrowserTab], foldedGroups: Set<UUID>, visibleTabs: Set<UUID>) -> [BrowserTab] {
        let activeGroups = Set(rows.compactMap { visibleTabs.contains($0.id) ? $0.todayGroup?.id : nil })
        var encountered = Set<UUID>()
        return rows.filter { tab in
            guard let id = tab.todayGroup?.id, foldedGroups.contains(id) else { return true }
            if activeGroups.contains(id) { return visibleTabs.contains(tab.id) }
            return encountered.insert(id).inserted
        }
    }

    @discardableResult
    public func splitWith(_ tab: BrowserTab) -> Bool {
        guard let current = selectedTab, splitCandidates.contains(where: { $0 === tab }) else { return false }
        splitPair = TabSplitPair(first: current.id, second: tab.id)
        return true
    }

    public func separateTabs() { splitPair = nil }

    @discardableResult
    public func addToSplit(_ tab: BrowserTab) -> Bool {
        guard var split = splitPair, additionalSplitCandidates.contains(where: { $0 === tab }) else { return false }
        split.setTabs(split.tabs + [tab.id])
        splitPair = split
        return true
    }

    @discardableResult public func detachSplitMember(_ id: UUID) -> UUID? {
        guard var split = splitPair, let index = split.tabs.firstIndex(of: id) else { return nil }
        var survivors = split.tabs
        survivors.remove(at: index)
        let neighbor = activeSplitMembers == nil ? nil : survivors[min(index, survivors.count - 1)]
        splitPair = nil
        if survivors.count >= 2 {
            var shares = split.shares
            shares.remove(at: index)
            let total = shares.reduce(0, +)
            split.setTabs(survivors)
            split.setShares(shares.map { $0 / total })
            if splitTabs(for: split) != nil { splitPair = split }
        }
        return neighbor
    }

    public func resizeSplit(to fraction: Double) {
        guard fraction.isFinite, activeSplitTabs != nil else { return }
        splitPair?.fraction = min(0.75, max(0.25, fraction))
    }

    public func resizeSplit(after index: Int, by delta: Double) {
        guard var split = splitPair, activeSplitMembers != nil else { return }
        split.setShares(split.resizedShares(after: index, by: delta))
        splitPair = split
    }

    private func isSplittable(_ tab: BrowserTab) -> Bool {
        guard !isPrivate, !tab.isPrivate, tab.favoriteID == nil,
              let scheme = tab.url?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    private func splitTabs(for pair: TabSplitPair) -> [BrowserTab]? {
        let ids = pair.tabs
        guard ids.count <= TabSplitPair.maxPanes, Set(ids).count == ids.count else { return nil }
        let members = ids.compactMap(splitMember)
        return members.count == ids.count ? members : nil
    }

    private func splitMember(_ id: UUID) -> BrowserTab? {
        let tab = pinned.first { $0.id == id } ?? today.first { $0.id == id }
        guard let tab, isSplittable(tab) else { return nil }
        return tab
    }
}

public struct TabSplitPair: Codable, Equatable, Sendable {
    static let maxPanes = 4
    public internal(set) var first: UUID
    public internal(set) var second: UUID
    public internal(set) var fraction: Double = 0.5
    private var additional: [UUID]?
    private var customShares: [Double]?

    init(first: UUID, second: UUID, fraction: Double = 0.5) {
        self.first = first
        self.second = second
        self.fraction = fraction
    }

    public var tabs: [UUID] { [first, second] + (additional ?? []) }
    private var minimumShare: Double { tabs.count > 2 ? 0.16 : 0.25 }

    public var shares: [Double] {
        let count = tabs.count
        if count == 2 {
            let first = min(0.75, max(0.25, fraction.isFinite ? fraction : 0.5))
            return [first, 1 - first]
        }
        guard let customShares, customShares.count == count,
              customShares.allSatisfy({ $0.isFinite && $0 >= minimumShare - 0.0001 }),
              abs(customShares.reduce(0, +) - 1) < 0.0001 else {
            return Array(repeating: 1 / Double(count), count: count)
        }
        return customShares
    }

    public func contains(_ id: UUID) -> Bool { tabs.contains(id) }

    public func resizedShares(after index: Int, by delta: Double) -> [Double] {
        var shares = self.shares
        guard index >= 0, index + 1 < shares.count, delta.isFinite else { return shares }
        let change = min(shares[index + 1] - minimumShare, max(minimumShare - shares[index], delta))
        shares[index] += change
        shares[index + 1] -= change
        return shares
    }

    mutating func setTabs(_ tabs: [UUID]) {
        first = tabs[0]
        second = tabs[1]
        additional = tabs.count > 2 ? Array(tabs.dropFirst(2)) : nil
        fraction = 0.5
        customShares = nil
    }

    mutating func setShares(_ shares: [Double]) {
        if shares.count == 2 {
            fraction = min(0.75, max(0.25, shares[0]))
            customShares = nil
        } else {
            customShares = shares
        }
    }
}

// MARK: - Settings

/// A profile's preferred service for creating documents. An unset value means no preference.
public enum NewDocumentProvider: String, Codable, CaseIterable, Sendable {
    case confluence, googleDocs, notion, word

    public var title: String {
        switch self {
        case .confluence: "Confluence Page"
        case .googleDocs: "Google Doc"
        case .notion: "Notion Page"
        case .word: "Word Doc"
        }
    }

    public var creationURL: URL {
        switch self {
        case .confluence: URL(string: "https://confluence.new")!
        case .googleDocs: URL(string: "https://docs.google.com/create")!
        case .notion: URL(string: "https://www.notion.so/new")!
        case .word: URL(string: "https://word.new")!
        }
    }
}

public struct WebsiteProfile: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public private(set) var name: String
    public var newDocumentProvider: NewDocumentProvider?

    public init?(name: String) {
        self.init(id: UUID(), name: name)
    }

    public init?(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        self.id = id
        self.name = String(trimmed.prefix(80))
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        // A provider added by a newer client must not prevent the profile from loading.
        newDocumentProvider = try? values.decode(NewDocumentProvider.self, forKey: .newDocumentProvider)
    }

    @discardableResult
    public mutating func rename(to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        self.name = String(trimmed.prefix(80))
        return true
    }
}

public struct BrowserSettings: Codable, Equatable, Sendable {
    public var searchEngine: SearchEngine = .google
    public var searchShortcuts: [SearchShortcut] = []
    /// Send typed text to the search engine for suggestions. Off = local suggestions only.
    public var remoteSuggestions = true
    /// Keep Ark's blended suggestions by default; optionally ask only the chosen engine.
    public var suggestionsFromSelectedEngineOnly = false
    public var returnOpensTopPlace = false
    /// Today tabs untouched for this many hours move to the archive.
    public var archiveAfterHours: Double = 12
    public var automaticArchiveInterval: TimeInterval? {
        let seconds = archiveAfterHours * 3600
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }

    /// A stored split may span pins and Today tabs, or overlap another window's split.
    /// Remove a whole split from consideration if any member must stay.
    @MainActor public func archivableTabIDs(in space: Space, now: Date, splits: [[UUID]],
                                            isInUse: (BrowserTab) -> Bool) -> Set<UUID> {
        guard let interval = automaticArchiveInterval, !space.isPrivate else { return [] }
        let due = Set(space.today.filter { tab in
            tab.id != space.selectedTabID && tab.url != nil && !tab.isPrivate && !tab.isPinned
                && tab.favoriteID == nil && tab.customTitle?.isEmpty != false && tab.todayGroup == nil
                && tab.call == nil && !tab.isPlayingAudio && !tab.isLoading && !self.keepsAwake(tab)
                && now.timeIntervalSince(max(tab.lastActive, tab.archiveTimerStartedAt ?? tab.lastActive)) > interval && !isInUse(tab)
        }.map(\.id))
        return Self.wholeSplitCandidates(due, splits: splits)
    }

    public static func wholeSplitCandidates(_ candidates: Set<UUID>, splits: [[UUID]]) -> Set<UUID> {
        var due = candidates
        var previousCount: Int
        repeat {
            previousCount = due.count
            for split in splits where !split.allSatisfy(due.contains) { due.subtract(split) }
        } while due.count != previousCount
        return due
    }

    public var keepAwakeHosts: Set<String> = []

    @MainActor public func keepsAwake(_ tab: BrowserTab) -> Bool {
        guard let host = tab.awakeSiteHost else { return false }
        return tab.isPrivate ? tab.privateAwakeHost == host : keepAwakeHosts.contains(host)
    }

    @MainActor public mutating func toggleKeepAwake(_ tab: BrowserTab) {
        guard let host = tab.awakeSiteHost else { return }
        if tab.isPrivate {
            tab.privateAwakeHost = tab.privateAwakeHost == host ? nil : host
        } else if !keepAwakeHosts.insert(host).inserted {
            keepAwakeHosts.remove(host)
        }
    }

    /// Mac releases ready, inactive WebViews after this many minutes. Zero disables idle unloading.
    public var unloadIdlePagesAfterMinutes: Double = 30
    /// Block ads and trackers with the built-in content rule list.
    public var blockContent = true
    /// Where links from other apps open.
    public var externalLinksSpaceID: UUID?
    public var linkRoutingEnabled = false
    public var linkRoutingRules: [RouteRule] = []
    public var websiteProfiles: [WebsiteProfile] = []
    /// The default website profile has no WebsiteProfile record.
    public var defaultNewDocumentProvider: NewDocumentProvider?
    /// Ask for desktop sites on the inner display (like iPad Safari) and mobile sites when folded.
    public var desktopSitesWhenUnfolded = true
    /// Per-site "Request Desktop/Mobile Site" choices, keyed by host. true = desktop.
    public var siteDesktopOverrides: [String: Bool] = [:]
    /// Remembered camera/microphone/motion answers, keyed by host then permission.
    public var sitePermissions: [String: [String: Bool]] = [:]
    /// Hosts whose ordinary reloads bypass cached resources on Mac.
    public var reloadWithoutCacheHosts: Set<String> = []
    /// Hosts where the Mac developer controls are visible.
    public var developerModeHosts: Set<String> = []
    public var developerModeDisabledHosts: Set<String> = []
    public var developerModeLocalSites = true
    /// Click "Reject" on cookie banners automatically (DuckDuckGo's autoconsent).
    public var declineCookieBanners = true
    /// Strip tracking parameters (utm_*, fbclid…) from links before they load.
    public var cleanLinks = true
    public var cleanClickIDsOnly = false
    /// Which filter lists feed the ad/tracker blocker, when `blockContent` is on.
    public var filterGroups: Set<FilterGroup> = Set(FilterGroup.allCases)
    /// Sites where blocking (ads, trackers, cookie banners) is switched off. Hosts.
    public var blockingDisabledHosts: Set<String> = []
    /// Hosts where videos stay inline when automatically leaving a tab or app.
    public var automaticPiPDisabledHosts: Set<String> = []
    /// Exact leaf certificates the user chose to trust, keyed by normalized host and port.
    public var certificateExceptions: [String: String] = [:]

    public init() {}

    /// A nil ID denotes the default profile; an unknown ID has no configured provider.
    public func newDocumentProvider(for profileID: UUID?) -> NewDocumentProvider? {
        guard let profileID else { return defaultNewDocumentProvider }
        return websiteProfiles.first { $0.id == profileID }?.newDocumentProvider
    }

    /// Returns false for a profile that no longer exists.
    @discardableResult
    public mutating func setNewDocumentProvider(_ provider: NewDocumentProvider?, for profileID: UUID?) -> Bool {
        guard let profileID else {
            defaultNewDocumentProvider = provider
            return true
        }
        guard let index = websiteProfiles.firstIndex(where: { $0.id == profileID }) else { return false }
        websiteProfiles[index].newDocumentProvider = provider
        return true
    }

    /// True when the user turned blockers off for this host (or a parent domain of it).
    public func blockingDisabled(for host: String?) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        return blockingDisabledHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    public init(from decoder: any Decoder) throws {
        // Decode field by field so settings saved by older builds still load.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        searchEngine = try c.decodeIfPresent(SearchEngine.self, forKey: .searchEngine) ?? .google
        searchShortcuts = try c.decodeIfPresent([SearchShortcut].self, forKey: .searchShortcuts) ?? []
        returnOpensTopPlace = try c.decodeIfPresent(Bool.self, forKey: .returnOpensTopPlace) ?? false
        remoteSuggestions = try c.decodeIfPresent(Bool.self, forKey: .remoteSuggestions) ?? true
        suggestionsFromSelectedEngineOnly = try c.decodeIfPresent(Bool.self, forKey: .suggestionsFromSelectedEngineOnly) ?? false
        keepAwakeHosts = try c.decodeIfPresent(Set<String>.self, forKey: .keepAwakeHosts) ?? []
        archiveAfterHours = try c.decodeIfPresent(Double.self, forKey: .archiveAfterHours) ?? 12
        unloadIdlePagesAfterMinutes = try c.decodeIfPresent(Double.self, forKey: .unloadIdlePagesAfterMinutes) ?? 30
        blockContent = try c.decodeIfPresent(Bool.self, forKey: .blockContent) ?? true
        externalLinksSpaceID = try c.decodeIfPresent(UUID.self, forKey: .externalLinksSpaceID)
        linkRoutingEnabled = try c.decodeIfPresent(Bool.self, forKey: .linkRoutingEnabled) ?? false
        linkRoutingRules = try c.decodeIfPresent([RouteRule].self, forKey: .linkRoutingRules) ?? []
        websiteProfiles = try c.decodeIfPresent([WebsiteProfile].self, forKey: .websiteProfiles) ?? []
        defaultNewDocumentProvider = try? c.decode(NewDocumentProvider.self, forKey: .defaultNewDocumentProvider)
        desktopSitesWhenUnfolded = try c.decodeIfPresent(Bool.self, forKey: .desktopSitesWhenUnfolded) ?? true
        siteDesktopOverrides = try c.decodeIfPresent([String: Bool].self, forKey: .siteDesktopOverrides) ?? [:]
        sitePermissions = try c.decodeIfPresent([String: [String: Bool]].self, forKey: .sitePermissions) ?? [:]
        reloadWithoutCacheHosts = try c.decodeIfPresent(Set<String>.self, forKey: .reloadWithoutCacheHosts) ?? []
        developerModeHosts = try c.decodeIfPresent(Set<String>.self, forKey: .developerModeHosts) ?? []
        developerModeDisabledHosts = try c.decodeIfPresent(Set<String>.self, forKey: .developerModeDisabledHosts) ?? []
        developerModeLocalSites = try c.decodeIfPresent(Bool.self, forKey: .developerModeLocalSites) ?? true
        declineCookieBanners = try c.decodeIfPresent(Bool.self, forKey: .declineCookieBanners) ?? true
        cleanLinks = try c.decodeIfPresent(Bool.self, forKey: .cleanLinks) ?? true
        cleanClickIDsOnly = try c.decodeIfPresent(Bool.self, forKey: .cleanClickIDsOnly) ?? false
        filterGroups = try c.decodeIfPresent(Set<FilterGroup>.self, forKey: .filterGroups) ?? Set(FilterGroup.allCases)
        blockingDisabledHosts = try c.decodeIfPresent(Set<String>.self, forKey: .blockingDisabledHosts) ?? []
        automaticPiPDisabledHosts = try c.decodeIfPresent(Set<String>.self, forKey: .automaticPiPDisabledHosts) ?? []
        certificateExceptions = try c.decodeIfPresent([String: String].self, forKey: .certificateExceptions) ?? [:]
    }
}

/// One content blocker. WebKit caps each at 150,000 rules, so the filter lists are split
/// across several, the way AdGuard for iOS does it.
public enum FilterGroup: String, Codable, CaseIterable, Sendable, Identifiable {
    case ads, privacy, annoyances
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ads: "Ads"
        case .privacy: "Trackers"
        case .annoyances: "Annoyances"
        }
    }

    public var detail: String {
        switch self {
        case .ads: "AdGuard Base and Mobile Ads filters"
        case .privacy: "AdGuard Tracking Protection and Social Media filters"
        case .annoyances: "Cookie notices, pop-ups, app banners and widgets"
        }
    }
}

/// Why a page couldn't load, shown in place of the page.
public struct LoadError: Equatable, Sendable {
    public enum Kind: Sendable { case offline, notFound, timedOut, insecure, other }
    public let url: URL?
    public let kind: Kind
    public let detail: String
    public let certificateFingerprint: String?

    public var title: String {
        switch kind {
        case .offline: "You're offline"
        case .notFound: "Can't find this site"
        case .timedOut: "The site took too long to respond"
        case .insecure: "This connection isn't private"
        case .other: "Couldn't open this page"
        }
    }

    public var symbol: String {
        switch kind {
        case .offline: "wifi.slash"
        case .notFound: "questionmark.app.dashed"
        case .timedOut: "clock.badge.exclamationmark"
        case .insecure: "lock.slash"
        case .other: "exclamationmark.triangle"
        }
    }

    /// Certificate problems can offer a one-certificate exception when WebKit identified it.
    public var canRetry: Bool { kind != .insecure }
    public var canVisitAnyway: Bool { kind == .insecure && certificateFingerprint != nil }

    public init(url: URL?, error: NSError, retrying: Bool = false) {
        self.url = url
        certificateFingerprint = error.userInfo["ArkCertificateFingerprint"] as? String
        switch (error.domain, error.code) {
        case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet), (NSURLErrorDomain, NSURLErrorNetworkConnectionLost),
             (NSURLErrorDomain, NSURLErrorDataNotAllowed), (NSURLErrorDomain, NSURLErrorInternationalRoamingOff):
            kind = .offline
        case (NSURLErrorDomain, NSURLErrorCannotFindHost), (NSURLErrorDomain, NSURLErrorDNSLookupFailed),
             (NSURLErrorDomain, NSURLErrorCannotConnectToHost):
            kind = .notFound
        case (NSURLErrorDomain, NSURLErrorTimedOut):
            kind = .timedOut
        case (NSURLErrorDomain, NSURLErrorSecureConnectionFailed), (NSURLErrorDomain, NSURLErrorServerCertificateHasBadDate),
             (NSURLErrorDomain, NSURLErrorServerCertificateUntrusted), (NSURLErrorDomain, NSURLErrorServerCertificateHasUnknownRoot),
             (NSURLErrorDomain, NSURLErrorServerCertificateNotYetValid), (NSURLErrorDomain, NSURLErrorClientCertificateRejected),
             (NSURLErrorDomain, NSURLErrorClientCertificateRequired):
            kind = .insecure
        default:
            kind = .other
        }
        detail = retrying ? "Couldn't find this site. Trying again…" : error.localizedDescription
    }

    /// Cancellations and "frame load interrupted" (a download took over) aren't failures.
    public static func isIgnorable(_ error: NSError) -> Bool {
        (error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled)
            || (error.domain == "WebKitErrorDomain" && [102, 204].contains(error.code))
    }
}

// MARK: - Saved sites

/// A page put aside to read later, from the page menu's Save. A flat list, newest first, like the
/// saved posts in a social app. No folders.
public struct SavedSite: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var url: URL
    public var title: String
    public var savedAt: Date
    /// Nil means the entry predates privacy provenance and must stay local.
    public var isSyncable: Bool?
    public var isRead: Bool?
    public var updatedAt: Date?

    public init(id: UUID = UUID(), url: URL, title: String, savedAt: Date = .now, isSyncable: Bool? = nil,
                isRead: Bool? = nil, updatedAt: Date? = nil) {
        self.id = id
        self.url = url
        self.title = title
        self.savedAt = savedAt
        self.isSyncable = isSyncable
        self.isRead = isRead
        self.updatedAt = updatedAt
    }
}

// MARK: - Codable snapshot for persistence

public struct TodayTabGroup: Codable, Equatable, Identifiable, Sendable {
    public enum Colour: String, Codable, CaseIterable, Sendable { case blue, green, orange, pink, purple, red, teal }
    public let id: UUID
    public let name: String
    public let colour: Colour?

    public init(id: UUID = UUID(), name: String, colour: Colour? = nil) {
        self.id = id
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmed.isEmpty ? "Tab Group" : String(trimmed.prefix(200))
        self.colour = colour
    }
}

/// Captures which Space and tab opened the editor, even if another window moves a tab.
@MainActor public struct TodayGroupEdit: Identifiable {
    public let id = UUID()
    public let space: Space
    public let tab: BrowserTab
    public let original: TodayTabGroup?
    public let createsGroup: Bool

    public init(space: Space, tab: BrowserTab, createsGroup: Bool) {
        self.space = space
        self.tab = tab
        self.original = tab.todayGroup
        self.createsGroup = createsGroup
    }

    private var isCurrent: Bool {
        !tab.isPinned && tab.favoriteID == nil && space.today.contains(where: { $0 === tab }) && tab.todayGroup == original
    }

    @discardableResult public func ungroup() -> Bool {
        guard !createsGroup, let original, isCurrent else { return false }
        for member in space.today where member.todayGroup?.id == original.id { member.todayGroup = nil }
        return true
    }

    @discardableResult public func apply(name: String, colour: TodayTabGroup.Colour?) -> Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              isCurrent else { return false }
        if createsGroup {
            tab.todayGroup = TodayTabGroup(name: name, colour: colour)
        } else if let original {
            let group = TodayTabGroup(id: original.id, name: name, colour: colour)
            for member in space.today where member.todayGroup?.id == original.id { member.todayGroup = group }
        } else { return false }
        return true
    }
}

/// Archive metadata is absent on older records. A nil Space identifies a Little Ark window.
public struct TabArchiveInfo: Codable, Hashable, Sendable {
    public static let limit = 1_000
    public enum Origin: String, Codable, Sendable { case space, littleArk, unknown }
    /// Older native Little Ark events have no Space. Imported tabs can also be
    /// missing a Space, so keep their actual source separate from ownership.
    public let origin: Origin?
    private let unassigned: Bool?
    public var needsProfile: Bool { unassigned == true }
    public var isLittleArk: Bool { origin.map { $0 == .littleArk } ?? (spaceID == nil) }

    public let date: Date
    public let automatic: Bool
    public let spaceID: UUID?

    public init(date: Date, automatic: Bool, spaceID: UUID?, origin: Origin? = nil, needsProfile: Bool = false) {
        self.origin = origin
        unassigned = needsProfile ? true : nil
        self.date = date
        self.automatic = automatic
        self.spaceID = spaceID
    }
}

/// The saved form of a tab. Shared by the iOS and Mac apps, so the formats can sync later.
public struct TabRecord: Codable, Sendable {
    public var id: UUID, url: URL?, title: String, isPinned: Bool, lastActive: Date, interactionState: Data?
    public var archiveInfo: TabArchiveInfo? = nil
    public var archiveTimerStartedAt: Date? = nil
    /// Missing in state saved before favourites owned their tabs.
    public var favoriteID: UUID? = nil
    /// The original URL a pinned tab can return to; absent in older snapshots.
    public var pinnedHomeURL: URL? = nil
    /// Nil uses the platform’s default layout for pins.
    public var pinAsRow: Bool? = nil
    /// Older snapshots have no separate home; their current address is the best available value.
    public var resolvedPinnedHomeURL: URL? { isPinned ? (pinnedHomeURL ?? url) : nil }
    /// Missing in state saved before each Mac window had its own Today tabs.
    public var windowKey: UUID? = nil
    /// Older snapshots and tabs that are not mirrored have no shared identity.
    public var mirroredTabID: UUID? = nil
    /// Missing in state saved before tabs could be renamed.
    public var customTitle: String? = nil
    public var customIcon: String? = nil
    public var todayGroup: TodayTabGroup? = nil
    public var pinFolderID: UUID? = nil
    public var websiteSessionProfileID: UUID? = nil
    public var syncPinID: UUID? = nil
}

public struct SpaceRecord: Codable, Sendable {
    public var id: UUID, name: String, symbol: String, colorIndex: Int
    public var pinned: [TabRecord], today: [TabRecord], selectedTabID: UUID?, isSidebarOpen: Bool
    public var pinsCollapsed = false
    /// Missing in state saved before Mac space themes (see `Space`).
    public var gradient: SpaceGradient?
    public var themeHue: Double? = nil
    public var themeShade: Double? = nil
    public var appearance: String? = nil
    public var pinFolders: [PinFolder]? = nil
    public var splitPair: TabSplitPair? = nil
    public var websiteProfileID: UUID? = nil
    public var isSyncLocalOnly = false

    private enum CodingKeys: String, CodingKey {
        case id, name, symbol, colorIndex, pinned, today, selectedTabID, isSidebarOpen, pinsCollapsed
        case gradient, themeHue, themeShade, appearance, pinFolders, splitPair, websiteProfileID, isSyncLocalOnly
    }

    public init(id: UUID, name: String, symbol: String, colorIndex: Int,
                pinned: [TabRecord], today: [TabRecord], selectedTabID: UUID?, isSidebarOpen: Bool,
                themeHue: Double? = nil, themeShade: Double? = nil, gradient: SpaceGradient? = nil, appearance: String? = nil,
                pinFolders: [PinFolder]? = nil, splitPair: TabSplitPair? = nil,
                websiteProfileID: UUID? = nil, isSyncLocalOnly: Bool = false, pinsCollapsed: Bool = false) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.colorIndex = colorIndex
        self.pinned = pinned
        self.today = today
        self.selectedTabID = selectedTabID
        self.isSidebarOpen = isSidebarOpen
        self.gradient = gradient
        self.themeHue = themeHue
        self.themeShade = themeShade
        self.appearance = appearance
        self.pinFolders = pinFolders
        self.pinsCollapsed = pinsCollapsed
        self.splitPair = splitPair
        self.websiteProfileID = websiteProfileID
        self.isSyncLocalOnly = isSyncLocalOnly
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        symbol = try values.decode(String.self, forKey: .symbol)
        colorIndex = try values.decode(Int.self, forKey: .colorIndex)
        pinned = try values.decodeIfPresent([TabRecord].self, forKey: .pinned) ?? []
        today = try values.decodeIfPresent([TabRecord].self, forKey: .today) ?? []
        selectedTabID = try values.decodeIfPresent(UUID.self, forKey: .selectedTabID)
        pinsCollapsed = try values.decodeIfPresent(Bool.self, forKey: .pinsCollapsed) ?? false
        isSidebarOpen = try values.decodeIfPresent(Bool.self, forKey: .isSidebarOpen) ?? true
        gradient = try? values.decodeIfPresent(SpaceGradient.self, forKey: .gradient)
        themeHue = try values.decodeIfPresent(Double.self, forKey: .themeHue)
        themeShade = try values.decodeIfPresent(Double.self, forKey: .themeShade)
        appearance = try values.decodeIfPresent(String.self, forKey: .appearance)
        pinFolders = try values.decodeIfPresent([PinFolder].self, forKey: .pinFolders)
        splitPair = try values.decodeIfPresent(TabSplitPair.self, forKey: .splitPair)
        websiteProfileID = try values.decodeIfPresent(UUID.self, forKey: .websiteProfileID)
        isSyncLocalOnly = try values.decodeIfPresent(Bool.self, forKey: .isSyncLocalOnly) ?? false
    }
}

/// A site chosen for the new-tab surface, independent of Favorites.
public struct NewTabTile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var url: URL
    public var title: String

    public init(id: UUID = UUID(), url: URL, title: String) {
        self.id = id
        self.url = url
        self.title = title
    }

    public static func cleanTitle(_ title: String, url: URL) -> String {
        let cleaned = String(title.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !CharacterSet.illegalCharacters.contains($0)
                && ![0x061C, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
                     0x2066, 0x2067, 0x2068, 0x2069].contains($0.value)
        }).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? (url.host ?? url.absoluteString) : String(cleaned.prefix(128))
    }
}

public struct BrowserSnapshot: Codable, Sendable {
    public var spaces: [SpaceRecord]
    public var selectedSpaceID: UUID?
    public var favorites: [Favorite]
    /// Profile-scoped favorites. Missing in older snapshots; their global favorites
    /// are migrated into the Default profile when loaded.
    public var profileFavorites: [String: [Favorite]]?
    /// Missing in snapshots saved before new-tab tiles existed.
    public var profileNewTabTiles: [String: [NewTabTile]]?
    public var archive: [TabRecord]
    public var settings: BrowserSettings?
    /// Missing in state saved before Saved Sites existed.
    public var saved: [SavedSite]?
    /// Per-device mobile sidebar state; absent in older snapshots and omitted from sync.
    public var foldedTodayGroupIDs: Set<UUID>?
    public var syncLayouts: [UUID: [BrowserSyncSplit]]?

    public init(spaces: [SpaceRecord], selectedSpaceID: UUID?, favorites: [Favorite], archive: [TabRecord],
                settings: BrowserSettings?, saved: [SavedSite]?, profileFavorites: [String: [Favorite]]? = nil,
                profileNewTabTiles: [String: [NewTabTile]]? = nil, foldedTodayGroupIDs: Set<UUID>? = nil) {
        self.spaces = spaces
        self.selectedSpaceID = selectedSpaceID
        self.favorites = favorites
        self.profileFavorites = profileFavorites
        self.profileNewTabTiles = profileNewTabTiles
        self.archive = archive
        self.settings = settings
        self.saved = saved
        self.foldedTodayGroupIDs = foldedTodayGroupIDs
    }
}

/// Stable snapshot keys for profile-scoped favorites; nil is the legacy Default profile.
public enum FavoriteProfileKey {
    public static let `default` = "default"
    public static func key(for profileID: UUID?) -> String { profileID?.uuidString ?? Self.default }
}

extension BrowserTab {
    public var record: TabRecord {
        TabRecord(id: id, url: url, title: title, isPinned: isPinned, lastActive: lastActive,
                  interactionState: interactionState, archiveInfo: archiveInfo, archiveTimerStartedAt: archiveTimerStartedAt, favoriteID: favoriteID,
                  pinnedHomeURL: isPinned ? pinnedHomeURL : nil, pinAsRow: isPinned ? pinAsRow : nil,
                  windowKey: isPinned || favoriteID != nil ? nil : windowKey,
                  mirroredTabID: isPinned || favoriteID != nil || isPrivate ? nil : mirroredTabID, customTitle: customTitle, customIcon: customIcon,
                  todayGroup: isPinned ? nil : todayGroup, pinFolderID: isPinned ? pinFolderID : nil,
                  websiteSessionProfileID: websiteSessionProfileID, syncPinID: isPinned ? syncPinID : nil)
    }
    public convenience init(_ r: TabRecord) {
        self.init(id: r.id, url: r.url, title: r.title, isPinned: r.isPinned,
                  lastActive: r.lastActive, interactionState: r.interactionState)
        favoriteID = r.favoriteID
        windowKey = r.windowKey
        mirroredTabID = r.isPinned || r.favoriteID != nil ? nil : r.mirroredTabID
        customTitle = r.customTitle
        customIcon = r.customIcon
        todayGroup = r.isPinned ? nil : r.todayGroup
        pinFolderID = r.isPinned ? r.pinFolderID : nil
        pinnedHomeURL = r.resolvedPinnedHomeURL
        pinAsRow = r.isPinned ? r.pinAsRow : nil
        archiveInfo = r.archiveInfo
        archiveTimerStartedAt = r.archiveTimerStartedAt
        websiteSessionProfileID = r.websiteSessionProfileID
        syncPinID = r.isPinned ? r.syncPinID : nil
    }
}

extension Space {
    public static let freshLaunchPreference = "ark.startFresh"

    /// Applied only when reopening the local session, before any page or window is restored.
    public func prepareForFreshLaunch() {
        today.removeAll { $0.customTitle?.isEmpty != false && $0.todayGroup == nil && $0.favoriteID == nil }
        selectedTabID = nil
        for tab in today { tab.windowKey = nil }
        if let splitPair {
            let kept = Set(allTabs.map(\.id))
            if !splitPair.tabs.allSatisfy(kept.contains) { self.splitPair = nil }
        }
    }

    public var record: SpaceRecord {
        SpaceRecord(id: id, name: name, symbol: symbol, colorIndex: colorIndex,
                    pinned: pinned.map(\.record),
                    today: today.filter { !$0.isPrivate }.map(\.record),
                    selectedTabID: selectedTabID, isSidebarOpen: isSidebarOpen,
                    themeHue: themeHue, themeShade: themeShade, gradient: gradient,
                    appearance: appearance,
                    pinFolders: pinFolders.isEmpty ? nil : pinFolders,
                    splitPair: splitPair, websiteProfileID: isPrivate ? nil : websiteProfileID,
                    isSyncLocalOnly: isSyncLocalOnly, pinsCollapsed: pinsCollapsed)
    }
    public convenience init(_ r: SpaceRecord) {
        self.init(id: r.id, name: r.name, symbol: r.symbol, colorIndex: r.colorIndex,
                  pinned: r.pinned.map(BrowserTab.init), today: r.today.map(BrowserTab.init),
                  selectedTabID: r.selectedTabID, isSidebarOpen: r.isSidebarOpen,
                  isSyncLocalOnly: r.isSyncLocalOnly)
        gradient = r.gradient
        themeHue = r.themeHue
        themeShade = r.themeShade
        appearance = r.appearance
        websiteProfileID = r.websiteProfileID
        pinsCollapsed = r.pinsCollapsed
        restorePinFolders(r.pinFolders ?? [])
        if var pair = r.splitPair, splitTabs(for: pair) != nil {
            pair.setShares(pair.shares)
            splitPair = pair
        }
    }
}

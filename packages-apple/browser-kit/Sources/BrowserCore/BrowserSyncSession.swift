import Foundation

/// Stored with the device's sync destination, never in synced browser preferences.
public struct BrowserSyncOptions: Codable, Equatable, Sendable {
    public enum Today: String, Codable, Sendable, CaseIterable {
        case mirror, otherDevices, local
        public var title: String {
            switch self {
            case .mirror: "Mirror across devices"
            case .otherDevices: "Show tabs from other devices"
            case .local: "Keep on this device"
            }
        }
    }

    public var spaces = true
    public var favorites = true
    public var today: Today
    public var history = false
    public var preferences = true

    public init(today: Today = .mirror) { self.today = today }

    func allows(_ key: String) -> Bool {
        switch key.prefix(while: { $0 != ":" }) {
        case "space", "spaces", "pin", "pins", "folder", "folders", "savedSite", "savedSites": spaces
        case "favorite", "favorites": favorites
        case "setting", "newTabTile", "newTabTiles": preferences
        case "websiteProfile", "websiteProfiles": spaces || history || favorites || today != .local
        case "openTab", "openOrder", "layout": spaces && today == .mirror
        case "visit", "archived", "historyCleared": history
        default: true
        }
    }
}

/// Divider order is preorder. The left leaf count uniquely identifies each subtree.
/// A flat representation bounds decoding depth even for untrusted folder data.
public struct BrowserSyncSplit: Codable, Equatable, Sendable {
    public struct Divider: Codable, Equatable, Sendable {
        public let leftCount: Int
        public let stacked: Bool
        public let fraction: Double
        public init(leftCount: Int, stacked: Bool, fraction: Double) {
            self.leftCount = leftCount
            self.stacked = stacked
            self.fraction = fraction
        }
    }
    public var tabs: [UUID]
    public let dividers: [Divider]

    public init(tabs: [UUID], dividers: [Divider]) {
        self.tabs = tabs
        self.dividers = dividers
    }

    public var valid: Bool {
        guard (2...6).contains(tabs.count), Set(tabs).count == tabs.count,
              dividers.count == tabs.count - 1 else { return false }
        var index = 0
        func dimensions(_ count: Int) -> (Int, Int)? {
            if count == 1 { return (1, 1) }
            guard index < dividers.count else { return nil }
            let node = dividers[index]
            index += 1
            guard (1..<count).contains(node.leftCount), (0.05...0.95).contains(node.fraction),
                  let a = dimensions(node.leftCount), let b = dimensions(count - node.leftCount) else { return nil }
            return node.stacked ? (max(a.0, b.0), a.1 + b.1) : (a.0 + b.0, max(a.1, b.1))
        }
        guard let size = dimensions(tabs.count) else { return false }
        return size.0 <= 3 && size.1 <= 2
    }

    init(_ pair: TabSplitPair) {
        tabs = pair.tabs
        let shares = pair.shares
        // Mobile allows a fourth pane. Use a 2×2 layout on Mac.
        if shares.count == 4 {
            dividers = [Divider(leftCount: 2, stacked: true, fraction: shares[0] + shares[1]),
                        Divider(leftCount: 1, stacked: false, fraction: shares[0] / (shares[0] + shares[1])),
                        Divider(leftCount: 1, stacked: false, fraction: shares[2] / (shares[2] + shares[3]))]
        } else {
            dividers = shares.indices.dropLast().map { i in
                Divider(leftCount: 1, stacked: false, fraction: shares[i] / shares[i...].reduce(0, +))
            }
        }
    }

    var mobilePair: TabSplitPair? {
        guard valid, tabs.count <= TabSplitPair.maxPanes else { return nil }
        var shares = [Double]()
        var index = 0
        func visit(_ count: Int, _ weight: Double) {
            if count == 1 { shares.append(weight); return }
            let divider = dividers[index]
            index += 1
            visit(divider.leftCount, weight * divider.fraction)
            visit(count - divider.leftCount, weight * (1 - divider.fraction))
        }
        visit(tabs.count, 1)
        var pair = TabSplitPair(first: tabs[0], second: tabs[1])
        pair.setTabs(tabs)
        pair.setShares(shares)
        return pair
    }
}

extension BrowserSyncItems {
    /// Only page metadata crosses devices. Never encode TabRecord itself (it can contain a WebKit session).
    private struct Page: Codable {
        let id: UUID
        let space: UUID?
        let profile: UUID?
        let url: URL
        let title: String
        let customTitle: String?
        let icon: String?
        let group: TodayTabGroup?
        let archive: TabArchiveInfo?

        init?(_ tab: TabRecord, space: UUID?, profile: UUID?, archived: Bool = false) {
            guard !tab.isPinned, tab.favoriteID == nil, let address = tab.url,
                  let safe = safeWebURL(address), safe.absoluteString.utf8.count <= 8192 else { return nil }
            id = tab.id
            self.space = space
            self.profile = profile
            url = safe
            title = String(tab.title.prefix(512))
            customTitle = tab.customTitle.map { String($0.prefix(512)) }
            icon = tab.customIcon
            group = tab.todayGroup
            archive = archived ? tab.archiveInfo : nil
        }

        var valid: Bool {
            isShareable(url) && url.absoluteString.utf8.count <= 8192 && title.count <= 512
                && (customTitle?.count ?? 0) <= 512
        }

        func record(previous: TabRecord?) -> TabRecord {
            var tab = previous ?? TabRecord(id: id, url: url, title: title, isPinned: false,
                                            lastActive: archive?.date ?? .now, interactionState: nil)
            if tab.url != url { tab.interactionState = nil; tab.archiveTimerStartedAt = .now }
            tab.url = url
            tab.title = title
            tab.archiveInfo = archive
            tab.customTitle = customTitle
            tab.customIcon = icon
            tab.todayGroup = group
            tab.websiteSessionProfileID = profile
            return tab
        }
    }

    static func allowedProfiles(_ snapshot: BrowserSnapshot) -> Set<UUID?> {
        let excluded = Set(snapshot.spaces.filter(\.isSyncLocalOnly).compactMap(\.websiteProfileID))
        return Set([nil] + snapshot.spaces.map(\.websiteProfileID) + (snapshot.settings?.websiteProfiles.map { $0.id } ?? []))
            .filter { id in id.map { !excluded.contains($0) } ?? true }
    }

    public static func projection(_ snapshot: BrowserSnapshot, options: BrowserSyncOptions) -> [String: String] {
        var result = values(from: snapshot).filter { options.allows($0.key) }
        if options.today == .mirror && options.spaces {
            for space in snapshot.spaces where !space.isSyncLocalOnly {
                let pages = space.today.compactMap { Page($0, space: space.id, profile: space.websiteProfileID) }
                for page in pages { result["openTab:\(page.id)"] = BrowserSyncMerge.text(page) }
                result["openOrder:\(space.id)"] = BrowserSyncMerge.text(pages.map(\.id))
                let pins = space.pinned.filter { isShareable($0.url) }
                let ids = Set(pages.map(\.id) + pins.map(\.id))
                let aliases = Dictionary(uniqueKeysWithValues: pins.map { ($0.id, $0.syncPinID ?? $0.id) })
                let groups = snapshot.syncLayouts?[space.id] ?? space.splitPair.map { [BrowserSyncSplit($0)] } ?? []
                for var group in groups where group.valid && ids.isSuperset(of: group.tabs) {
                    group.tabs = group.tabs.map { aliases[$0] ?? $0 }
                    result["layout:\(space.id):\(group.tabs[0])"] = BrowserSyncMerge.text(group)
                }
            }
        }
        if options.history {
            for page in archivePages(snapshot) {
                result["archived:\(page.id)"] = BrowserSyncMerge.text(page)
            }
        }
        return result
    }

    static func sessionKey(_ key: String, value: String) -> Bool {
        if key.hasPrefix("openTab:") || key.hasPrefix("archived:") {
            guard let page = BrowserSyncMerge.value(Page.self, from: value) else { return false }
            return key == (page.archive == nil ? "openTab:" : "archived:") + page.id.uuidString && page.valid
        }
        if key.hasPrefix("layout:") { return BrowserSyncMerge.value(BrowserSyncSplit.self, from: value)?.valid == true }
        if key.hasPrefix("openOrder:") { return BrowserSyncMerge.value([UUID].self, from: value) != nil }
        return false
    }

    static func applyingSession(_ merged: [String: String], to local: BrowserSnapshot,
                                options: BrowserSyncOptions) -> BrowserSnapshot {
        guard !merged.isEmpty else { return local }
        var input = merged.filter { options.allows($0.key) }
        // Supply device-local values for opted-out categories so a partial view cannot clear them.
        for (key, value) in values(from: local) where !options.allows(key) { input[key] = value }
        var result = applying(input, to: local)
        result.syncLayouts = local.syncLayouts
        let profiles = allowedProfiles(result)
        if options.spaces && options.today == .mirror {
            var pages: [UUID: [UUID: Page]] = [:]
            for (key, value) in input where key.hasPrefix("openTab:") {
                guard let page = BrowserSyncMerge.value(Page.self, from: value), key == "openTab:\(page.id)",
                      page.archive == nil, let space = page.space, page.valid else { continue }
                pages[space, default: [:]][page.id] = page
            }
            var reserved = Set(result.spaces.flatMap { $0.pinned.map(\.id) })
            for space in result.spaces {
                for tab in space.today where space.isSyncLocalOnly || Page(tab, space: space.id, profile: space.websiteProfileID) == nil {
                    reserved.insert(tab.id)
                }
            }
            var layouts: [UUID: [BrowserSyncSplit]] = [:]
            for i in result.spaces.indices where !result.spaces[i].isSyncLocalOnly {
                var space = result.spaces[i]
                let previous = Dictionary(uniqueKeysWithValues: space.today.map { ($0.id, $0) })
                let available = (pages[space.id] ?? [:]).filter { $0.value.profile == space.websiteProfileID && !reserved.contains($0.key) }
                guard let rawOrder = input["openOrder:\(space.id)"],
                      let order = BrowserSyncMerge.value([UUID].self, from: rawOrder) else {
                    layouts[space.id] = local.syncLayouts?[space.id]
                    continue
                }
                let ids = ordered(Set(available.keys), by: order, fallback: [])
                var today = ids.compactMap { available[$0]?.record(previous: previous[$0]) }
                for (index, tab) in space.today.enumerated() where reserved.contains(tab.id) {
                    today.insert(tab, at: min(index, today.count))
                }
                space.today = today
                let all = Set((today + space.pinned).map(\.id))
                if let selected = space.selectedTabID, !all.contains(selected) { space.selectedTabID = today.first?.id }
                let aliases = Dictionary(space.pinned.map { ($0.syncPinID ?? $0.id, $0.id) }, uniquingKeysWith: { first, _ in first })
                let prefix = "layout:\(space.id):"
                var taken = Set<UUID>()
                var groups: [BrowserSyncSplit] = []
                for key in input.keys.filter({ $0.hasPrefix(prefix) }).sorted() {
                    guard let raw = input[key], var group = BrowserSyncMerge.value(BrowserSyncSplit.self, from: raw),
                          group.valid, key == prefix + group.tabs[0].uuidString else { continue }
                    group.tabs = group.tabs.map { aliases[$0] ?? $0 }
                    guard all.isSuperset(of: group.tabs), taken.isDisjoint(with: group.tabs) else { continue }
                    groups.append(group)
                    taken.formUnion(group.tabs)
                }
                layouts[space.id] = groups
                if let old = space.splitPair, old.tabs.contains(where: { reserved.contains($0) && !aliases.values.contains($0) }),
                   all.isSuperset(of: old.tabs) {
                    space.splitPair = old
                } else {
                    let selected = space.selectedTabID
                    space.splitPair = groups.first { $0.tabs.contains(where: { $0 == selected }) }?.mobilePair
                        ?? groups.compactMap(\.mobilePair).first
                }
                result.spaces[i] = space
            }
            result.syncLayouts = layouts
        }
        let open = Set(result.spaces.flatMap { ($0.pinned + $0.today).map(\.id) })
        if options.history {
            let original = Dictionary(local.archive.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let old = Set(archivePages(local).map(\.id))
            let retained = local.archive.filter { !old.contains($0.id) }
            let excludedIDs = Set(retained.map(\.id))
            let excludedSpaces = Set(result.spaces.filter(\.isSyncLocalOnly).map(\.id))
            let cleared = input["historyCleared"].flatMap { BrowserSyncMerge.value(Date.self, from: $0) }
            var archive: [TabRecord] = []
            for (key, value) in input where key.hasPrefix("archived:") {
                guard let page = BrowserSyncMerge.value(Page.self, from: value), key == "archived:\(page.id)",
                      let info = page.archive, !info.needsProfile, profiles.contains(page.profile), !open.contains(page.id),
                      !excludedIDs.contains(page.id), info.spaceID.map(excludedSpaces.contains) != true,
                      info.date > (cleared ?? .distantPast), page.valid else { continue }
                archive.append(page.record(previous: original[page.id]))
            }
            func newer(_ lhs: TabRecord, _ rhs: TabRecord) -> Bool {
                let a = lhs.archiveInfo?.date ?? lhs.lastActive, b = rhs.archiveInfo?.date ?? rhs.lastActive
                return a == b ? lhs.id.uuidString < rhs.id.uuidString : a > b
            }
            result.archive = (retained + archive.sorted(by: newer).prefix(max(0, TabArchiveInfo.limit - retained.count))).sorted(by: newer)
        }
        result.archive.removeAll { open.contains($0.id) }
        return result
    }

    private static func archivePages(_ local: BrowserSnapshot) -> [Page] {
        let profiles = allowedProfiles(local)
        let excluded = Set(local.spaces.filter(\.isSyncLocalOnly).map(\.id))
        return local.archive.compactMap { tab in
            guard let info = tab.archiveInfo, !info.needsProfile, profiles.contains(tab.websiteSessionProfileID),
                  info.spaceID.map(excluded.contains) != true else { return nil }
            return Page(tab, space: info.spaceID, profile: tab.websiteSessionProfileID, archived: true)
        }
    }

    public static func reconcileSession(_ merged: BrowserSnapshot, started: BrowserSnapshot, current: BrowserSnapshot,
                                        options: BrowserSyncOptions) -> (snapshot: BrowserSnapshot?, retry: Bool) {
        let before = projection(started, options: options)
        let now = projection(current, options: options)
        var values = projection(merged, options: options)
        for key in Set(before.keys).union(now.keys) where before[key] != now[key] { values[key] = now[key] }
        return (values == now ? nil : applyingSession(values, to: current, options: options), before != now)
    }
}

// Mobile edits one group per Space. Keep any additional Mac groups and untouched divider trees intact.
extension BrowserSnapshot {
    mutating func captureMobileLayouts(_ saved: [UUID: [BrowserSyncSplit]], displayed: [UUID: TabSplitPair]) {
        var layouts: [UUID: [BrowserSyncSplit]] = [:]
        for space in spaces {
            let ids = Set((space.today + space.pinned).map(\.id))
            let previous = displayed[space.id]
            var groups = (saved[space.id] ?? []).filter { ids.isSuperset(of: $0.tabs) }
            if previous != space.splitPair {
                groups.removeAll { $0.tabs == previous?.tabs }
            }
            if let pair = space.splitPair, !groups.contains(where: { $0.tabs == pair.tabs }) {
                groups.removeAll { !Set(pair.tabs).isDisjoint(with: $0.tabs) }
                groups.append(BrowserSyncSplit(pair))
            }
            layouts[space.id] = groups
        }
        syncLayouts = layouts
    }
}

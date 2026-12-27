import Suggest
import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// Portable Space links. A file contains names and URLs, free of browser session state.
public struct SpaceLinkArchive: Codable, Sendable, Transferable {
    private static let maximumBytes = 2 * 1024 * 1024
    private static let maximumLinks = 5_000

    private struct Split: Codable, Sendable {
        let indices: [Int]
        let shares: [Double]
    }
    private var split: Split?
    public let version: Int
    public let name: String
    public let pinned: [Link]
    public let today: [Link]
    public let pinFolders: [PinFolder]?
    /// The profile label is portable metadata only. Cookies, history, and website data stay local.
    public let websiteProfileName: String?

    public struct Link: Codable, Sendable {
        public let title: String
        public let url: URL
        public let todayGroup: TodayTabGroup?
        public let pinFolderID: UUID?
        public let pinnedHomeURL: URL?
        public let pinAsRow: Bool?
        public let customIcon: String?
        public let customTitle: String?

        fileprivate var isWebLink: Bool {
            Self.isSafeWebURL(url)
        }

        public static func isSafeWebURL(_ url: URL) -> Bool {
            guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let host = url.host(), !host.isEmpty else { return false }
            return url.user == nil && url.password == nil
        }

        fileprivate init(bookmark: BookmarkHTML.Entry) {
            todayGroup = nil
            title = bookmark.title
            url = bookmark.url
            pinFolderID = bookmark.folderID
            pinnedHomeURL = bookmark.url
            pinAsRow = nil
            customIcon = nil
            customTitle = nil
        }

        @MainActor
        fileprivate init?(_ tab: BrowserTab, shareSavedPin: Bool = false, includeOrganization: Bool = true) {
            guard !tab.isPrivate else { return nil }
            let home = tab.isPinned ? tab.pinnedHomeURL.flatMap { Self.isSafeWebURL($0) ? $0 : nil } : nil
            let current = tab.url.flatMap { Self.isSafeWebURL($0) ? $0 : nil }
            let useHome = shareSavedPin && tab.isPinned && tab.pinnedHomeURL != nil
            guard let url = useHome ? home : (current ?? home) else { return nil }
            todayGroup = includeOrganization && !tab.isPinned ? tab.todayGroup : nil
            self.title = current != url ? (tab.customTitle ?? url.host() ?? url.absoluteString) : tab.displayTitle
            self.url = url
            pinFolderID = includeOrganization && tab.isPinned ? tab.pinFolderID : nil
            pinAsRow = tab.isPinned ? tab.pinAsRow : nil
            customIcon = tab.customIcon
            customTitle = tab.customTitle
            pinnedHomeURL = home
        }
    }

    public enum InvalidArchive: LocalizedError {
        case tooLarge, unsupportedVersion, invalidLink, invalidBookmarkFile

        public var errorDescription: String? {
            switch self {
            case .tooLarge: "Choose an Ark Space file with at most 5,000 links, 5,000 folders, and 2 MB of data."
            case .unsupportedVersion: "This Space file uses an unsupported version."
            case .invalidBookmarkFile: "Choose a bookmarks HTML export containing web links or folders."
            case .invalidLink: "The Space file contains a link that Ark cannot import."
            }
        }
    }

    @MainActor
    public init?(space: Space, folderID: UUID? = nil, websiteProfileName: String? = nil) {
        guard !space.isPrivate else { return nil }
        version = 1
        if let folderID {
            guard let folder = space.pinFolders.first(where: { $0.id == folderID }) else { return nil }
            let children = Dictionary(grouping: space.pinFolders, by: \.parentID)
            var queue = [folderID]
            var included = Set<UUID>()
            while let id = queue.popLast() {
                if included.insert(id).inserted { queue.append(contentsOf: (children[id] ?? []).map(\.id)) }
            }
            name = folder.name
            pinned = space.pinnedTabs(inFolder: folderID).compactMap { Link($0, shareSavedPin: true) }
            today = []
            pinFolders = space.pinFolders.filter { included.contains($0.id) }.map { record in
                var record = Self.portableFolder(record)
                if record.id == folderID { record.parentID = nil }
                return record
            }
            self.websiteProfileName = nil
        } else {
            name = space.name
            pinned = space.pinned.compactMap { Link($0) }
            today = space.today.compactMap { Link($0) }
            pinFolders = space.pinFolders.isEmpty ? nil : space.pinFolders.map(Self.portableFolder)
            self.websiteProfileName = Self.portableProfileName(websiteProfileName)
        }
        if let pair = space.splitPair {
            let tabs = folderID.map { space.pinnedTabs(inFolder: $0) } ?? (space.pinned + space.today)
            let ids = tabs.filter { Link($0, shareSavedPin: folderID != nil) != nil }.map(\.id)
            let indices = pair.tabs.compactMap { ids.firstIndex(of: $0) }
            if indices.count == pair.tabs.count { split = Split(indices: indices, shares: pair.shares) }
        }
    }

    @MainActor
    public init?(selectedTabs tabs: [BrowserTab]) {
        guard (2...Self.maximumLinks).contains(tabs.count) else { return nil }
        var pins: [Link] = []
        var open: [Link] = []
        for tab in tabs {
            guard let link = Link(tab, shareSavedPin: true, includeOrganization: false) else { return nil }
            if tab.isPinned { pins.append(link) } else { open.append(link) }
        }
        version = 1
        name = "\(tabs.count) Tabs"
        pinned = pins
        today = open
        pinFolders = nil
        websiteProfileName = nil
    }

    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { archive in
            try archive.encoded()
        }
        .suggestedFileName { $0.collectionFileName }
    }

    var collectionFileName: String {
        let separators = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:"))
        let words = name.components(separatedBy: separators).filter { !$0.isEmpty }
        let cleaned = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        var label = ""
        for character in cleaned {
            guard label.utf8.count + character.utf8.count <= 240 else { break }
            label.append(character)
        }
        return label.isEmpty ? "Ark Collection.json" : "Ark - \(label).json"
    }

    public static func readSelectedFile(_ url: URL) async throws -> Self {
        try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try Self(contentsOf: url)
        }.value
    }

    public init(contentsOf url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: Self.maximumBytes + 1) ?? Data()
        if ["htm", "html"].contains(url.pathExtension.lowercased()) {
            try self.init(bookmarkData: data, name: url.deletingPathExtension().lastPathComponent)
        } else { try self.init(data: data) }
    }

    private init(bookmarkData: Data, name: String) throws {
        guard bookmarkData.count <= Self.maximumBytes else { throw InvalidArchive.tooLarge }
        let parsed = try BookmarkHTML.parse(bookmarkData)
        version = 1
        self.name = name
        pinned = parsed.links.map(Link.init(bookmark:))
        today = []
        pinFolders = parsed.folders
        websiteProfileName = nil
        try validate()
    }

    public init(data: Data) throws {
        guard data.count <= Self.maximumBytes else { throw InvalidArchive.tooLarge }
        self = try JSONDecoder().decode(Self.self, from: data)
    }

    private enum CodingKeys: String, CodingKey { case version, name, pinned, today, pinFolders, websiteProfileName, split }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        split = try values.decodeIfPresent(Split.self, forKey: .split)
        version = try values.decode(Int.self, forKey: .version)
        name = try values.decode(String.self, forKey: .name)
        pinned = try values.decode([Link].self, forKey: .pinned)
        today = try values.decode([Link].self, forKey: .today)
        pinFolders = try values.decodeIfPresent([PinFolder].self, forKey: .pinFolders)?.map(Self.portableFolder)
        websiteProfileName = Self.portableProfileName(try values.decodeIfPresent(String.self, forKey: .websiteProfileName))
        try validate()
    }

    @MainActor public static func bookmarksHTML(spaces: [Space], websiteProfiles: [WebsiteProfile],
                                                favoritesByProfile: [String: [Favorite]]) -> String {
        func escape(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
        var output = "<!DOCTYPE NETSCAPE-Bookmark-file-1>\n<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">\n<TITLE>Ark Spaces</TITLE>\n<H1>Ark Spaces</H1>\n<DL><p>\n"
        func line(_ depth: Int, _ value: String) { output += String(repeating: "    ", count: depth) + value + "\n" }
        func link(_ entry: SpaceLinkArchive.Link, depth: Int, pinned: Bool) {
            let url = pinned ? (entry.pinnedHomeURL ?? entry.url) : entry.url
            line(depth, "<DT><A HREF=\"\(escape(url.absoluteString))\">\(escape(entry.title.isEmpty ? url.absoluteString : entry.title))</A>")
        }
        let profiles: [(UUID?, String)] = [(nil, "Default")] + websiteProfiles.map { ($0.id, $0.name) }
        for (profileID, profile) in profiles {
            let favorites = (favoritesByProfile[FavoriteProfileKey.key(for: profileID)] ?? [])
                .sorted { $0.order < $1.order }
                .compactMap { favorite -> (Favorite, [URL])? in
                    let urls = (favorite.split?.layout.urls ?? [favorite.url]).filter(Link.isSafeWebURL)
                    return urls.isEmpty ? nil : (favorite, urls)
                }
            guard !favorites.isEmpty else { continue }
            line(1, "<DT><H3>\(escape("Favorites (\(profile))"))</H3>")
            line(1, "<DL><p>")
            for (favorite, urls) in favorites {
                let title = favorite.customName ?? (favorite.title.isEmpty ? urls[0].absoluteString : favorite.title)
                if favorite.split != nil {
                    line(2, "<DT><H3>\(escape(title))</H3>")
                    line(2, "<DL><p>")
                    for url in urls {
                        line(3, "<DT><A HREF=\"\(escape(url.absoluteString))\">\(escape(url.absoluteString))</A>")
                    }
                    line(2, "</DL><p>")
                } else {
                    line(2, "<DT><A HREF=\"\(escape(favorite.url.absoluteString))\">\(escape(title))</A>")
                }
            }
            line(1, "</DL><p>")
        }
        for space in spaces {
            guard let archive = SpaceLinkArchive(space: space) else { continue }
            line(1, "<DT><H3>\(escape(archive.name))</H3>")
            line(1, "<DL><p>")
            let folders = archive.pinFolders ?? []
            let ids = Set(folders.map(\.id))
            let children = Dictionary(grouping: folders) { $0.parentID.flatMap { ids.contains($0) ? $0 : nil } }
            let pins = Dictionary(grouping: archive.pinned) { $0.pinFolderID.flatMap { ids.contains($0) ? $0 : nil } }
            func contents(_ parent: UUID?, depth: Int, seen: Set<UUID>) {
                for folder in children[parent] ?? [] where !seen.contains(folder.id) {
                    line(depth, "<DT><H3>\(escape(folder.name))</H3>")
                    line(depth, "<DL><p>")
                    contents(folder.id, depth: depth + 1, seen: seen.union([folder.id]))
                    line(depth, "</DL><p>")
                }
                for pin in pins[parent] ?? [] {
                    link(pin, depth: depth, pinned: true)
                }
            }
            contents(nil, depth: 2, seen: [])
            if !archive.today.isEmpty {
                line(2, "<DT><H3>Open Tabs</H3>")
                line(2, "<DL><p>")
                let members = Dictionary(grouping: archive.today, by: { $0.todayGroup?.id })
                var written = Set<UUID>()
                for tab in archive.today {
                    guard let group = tab.todayGroup, written.insert(group.id).inserted else { continue }
                    line(3, "<DT><H3>\(escape(group.name))</H3>")
                    line(3, "<DL><p>")
                    for member in members[group.id] ?? [] { link(member, depth: 4, pinned: false) }
                    line(3, "</DL><p>")
                }
                for tab in members[nil] ?? [] { link(tab, depth: 3, pinned: false) }
                line(2, "</DL><p>")
            }
            line(1, "</DL><p>")
        }
        output += "</DL><p>\n"
        return output
    }

    // Never include profile labels, feed subscriptions or a second, unseen pin URL.
    private struct Snapshot: Encodable {
        let version: Int
        let name: String
        let pinned: [Page]
        let today: [Page]
        let pinFolders: [PinFolder]?
        let split: Split?
        struct Page: Encodable {
            let title: String
            let url: URL
            let pinFolderID: UUID?
            let todayGroup: TodayTabGroup?
            init(_ link: Link) {
                title = link.title
                url = link.url
                pinFolderID = link.pinFolderID
                todayGroup = link.todayGroup
            }
        }
    }

    func sharedData() throws -> Data {
        try validate()
        guard !pinned.isEmpty || !today.isEmpty,
              today.allSatisfy({ $0.pinFolderID == nil }) else { throw InvalidArchive.invalidLink }
        var index: [UUID: PinFolder] = [:]
        for folder in pinFolders ?? [] {
            guard index.updateValue(folder, forKey: folder.id) == nil else { throw InvalidArchive.invalidLink }
        }
        for folder in index.values {
            var cursor: UUID? = folder.id
            var depth = 0
            while let id = cursor {
                guard let node = index[id], depth < PinFolder.maxDepth else { throw InvalidArchive.invalidLink }
                cursor = node.parentID
                depth += 1
            }
        }
        for pin in pinned {
            if let id = pin.pinFolderID, index[id] == nil { throw InvalidArchive.invalidLink }
        }
        let folders = pinFolders?.map { PinFolder(id: $0.id, name: $0.name, parentID: $0.parentID, isCollapsed: $0.isCollapsed) }
        return try JSONEncoder().encode(Snapshot(version: version, name: name,
            pinned: pinned.map(Snapshot.Page.init), today: today.map(Snapshot.Page.init),
            pinFolders: folders, split: split))
    }

    init(sharedData: Data) throws {
        let incoming = try Self(data: sharedData)
        try self.init(data: incoming.sharedData())
    }

    public func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumBytes else { throw InvalidArchive.tooLarge }
        return data
    }

    private func validate() throws {
        if let split {
            guard (2...TabSplitPair.maxPanes).contains(split.indices.count),
                  split.shares.count == split.indices.count, Set(split.indices).count == split.indices.count,
                  split.indices.allSatisfy({ $0 >= 0 && $0 < pinned.count + today.count }),
                  split.shares.allSatisfy({ $0 > 0 && $0 < 1 }),
                  abs(split.shares.reduce(0,+) - 1) < 0.001 else { throw InvalidArchive.invalidLink }
        }
        guard version == 1 else { throw InvalidArchive.unsupportedVersion }
        guard pinned.count + today.count <= Self.maximumLinks, (pinFolders?.count ?? 0) <= Self.maximumLinks else {
            throw InvalidArchive.tooLarge
        }
        guard pinned.allSatisfy(\.isWebLink), today.allSatisfy(\.isWebLink) else { throw InvalidArchive.invalidLink }
        guard pinned.allSatisfy({ link in
            guard let url = link.pinnedHomeURL else { return true }
            return Link.isSafeWebURL(url)
        }) else { throw InvalidArchive.invalidLink }
        guard (pinFolders ?? []).allSatisfy({ folder in
            guard let feed = folder.feed else { return true }
            return LiveFolderFeed.webURL(feed.source.absoluteString) != nil
        }) else { throw InvalidArchive.invalidLink }
    }

    /// A portable subscription contains its address and label. Cached articles belong to the local Space.
    private static func portableFolder(_ record: PinFolder) -> PinFolder {
        var folder = record
        if let feed = record.feed {
            folder.feed = LiveFolderFeed(source: feed.source, title: feed.title, articles: [])
        }
        // Account-specific organization choices stay local to the source Space.
        folder.knownGitHubOwners = nil
        folder.hiddenGitHubOwners = nil
        folder.hiddenGitHubRepositories = nil
        folder.feedNeedsActivation = nil
        return folder
    }

    @MainActor
    public func makeSpace(colorIndex: Int, websiteProfileID: UUID? = nil, windowKey: UUID? = nil) -> Space {
        makeSpace(colorIndex: colorIndex, websiteProfileID: websiteProfileID, windowKey: windowKey, cachedArticles: [:])
    }

    /// Copy a Space's portable links into a new folder, without moving its live tabs or website data.
    @MainActor
    @discardableResult
    public func copyIntoFolder(in destination: Space) -> Bool {
        guard !destination.isPrivate, let root = destination.addPinFolder(named: name) else { return false }
        let records = pinFolders ?? []
        let children = Dictionary(grouping: records, by: \.parentID)
        var mapped: [UUID: UUID] = [:]
        var visited = Set<UUID>()
        var queue: [(PinFolder, UUID)] = (children[nil] ?? []).map { ($0, root.id) }
        var position = 0
        while position < queue.count {
            let (record, parent) = queue[position]
            position += 1
            guard visited.insert(record.id).inserted else { continue }
            let target: UUID
            if let folder = destination.addPinFolder(named: record.name, inside: parent) {
                target = folder.id
                if let index = destination.pinFolders.firstIndex(where: { $0.id == target }) {
                    destination.pinFolders[index].icon = record.icon
                    destination.pinFolders[index].feed = record.feed
                    destination.pinFolders[index].feedNeedsActivation = record.feed == nil ? nil : true
                    destination.pinFolders[index].isCollapsed = record.isCollapsed
                }
            } else {
                // Keep links accessible when the extra root would exceed the nesting limit.
                target = parent
            }
            mapped[record.id] = target
            queue.append(contentsOf: (children[record.id] ?? []).map { ($0, target) })
        }
        for link in pinned + today {
            let home = link.pinnedHomeURL ?? link.url
            let tab = BrowserTab(url: home, title: link.title, isPinned: true)
            tab.customIcon = link.customIcon
            tab.customTitle = link.customTitle
            tab.pinnedHomeURL = home
            tab.pinAsRow = true
            tab.pinFolderID = link.pinFolderID.flatMap { mapped[$0] } ?? root.id
            destination.pinned.append(tab)
        }
        return true
    }

    @MainActor
    func makeSpace(colorIndex: Int, websiteProfileID: UUID?, windowKey: UUID?,
                   cachedArticles: [UUID: [LiveFolderFeed.Article]]) -> Space {
        let name = self.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let records = pinFolders ?? []
        var folderIDs: [UUID: UUID] = [:]
        for record in records where folderIDs[record.id] == nil { folderIDs[record.id] = UUID() }
        let folders = records.compactMap { record -> PinFolder? in
            guard let id = folderIDs[record.id] else { return nil }
            var folder = PinFolder(id: id, name: record.name, parentID: record.parentID.flatMap { folderIDs[$0] },
                                   isCollapsed: record.isCollapsed)
            folder.icon = record.icon
            if let feed = record.feed {
                folder.feed = LiveFolderFeed(source: feed.source, title: feed.title,
                                             articles: cachedArticles[record.id] ?? feed.articles)
                folder.feedNeedsActivation = true
            }
            return folder
        }
        var importedGroups: [UUID: TodayTabGroup] = [:]
        func tab(from link: Link, pinned: Bool) -> BrowserTab {
            let tab = BrowserTab(url: link.url, title: link.title, isPinned: pinned)
            tab.customIcon = link.customIcon
            tab.customTitle = link.customTitle
            tab.windowKey = windowKey
            if pinned {
                tab.pinFolderID = link.pinFolderID.flatMap { folderIDs[$0] }
                // Older portable files did not carry a separate home address.
                tab.pinnedHomeURL = link.pinnedHomeURL ?? link.url
                tab.pinAsRow = link.pinAsRow
            } else if let original = link.todayGroup {
                if importedGroups[original.id] == nil { importedGroups[original.id] = TodayTabGroup(name: original.name, colour: original.colour) }
                tab.todayGroup = importedGroups[original.id]
            }
            return tab
        }
        let space = Space(name: name.isEmpty ? "Imported Space" : name, colorIndex: colorIndex,
                          pinned: pinned.map { tab(from: $0, pinned: true) },
                          today: today.map { tab(from: $0, pinned: false) })
        space.websiteProfileID = websiteProfileID
        space.restorePinFolders(folders)
        if let split {
            let tabs = space.pinned + space.today
            let ids = split.indices.compactMap { tabs.indices.contains($0) ? tabs[$0].id : nil }
            if ids.count == split.indices.count, ids.count >= 2 {
                var pair = TabSplitPair(first: ids[0], second: ids[1])
                pair.setTabs(ids)
                pair.setShares(split.shares)
                space.splitPair = pair
            }
        }
        return space
    }

    /// Creates an isolated local profile when importing a portable Space that carries a label.
    /// This preserves the profile assignment without transferring or reusing website data.
    @MainActor
    public func makeImportedWebsiteProfile(in profiles: inout [WebsiteProfile]) -> UUID? {
        guard let websiteProfileName else { return nil }
        let base = String("Imported \(websiteProfileName)".prefix(70))
        let existing = Set(profiles.map { $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) })
        var candidate = base
        var suffix = 2
        while existing.contains(candidate.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)) {
            let ending = " \(suffix)"
            candidate = String(base.prefix(80 - ending.count)) + ending
            suffix += 1
        }
        guard let profile = WebsiteProfile(name: candidate) else { return nil }
        profiles.append(profile)
        return profile.id
    }

    private static func portableProfileName(_ name: String?) -> String? {
        guard let name, let profile = WebsiteProfile(name: name) else { return nil }
        return profile.name
    }
}

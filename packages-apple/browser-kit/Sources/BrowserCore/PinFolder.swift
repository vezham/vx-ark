import Foundation

public struct PinFolder: Codable, Equatable, Identifiable, Sendable {
    // Keep nested Arc folders intact through creation, moves and restoration.
    public static let maxDepth = 4
    public let id: UUID
    public internal(set) var name: String
    public internal(set) var parentID: UUID?
    public internal(set) var isCollapsed: Bool
    public internal(set) var icon: String?
    public internal(set) var feed: LiveFolderFeed?
    var feedNeedsActivation: Bool?
    var knownGitHubOwners: [String]?
    var hiddenGitHubOwners: [String]?
    var hiddenGitHubRepositories: [String]?

    enum DropPlacement { case before, inside, after }

    func dropPlacement(at fraction: Double) -> DropPlacement {
        if feed != nil { return fraction < 0.5 ? .before : .after }
        if fraction < 0.30 { return .before }
        return fraction <= 0.70 ? .inside : .after
    }

    /// Remember owners even when hidden or absent from the latest refresh, so they can be restored.
    public var githubOwners: [String] {
        guard let feed, feed.isGitHubPullRequests else { return [] }
        return Array(Set((knownGitHubOwners ?? []) + feed.articles.compactMap { Self.githubProject($0.url)?.owner })).sorted()
    }

    /// Keep hidden repositories in the menu even after their last open PR disappears.
    var githubRepositories: [String] {
        guard let feed, feed.isGitHubPullRequests else { return [] }
        return Array(Set((hiddenGitHubRepositories ?? []) + feed.articles.compactMap { Self.githubProject($0.url)?.repository })).sorted()
    }

    public var visibleArticles: [LiveFolderFeed.Article] {
        guard let feed else { return [] }
        guard feed.isGitHubPullRequests else { return feed.articles }
        let owners = Set(hiddenGitHubOwners ?? [])
        let repositories = Set(hiddenGitHubRepositories ?? [])
        guard !owners.isEmpty || !repositories.isEmpty else { return feed.articles }
        return feed.articles.filter { article in
            guard let project = Self.githubProject(article.url) else { return true }
            return !owners.contains(project.owner) && !repositories.contains(project.repository)
        }
    }

    public func showsGitHubOwner(_ owner: String) -> Bool { !(hiddenGitHubOwners ?? []).contains(owner.lowercased()) }

    fileprivate static func githubProject(_ url: URL) -> (owner: String, repository: String)? {
        guard url.scheme?.lowercased() == "https", url.host()?.lowercased() == "github.com" else { return nil }
        let parts = url.path().split(separator: "/")
        guard parts.count >= 4, parts[2].lowercased() == "pull" else { return nil }
        let owner = parts[0].lowercased()
        return (owner, owner + "/" + parts[1].lowercased())
    }

    init(id: UUID = UUID(), name: String, parentID: UUID? = nil, isCollapsed: Bool = false) {
        self.id = id
        self.name = name
        self.parentID = parentID
        self.isCollapsed = isCollapsed
    }
}

extension Space {
    public func pinFolderTreeIDs(_ id: UUID) -> Set<UUID> {
        guard pinFolders.contains(where: { $0.id == id }) else { return [] }
        var ids: Set<UUID> = [id]
        var changed = true
        while changed {
            let count = ids.count
            for folder in pinFolders where folder.parentID.map(ids.contains) == true { ids.insert(folder.id) }
            changed = ids.count != count
        }
        return ids
    }

    public func removeEmptyPinFolderTree(_ id: UUID) {
        let ids = pinFolderTreeIDs(id)
        guard !pinned.contains(where: { $0.pinFolderID.map(ids.contains) == true }) else { return }
        for folderID in ids { liveFolderRefreshTimes[folderID] = nil }
        pinFolders.removeAll { ids.contains($0.id) }
    }

    /// Move a folder tree to the root of another Space, retaining folder identifiers and metadata.
    /// The caller is responsible for moving the pins returned by `pinned` into the new Space.
    @discardableResult
    public func transferPinFolder(_ id: UUID, to destination: Space, resetGitHubFeeds: Bool = false) -> Bool {
        guard self !== destination, !isPrivate, !destination.isPrivate,
              pinFolders.contains(where: { $0.id == id }) else { return false }
        let ids = pinFolderTreeIDs(id)
        guard !destination.pinFolders.contains(where: { ids.contains($0.id) }) else { return false }
        var moved = pinFolders.filter { ids.contains($0.id) }
        for index in moved.indices {
            if moved[index].id == id { moved[index].parentID = nil }
            if resetGitHubFeeds, let feed = moved[index].feed, feed.isGitHubPullRequests {
                moved[index].feed = LiveFolderFeed(source: feed.source, title: feed.title, articles: [])
                moved[index].knownGitHubOwners = nil
                moved[index].hiddenGitHubOwners = nil
                moved[index].hiddenGitHubRepositories = nil
                moved[index].feedNeedsActivation = true
            }
            liveFolderRefreshTimes[moved[index].id] = nil
        }
        pinFolders.removeAll { ids.contains($0.id) }
        destination.pinFolders.append(contentsOf: moved)
        return true
    }

    /// Saved addresses in sidebar order, including pins in collapsed descendants.
    public func pinnedAddresses(inFolder id: UUID) -> [URL] {
        pinnedTabs(inFolder: id).compactMap { $0.pinnedHomeURL ?? $0.url }
    }

    func pinnedTabs(inFolder id: UUID) -> [BrowserTab] {
        guard !isPrivate, pinFolders.contains(where: { $0.id == id && $0.feed == nil }) else { return [] }
        let children = Dictionary(grouping: pinFolders, by: \.parentID)
        let pins = pinsByFolder
        var tabs: [BrowserTab] = []
        var visited = Set<UUID>()
        func collect(_ folder: UUID) {
            guard visited.insert(folder).inserted else { return }
            for child in children[folder] ?? [] { collect(child.id) }
            tabs.append(contentsOf: (pins[folder] ?? []).filter { !$0.isPrivate })
        }
        collect(id)
        return tabs
    }

    /// GitHub feed content and owner choices belong to the profile that fetched them.
    public func clearGitHubFoldersForProfileChange() {
        for index in pinFolders.indices {
            guard let feed = pinFolders[index].feed, feed.isGitHubPullRequests else { continue }
            pinFolders[index].feed = LiveFolderFeed(source: feed.source, title: feed.title, articles: [])
            pinFolders[index].knownGitHubOwners = nil
            pinFolders[index].hiddenGitHubOwners = nil
            pinFolders[index].hiddenGitHubRepositories = nil
            pinFolders[index].feedNeedsActivation = true
            liveFolderRefreshTimes[pinFolders[index].id] = nil
        }
    }

    public func setGitHubOwner(_ owner: String, shown: Bool, in folderID: UUID) {
        guard let index = pinFolders.firstIndex(where: { $0.id == folderID && $0.feed?.isGitHubPullRequests == true }) else { return }
        let normalized = owner.lowercased()
        let owners = pinFolders[index].githubOwners
        guard owners.contains(normalized) else { return }
        // Older saved folders may not have a remembered-owner list yet.
        pinFolders[index].knownGitHubOwners = owners
        var hidden = Set(pinFolders[index].hiddenGitHubOwners ?? [])
        if shown { hidden.remove(normalized) } else { hidden.insert(normalized) }
        pinFolders[index].hiddenGitHubOwners = hidden.isEmpty ? nil : hidden.sorted()
    }

    func setGitHubRepository(_ repository: String, shown: Bool, in folderID: UUID) {
        guard let index = pinFolders.firstIndex(where: { $0.id == folderID }),
              pinFolders[index].githubRepositories.contains(repository) else { return }
        var hidden = Set(pinFolders[index].hiddenGitHubRepositories ?? [])
        if shown { hidden.remove(repository) } else { hidden.insert(repository) }
        pinFolders[index].hiddenGitHubRepositories = hidden.isEmpty ? nil : hidden.sorted()
    }

    public var rootPins: [BrowserTab] { pinsByFolder[nil] ?? [] }

    public func pinFolderName(_ folder: PinFolder) -> String {
        var names = [folder.name]
        var parentID = folder.parentID
        while let id = parentID, let parent = pinFolders.first(where: { $0.id == id }) {
            names.append(parent.name)
            parentID = parent.parentID
        }
        return names.reversed().joined(separator: " / ")
    }

    public func canNestPinFolder(in id: UUID) -> Bool {
        guard let parent = pinFolders.first(where: { $0.id == id }), parent.feed == nil else { return false }
        var depth = 0
        var current: UUID? = id
        while let folderID = current, let folder = pinFolders.first(where: { $0.id == folderID }) {
            depth += 1
            current = folder.parentID
        }
        return depth > 0 && depth < PinFolder.maxDepth
    }

    @discardableResult
    public func addPinFolder(named name: String, inside parentID: UUID? = nil) -> PinFolder? {
        guard !isPrivate, let name = Self.validFolderName(name),
              parentID.map(canNestPinFolder) ?? true else { return nil }
        let folder = PinFolder(name: name, parentID: parentID)
        pinFolders.append(folder)
        return folder
    }

    public func renamePinFolder(_ id: UUID, to name: String) {
        guard let index = pinFolders.firstIndex(where: { $0.id == id }),
              let name = Self.validFolderName(name) else { return }
        pinFolders[index].name = name
    }

    public func setPinFolderIcon(_ id: UUID, to icon: String) {
        guard let index = pinFolders.firstIndex(where: { $0.id == id }) else { return }
        pinFolders[index].icon = Self.normalizedPinFolderIcon(icon)
    }

    nonisolated static func normalizedPinFolderIcon(_ icon: String) -> String? {
        let trimmed = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("symbol:") {
            let name = trimmed.dropFirst(7)
            guard !name.isEmpty, name.utf8.count <= 100,
                  name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else { return nil }
            return trimmed
        }
        let emoji = trimmed.hasPrefix("emoji:") ? String(trimmed.dropFirst(6)) : trimmed
        return emoji.first.map(String.init)
    }

    /// Copies a folder, its descendants, and their pins without sharing page sessions.
    @discardableResult
    public func duplicatePinFolder(_ id: UUID, didCopyPins: (([UUID: UUID]) -> Void)? = nil) -> PinFolder? {
        guard !isPrivate, let root = pinFolders.first(where: { $0.id == id }) else { return nil }
        let children = Dictionary(grouping: pinFolders, by: \.parentID)
        var ordered: [PinFolder] = []
        var pending = [root]
        var visited: Set<UUID> = []
        while let folder = pending.popLast() {
            guard visited.insert(folder.id).inserted else { continue }
            ordered.append(folder)
            pending.append(contentsOf: (children[folder.id] ?? []).reversed())
        }

        let ids = Dictionary(uniqueKeysWithValues: ordered.map { ($0.id, UUID()) })
        let copies = ordered.compactMap { original -> PinFolder? in
            guard let copyID = ids[original.id] else { return nil }
            var copy = PinFolder(id: copyID, name: original.name,
                                 parentID: original.id == id ? root.parentID : original.parentID.flatMap { ids[$0] },
                                 isCollapsed: original.isCollapsed)
            copy.icon = original.icon
            if let feed = original.feed {
                copy.feed = LiveFolderFeed(source: feed.source, title: feed.title, articles: [])
                copy.feedNeedsActivation = true
            }
            return copy
        }
        pinFolders.append(contentsOf: copies)
        var copiedIDs: [UUID: UUID] = [:]
        let pins = pinned.filter { $0.pinFolderID.map(visited.contains) ?? false }.map { original in
            let home = original.pinnedHomeURL ?? original.url
            let copy = BrowserTab(url: home, title: original.title, isPinned: true)
            copy.customTitle = original.customTitle
            copy.customIcon = original.customIcon
            copy.pinnedHomeURL = home
            copiedIDs[original.id] = copy.id
            copy.pinAsRow = original.pinAsRow
            copy.pinFolderID = original.pinFolderID.flatMap { ids[$0] }
            return copy
        }
        pinned.append(contentsOf: pins)
        didCopyPins?(copiedIDs)
        return copies.first
    }

    @discardableResult
    public func addPinnedLink(_ url: URL, toFolder id: UUID) -> Bool {
        guard !isPrivate, let index = pinFolders.firstIndex(where: { $0.id == id && $0.feed == nil }),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host()?.isEmpty == false else { return false }
        let pin = BrowserTab(url: url, isPinned: true)
        pin.pinnedHomeURL = url
        pin.pinFolderID = id
        pinned.append(pin)
        pinFolders[index].isCollapsed = false
        return true
    }

    public func togglePinFolder(_ id: UUID) {
        guard let index = pinFolders.firstIndex(where: { $0.id == id }) else { return }
        pinFolders[index].isCollapsed.toggle()
    }

    /// Deleting a folder lifts its direct children to the parent without changing pin order.
    public func removePinFolder(_ id: UUID) {
        guard let index = pinFolders.firstIndex(where: { $0.id == id }) else { return }
        liveFolderRefreshTimes.removeValue(forKey: id)
        let parent = pinFolders.remove(at: index).parentID
        for index in pinFolders.indices where pinFolders[index].parentID == id {
            pinFolders[index].parentID = parent
        }
        for tab in pinned where tab.pinFolderID == id { tab.pinFolderID = parent }
        invalidatePinGrouping()
    }

    /// Reorders a folder among its siblings or nests it in another folder.
    /// `beforeID` is a sibling in the destination; nil places the folder last.
    @discardableResult
    public func movePinFolder(_ id: UUID, into parentID: UUID?, before beforeID: UUID? = nil) -> Bool {
        guard let updated = reorderedPinFolders(id, into: parentID, before: beforeID) else { return false }
        pinFolders = updated
        return true
    }

    /// Checks the same cycle, depth and destination constraints as an actual move.
    public func canMovePinFolder(_ id: UUID, into parentID: UUID?) -> Bool {
        reorderedPinFolders(id, into: parentID, before: nil) != nil
    }

    private func reorderedPinFolders(_ id: UUID, into parentID: UUID?, before beforeID: UUID?) -> [PinFolder]? {
        guard !isPrivate, pinFolders.contains(where: { $0.id == id }), beforeID != id else { return nil }
        let recordsByID = Dictionary(uniqueKeysWithValues: pinFolders.map { ($0.id, $0) })
        let childrenByParent = Dictionary(grouping: pinFolders, by: \.parentID)
        if let parentID {
            guard let parent = recordsByID[parentID], parent.feed == nil else { return nil }
        }

        var descendants: Set<UUID> = [id]
        var frontier = [id]
        while let current = frontier.popLast() {
            for child in childrenByParent[current] ?? [] {
                if descendants.insert(child.id).inserted { frontier.append(child.id) }
            }
        }
        guard parentID.map({ !descendants.contains($0) }) ?? true else { return nil }

        var subtreeHeight = 1
        var levels: [(UUID, Int)] = [(id, 1)]
        var heightVisited: Set<UUID> = []
        while let (current, depth) = levels.popLast() {
            guard heightVisited.insert(current).inserted else { continue }
            subtreeHeight = max(subtreeHeight, depth)
            for child in childrenByParent[current] ?? [] { levels.append((child.id, depth + 1)) }
        }

        var parentDepth = 0
        var ancestor = parentID
        var ancestorVisited: Set<UUID> = []
        while let current = ancestor {
            guard ancestorVisited.insert(current).inserted,
                  let record = recordsByID[current] else { return nil }
            parentDepth += 1
            ancestor = record.parentID
        }
        guard parentDepth + subtreeHeight <= PinFolder.maxDepth else { return nil }
        if let beforeID {
            guard let before = recordsByID[beforeID], before.parentID == parentID else { return nil }
        }

        var updated = pinFolders
        guard let index = updated.firstIndex(where: { $0.id == id }) else { return nil }
        var moved = updated.remove(at: index)
        moved.parentID = parentID
        let insertion: Int
        if let beforeID, let before = updated.firstIndex(where: { $0.id == beforeID }) {
            insertion = before
        } else {
            insertion = updated.lastIndex(where: { $0.parentID == parentID }).map { $0 + 1 } ?? updated.endIndex
        }
        updated.insert(moved, at: insertion)
        return updated != pinFolders ? updated : nil
    }

    /// Applies the destination for a dragged folder over a folder heading.
    /// The top and bottom bands reorder it; the middle of a regular folder nests it.
    @discardableResult
    public func movePinFolder(_ id: UUID, relativeTo targetID: UUID, verticalFraction: Double) -> Bool {
        guard let target = pinFolders.first(where: { $0.id == targetID }), targetID != id else { return false }
        switch target.dropPlacement(at: verticalFraction) {
        case .before: return movePinFolder(id, into: target.parentID, before: target.id)
        case .inside: return movePinFolder(id, into: target.id)
        case .after: break
        }
        let siblings = pinFolders.filter { $0.parentID == target.parentID }
        let next = siblings.firstIndex { $0.id == target.id }.flatMap { index in
            siblings.dropFirst(index + 1).first
        }
        return movePinFolder(id, into: target.parentID, before: next?.id)
    }

    @discardableResult
    public func addLiveFolder(address: String, inside parentID: UUID? = nil) async throws -> PinFolder? {
        guard !isPrivate, parentID.map(canNestPinFolder) ?? true else { return nil }
        let feed = try await LiveFolderFeed.load(address: address)
        try Task.checkCancellation()
        guard let folder = addPinFolder(named: feed.title, inside: parentID),
              let index = pinFolders.firstIndex(where: { $0.id == folder.id }) else { return nil }
        pinFolders[index].feed = feed
        liveFolderRefreshTimes[folder.id] = .now
        return pinFolders[index]
    }

    /// A failed or cancelled refresh leaves the cached articles intact.
    @discardableResult
    public func refreshLiveFolder(_ id: UUID, minimumAge: TimeInterval = 0, allowActivation: Bool = true) async throws -> Bool {
        guard !isPrivate,
              let folder = pinFolders.first(where: { $0.id == id }), let oldFeed = folder.feed,
              !oldFeed.isGitHubPullRequests,
              allowActivation || folder.feedNeedsActivation != true,
              Date.now.timeIntervalSince(liveFolderRefreshTimes[id] ?? .distantPast) >= minimumAge,
              refreshingLiveFolderIDs.insert(id).inserted else { return false }
        defer { refreshingLiveFolderIDs.remove(id) }
        let feed = try await LiveFolderFeed.load(address: oldFeed.source.absoluteString)
        try Task.checkCancellation()
        guard let index = pinFolders.firstIndex(where: { $0.id == id && $0.feed == oldFeed }) else { return false }
        liveFolderRefreshTimes[id] = .now
        guard feed != oldFeed || folder.feedNeedsActivation == true else { return false }
        pinFolders[index].feed = feed
        pinFolders[index].feedNeedsActivation = nil
        return true
    }

    public var automaticGitHubFolderIDs: [UUID] {
        pinFolders.compactMap { $0.feed?.isGitHubPullRequests == true && $0.feedNeedsActivation != true ? $0.id : nil }
    }

    public var automaticGitHubFolderID: UUID? { automaticGitHubFolderIDs.first }

    /// Seed a completed creation locally. The usual sidebar refresh supplies the rest of the account's feed.
    @discardableResult
    public func recordCreatedGitHubPullRequest(_ url: URL, title: String, expectedFolderID: UUID?) -> Bool {
        guard !isPrivate, let project = PinFolder.githubProject(url) else { return false }
        let previous = pinFolders.first { folder in
            folder.feed?.isGitHubPullRequests == true && (expectedFolderID == nil || folder.id == expectedFolderID)
        }
        guard expectedFolderID == nil || previous?.id == expectedFolderID, previous?.feedNeedsActivation != true else { return false }
        var articles = previous?.feed?.articles ?? []
        guard !articles.contains(where: { $0.url.absoluteString.lowercased() == url.absoluteString.lowercased() }) else { return false }
        let label = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = project.repository + " #" + url.lastPathComponent
        articles.insert(.init(title: label.isEmpty ? fallback : String(label.prefix(512)), url: url), at: 0)
        let feed = LiveFolderFeed(source: LiveFolderFeed.gitHubPullsSource, title: "Pull Requests",
                                  articles: Array(articles.prefix(LiveFolderFeed.articleLimit)))
        guard let folder = previous ?? addPinFolder(named: feed.title),
              let index = pinFolders.firstIndex(where: { $0.id == folder.id }) else { return false }
        pinFolders[index].feed = feed
        pinFolders[index].knownGitHubOwners = pinFolders[index].githubOwners
        // Give GitHub's search index time to include the newly created PR before polling again.
        liveFolderRefreshTimes[folder.id] = .now
        return true
    }

    /// An explicit request can create or resume a folder. A scheduled request can only update its original folder.
    @discardableResult
    public func refreshGitHubPullRequests(cookies: [HTTPCookie], existingFolderID: UUID? = nil, userInitiated: Bool = false) async throws -> PinFolder? {
        try await refreshGitHubPullRequests(existingFolderID: existingFolderID, userInitiated: userInitiated) {
            try await LiveFolderFeed.loadGitHubPullRequests(cookies: cookies)
        }
    }

    @discardableResult
    func refreshGitHubPullRequests(existingFolderID: UUID? = nil, userInitiated: Bool = false, load: () async throws -> LiveFolderFeed) async throws -> PinFolder? {
        guard !isPrivate else { return nil }
        let original = pinFolders.first { folder in
            folder.feed?.isGitHubPullRequests == true && (existingFolderID == nil || folder.id == existingFolderID)
        }
        let refreshID = original?.id ?? id
        if let existingFolderID {
            guard let original else { return nil }
            if !userInitiated {
                guard original.feedNeedsActivation != true,
                      Date.now.timeIntervalSince(liveFolderRefreshTimes[existingFolderID] ?? .distantPast) >= 900 else { return nil }
            }
        }
        guard refreshingLiveFolderIDs.insert(refreshID).inserted else { return nil }
        defer { refreshingLiveFolderIDs.remove(refreshID) }
        let profileID = websiteProfileID
        let profileRevision = websiteProfileRevision
        try Task.checkCancellation()
        let feed = try await load()
        try Task.checkCancellation()
        guard websiteProfileID == profileID, websiteProfileRevision == profileRevision else { return nil }
        if let original {
            guard let index = pinFolders.firstIndex(where: { $0.id == original.id && $0.feed == original.feed }) else { return nil }
            let folder = pinFolders[index]
            if existingFolderID != nil && !userInitiated && folder.feedNeedsActivation == true { return nil }
            liveFolderRefreshTimes[folder.id] = .now
            let owners = Array(Set(folder.githubOwners + feed.articles.compactMap { PinFolder.githubProject($0.url)?.owner })).sorted()
            if existingFolderID != nil, !userInitiated, folder.feed == feed, owners == (folder.knownGitHubOwners ?? []) { return nil }
            pinFolders[index].feed = feed
            pinFolders[index].knownGitHubOwners = owners.isEmpty ? nil : owners
            pinFolders[index].feedNeedsActivation = nil
            return pinFolders[index]
        }
        guard existingFolderID == nil, !pinFolders.contains(where: { $0.feed?.isGitHubPullRequests == true }) else { return nil }
        guard let folder = addPinFolder(named: feed.title), let index = pinFolders.firstIndex(where: { $0.id == folder.id }) else { return nil }
        pinFolders[index].feed = feed
        pinFolders[index].knownGitHubOwners = pinFolders[index].githubOwners
        liveFolderRefreshTimes[folder.id] = .now
        return pinFolders[index]
    }

    public func setPinFolder(_ id: UUID?, for tab: BrowserTab) {
        guard id == nil || (!isPrivate && pinned.contains(where: { $0 === tab })
                            && pinFolders.contains(where: { $0.id == id && $0.feed == nil })) else { return }
        guard tab.pinFolderID != id else { return }
        tab.pinFolderID = id
        invalidatePinGrouping()
    }

    /// Moves several pinned tabs as one sidebar operation, preserving their current sidebar order.
    /// Live folders cannot own manually moved pins.
    @discardableResult
    public func movePinnedTabs(_ orderedIDs: [UUID], into folderID: UUID?) -> [BrowserTab]? {
        let requested = Set(orderedIDs)
        guard !isPrivate, !requested.isEmpty, requested.count == orderedIDs.count else { return nil }
        if let folderID, !pinFolders.contains(where: { $0.id == folderID && $0.feed == nil }) { return nil }
        let byID = Dictionary(uniqueKeysWithValues: pinned.map { ($0.id, $0) })

        // The sidebar supplies display order, including pane order for a selected split row.
        // A caller supplying only part of a split still moves the entire row.
        let split = splitGroup(in: pinned) ?? []
        let splitIDs = Set(split.map(\.id))
        let expandSplit = !splitIDs.isSubset(of: requested)
        var ids = Set<UUID>()
        var moving: [BrowserTab] = []
        for id in orderedIDs {
            guard let tab = byID[id] else { return nil }
            let members = expandSplit && splitIDs.contains(id) ? split : [tab]
            for member in members where ids.insert(member.id).inserted { moving.append(member) }
        }
        let unchanged = moving.allSatisfy { $0.pinFolderID == folderID }
        guard !unchanged else { return nil }

        var updated = pinned.filter { !ids.contains($0.id) }
        let insertion = updated.lastIndex(where: { $0.pinFolderID == folderID }).map { $0 + 1 } ?? updated.endIndex
        for tab in moving { tab.pinFolderID = folderID }
        updated.insert(contentsOf: moving, at: insertion)
        pinned = updated
        return moving
    }

    /// Restores one immediately preceding pin-folder operation if the pin set is still the same.
    @discardableResult
    public func restorePinnedOrganization(_ tabs: [BrowserTab], folders: [PinFolder],
                                          folderIDs: [UUID: UUID?]) -> Bool {
        guard !isPrivate, Set(tabs.map(\.id)) == Set(pinned.map(\.id)) else { return false }
        for tab in tabs {
            if let folderID = folderIDs[tab.id] ?? nil,
               !folders.contains(where: { $0.id == folderID && $0.feed == nil }) { return false }
        }
        restorePinFolders(folders)
        for tab in tabs { tab.pinFolderID = folderIDs[tab.id] ?? nil }
        pinned = tabs
        return true
    }

    /// Moves a pinned tab into a folder and optionally places it beside another pinned tab.
    @discardableResult
    public func movePinnedTab(_ id: UUID, into folderID: UUID?, relativeTo targetID: UUID? = nil,
                              after: Bool = false) -> Bool {
        guard !isPrivate, let sourceIndex = pinned.firstIndex(where: { $0.id == id }), id != targetID else { return false }
        if let folderID {
            guard pinFolders.contains(where: { $0.id == folderID && $0.feed == nil }) else { return false }
        }
        if let targetID {
            guard let target = pinned.first(where: { $0.id == targetID }), target.pinFolderID == folderID else { return false }
        }

        let group = splitGroup(in: pinned).flatMap { $0.contains(where: { $0.id == id }) ? $0 : nil } ?? [pinned[sourceIndex]]
        let ids = Set(group.map(\.id))
        guard targetID.map({ !ids.contains($0) }) ?? true else { return false }
        let originalOrder = pinned.map(\.id)
        let originalFolder = pinned[sourceIndex].pinFolderID
        let moving = pinned.filter { ids.contains($0.id) }
        var updated = pinned.filter { !ids.contains($0.id) }
        let insertion: Int
        if let targetID, let targetIndex = updated.firstIndex(where: { $0.id == targetID }) {
            insertion = targetIndex + (after ? 1 : 0)
        } else if let lastInFolder = updated.lastIndex(where: { $0.pinFolderID == folderID }) {
            insertion = lastInFolder + 1
        } else {
            insertion = updated.endIndex
        }
        updated.insert(contentsOf: moving, at: insertion)
        guard updated.map(\.id) != originalOrder || originalFolder != folderID else { return false }
        for tab in moving { tab.pinFolderID = folderID }
        pinned = updated
        return true
    }

    public func restorePinFolders(_ records: [PinFolder]) {
        var seen = Set<UUID>()
        pinFolders = isPrivate ? [] : records.filter { seen.insert($0.id).inserted }
        let parents = Dictionary(uniqueKeysWithValues: pinFolders.map { ($0.id, $0.parentID) })
        for index in pinFolders.indices {
            let folder = pinFolders[index]
            var visited = Set([folder.id])
            var parent = folder.parentID
            while let id = parent {
                guard visited.count < PinFolder.maxDepth, visited.insert(id).inserted, let next = parents[id] else {
                    pinFolders[index].parentID = nil
                    break
                }
                parent = next
            }
        }
        for tab in pinned {
            if let id = tab.pinFolderID, !parents.keys.contains(id) { tab.pinFolderID = nil }
        }
        for tab in today { tab.pinFolderID = nil }
        invalidatePinGrouping()
    }

    private static func validFolderName(_ input: String) -> String? {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(100))
    }
}

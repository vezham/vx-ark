import Foundation
import BrowserCore

extension ArkBookmark {
    static func supports(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host?.isEmpty == false
            && url.user == nil && url.password == nil
    }
}

extension BrowserTab {
    var bookmarkID: UUID { syncPinID ?? id }
    var bookmarkURL: URL? {
        guard isPinned, !isPrivate, favoriteID == nil, let home = pinnedHomeURL ?? url,
              ArkBookmark.supports(home) else { return nil }
        return home
    }
}

extension Space {
    /// Use the saved address even if the live page has navigated elsewhere.
    var bookmarkChildren: [ArkBookmark] {
        let folders = Dictionary(grouping: pinFolders.filter { $0.feed == nil }, by: \.parentID)
        let links = Dictionary(grouping: pinned, by: \.pinFolderID)
        func children(_ parent: UUID?) -> [ArkBookmark] {
            let groups = (folders[parent] ?? []).map { folder in
                ArkBookmark(id: folder.id, title: folder.name, children: children(folder.id), createdAt: nil)
            }
            return groups + (links[parent] ?? []).compactMap { tab in
                guard let url = tab.bookmarkURL else { return nil }
                let title = tab.customTitle ?? (tab.canReturnToPinnedPage ? url.absoluteString : tab.displayTitle)
                return ArkBookmark(id: tab.bookmarkID, title: title, url: url, createdAt: nil, tabID: tab.id)
            }
        }
        return children(nil)
    }

    /// A saved page starts unloaded and uses the same folder and row model as a dragged pin.
    @discardableResult
    func addBookmarkPin(url: URL, title: String, parent: UUID?) -> BrowserTab {
        let tab = BrowserTab(url: url, title: title, isPinned: true)
        tab.pinnedHomeURL = url
        tab.customTitle = title.isEmpty ? nil : title
        tab.pinAsRow = true
        pinned.append(tab)
        setPinFolder(parent, for: tab)
        return tab
    }
}

extension Library {
    func bookmarkSpaces(for profile: UUID?) -> [Space] {
        regularSpaces.filter { $0.websiteProfileID == profile && $0.id != Preferences.agentSpaceID }
    }

    func bookmarkTree(for profile: UUID?) -> [ArkBookmark] {
        bookmarkSpaces(for: profile).compactMap { space in
            let children = space.bookmarkChildren
            guard !children.isEmpty else { return nil }
            return ArkBookmark(id: space.id, title: space.name, children: children, createdAt: nil)
        }
    }

    /// Merge a deliberate file or browser import directly into this Space.
    /// Repeated imports reuse folders and skip addresses already in that folder.
    func importBookmarkPins(_ nodes: [ArkBookmark], into space: Space) -> Int {
        let profile = space.websiteProfileID
        guard !nodes.isEmpty, bookmarkSpaces(for: profile).contains(where: { $0 === space }) else { return 0 }
        let before = bookmarkTree(for: profile)
        var addresses: [UUID?: Set<URL>] = [:]
        for pin in space.pinned {
            if let url = pin.bookmarkURL { addresses[pin.pinFolderID, default: []].insert(url) }
        }
        var count = 0
        func insert(_ items: [ArkBookmark], parent: UUID?) {
            for item in items {
                if let children = item.children {
                    // Keep every link at the deepest supported level.
                    if let parent, !space.canNestPinFolder(in: parent) {
                        insert(children, parent: parent)
                        continue
                    }
                    let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    let name = title.isEmpty ? "Untitled" : String(title.prefix(100))
                    let folder = space.pinFolders.first { $0.parentID == parent && $0.feed == nil && $0.name == name }
                        ?? space.addPinFolder(named: name, inside: parent)
                    insert(children, parent: folder?.id ?? parent)
                } else if let url = item.url, ArkBookmark.supports(url),
                          addresses[parent, default: []].insert(url).inserted {
                    space.addBookmarkPin(url: url, title: item.title, parent: parent)
                    count += 1
                }
            }
        }
        insert(nodes, parent: nil)
        scheduleSave()
        reportBookmarkChanges(profile: profile, before: before, after: bookmarkTree(for: profile), target: nil)
        return count
    }
}

extension Browser {
    func openBookmark(_ node: ArkBookmark) {
        guard !currentSpace.isPrivate, !isPrivateWindow, currentTab?.isPrivate != true,
              let url = node.url else { return }
        let profile = currentSpace.websiteProfileID
        for space in library.bookmarkSpaces(for: profile) {
            if let pin = space.pinned.first(where: { $0.bookmarkID == node.id && $0.bookmarkURL == url }) {
                select(pin)
                return
            }
        }
    }
}

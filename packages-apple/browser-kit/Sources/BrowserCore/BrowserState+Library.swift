#if os(iOS)
import Foundation
import UIKit
import WebKit
import Suggest

extension BrowserState {
    /// Imports Arc Spaces and top apps into fresh local profiles for Arc's custom profiles.
    public func importArcSidebar(_ sidebar: ArcSidebarImport) {
        var imported: [Space] = []
        var profiles: [String: UUID] = [:]
        func destinationProfile(_ key: String?) -> UUID? {
            guard let key, !key.isEmpty else { return nil }
            if let existing = profiles[key] { return existing }
            guard let profile = WebsiteProfile(name: "Arc \(key)") else { return nil }
            settings.websiteProfiles.append(profile)
            profiles[key] = profile.id
            return profile.id
        }
        for source in sidebar.spaces {
            let space = Space(name: source.name, colorIndex: regularSpaces.count + imported.count)
            space.symbol = source.symbol
            space.websiteProfileID = destinationProfile(source.profileKey)
            var folders: [String: UUID] = [:]
            for folder in source.folders {
                let parent = folder.parentID.flatMap { folders[$0] }
                if let created = space.addPinFolder(named: folder.name, inside: parent) {
                    folders[folder.id] = created.id
                    if let icon = folder.icon { space.setPinFolderIcon(created.id, to: icon) }
                    if folder.isExpanded == false { space.togglePinFolder(created.id) }
                } else {
                    folders[folder.id] = parent
                }
            }
            space.pinned = source.pins.map { link in
                let tab = BrowserTab(url: link.url, title: link.title, isPinned: true)
                tab.pinnedHomeURL = link.url
                return tab
            }
            for (link, tab) in zip(source.pins, space.pinned) {
                space.setPinFolder(link.folderID.flatMap { folders[$0] }, for: tab)
            }
            space.today = source.tabs.map { BrowserTab(url: $0.url, title: $0.title) }
            imported.append(space)
        }
        spaces.insert(contentsOf: imported, at: regularSpaces.count)
        for (key, favorites) in sidebar.favoritesByProfile {
            let profile = destinationProfile(key.isEmpty ? nil : key)
            for favorite in favorites { addFavorite(url: favorite.url, title: favorite.title, profileID: profile) }
        }
        scheduleSave()
    }

    /// Recent pages for a favourite, limited to the active non-private website profile.
    public func recentPages(forFavorite url: URL) async -> [HistoryEntry] {
        guard !currentSpace.isPrivate, currentTab?.isPrivate != true,
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host()?.lowercased() else { return [] }
        let spaceID = currentSpace.id
        let profileID = currentSpace.websiteProfileID
        let profileRevision = currentSpace.websiteProfileRevision
        let sharedHost = ["notion.so", "figma.com", "linear.app"].first {
            host == $0 || host.hasSuffix("." + $0)
        }
        let pages = await profileHistory.store(for: profileID).recentVisits(
            forHost: sharedHost ?? host, limit: 5, includingSubdomains: sharedHost != nil)
        guard !Task.isCancelled, currentSpace.id == spaceID, !currentSpace.isPrivate,
              currentTab?.isPrivate != true, currentSpace.websiteProfileID == profileID,
              currentSpace.websiteProfileRevision == profileRevision else { return [] }
        return pages
    }

    // MARK: Website data

    public func historyVisits(matching text: String, limit: Int) async -> [HistoryStore.ImportedVisit] {
        guard !currentSpace.isPrivate else { return [] }
        return await profileHistory.store(for: currentSpace.websiteProfileID)
            .extensionHistory(matching: text, start: .distantPast, end: .distantFuture, limit: limit)
    }

    public func removeHistoryVisits(_ urls: Set<URL>, profileID: UUID?) async {
        guard !currentSpace.isPrivate, profileID == currentSpace.websiteProfileID else { return }
        _ = await profileHistory.store(for: profileID).removeVisits(at: urls)
        scheduleSave()
    }

    public func clearHistory() async {
        await clearBrowsingActivity()
    }

    public func clearCache() async {
        await WKWebsiteDataStore.default().clearCachedResources()
        for id in Set(settings.websiteProfiles.map(\.id) + regularSpaces.compactMap(\.websiteProfileID)) {
            await pool.regularConfiguration(for: id).websiteDataStore.clearCachedResources()
        }
        URLCache.shared.removeAllCachedResponses()
        showToast("Cache cleared")
    }

    /// Forgets cookies and site storage from regular tabs. Private tabs have their own store.
    public func clearWebsiteData() async {
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                      modifiedSince: .distantPast)
        for id in Set(settings.websiteProfiles.map(\.id) + regularSpaces.compactMap(\.websiteProfileID)) {
            let store = pool.regularConfiguration(for: id).websiteDataStore
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        }
        HTTPCookieStorage.shared.removeCookies(since: .distantPast)
        // The open page still looks signed in until it's loaded again.
        if currentTab?.isPrivate == false { reload() }
    }

    /// Returns only cookies that WebKit already holds for this Space's website profile.
    /// Callers must further restrict the destination domain before sending a request.
    public func cookies(for space: Space) async -> [HTTPCookie] {
        guard !space.isPrivate else { return [] }
        return await pool.regularConfiguration(for: space.websiteProfileID).websiteDataStore.httpCookieStore.allCookies()
    }

    // MARK: Spaces

    func websiteProfileID(for tab: BrowserTab) -> UUID? {
        guard !tab.isPrivate else { return nil }
        return spaces.first { $0.allTabs.contains { $0 === tab } }?.websiteProfileID
    }

    public func assignWebsiteProfile(_ id: UUID?, to space: Space) {
        guard regularSpaces.contains(where: { $0 === space }), space.websiteProfileID != id,
              id.map({ id in settings.websiteProfiles.contains { $0.id == id } }) ?? true else { return }
        for tab in space.allTabs {
            cancelPrompts(for: tab.id)
            cancelPageCapture(of: tab)
            pool.resetSession(for: tab.id)
            tab.interactionState = nil
            tab.websiteSessionProfileID = nil
            tab.loadError = nil
            tab.canGoBack = false
            tab.canGoForward = false
            tab.isLoading = false
            tab.isAwaitingFirstPaint = false
            tab.isChromeCompact = false
            tab.pageBackground = nil
            discardTabThumbnail(tab.id)
        }
        if currentSpace === space {
            readerArticle = nil
            siteStyleHost = nil
            isTabSwitcherPresented = false
            isRecentTabPreviewsPresented = false
            isNewTabSheetPresented = false
        }
        space.clearGitHubFoldersForProfileChange()
        space.websiteProfileID = id
        scheduleSave()
    }

    public func renameWebsiteProfile(_ id: UUID, to name: String) {
        guard let index = settings.websiteProfiles.firstIndex(where: { $0.id == id }) else { return }
        var profile = settings.websiteProfiles[index]
        guard profile.rename(to: name) else { return }
        settings.websiteProfiles[index] = profile
    }

    public func deleteWebsiteProfile(_ id: UUID) async {
        guard settings.websiteProfiles.contains(where: { $0.id == id }) else { return }
        let affectedSpaces = regularSpaces.filter { $0.websiteProfileID == id }
        let affectedTabs = affectedSpaces.flatMap(\.allTabs)
        for space in affectedSpaces { assignWebsiteProfile(nil, to: space) }
        for tab in affectedTabs {
            tab.interactionState = nil
            tab.websiteSessionProfileID = nil
        }
        removeWebsiteProfileReferences(id)
        settings.websiteProfiles.removeAll { $0.id == id }
        await pool.deleteWebsiteDataStore(for: id)
        await profileHistory.deleteProfile(id)
        scheduleSave()
    }

    public func addSpace() {
        let used = Set(spaces.map(\.colorIndex))
        let color = (0..<6).first { !used.contains($0) } ?? spaces.count
        let space = Space(name: "Space \(regularSpaces.count + 1)", symbol: "circle.fill", colorIndex: color)
        // Private stays at the end.
        spaces.insert(space, at: spaces.firstIndex { $0.isPrivate } ?? spaces.endIndex)
        scheduleSave()
    }

    @discardableResult
    public func importSpaceLinks(_ archive: SpaceLinkArchive) -> Space {
        let profileID = archive.makeImportedWebsiteProfile(in: &settings.websiteProfiles)
        let space = archive.makeSpace(colorIndex: regularSpaces.count, websiteProfileID: profileID)
        spaces.insert(space, at: regularSpaces.count)
        scheduleSave()
        return space
    }

    public func websiteProfileName(for space: Space) -> String? {
        guard let profileID = space.websiteProfileID else { return nil }
        return settings.websiteProfiles.first { $0.id == profileID }?.name
    }

    public func deleteSpace(_ space: Space) {
        if space.isPrivate { closePrivateSpace(); return }
        guard regularSpaces.count > 1, let i = spaces.firstIndex(where: { $0.id == space.id }) else { return }
        space.allTabs.forEach { pool.remove($0.id) }
        spaces.remove(at: i)
        if selectedSpaceID == space.id { selectedSpaceID = regularSpaces[0].id }
        if settings.externalLinksSpaceID == space.id { settings.externalLinksSpaceID = nil }
        settings.linkRoutingRules.removeAll { $0.spaceID == space.id }
        scheduleSave()
    }

    /// A link opened from another app (once this is the default browser).
    public func openExternal(_ url: URL) {
        // Never into Private: links from other apps belong with your normal tabs.
        let target = routedSpace(for: url) ?? regularSpaces.first { $0.id == settings.externalLinksSpaceID } ?? regularTargetSpace
        isNewTabSheetPresented = false
        newTab(url: url, in: target, source: .link)
    }

    func routedSpace(for url: URL) -> Space? {
        guard settings.linkRoutingEnabled, !settings.linkRoutingRules.isEmpty else { return nil }
        let spaces = regularSpaces
        let rule = RouteRule.bestMatch(for: url, rules: settings.linkRoutingRules, destinations: Set(spaces.map(\.id)))
        return rule.flatMap { match in spaces.first { $0.id == match.spaceID } }
    }

    // MARK: Archive

    public func restoreFromArchive(_ tab: BrowserTab) {
        guard archive.contains(where: { $0.id == tab.id }) else { return }
        archive.removeAll { $0.id == tab.id }
        if let original = regularSpaces.first(where: { $0.id == tab.archiveInfo?.spaceID && $0.websiteProfileID == tab.websiteSessionProfileID }) {
            selectSpace(original)
        }
        restoreTabInCurrentProfile(tab)
    }

    public func clearArchive() {
        guard !currentSpace.isPrivate else { return }
        let profile = currentSpace.websiteProfileID
        archive.removeAll { $0.websiteSessionProfileID == profile }
        scheduleSave()
    }

    // MARK: Saved sites

    public func isSaved(_ url: URL) -> Bool {
        let key = URLNormalizer.key(for: url)
        return saved.contains { URLNormalizer.key(for: $0.url) == key }
    }

    /// The page menu's Save / Unsave for the current page. Keeps a picture of the page for the list.
    public func toggleSavedForCurrentTab() {
        guard let tab = currentTab, let url = tab.url else { return }
        let key = URLNormalizer.key(for: url)
        if let existing = saved.first(where: { URLNormalizer.key(for: $0.url) == key }) {
            removeSaved(existing)
            showToast("Removed from Saved")
            return
        }
        let site = SavedSite(url: url, title: tab.displayTitle, isSyncable: !tab.isPrivate && !currentSpace.isPrivate)
        saved.insert(site, at: 0)
        if let image = pool.existingSession(for: tab.id)?.renderThumbnail() ?? thumbnails[tab.id] {
            thumbnails[site.id] = image
            // A private page's picture stays in memory, like private tabs' own.
            if !tab.isPrivate, let thumbnailStore, let data = image.jpegData(compressionQuality: 0.7) {
                let id = site.id
                Task.detached(priority: .utility) { thumbnailStore.save(data, for: id) }
            }
        }
        showToast("Saved")
        scheduleSave()
    }

    public func removeSaved(_ site: SavedSite) {
        saved.removeAll { $0.id == site.id }
        thumbnails[site.id] = nil
        if let thumbnailStore {
            let id = site.id
            Task.detached(priority: .utility) { thumbnailStore.remove(id) }
        }
        scheduleSave()
    }

    // MARK: Favourites

    public func isFavorite(_ url: URL) -> Bool {
        let key = URLNormalizer.key(for: url)
        return favorites.contains { URLNormalizer.key(for: $0.url) == key }
    }

    public func addFavorite(url: URL, title: String) {
        addFavorite(url: url, title: title, profileID: currentSpace.websiteProfileID)
    }

    public func removeFavorite(_ fav: Favorite) {
        favorites.removeAll { $0.id == fav.id }
        Task { await profileHistory.store(for: currentSpace.websiteProfileID).setBookmarked(fav.url, false) }
        scheduleSave()
    }

    public func renameFavorite(_ fav: Favorite, to name: String) {
        guard let i = favorites.firstIndex(where: { $0.id == fav.id }) else { return }
        favorites[i].customName = name.isEmpty ? nil : name
        scheduleSave()
    }

    public func moveFavorites(fromOffsets: IndexSet, toOffset: Int) {
        var sorted = favorites.sorted { $0.order < $1.order }
        sorted.move(fromOffsets: fromOffsets, toOffset: toOffset)
        for i in sorted.indices { sorted[i].order = i }
        favorites = sorted
        scheduleSave()
    }
}
#endif

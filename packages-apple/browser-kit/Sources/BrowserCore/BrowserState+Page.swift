#if os(iOS)
import Foundation
import UIKit
import WebKit
import Suggest

extension BrowserState {
    // MARK: Links

    /// Long-press > Open in Background: a new today tab right after the opener, loading quietly.
    public func openInBackground(_ url: URL, from opener: BrowserTab?) {
        let space = opener.flatMap { o in spaces.first { $0.allTabs.contains { $0.id == o.id } } } ?? currentSpace
        let tab = BrowserTab(url: url, isPrivate: opener?.isPrivate ?? false)
        let after = opener.flatMap { o in space.today.firstIndex { $0.id == o.id } }.map { $0 + 1 } ?? 0
        space.today.insert(tab, at: after)
        session(for: tab).load(url, source: .link)
        // Loading made it most-recently-used in the pool; the visible tab must stay ahead of it.
        if let current = currentTab { _ = session(for: current) }
        showToast("Opened in background")
        scheduleSave()
    }

    public func openAllPinnedTabs(in folder: PinFolder, space: Space) {
        let tabs = space.pinnedAddresses(inFolder: folder.id).map { BrowserTab(url: $0) }
        guard !tabs.isEmpty else { return }
        // A folder can hold many pages. Each gets a WebView when it is selected.
        space.today.insert(contentsOf: tabs, at: 0)
        showToast(tabs.count == 1 ? "Opened 1 tab in background" : "Opened \(tabs.count) tabs in background")
        scheduleSave()
    }

    public func showToast(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // MARK: Desktop / mobile sites

    /// Desktop on the inner display, mobile on the outer, unless the site has an override.
    func prefersDesktop(for url: URL?) -> Bool {
        if let host = url.map(URLNormalizer.displayHost), let o = settings.siteDesktopOverrides[host] { return o }
        return isUnfolded && settings.desktopSitesWhenUnfolded
    }

    /// "Request Desktop Site" / "Request Mobile Site": remembered for the site, page reloads.
    public func toggleDesktopSite() {
        guard let tab = currentTab, let url = tab.url else { return }
        let host = URLNormalizer.displayHost(url)
        let wantDesktop = !tab.isDesktopSite
        // Store an override only when it differs from what the posture would pick anyway.
        let natural = isUnfolded && settings.desktopSitesWhenUnfolded
        settings.siteDesktopOverrides[host] = wantDesktop == natural ? nil : wantDesktop
        // reloadFromOrigin re-runs the navigation policy, so the new content mode applies.
        session(for: tab).webView.reloadFromOrigin()
    }

    // MARK: Current page actions

    public var currentWebView: WKWebView? {
        currentTab.flatMap { pool.existingSession(for: $0.id)?.webView }
    }

    public func goBack() { currentTab.map { session(for: $0).webView.goBack() } }
    public func goForward() { currentTab.map { session(for: $0).webView.goForward() } }
    public func reload() { currentTab.map { session(for: $0).reloadOrLoad() } }
    public func stopLoading() { currentTab.map { session(for: $0).webView.stopLoading() } }

    /// Cmd-F: the system find bar (same one Safari uses), which sits above the keyboard.
    public func findInPage() {
        guard let tab = currentTab, tab.url != nil else { return }
        session(for: tab).webView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    /// Cmd-D: toggles the current page in favourites.
    public func toggleFavoriteForCurrentTab() {
        guard let tab = currentTab, let url = tab.url else { return }
        let key = URLNormalizer.key(for: url)
        if let f = favorites.first(where: { URLNormalizer.key(for: $0.url) == key }) { removeFavorite(f) }
        else { addFavorite(url: url, title: tab.displayTitle) }
    }

    public func togglePinned(_ tab: BrowserTab) {
        // Pinned tabs outlive closing; private ones shouldn't.
        guard !tab.isPrivate else { return }
        let space = spaces.first { $0.allTabs.contains { $0.id == tab.id } } ?? currentSpace
        if tab.isPinned {
            space.pinned.removeAll { $0.id == tab.id }
            space.setPinFolder(nil, for: tab)
            space.today.insert(tab, at: 0)
            tab.pinnedHomeURL = nil
        } else {
            space.today.removeAll { $0.id == tab.id }
            space.pinned.append(tab)
            tab.pinnedHomeURL = tab.url
        }
        tab.isPinned.toggle()
        scheduleSave()
    }

    @discardableResult
    public func moveTodayTabToPinned(_ id: UUID, in space: Space, into folderID: UUID? = nil,
                                    relativeTo targetID: UUID? = nil, after: Bool = false) -> Bool {
        guard !space.isPrivate, regularSpaces.contains(where: { $0 === space }),
              space.today.contains(where: { $0.id == id }) else { return false }
        if let group = space.splitGroup(in: space.allTabs), group.contains(where: { $0.id == id }), group.count > 1 {
            guard targetID.map({ target in !group.contains(where: { $0.id == target }) }) ?? true else { return false }
            let ordered = group
            if let targetID {
                for tab in ordered.reversed() {
                    guard moveOneTodayTabToPinned(tab.id, in: space, into: folderID, relativeTo: targetID, after: after) else { return false }
                }
            } else {
                for tab in ordered {
                    guard moveOneTodayTabToPinned(tab.id, in: space, into: folderID) else { return false }
                }
            }
            return true
        }
        return moveOneTodayTabToPinned(id, in: space, into: folderID, relativeTo: targetID, after: after)
    }

    private func moveOneTodayTabToPinned(_ id: UUID, in space: Space, into folderID: UUID?,
                                         relativeTo targetID: UUID? = nil, after: Bool = false) -> Bool {
        guard !space.isPrivate, regularSpaces.contains(where: { $0 === space }),
              let sourceIndex = space.today.firstIndex(where: { $0.id == id }) else { return false }
        if let folderID {
            guard space.pinFolders.contains(where: { $0.id == folderID && $0.feed == nil }) else { return false }
        }
        if let targetID {
            guard let target = space.pinned.first(where: { $0.id == targetID }), target.pinFolderID == folderID else { return false }
        }

        let tab = space.today.remove(at: sourceIndex)
        tab.isPinned = true
        tab.pinnedHomeURL = tab.url
        tab.pinFolderID = folderID
        let insertion: Int
        if let targetID, let targetIndex = space.pinned.firstIndex(where: { $0.id == targetID }) {
            insertion = targetIndex + (after ? 1 : 0)
        } else if let lastInFolder = space.pinned.lastIndex(where: { $0.pinFolderID == folderID }) {
            insertion = lastInFolder + 1
        } else {
            insertion = space.pinned.endIndex
        }
        space.pinned.insert(tab, at: insertion)
        scheduleSave()
        return true
    }

    @discardableResult
    public func movePinnedTabToToday(_ id: UUID, in space: Space, before targetID: UUID) -> Bool {
        guard !space.isPrivate, regularSpaces.contains(where: { $0 === space }),
              let sourceIndex = space.pinned.firstIndex(where: { $0.id == id }),
              let targetIndex = space.today.firstIndex(where: { $0.id == targetID }) else { return false }
        let tab = space.pinned.remove(at: sourceIndex)
        tab.pinFolderID = nil
        tab.isPinned = false
        tab.pinnedHomeURL = nil
        space.today.insert(tab, at: targetIndex)
        scheduleSave()
        return true
    }

    /// Return a pinned tab to the page it was pinned at.
    public func returnToPinnedPage(_ tab: BrowserTab) {
        guard tab.canReturnToPinnedPage, let home = tab.pinnedHomeURL else { return }
        select(tab)
        session(for: tab).load(home, source: .typed)
    }

    /// Call on launch and when returning to the foreground.
    public func archiveStaleTabs(now: Date = .now) {
        guard settings.automaticArchiveInterval != nil else { return }
        for space in spaces where !space.isPrivate {
            let activePair = space.activeSplitMembers == nil ? nil : space.splitPair
            let staleIDs = settings.archivableTabIDs(in: space, now: now, splits: space.splitPair.map { [$0.tabs] } ?? []) { tab in
                if self.syncCoordinator.protectsFromArchive(tab.id, now: now) { return true }
                if activePair?.contains(tab.id) == true || activePrompt?.tabID == tab.id { return true }
                guard let session = pool.existingSession(for: tab.id) else { return false }
                let web = session.webView
                return session.hasPageActivity || web.cameraCaptureState != .none || web.microphoneCaptureState != .none
            }
            guard !staleIDs.isEmpty else { continue }
            let stale = space.today.filter { staleIDs.contains($0.id) }
            if let pair = space.splitPair, staleIDs.contains(pair.first) { space.splitPair = nil }
            space.today.removeAll { staleIDs.contains($0.id) }
            for tab in stale {
                pool.existingSession(for: tab.id)?.freeze()
                pool.remove(tab.id)
                tab.websiteSessionProfileID = space.websiteProfileID
                tab.archiveInfo = TabArchiveInfo(date: now, automatic: true, spaceID: space.id)
            }
            archive.insert(contentsOf: stale.filter { !$0.isPrivate }, at: 0)
        }
        archive = Array(archive.prefix(TabArchiveInfo.limit))
        scheduleSave()
    }
}
#endif

import AppKit
import BrowserCore
import Suggest

extension Browser {
    func splits(in space: Space) -> [TabSplit] {
        if space.isPrivate { return isPrivateWindow ? privateSplitGroups : [] }
        return splitBySpace[space.id]?.groups ?? []
    }

    func split(containing tabID: UUID, in space: Space) -> TabSplit? {
        if space.isPrivate { return splits(in: space).first { $0.contains(tabID) } }
        return splitBySpace[space.id]?.group(containing: tabID)
    }

    func setSplits(_ groups: [TabSplit], in space: Space) {
        if space.isPrivate {
            if isPrivateWindow, privateSplitGroups != groups { privateSplitGroups = groups }
            return
        }
        let value = groups.isEmpty ? nil : SpaceSplitGroups(groups)
        if splitBySpace[space.id] != value { splitBySpace[space.id] = value }
    }

    /// Callers add disjoint groups or update a group using at least one of its original panes.
    func storeSplit(_ split: TabSplit, in space: Space) {
        var groups = splits(in: space)
        if let index = groups.firstIndex(where: { group in split.tabs.contains(where: group.contains) }) {
            groups[index] = split
        } else {
            groups.append(split)
        }
        if split.isOpen {
            for index in groups.indices where !groups[index].contains(split.focused) {
                groups[index].isOpen = false
            }
        }
        setSplits(groups, in: space)
    }

    func storeMovedSplit(_ original: TabSplit, from source: Space, to destination: Space) {
        var split = original
        if let favoriteID = split.favoriteID,
           library.browsingProfile(in: source) != library.browsingProfile(in: destination)
            || splits(in: destination).contains(where: { $0.favoriteID == favoriteID }) {
            split.favoriteID = nil
        }
        split.isOpen = false
        storeSplit(split, in: destination)
    }

    func duplicateSplitGroups(for copiedIDs: [UUID: UUID], in space: Space) {
        for var group in splits(in: space) where group.tabs.allSatisfy({ copiedIDs[$0] != nil }) {
            for id in group.tabs {
                if let copy = copiedIDs[id], let layout = group.layout.replacing(id, with: .pane(copy)) { group.layout = layout }
            }
            group.focused = copiedIDs[group.focused] ?? group.first
            group.favoriteID = nil
            group.isOpen = false
            storeSplit(group, in: space)
        }
    }

    /// Option-click keeps the original on the left and opens an independent copy on the right.
    func duplicateCurrentTabInSplit() {
        guard activeSplit == nil, let source = currentTab, canSplitPane(source, on: .sideBySide) else { return }
        guard source.url != nil else { addBlankSplitPane(); return }
        let space = currentSpace
        let tabs = source.isPinned ? space.pinned : space.today
        guard let index = tabs.firstIndex(where: { $0 === source }) else { return }
        let copy = makeSidebarCopy(of: source, in: space)
        if source.isPinned {
            space.pinned.insert(copy, at: index + 1)
            space.setPinFolder(source.pinFolderID, for: copy)
        } else {
            space.today.insert(copy, at: index + 1)
        }
        splitWith(copy)
        focusSplitPane(copy)
        library.tabMirroringDidChange(in: space, from: self)
    }

    /// Keep only the state owned by the current address prompt. A normal blank
    /// tab or a later edit of an existing split must never roll back a layout.
    struct PendingSplit {
        let blank: BrowserTab
        let previous: BrowserTab
        let layout: TabSplit?
        let created: [BrowserTab]
    }

    func dismissCommandBar() {
        let draft = pendingSplit
        commandBar = nil
        guard let draft, currentTab === draft.blank, draft.blank.url == nil,
              !draft.blank.isLoading, draft.blank.loadError == nil,
              let group = activeSplit, currentSpace.allTabs.contains(where: { $0 === draft.previous }),
              draft.created.allSatisfy({ tab in
                  group.contains(tab.id) && currentSpace.today.contains(where: { $0 === tab })
              }) else { return }

        // A mixed split also created working copies of its pins. The originals
        // and the original split tree stay independent of those temporary tabs.
        if let prior = draft.layout, canShowSplit(prior, in: currentSpace) {
            storeSplit(prior, in: currentSpace)
        }
        select(draft.previous)
        for tab in draft.created {
            library.closeAfterApproval(tab, batchID: nil, sidebarSplit: nil, archiveOnClose: false, remember: false)
        }
    }

    /// Adds an empty Today tab beside the current page and starts editing its address.
    func addBlankSplitPane(on axis: TabSplit.Axis? = nil, beside target: BrowserTab? = nil) {
        if pendingSplit != nil { dismissCommandBar() }
        guard let target = target ?? currentTab, let axis = axis ?? availableAxis(for: target),
              canSplitPane(target, on: axis), let previous = currentTab else { return }
        let prior = activeSplit
        let existing = Set(prior?.tabs ?? [previous.id])
        focusSplitPane(target)
        let tab = newTab(url: nil, in: currentSpace, source: .link, select: false)
        if activeSplit != nil { addToSplit(tab, on: axis, beside: target) }
        else { splitWith(tab, on: axis) }
        guard let group = activeSplit, group.contains(tab.id),
              let members = splitMembers(of: group, in: currentSpace) else {
            library.closeAfterApproval(tab, batchID: nil, sidebarSplit: nil, archiveOnClose: false, remember: false)
            return
        }
        focusSplitPane(tab)
        pendingSplit = PendingSplit(blank: tab, previous: previous, layout: prior,
                                    created: members.filter { !existing.contains($0.id) })
        showCommandBar(.editCurrent)
    }

    func newDocument(inSplit: Bool) {
        guard let provider = library.settings.newDocumentProvider(for: currentSpace.websiteProfileID) else {
            showToast("Choose a New Documents service in Space settings")
            return
        }
        guard inSplit, let target = currentTab else {
            _ = newTab(url: provider.creationURL, in: currentSpace)
            return
        }
        guard let axis = availableAxis(for: target), canSplitPane(target, on: axis) else {
            showToast("No room for another split pane")
            return
        }
        focusSplitPane(target)
        let tab = newTab(url: provider.creationURL, in: currentSpace, source: .link, select: false)
        if activeSplit != nil { addToSplit(tab, on: axis, beside: target) }
        else { splitWith(tab, on: axis) }
        guard activeSplit?.contains(tab.id) == true else {
            select(tab)
            showToast("Opened the document in a new tab")
            return
        }
        focusSplitPane(tab)
    }

    func savedFavoriteSplit(_ split: TabSplit) -> FavoriteSplit? {
        guard !currentSpace.isPrivate, currentSpace.id != Preferences.agentSpaceID,
              let members = splitMembers(of: split, in: currentSpace),
              let focus = split.tabs.firstIndex(of: split.focused) else { return nil }
        func capture(_ node: SiteSplitLayout) -> FavoriteSplit.Layout? {
            switch node {
            case .pane(let id):
                guard let url = members.first(where: { $0.id == id })?.url, url.host != nil,
                      url.user == nil, url.password == nil else { return nil }
                return .page(url)
            case let .divided(axis, ratio, a, b):
                guard let first = capture(a), let second = capture(b) else { return nil }
                return .divided(stacked: axis == .stacked, fraction: ratio, first: first, second: second)
            }
        }
        guard let layout = capture(split.layout) else { return nil }
        return FavoriteSplit(layout: layout, focusedIndex: focus)
    }

    @discardableResult
    func favoriteSplit(_ requested: TabSplit) -> Favorite? {
        guard !isStandaloneWindow, let split = split(containing: requested.first, in: currentSpace),
              Set(split.tabs) == Set(requested.tabs) else { return nil }
        if let existing = favorites.first(where: { $0.id == split.favoriteID }) { return existing }
        guard let saved = savedFavoriteSplit(split), let first = saved.layout.urls.first,
              let members = splitMembers(of: split, in: currentSpace) else { return nil }
        var favorite = Favorite(url: first, title: members.map(\.displayTitle).joined(separator: " + "),
                                order: (favorites.map(\.order).max() ?? -1) + 1)
        favorite.split = saved
        let key = FavoriteProfileKey.key(for: currentSpace.websiteProfileID)
        library.favoritesByProfile[key, default: []].append(favorite)
        var group = split
        group.favoriteID = favorite.id
        storeSplit(group, in: currentSpace)
        scheduleSave()
        return favorite
    }

    func openFavoriteSplit(_ favorite: Favorite, saved: FavoriteSplit, asCopy: Bool = false) {
        guard !currentSpace.isPrivate, currentSpace.id != Preferences.agentSpaceID,
              favorites.contains(where: { $0.id == favorite.id && $0.split == saved }) else { return }
        if !asCopy, let live = splits(in: currentSpace).first(where: { $0.favoriteID == favorite.id && canShowSplit($0, in: currentSpace) }),
           let member = currentSpace.allTabs.first(where: { $0.id == live.focused }) {
            select(member)
            return
        }
        // Validate the whole tree before creating tabs; a malformed layout must leave the Space intact.
        var urls = [URL]()
        func restore(_ node: FavoriteSplit.Layout, depth: Int) -> SiteSplitLayout? {
            guard depth < TabSplit.maxPanes else { return nil }
            switch node {
            case .page(let url):
                guard urls.count < TabSplit.maxPanes, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                      url.host != nil, url.user == nil, url.password == nil else { return nil }
                urls.append(url)
                return .pane(UUID())
            case let .divided(stacked, ratio, first, second):
                guard ratio.isFinite, ratio > 0, ratio < 1,
                      let a = restore(first, depth: depth + 1), let b = restore(second, depth: depth + 1) else { return nil }
                return .divided(stacked ? .stacked : .sideBySide, ratio, a, b)
            }
        }
        guard var layout = restore(saved.layout, depth: 0), urls.count >= 2,
              urls.indices.contains(saved.focusedIndex), layout.dimensions.columns <= TabSplit.maxColumns,
              layout.dimensions.rows <= TabSplit.maxRows else { return }
        let tabs = urls.map { newTab(url: $0, in: currentSpace, source: .bookmark, select: false) }
        for (placeholder, tab) in zip(layout.tabs, tabs) {
            if let mapped = layout.replacing(placeholder, with: .pane(tab.id)) { layout = mapped }
        }
        let focused = tabs[saved.focusedIndex]
        var split = TabSplit(first: tabs[0].id, second: tabs[1].id, focused: focused.id)
        split.layout = layout
        split.favoriteID = asCopy ? nil : favorite.id
        storeSplit(split, in: currentSpace)
        select(focused)
    }

    private func visiblePane(for favorite: Favorite) -> BrowserTab? {
        guard let split = activeSplit, let panes = splitMembers(of: split, in: currentSpace) else { return nil }
        return matchingTab(for: favorite, in: panes)
    }

    func clickSidebarFavorite(_ favorite: Favorite, modifiers: NSEvent.ModifierFlags) {
        if let saved = favorite.split { openFavoriteSplit(favorite, saved: saved); return }
        guard modifiers.intersection([.command, .shift, .control, .option]) == .option else {
            open(favorite)
            return
        }
        if let pane = visiblePane(for: favorite) {
            removeSplitPane(pane)
        } else if activeSplit == nil, let active = currentTab, matchingTab(for: favorite, in: [active]) != nil {
            duplicateCurrentTabInSplit()
        } else {
            split(favorite: favorite)
        }
    }

    func split(favorite: Favorite) {
        if let saved = favorite.split { openFavoriteSplit(favorite, saved: saved); return }
        guard canSplit(favorite: favorite) else { return }
        if let visible = visiblePane(for: favorite), visible !== currentTab {
            focusSplitPane(visible)
            return
        }
        if let active = currentTab, matchingTab(for: favorite, in: [active]) != nil {
            addBlankSplitPane()
            return
        }
        // A shared tile can already be live in another window or saved split.
        // Only reuse tabs available to this split. A second copy stays a Today tab.
        let eligible: [BrowserTab]
        if currentTab == nil {
            eligible = currentSpace.allTabs.filter { tab in
                canSplit(tab) && split(containing: tab.id, in: currentSpace) == nil && library.window(showing: tab) == nil
            }
        } else {
            eligible = splitCandidates
        }
        let tab = matchingTab(for: favorite, in: eligible)
            ?? newTab(url: favorite.url, in: currentSpace, source: .bookmark, select: false)
        if !tab.isPinned, tab.favoriteID == nil, !currentSpace.today.contains(where: { $0.favoriteID == favorite.id }) {
            tab.favoriteID = favorite.id
            scheduleSave()
        }
        if currentTab == nil {
            select(tab)
            addBlankSplitPane()
        } else {
            openInSplit(tab)
        }
    }

    func canSplit(favorite: Favorite) -> Bool {
        guard !currentSpace.isPrivate, let scheme = favorite.url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return false }
        guard let active = currentTab else { return true }
        if let visible = visiblePane(for: favorite), visible !== active { return true }
        return availableAxis(for: active) != nil
    }

    /// Constructs the complete group before changing selection or any existing split.
    func splitForSidebarSelection(_ tabs: [BrowserTab]) -> TabSplit? {
        guard (2...TabSplit.maxPanes).contains(tabs.count),
              tabs.allSatisfy({ tab in canSplit(tab) && space(containing: tab)?.id == currentSpace.id
                  && split(containing: tab.id, in: currentSpace) == nil
                  && !library.windows.contains(where: { window in window !== self && window.isShowing(tab.id) }) }) else { return nil }
        let ids = tabs.map(\.id)
        func row(_ ids: ArraySlice<UUID>) -> SiteSplitLayout {
            guard let first = ids.first else { preconditionFailure("A split row must contain a pane") }
            return ids.count == 1 ? .pane(first) : .divided(.sideBySide, 1 / Double(ids.count), .pane(first), row(ids.dropFirst()))
        }
        let firstRow = row(ids.prefix(TabSplit.maxColumns))
        let secondRow = ids.dropFirst(TabSplit.maxColumns)
        let focused = currentTab.flatMap { ids.contains($0.id) ? $0.id : nil } ?? ids[0]
        var group = TabSplit(first: ids[0], second: ids[1], focused: focused)
        group.layout = secondRow.isEmpty ? firstRow : .divided(.stacked, 0.5, firstRow, row(secondRow))
        return group
    }

    /// Build the proposed group without activating a background split during hover.
    func extendingSidebarSplit(with tab: BrowserTab, beside pane: BrowserTab, before: Bool) -> TabSplit? {
        let space = currentSpace
        guard var group = split(containing: pane.id, in: space), canSplit(tab),
              self.space(containing: tab) === space, split(containing: tab.id, in: space) == nil,
              !library.windows.contains(where: { $0 !== self && $0.isShowing(tab.id) }),
              let layout = group.layout.splitting(pane.id, with: tab.id, on: .sideBySide, before: before)
                ?? group.layout.splitting(pane.id, with: tab.id, on: .stacked, before: before) else { return nil }
        group.layout = layout
        group.favoriteID = nil
        group.focused = tab.id
        group.isOpen = true
        return canShowSplit(group, in: space) ? group : nil
    }

    /// A mixed split belongs in Today. Only copy pins after the proposed layout passes
    /// validation, so hover, cancellation and failed drops never create tabs.
    func commitSplit(_ proposed: TabSplit, selecting selection: UUID? = nil) {
        let space = currentSpace
        guard let members = splitMembers(of: proposed, in: space), canShowSplit(proposed, in: space) else { return }
        var group = proposed
        group.focused = selection ?? proposed.focused
        let pins = members.filter(\.isPinned)
        let mixed = !pins.isEmpty && pins.count < members.count
        if mixed {
            let index = space.today.firstIndex { proposed.contains($0.id) } ?? 0
            var copies: [BrowserTab] = []
            for pin in pins {
                let copy = makeSidebarCopy(of: pin, in: space)
                copy.isPinned = false
                copy.pinnedHomeURL = nil
                copy.pinAsRow = nil
                guard let layout = group.layout.replacing(pin.id, with: .pane(copy.id)) else { return }
                group.layout = layout
                if group.focused == pin.id { group.focused = copy.id }
                copies.append(copy)
            }
            space.today.insert(contentsOf: copies, at: index)
            group.favoriteID = nil
        }
        storeSplit(group, in: space)
        if selection != nil || group.focused != proposed.focused, let focused = splitMember(group.focused, in: space) {
            select(focused)
        }
        if mixed {
            library.tabMirroringDidChange(in: space, from: self)
            scheduleSave()
        }
        followGlance()
    }

    func openSidebarSelectionInSplit(_ tabs: [BrowserTab]) {
        guard let group = splitForSidebarSelection(tabs) else { return }
        commitSplit(group, selecting: group.focused)
        reader = nil
    }

    /// Opens a sidebar tab beside the active page, keeping an existing split intact.
    func openInSplit(_ tab: BrowserTab) {
        guard let active = currentTab else { return }
        if activeSplit?.contains(tab.id) == true, tab.id != active.id {
            focusSplitPane(tab)
            return
        }
        guard let axis = availableAxis(for: active) else { return }
        if tab.id == active.id {
            addBlankSplitPane(on: axis)
        } else if splitCandidates.contains(where: { $0 === tab }) {
            if activeSplit == nil { splitWith(tab, on: axis, focusNewPane: true) }
            else { addToSplit(tab, on: axis, beside: active, focusNewPane: true) }
        }
    }

    func canOpenInSplit(_ tab: BrowserTab) -> Bool {
        guard let active = currentTab else { return false }
        if activeSplit?.contains(tab.id) == true, tab.id != active.id { return true }
        return availableAxis(for: active) != nil &&
            (tab.id == active.id || splitCandidates.contains(where: { $0 === tab }))
    }

    func canSplitPane(_ tab: BrowserTab, on axis: TabSplit.Axis) -> Bool {
        guard canSplit(tab) else { return false }
        guard let split = activeSplit else {
            return currentTab?.id == tab.id && self.split(containing: tab.id, in: currentSpace) == nil
        }
        return split.layout.splitting(tab.id, with: tab.id, on: axis) != nil
    }

    private func availableAxis(for tab: BrowserTab) -> TabSplit.Axis? {
        let preferred = activeSplit?.axis ?? .sideBySide
        return [preferred, preferred == .sideBySide ? .stacked : .sideBySide]
            .first { canSplitPane(tab, on: $0) }
    }

    var canAddSplitPane: Bool { currentTab.flatMap { availableAxis(for: $0) } != nil }

    var canChooseSplitPartner: Bool {
        guard canAddSplitPane, let active = currentTab else { return false }
        // Command validation only needs one candidate. Don't materialize the
        // full picker or scan every pinned tab each time the menu bar updates.
        if sortedFavorites.contains(where: { $0.split == nil }) { return true }
        let space = currentSpace
        let elsewhere = Set(library.windows.filter { $0 !== self }.flatMap(\.visibleTabIDs))
        func eligible(_ tab: BrowserTab) -> Bool {
            tab.id != active.id && !elsewhere.contains(tab.id) &&
                split(containing: tab.id, in: space) == nil && canSplit(tab)
        }
        return space.today.contains(where: eligible) || space.pinned.contains(where: eligible)
    }

    var splitCandidates: [BrowserTab] {
        guard let active = currentTab, canSplit(active) else { return [] }
        let elsewhere = Set(library.windows.filter { $0 !== self }.flatMap(\.visibleTabIDs))
        let grouped = Set(splits(in: currentSpace).flatMap(\.tabs))
        return currentSpace.allTabs.filter { $0.id != active.id && canSplit($0) && !elsewhere.contains($0.id) && !grouped.contains($0.id) }
    }

    var additionalSplitCandidates: [BrowserTab] {
        guard let tab = currentTab else { return [] }
        return splitCandidatesForPane(tab)
    }

    func splitCandidatesForPane(_ tab: BrowserTab) -> [BrowserTab] {
        guard let split = activeSplit, availableAxis(for: tab) != nil else { return [] }
        return splitCandidates.filter { !split.contains($0.id) }
    }

    var activeSplit: TabSplit? {
        let space = currentSpace
        guard let focused = selectedTabID(in: space), let pair = split(containing: focused, in: space), pair.isOpen,
              splitMembers(of: pair, in: space) != nil else { return nil }
        return pair
    }

    var visibleTabIDs: [UUID] {
        if let pair = activeSplit { return pair.tabs }
        if let tab = currentTab { return [tab.id] }
        return []
    }

    func isShowing(_ tabID: UUID) -> Bool {
        if let pair = activeSplit { return pair.contains(tabID) }
        return currentTab?.id == tabID
    }

    func splitMembers(of pair: TabSplit, in space: Space) -> [BrowserTab]? {
        let ids = pair.tabs
        guard space.isPrivate == isPrivateWindow, ids.count <= TabSplit.maxPanes, Set(ids).count == ids.count else { return nil }
        let members = ids.compactMap { splitMember($0, in: space) }
        return members.count == ids.count ? members : nil
    }

    func canShowSplit(_ pair: TabSplit, in space: Space) -> Bool {
        guard let members = splitMembers(of: pair, in: space) else { return false }
        let shared = members.filter { $0.isPinned || $0.favoriteID != nil }
        return !library.windows.contains { window in window !== self && shared.contains { window.isShowing($0.id) } }
    }

    func splitWith(_ tab: BrowserTab, on axis: TabSplit.Axis = .sideBySide, before: Bool = false, focusNewPane: Bool = false) {
        guard let active = currentTab, active.id != tab.id,
              let space = space(containing: tab), space.id == currentSpace.id,
              canSplit(active), canSplit(tab), split(containing: active.id, in: space) == nil,
              split(containing: tab.id, in: space) == nil else { return }
        let pair = TabSplit(first: before ? tab.id : active.id, second: before ? active.id : tab.id, axis: axis, focused: active.id)
        commitSplit(pair, selecting: focusNewPane ? tab.id : nil)
        reader = nil
        isSplitPickerPresented = false
    }

    func addToSplit(_ tab: BrowserTab, on axis: TabSplit.Axis? = nil, beside target: BrowserTab? = nil,
                    before: Bool = false, focusNewPane: Bool = false) {
        guard var split = activeSplit, let target = target ?? currentTab,
              !split.contains(tab.id), splitCandidates.contains(where: { $0 === tab }),
              let axis = axis ?? availableAxis(for: target),
              let layout = split.layout.splitting(target.id, with: tab.id, on: axis, before: before) else { return }
        split.favoriteID = nil
        split.layout = layout
        commitSplit(split, selecting: focusNewPane ? tab.id : nil)
    }

    func focusSplitPane(_ tab: BrowserTab) {
        guard let split = activeSplit, split.contains(tab.id), tab.id != currentTab?.id else { return }
        select(tab)
        if commandBar == nil, let page = currentController?.page.view, page.window === nsWindow {
            nsWindow?.makeFirstResponder(page)
        }
    }

    func focusAdjacentSplitPane(_ direction: Int) {
        guard direction != 0, let split = activeSplit, let current = currentTab,
              let index = split.tabs.firstIndex(of: current.id) else { return }
        let next = index + (direction < 0 ? -1 : 1)
        guard split.tabs.indices.contains(next), let tab = splitMember(split.tabs[next], in: currentSpace) else { return }
        focusSplitPane(tab)
    }

    func focusSplitPane(number: Int) {
        guard let split = activeSplit, split.tabs.indices.contains(number - 1),
              let tab = splitMember(split.tabs[number - 1], in: currentSpace) else { return }
        focusSplitPane(tab)
    }

    func focusOtherSplitPane() {
        guard let split = activeSplit, let current = currentTab,
              let index = split.tabs.firstIndex(of: current.id),
              let next = splitMember(split.tabs[(index + 1) % split.tabs.count], in: currentSpace) else { return }
        focusSplitPane(next)
    }

    func reverseSplitPanes() {
        guard var split = activeSplit else { return }
        let ids = Set(split.tabs)
        let reversed = Array(split.tabs.reversed())
        func reordered(_ tabs: [BrowserTab]) -> [BrowserTab] {
            let byID = Dictionary(uniqueKeysWithValues: tabs.filter { ids.contains($0.id) }.map { ($0.id, $0) })
            var replacements = reversed.compactMap { byID[$0] }.makeIterator()
            return tabs.map { ids.contains($0.id) ? (replacements.next() ?? $0) : $0 }
        }
        currentSpace.pinned = reordered(currentSpace.pinned)
        currentSpace.today = reordered(currentSpace.today)
        split.layout = split.layout.reversed()
        storeSplit(split, in: currentSpace)
        library.scheduleSave()
    }

    func setSplitAxis(_ axis: TabSplit.Axis) {
        guard var split = activeSplit else { return }
        guard case let .divided(_, ratio, a, b) = split.layout else { return }
        let next = SiteSplitLayout.divided(axis, ratio, a, b)
        guard next.dimensions.columns <= TabSplit.maxColumns, next.dimensions.rows <= TabSplit.maxRows else { return }
        split.layout = next
        storeSplit(split, in: currentSpace)
    }

    func resizeSplit(to fraction: Double) {
        guard var split = activeSplit, split.tabs.count == 2, fraction.isFinite else { return }
        guard case let .divided(axis, _, a, b) = split.layout else { return }
        split.layout = .divided(axis, min(0.8, max(0.2, fraction)), a, b)
        storeSplit(split, in: currentSpace)
    }

    func resizeSplit(after index: Int, by delta: Double) {
        guard var split = activeSplit else { return }
        split.layout = split.layout.resized(at: index, by: delta)
        storeSplit(split, in: currentSpace)
    }

    func equaliseSplit() {
        guard var split = activeSplit else { return }
        split.layout = split.layout.equalised()
        storeSplit(split, in: currentSpace)
    }

    func moveSplitPane(_ tab: BrowserTab, by step: Int) {
        guard var split = activeSplit, let index = split.tabs.firstIndex(of: tab.id),
              abs(step) == 1, split.tabs.indices.contains(index + step) else { return }
        split.layout = split.layout.swapping(tab.id, split.tabs[index + step])
        storeSplit(split, in: currentSpace)
        library.scheduleSave()
    }

    func removeSplitPane(_ tab: BrowserTab) {
        guard activeSplit?.contains(tab.id) == true else { return }
        let partner = detachSplit(containing: tab, in: currentSpace)
        if currentTab?.id == tab.id, let partner { select(partner) }
        followGlance()
        library.scheduleSave()
    }

    /// Keep the chosen pane in view and return its siblings to ordinary sidebar tabs.
    func expandCurrentSplit(_ pane: BrowserTab? = nil) {
        guard let target = pane ?? currentTab, activeSplit?.contains(target.id) == true else { return }
        separateSplit(containing: target)
        select(target)
    }

    func separateSplit(containing tab: BrowserTab? = nil) {
        guard let target = tab ?? currentTab, let space = space(containing: target) else { return }
        setSplits(splits(in: space).filter { !$0.contains(target.id) }, in: space)
        followGlance()
    }

    func detachSplit(containing tab: BrowserTab, in space: Space) -> BrowserTab? {
        guard var split = split(containing: tab.id, in: space), let index = split.tabs.firstIndex(of: tab.id) else { return nil }
        var remaining = split.tabs
        remaining.remove(at: index)
        let other = remaining[min(index, remaining.count - 1)]
        let partner = splitMember(other, in: space).flatMap { candidate in
            library.windows.contains { $0 !== self && candidate.isPinned && $0.isShowing(other) } ? nil : candidate
        }
        setSplits(splits(in: space).filter { !$0.contains(tab.id) }, in: space)
        if remaining.count >= 2, let layout = split.layout.replacing(tab.id, with: nil) {
            split.favoriteID = nil
            split.layout = layout
            if split.focused == tab.id { split.focused = partner?.id ?? remaining[0] }
            if canShowSplit(split, in: space) { storeSplit(split, in: space) }
        }
        return partner
    }

    private func splitMember(_ id: UUID, in space: Space) -> BrowserTab? {
        guard let tab = space.tab(id: id), canSplit(tab) else { return nil }
        return tab
    }

    private func canSplit(_ tab: BrowserTab) -> Bool {
        guard tab.isPrivate == isPrivateWindow, lists(tab) else { return false }
        guard let url = tab.url else { return !tab.isPinned }
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}

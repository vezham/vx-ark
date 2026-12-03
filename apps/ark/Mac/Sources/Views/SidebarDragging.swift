import SwiftUI
import BrowserCore
import BrowserEngine
import Suggest

/// A tab being dragged around the sidebar. The sidebar owns the whole drag rather than handing it
/// to the system: the row lifts and follows the pointer, the rows around it slide apart to show
/// where it will land, and on release it settles into that gap. Everything stays inside the sidebar.
@Observable @MainActor
final class SidebarDragging {
    /// The window whose sidebar this is, for its own Today tabs. Set as a drag starts.
    @ObservationIgnored private weak var browser: Browser?
    private var showPinnedRows: Bool {
        UserDefaults.standard.object(forKey: Preferences.showPinnedRowsKey) == nil || UserDefaults.standard.bool(forKey: Preferences.showPinnedRowsKey)
    }

    /// The Today rows this window's sidebar shows.
    private func listedToday(in space: Space) -> [BrowserTab] {
        browser?.visibleSidebarTodayTabs(in: space) ?? space.sidebarRowsCollapsingSplit(space.listedToday)
    }

    /// A folded group's visible row stands for this window's members when it is reordered.
    private func foldedGroupMembers(of tab: BrowserTab, in space: Space) -> [BrowserTab] {
        guard let browser, !tab.isPinned, let id = tab.todayGroup?.id,
              browser.foldedTodayGroupIDs.contains(id) else { return [] }
        return browser.listedToday(in: space).filter { $0.todayGroup?.id == id }
    }

    private func rootPins(in space: Space) -> [BrowserTab] {
        let pins = showPinnedRows ? space.rootPins : space.pinned
        if !showPinnedRows { return pins }
        guard let browser else { return pins }
        return browser.sidebarRows(pins, groups: browser.sidebarSplitGroups(in: pins, space: space))
    }

    private func folderSiblings(_ folderID: UUID, excluding tab: BrowserTab, in space: Space, browser: Browser) -> [BrowserTab] {
        let pins = space.pinned.filter { $0.pinFolderID == folderID }
        let groups = browser.sidebarSplitGroups(in: pins, space: space)
        let members = groups.first { $0.contains { $0.id == tab.id } } ?? [tab]
        let movingIDs = Set(members.map(\.id))
        return browser.sidebarRows(pins, groups: groups).filter { !movingIDs.contains($0.id) }
    }

    /// Where a dragged tab would land: a slot among the other tabs of a section, or among the
    /// favourites, where it becomes the favourite's own tab.
    enum Target: Equatable {
        case pinned(Int)
        case today(Int)
        case favourite(Int)
        case split(UUID, before: Bool)
        case folder(UUID)
        case folderSlot(UUID, Int)
        /// Another space, by dropping on its dot in the switcher.
        case space(UUID)

        var isPinned: Bool { if case .pinned = self { true } else { false } }
        var isToday: Bool { if case .today = self { true } else { false } }
        var isFavourite: Bool { if case .favourite = self { true } else { false } }
        var index: Int { switch self { case .pinned(let i), .today(let i), .favourite(let i), .folderSlot(_, let i): i; case .space, .folder, .split: 0 } }
        var folderID: UUID? {
            switch self { case .folder(let id), .folderSlot(let id, _): id; default: nil }
        }
    }

    struct Lift {
        /// A tab's id, or a favourite's when `isFavourite`.
        let tabID: UUID
        let spaceID: UUID
        let profileRevision: UInt64
        var isFavourite = false
        /// Where it came from, for a drag that ends nowhere useful.
        let origin: Target
        /// From the row's top-left corner to the pointer, so the row doesn't jump to the pointer.
        let grab: CGSize
        let size: CGSize

        @MainActor func belongs(to space: Space) -> Bool {
            space.id == spaceID && space.websiteProfileRevision == profileRevision
        }
    }

    nonisolated static let coordinateSpace = "sidebar"

    private(set) var lift: Lift?
    /// The pointer, in the sidebar's coordinate space.
    private(set) var location: CGPoint = .zero
    private(set) var target: Target?
    /// Released and gliding into its gap; the list is about to commit the move.
    private(set) var settling = false
    private var gapBeforeSplit: Target?
    var rowGapTarget: Target? {
        if case .split = target { return gapBeforeSplit }
        return target
    }
    /// Dropped on another space: shrinking into its dot.
    private(set) var leaving = false
    /// The size of a favourite tile, which the lifted tab shrinks to over the favourites.
    var tileSize = CGSize(width: 56, height: FavoritesGrid.tileHeight)
    /// The favourites in order, and whether the dragged tab may join them; set as the drag starts.
    private var favouriteOrder: [UUID] = []
    private var favouritesAllowed = false

    // Layout, reported by the views in the sidebar's coordinate space.
    // Geometry is input to the drag callbacks, not view state. Keeping these
    // caches unobserved avoids invalidating the sidebar as every row reports
    // its frame during layout and autoscroll.
    @ObservationIgnored var rowFrames: [UUID: CGRect] = [:]
    @ObservationIgnored var folderFrames: [UUID: CGRect] = [:]
    @ObservationIgnored var listFrame: CGRect = .zero
    @ObservationIgnored var newTabFrame: CGRect = .zero
    @ObservationIgnored var gapFrame: CGRect = .zero
    /// The favourites grid, or the zone standing in for an empty one. Zero while neither shows.
    @ObservationIgnored var favouritesFrame: CGRect = .zero
    /// Position reserved for the first favourite, measured before a drag begins.
    @ObservationIgnored var emptyFavouriteFrame: CGRect = .zero
    @ObservationIgnored var tileFrames: [UUID: CGRect] = [:]
    /// The switcher's dots, by space.
    @ObservationIgnored var spaceFrames: [UUID: CGRect] = [:]
    @ObservationIgnored var spaceSwitcherFrame: CGRect = .zero
    /// The "Drop here to pin" zone, while it shows.
    @ObservationIgnored var pinZoneFrame: CGRect = .zero
    /// The sidebar's top-left corner in the window, for tools that think in window points.
    @ObservationIgnored var originInWindow: CGPoint = .zero

    #if SPIKE
    /// The most recently shown sidebar, for SpikeArk's drag hook.
    static weak var latest: SidebarDragging?

    /// Drags the tab under `from` to `to` (window points) as a person would, over `duration`.
    func spikeDrag(from: CGPoint, to: CGPoint, duration: Double, hold: Double = 0, browser: Browser) async -> Bool {
        let a = CGPoint(x: from.x - originInWindow.x, y: from.y - originInWindow.y)
        let b = CGPoint(x: to.x - originInWindow.x, y: to.y - originInWindow.y)
        let space = browser.currentSpace
        let steps = max(2, Int(duration * 60))
        if let fav = browser.favorites.first(where: { tileFrames[$0.id]?.contains(a) == true }) {
            for i in 0...steps {
                let t = Double(i) / Double(steps)
                let e = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
                changed(fav, from: a, to: CGPoint(x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e), in: space, browser: browser)
                try? await Task.sleep(for: .milliseconds(16))
            }
            try? await Task.sleep(for: .milliseconds(150))
            ended(fav, in: space, browser: browser)
            return true
        }
        guard let tab = space.allTabs.first(where: { rowFrames[$0.id]?.contains(a) == true }) else { return false }
        for i in 0...steps {
            // Ease in and out, like a hand.
            let t = Double(i) / Double(steps)
            let e = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
            changed(tab, from: a, to: CGPoint(x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e), in: space, browser: browser)
            try? await Task.sleep(for: .milliseconds(16))
        }
        try? await Task.sleep(for: .seconds(hold))
        try? await Task.sleep(for: .milliseconds(150))
        ended(tab, in: space, browser: browser)
        return true
    }
    #endif

    func isLifted(_ id: UUID) -> Bool { lift.map { !$0.isFavourite && $0.tabID == id } ?? false }
    func isLiftedFavourite(_ id: UUID) -> Bool { lift.map { $0.isFavourite && $0.tabID == id } ?? false }

    /// The top-left corner the lifted row is drawn at.
    var liftedOrigin: CGPoint {
        guard let lift else { return .zero }
        return CGPoint(x: location.x - lift.grab.width, y: location.y - lift.grab.height)
    }

    // MARK: Gesture

    func changed(_ tab: BrowserTab, _ value: DragGesture.Value, in space: Space, browser: Browser) {
        changed(tab, from: value.startLocation, to: value.location, in: space, browser: browser)
    }

    func changed(_ tab: BrowserTab, from start: CGPoint, to point: CGPoint, in space: Space, browser: Browser) {
        guard !settling else { return }
        self.browser = browser
        if lift == nil {
            guard let frame = rowFrames[tab.id] else { return }
            favouriteOrder = browser.sortedFavorites.map(\.id)
            favouritesAllowed = canFavourite(tab, browser: browser)
            if favouriteOrder.isEmpty { favouritesFrame = emptyFavouriteFrame }
            let origin = slot(of: tab, in: space)
            location = point
            withAnimation(Motion.snappy) {
                lift = Lift(tabID: tab.id, spaceID: space.id, profileRevision: space.websiteProfileRevision, origin: origin,
                            grab: CGSize(width: start.x - frame.minX, height: start.y - frame.minY),
                            size: frame.size)
                target = origin
            }
            return
        }
        location = point
        retarget = { [weak self] in self?.update(tab, in: space) }
        update(tab, in: space)
    }

    private func update(_ tab: BrowserTab, in space: Space) {
        guard lift != nil, !settling else { return }
        let next = resolveTarget(for: tab, in: space)
        // Keep the current gap while highlighting a split so the target stays under the pointer.
        if case .split = next { gapBeforeSplit = rowGapTarget }
        if next != target { withAnimation(Motion.snappy) { target = next } }
    }

    /// Picks the slot again with the pointer where it is, after the list scrolled under it.
    private(set) var retarget: (() -> Void)?

    /// How fast the tab list should scroll, in points per frame, with the pointer near its top or
    /// bottom edge during a drag: faster the closer it gets. Zero elsewhere.
    func autoscrollSpeed(in list: CGRect) -> CGFloat {
        guard lift != nil, !settling, list.height > 0, list.minX - 20 ... list.maxX + 20 ~= location.x else { return 0 }
        let band: CGFloat = 36
        if location.y > list.minY, location.y < list.minY + band { return -8 * (1 - (location.y - list.minY) / band) - 1 }
        if location.y < list.maxY, location.y > list.maxY - band { return 8 * (1 - (list.maxY - location.y) / band) + 1 }
        return 0
    }

    // MARK: Favourites

    /// A favourite picked up: it can move among the favourites, or come down into the list as a
    /// tab, pinned or not, and stop being a favourite.
    func changed(_ fav: Favorite, from start: CGPoint, to point: CGPoint, in space: Space, browser: Browser) {
        guard !settling else { return }
        self.browser = browser
        if lift == nil {
            guard let frame = tileFrames[fav.id] else { return }
            let order = browser.sortedFavorites.map(\.id)
            favouriteOrder = order.filter { $0 != fav.id }
            favouritesAllowed = true
            tileSize = frame.size
            let origin = Target.favourite(order.firstIndex(of: fav.id) ?? 0)
            location = point
            // As a row it lines up with the list, held where the pointer is across it.
            let rowWidth = newTabFrame.width > 0 ? newTabFrame.width : 240
            withAnimation(Motion.snappy) {
                lift = Lift(tabID: fav.id, spaceID: space.id, profileRevision: space.websiteProfileRevision, isFavourite: true, origin: origin,
                            grab: CGSize(width: min(max(start.x - newTabFrame.minX, 20), rowWidth - 20), height: 17),
                            size: CGSize(width: rowWidth, height: 34))
                target = origin
            }
            return
        }
        location = point
        retarget = { [weak self] in
            guard let self, lift != nil, !settling else { return }
            let next = resolveFavouriteTarget(in: space)
            if next != target { withAnimation(Motion.snappy) { target = next } }
        }
        retarget?()
    }

    func ended(_ fav: Favorite, in space: Space, browser: Browser, droppedOnPage: Bool = false) {
        guard let lift, lift.isFavourite, lift.tabID == fav.id, !settling else { return }
        let point = CGPoint(x: location.x + originInWindow.x, y: location.y + originInWindow.y)
        if droppedOnPage, lift.belongs(to: browser.currentSpace), let current = browser.favorites.first(where: { $0.id == fav.id }),
           target == nil, !(0...max(0, browser.sidebarWidth)).contains(location.x),
           browser.pageCardFrame()?.contains(point) == true, browser.canSplit(favorite: current) {
            self.lift = nil
            target = nil
            retarget = nil
            browser.split(favorite: current)
            return
        }
        if target == nil { withAnimation(Motion.snappy) { target = lift.origin } }
        settling = true
        DispatchQueue.main.async { [self] in
            let firstPin = target?.isPinned == true && rootPins(in: space).isEmpty
            let landing = target?.folderID.flatMap { folderFrames[$0] } ?? (firstPin ? pinZoneFrame : gapFrame)
            withAnimation(Motion.snappy) {
                if target?.isFavourite == true {
                    location = CGPoint(x: landing.midX, y: landing.midY)
                } else {
                    location = CGPoint(x: landing.minX + lift.grab.width, y: landing.minY + lift.grab.height)
                }
            } completion: { [self] in
                commit(fav, in: space, browser: browser)
            }
        }
    }

    private func commit(_ dragged: Favorite, in space: Space, browser: Browser) {
        defer {
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { lift = nil; target = nil; retarget = nil; settling = false }
        }
        guard let lift, lift.belongs(to: space), browser.currentSpace === space,
              let fav = browser.favorites.first(where: { $0.id == dragged.id }),
              let target, target != lift.origin else { return }
        if let folderID = target.folderID,
           !space.pinFolders.contains(where: { $0.id == folderID && $0.feed == nil }) { return }
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) {
            if case .favourite(let i) = target {
                if favouriteOrder.indices.contains(i) {
                    guard let next = browser.favorites.first(where: { $0.id == favouriteOrder[i] }) else { return }
                    browser.moveFavorite(fav, before: next)
                } else { browser.moveFavorite(fav, before: nil) }
                return
            }
            if let saved = fav.split {
                browser.openFavoriteSplit(fav, saved: saved)
                guard let split = browser.activeSplit, split.favoriteID == fav.id,
                      let members = browser.splitMembers(of: split, in: space) else { return }
                let folderID = target.folderID
                let pinned = target.isPinned || folderID != nil
                let rows = pinned ? space.pinned.filter { $0.pinFolderID == folderID } : listedToday(in: space)
                let others = rows.filter { !split.contains($0.id) }
                let before = others.indices.contains(target.index) ? others[target.index] : nil
                // Existing single-page Favorites keep their tiles when a saved split becomes a row.
                for member in members {
                    if member.favoriteID != nil { member.favoriteID = nil }
                    browser.library.move(member, before: before, pinned: pinned, fallback: space, folderID: folderID)
                    if pinned { member.pinAsRow = true }
                }
                browser.removeFavorite(fav)
                browser.scheduleSave()
                return
            }
            if let folderID = target.folderID {
                let pins = space.pinned.filter { $0.pinFolderID == folderID }
                let siblings = browser.sidebarRows(pins, groups: browser.sidebarSplitGroups(in: pins, space: space))
                let before: BrowserTab?
                if case .folderSlot(_, let index) = target, siblings.indices.contains(index) {
                    before = siblings[index]
                } else {
                    before = nil
                }
                let tab = space.today.first { $0.favoriteID == fav.id && browser.lists($0) }
                    ?? browser.newTab(url: fav.url, in: space, source: .bookmark, select: false)
                applyFavoriteAppearance(fav, to: tab)
                browser.removeFavorite(fav)
                browser.move(tab, before: before, pinned: true, folderID: folderID)
                return
            }
            // Down into the list: its own tab if it has one here, otherwise a new one, and it's no
            // longer a favourite.
            let others = target.isPinned ? rootPins(in: space) : listedToday(in: space)
            let before = target.index < others.count ? others[target.index] : nil
            let tab = space.today.first { $0.favoriteID == fav.id && browser.lists($0) }
                ?? browser.newTab(url: fav.url, in: space, source: .bookmark, select: false)
            applyFavoriteAppearance(fav, to: tab)
            browser.removeFavorite(fav)
            browser.move(tab, before: before, pinned: target.isPinned)
        }
    }

    private func applyFavoriteAppearance(_ favorite: Favorite, to tab: BrowserTab) {
        if let name = favorite.customName { tab.customTitle = name }
        if let icon = favorite.customIcon { tab.customIcon = icon }
    }

    /// Like a tab's, but every tab in the list is another tab, and there's no moving to a space.
    private func resolveFavouriteTarget(in space: Space) -> Target? {
        if favouritesFrame != .zero, location.y < favouritesFrame.maxY + 6 {
            guard favouritesFrame.insetBy(dx: -12, dy: -12).contains(location) else { return nil }
            let before = favouriteOrder.filter { id in
                guard let r = tileFrames[id] else { return false }
                return r.maxY < location.y || (r.minY <= location.y && r.midX < location.x)
            }
            return .favourite(before.count)
        }
        guard !space.isPrivate, listFrame.contains(location) || pinZoneFrame.contains(location)
                || newTabFrame.contains(location) else { return nil }
        let pinned = location.y < newTabFrame.midY
        if showPinnedRows, pinned, listFrame.contains(location),
           let folder = space.pinFolders.first(where: { folderFrames[$0.id]?.contains(location) == true }) {
            return folder.feed == nil ? .folder(folder.id) : nil
        }
        if showPinnedRows, pinned, listFrame.contains(location),
           let hovered = space.pinned.first(where: {
               $0.pinFolderID != nil && rowFrames[$0.id]?.contains(location) == true
           }), let folderID = hovered.pinFolderID, let frame = rowFrames[hovered.id] {
            let pins = space.pinned.filter { $0.pinFolderID == folderID }
            let siblings = browser.map { $0.sidebarRows(pins, groups: $0.sidebarSplitGroups(in: pins, space: space)) } ?? pins
            if let index = siblings.firstIndex(where: { $0.id == hovered.id }) {
                return .folderSlot(folderID, index + (location.y >= frame.midY ? 1 : 0))
            }
        }
        let others = pinned ? rootPins(in: space) : listedToday(in: space)
        let index = insertionIndex(in: others)
        return pinned ? .pinned(index) : .today(index)
    }

    private func insertionIndex(in tabs: [BrowserTab]) -> Int {
        tabs.filter { tab in
            guard let frame = rowFrames[tab.id] else { return false }
            if tab.isPinned && (!showPinnedRows || (tab.pinAsRow == false && tab.pinFolderID == nil)) {
                return frame.maxY <= location.y || (frame.minY <= location.y && frame.midX < location.x)
            }
            return frame.midY < location.y
        }.count
    }

    func cancelSplitOrEnd(_ tab: BrowserTab, in space: Space, browser: Browser) {
        if case .split = target { target = lift?.origin }
        ended(tab, in: space, browser: browser)
    }

    // MARK: Ending a tab's drag

    func ended(_ tab: BrowserTab, in space: Space, browser: Browser) {
        guard let lift, !lift.isFavourite, lift.tabID == tab.id, !settling else { return }
        if case .split(let id, let before) = target {
            self.lift = nil
            target = nil
            retarget = nil
            guard lift.belongs(to: browser.currentSpace), browser.currentSpace === space,
                  let other = space.allTabs.first(where: { $0.id == id }) else { return }
            browser.openSidebarSelectionInSplit(before ? [tab, other] : [other, tab])
            return
        }
        // Nowhere useful: it goes home.
        if target == nil { withAnimation(Motion.snappy) { target = lift.origin } }
        settling = true
        // Let the gap find its final place before gliding into it. Pinning the first tab lands at
        // the top of the pin zone, where its row will be.
        if case .space(let id)? = target, let dot = spaceFrames[id] {
            withAnimation(Motion.snappy) {
                location = CGPoint(x: dot.midX, y: dot.midY)
                leaving = true
            } completion: { [self] in
                commit(tab, in: space, browser: browser)
                leaving = false
            }
            return
        }
        DispatchQueue.main.async { [self] in
            let firstPin = target?.isPinned == true && !rootPins(in: space).contains { $0.id != lift.tabID }
            var landing = target?.folderID.flatMap { folderFrames[$0] } ?? (firstPin ? pinZoneFrame : gapFrame)
            if case .folderSlot(let id, let index) = target {
                let siblings = folderSiblings(id, excluding: tab, in: space, browser: browser)
                if siblings.indices.contains(index), let frame = rowFrames[siblings[index].id] {
                    landing = frame
                } else if let last = siblings.last, let frame = rowFrames[last.id] {
                    landing = frame.offsetBy(dx: 0, dy: frame.height)
                }
            }
            withAnimation(Motion.snappy) {
                if target?.isFavourite == true {
                    tileSize = landing.size
                    location = CGPoint(x: landing.midX, y: landing.midY)
                } else {
                    location = CGPoint(x: landing.minX + lift.grab.width, y: landing.minY + lift.grab.height)
                }
            } completion: { [self] in
                commit(tab, in: space, browser: browser)
            }
        }
    }

    private func commit(_ tab: BrowserTab, in space: Space, browser: Browser) {
        defer {
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { lift = nil; target = nil; retarget = nil; settling = false }
        }
        guard let lift, lift.belongs(to: space), browser.currentSpace === space,
              space.allTabs.contains(where: { $0 === tab }), browser.lists(tab),
              let target, target != lift.origin else { return }
        var quiet = Transaction()
        quiet.disablesAnimations = true
        if case .space(let id) = target {
            if let to = browser.spaces.first(where: { $0.id == id }) { withAnimation(Motion.spring) { browser.moveSidebarRow(tab, to: to) } }
            return
        }
        if case .favourite(let i) = target {
            guard canFavourite(tab, browser: browser) else { return }
            withTransaction(quiet) { makeFavourite(tab, at: i, browser: browser) }
            return
        }
        if case .folder(let id) = target {
            withTransaction(quiet) {
                browser.move(tab, before: nil, pinned: true, folderID: id)
            }
            return
        }
        if case .folderSlot(let id, let index) = target {
            let siblings = folderSiblings(id, excluding: tab, in: space, browser: browser)
            let before = siblings.indices.contains(index) ? siblings[index] : nil
            withTransaction(quiet) {
                browser.move(tab, before: before, pinned: true, folderID: id)
            }
            return
        }
        if !showPinnedRows, target.isPinned, tab.isPinned {
            // Tile mode flattens folders for display only. Reorder the saved array without
            // changing folder membership, row style, or any active split.
            let others = space.pinned.filter { $0.id != tab.id }
            let index = min(target.index, others.count)
            withTransaction(quiet) {
                space.pinned = others
                space.pinned.insert(tab, at: index)
                browser.library.scheduleSave()
            }
            return
        }
        let moving = target.isToday ? foldedGroupMembers(of: tab, in: space) : []
        let movingIDs = Set(moving.map(\.id)).union([tab.id])
        let others = (target.isPinned ? rootPins(in: space) : listedToday(in: space)).filter { !movingIDs.contains($0.id) }
        var before = target.index < others.count ? others[target.index] : nil
        if target.isToday, let targetTab = before, let first = foldedGroupMembers(of: targetTab, in: space).first {
            before = first
        }
        if target.isToday, moving.count > 1 {
            // Move only tabs owned by this window; keep hidden group members in their saved order.
            let remaining = space.today.filter { !movingIDs.contains($0.id) }
            let index = before.flatMap { target in remaining.firstIndex { $0.id == target.id } } ?? remaining.endIndex
            withTransaction(quiet) {
                space.today = remaining
                space.today.insert(contentsOf: moving, at: index)
                browser.library.scheduleSave()
                browser.library.tabMirroringDidChange(in: space, from: browser)
            }
            return
        }
        withTransaction(quiet) { browser.move(tab, before: before, pinned: target.isPinned) }
    }

    /// The tab becomes a favourite at `index`, and the favourite's own tab, so it leaves the list
    /// and lives in its tile, as in Arc.
    private func makeFavourite(_ tab: BrowserTab, at index: Int, browser: Browser) {
        guard let url = tab.url else { return }
        let others = browser.sortedFavorites
        if let split = browser.split(containing: tab.id, in: browser.currentSpace) {
            if let favorite = browser.favoriteSplit(split), index < others.count {
                browser.moveFavorite(favorite, before: others[index])
            }
            return
        }
        browser.addFavorite(from: tab)
        let key = URLNormalizer.key(for: url)
        guard let fav = browser.favorites.first(where: { $0.split == nil && URLNormalizer.key(for: $0.url) == key }) else { return }
        if index < others.count { browser.moveFavorite(fav, before: others[index]) }
        if tab.isPinned { browser.move(tab, before: nil, pinned: false) }
        tab.favoriteID = fav.id
        browser.scheduleSave()
        if let space = browser.space(containing: tab) {
            browser.library.tabMirroringDidChange(in: space, from: browser)
        }
    }

    // MARK: Targeting

    /// A tab can join the favourites if it has an address that isn't one already.
    func canFavourite(_ tab: BrowserTab, browser: Browser) -> Bool {
        guard !tab.isPrivate, let url = tab.url, !Welcome.isWelcome(url) else { return false }
        if let split = browser.split(containing: tab.id, in: browser.currentSpace) { return browser.savedFavoriteSplit(split) != nil }
        return !browser.isFavorite(url)
    }

    private func slot(of tab: BrowserTab, in space: Space) -> Target {
        if showPinnedRows, let folderID = tab.pinFolderID { return .folder(folderID) }
        if let i = rootPins(in: space).firstIndex(where: { $0.id == tab.id }) { return .pinned(i) }
        return .today(listedToday(in: space).firstIndex { $0.id == tab.id } ?? 0)
    }

    /// Above the middle of New Tab is Pinned, below it is Today. Within a section, the slot is the
    /// number of other rows whose middle is above the pointer. Measured on the rows as laid out,
    /// gap included, which keeps it steady: a row that moves out of the way stays on its new side.
    private func resolveTarget(for tab: BrowserTab, in space: Space) -> Target? {
        if !tab.isPrivate, spaceSwitcherFrame.insetBy(dx: 0, dy: -6).contains(location),
           let (id, _) = spaceFrames.first(where: { entry in
            guard entry.key != space.id, entry.value.insetBy(dx: -3, dy: -6).contains(location),
                  let destination = browser?.spaces.first(where: { $0.id == entry.key }) else { return false }
            return browser?.canMoveSidebarRow(tab, to: destination) == true
        }) {
            return .space(id)
        }
        // Up among the favourites: the slot is the number of tiles before the pointer, reading
        // left to right, top to bottom.
        if favouritesFrame != .zero, location.y < favouritesFrame.maxY + 6 {
            guard favouritesFrame.insetBy(dx: -12, dy: -12).contains(location), favouritesAllowed else { return nil }
            let before = favouriteOrder.filter { id in
                guard let r = tileFrames[id] else { return false }
                return r.maxY < location.y || (r.minY <= location.y && r.midX < location.x)
            }
            return .favourite(before.count)
        }
        guard listFrame.contains(location) || pinZoneFrame.contains(location)
                || newTabFrame.contains(location) else { return nil }
        let pinned = location.y < newTabFrame.midY && !space.isPrivate && !tab.isPrivate
        if let browser, listFrame.contains(location), foldedGroupMembers(of: tab, in: space).isEmpty {
            let rows = pinned ? browser.visibleSidebarPinnedTabs(in: space) : listedToday(in: space)
            for other in rows where other.id != tab.id {
                guard let frame = rowFrames[other.id], frame.height > 4,
                      frame.insetBy(dx: 0, dy: frame.height * 0.25).contains(location) else { continue }
                let fraction = (location.x - frame.minX) / frame.width
                guard fraction < 0.25 || fraction > 0.75,
                      foldedGroupMembers(of: other, in: space).isEmpty,
                      browser.splitForSidebarSelection([tab, other]) != nil else { continue }
                return .split(other.id, before: fraction < 0.5)
            }
        }
        if showPinnedRows, pinned, listFrame.contains(location),
           let folder = space.pinFolders.first(where: { folderFrames[$0.id]?.contains(location) == true }) {
            return folder.feed == nil ? .folder(folder.id) : nil
        }
        if showPinnedRows, pinned, listFrame.contains(location),
           let hovered = space.pinned.first(where: {
               $0.id != tab.id && $0.pinFolderID != nil && rowFrames[$0.id]?.contains(location) == true
           }), let folderID = hovered.pinFolderID, let frame = rowFrames[hovered.id] {
            let siblings = browser.map { folderSiblings(folderID, excluding: tab, in: space, browser: $0) } ?? []
            if let index = siblings.firstIndex(where: { $0.id == hovered.id }) {
                return .folderSlot(folderID, index + (location.y >= frame.midY ? 1 : 0))
            }
        }
        let movingIDs = Set((pinned ? [] : foldedGroupMembers(of: tab, in: space)).map(\.id)).union([tab.id])
        let others = (pinned ? rootPins(in: space) : listedToday(in: space)).filter { !movingIDs.contains($0.id) }
        let index = insertionIndex(in: others)
        return pinned ? .pinned(index) : .today(index)
    }
}

/// The row under the pointer while a tab is dragged, raised a little above the sidebar. Over the
/// favourites it shrinks to a tile.
struct LiftedTabRow: View {
    @Environment(Browser.self) private var browser
    @Environment(SidebarDragging.self) private var dragging

    var body: some View {
        if let lift = dragging.lift, lift.isFavourite, let fav = browser.favorites.first(where: { $0.id == lift.tabID }) {
            liftedFavourite(fav, lift: lift)
        } else if let lift = dragging.lift, !lift.isFavourite,
           let tab = browser.currentSpace.allTabs.first(where: { $0.id == lift.tabID }) {
            // Over the favourites it's a tile; over a space's dot, a small chip that leaves the dot in view.
            let overSpace = if case .space? = dragging.target { true } else { false }
            let overSplit = if case .split? = dragging.target { true } else { false }
            let asTile = dragging.target?.isFavourite == true || overSpace || overSplit
            let size = overSpace || overSplit ? CGSize(width: 34, height: 30) : asTile ? dragging.tileSize : lift.size
            let origin = asTile
                ? CGPoint(x: dragging.location.x - size.width / 2,
                          y: dragging.location.y - size.height / 2 - (overSpace || overSplit ? 30 : 0))
                : dragging.liftedOrigin
            // Raised on a card while it moves; settles back to how the row really looks as it lands.
            let selected = tab.id == browser.selectedTabID(in: browser.currentSpace)
            ZStack {
                TabRow(tab: tab, selected: selected || !dragging.settling, isLifted: true)
                    .frame(width: lift.size.width, height: lift.size.height)
                    .opacity(asTile ? 0 : 1)
                if let url = tab.url {
                    FaviconView(url: url, size: overSpace ? 18 : 26, chip: true, letter: tab.displayTitle, isPrivate: tab.isPrivate)
                        .frame(width: size.width, height: size.height)
                        .background(SelectedFill(), in: .rect(cornerRadius: 12, style: .continuous))
                        .opacity(asTile ? 1 : 0)
                }
            }
            .frame(width: size.width, height: size.height)
            // Solid underneath, so the rows it passes over don't show through.
            .background(PanelFill(), in: .rect(cornerRadius: asTile ? 12 : 9, style: .continuous))
            .clipShape(.rect(cornerRadius: asTile ? 12 : 9, style: .continuous))
            .shadow(color: .black.opacity(dragging.settling ? 0.06 : 0.16), radius: dragging.settling ? 2 : 10,
                    y: dragging.settling ? 1 : 5)
            .scaleEffect(dragging.leaving ? 0.15 : dragging.settling ? 1 : 1.03, anchor: .init(
                x: lift.grab.width / max(lift.size.width, 1), y: lift.grab.height / max(lift.size.height, 1)))
            .opacity(dragging.leaving ? 0 : 1)
            .offset(x: origin.x, y: origin.y)
            .allowsHitTesting(false)
            .transition(.identity)
        }
    }

    /// A favourite under the pointer: its tile among the favourites, a tab row over the list.
    private func liftedFavourite(_ fav: Favorite, lift: SidebarDragging.Lift) -> some View {
        let asRow = dragging.target?.isPinned == true || dragging.target?.isToday == true
        let size = asRow ? lift.size : dragging.tileSize
        let origin = asRow ? dragging.liftedOrigin
            : CGPoint(x: dragging.location.x - size.width / 2, y: dragging.location.y - size.height / 2)
        let name = fav.customName ?? fav.title
        return ZStack {
            HStack(spacing: 10) {
                FaviconView(url: fav.url, size: 16, letter: name)
                Text(name).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(width: lift.size.width, height: lift.size.height)
            .opacity(asRow ? 1 : 0)
            FavoriteIcon(url: fav.url, name: name, customIcon: fav.customIcon ?? (fav.split == nil ? nil : "symbol:rectangle.split.2x1"))
                .frame(width: size.width, height: size.height)
                .opacity(asRow ? 0 : 1)
        }
        .frame(width: size.width, height: size.height)
        .background(SelectedFill(), in: .rect(cornerRadius: asRow ? 9 : 12, style: .continuous))
        .background(PanelFill(), in: .rect(cornerRadius: asRow ? 9 : 12, style: .continuous))
        .clipShape(.rect(cornerRadius: asRow ? 9 : 12, style: .continuous))
        .shadow(color: .black.opacity(dragging.settling ? 0.06 : 0.16), radius: dragging.settling ? 2 : 10,
                y: dragging.settling ? 1 : 5)
        .scaleEffect(dragging.settling ? 1 : 1.04)
        .offset(x: origin.x, y: origin.y)
        .allowsHitTesting(false)
        .transition(.identity)
    }
}

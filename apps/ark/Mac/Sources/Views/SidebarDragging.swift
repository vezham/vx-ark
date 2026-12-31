import SwiftUI
import BrowserCore
import BrowserEngine
import Suggest

/// An insertion into a visible page, with the preview expressed in page-area coordinates.
struct SidebarPageDrop: Equatable {
    let paneID: UUID
    let axis: TabSplit.Axis
    let before: Bool
    let preview: CGRect
}

extension Browser {
    /// Both tab bars use the same proposed layout for the highlight and the final drop.
    /// The pointer and page frame share the page column's top-left coordinate space.
    func pageDrop(for tab: BrowserTab, at windowPoint: CGPoint) -> SidebarPageDrop? {
        guard glance == nil, commandBar == nil, draftSpace == nil else { return nil }
        let frame = splitDropPageFrame
        guard frame.contains(windowPoint), splitCandidates.contains(where: { $0 === tab }),
              let current = currentTab else { return nil }
        let bounds = CGRect(origin: .zero, size: frame.size)
        let point = CGPoint(x: windowPoint.x - frame.minX, y: windowPoint.y - frame.minY)
        let gutter: CGFloat = UserDefaults.standard.bool(forKey: "ark.panes.compact") ? 4 : 8
        let panes = activeSplit?.layout.placement(in: bounds, gutter: gutter).panes ?? [current.id: bounds]
        guard let (id, rect) = panes.first(where: { $0.value.contains(point) }),
              let pane = currentSpace.allTabs.first(where: { $0.id == id }) else { return nil }
        let x = (point.x - rect.minX) / rect.width
        let y = (point.y - rect.minY) / rect.height
        // Reserve the top and bottom quarters for stacked splits. The rest of the page
        // accepts a left/right split, including a drop directly over its content.
        let stacked = min(y, 1 - y) < min(0.25, min(x, 1 - x))
        let preferred: TabSplit.Axis = stacked ? .stacked : .sideBySide
        guard let axis = [preferred, stacked ? .sideBySide : .stacked].first(where: { canSplitPane(pane, on: $0) }) else { return nil }
        let horizontal = axis == .sideBySide
        let before = (horizontal ? x : y) < 0.5
        let layout = activeSplit?.layout ?? .pane(id)
        guard let proposed = layout.splitting(id, with: tab.id, on: axis, before: before),
              let preview = proposed.placement(in: bounds, gutter: gutter).panes[tab.id] else { return nil }
        return SidebarPageDrop(paneID: id, axis: axis, before: before, preview: preview)
    }

    func applyPageDrop(_ drop: SidebarPageDrop, for tab: BrowserTab) {
        guard let other = currentSpace.allTabs.first(where: { $0.id == drop.paneID }) else { return }
        if tab.isPinned && other.isPinned && tab.pinFolderID != other.pinFolderID {
            move(tab, before: other, pinned: true, folderID: other.pinFolderID)
        }
        if activeSplit != nil {
            addToSplit(tab, on: drop.axis, beside: other, before: drop.before, focusNewPane: true)
        } else {
            splitWith(tab, on: drop.axis, before: drop.before, focusNewPane: true)
        }
    }
}

/// A tab being dragged around the sidebar. The sidebar owns the whole drag rather than handing it
/// to the system: the row lifts and follows the pointer, the rows around it make room to show
/// where it will land, and on release it settles into that gap.
@Observable @MainActor
final class SidebarDragging {
    let isPinPanel: Bool
    @ObservationIgnored var cancelledUntilRelease = false

    init(isPinPanel: Bool = false) {
        self.isPinPanel = isPinPanel
    }

    /// The window whose sidebar this is, for its own Today tabs. Set as a drag starts.
    @ObservationIgnored private weak var browser: Browser?
    private var showPinnedRows: Bool {
        isPinPanel || UserDefaults.standard.object(forKey: Preferences.showPinnedRowsKey) == nil || UserDefaults.standard.bool(forKey: Preferences.showPinnedRowsKey)
    }

    /// The Today rows this window's sidebar shows.
    private func listedToday(in space: Space) -> [BrowserTab] {
        if isPinPanel, let browser {
            return browser.horizontalTabRows.map(\.first)
        }
        return browser?.visibleSidebarTodayTabs(in: space) ?? space.sidebarRowsCollapsingSplit(space.listedToday)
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

    /// Only mounted rows can receive a drop. Avoid rebuilding the entire folder
    /// tree on every pointer event. During transitions overlapping rows still
    /// resolve in sidebar order, as they do for keyboard selection.
    private func pinsUnderPointer(in space: Space) -> [BrowserTab] {
        let hits = rowFrames.hits(at: location).compactMap { space.tab(id: $0) }.filter(\.isPinned)
        guard hits.count > 1, let browser else { return hits }
        let ids = Set(hits.map(\.id))
        return browser.visibleSidebarPinnedTabs(in: space).filter { ids.contains($0.id) }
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
        case groupWith(UUID)
        /// Another space, by dropping on its dot in the switcher.
        case space(UUID)

        var isPinned: Bool { if case .pinned = self { true } else { false } }
        var isToday: Bool { if case .today = self { true } else { false } }
        var isFavourite: Bool { if case .favourite = self { true } else { false } }
        var index: Int { switch self { case .pinned(let i), .today(let i), .favourite(let i), .folderSlot(_, let i): i; case .space, .folder, .split, .groupWith: 0 } }
        var folderHeaderID: UUID? {
            if case .folder(let id) = self { return id }
            return nil
        }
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
        var isMultiRow = false
        var paneMembers: [BrowserTab] = []
        var tileGrab: CGSize?

        @MainActor func belongs(to space: Space) -> Bool {
            space.id == spaceID && space.websiteProfileRevision == profileRevision
        }
    }

    nonisolated static let coordinateSpace = "sidebar"

    private(set) var lift: Lift?
    /// The pointer, in the sidebar's coordinate space.
    private(set) var location: CGPoint = .zero
    private(set) var target: Target?
    private var gapBeforeSplit: Target?
    var rowGapTarget: Target? {
        if case .split = target { return gapBeforeSplit }
        if case .groupWith = target { return gapBeforeSplit }
        return target
    }
    /// The size of a favourite tile, which the lifted tab shrinks to over the favourites.
    var tileSize = CGSize(width: 56, height: FavoritesGrid.tileHeight)
    /// The favourites in order, and whether the dragged tab may join them; set as the drag starts.
    private var favouriteOrder: [UUID] = []
    @ObservationIgnored private var favoriteSlots: [(index: Int, center: CGPoint)] = []
    private var favouritesAllowed = false

    // Layout, reported by the views in the sidebar's coordinate space.
    // Geometry is input to the drag callbacks, not view state. Keeping these
    // caches unobserved avoids invalidating the sidebar as every row reports
    // its frame during layout and autoscroll.
    @ObservationIgnored var rowFrames = RowFrames()

    /// Moving a pin between a folder and the root can mount its new row before
    /// the old row disappears. Only the row that measured a frame can clear it.
    struct RowFrames {
        private var entries: [UUID: (owner: Namespace.ID, frame: CGRect)] = [:]
        var count: Int { entries.count }
        subscript(id: UUID) -> CGRect? { entries[id]?.frame }

        func hits(at point: CGPoint) -> [UUID] {
            entries.compactMap { id, entry in
                entry.frame.insetBy(dx: 0, dy: -1).contains(point) ? id : nil
            }
        }

        mutating func record(_ frame: CGRect, for id: UUID, owner: Namespace.ID) {
            entries[id] = (owner, frame)
        }

        mutating func remove(_ id: UUID, owner: Namespace.ID) {
            if entries[id]?.owner == owner { entries[id] = nil }
        }
    }

    @ObservationIgnored var folderFrames: [UUID: CGRect] = [:]
    @ObservationIgnored var listFrame: CGRect = .zero
    @ObservationIgnored var newTabFrame: CGRect = .zero
    /// The favourites grid, or the zone standing in for an empty one. Zero while neither shows.
    @ObservationIgnored var favouritesFrame: CGRect = .zero
    /// Position reserved for the first favourite, measured before a drag begins.
    @ObservationIgnored var emptyFavouriteFrame: CGRect = .zero
    @ObservationIgnored var tileFrames: [UUID: CGRect] = [:]
    /// The switcher's dots, by space.
    @ObservationIgnored var spaceFrames: [UUID: CGRect] = [:]
    @ObservationIgnored var spaceSwitcherFrame: CGRect = .zero
    private(set) var hoveredSpaceID: UUID?

    /// Use the same fixed slots as reordering. Split the two-point gap between its neighbours.
    func trackSpaceSwitcher(at point: CGPoint?) {
        let id = point.flatMap { position in
            spaceFrames.first { $0.value.insetBy(dx: -1, dy: 0).contains(position) }?.key
        }
        if hoveredSpaceID != id { hoveredSpaceID = id }
    }

    /// The sidebar's top-left corner in the window, for tools that think in window points.
    @ObservationIgnored var sidebarBounds: CGRect = .zero
    @ObservationIgnored var originInWindow: CGPoint = .zero

    #if ARK_LAB
    /// The most recently shown sidebar, for Ark Lab's drag hook.
    static weak var latest: SidebarDragging?

    /// Drags the tab under `from` to `to` (window points) as a person would, over `duration`.
    func arkLabDrag(from: CGPoint, to: CGPoint, duration: Double, hold: Double = 0, browser: Browser) async -> Bool {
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

    // MARK: Horizontal strip and pin panel

    // The strip owns the pointer and the floating preview. The panel owns the
    // insertion line, folder highlight, split preview and the eventual move.
    func dragFromStrip(_ row: Browser.HorizontalTabRow, at point: CGPoint, in browser: Browser) {
        let space = browser.currentSpace
        guard !space.isPrivate, !browser.isPrivateWindow, !row.first.isPrivate else { return }
        if let id = row.split?.favoriteID ?? (row.split == nil ? row.first.favoriteID : nil),
           let favorite = browser.favorites.first(where: { $0.id == id }) {
            guard browser.horizontalTabDrag.moving.count == 1 else { return }
            let start = tileFrames[id]?.origin ?? point
            changed(favorite, from: start, to: point, in: space, browser: browser, fromStrip: true)
        } else {
            let frame = CGRect(x: listFrame.minX + 10, y: point.y - 17, width: max(1, listFrame.width - 20), height: 34)
            changed(row.first, from: point, to: point, in: space, browser: browser, stripFrame: frame)
        }
    }

    func endFromStrip(_ row: Browser.HorizontalTabRow, in browser: Browser) {
        guard let lift, lift.belongs(to: browser.currentSpace) else { return }
        if lift.isFavourite, let favorite = browser.favorites.first(where: { $0.id == lift.tabID }) {
            ended(favorite, in: browser.currentSpace, browser: browser)
        } else {
            ended(row.first, in: browser.currentSpace, browser: browser)
        }
    }

    func cancelPanelDrag(in browser: Browser) {
        guard isPinPanel, lift != nil else { return }
        browser.sidebarPageDrop = nil
        lift = nil
        target = nil
        gapBeforeSplit = nil
        retarget = nil
    }

    private func stripTarget() -> Target? {
        guard isPinPanel, let browser else { return nil }
        let point = CGPoint(x: originInWindow.x + location.x, y: originInWindow.y + location.y)
        return browser.horizontalTabDrag.todaySlot(at: point, in: browser).map(Target.today)
    }

    // MARK: Gesture

    func changed(_ tab: BrowserTab, _ value: DragGesture.Value, in space: Space, browser: Browser) {
        changed(tab, from: value.startLocation, to: value.location, in: space, browser: browser)
    }

    func changed(_ tab: BrowserTab, from start: CGPoint, to point: CGPoint, in space: Space, browser: Browser, stripFrame: CGRect? = nil) {
        guard !cancelledUntilRelease else { return }
        self.browser = browser
        if lift == nil {
            guard let frame = stripFrame ?? rowFrames[tab.id] else { return }
            favouriteOrder = browser.sortedFavorites.map(\.id)
            let multi = stripFrame != nil ? browser.horizontalTabDrag.moving.count > 1 :
                browser.selectedSidebarPinIDs.union(browser.selectedSidebarTodayIDs).contains(tab.id)
                    && browser.selectedSidebarPinIDs.count + browser.selectedSidebarTodayIDs.count > 1
            favouritesAllowed = !(isPinPanel && multi) && canFavourite(tab, browser: browser)
            if favouriteOrder.isEmpty { favouritesFrame = emptyFavouriteFrame }
            let origin = slot(of: tab, in: space)
            let members = tab.isPinned && !showPinnedRows ? [] : browser.sidebarSplitMembers(
                containing: tab, in: tab.isPinned ? space.pinned : browser.listedToday(in: space), space: space)
            location = point
            lift = Lift(tabID: tab.id, spaceID: space.id, profileRevision: space.websiteProfileRevision, origin: origin,
                        grab: CGSize(width: start.x - frame.minX, height: start.y - frame.minY),
                        size: frame.size, isMultiRow: multi,
                        paneMembers: members)
            target = origin
            if stripFrame == nil { return }
        }
        location = point
        retarget = { [weak self] in self?.update(tab, in: space) }
        update(tab, in: space)
    }

    private func update(_ tab: BrowserTab, in space: Space) {
        guard lift != nil else { return }
        let strip = stripTarget()
        let pageDrop = strip == nil ? pageDrop(for: tab, in: space) : nil
        if browser?.sidebarPageDrop != pageDrop { browser?.sidebarPageDrop = pageDrop }
        let next = strip ?? (pageDrop == nil ? resolveTarget(for: tab, in: space) : nil)
        // Keep the current gap while highlighting a split so the target stays under the pointer.
        if case .split = next { gapBeforeSplit = rowGapTarget }
        if case .groupWith = next { gapBeforeSplit = rowGapTarget }
        if next != target { target = next }
    }

    private func pageDrop(for tab: BrowserTab, in space: Space) -> SidebarPageDrop? {
        guard let browser, let lift, lift.belongs(to: space), !lift.isMultiRow,
              !sidebarBounds.contains(location), foldedGroupMembers(of: tab, in: space).isEmpty,
              browser.currentSpace === space else { return nil }
        let point = CGPoint(x: location.x + originInWindow.x, y: location.y + originInWindow.y)
        return browser.pageDrop(for: tab, at: point)
    }

    /// Picks the slot again with the pointer where it is, after the list scrolled under it.
    private(set) var retarget: (() -> Void)?

    /// How fast the tab list should scroll, in points per frame, with the pointer near its top or
    /// bottom edge during a drag: faster the closer it gets. Zero elsewhere.
    func autoscrollSpeed(in list: CGRect) -> CGFloat {
        guard lift != nil, list.height > 0, list.minX - 20 ... list.maxX + 20 ~= location.x else { return 0 }
        let band: CGFloat = 36
        if location.y > list.minY, location.y < list.minY + band { return -8 * (1 - (location.y - list.minY) / band) - 1 }
        if location.y < list.maxY, location.y > list.maxY - band { return 8 * (1 - (list.maxY - location.y) / band) + 1 }
        return 0
    }

    // MARK: Favourites

    /// A favourite picked up: it can move among the favourites, or come down into the list as a
    /// tab, pinned or not, and stop being a favourite.
    func changed(_ fav: Favorite, from start: CGPoint, to point: CGPoint, in space: Space, browser: Browser, fromStrip: Bool = false) {
        guard !cancelledUntilRelease else { return }
        self.browser = browser
        if lift == nil {
            guard let frame = tileFrames[fav.id] else { return }
            let order = browser.sortedFavorites.map(\.id)
            // Hit-test the original slots. Animated neighbor frames move under a stationary pointer.
            favoriteSlots = order.enumerated().compactMap { index, id in
                guard let rect = tileFrames[id] else { return nil }
                return (index, CGPoint(x: rect.midX, y: rect.midY))
            }
            favouriteOrder = order.filter { $0 != fav.id }
            favouritesAllowed = true
            tileSize = frame.size
            let origin = Target.favourite(order.firstIndex(of: fav.id) ?? 0)
            location = point
            // As a row it lines up with the list, held where the pointer is across it.
            let rowWidth = isPinPanel ? max(40, listFrame.width - 20) : newTabFrame.width > 0 ? newTabFrame.width : 240
            lift = Lift(tabID: fav.id, spaceID: space.id, profileRevision: space.websiteProfileRevision, isFavourite: true, origin: origin,
                        grab: CGSize(width: min(max(start.x - newTabFrame.minX, 20), rowWidth - 20), height: 17),
                        size: CGSize(width: rowWidth, height: 34),
                        tileGrab: CGSize(width: start.x - frame.minX, height: start.y - frame.minY))
            target = origin
            if !fromStrip { return }
        }
        location = point
        retarget = { [weak self] in
            guard let self, lift != nil else { return }
            let next = stripTarget() ?? resolveFavouriteTarget(in: space)
            if next != target { target = next }
        }
        retarget?()
    }

    func cancelFavoriteDrag() {
        guard lift?.isFavourite == true else { return }
        lift = nil
        target = nil
        retarget = nil
    }

    func ended(_ fav: Favorite, in space: Space, browser: Browser, droppedOnPage: Bool = false) {
        guard let lift, lift.isFavourite, lift.tabID == fav.id else { return }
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
        commit(fav, in: space, browser: browser)
    }

    private func commit(_ dragged: Favorite, in space: Space, browser: Browser) {
        defer {
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { lift = nil; target = nil; retarget = nil }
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
                let pins = space.pinned.filter { $0.pinFolderID == folderID }
                let rows = pinned ? browser.sidebarRows(pins, groups: browser.sidebarSplitGroups(in: pins, space: space)) : listedToday(in: space)
                let before = target.folderHeaderID == nil ? rows.dropFirst(target.index).first { !split.contains($0.id) } : nil
                // Existing single-page Favorites keep their tiles when a saved split becomes a row.
                for member in members {
                    if member.favoriteID != nil { member.favoriteID = nil }
                    browser.library.move(member, before: before, pinned: pinned, fallback: space, folderID: folderID)
                    if pinned { member.pinAsRow = true }
                }
                browser.removeFavorite(fav, moving: true)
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
                browser.removeFavorite(fav, moving: true)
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
            browser.removeFavorite(fav, moving: true)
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
            let pointer = location
            let nearest = favoriteSlots.min { a, b in
                hypot(a.center.x - pointer.x, a.center.y - pointer.y) < hypot(b.center.x - pointer.x, b.center.y - pointer.y)
            }
            return nearest.map { .favourite($0.index) }
        }
        guard !space.isPrivate, listFrame.contains(location)
                || newTabFrame.contains(location) else { return nil }
        let pinned = (isPinPanel || location.y < newTabFrame.midY)
        if showPinnedRows, pinned, listFrame.contains(location),
           let folder = space.pinFolders.first(where: { folderFrames[$0.id]?.contains(location) == true }) {
            return folder.feed == nil ? .folder(folder.id) : nil
        }
        if showPinnedRows, pinned, listFrame.contains(location),
           let hovered = pinsUnderPointer(in: space).first(where: { $0.pinFolderID != nil }),
           let folderID = hovered.pinFolderID, let frame = rowFrames[hovered.id] {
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
        // The first measured row can be far down a lazily rendered pin list.
        // Resolve against the full order, including rows above the viewport.
        var afterLast = 0
        for (index, tab) in tabs.enumerated() {
            guard let frame = rowFrames[tab.id] else { continue }
            let square = tab.isPinned && (!showPinnedRows || (tab.pinAsRow == false && tab.pinFolderID == nil))
            let precedes = square ? frame.maxY <= location.y || (frame.minY <= location.y && frame.midX < location.x)
                                  : frame.midY < location.y
            if !precedes { return index }
            afterLast = index + 1
        }
        return afterLast
    }

    func cancelSplitOrEnd(_ tab: BrowserTab, in space: Space, browser: Browser) {
        if isPinPanel { cancelPanelDrag(in: browser); return }
        browser.sidebarPageDrop = nil
        if case .split = target { target = lift?.origin }
        if case .groupWith = target { target = lift?.origin }
        ended(tab, in: space, browser: browser)
    }

    // MARK: Ending a tab's drag

    func ended(_ tab: BrowserTab, in space: Space, browser: Browser) {
        guard let lift, !lift.isFavourite, lift.tabID == tab.id else { return }
        if let drop = browser.sidebarPageDrop {
            let valid = pageDrop(for: tab, in: space) == drop
            browser.sidebarPageDrop = nil
            self.lift = nil
            target = nil
            retarget = nil
            if valid { browser.applyPageDrop(drop, for: tab) }
            return
        }
        if case .split(let id, let before) = target {
            self.lift = nil
            target = nil
            retarget = nil
            guard lift.belongs(to: browser.currentSpace), browser.currentSpace === space,
                  let other = space.allTabs.first(where: { $0.id == id }) else { return }
            let extended = browser.extendingSidebarSplit(with: tab, beside: other, before: before)
            guard extended != nil || browser.splitForSidebarSelection([tab, other]) != nil else { return }
            if tab.isPinned && other.isPinned && tab.pinFolderID != other.pinFolderID {
                browser.move(tab, before: other, pinned: true, folderID: other.pinFolderID)
            }
            if let extended {
                browser.commitSplit(extended, selecting: tab.id)
                return
            }
            browser.openSidebarSelectionInSplit(before ? [tab, other] : [other, tab])
            return
        }
        commit(tab, in: space, browser: browser)
    }

    private func commit(_ tab: BrowserTab, in space: Space, browser: Browser) {
        defer {
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { lift = nil; target = nil; retarget = nil }
        }
        guard let lift, lift.belongs(to: space), browser.currentSpace === space,
              space.allTabs.contains(where: { $0 === tab }), browser.lists(tab),
              let target, target != lift.origin else { return }
        var quiet = Transaction()
        quiet.disablesAnimations = true
        if case .space(let id) = target {
            if let to = browser.spaces.first(where: { $0.id == id }) { browser.moveSidebarRow(tab, to: to) }
            return
        }
        if case .favourite(let i) = target {
            guard canFavourite(tab, browser: browser) else { return }
            withTransaction(quiet) { makeFavourite(tab, at: i, browser: browser) }
            return
        }
        if case .groupWith(let id) = target {
            guard let other = space.pinned.first(where: { $0.id == id }) else { return }
            let selection = browser.selectedSidebarTabs
            let moving = selection.contains(where: { $0 === tab }) ? selection : [tab]
            guard !moving.contains(where: { $0 === other }) else { return }
            browser.createFolder(named: "New Folder", with: [other] + moving, in: space, inside: other.pinFolderID)
            return
        }
        if lift.isMultiRow {
            let selection = browser.selectedSidebarTabs
            guard selection.contains(where: { $0 === tab }) else { return }
            switch target {
            case .folder(let id):
                browser.moveSelection(selection, toFolder: id, in: space)
            case .folderSlot(let id, let index):
                let siblings = folderSiblings(id, excluding: tab, in: space, browser: browser)
                browser.dropSidebarSelection(selection, before: siblings.dropFirst(index), pinned: true, folderID: id)
            case .pinned(let index) where isPinPanel:
                let siblings = rootPins(in: space).filter { $0 !== tab }
                browser.dropSidebarSelection(selection, before: siblings.dropFirst(index), pinned: true, folderID: nil)
            case .today(let index):
                let foldedIDs = Set(foldedGroupMembers(of: tab, in: space).map(\.id))
                let siblings = listedToday(in: space).filter { $0 !== tab && !foldedIDs.contains($0.id) }
                browser.dropSidebarSelection(selection, before: siblings.dropFirst(index), pinned: false, folderID: nil)
            default:
                break
            }
            if target.isToday || target.folderID != nil || (isPinPanel && target.isPinned) {
                browser.selectMovedSidebarRows(selection)
                return
            }
        }
        if case .folder(let id) = target {
            let selection = browser.selectedSidebarTabs
            if selection.count > 1, selection.contains(where: { $0 === tab }) {
                browser.moveSelection(selection, toFolder: id, in: space)
                return
            }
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
            guard let favorite = browser.favoriteSplit(split) else { return }
            if index < others.count { browser.moveFavorite(favorite, before: others[index]) }
            if tab.isPinned { browser.move(tab, before: nil, pinned: false) }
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
        guard listFrame.contains(location)
                || newTabFrame.contains(location) else { return nil }
        let pinned = (isPinPanel || location.y < newTabFrame.midY) && !space.isPrivate && !tab.isPrivate
        if showPinnedRows, pinned, listFrame.contains(location),
           let folder = space.pinFolders.first(where: { folderFrames[$0.id]?.contains(location) == true }) {
            return folder.feed == nil ? .folder(folder.id) : nil
        }
        let hits = pinned && listFrame.contains(location) ? pinsUnderPointer(in: space) : []
        if let browser, listFrame.contains(location), foldedGroupMembers(of: tab, in: space).isEmpty {
            let rows = pinned ? hits : listedToday(in: space)
            for other in rows where other.id != tab.id {
                guard let frame = rowFrames[other.id], frame.height > 4,
                      frame.insetBy(dx: 0, dy: min(5, frame.height * 0.2)).contains(location) else { continue }
                let fraction = (location.x - frame.minX) / frame.width
                if let group = browser.split(containing: other.id, in: space), lift?.isMultiRow != true {
                    let position = fraction * CGFloat(group.tabs.count)
                    let index = min(group.tabs.count - 1, max(0, Int(position)))
                    let before = position - CGFloat(index) < 0.5
                    if let pane = space.tab(id: group.tabs[index]),
                       browser.extendingSidebarSplit(with: tab, beside: pane, before: before) != nil {
                        return .split(pane.id, before: before)
                    }
                    // A single tab dropped on a full pane stays in its original section.
                    // Its row edges still accept ordinary reordering.
                    if browser.split(containing: tab.id, in: space) == nil { return nil }
                    continue
                }
                let center = (0.25...0.75).contains(fraction)
                if center, pinned, showPinnedRows, other.id != browser.currentTab?.id,
                   other.pinFolderID.map(space.canNestPinFolder(in:)) ?? true,
                   browser.split(containing: tab.id, in: space) == nil,
                   browser.split(containing: other.id, in: space) == nil,
                   foldedGroupMembers(of: other, in: space).isEmpty,
                   browser.canCreateFolder(with: [other, tab], in: space) {
                    return .groupWith(other.id)
                }
                guard lift?.isMultiRow != true, !pinned || !center || other.id == browser.currentTab?.id,
                      foldedGroupMembers(of: other, in: space).isEmpty,
                      browser.splitForSidebarSelection([tab, other]) != nil else { continue }
                return .split(other.id, before: fraction < 0.5)
            }
        }
        if showPinnedRows, pinned, listFrame.contains(location),
           let hovered = hits.first(where: { $0.id != tab.id && $0.pinFolderID != nil }),
           let folderID = hovered.pinFolderID, let frame = rowFrames[hovered.id] {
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
            let overSplit = if case .split? = dragging.target { true } else { browser.sidebarPageDrop != nil }
            let asTile = dragging.target?.isFavourite == true || overSpace || overSplit
            let size = overSpace || overSplit ? CGSize(width: 34, height: 30) : asTile ? dragging.tileSize : lift.size
            let origin = asTile
                ? CGPoint(x: dragging.location.x - size.width / 2,
                          y: dragging.location.y - size.height / 2 - (overSpace || overSplit ? 30 : 0))
                : dragging.liftedOrigin
            Group {
                if asTile {
                    Group {
                        if lift.paneMembers.count > 1 {
                            Image(systemName: "rectangle.split.2x1")
                        } else {
                            TabIcon(tab: tab, size: 16)
                        }
                    }
                        .frame(width: size.width, height: size.height)
                        .background { SidebarDragRowBackground(cornerRadius: 12) }
                } else {
                    TabRow(tab: tab, selected: true, paneMembers: lift.paneMembers, isLifted: true)
                        .frame(width: size.width, height: size.height)
                }
            }
            .offset(x: origin.x, y: origin.y)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transition(.identity)
        }
    }

    /// A favourite under the pointer: its tile among the favourites, a tab row over the list.
    private func liftedFavourite(_ fav: Favorite, lift: SidebarDragging.Lift) -> some View {
        let asRow = dragging.target?.isPinned == true || dragging.target?.isToday == true || dragging.target?.folderID != nil
        let size = asRow ? lift.size : dragging.tileSize
        let grab = lift.tileGrab ?? CGSize(width: size.width / 2, height: size.height / 2)
        let origin = asRow ? dragging.liftedOrigin
            : CGPoint(x: dragging.location.x - grab.width, y: dragging.location.y - grab.height)
        let name = fav.siteName
        let icon = fav.customIcon ?? (fav.split == nil ? nil : "symbol:rectangle.split.2x1")
        return Group {
            if asRow {
                HStack(spacing: 10) {
                    FavoriteIcon(url: fav.url, name: name, customIcon: icon)
                    Text(name).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 13))
                .padding(.horizontal, 8)
                .frame(width: size.width, height: size.height)
                .background { SidebarDragRowBackground() }
            } else {
                FavoriteIcon(url: fav.url, name: name, customIcon: icon)
                    .frame(width: size.width, height: size.height)
                    .background { SidebarDragRowBackground(cornerRadius: 12) }
            }
        }
        .offset(x: origin.x, y: origin.y)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .transition(.identity)
    }
}

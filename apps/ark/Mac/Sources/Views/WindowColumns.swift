import SwiftUI
import AppKit
import WebKit
import BrowserCore

/// The window's three columns, sidebar | page | panel, on AppKit's split view.
///
/// Resizing a column moves frames directly, at the display's frame rate, with no SwiftUI layout
/// pass in between. While a divider drags, the web views are told a live resize is under way, the
/// same signal a window resize gives them, so the page reflows the way it does then.
/// Each column's content is still SwiftUI.
struct WindowColumns: NSViewControllerRepresentable {
    let browser: Browser
    /// Passed in, rather than read inside, so a change reaches `updateNSViewController`.
    let sidebarDocked: Bool
    let panelOpen: Bool
    var sidebarOnRight = false

    func makeNSViewController(context: Context) -> ColumnsController {
        ColumnsController(browser: browser, sidebarDocked: sidebarDocked, panelOpen: panelOpen,
                          sidebarOnRight: sidebarOnRight)
    }

    func updateNSViewController(_ controller: ColumnsController, context: Context) {
        controller.setSidebar(docked: sidebarDocked)
        controller.setPanel(open: panelOpen)
    }
}

final class ColumnsController: NSSplitViewController {
    private let browser: Browser
    private let sidebarItem: NSSplitViewItem
    private let pageItem: NSSplitViewItem
    private let panelItem: NSSplitViewItem
    private var startsDocked: Bool
    private var startsOpen: Bool
    private var placed = false
    private let sidebarOnRight: Bool

    init(browser: Browser, sidebarDocked: Bool, panelOpen: Bool, sidebarOnRight: Bool = false) {
        self.browser = browser
        self.sidebarOnRight = sidebarOnRight
        startsDocked = sidebarDocked
        startsOpen = panelOpen
        sidebarItem = NSSplitViewItem(viewController: Self.host(Sidebar().spaceContrast(), browser))
        pageItem = NSSplitViewItem(viewController: Self.host(PageColumn().modifier(SpaceDropTint()), browser))
        panelItem = NSSplitViewItem(viewController: Self.host(PanelColumn(onLeft: sidebarOnRight).spaceContrast(), browser))
        super.init(nibName: nil, bundle: nil)

        sidebarItem.canCollapse = true
        sidebarItem.minimumThickness = Sidebar.minimumWidth
        sidebarItem.maximumThickness = Sidebar.maximumWidth
        // The page takes up a window resize; the side columns keep their widths.
        sidebarItem.holdingPriority = .init(sidebarOnRight ? 250 : 260)
        pageItem.holdingPriority = .init(240)
        pageItem.minimumThickness = 320
        panelItem.canCollapse = true
        panelItem.minimumThickness = 240
        panelItem.maximumThickness = 560
        // The trailing column needs lower holding priority than the leading column to follow
        // its divider. The page has the lowest priority so it absorbs window resizes.
        panelItem.holdingPriority = .init(sidebarOnRight ? 260 : 250)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private static func host<V: View>(_ view: V, _ browser: Browser) -> NSViewController {
        let host = NSHostingController(rootView: view.environment(browser).environment(browser.library)
            .ignoresSafeArea())
        // The split view sets the frames; SwiftUI mustn't add size constraints of its own.
        host.sizingOptions = []
        // Each hosting view would otherwise inset its content by the transparent title bar, which
        // pushes the columns down and leaves a gap above the traffic-light row.
        host.safeAreaRegions = []
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = .clear
        return host
    }

    override func loadView() {
        let split = ColumnsSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        split.pageView = { [weak self] in self?.pageItem.viewController.view }
        split.onDragEnded = { [weak self] moved in if moved { self?.saveWidths() } }
        split.resetSidebarAt = { [weak self] x in
            guard let self, !sidebarItem.isCollapsed else { return false }
            let sidebar = sidebarItem.viewController.view
            let frame = sidebar.convert(sidebar.bounds, to: splitView)
            let edge = sidebarOnRight ? frame.minX : frame.maxX
            let intoDivider = sidebarOnRight ? edge - x : x - edge
            guard (-3...(splitView.dividerThickness + 3)).contains(intoDivider) else { return false }
            setWidth(Sidebar.defaultWidth, onRight: sidebarOnRight)
            saveWidths()
            return true
        }
        splitView = split
        super.loadView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addSplitViewItem(sidebarOnRight ? panelItem : sidebarItem)
        addSplitViewItem(pageItem)
        browser.horizontalTabDrag.column = pageItem.viewController.view
        addSplitViewItem(sidebarOnRight ? sidebarItem : panelItem)
    }

    /// Sets the saved widths once there's a size to set them in, then collapses what starts closed.
    /// Collapsed columns come back at the width they had, so both are placed open first.
    override func viewDidLayout() {
        super.viewDidLayout()
        guard !placed, splitView.bounds.width > 0 else { return }
        placed = true
        setWidth(browser.sidebarWidth, onRight: sidebarOnRight)
        setWidth(browser.panelWidth, onRight: !sidebarOnRight)
        sidebarItem.isCollapsed = !startsDocked
        panelItem.isCollapsed = !startsOpen
    }

    func setSidebar(docked: Bool) {
        startsDocked = docked
        guard placed else { return }
        animate(sidebarItem, collapsed: !docked)
    }

    func setPanel(open: Bool) {
        startsOpen = open
        guard placed else { return }
        animate(panelItem, collapsed: !open)
    }

    /// An interrupted animation (another toggle, a layout pass) can leave a column where it was: put
    /// both on what the app now wants.
    /// An open column also gets its saved width back, which an interrupted collapse can shrink.
    private func settle() {
        for item in [sidebarItem, panelItem] where item.isCollapsed != wantsCollapsed(item) {
            item.isCollapsed = wantsCollapsed(item)
        }
        if !sidebarItem.isCollapsed, abs(sidebarItem.viewController.view.frame.width - browser.sidebarWidth) > 1 {
            setWidth(browser.sidebarWidth, onRight: sidebarOnRight)
        }
        if !panelItem.isCollapsed, abs(panelItem.viewController.view.frame.width - browser.panelWidth) > 1 {
            setWidth(browser.panelWidth, onRight: !sidebarOnRight)
        }
    }

    private func setWidth(_ width: CGFloat, onRight: Bool) {
        let position = onRight ? splitView.bounds.width - width - splitView.dividerThickness : width
        splitView.setPosition(position, ofDividerAt: onRight ? 1 : 0)
    }

    /// Whether `item` should be collapsed, from the app's state (not from the split view, which can be
    /// mid-animation).
    private func wantsCollapsed(_ item: NSSplitViewItem) -> Bool {
        item === sidebarItem ? !startsDocked : !startsOpen
    }

    private func animate(_ item: NSSplitViewItem, collapsed: Bool) {
        guard item.isCollapsed != collapsed else { return }
        let webViews = (splitView as? ColumnsSplitView)?.beginLiveResize() ?? []
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : Motion.dockDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true
            item.animator().isCollapsed = collapsed
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                ColumnsSplitView.endLiveResize(webViews)
                self?.settle()
            }
        }
    }

    private func saveWidths() {
        if !sidebarItem.isCollapsed { browser.sidebarWidth = sidebarItem.viewController.view.frame.width }
        if !panelItem.isCollapsed { browser.panelWidth = panelItem.viewController.view.frame.width }
        // Dragged shut past the minimum: the app's state follows.
        if sidebarItem.isCollapsed == startsDocked { browser.toggleSidebar() }
        if panelItem.isCollapsed, browser.panel != nil { browser.panel = nil }
    }

    // MARK: Split view delegate


    /// Collapsed columns keep their divider: it's the gap between the page and the window edge.
    override func splitView(_ splitView: NSSplitView, shouldHideDividerAt dividerIndex: Int) -> Bool { false }

    /// A collapsed column's divider can't be dragged open; the buttons and shortcuts open it.
    override func splitView(_ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect,
                            forDrawnRect drawnRect: NSRect, ofDividerAt dividerIndex: Int) -> NSRect {
        let neighbour = sidebarOnRight ? (dividerIndex == 0 ? panelItem : sidebarItem)
                                       : (dividerIndex == 0 ? sidebarItem : panelItem)
        if neighbour.isCollapsed { return .zero }
        // A little wider than drawn, so the edge is easy to catch.
        return proposedEffectiveRect.insetBy(dx: -3, dy: 0)
    }
}

/// The split view itself: clear dividers as wide as the gap around the page, and live-resize
/// signalling to the web views while one drags.
final class ColumnsSplitView: NSSplitView {
    var pageView: () -> NSView? = { nil }
    /// After a click on a divider: whether it actually moved anything.
    var onDragEnded: (_ moved: Bool) -> Void = { _ in }
    var resetSidebarAt: (CGFloat) -> Bool = { _ in false }

    override var dividerThickness: CGFloat { PageCard.inset }
    override var dividerColor: NSColor { .clear }
    override func drawDivider(in rect: NSRect) {}

    /// NSSplitView tracks a divider drag inside `mouseDown`, so this brackets the whole drag.
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, resetSidebarAt(convert(event.locationInWindow, from: nil).x) { return }
        let webViews = beginLiveResize()
        let before = subviews.map(\.frame)
        super.mouseDown(with: event)
        Self.endLiveResize(webViews)
        // A plain click on a divider (or the gap around the page) mustn't touch the app's state.
        onDragEnded(subviews.map(\.frame) != before)
    }

    /// Tells every web view in the page column that a live resize has started, like a window resize.
    func beginLiveResize() -> [NSView] {
        guard let root = pageView() else { return [] }
        let webViews = Self.webViews(in: root)
        webViews.forEach { $0.viewWillStartLiveResize() }
        return webViews
    }

    static func endLiveResize(_ webViews: [NSView]) {
        webViews.forEach { $0.viewDidEndLiveResize() }
    }

    private static func webViews(in view: NSView) -> [NSView] {
        if view is WKWebView { return [view] }
        return view.subviews.flatMap(webViews)
    }
}

// MARK: - Columns

/// The page, with the gap above and below it. The dividers make the gaps at its sides.
private struct PageColumn: View {
    @Environment(\.sidebarDropColor) private var dropColor
    @Environment(Browser.self) private var browser
    @Environment(\.colorScheme) private var colorScheme

    @AppStorage("ark.hidePageDuringAddressEntry") private var hidePage = false
    @AppStorage("ark.bookmarks.bar") private var bookmarksBar = false
    @AppStorage("ark.bookmarks.newTabOnly") private var bookmarksNewTabOnly = false
    @AppStorage("ark.bookmarks.sidebar") private var bookmarksSidebar = false
    @AppStorage("ark.sidebar.position") private var sidebarPosition = "left"

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(SpacePalette.sidebarGlassKey) private var glass = true
    @State private var revealingTabs = false
    @State private var previewHoldingBar: UUID?
    @State private var tabBarAnchor = PopupAnchor()
    private var horizontal: Bool { sidebarPosition == "top" || sidebarPosition == "bottom" }

    var body: some View {
        VStack(spacing: 0) {
            if sidebarPosition == "top" && browser.isSidebarDocked { HorizontalBrowserTabs(above: true) }
            if bookmarksBar, !bookmarksSidebar, !browser.currentSpace.isPrivate, browser.currentTab?.isPrivate != true,
               !bookmarksNewTabOnly || browser.currentTab?.url == nil {
                BookmarkBar()
            }
            VStack(spacing: 0) {
                if browser.activeSplit == nil, browser.showsPageToolbar, let tab = browser.currentTab {
                    SitePaneHeader(tab: tab, split: nil, focused: true)
                }
                PageArea(sidebarOnRight: sidebarPosition == "right")
                    .overlay {
                        if hidePage, let mode = browser.commandBar, mode != .commands {
                            Color(nsColor: .windowBackgroundColor)
                                .onTapGesture { browser.commandBar = nil }
                        }
                    }
                    .background(PageCardMarker(browser: browser))
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { browser.splitDropPageFrame = $0 }
            .overlay(alignment: .topLeading) {
                if let drop = browser.sidebarPageDrop {
                    let rect = drop.preview
                    RoundedRectangle(cornerRadius: PageCard.radius)
                        .fill(dropColor.opacity(0.16))
                        .overlay { RoundedRectangle(cornerRadius: PageCard.radius).strokeBorder(dropColor.opacity(0.7), lineWidth: 2) }
                        .frame(width: max(0, rect.width), height: max(0, rect.height))
                        .offset(x: rect.minX, y: rect.minY)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .allowsHitTesting(browser.draftSpace == nil)
            .accessibilityHidden(browser.draftSpace != nil)
            .overlay {
                if let draft = browser.draftSpace {
                    let surface = SpacePalette.surface(for: draft, dark: colorScheme == .dark)
                    BrowserWindowBackground(gradient: draft.gradient, color: Color(nsColor: surface.color),
                                            opacity: surface.opacity, spaceID: draft.id,
                                            isIntroHoldingSidebar: false, presentation: .plain)
                        .overlay { Color.primary.opacity(0.035) }
                }
            }
            .clipShape(.rect(cornerRadius: browser.activeSplit == nil ? PageCard.radius : 0))
            .background {
                if browser.activeSplit == nil {
                    RoundedRectangle(cornerRadius: PageCard.radius)
                        .fill(Color(nsColor: .textBackgroundColor))
                        .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                }
            }
            .padding(.vertical, PageCard.inset)
            if sidebarPosition == "bottom" && browser.isSidebarDocked { HorizontalBrowserTabs(above: false) }
        }
        .overlay(alignment: sidebarPosition == "top" ? .top : .bottom) {
            if horizontal && !browser.isSidebarDocked {
                let menuOpen = browser.sidebarSiteMenu == .horizontalSiteControls
                VStack(spacing: 0) {
                    if revealingTabs || previewHoldingBar != nil || browser.horizontalTabDrag.source != nil || menuOpen {
                        HorizontalBrowserTabs(above: sidebarPosition == "top") { id, visible in
                            if visible { previewHoldingBar = id }
                            else if previewHoldingBar == id { previewHoldingBar = nil }
                        }
                            .background {
                                if glass && !reduceTransparency { Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 10)) }
                                else { Color(nsColor: .windowBackgroundColor) }
                            }
                    } else {
                        Color.clear.frame(height: 6).contentShape(Rectangle())
                    }
                }
                .background {
                    MacHoverArea(updateAnchor: { tabBarAnchor.view = $0 }) { revealingTabs = $0 }
                        .id(menuOpen)
                }
                .onChange(of: menuOpen) { _, open in
                    // AppKit can send the pointer exit to the popover instead of the bar.
                    guard !open, let bar = tabBarAnchor.view, let window = bar.window else { return }
                    revealingTabs = bar.bounds.contains(bar.convert(window.mouseLocationOutsideOfEventStream, from: nil))
                }
            }
        }
        .onChange(of: sidebarPosition) { revealingTabs = false; previewHoldingBar = nil; browser.clearSidebarPinSelection() }
        .onChange(of: browser.isSidebarDocked) {
            previewHoldingBar = nil
            if browser.sidebarSiteMenu == .horizontalSiteControls { browser.sidebarSiteMenu = nil }
        }
        .onChange(of: browser.revealCurrentTabRequest) {
            if horizontal && !browser.isSidebarDocked { revealingTabs = true }
        }
    }
}

/// Tabs remain window-owned and use the same selection and context actions as the sidebar.
private struct HorizontalTabMenu: ViewModifier {
    @Environment(Browser.self) private var browser
    let tab: BrowserTab
    let split: TabSplit?
    let members: [BrowserTab]?
    let closeLabel: String
    @State private var iconTargets: [BrowserTab] = []
    @State private var renaming = false
    @State private var original = ""
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    private var tabMenu: some View {
        TabMenu(tab: tab, rename: {
            original = tab.displayTitle
            name = original
            renaming = true
        }, editIcon: { iconTargets = $0 })
    }

    func body(content: Content) -> some View {
        content
            .popover(isPresented: $renaming) {
                TextField("Tab Name", text: $name)
                    .focused($nameFocused)
                    .onAppear { nameFocused = true }
                    .onSubmit {
                        browser.renameSidebarTab(tab, from: original, to: name)
                        renaming = false
                    }
                    .onExitCommand { renaming = false }
                    .padding(8).frame(width: 200)
            }
            .popover(isPresented: Binding(get: { !iconTargets.isEmpty }, set: { if !$0 { iconTargets = [] } })) {
                SidebarTabIconEditor(targets: $iconTargets)
            }
            .contextMenu {
                let selection = browser.selectedSidebarTabs
                if selection.count > 1, selection.contains(where: { $0 === tab }) {
                    tabMenu
                } else if let split, let members {
                    SplitRowMenuActions(tab: tab, split: split, members: members)
                    Button("Duplicate Split View") { browser.duplicateSidebarTabs(members) }
                    if !browser.currentSpace.isPrivate {
                        Button("Add Split to Favourites") { browser.favoriteSplit(split) }
                            .disabled(browser.savedFavoriteSplit(split) == nil || browser.favorites.contains { $0.id == split.favoriteID })
                    }
                    Divider()
                    Menu(tab.displayTitle) { tabMenu }
                    Button(closeLabel) { browser.closeSplitRow(split) }
                } else { tabMenu }
            }
    }
}

/// Keep the same popover anchor when Developer Mode is toggled from Site Controls.
private struct HorizontalAddressControls: View {
    let edge: Edge
    @Environment(Browser.self) private var browser
    @State private var hoveringAddress = false

    var body: some View {
        let url = browser.currentAddress
        // The focused page header already edits the URL. View > Hide Toolbar
        // moves that action back here, including for developer sites and splits.
        let headerVisible = browser.showsPageToolbar && browser.currentTab != nil
        let address = headerVisible ? nil : TabAddressAtRest.make(url)
        let shortcut = Shortcuts.shared.display(.openLocation)
        HStack(spacing: address == nil ? 6 : 0) {
            if let address {
                Button { browser.showCommandBar(.editCurrent) } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 4) {
                            if address.warns { Image(systemName: "exclamationmark.triangle") }
                            Text(verbatim: address.text)
                                .font(.system(size: 13))
                                .lineLimit(1).truncationMode(.head)
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: 168)
                        .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: address.warns ? "exclamationmark.triangle" : "magnifyingglass")
                            .frame(width: 26)
                    }
                    .frame(height: 26)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .background(.primary.opacity(hoveringAddress ? 0.09 : 0), in: Capsule())
                .onHover { hoveringAddress = $0 }
                .accessibilityLabel(address.warns ? "Edit address, site address warning" : "Edit address")
                .accessibilityValue(url?.absoluteString ?? "")
                .chromeHint("Edit address", shortcut: shortcut)
            }
            SiteMenu(tabBarEdge: edge)
                .accessibilityIdentifier("horizontal-site-controls")
                .disabled(url == nil)
            if !headerVisible && address == nil {
                Button { browser.showCommandBar(.editCurrent) } label: {
                    Image(systemName: "magnifyingglass").frame(width: 26, height: 26).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .chromeIconHint(AddressPrompt.placeholder, shortcut: shortcut)
                .accessibilityLabel(AddressPrompt.placeholder)
            }
        }
        .padding(address == nil ? 0 : 2)
        .background {
            if address != nil {
                Capsule().fill(.primary.opacity(0.08))
                    .overlay { Capsule().strokeBorder(.primary.opacity(0.12), lineWidth: 0.75) }
            }
        }
    }
}

private struct HorizontalBrowserTabs: View {
    let above: Bool
    var onPreviewVisibility: ((UUID, Bool) -> Void)?
    @State private var hoveredTab: UUID?
    @State private var tabWidthLimit: CGFloat?
    @State private var scroll = ScrollPosition()
    @Environment(Browser.self) private var browser
    @AppStorage(MacTabPreviewSettings.accountsKey) private var accountPreviews = true
    @AppStorage(MacTabPreviewSettings.recentPagesKey) private var recentPages = true

    // A native Menu can take a Text icon as the entire item title. Keep emoji
    // and name in one title, including Spaces imported with a raw emoji.
    @ViewBuilder private func spaceLabel(_ space: Space) -> some View {
        let symbol = space.symbol
        let glyph = symbol.hasPrefix("emoji:") ? String(symbol.dropFirst(6)) : symbol
        if glyph.count == 1 && (symbol.hasPrefix("emoji:") || glyph.unicodeScalars.contains { !$0.isASCII && $0.properties.isEmoji }) {
            Text(verbatim: "\(glyph)  \(space.name)")
        } else {
            Label(space.name, systemImage: symbol)
        }
    }

    var body: some View {
        // The sidebar omits favourite-backed Today tabs because they have their own tiles. A
        // horizontal tab bar must still show them, particularly when one is the active page.
        let space = browser.currentSpace
        let rows = browser.horizontalTabRows
        let drag = browser.horizontalTabDrag
        let selectedIDs = browser.selectedSidebarPinIDs.union(browser.selectedSidebarTodayIDs)
        let hasBulkSelection = !selectedIDs.isEmpty
        let selectedRow = browser.currentTab.flatMap { current in rows.first { $0.contains(current.id) }?.id }
        HStack(spacing: 6) {
            if !browser.isFullScreen {
                WindowButtons()
                    .frame(width: WindowButtons.width, height: 28)
                    .padding(.trailing, 8)
                    .contentShape(.rect)
                    .gesture(WindowDragGesture())
                    .opacity(browser.isSidebarPeeking ? 0 : 1)
            }
            SidebarIconButton(symbol: "sidebar.left", help: "Show Sidebar") {
                withAnimation(Motion.peek) { browser.isSidebarPeeking = true }
            }
            Menu {
                ForEach(browser.shownSpaces) { space in
                    Button { browser.selectSpace(space) } label: { spaceLabel(space) }
                }
                if !browser.currentSpace.isPrivate && !browser.isStandaloneWindow {
                    Divider()
                    if space.pinsCollapsed || !space.pinned.isEmpty || !space.pinFolders.isEmpty {
                        Button(space.pinsCollapsed ? "Expand Pinned Tabs" : "Collapse Pinned Tabs") { browser.togglePinnedSection() }
                    }
                    Button("New Space…") { browser.presentCreation(.space) }
                    Button("New Profile…") { browser.presentCreation(.profile) }
                }
            } label: {
                spaceLabel(space).labelStyle(.titleAndIcon).lineLimit(1)
            }
            .menuStyle(.borderlessButton).frame(maxWidth: 128, alignment: .leading)
            .accessibilityLabel("Switch Space")
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: HorizontalTabDrag.spacing) {
                        ForEach(rows) { row in
                            let split = row.split
                            let tab = row.tab
                            let members = row.members
                            let bulkSelected = selectedIDs.contains(row.id)
                            let pinned = members?.allSatisfy(\.isPinned) ?? tab.isPinned
                            let unloadsPins = pinned && (members ?? [tab]).contains { $0.hasLiveMacPage || browser.isShowing($0.id) }
                            let archivesPins = pinned && !unloadsPins
                            let closeLabel = archivesPins ? "Archive Item" : split == nil
                                ? (unloadsPins ? "Unload " : "Close ") + tab.displayTitle
                                : (unloadsPins ? "Unload Split View" : "Close Split View")
                            let selected = selectedRow == row.id
                            let highlighted = hasBulkSelection ? bulkSelected : selected
                            let preview = split == nil ? MacRecentPageSource.tab(tab, in: browser, recentPagesEnabled: recentPages, accountsEnabled: accountPreviews, includesFavorites: true) : nil
                            let suspended = drag.source != nil || browser.editingPinnedPage?.id == tab.id
                                || browser.commandBar != nil || browser.sidebarSiteMenu != nil
                            HStack(spacing: 4) {
                                Button {
                                    browser.clickSidebarTab(tab, modifiers: NSApp.currentEvent?.modifierFlags ?? [], horizontal: true, groupedSplit: split != nil)
                                } label: {
                                    HStack(spacing: 6) {
                                        if let split {
                                            Image(systemName: split.axis == .stacked ? "rectangle.split.1x2" : "rectangle.split.2x1")
                                                .accessibilityLabel("Split View, \(split.tabs.count) panes")
                                        } else { TabIcon(tab: tab, size: 16) }
                                        Text(tab.displayTitle).lineLimit(1)
                                    }
                                    .frame(minWidth: 56, maxWidth: 168, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(highlighted ? .isSelected : [])
                                .chromeHint(preview == nil && !suspended ? tab.hoverAddress : "")
                                Button {
                                    if archivesPins { browser.library.archivePinnedItem(members ?? [tab], split: split) }
                                    else if let split { browser.closeSplitRow(split) } else { browser.close(tab) }
                                } label: {
                                    Image(systemName: unloadsPins ? "minus" : "xmark")
                                        .font(.system(size: 9, weight: .semibold))
                                        .frame(width: 18, height: 18).contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .opacity(hoveredTab == tab.id || selected ? 1 : 0)
                                .allowsHitTesting(hoveredTab == tab.id || selected)
                                .accessibilityLabel(closeLabel)
                                .chromeIconHint(archivesPins ? "Archive Item" : split == nil ? (unloadsPins ? "Unload Tab" : "Close Tab") : (unloadsPins ? "Unload Split View" : "Close Split View"), shortcut: selected && split == nil && !archivesPins ? Shortcuts.shared.display(.close) : nil)
                            }
                            .padding(.horizontal, 10)
                            .frame(maxWidth: tabWidthLimit)
                            .frame(height: 30)
                            .background {
                                if selected && highlighted {
                                    Capsule().fill(SelectedFill())
                                        .overlay { Capsule().strokeBorder(.primary.opacity(0.18), lineWidth: 0.75) }
                                } else if bulkSelected {
                                    Capsule().fill(Color.accentColor.opacity(0.14))
                                        .overlay { Capsule().strokeBorder(Color.accentColor.opacity(0.42), lineWidth: 1) }
                                } else if hoveredTab == tab.id { Capsule().fill(.primary.opacity(0.06)) }
                            }
                            .onHover { if $0 { hoveredTab = tab.id } else if hoveredTab == tab.id { hoveredTab = nil } }
                            .modifier(MacRecentPagesPreview(
                                source: preview, hovered: hoveredTab == tab.id, suspended: suspended,
                                arrowEdge: above ? .bottom : .top,
                                onVisibilityChange: { visible in onPreviewVisibility?(tab.id, visible) }
                            ))
                            .modifier(HorizontalTabMenu(tab: tab, split: split, members: members, closeLabel: archivesPins ? "Close Split View" : closeLabel))
                            .modifier(HorizontalTabReordering(rowID: row.id, draggedRows: bulkSelected ? selectedIDs : [row.id]))
                            .id(row.id)
                        }
                    }
                    .padding(.trailing, 40)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                    drag.viewport = $0
                    // A single tab, including its close button, should fit beside the address.
                    tabWidthLimit = $0.width.rounded(.down)
                }
                .scrollPosition($scroll)
                .task(id: drag.source) { await drag.scrollAtEdge(in: browser) { scroll.scrollTo(x: $0) } }
                .onDisappear { drag.clear(in: browser) }
                .onChange(of: space.id) { drag.cancel(in: browser) }
                .onChange(of: rows.map(\.id)) { drag.cancel(in: browser) }
                .onChange(of: selectedRow, initial: true) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .center) }
                }
                .onChange(of: browser.revealCurrentTabRequest) {
                    if let selectedRow { proxy.scrollTo(selectedRow, anchor: .center) }
                }
            }
            .frame(minWidth: 98)
            HorizontalAddressControls(edge: above ? .top : .bottom)
                .layoutPriority(1)
            Button { browser.showCommandBar(.commands) } label: { Image(systemName: "command").frame(width: 26, height: 26).contentShape(.rect) }
                .buttonStyle(.plain).chromeIconHint("Command Palette", shortcut: Shortcuts.shared.display(.commands)).accessibilityLabel("Command Palette")
            Button { browser.showCommandBar(.newTab) } label: { Image(systemName: "plus").frame(width: 26, height: 26).contentShape(.rect) }
                .buttonStyle(.plain)
                .chromeIconHint("New Tab", shortcut: Shortcuts.shared.display(.newTab))
                .accessibilityLabel("New Tab")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .padding(.horizontal, PageCard.inset)
        .frame(height: 42)
    }
}

/// The right panel's column. It keeps showing the last tool while it slides shut.
private struct PanelColumn: View {
    let onLeft: Bool
    @Environment(Browser.self) private var browser
    @State private var lastTool = Preferences.lastPanelTool

    var body: some View {
        RightPanel(toolID: browser.panel ?? lastTool)
            .frame(minWidth: 0, maxWidth: .infinity)
            .padding(.vertical, PageCard.inset)
            .padding(onLeft ? .leading : .trailing, PageCard.inset)
            .onChange(of: browser.panel) { _, new in if let new { lastTool = new } }
    }
}

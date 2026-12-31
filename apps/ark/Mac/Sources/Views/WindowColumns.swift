import SwiftUI
import AppKit
import WebKit
import BrowserCore
import VxUI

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
        controller.setColumns(sidebarDocked: sidebarDocked, panelOpen: panelOpen)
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
    private var updateScheduled = false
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

    func setColumns(sidebarDocked: Bool, panelOpen: Bool) {
        guard startsDocked != sidebarDocked || startsOpen != panelOpen else { return }
        startsDocked = sidebarDocked
        startsOpen = panelOpen
        // Collapsing an NSSplitViewItem immediately lays out the hosted SwiftUI
        // views. Let the representable finish rendering first, and coalesce
        // changes to both columns into one resize using the latest state.
        guard placed, !updateScheduled else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.updateScheduled = false
            self.animateColumns()
        }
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

    private func animateColumns() {
        let changes = [sidebarItem, panelItem].filter { $0.isCollapsed != wantsCollapsed($0) }
        guard !changes.isEmpty else { return }
        let webViews = (splitView as? ColumnsSplitView)?.beginLiveResize() ?? []
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : Motion.dockDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true
            for item in changes { item.animator().isCollapsed = wantsCollapsed(item) }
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


    // A divider outside a collapsed item conflicts with AppKit's safe-area
    // constraints. PageColumn supplies the same inset at the exposed edge.
    override func splitView(_ splitView: NSSplitView, shouldHideDividerAt dividerIndex: Int) -> Bool {
        let neighbour = sidebarOnRight ? (dividerIndex == 0 ? panelItem : sidebarItem)
                                       : (dividerIndex == 0 ? sidebarItem : panelItem)
        return neighbour.isCollapsed
    }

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
    private var barMenuOpen: Bool { browser.sidebarSiteMenu == .horizontalSiteControls || browser.isSpacePickerPresented }
    private var showsFloatingBar: Bool {
        horizontal && !browser.isSidebarDocked && (revealingTabs || previewHoldingBar != nil ||
            browser.horizontalTabDrag.source != nil || browser.horizontalTabDrag.draggingFromPanel || barMenuOpen)
    }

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
                PageArea(
                    sidebarOnRight: sidebarPosition == "right",
                    bottomBarOverlap: sidebarPosition == "bottom" && showsFloatingBar
                        ? HorizontalBrowserTabs.height - PageCard.inset : 0
                )
                    .overlay {
                        if hidePage, let mode = browser.commandBar, mode != .commands {
                            Color(nsColor: .windowBackgroundColor)
                                .onTapGesture { browser.dismissCommandBar() }
                        }
                    }
                    .background(PageCardMarker(browser: browser))
            }
            // AppKit still tracks the split and developer controls beneath an overlay.
            .environment(\.vxTooltipsEnabled, !browser.isSidebarPeeking && !showsFloatingBar)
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
        .padding(.leading, (sidebarPosition == "right" ? browser.panel == nil : horizontal || !browser.isSidebarDocked) ? PageCard.inset : 0)
        .padding(.trailing, (sidebarPosition == "right" ? !browser.isSidebarDocked : browser.panel == nil) ? PageCard.inset : 0)
        .overlay(alignment: sidebarPosition == "top" ? .top : .bottom) {
            if horizontal && !browser.isSidebarDocked {
                VStack(spacing: 0) {
                    if showsFloatingBar {
                        HorizontalBrowserTabs(above: sidebarPosition == "top") { id, visible in
                            if visible { previewHoldingBar = id }
                            else if previewHoldingBar == id { previewHoldingBar = nil }
                        }
                            .background {
                                if glass && !reduceTransparency {
                                    // Keep the page title and developer URL from showing through the strip.
                                    let shape = RoundedRectangle(cornerRadius: 10)
                                    shape.fill(Color(nsColor: .windowBackgroundColor))
                                        .overlay { Color.clear.glassEffect(.regular, in: shape) }
                                } else { Color(nsColor: .windowBackgroundColor) }
                            }
                    } else {
                        Color.clear.frame(height: 6).contentShape(Rectangle())
                    }
                }
                .background {
                    MacHoverArea(updateAnchor: { tabBarAnchor.view = $0 }) { inside in
                        revealingTabs = inside || pointerInsideTabBar
                    }
                    .id(barMenuOpen)
                    .id(browser.isFullScreen)
                }
                .onChange(of: barMenuOpen || previewHoldingBar != nil) { _, open in
                    // AppKit can send the pointer exit to the popover instead of the bar.
                    if !open { revealingTabs = pointerInsideTabBar }
                }
                .onChange(of: browser.isFullScreen) { revealingTabs = false }
                // Active-app tracking stops without an exit if focus leaves Ark over the strip.
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
                    revealingTabs = false
                }
            }
        }
        .onChange(of: sidebarPosition) {
            revealingTabs = false
            previewHoldingBar = nil
            browser.isSpacePickerPresented = false
            browser.clearSidebarPinSelection()
        }
        .onChange(of: browser.isSidebarDocked) {
            revealingTabs = false
            previewHoldingBar = nil
            browser.isSpacePickerPresented = false
            if browser.sidebarSiteMenu == .horizontalSiteControls { browser.sidebarSiteMenu = nil }
        }
        .onChange(of: browser.revealCurrentTabRequest) {
            if horizontal && !browser.isSidebarDocked && browser.currentTab?.isPinned != true { revealingTabs = true }
        }
    }

    private var pointerInsideTabBar: Bool {
        guard let bar = tabBarAnchor.view, let window = bar.window else { return false }
        return bar.bounds.contains(bar.convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }
}

/// Tabs remain window-owned and use the same selection and context actions as the sidebar.
private struct HorizontalTabMenu: ViewModifier {
    @Environment(Browser.self) private var browser
    let tab: BrowserTab
    let groupRow: Bool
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
        }, editIcon: { iconTargets = $0 }, groupRow: groupRow)
    }

    func body(content: Content) -> some View {
        content
            .popover(isPresented: Binding(get: { renaming || !iconTargets.isEmpty }, set: { shown in
                if !shown { renaming = false; iconTargets = [] }
            })) {
                if renaming {
                    TextField("Tab Name", text: $name)
                        .focused($nameFocused)
                        .onAppear { nameFocused = true }
                        .onSubmit {
                            browser.renameSidebarTab(tab, from: original, to: name)
                            renaming = false
                        }
                        .onExitCommand { renaming = false }
                        .padding(8).frame(width: 200)
                } else if !iconTargets.isEmpty {
                    SidebarTabIconEditor(targets: $iconTargets)
                }
            }
            .contextMenu { tabMenu }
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

/// Keep a real slot for every tab. Scrolling to a distant selection, dropping from
/// Bookmarks and auto-scrolling a drag all rely on offscreen, variable-width frames.
/// Only attach menus, previews, hover tracking and favicon work near the viewport.
private struct HorizontalTabItem: View {
    // Label, horizontal padding, close button and its gap.
    static let maxWidth: CGFloat = 168 + 20 + 18 + 4
    let row: Browser.HorizontalTabRow
    let selected: Bool
    let selection: Set<UUID>
    let above: Bool
    let tabWidthLimit: CGFloat?
    let recentPages: Bool
    let accountPreviews: Bool
    let onPreviewVisibility: ((UUID, Bool) -> Void)?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(Browser.self) private var browser
    @State var mounted: Bool
    @State private var hovered = false

    private struct Slot: Equatable {
        let frame: CGRect
        let nearby: Bool
    }

    var body: some View {
        let drag = browser.horizontalTabDrag
        HStack(spacing: 0) {
            if mounted || selected || voiceOver {
                controls
                    .modifier(HorizontalTabReordering(rowID: row.id, draggedRows: selection.contains(row.id) ? selection : [row.id]))
            } else {
                // Same title, icon footprint and close-button reservation as the live row.
                label(live: false)
                    .padding(.trailing, 22)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: tabWidthLimit)
                    .frame(height: 30)
            }
        }
        .onGeometryChange(for: Slot.self) { proxy in
            let frame = proxy.frame(in: .global)
            // Preload a full tab beyond either edge, including after a resize.
            let nearby = proxy.bounds(of: .scrollView)?.insetBy(dx: -220, dy: 0)
                .intersects(CGRect(origin: .zero, size: proxy.size)) ?? true
            return Slot(frame: frame, nearby: nearby)
        } action: { slot in
            drag.frames[row.id] = slot.frame
            // Keep an editing popover or the source of an ongoing drag alive.
            if slot.nearby && !mounted { mounted = true }
        }
        .onDisappear {
            drag.frames[row.id] = nil
            if drag.source == row.id { drag.clear(in: browser) }
        }
    }

    private func label(live: Bool) -> some View {
        HStack(spacing: 6) {
            if let split = row.split {
                Image(systemName: split.axis == .stacked ? "rectangle.split.1x2" : "rectangle.split.2x1")
                    .accessibilityLabel("Split View, \(split.tabs.count) panes")
            } else if live { TabIcon(tab: row.tab, size: 16) }
            else { Color.clear.frame(width: 16, height: 16) }
            Text(row.tab.displayTitle).lineLimit(1)
        }
        .frame(minWidth: 56, maxWidth: 168, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var controls: some View {
        let split = row.split
        let tab = row.tab
        let bulkSelected = selection.contains(row.id)
        let highlighted = selection.isEmpty ? selected : bulkSelected
        let closeLabel = split == nil ? "Close " + tab.displayTitle : "Close Split View"
        let drag = browser.horizontalTabDrag
        let preview = split == nil ? MacRecentPageSource.tab(tab, in: browser, recentPagesEnabled: recentPages, accountsEnabled: accountPreviews, includesFavorites: true) : nil
        let suspended = drag.source != nil || drag.draggingFromPanel || browser.editingPinnedPage?.id == tab.id
            || browser.commandBar != nil || browser.sidebarSiteMenu != nil
        return HStack(spacing: 4) {
            Button {
                browser.clickSidebarTab(tab, modifiers: NSApp.currentEvent?.modifierFlags ?? [], horizontal: true, groupedSplit: split != nil)
            } label: {
                label(live: true)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(highlighted ? .isSelected : [])
            .chromeHint((hovered || voiceOver) && preview == nil && !suspended ? tab.hoverAddress : "")
            if hovered || selected || voiceOver {
                Button {
                    if let split { browser.closeSplitRow(split) } else { browser.close(tab) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 18, height: 18).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(closeLabel)
                .chromeIconHint(split == nil ? "Close Tab" : "Close Split View",
                                shortcut: selected && split == nil ? Shortcuts.shared.display(.close) : nil)
            } else {
                // Keep the drag slot and label width unchanged when the close button appears.
                Color.clear.frame(width: 18, height: 18)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: tabWidthLimit)
        .frame(height: 30)
        #if ARK_LAYOUT_BENCHMARK
        .onAppear { drag.rendered.insert(row.id) }
        .onDisappear { drag.rendered.remove(row.id) }
        #endif
        .background {
            if selected && highlighted {
                Capsule().fill(SelectedFill())
                    .overlay { Capsule().strokeBorder(.primary.opacity(0.18), lineWidth: 0.75) }
            } else if bulkSelected {
                Capsule().fill(Color.accentColor.opacity(0.14))
                    .overlay { Capsule().strokeBorder(Color.accentColor.opacity(0.42), lineWidth: 1) }
            } else if hovered { Capsule().fill(.primary.opacity(0.06)) }
        }
        .onHover { hovered = $0 }
        .modifier(MacRecentPagesPreview(
            source: preview, hovered: hovered, suspended: suspended,
            arrowEdge: above ? .bottom : .top,
            onVisibilityChange: { visible in onPreviewVisibility?(tab.id, visible) }
        ))
        .modifier(HorizontalTabMenu(tab: tab, groupRow: split != nil))
    }
}

private struct HorizontalBrowserTabs: View {
    static let height: CGFloat = 42
    @Environment(\.sidebarDropColor) private var dropColor
    let above: Bool
    var onPreviewVisibility: ((UUID, Bool) -> Void)?
    @AppStorage(MacTabPreviewSettings.accountsKey) private var accountPreviews = true
    @AppStorage(MacTabPreviewSettings.recentPagesKey) private var recentPages = true
    @State private var tabWidthLimit: CGFloat?
    @State private var scroll = ScrollPosition()
    @Environment(Browser.self) private var browser

    var body: some View {
        // The sidebar omits favourite-backed Today tabs because they have their own tiles. A
        // horizontal tab bar must still show them, particularly when one is the active page.
        let space = browser.currentSpace
        let rows = browser.horizontalTabRows
        let drag = browser.horizontalTabDrag
        let selectedIDs = browser.selectedSidebarPinIDs.union(browser.selectedSidebarTodayIDs)
        let selectedIndex = browser.currentTab.flatMap { current in rows.firstIndex { $0.contains(current.id) } }
        let selectedRow = selectedIndex.map { rows[$0].id }
        // The scroll view centres the selection. Build its neighbours immediately
        // instead of laying out placeholders and then replacing all of them.
        // Geometry still mounts narrower rows and anything scrolled into view.
        let stride = HorizontalTabItem.maxWidth + HorizontalTabDrag.spacing
        let visible = min(rows.count, Int(ceil((tabWidthLimit ?? 0) / stride)) + 2)
        let start = max(0, min((selectedIndex ?? 0) - visible / 2, rows.count - visible))
        let initialRows = Set(rows[start..<(start + visible)].map(\.id))
        HStack(spacing: 6) {
            if !browser.isFullScreen {
                // A temporary sidebar (for example, New Space) owns the controls while
                // open. Preserve the strip's layout without leaving live buttons under it.
                Group {
                    if browser.isSidebarPeeking { Color.clear }
                    else { WindowButtons() }
                }
                .frame(width: WindowButtons.width, height: 28)
                .padding(.trailing, 10)
                .contentShape(.rect)
                .gesture(WindowDragGesture())
            }
            HorizontalSpacePicker(above: above)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: HorizontalTabDrag.spacing) {
                        ForEach(rows) { row in
                            HorizontalTabItem(row: row, selected: selectedRow == row.id, selection: selectedIDs,
                                              above: above, tabWidthLimit: tabWidthLimit, recentPages: recentPages,
                                              accountPreviews: accountPreviews, onPreviewVisibility: onPreviewVisibility,
                                              mounted: initialRows.contains(row.id))
                                .id(row.id)
                        }
                    }
                    .frame(height: 30)
                    .padding(.trailing, 40)
                }
                .overlay(alignment: .leading) {
                    if let x = drag.panelInsertionX(in: browser) {
                        Capsule().fill(dropColor).frame(width: 2, height: 24)
                            .offset(x: x - 1).allowsHitTesting(false)
                    }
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
            .frame(minWidth: 98, maxWidth: .infinity)
            HorizontalAddressControls(edge: above ? .top : .bottom)
                .layoutPriority(1)
            BackgroundAudioButton(above: above, onPreviewVisibility: onPreviewVisibility)
            SidebarCommandButton(tabBarEdge: above ? .top : .bottom, onPreviewVisibility: onPreviewVisibility)
            Button { browser.showCommandBar(.newTab) } label: { Image(systemName: "plus").frame(width: 26, height: 26).contentShape(.rect) }
                .buttonStyle(.plain)
                .chromeIconHint("New Tab", shortcut: Shortcuts.shared.display(.newTab))
                .accessibilityLabel("New Tab")
        }
        .padding(.trailing, 8)
        .padding(.vertical, 4)
        .padding(.horizontal, PageCard.inset)
        .frame(height: Self.height)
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

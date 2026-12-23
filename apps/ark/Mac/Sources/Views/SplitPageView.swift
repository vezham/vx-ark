import SwiftUI
import BrowserCore
import Suggest

struct SplitPageView: View {
    @Environment(Browser.self) private var browser
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage("ark.home.theme") private var homeTheme = "off"
    @AppStorage("ark.panes.compact") private var compact = false
    @AppStorage("ark.panes.focusedHeaderOnly") private var focusedHeaderOnly = false
    @AppStorage("ark.panes.dividerGrip") private var dividerGrip = true
    private var dividerWidth: CGFloat { compact ? 4 : 8 }

    @GestureState private var drag: DividerDrag?
    let split: TabSplit
    let tabs: [BrowserTab]

    private struct DividerDrag {
        let index: Int
        let delta: CGFloat
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = drag.map { split.layout.resized(at: $0.index, by: $0.delta) } ?? split.layout
            let placement = layout.placement(in: CGRect(origin: .zero, size: geometry.size), gutter: dividerWidth)
            ZStack(alignment: .topLeading) {
                ForEach(tabs) { tab in
                    if let rect = placement.panes[tab.id] {
                        pane(tab)
                            .frame(width: rect.width, height: rect.height)
                            #if DEBUG
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                                if ProcessInfo.processInfo.environment["ARK_PAGE_SPLIT_DRAG_CHECK_ONLY"] == "1" {
                                    SnapshotTour.measuredSplitPanes[tab.id] = frame
                                }
                            }
                            #endif
                            .position(x: rect.midX, y: rect.midY)
                    }
                }
                ForEach(placement.dividers) { item in
                    divider(item)
                        .frame(width: item.rect.width, height: item.rect.height)
                        .position(x: item.rect.midX, y: item.rect.midY)
                }
                // At a resize limit the pointer can cross into a web page while still dragging.
                if let drag, let active = placement.dividers.first(where: { $0.id == drag.index }) {
                    Color.clear
                        .contentShape(Rectangle())
                        .pointerStyle(active.horizontal ? .columnResize : .rowResize)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    private func pane(_ tab: BrowserTab) -> some View {
        let focused = browser.currentTab?.id == tab.id
        return VStack(spacing: 0) {
            if browser.showsPageToolbar && (!focusedHeaderOnly || focused) {
                SitePaneHeader(tab: tab, split: split, focused: focused)
            }
            ZStack(alignment: .top) {
                if tab.url == nil, !tab.isLoading, tab.loadError == nil {
                    VStack(spacing: 10) {
                        EmptySpaceIdentity(space: browser.currentSpace) { browser.focusSplitPane(tab) }
                            .id(browser.currentSpace.id)
                        Button("New Tab") {
                            browser.focusSplitPane(tab)
                            browser.showCommandBar(.editCurrent)
                        }.buttonStyle(.bordered).controlSize(.large)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { if homeTheme != "off" { HomeBackground() } else { EmptySpaceBackground() } }
                    .contentShape(Rectangle())
                    .onTapGesture { browser.focusSplitPane(tab) }
                } else if let site = SiteDetailsPage.site(for: tab.url) {
                    SiteDetailsPage(tab: tab, site: site).id(site)
                } else if PageSourceView.matches(tab.url) {
                    PageSourceView(tab: tab)
                } else if let page = ArkInfoPage(tab.url) {
                    page
                } else if focused, let reader = browser.reader, browser.isReaderShowing {
                    PageHost(view: reader.page.view, focusesPage: browser.commandBar == nil && browser.find == nil)
                } else {
                    DeferredTabPage(tab: tab,
                                    focusesPage: focused && browser.commandBar == nil && browser.find == nil && browser.glance == nil,
                                    onClick: { browser.focusSplitPane(tab) })
                    if let server = RadarStore.shared.server(for: tab.url), !server.isUp {
                        RadarStoppedPage(server: server)
                    } else if let error = tab.loadError {
                        ErrorPage(error: error, handlesReturn: focused, retry: {
                            browser.focusSplitPane(tab)
                            browser.reload()
                        }, goBack: {
                            browser.focusSplitPane(tab)
                            browser.goBack()
                        })
                    } else {
                        ProgressLine(isLoading: tab.isLoading, progress: tab.estimatedProgress)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .simultaneousGesture(TapGesture().onEnded { browser.focusSplitPane(tab) })
        }
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(.rect(cornerRadius: compact ? 4 : PageCard.radius))
        .overlay {
            RoundedRectangle(cornerRadius: compact ? 4 : PageCard.radius)
                .strokeBorder(PaneOutline(focused: focused, isPrivate: browser.currentSpace.isPrivate),
                              lineWidth: focused ? (contrast == .increased ? 3 : 2) : 0.75)
                .allowsHitTesting(false)
        }
    }

    private struct PaneOutline: ShapeStyle {
        let focused: Bool
        let isPrivate: Bool

        func resolve(in environment: EnvironmentValues) -> Color {
            guard focused else { return .primary.opacity(0.10) }
            guard !isPrivate else { return .accentColor }
            // SpaceDropTint already adjusts the first gradient colour or Space hue for the appearance.
            // Reject very pale or very dark accents that blend into the pane surround.
            let accent = environment.sidebarDropColor
            func luminance(_ color: Color) -> Float {
                let rgb = color.resolve(in: environment)
                return 0.2126 * rgb.linearRed + 0.7152 * rgb.linearGreen + 0.0722 * rgb.linearBlue
            }
            let edge = luminance(Color(nsColor: .windowBackgroundColor))
            let ink = luminance(accent)
            return (max(edge, ink) + 0.05) / (min(edge, ink) + 0.05) >= 3 ? accent : .accentColor
        }
    }

    private func divider(_ item: SiteSplitLayout.DividerPlacement) -> some View {
        let horizontal = item.horizontal
        let index = item.id
        return Rectangle()
            .fill(.clear)
            .contentShape(Rectangle())
            .overlay {
                Capsule().fill(.secondary.opacity(dividerGrip ? 0.45 : 0))
                    .frame(width: horizontal ? 2 : 24, height: horizontal ? 24 : 2)
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .updating($drag) { value, state, _ in
                    let distance = horizontal ? value.translation.width : value.translation.height
                    state = DividerDrag(index: index, delta: distance / item.length)
                }
                .onEnded { value in
                    let delta = horizontal ? value.translation.width : value.translation.height
                    browser.resizeSplit(after: index, by: delta / item.length)
                })
            .pointerStyle(horizontal ? .columnResize : .rowResize)
            .accessibilityLabel("Split Divider \(index + 1)")
            .accessibilityValue("\(Int(item.ratio * 100)) percent")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: browser.resizeSplit(after: index, by: 0.05)
                case .decrement: browser.resizeSplit(after: index, by: -0.05)
                @unknown default: break
                }
            }
    }
}

/// Give ViewThatFits the ideal width of the domain *and* the controls.
/// Reserve equal space on both sides so focusing a pane keeps its title centred.
private struct PaneHeaderLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let label = subviews[0].sizeThatFits(.unspecified)
        let actions = subviews[1].sizeThatFits(.unspecified)
        return CGSize(width: proposal.width ?? label.width + 2 * (actions.width + 4),
                      height: proposal.height ?? max(label.height, actions.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let actions = subviews[1].sizeThatFits(.unspecified)
        let inset = actions.width + 4
        let available = max(0, bounds.width - inset)
        let leading = min(inset, max(0, available - subviews[0].sizeThatFits(.unspecified).width))
        subviews[0].place(at: CGPoint(x: bounds.minX + leading, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: available - leading, height: bounds.height))
        subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
    }
}

/// A site and its commands stay together as the layout moves between a column and a strip.
struct SitePaneHeader: View {
    @Environment(Browser.self) private var browser
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("ark.sidebar.position") private var sidebarPosition = "left"
    @AppStorage("ark.interface.glass") private var glassHeaders = true
    @AppStorage(SpacePalette.tintEnabledKey) private var tintedHeaders = true
    @AppStorage("ark.panes.compact") private var compact = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let tab: BrowserTab
    let split: TabSplit?
    let focused: Bool

    var body: some View {
        let developerURL = focused && browser.developerModeForCurrentSite ? browser.currentAddress : nil
        Group {
            if let developerURL {
                developerHeader(developerURL)
            } else if focused {
                ViewThatFits(in: .horizontal) {
                    PaneHeaderLayout {
                        domainButton
                        normalControls(tab)
                    }
                    PaneHeaderLayout {
                        domainButton
                        options(tab, split: split)
                    }
                }
                .buttonStyle(.plain)
            } else {
                domainButton
            }
        }
        .environment(\.chromeHoverDiameter, compact ? 20 : 26)
        .frame(height: compact ? 26 : 34)
        .padding(.horizontal, compact ? 6 : 10)
        .background {
            ZStack {
                if glassHeaders && !reduceTransparency { Rectangle().fill(.regularMaterial) }
                else { Color(nsColor: .textBackgroundColor) }
                if tintedHeaders {
                    let space = browser.currentSpace
                    if !space.isPrivate, let gradient = space.gradient {
                        gradient.surface.opacity(0.12)
                    } else {
                        let surface = SpacePalette.surface(for: space, dark: colorScheme == .dark)
                        Color(nsColor: surface.color).opacity(surface.opacity * 0.55)
                    }
                }
                if developerURL != nil {
                    Canvas { context, size in
                        var stripes = Path()
                        for x in stride(from: -size.height, through: size.width, by: 42) {
                            stripes.move(to: CGPoint(x: x, y: 0))
                            stripes.addLine(to: CGPoint(x: x + size.height, y: size.height))
                        }
                        context.stroke(stripes, with: .color(.primary.opacity(0.045)), lineWidth: 15)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
    }

    private var domainButton: some View {
        Button {
            if focused { browser.showCommandBar(.editCurrent) }
            else { browser.focusSplitPane(tab) }
        } label: {
            let title = Text(verbatim: normalTitle).lineLimit(1).truncationMode(.middle)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    TabIcon(tab: tab, size: 15).frame(width: 15, height: 15)
                        .offset(y: 1).accessibilityHidden(true)
                    title
                    Color.clear.frame(width: 15, height: 1).accessibilityHidden(true)
                }
                title
            }
            .font(.system(size: 13, weight: focused ? .medium : .regular))
            .foregroundStyle(focused ? .primary : .secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(focused ? .isSelected : [])
    }

    private var normalTitle: String {
        if let url = tab.url, let scheme = url.scheme?.lowercased(),
           ["http", "https"].contains(scheme), url.host != nil {
            return URLNormalizer.displayHost(url)
        }
        return tab.displayTitle
    }

    private func developerHeader(_ developerURL: URL) -> some View {
        let horizontal = sidebarPosition == "top" || sidebarPosition == "bottom"
        let title = horizontal ? "Open Site Controls" : "Open Sidebar Site Controls"
        return HStack(spacing: 4) {
            Button(action: browser.openSiteControls) {
                TabIcon(tab: tab, size: 15).frame(width: 18, height: 18).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title).chromeHint(title)
            Button {
                browser.showCommandBar(.editCurrent)
            } label: {
                Text(verbatim: developerURL.absoluteString)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(focused ? .primary : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(focused ? .isSelected : [])
            Button { browser.copyCurrentLink() } label: { actionIcon("link") }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy URL")
                .chromeIconHint("Copy URL", shortcut: Shortcuts.shared.display(.copyLink))
                .contextMenu {
                    Button("Reload Without Cache") { browser.reloadFromOrigin() }
                    Toggle("Disable Cache", isOn: Binding(get: { browser.reloadWithoutCacheForCurrentSite },
                        set: { _ in browser.toggleReloadWithoutCacheForCurrentSite() }))
                }
            Divider().frame(height: 14)
            tool("Capture Window", "macwindow") { browser.captureVisiblePage(markup: true) }
            tool("Capture", "camera") { browser.selectPageArea(markup: true) }
            Divider().frame(height: 14)
            tool("Toggle Console", "terminal") { browser.showWebInspector(.console) }
            tool("Toggle Network Panel", "network") { browser.showWebInspector(.network) }
            tool("Inspect Element", "scope") { browser.showWebInspector(.element) }
            Divider().frame(height: 14)
            SiteMenu(extensionsOnly: true)
            splitDirections(tab)
            if let split { options(tab, split: split) }
        }
    }

    private func normalControls(_ tab: BrowserTab) -> some View {
        HStack(spacing: 2) {
            splitDirections(tab)
            if let split {
                options(tab, split: split)
                Button {
                    browser.removeSplitPane(tab)
                } label: { actionIcon("xmark") }
                .chromeIconHint("Remove from Split View")
                .accessibilityLabel("Remove \(tab.displayTitle) from Split View")
            }
        }.labelStyle(.iconOnly).fixedSize()
    }

    private func splitDirections(_ tab: BrowserTab) -> some View {
        HStack(spacing: 2) {
            SplitPaneButton(tab: tab, axis: .sideBySide).chromeIconHint("Split Right")
            SplitPaneButton(tab: tab, axis: .stacked).chromeIconHint("Split Down")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .fixedSize()
    }

    private func tool(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { actionIcon(icon) }
            .buttonStyle(.plain).chromeIconHint(title).accessibilityLabel(title)
    }

    private func options(_ tab: BrowserTab, split: TabSplit?) -> some View {
        Menu {
            SplitPaneButton(tab: tab, axis: .sideBySide)
            SplitPaneButton(tab: tab, axis: .stacked)
            if let split {
                Divider()
                Button("Expand Current Split") { browser.expandCurrentSplit(tab) }
                let index = split.tabs.firstIndex(of: tab.id) ?? 0
                Button("Move to Previous Position") { browser.moveSplitPane(tab, by: -1) }
                    .disabled(index == 0)
                Button("Move to Next Position") { browser.moveSplitPane(tab, by: 1) }
                    .disabled(index == split.tabs.count - 1)
                Button("Remove from Split View") { browser.removeSplitPane(tab) }
                Button("Close Tab") { browser.close(tab) }
                Divider()
                if split.tabs.count == 2 {
                    Button("Side by Side") { browser.setSplitAxis(.sideBySide) }
                    Button("Stacked") { browser.setSplitAxis(.stacked) }
                }
                Button("Add Split to Favourites", systemImage: "star") { browser.favoriteSplit(split) }
                    .disabled(browser.savedFavoriteSplit(split) == nil || browser.favorites.contains { $0.id == split.favoriteID })
                Button("Equal Panes") { browser.equaliseSplit() }
                let candidates = browser.splitCandidatesForPane(tab)
                if !candidates.isEmpty {
                    Menu("Add Pane") {
                        ForEach(candidates) { other in
                            Button(other.displayTitle) { browser.addToSplit(other, beside: tab) }
                        }
                    }
                }
                Button("Separate Tabs") { browser.separateSplit() }
            }
        } label: { actionIcon("ellipsis") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Split View Options").chromeIconHint("Split View Options")
    }

    private func actionIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 12, weight: .medium))
            .frame(width: 22, height: 24)
            .contentShape(Rectangle())
    }

}

struct SplitPaneButton: View {
    @Environment(Browser.self) private var browser
    let tab: BrowserTab
    let axis: TabSplit.Axis

    var body: some View {
        let title = axis == .sideBySide ? "Split Right" : "Split Down"
        Button {
            browser.addBlankSplitPane(on: axis, beside: tab)
        } label: {
            Label { Text(title) } icon: {
                Image(systemName: axis == .sideBySide ? "rectangle.split.2x1" : "rectangle.split.1x2")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 22, height: 24)
                    .contentShape(.rect)
            }
        }
        .disabled(!browser.canSplitPane(tab, on: axis))
        .accessibilityLabel(title)
    }
}

struct SplitTabPicker: View {
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Split View").font(.headline)
            if !browser.canChooseSplitPartner {
                Text("Open another web tab in this Space to use Split View.")
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(browser.sortedFavorites.filter { $0.split == nil }) { favorite in
                            Button {
                                browser.split(favorite: favorite)
                                dismiss()
                            } label: {
                                Label(favorite.displayName, systemImage: "star")
                                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        ForEach(browser.splitCandidates.filter { $0.favoriteID == nil && browser.activeSplit?.contains($0.id) != true }) { tab in
                            Button {
                                if browser.activeSplit == nil { browser.splitWith(tab) }
                                else { browser.addToSplit(tab) }
                                dismiss()
                            } label: {
                                Label(tab.displayTitle, systemImage: "rectangle.split.2x1")
                                    .lineLimit(1)
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 220)
            }
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(20)
        .frame(width: 380)
    }
}

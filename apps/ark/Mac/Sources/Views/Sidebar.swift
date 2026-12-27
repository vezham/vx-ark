import SwiftUI
import VxUI
import AppKit
import SecurityInterface
import WebKit
import WebKitEngine
import BrowserCore
import BrowserEngine
import Suggest

/// Arc-style sidebar: navigation, address, favourites, then the current space's pinned and today
/// tabs, and the space switcher at the bottom.
@MainActor
struct Sidebar: View {
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(Browser.self) private var browser
    /// Floating over the page (undocked), rather than beside it.
    var isFloating = false
    @AppStorage("ark.bookmarks.bar") private var bookmarksBar = false
    @AppStorage("ark.bookmarks.sidebar") private var bookmarksSidebar = false
    @AppStorage("ark.sidebar.position") private var sidebarPosition = "left"
    @State private var dragging = SidebarDragging()
    @State private var swipe = SidebarSpaceSwipe()

    /// Minimum width that keeps the window controls and four sidebar actions inside the top row.
    static let minimumWidth: CGFloat = 12 + WindowButtons.width + 14 + 4 * 28 + 4 * 2 + 12
    static let maximumWidth: CGFloat = 420
    nonisolated static let defaultWidth: CGFloat = 260

    var body: some View {
        // AppKit retains collapsed columns. Keep the rows through the collapse
        // animation, then let only the floating sidebar observe the library.
        if isFloating || (sidebarPosition != "top" && sidebarPosition != "bottom" &&
                          (browser.isSidebarDocked || browser.isSidebarMoving)) {
            sidebarContent
        }
    }

    @ViewBuilder private var sidebarContent: some View {
        // Read Browser-backed child views before entering the SwiftUI builder closure. This keeps
        // actor-isolated model reads out of the deferred VStack content closure.
        let topRowView = topRow.introArrival(0)
        let agentDrivingPill = AgentDrivingPill().padding(.horizontal, 10)
        let addressPill = AddressPill(showsSiteControls: isFloating || (browser.isSidebarDocked && sidebarPosition != "top" && sidebarPosition != "bottom"))
            .padding(.horizontal, 10)
            .introArrival(1)
        let favorites = FavoritesGrid()
            .padding(.horizontal, 8)
            .introArrival(2)
        let tabs = SpaceTabs().introArrival(3)
        let backgroundAudio = BackgroundAudioList().padding(.horizontal, 10)
        let toolSections = ToolSections()
            .padding(.horizontal, 10)
            .introArrival(4)
        let bottomRowView = bottomRow
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
            .introArrival(5)

        VStack(spacing: 10) {
            topRowView
            if let draft = browser.draftSpace {
                // The collapsed split-view column stays mounted behind the floating sidebar.
                // Only the visible form should claim the editor and Return/Escape shortcuts.
                if isFloating == browser.isSidebarPeeking {
                    SpaceCreationSidebar(browser: browser, draft: draft)
                        .id(draft.id)
                }
            } else {
            agentDrivingPill
            addressPill
            SpaceSwipePages(swipe: swipe) {
                VStack(spacing: 10) {
                    favorites
                    if bookmarksBar && bookmarksSidebar && !browser.isStandaloneWindow && !browser.currentSpace.isPrivate && browser.currentTab?.isPrivate != true {
                        SidebarBookmarkBar(space: browser.currentSpace).padding(.horizontal, 10)
                    }
                    tabs
                }
            }
            backgroundAudio
            if !browser.isPrivateWindow { toolSections }
            bottomRowView
            }
        }
        .background {
            HorizontalSwipeArea(onSwipe: { direction in
                guard browser.draftSpace == nil, dragging.lift == nil else { return }
                browser.selectAdjacentSpace(direction)
            }, onChanged: { translation in
                guard browser.draftSpace == nil, dragging.lift == nil else { return }
                swipe.track(translation, in: browser)
            }, onEnded: { translation, velocity, cancelled in
                swipe.release(translation, velocity: velocity,
                              cancelled: cancelled || browser.draftSpace != nil || dragging.lift != nil, in: browser)
            })
        }
        .onDisappear { swipe.reset() }
        .overlay(alignment: .topLeading) { LiftedTabRow() }
        .coordinateSpace(.named(SidebarDragging.coordinateSpace))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            dragging.originInWindow = frame.origin
            dragging.sidebarBounds = CGRect(origin: .zero, size: frame.size)
        }
        .modifier(SpaceDropTint())
        .environment(dragging)
        .environment(\.sidebarPreviewEdge, sidebarPosition == "right" ? .leading : .trailing)
        #if DEBUG || ARK_LAYOUT_BENCHMARK
        .onAppear { browser.sidebarDragging = dragging }
        #endif
        #if SPIKE
        .onAppear { SidebarDragging.latest = dragging }
        #endif
    }

    /// Mirror the groups on the right, preserving the order within each group.
    private var topRow: some View {
        let closeOnly = (sidebarPosition == "top" || sidebarPosition == "bottom") && browser.draftSpace == nil
        let sidebarHelp = closeOnly ? "Close Sidebar" : (browser.sidebarToggleWillHide ? "Hide Sidebar" : "Lock Sidebar")
        let canGoBack = browser.glance?.page.state.canGoBack ?? (browser.currentTab?.canGoBack == true)
        let canGoForward = browser.glance?.page.state.canGoForward ?? (browser.currentTab?.canGoForward == true)
        let isLoading = browser.glance?.page.state.isLoading ?? (browser.currentTab?.isLoading == true)
        let developer = browser.developerModeForCurrentSite && browser.glance == nil
        let onRight = sidebarPosition == "right"
        let windowButtons = WindowButtons()
            .frame(width: WindowButtons.width, height: 28)
            .padding(onRight ? .leading : .trailing, developer ? 8 : 14)
        let canReload = browser.currentAddress != nil
        let sidebarButton = SidebarIconButton(symbol: sidebarPosition == "right" ? "sidebar.right" : "sidebar.left", help: sidebarHelp, shortcut: closeOnly ? nil : Shortcuts.shared.display(.sidebar)) {
            if closeOnly { browser.closeSidebarOverlay() } else { browser.toggleSidebar() }
        }
        let backButton = historyButton(.back, enabled: canGoBack)
        let forwardButton = historyButton(.forward, enabled: canGoForward)
        let progressButton = HStack(spacing: 0) {
            if isLoading {
                SidebarIconButton(symbol: "xmark", help: "Stop", shortcut: Shortcuts.shared.display(.stop)) { browser.stopLoading() }
            } else {
                SidebarIconButton(symbol: "arrow.clockwise", help: "Reload", shortcut: Shortcuts.shared.display(.reload), enabled: canReload) { browser.reload() }
            }
            if developer {
                Menu {
                    Button("Normal Reload") { browser.reload(useSitePreference: false) }
                    Button("Hard Reload") { browser.reloadFromOrigin() }
                    Button("Empty Cache and Hard Reload") { browser.clearVisibleSiteDataAndReload(cookies: false) }
                        .disabled(!browser.canEmptyVisibleSiteCache)
                    Divider()
                    Toggle("Disable Cache on Reload", isOn: Binding(get: { browser.reloadWithoutCacheForVisiblePage },
                        set: { _ in browser.toggleReloadWithoutCacheForVisiblePage() }))
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                        .frame(width: 14, height: 26).contentShape(.rect)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Reload Options")
                .chromeHint("Reload Options")
            }
        }

        return HStack(spacing: developer ? 0 : 2) {
            if onRight {
                progressButton
            } else {
                if !browser.isFullScreen { windowButtons }
                sidebarButton
                Spacer(minLength: 0)
            }
            backButton
            forwardButton
            if onRight {
                Spacer(minLength: 0)
                sidebarButton
                if !browser.isFullScreen { windowButtons }
            } else {
                progressButton
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A little more room from the window's top and side edges than a title bar gives, like
        // other Mac apps with a sidebar. Floating, the card's 6 pt inset makes up part of it, so the
        // buttons sit in the same place docked or floating.
        .padding(.horizontal, isFloating ? 6 : 12)
        .frame(height: 28)
        .padding(.top, isFloating ? 1 : 7)
        .contentShape(.rect)
        .gesture(WindowDragGesture())
    }

    private func historyButton(_ direction: Browser.HistoryDirection, enabled: Bool) -> some View {
        let back = direction == .back
        return SidebarIconButton(symbol: back ? "chevron.left" : "chevron.right",
                                 help: back ? "Back" : "Forward",
                                 shortcut: Shortcuts.shared.display(back ? .back : .forward),
                                 enabled: enabled) {
            if NSApp.currentEvent?.modifierFlags.contains(.command) == true {
                browser.openHistoryInNewTab(direction)
            } else if back {
                browser.goBack()
            } else {
                browser.goForward()
            }
        }
        .gesture(MiddleClick {
            if enabled { browser.openHistoryInNewTab(direction) }
        })
    }

    private var bottomRow: some View {
        HStack(spacing: 4) {
            if sidebarPosition == "right" { spaceAction } else { SidebarCommandButton() }
            if browser.isStandaloneWindow {
                Spacer(minLength: 0)
            } else {
                SpaceSwitcher()
            }
            if sidebarPosition == "right" { SidebarCommandButton() } else { spaceAction }
        }
        .frame(height: 30)
        .opacity(controlActiveState == .inactive ? 0.55 : 1)
    }

    @ViewBuilder
    private var spaceAction: some View {
        if sidebarPosition == "top" || sidebarPosition == "bottom" {
            addMenu
        } else {
            SidebarIconButton(symbol: SpaceSymbolView.newSpaceIcon, help: "New Space",
                              shortcut: Shortcuts.shared.display(.newSpace),
                              enabled: !browser.currentSpace.isPrivate && !browser.isStandaloneWindow) {
                browser.presentSpaceCreation()
            }
        }
    }

    private var addMenu: some View {
        Menu {
            if !browser.currentSpace.isPrivate && !browser.isStandaloneWindow {
                Button("New Space…", systemImage: SpaceSymbolView.newSpaceIcon) { browser.presentSpaceCreation() }
                Button("New Folder…", systemImage: "folder.badge.plus") { browser.perform(.newFolder) }
                Button("New Easel", systemImage: "rectangle.on.rectangle.angled") {
                    guard let board = browser.library.easels.addBoard() else {
                        browser.showToast("Couldn’t create the Easel")
                        return
                    }
                    browser.library.easels.rememberSelection(board.id)
                    browser.openLibrary("easels")
                }
                Button("New Boost…", systemImage: "paintbrush") { browser.editSiteStyle() }
                    .disabled(browser.editableSiteStyleHost == nil)
            }
            Button("New Split", systemImage: "rectangle.split.2x1") { browser.addBlankSplitPane() }
                .disabled(!browser.canAddSplitPane)
            Button("New Tab", systemImage: "plus.square") { browser.showCommandBar(.newTab) }
            Divider()
            Button("New Private Window", systemImage: "eye.slash") { browser.run(command: "private") }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 28, height: 26)
                .contentShape(.rect)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel("Add")
        .chromeIconHint("Add to Sidebar")
    }
}

/// Newest at the bottom so the controls under the pointer stay put on expansion.
private struct BackgroundAudioList: View {
    @Environment(Browser.self) private var browser
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @FocusState private var focused: Bool
    @State private var hovering = false
    var inPopover = false
    var dismiss: (() -> Void)?

    var body: some View {
        let entries = browser.backgroundAudioTabs
        if let first = entries.first {
            let expanded = inPopover || hovering || focused || voiceOver
            let depth = min(entries.count - 1, 2)
            VStack(spacing: 0) {
                if expanded {
                    let cards = VStack(spacing: 5) {
                        ForEach(entries.reversed(), id: \.tab.id) { entry in
                            card(entry.tab, space: entry.space)
                        }
                    }
                    ViewThatFits(in: .vertical) {
                        cards.fixedSize(horizontal: false, vertical: true)
                        ScrollView {
                            cards
                        }
                        .defaultScrollAnchor(.bottom)
                        .scrollBounceBehavior(.basedOnSize)
                    }
                    .frame(maxHeight: entries.prefix(5).reduce(CGFloat(0)) { $0 + cardHeight(in: $1.space) } + 4 * 5)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    card(first.tab, space: first.space)
                        .background(alignment: .top) {
                            ForEach(0..<depth, id: \.self) { index in
                                let level = CGFloat(index + 1)
                                RoundedRectangle(cornerRadius: 9)
                                    .fill(.thinMaterial)
                                    .frame(height: 28)
                                    .padding(.horizontal, level * 6)
                                    .offset(y: -level * 5)
                            }
                        }
                        .padding(.top, CGFloat(depth) * 5)
                }
            }
            .contentShape(.rect)
            .onHover { hovering = $0 }
            .onDisappear { hovering = false }
            // A playback click must not latch the stack open after the pointer exits.
            .focusable(!inPopover && !hovering, interactions: .activate)
            .focused($focused)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: expanded)
        }
    }

    private func cardHeight(in space: Space) -> CGFloat {
        space.id == browser.currentSpace.id ? 34 : 48
    }

    private func card(_ tab: BrowserTab, space: Space) -> some View {
        HStack(spacing: 6) {
            Button {
                dismiss?()
                browser.select(tab)
            } label: {
                HStack(spacing: 8) {
                    FaviconView(url: tab.url, size: 16, isPrivate: tab.isPrivate || space.isPrivate, globeFallback: true)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tab.displayTitle).lineLimit(1)
                        if space.id != browser.currentSpace.id {
                            Text(space.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if let page = browser.library.existingController(for: tab)?.page, page.supportsBackgroundPlaybackControl {
                let paused = tab.isBackgroundPlaybackPaused
                Button {
                    browser.toggleBackgroundPlayback(tab)
                } label: {
                    Image(systemName: paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 20)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .chromeIconHint(paused ? "Resume Playback" : "Pause Playback")
                .accessibilityLabel(paused ? "Resume Playback" : "Pause Playback")
            }
            TabAudioButton(tab: tab)
        }
        .font(.callout)
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .frame(height: cardHeight(in: space))
        .glassEffect(.regular, in: .rect(cornerRadius: 11))
    }
}

/// Horizontal layouts have no persistent footer. Keep the revealed strip alive while
/// the pointer crosses into the media popover, just like the downloads preview.
struct BackgroundAudioButton: View {
    let above: Bool
    let onPreviewVisibility: ((UUID, Bool) -> Void)?
    @Environment(Browser.self) private var browser
    @State private var id = UUID()
    @State private var hovering = false
    @State private var trigger = PopupAnchor()
    @State private var panel = PopupAnchor()
    @State private var presented = false
    @State private var clicked = false

    var body: some View {
        let count = browser.backgroundAudioTabs.count
        if count > 0 {
            Button {
                clicked = true
                presented = true
            } label: {
                Image(systemName: "waveform").frame(width: 26, height: 26).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Background Audio")
            .accessibilityValue(count == 1 ? "1 tab" : "\(count) tabs")
            .background(MacHoverArea(updateAnchor: { trigger.view = $0 }) { hovering = $0 })
            .task(id: hovering) {
                guard hovering, !presented, NSEvent.pressedMouseButtons == 0 else { return }
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard browser.horizontalTabDrag.source == nil, browser.commandBar == nil else { return }
                presented = true
            }
            .popover(isPresented: $presented, arrowEdge: above ? .bottom : .top) {
                BackgroundAudioList(inPopover: true, dismiss: { presented = false })
                    .padding(10).frame(width: 280)
                    .background(AnchorView(anchor: panel))
            }
            .task(id: presented && !clicked) {
                // AppKit doesn't always send hover events when crossing between windows.
                var outside = 0
                while presented && !clicked {
                    do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
                    guard let button = trigger.view, let window = button.window else { return }
                    let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
                    let point = NSEvent.mouseLocation
                    let overPanel = panel.view?.window?.frame.contains(point) == true
                    outside = anchor.contains(point) || overPanel ? 0 : outside + 1
                    if outside >= 4 || !NSApp.isActive { presented = false }
                }
            }
            .onChange(of: presented) {
                if !presented { clicked = false }
                onPreviewVisibility?(id, presented)
            }
            .onDisappear {
                presented = false
                clicked = false
                hovering = false
                onPreviewVisibility?(id, false)
            }
        }
    }
}

private struct MiddleClick: NSGestureRecognizerRepresentable {
    let action: () -> Void

    func makeNSGestureRecognizer(context: Context) -> NSClickGestureRecognizer {
        let click = NSClickGestureRecognizer()
        click.buttonMask = 1 << 2
        return click
    }

    func handleNSGestureRecognizerAction(_ recognizer: NSClickGestureRecognizer, context: Context) {
        action()
    }
}

/// Small borderless icon button for the sidebar's top and bottom rows.
struct SidebarIconButton: View {
    @Environment(\.controlActiveState) private var controlActiveState
    let symbol: String
    let help: String
    var shortcut: String? = nil
    var enabled = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 26)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? .secondary : .quaternary)
        .opacity(controlActiveState == .inactive ? 0.55 : 1)
        .chromeIconHint(help, shortcut: shortcut)
        .accessibilityLabel(Text(verbatim: help))
        .disabled(!enabled)
    }
}

// MARK: - Extensions

/// A button per extension with a toolbar action. Clicking runs the action; a popup opens under the button.
// MARK: - Address

/// The address opens the command bar. Trailing controls copy the link and open site settings.
struct AddressPill: View {
    let showsSiteControls: Bool
    @Environment(Browser.self) private var browser
    @State private var hovering = false

    @State private var copyFeedbackID: UUID?

    private func copyAddress() {
        browser.copyCurrentLink()
        copyFeedbackID = UUID()
    }

    var body: some View {
        let tab = browser.currentTab
        let zoom = browser.currentZoom
        let address = browser.currentAddress
        let devServer = RadarStore.shared.server(for: address)
        let isEmpty = address == nil
        let isWelcome = Welcome.isWelcome(tab?.url) || LibraryPage.isLibrary(tab?.url)
        HStack(spacing: 8) {
            Button { browser.showCommandBar(.editCurrent) } label: {
                HStack(spacing: 6) {
                    if let address {
                        Text(tab?.url == DownloadsPresentation.tabURL ? "Downloads" : LibraryPage.isLibrary(tab?.url) ? "Library" : isWelcome ? "Welcome to Ark" : browser.activeSplit != nil ? address.absoluteString : devServer?.shortName ?? URLNormalizer.displayHost(address))
                            .lineLimit(1)
                    } else {
                        Image(systemName: "magnifyingglass").accessibilityHidden(true)
                        Text(AddressPrompt.placeholder).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isEmpty ? AddressPrompt.placeholder : "Edit address")
            .accessibilityValue(browser.currentAddress?.absoluteString ?? "")
            .chromeHint(devServer.map { "\($0.details) · localhost:\($0.port)" } ?? AddressPrompt.placeholder,
                        shortcut: Shortcuts.shared.display(.openLocation))
            .contextMenu {
                if let url = browser.currentAddress {
                    Button("Copy Link", action: copyAddress)
                        .keyboardShortcut(Shortcuts.shared.shortcut(.copyLink))
                    if let tab = browser.currentTab, let link = browser.sidebarLink(tab) {
                        PageShareMenu(urls: [link])
                    }
                    if ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                        Divider()
                        Button("Capture…", systemImage: "viewfinder") { browser.selectPageArea(markup: true) }
                        Button("Capture Full Page", systemImage: "doc.viewfinder") { browser.copyFullPageImage(markup: true) }
                    }
                }
            }
            if browser.currentAddress != nil, !isWelcome {
                Button(action: copyAddress) {
                    Image(systemName: copyFeedbackID == nil ? "link" : "checkmark")
                        .frame(width: 18, height: 18)
                        .contentShape(.rect)
                }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Copy Link")
                    .accessibilityValue(copyFeedbackID == nil ? "" : "Copied")
                    .chromeIconHint("Copy Link", shortcut: Shortcuts.shared.display(.copyLink))
                    .transition(.opacity)
            }
            if !isEmpty, abs(zoom - PageZoom.defaultFactor) > 0.01 {
                Button("\(Int((zoom * 100).rounded()))%") { browser.zoom(0) }
                    .buttonStyle(.plain)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .chromeIconHint("Actual Size", shortcut: "⌘0")
            }
            if !isEmpty && showsSiteControls { SiteMenu() }
        }
        .font(.system(size: 13))
        .foregroundStyle(isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(.primary.opacity(hovering ? 0.09 : 0.06), in: .rect(cornerRadius: 9, style: .continuous))
        .contentShape(.rect)
        .task(id: copyFeedbackID) {
            guard let id = copyFeedbackID else { return }
            try? await Task.sleep(for: .milliseconds(1200))
            if !Task.isCancelled, copyFeedbackID == id { copyFeedbackID = nil }
        }
        .onChange(of: address) { copyFeedbackID = nil }
        .onChange(of: tab?.id) { copyFeedbackID = nil }
        .onHover { h in withAnimation(Motion.snappy) { hovering = h } }
    }
}

/// A view an extension's popup can be anchored to, for SwiftUI controls that have no NSView of their own.
@MainActor final class PopupAnchor {
    weak var view: NSView?
}

private struct AnchorView: NSViewRepresentable {
    let anchor: PopupAnchor
    func makeNSView(context: Context) -> NSView { let v = NSView(); anchor.view = v; return v }
    func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
}

extension Browser {
    /// Runs an extension's toolbar action on the current page; its popup opens at `anchor`.
    func runExtension(_ ext: EngineExtension, anchor: NSView?) {
        engine.performAction(extensionID: ext.id, for: currentController?.page, anchor: anchor)
    }
}

/// The address pill and horizontal tab bar share the active page's controls.
struct SiteMenu: View {
    var extensionsOnly = false
    var tabBarEdge: Edge?
    @AppStorage("ark.darkPages") private var darkPagesEnabled = false
    @Environment(Browser.self) private var browser
    @State private var anchor = PopupAnchor()
    @State private var extensionsPresented = false
    private var ownsMenu: Bool {
        tabBarEdge == nil ? browser.sidebarMenuPresented : browser.sidebarSiteMenu == .horizontalSiteControls
    }
    private var presentation: Binding<Bool> {
        if extensionsOnly { return $extensionsPresented }
        return Binding(
            get: { ownsMenu },
            set: { presented in
                if presented { browser.sidebarSiteMenu = tabBarEdge == nil ? .siteControls : .horizontalSiteControls }
                else if ownsMenu { browser.sidebarSiteMenu = nil }
            }
        )
    }
    private var showingOnlyExtensions: Bool { extensionsOnly || browser.sidebarSiteMenu == .extensions }

    private var siteURL: URL? {
        guard let url = browser.currentTab?.url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.host() != nil else { return nil }
        return url
    }

    var body: some View {
        let size: CGFloat = tabBarEdge == nil ? 18 : 26
        let title = extensionsOnly ? "Extensions Menu" : "Site Control Center"
        Button {
            presentation.wrappedValue.toggle()
        } label: {
            Image(systemName: extensionsOnly ? "puzzlepiece.extension" : "slider.horizontal.3")
                .frame(width: size, height: size)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background {
            if tabBarEdge != nil && ownsMenu { Circle().fill(.primary.opacity(0.09)) }
        }
        .background(AnchorView(anchor: anchor))
        .accessibilityLabel(title)
        .chromeIconHint(tabBarEdge == nil ? title : "Site Controls")
        .popover(isPresented: presentation, arrowEdge: tabBarEdge == .bottom ? .top : .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                if !showingOnlyExtensions, let url = siteURL {
                    pageActions(url)
                }
                extensionsSection
                if !showingOnlyExtensions, let url = siteURL, let host = url.host()?.lowercased() {
                    siteSettings(url, host: host)
                    Divider()
                    connectionFooter(url, host: host)
                } else if !showingOnlyExtensions {
                    Text("Settings").font(.subheadline.weight(.semibold))
                    settingRow("Developer Mode", icon: "hammer.fill", value: "Requires a website", isOn: nil) {}
                    settingRow("Auto PiP", spokenName: "Automatic Picture-in-Picture", icon: "gearshape.fill", value: "Requires a website", isOn: nil) {}
                    settingRow("Reader", icon: "text.justify.left", value: "Unavailable on this page", isOn: nil) {}
                    Divider()
                    Button("Privacy Settings…") { afterDismiss { browser.library.openSettings(pane: "privacy") } }
                }
            }
            .padding(10).frame(width: 240)
            .toggleStyle(.switch).controlSize(.small)
            .buttonStyle(.borderless)
            .onExitCommand(perform: tabBarEdge == nil ? nil : { presentation.wrappedValue = false })
        }
        .onChange(of: browser.currentTab?.id) { presentation.wrappedValue = false }
        .onChange(of: siteURL) { presentation.wrappedValue = false }
    }

    @ViewBuilder private func pageActions(_ url: URL) -> some View {
        HStack(spacing: 6) {
            let link = browser.currentTab.flatMap(browser.sidebarLink) ?? browser.settings.cleanedLinkForSharing(url)
            Menu {
                PageShareDestinations(links: [link])
            } label: {
                Image(systemName: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 30)
                    .background(.quaternary, in: .rect(cornerRadius: 6))
            }
            .menuIndicator(.hidden)
            .menuStyle(.borderlessButton)
            .disabled(!SpaceLinkArchive.Link.isSafeWebURL(link))
            .accessibilityLabel("Share").chromeHint("Share this page")
            if browser.editableSiteStyleHost != nil {
                actionButton("Edit Boosts", icon: "paintbrush") { browser.editSiteStyle() }
            }
            actionButton("Capture a portion of this page", icon: "camera") { browser.selectPageArea(markup: true) }
            actionButton("Capture the full page", icon: "doc.viewfinder") { browser.copyFullPageImage(markup: true) }
            if let tab = browser.currentTab, browser.activeSplit == nil, browser.canOpenInSplit(tab) {
                actionButton("Split Right", icon: "rectangle.split.2x1") { browser.addBlankSplitPane(on: .sideBySide, beside: tab) }
                actionButton("Split Down", icon: "rectangle.split.1x2") { browser.addBlankSplitPane(on: .stacked, beside: tab) }
            }
        }
    }

    @ViewBuilder private var extensionsSection: some View {
        Text("Extensions").font(.subheadline.weight(.semibold))
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 42), spacing: 6)], alignment: .leading, spacing: 6) {
            let pinned = browser.library.pinnedExtensions
            let pinnedIDs = Set(pinned.map(\.id))
            ForEach(pinned + browser.library.actionExtensions.filter { !pinnedIDs.contains($0.id) }, id: \.id) { ext in
                let state = browser.library.actionState(ext, for: browser.currentController?.page)
                Button { afterDismiss { browser.runExtension(ext, anchor: anchor.view) } } label: {
                    ExtensionIconImage(ext: ext, state: state)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background(.quaternary, in: .rect(cornerRadius: 6))
                }
                .disabled(state?.isEnabled == false)
                .accessibilityLabel(title(ext, state)).chromeHint(title(ext, state))
            }
            actionButton("Add Extension", icon: "plus") { browser.openLibrary("add-extension") }
                .disabled(browser.isPrivateWindow)
        }
    }

    @ViewBuilder private func siteSettings(_ url: URL, host: String) -> some View {
        Text("Settings").font(.subheadline.weight(.semibold))
        settingRow("Developer Mode", icon: "hammer.fill", value: browser.developerModeForCurrentSite ? "On" : "Off", isOn: browser.developerModeForCurrentSite) {
            browser.toggleDeveloperModeForCurrentSite()
        }
        if url.scheme?.lowercased() == "https", browser.currentTab?.isPrivate == false {
            let disabled = browser.settings.automaticPiPDisabledHosts.contains(host)
            settingRow("Auto PiP", spokenName: "Automatic Picture-in-Picture", icon: "gearshape.fill", value: disabled ? "Blocked" : "Allowed", isOn: !disabled) {
                if disabled { browser.settings.automaticPiPDisabledHosts.remove(host) }
                else { browser.settings.automaticPiPDisabledHosts.insert(host) }
            }
        }
        if let tab = browser.currentTab {
            ReaderSetting(tab: tab, url: url)
                .id(tab.id)
                .id(url)
        }
        if darkPagesEnabled, let page = browser.currentController?.page as? WebKitPage {
            let choice = page.state.darkPageChoice
            let allowed = choice != false
            settingRow("Dark Pages", icon: "moon.fill", value: choice.map { $0 ? "Always Darken" : "Keep Site Appearance" } ?? "Automatic", isOn: allowed) {
                page.setDarkPageChoice(allowed ? false : nil)
            }
        }
    }

    private func connectionFooter(_ url: URL, host: String) -> some View {
        HStack {
            if let trust = displayedTrust(for: url) {
                Button {
                    guard let window = browser.nsWindow else { return }
                    afterDismiss {
                        SFCertificatePanel.shared().beginSheet(for: window, modalDelegate: nil,
                            didEnd: nil, contextInfo: nil, trust: trust, showGroup: true)
                    }
                } label: { Label("Secure", systemImage: "lock.fill") }
                .chromeHint("View the certificate for this connection")
            } else if url.scheme?.lowercased() == "http" {
                Label("Insecure", systemImage: "lock.slash.fill")
                    .fontWeight(.semibold)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(.quaternary, in: .rect(cornerRadius: 6))
                    .chromeHint("This connection uses unencrypted HTTP.")
            } else {
                Text("Certificate unavailable")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 2) {
                footerButton("Clear Cache", icon: "eraser") { clearSiteData(host: host, cookies: false) }
                footerButton("Clear Cookies", icon: "circle.hexagongrid.fill") { clearSiteData(host: host, cookies: true) }
            }
            .disabled(!(browser.currentController?.page.view is WKWebView))
            footerButton("Site Settings", icon: "gearshape") {
                afterDismiss { browser.openSiteSettings(for: url) }
            }
        }
    }

    private func footerButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(width: 24, height: 26)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .chromeIconHint(title)
    }

    private func actionButton(_ label: String, icon: String, perform: @escaping @MainActor () -> Void) -> some View {
        Button { afterDismiss(perform) } label: {
            Image(systemName: icon).frame(maxWidth: .infinity, minHeight: 28)
                .background(.quaternary, in: .rect(cornerRadius: 6))
        }
        .accessibilityLabel(label).chromeHint(label)
    }

    private func afterDismiss(_ action: @escaping @MainActor () -> Void) {
        presentation.wrappedValue = false
        DispatchQueue.main.async(execute: action)
    }

    private func displayedTrust(for url: URL) -> SecTrust? {
        guard url.scheme?.lowercased() == "https", browser.currentTab?.loadError == nil,
              let page = browser.currentController?.page, !page.state.isLoading,
              let web = page.view as? WKWebView, let loaded = web.url,
              loaded.scheme?.lowercased() == "https", loaded.host()?.lowercased() == url.host()?.lowercased(),
              (loaded.port ?? 443) == (url.port ?? 443) else { return nil }
        return web.serverTrust
    }

    private func clearSiteData(host: String, cookies: Bool) {
        guard let web = browser.currentController?.page.view as? WKWebView else { return }
        let store = web.configuration.websiteDataStore
        presentation.wrappedValue = false
        Task { await SiteDetailsPage.clearData(in: store, host: host, cookies: cookies) }
    }

    /// "Fill with 1Password" for a password manager, the extension's name otherwise, with its badge.
    private func title(_ ext: EngineExtension, _ state: EngineActionState?) -> String {
        let managers = ["1password", "bitwarden", "lastpass", "dashlane", "proton pass", "keeper", "nordpass", "roboform", "enpass"]
        let name = state.map(\.label).flatMap { $0.isEmpty ? nil : $0 } ?? ext.name
        let base = managers.contains { ext.name.lowercased().contains($0) } ? "Fill with \(name)" : name
        guard let badge = state?.badgeText, !badge.isEmpty else { return base }
        return "\(base) (\(badge))"
    }
}

/// An extension's icon for this page: its action's current icon, or its own.
private struct ExtensionIconImage: View {
    let ext: EngineExtension
    let state: EngineActionState?

    var body: some View {
        if let icon = state?.icon ?? ext.icon {
            Image(decorative: icon, scale: CGFloat(icon.width) / 16)
                .resizable()
                .interpolation(.high)
                .frame(width: 16, height: 16)
        } else {
            Image(systemName: "puzzlepiece.extension")
        }
    }
}

// MARK: - Favourites

/// Favourites, shared by every space: a grid of site icons, like Arc's top row.
struct FavoritesGrid: View {
    static let tileHeight: CGFloat = 47
    @Environment(Browser.self) private var browser
    @Environment(SidebarDragging.self) private var dragging
    private let columns = [GridItem(.adaptive(minimum: 72, maximum: 100), spacing: 8)]


    @GestureState private var holdingFavorite = false

    // Keep the recognizer on the stationary grid while its tiles move between slots.
    private var reorderGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(SidebarDragging.coordinateSpace))
            .updating($holdingFavorite) { _, held, _ in held = true }
            .onChanged { value in
                guard let favorite = draggedFavorite(at: value.startLocation) else { return }
                dragging.changed(favorite, from: value.startLocation, to: value.location, in: browser.currentSpace, browser: browser)
            }
            .onEnded { value in
                guard let lift = dragging.lift, lift.isFavourite,
                      let favorite = browser.favorites.first(where: { $0.id == lift.tabID }) else {
                    dragging.cancelFavoriteDrag()
                    return
                }
                dragging.changed(favorite, from: value.startLocation, to: value.location, in: browser.currentSpace, browser: browser)
                dragging.ended(favorite, in: browser.currentSpace, browser: browser, droppedOnPage: true)
            }
    }

    private func draggedFavorite(at start: CGPoint) -> Favorite? {
        if let lift = dragging.lift {
            return lift.isFavourite ? browser.favorites.first { $0.id == lift.tabID } : nil
        }
        return browser.favorites.first { dragging.tileFrames[$0.id]?.contains(start) == true }
    }

    enum GridEntry: Identifiable, Equatable {
        case favorite(Favorite)
        /// A tab about to become a favourite: its id, address and title.
        case pending(UUID)
        var id: String {
            switch self {
            case .favorite(let f): "fav:\(f.id)"
            case .pending(let id): "tab:\(id)"
            }
        }
    }

    /// A tab dragged from the list, shown where it would join the favourites.
    private var liftedEntries: [GridEntry]? {
        guard case .favourite(let i)? = dragging.target, let lift = dragging.lift,
              let tab = browser.currentSpace.allTabs.first(where: { $0.id == lift.tabID }), tab.url != nil else { return nil }
        // Keep the first-favourite drop zone mounted until the drop commits. Replacing it
        // with a pending tile removes its measured frame while the pointer is still over it.
        guard !browser.favorites.isEmpty else { return nil }
        var entries = browser.sortedFavorites.map(GridEntry.favorite)
        entries.insert(.pending(tab.id), at: min(i, entries.count))
        return entries
    }

    /// While a tab that could be a favourite is dragged and there are none yet: somewhere to drop it.
    private var showsDropZone: Bool {
        guard let lift = dragging.lift, browser.favorites.isEmpty,
              let tab = browser.currentSpace.allTabs.first(where: { $0.id == lift.tabID }) else { return false }
        return dragging.canFavourite(tab, browser: browser)
    }

    /// A favourite being dragged: it stays in the grid as an empty gap, which moves to where it
    /// would land while it's over the grid. (Its tile carries the drag, so it never leaves.)
    private var liftedFavouriteEntries: [GridEntry]? {
        guard let lift = dragging.lift, lift.isFavourite,
              let fav = browser.favorites.first(where: { $0.id == lift.tabID }) else { return nil }
        var entries = browser.sortedFavorites.filter { $0.id != fav.id }.map(GridEntry.favorite)
        let at = if case .favourite(let i)? = dragging.target { i } else { lift.origin.index }
        entries.insert(.favorite(fav), at: min(at, entries.count))
        return entries
    }

    var body: some View {
        let entries = liftedFavouriteEntries ?? liftedEntries ?? browser.sortedFavorites.map(GridEntry.favorite)
        if showsDropZone, entries.isEmpty {
            Color.clear
                .frame(height: FavoritesGrid.tileHeight)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDragging.coordinateSpace)) } action: {
                    dragging.favouritesFrame = $0
                }
                .accessibilityHidden(true)
        } else if !entries.isEmpty {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(entries) { entry in
                    Group {
                        switch entry {
                        case .favorite(let fav):
                            FavoriteTile(favorite: fav, isLifted: dragging.isLiftedFavourite(fav.id))
                        case .pending:
                            Color.clear.frame(height: FavoritesGrid.tileHeight).accessibilityHidden(true)
                        }
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDragging.coordinateSpace)) } action: { r in
                        if case .favorite(let fav) = entry { dragging.tileFrames[fav.id] = r }
                    }
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDragging.coordinateSpace)) } action: {
                dragging.favouritesFrame = $0
            }
            .simultaneousGesture(reorderGesture)
            .onChange(of: holdingFavorite) { _, held in
                if !held {
                    dragging.cancelledUntilRelease = false
                    dragging.cancelFavoriteDrag()
                }
            }
            .onDisappear {
                dragging.favouritesFrame = .zero
                dragging.cancelFavoriteDrag()
            }
        } else {
            // Measure the future drop zone before the drag begins, so a quick drag can
            // still resolve its destination before the visible zone has been laid out.
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 0)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDragging.coordinateSpace)) } action: { frame in
                    dragging.emptyFavouriteFrame = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: FavoritesGrid.tileHeight)
                }
        }
    }

}

struct FavoriteTile: View {
    @Environment(Browser.self) private var browser
    let favorite: Favorite
    /// Being dragged to a new spot: drawn as the empty slot it will drop back into.
    var isLifted = false
    @State private var hovering = false
    @AppStorage(MacTabPreviewSettings.recentPagesKey) private var recentPages = true
    @State private var renaming = false
    @State private var editingAddress = false
    @State private var editingIcon = false
    @Environment(SidebarDragging.self) private var dragging

    /// Showing its own tab (even after the site redirected elsewhere), or a tab on the same address.
    private var isCurrent: Bool {
        if let selectedSplit = browser.activeSplit?.favoriteID { return selectedSplit == favorite.id }
        guard favorite.split == nil, let tab = browser.currentTab else { return false }
        return browser.matchingTab(for: favorite, in: [tab]) != nil
    }

    /// This favourite's tab is in a call (whichever space it's open in).
    private var call: TabCall? {
        browser.library.livePageTabs.first {
            $0.favoriteID == favorite.id && $0.call != nil && browser.space(containing: $0) != nil
        }?.call
    }

    private var audioTab: BrowserTab? {
        guard !browser.currentSpace.isPrivate else { return nil }
        return browser.library.livePageTabs.first {
            guard $0.favoriteID == favorite.id, $0.isPlayingAudio || $0.isAudioMuted,
                  let owner = browser.space(containing: $0) else { return false }
            return owner.websiteProfileID == browser.currentSpace.websiteProfileID
        }
    }

    private var unreadCount: String? {
        let space = browser.currentSpace
        guard !space.isPrivate, space.id != Preferences.agentSpaceID, favorite.split == nil,
              let favoriteHost = favorite.url.host()?.lowercased(),
              browser.library.livePageTabs.contains(where: {
                  !$0.isPrivate && $0.title.contains("(") && $0.url?.host()?.lowercased() == favoriteHost
              }),
              let tab = browser.matchingTab(for: favorite, in: space.allTabs.filter(browser.lists)),
              tab.hasLiveMacPage, !tab.isPrivate,
              let host = tab.url?.host()?.lowercased(), host == favoriteHost else { return nil }
        return TabRow.unreadCount(title: tab.title, host: host)
    }

    var body: some View {
        let unread = unreadCount
        let call = self.call
        let name = favorite.siteName
        FavoriteIcon(url: favorite.url, name: name, customIcon: favorite.customIcon ?? (favorite.split == nil ? nil : "symbol:rectangle.split.2x1"))
            .overlay(alignment: .topTrailing) {
                if let call {
                    CallBadge(call: call, compact: true)
                        .offset(x: 6, y: -6)
                        .transition(.scale.combined(with: .opacity))
                } else if let unread {
                    TabUnreadBadge(count: unread).offset(x: 6, y: -5)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let audioTab { TabAudioButton(tab: audioTab).offset(x: 4, y: 4) }
            }
            .frame(maxWidth: .infinity, minHeight: FavoritesGrid.tileHeight)
            .background(isCurrent ? AnyShapeStyle(SelectedFill()) : AnyShapeStyle(.primary.opacity(hovering ? 0.09 : 0.05)),
                        in: .rect(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(isCurrent ? 0.08 : 0), radius: 2, y: 1)
            .opacity(isLifted ? 0 : 1)
            .contentShape(.rect)
            .onTapGesture { browser.clickSidebarFavorite(favorite, modifiers: NSApp.currentEvent?.modifierFlags ?? []) }
            // A tap gesture alone gives VoiceOver nothing to press.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(call == nil ? name : "\(name), in a call")
            .accessibilityValue(Text(call == nil ? unread.map { "\($0) unread" } ?? "" : ""))
            .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { browser.open(favorite) }
            .onHover { hovering = $0 }
            .modifier(MacRecentPagesPreview(source: favorite.split == nil ? MacRecentPageSource(
                id: favorite.id, url: favorite.url, kind: .favorite, recentPagesEnabled: recentPages
            ) : nil, hovered: hovering, suspended: renaming || editingAddress || editingIcon || dragging.lift != nil,
               fallbackHelp: name))
            .contextMenu {
                if let saved = favorite.split {
                    Button("Open Saved Split", systemImage: "rectangle.split.2x1") { browser.open(favorite) }
                    Button("Duplicate Saved Split", systemImage: "plus.square.on.square") {
                        browser.openFavoriteSplit(favorite, saved: saved, asCopy: true)
                    }
                    let urls = saved.layout.urls.map(browser.settings.cleanedLinkForSharing)
                    Button("Copy Links", systemImage: "link") { browser.copyLinks(urls) }
                    PageShareMenu(urls: urls, isSplit: true)
                } else {
                    Button("Copy Link") {
                        browser.copyLink(favorite.url)
                    }
                    .keyboardShortcut(Shortcuts.shared.shortcut(.copyLink))
                    PageShareMenu(urls: [browser.settings.cleanedLinkForSharing(favorite.url)])
                }
                Divider()
                Button("Change Icon…", systemImage: "face.smiling") { editingIcon = true }
                Button("Rename…", systemImage: "pencil") {
                    renaming = true
                }
                if favorite.split == nil {
                    if let audioTab {
                        Button(audioTab.isAudioMuted ? "Unmute" : "Mute",
                               systemImage: audioTab.isAudioMuted ? "speaker.wave.2" : "speaker.slash") {
                            browser.library.setAudioMuted(!audioTab.isAudioMuted, for: audioTab)
                        }
                        .disabled(!browser.library.canChangeAudioMute(for: audioTab))
                    } else {
                        Button("Mute", systemImage: "speaker.slash") {}.disabled(true)
                    }
                    Menu("Edit Pinned Page", systemImage: "pin") {
                        let currentURL = browser.currentSpace.today.first(where: { $0.favoriteID == favorite.id && browser.lists($0) })?.url
                        Button("Replace Pinned URL with Current") {
                            if let url = currentURL {
                                browser.library.updateFavoriteAddress(favorite.id, address: url.absoluteString,
                                                                      profileID: browser.currentSpace.websiteProfileID)
                            }
                        }
                        .disabled(currentURL.map {
                            $0 == favorite.url || !browser.library.canUpdateFavoriteAddress(
                                favorite.id, address: $0.absoluteString, profileID: browser.currentSpace.websiteProfileID)
                        } ?? true)
                        Button("Edit…") { editingAddress = true }
                    }
                    Divider()
                    Button("Open in Split View", systemImage: "rectangle.split.2x1") { browser.split(favorite: favorite) }
                        .disabled(!browser.canSplit(favorite: favorite))
                    Button("Duplicate", systemImage: "plus.square.on.square") {
                        let tab = browser.currentSpace.today.first { $0.favoriteID == favorite.id && browser.lists($0) }
                        browser.newTab(url: tab?.url ?? favorite.url, in: browser.currentSpace, source: .bookmark)
                    }
                }
                Menu("Move to") {
                    Picker("Profile", selection: Binding<UUID?>(
                        get: { browser.currentSpace.websiteProfileID },
                        set: { destination in
                            browser.library.moveFavorite(favorite.id, from: browser.currentSpace.websiteProfileID, to: destination)
                        }
                    )) {
                        Text("Default").tag(nil as UUID?)
                            .disabled(favorite.split == nil && browser.currentSpace.websiteProfileID != nil && browser.library.isFavorite(favorite.url, profileID: nil))
                        ForEach(browser.settings.websiteProfiles) { profile in
                            Text(profile.name).tag(Optional(profile.id))
                                .disabled(favorite.split == nil && profile.id != browser.currentSpace.websiteProfileID && browser.library.isFavorite(favorite.url, profileID: profile.id))
                        }
                    }
                    .pickerStyle(.menu)
                }
                if favorite.split == nil {
                    Menu("More") {
                        Button("Open in New Tab", systemImage: "plus.square.on.square") {
                            browser.newTab(url: favorite.url, in: browser.currentSpace, source: .bookmark)
                        }
                        PreviewLinkButton(url: favorite.url)
                        if let tab = browser.currentSpace.today.first(where: { $0.favoriteID == favorite.id && browser.lists($0) }) {
                            Button("Close Tab", systemImage: "xmark") { browser.close(tab) }
                        }
                    }
                }
                Divider()
                Button("Remove Favourite", systemImage: "star.slash", role: .destructive) {
                    withAnimation(Motion.snappy) { browser.removeFavorite(favorite) }
                }
            }
            .sheet(isPresented: $renaming) {
                FavoriteRenameSheet(favorite: favorite, profileID: browser.currentSpace.websiteProfileID)
                    .environment(browser)
            }
            .sheet(isPresented: $editingAddress) {
                FavoriteAddressSheet(favorite: favorite, profileID: browser.currentSpace.websiteProfileID)
                    .environment(browser)
            }
            .popover(isPresented: $editingIcon) {
                SidebarIconPicker(current: favorite.customIcon, resetLabel: favorite.split == nil ? "Use Website Icon" : "Use Split Icon") { icon in
                    browser.library.setFavoriteIcon(favorite.id, icon: icon, profileID: browser.currentSpace.websiteProfileID)
                    editingIcon = false
                }
            }
    }
}


private struct FavoriteAddressSheet: View {
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    let favorite: Favorite
    let profileID: UUID?
    @State private var address: String
    @State private var invalid = false

    init(favorite: Favorite, profileID: UUID?) {
        self.favorite = favorite
        self.profileID = profileID
        _address = State(initialValue: favorite.url.absoluteString)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit Pinned Page").font(.headline)
            TextField("Address", text: $address).focused($focused)
            if invalid { Text("Enter a valid web address that is not already a favorite.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 400)
        .onAppear { focused = true }
        .onSubmit(save)
    }

    private func save() {
        guard browser.library.updateFavoriteAddress(favorite.id, address: address, profileID: profileID) else {
            invalid = true
            return
        }
        dismiss()
    }
}

private struct FavoriteRenameSheet: View {
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    let favorite: Favorite
    let profileID: UUID?
    @State private var name: String

    init(favorite: Favorite, profileID: UUID?) {
        self.favorite = favorite
        self.profileID = profileID
        _name = State(initialValue: favorite.customName ?? favorite.displayName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Rename Favorite").font(.headline)
            TextField("Name", text: $name).focused($focused)
            Text("Leave the name empty to use the site address.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 360)
        .onAppear { focused = true }
        .onSubmit(save)
    }

    private func save() {
        browser.library.renameFavorite(favorite.id, to: name, profileID: profileID)
        dismiss()
    }
}

// MARK: - Space switcher

struct SpaceSwitcher: View {
    @Environment(\.sidebarDropColor) private var dropColor
    @Environment(\.controlActiveState) private var activeState
    @AppStorage(Preferences.spacesOnCommandKey) private var spacesOnCommand = false
    @Environment(Browser.self) private var browser
    @Environment(SidebarDragging.self) private var dragging
    /// The space whose theme popover is open, from its right-click menu.
    @State private var theming: UUID?
    @State private var hintReady = false
    @State private var hintMonitor: Any?

    private static let iconLimit = 5
    private nonisolated static let slot: CGFloat = 24

    private struct Reorder {
        let id: UUID
        let from: Int
        let last: Int
        let grabOffset: CGFloat
        var pointer: CGPoint
        var destination: Int?
        var offset: CGFloat = 0

        func shift(at index: Int) -> CGFloat {
            if index == from { return offset }
            guard let destination else { return 0 }
            if from < index && index <= destination { return -SpaceSwitcher.slot }
            if destination <= index && index < from { return SpaceSwitcher.slot }
            return 0
        }
    }

    @GestureState private var held = false
    @State private var reorder: Reorder?
    @State private var scroll = ScrollPosition()
    @State private var strip = CGRect.zero
    private var settle: Animation? {
        if Motion.instant { return nil }
        return Motion.reduced ? .easeOut(duration: 0.12) : .smooth(duration: 0.18)
    }

    // Measure the stationary row, never the moving symbols. A small dead band keeps
    // the gap from oscillating when the pointer hovers between two slots.
    private func track(_ drag: inout Reorder, at point: CGPoint) {
        drag.pointer = point
        let viewport = dragging.spaceSwitcherFrame
        guard viewport.insetBy(dx: -6, dy: -14).contains(point) else {
            drag.destination = nil
            drag.offset = 0
            return
        }
        let radius = (Self.slot - 2) / 2
        let first = strip.minX + radius
        let center = min(max(point.x - drag.grabOffset, viewport.minX + radius), viewport.maxX - radius)
        let x = min(max(center - first, 0), CGFloat(drag.last) * Self.slot)
        drag.offset = x - CGFloat(drag.from) * Self.slot
        let current = drag.destination ?? drag.from
        drag.destination = abs(x - CGFloat(current) * Self.slot) <= Self.slot / 2 + 2
            ? current : Int((x / Self.slot).rounded())
    }

    private func drag(_ space: Space, at index: Int, through last: Int) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(SidebarDragging.coordinateSpace))
            .updating($held) { _, state, _ in state = true }
            .onChanged { value in
                guard !space.isPrivate, activeState != .inactive, let frame = dragging.spaceFrames[space.id] else { return }
                var drag = reorder ?? Reorder(id: space.id, from: index, last: last,
                    grabOffset: value.startLocation.x - frame.midX, pointer: value.location)
                track(&drag, at: value.location)
                reorder = drag
            }
            .onEnded { value in
                guard var drag = reorder, drag.id == space.id else { return }
                let spaces = browser.shownSpaces
                track(&drag, at: value.location)
                withAnimation(settle) {
                    if let to = drag.destination, to != drag.from, spaces.indices.contains(to) {
                        browser.library.moveSpace(drag.id, to: spaces[to].id)
                    }
                    reorder = nil
                }
            }
    }

    // Continue scrolling while the pointer rests at an edge of an overflowing row.
    private func scrollWhileDragging() async {
        while !Task.isCancelled, let drag = reorder, strip.width > dragging.spaceSwitcherFrame.width {
            let viewport = dragging.spaceSwitcherFrame
            if drag.destination != nil {
                let x = drag.pointer.x
                let speed = max(0, x - viewport.maxX + 18) - max(0, viewport.minX + 18 - x)
                let current = viewport.minX - strip.minX
                let next = min(max(current + speed * 0.25, 0), strip.width - viewport.width)
                if abs(next - current) >= 0.5 { scroll.scrollTo(x: next) }
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    private func clearHint() {
        hintReady = false
        if let hintMonitor { NSEvent.removeMonitor(hintMonitor); self.hintMonitor = nil }
    }

    var body: some View {
        let spaces = browser.shownSpaces
        let canPreview = dragging.hoveredSpaceID != nil && !held && dragging.lift == nil && theming == nil
        ScrollView(.horizontal) {
            icons(spaces)
                .scrollTargetLayout()
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDragging.coordinateSpace)) } action: { rect in
                    strip = rect
                    if var drag = reorder {
                        let point = drag.pointer
                        track(&drag, at: point)
                        reorder = drag
                    }
                }
        }
        .scrollPosition($scroll)
        .task(id: reorder?.id) { await scrollWhileDragging() }
        .scrollIndicators(.never, axes: .horizontal)
        .defaultScrollAnchor(.center, for: .alignment)
        .onChange(of: browser.selectedSpaceID, initial: true) { _, id in
            // Only scroll far enough to reveal an offscreen selection.
            scroll.scrollTo(id: id)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDragging.coordinateSpace)) } action: {
            dragging.spaceSwitcherFrame = $0
        }
        .onChange(of: activeState) {
            if activeState == .inactive { dragging.trackSpaceSwitcher(at: nil); reorder = nil }
        }
        .onChange(of: spaces.map(\.id)) { reorder = nil }
        .onScrollPhaseChange { _, phase in if phase != .idle { dragging.trackSpaceSwitcher(at: nil) } }
        .task(id: canPreview) {
            clearHint()
            guard canPreview else { return }
            let tracker = dragging
            hintMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel,
                .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak tracker] event in
                tracker?.trackSpaceSwitcher(at: nil)
                return event
            }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            hintReady = true
        }
        .overlay(alignment: .topLeading) {
            if canPreview, hintReady, let space = spaces.first(where: { $0.id == dragging.hoveredSpaceID }),
               let frame = dragging.spaceFrames[space.id] {
                hint(for: space, in: spaces, frame: frame)
            }
        }
        .onDisappear { clearHint(); dragging.trackSpaceSwitcher(at: nil); reorder = nil }
    }

    private func hint(for space: Space, in spaces: [Space], frame: CGRect) -> some View {
        let viewport = dragging.spaceSwitcherFrame
        let center = frame.midX - viewport.minX
        let shortcut = Shortcuts.shared.keys(for: .space(space.id), in: spaces).first?.display
        return VxTooltipLabel(space.name, shortcut: shortcut)
            .lineLimit(1)
            .visualEffect { effect, geometry in
                let size = geometry.size
                return effect.offset(x: max(0, min(center - size.width / 2, viewport.width - size.width)),
                                     y: -size.height - 5)
            }
    }

    private func icons(_ spaces: [Space]) -> some View {
        let hoveredID = dragging.hoveredSpaceID
        let showAllIcons = spaces.count <= Self.iconLimit || dragging.lift != nil
        let last = spaces.lastIndex(where: { !$0.isPrivate }) ?? 0
        let reduced = Motion.reduced
        let slide = settle
        return HStack(spacing: 2) {
            ForEach(Array(spaces.enumerated()), id: \.element.id) { i, s in
                let selected = s.id == browser.selectedSpaceID
                let lifted = reorder?.id == s.id
                let highlighted = selected || hoveredID == s.id || lifted
                let showIcon = showAllIcons || highlighted
                let shortcut = Shortcuts.shared.keys(for: .space(s.id), in: spaces).first?.display
                Button { browser.selectSpace(s) } label: {
                    ZStack {
                        Circle().frame(width: 4, height: 4).opacity(showIcon ? 0 : 0.28)
                        SpaceSymbolView(s.symbol)
                            .font(.system(size: 12))
                            .opacity(highlighted ? 1 : showIcon ? 0.45 : 0)
                    }
                    .frame(width: Self.slot - 2, height: 22)
                    .contentShape(.rect)
                    .animation(reduced ? nil : .easeOut(duration: 0.14), value: showIcon)
                    .scaleEffect(lifted && !reduced ? 1.14 : 1)
                    .shadow(color: .black.opacity(lifted ? 0.22 : 0), radius: 2, y: 1)
                    .animation(slide, value: lifted)
                    // Keep the button and its measured slot still. Only neighbours ease aside.
                    .offset(x: reorder?.shift(at: i) ?? 0)
                    .animation(lifted && reorder?.destination != nil ? nil : slide, value: reorder?.destination)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .contentShape(.rect)
                .overlay {
                    if dragging.target == .space(s.id) {
                        SpaceSymbolView(s.symbol)
                            .font(.system(size: 12))
                            .foregroundStyle(dropColor)
                            .frame(width: 26, height: 26)
                            .background(dropColor.opacity(0.14), in: .circle)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .animation(Motion.bouncy, value: dragging.target == .space(s.id))
                .accessibilityLabel(s.name)
                .accessibilityHint(Text(verbatim: shortcut ?? ""))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .zIndex(lifted ? 1 : 0)
                .highPriorityGesture(drag(s, at: i, through: last))
                .id(s.id)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDragging.coordinateSpace)) } action: {
                    dragging.spaceFrames[s.id] = $0
                }
                .onDisappear {
                    dragging.spaceFrames[s.id] = nil
                    if hoveredID == s.id { dragging.trackSpaceSwitcher(at: nil) }
                }
                .popover(isPresented: Binding(get: { theming == s.id }, set: { if !$0 { theming = nil } }), arrowEdge: .bottom) {
                    SpaceThemeEditor(space: s) { browser.scheduleSave() }
                }
                .contextMenu {
                    if s.isPrivate {
                        Button("Close Private Tabs", systemImage: "xmark", role: .destructive) {
                            withAnimation(Motion.spring) { browser.closePrivateSpace() }
                        }
                    } else {
                        // After the menu has closed, so the popover has somewhere to anchor.
                        Button("Colour and Appearance…", systemImage: "paintpalette") {
                            DispatchQueue.main.async { theming = s.id }
                        }
                        Button("Edit Spaces…", systemImage: "pencil") { browser.library.openSettings(pane: "spaces") }
                        if browser.regularSpaces.count > 1 {
                            Button("Delete \(s.name)", systemImage: "trash", role: .destructive) {
                                browser.spacePendingDeletion = s
                            }
                        }
                    }
                }
            }
        }
        .contentShape(.rect)
        .onContinuousHover(coordinateSpace: .named(SidebarDragging.coordinateSpace)) { phase in
            if case .active(let point) = phase, activeState != .inactive, !held {
                dragging.trackSpaceSwitcher(at: point)
            } else {
                dragging.trackSpaceSwitcher(at: nil)
            }
        }
        .onChange(of: held) { _, isHeld in
            if isHeld { dragging.trackSpaceSwitcher(at: nil) }
            else if reorder != nil { withAnimation(settle) { reorder = nil } }
        }
        .animation(Motion.snappy, value: browser.selectedSpaceID)
    }
}

// MARK: - Tool sections

/// Cards tools put under the tabs (Radar's dev servers, say). Each one starts collapsed to a status
/// line, opens with a click, and right-click removes it. The order is the user's.
struct ToolSections: View {
    @Environment(Browser.self) private var browser
    /// Cards start collapsed; these are the ones opened. Saved.
    @AppStorage("expandedToolSections") private var expandedRaw = ""

    private var expanded: Set<String> { Set(expandedRaw.split(separator: ",").map(String.init)) }

    var body: some View {
        // A tool with nothing to show (Radar with no servers running) hides its card.
        let tools = browser.library.workbench.sidebarTools.filter { !($0.sidebarIsEmpty?() ?? false) }
        if !tools.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(tools) { tool in
                    ToolCard(tool: tool, isExpanded: expanded.contains(tool.id)) { toggle(tool.id) }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Motion.spring, value: tools.map(\.id))
            .animation(Motion.snappy, value: expandedRaw)
        }
    }

    private func toggle(_ id: String) {
        var set = expanded
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
        expandedRaw = set.sorted().joined(separator: ",")
    }
}

/// A sidebar tool as a card: its name and a status line while collapsed, its full section when open.
/// Every tool gets the same card, so plugins' sections sit with Ark's own.
private struct ToolCard: View {
    @Environment(Browser.self) private var browser
    let tool: Tool
    let isExpanded: Bool
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 7) {
                    Image(systemName: tool.symbol).font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary).frame(width: 14)
                    Text(tool.title).font(.system(size: 12, weight: .semibold))
                    if tool.stage == .preview { PreviewBadge() }
                    Spacer(minLength: 4)
                    if !isExpanded, let summary = tool.sidebarSummary {
                        summary().transition(.opacity)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, 10)
                .frame(height: 34)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .chromeHint(isExpanded ? "Collapse \(tool.title)" : "Show \(tool.title)")
            .contextMenu {
                if tool.panel != nil { Button("Open in Panel") { browser.showPanel(tool.id) } }
                Button("Remove from Sidebar") { browser.library.workbench.toggleSidebar(tool.id) }
            }
            if isExpanded, let view = tool.sidebar {
                view()
                    .padding(.horizontal, 4)
                    .padding(.bottom, 6)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(.primary.opacity(hovering && !isExpanded ? 0.07 : 0.05), in: .rect(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.06)))
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .onHover { h in withAnimation(Motion.snappy) { hovering = h } }
    }
}

private struct ReaderSetting: View {
    @Environment(Browser.self) private var browser
    let tab: BrowserTab
    let url: URL
    @State private var article: ReaderArticle?
    @State private var checking = true

    var body: some View {
        let active = browser.isReaderShowing
        let enabled = active || (!tab.isLoading && article != nil)
        let value = active ? "On" : enabled ? "Off" : checking || tab.isLoading ? "Checking…" : "Unavailable on this page"
        settingRow("Reader", icon: "text.justify.left", value: value, isOn: enabled ? active : nil) {
            if active { browser.closeReader() }
            else if let article { browser.openReader(article, for: tab) }
        }
        .task(id: tab.isLoading) {
            checking = true
            article = nil
            guard !tab.isLoading else { return }
            let extracted = browser.isReaderShowing ? browser.reader?.article : await browser.readerArticle(for: tab, at: url)
            guard !Task.isCancelled else { return }
            article = extracted
            checking = false
        }
    }
}

private func settingRow(_ name: String, spokenName: String? = nil, icon: String, value: String, isOn: Bool?, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(.primary.opacity(isOn == true ? 0.95 : 0.34))
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).fontWeight(.medium).lineLimit(1)
                Text(value).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }.contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityRepresentation {
        Toggle(spokenName ?? name, isOn: Binding(get: { isOn == true }, set: { _ in action() }))
            .toggleStyle(.switch)
            .accessibilityValue(value)
    }
    .disabled(isOn == nil)
}

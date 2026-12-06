import SwiftUI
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
    @Environment(Browser.self) private var browser
    /// Floating over the page (undocked), rather than beside it.
    var isFloating = false
    @AppStorage(Preferences.alwaysShowDownloadsKey) private var alwaysShowDownloads = true
    @AppStorage("ark.bookmarks.bar") private var bookmarksBar = false
    @AppStorage("ark.bookmarks.sidebar") private var bookmarksSidebar = false
    @AppStorage("ark.sidebar.position") private var sidebarPosition = "left"
    @State private var dragging = SidebarDragging()

    @State private var newFolderSpaceID: UUID?

    /// Minimum width that keeps the window controls and four sidebar actions inside the top row.
    static let minimumWidth: CGFloat = 12 + WindowButtons.width + 4 * 28 + 4 * 2 + 12

    var body: some View {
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
        let tabs = SpaceTabs(newFolderSpaceID: $newFolderSpaceID).introArrival(3)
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
                SpaceCreationSidebar(browser: browser, draft: draft)
                    .id(draft.id)
            } else {
            agentDrivingPill
            addressPill
            favorites
            if bookmarksBar && bookmarksSidebar && !browser.currentSpace.isPrivate && browser.currentTab?.isPrivate != true {
                SidebarBookmarkBar().padding(.horizontal, 10)
            }
            tabs
            backgroundAudio
            if !browser.isPrivateWindow { toolSections }
            bottomRowView
            }
        }
        .background { SpaceSwipeArea { browser.selectAdjacentSpace($0) } }
        .overlay(alignment: .topLeading) { LiftedTabRow() }
        .coordinateSpace(.named(SidebarDragging.coordinateSpace))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            dragging.originInWindow = frame.origin
            dragging.sidebarBounds = CGRect(origin: .zero, size: frame.size)
        }
        .modifier(SpaceDropTint())
        .environment(dragging)
        .environment(\.sidebarPreviewEdge, sidebarPosition == "right" ? .leading : .trailing)
        #if DEBUG
        .onAppear { browser.sidebarDragging = dragging }
        #endif
        #if SPIKE
        .onAppear { SidebarDragging.latest = dragging }
        #endif
    }

    /// Place the sidebar toggle at the window edge and navigation beside the page.
    private var topRow: some View {
        let isFullScreen = browser.isFullScreen
        let horizontal = sidebarPosition == "top" || sidebarPosition == "bottom"
        let sidebarHelp = horizontal ? "Close Sidebar" : (browser.isSidebarDocked ? "Hide Sidebar" : "Keep Sidebar Open")
        let canGoBack = browser.currentTab?.canGoBack == true
        let canGoForward = browser.currentTab?.canGoForward == true
        let isLoading = browser.currentTab?.isLoading == true
        let canReload = browser.currentAddress != nil
        let windowButtons = WindowButtons(isFullScreen: isFullScreen)
            .frame(width: WindowButtons.width, height: 28)
        let sidebarButton = SidebarIconButton(symbol: sidebarPosition == "right" ? "sidebar.right" : "sidebar.left", help: sidebarHelp, shortcut: horizontal ? nil : Shortcuts.shared.display(.sidebar)) {
            if horizontal { browser.isSidebarPeeking = false } else { browser.toggleSidebar() }
        }
        let backButton = SidebarIconButton(symbol: "chevron.left", help: "Back", shortcut: Shortcuts.shared.display(.back), enabled: canGoBack) { browser.goBack() }
        let forwardButton = SidebarIconButton(symbol: "chevron.right", help: "Forward", shortcut: Shortcuts.shared.display(.forward), enabled: canGoForward) { browser.goForward() }
        let progressButton = isLoading
            ? SidebarIconButton(symbol: "xmark", help: "Stop", shortcut: Shortcuts.shared.display(.stop)) { browser.stopLoading() }
            : SidebarIconButton(symbol: "arrow.clockwise", help: "Reload", shortcut: Shortcuts.shared.display(.reload), enabled: canReload) { browser.reload() }

        return HStack(spacing: 2) {
            // The window's buttons are part of the sidebar, so they come and go with it, docked or
            // floating. In full screen they're here too, as well as dropping down with the menu bar.
            if sidebarPosition != "right" {
                windowButtons
                sidebarButton
                Spacer(minLength: 0)
            } else {
                progressButton
            }
            backButton
            forwardButton
            if sidebarPosition == "right" {
                Spacer(minLength: 0)
                sidebarButton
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

    private var bottomRow: some View {
        HStack(spacing: 4) {
            if sidebarPosition == "right" { addMenu } else { downloadsButton }
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    SpaceSwitcher(scrollTo: { proxy.scrollTo($0, anchor: .center) })
                }
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(.center, for: .alignment)
                .onChange(of: browser.selectedSpaceID, initial: true) { _, id in
                    proxy.scrollTo(id, anchor: .center)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDragging.coordinateSpace)) } action: {
                    dragging.spaceSwitcherFrame = $0
                }
            }
            if sidebarPosition == "right" { downloadsButton } else { addMenu }
        }
        .frame(height: 30)
    }

    private var showsDownloadsButton: Bool {
        alwaysShowDownloads || browser.isShowingDownloads || browser.downloads.contains { $0.status == .running }
    }

    @ViewBuilder private var downloadsButton: some View {
        if showsDownloadsButton {
            DownloadsButton()
        }
    }

    private var addMenu: some View {
        Menu {
            if !browser.currentSpace.isPrivate {
                Button("New Space…", systemImage: "plus.rectangle.on.rectangle") { browser.presentCreation(.space) }
                Button("New Folder…", systemImage: "folder.badge.plus") { newFolderSpaceID = browser.currentSpace.id }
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
            if !browser.currentSpace.isPrivate {
                Button("New Profile…", systemImage: "person.crop.circle.badge.plus") { browser.presentCreation(.profile) }
            }
            Button("New Private Window", systemImage: "eye.slash") { browser.run(command: "private") }
            if !showsDownloadsButton {
                Divider()
                SidebarLibraryCommands()
            }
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

/// Sounding tabs outside the visible page, including tabs in other Spaces.
private struct BackgroundAudioList: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        let entries = browser.backgroundAudioTabs
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("Playing in other tabs")
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(entries, id: \.tab.id) { entry in
                            HStack(spacing: 4) {
                                Button { browser.select(entry.tab) } label: {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(entry.tab.displayTitle).lineLimit(1)
                                        Text(entry.space.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if let page = browser.library.existingController(for: entry.tab)?.page,
                                   page.supportsBackgroundPlaybackControl {
                                    Button {
                                        page.setBackgroundPlaybackPaused(!entry.tab.isBackgroundPlaybackPaused)
                                    } label: {
                                        Image(systemName: entry.tab.isBackgroundPlaybackPaused ? "play.fill" : "pause.fill")
                                            .font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 20)
                                    }
                                    .buttonStyle(.plain)
                                    .chromeIconHint(entry.tab.isBackgroundPlaybackPaused ? "Resume Playback" : "Pause Playback")
                                    .accessibilityLabel(entry.tab.isBackgroundPlaybackPaused ? "Resume Playback" : "Pause Playback")
                                }
                                TabAudioButton(tab: entry.tab)
                            }
                            .font(.callout)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                        }
                    }
                }
                .frame(maxHeight: 130)
                .scrollIndicators(.automatic)
            }
        }
    }
}

/// Small borderless icon button for the sidebar's top and bottom rows.
struct SidebarIconButton: View {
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
        let isEmpty = address == nil
        let isWelcome = Welcome.isWelcome(tab?.url) || LibraryPage.isLibrary(tab?.url)
        HStack(spacing: 8) {
            Button { browser.showCommandBar(.editCurrent) } label: {
                HStack(spacing: 6) {
                    if let address {
                        let devServer = RadarStore.shared.server(for: address)
                        Text(tab?.url == DownloadsPresentation.tabURL ? "Downloads" : LibraryPage.isLibrary(tab?.url) ? "Library" : isWelcome ? "Welcome to Ark" : browser.activeSplit != nil ? address.absoluteString : devServer?.shortName ?? URLNormalizer.displayHost(address))
                            .lineLimit(1)
                            .help(devServer.map { Text(verbatim: "\($0.details) · localhost:\($0.port)") } ?? Text(verbatim: ""))
                    } else {
                        Image(systemName: "magnifyingglass").accessibilityHidden(true)
                        Text("Search or Enter URL…").lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isEmpty ? "Search or Enter URL…" : "Edit address")
            .accessibilityValue(browser.currentAddress?.absoluteString ?? "")
            .help(Shortcuts.shared.help("Search or enter address", .openLocation))
            .contextMenu {
                if let url = browser.currentAddress {
                    Button("Copy URL", systemImage: "link", action: copyAddress)
                    ShareLink(item: url) { Label("Share…", systemImage: "square.and.arrow.up") }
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

/// Opens the active page’s controls from the address pill.
struct SiteMenu: View {
    var extensionsOnly = false
    @AppStorage("ark.darkPages") private var darkPagesEnabled = false
    @Environment(Browser.self) private var browser
    @State private var anchor = PopupAnchor()
    @State private var extensionsPresented = false
    private var presentation: Binding<Bool> {
        if extensionsOnly { return $extensionsPresented }
        @Bindable var window = browser
        return $window.isSidebarSiteMenuPresented
    }

    private var siteURL: URL? {
        guard let url = browser.currentTab?.url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.host() != nil else { return nil }
        return url
    }

    var body: some View {
        Button { presentation.wrappedValue.toggle() } label: {
            Image(systemName: extensionsOnly ? "puzzlepiece.extension" : "slider.horizontal.3")
                .frame(width: 18, height: 18)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(AnchorView(anchor: anchor))
        .accessibilityLabel(extensionsOnly ? "Extensions Menu" : "Site Control Center")
        .chromeIconHint(extensionsOnly ? "Extensions Menu" : "Site Control Center")
        .popover(isPresented: presentation, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                if !extensionsOnly, let url = siteURL {
                    pageActions(url)
                }
                extensionsSection
                if !extensionsOnly, let url = siteURL, let host = url.host()?.lowercased() {
                    siteSettings(url, host: host)
                    Divider()
                    connectionFooter(url, host: host)
                } else if !extensionsOnly {
                    Text("Settings").font(.subheadline.weight(.semibold))
                    settingRow("Developer Mode", icon: "hammer.fill", value: "Requires a website", isOn: nil) {}
                    settingRow("Auto PiP", spokenName: "Automatic Picture-in-Picture", icon: "gearshape.fill", value: "Requires a website", isOn: nil) {}
                    settingRow("Reader", icon: "text.justify.left", value: "Unavailable on this page", isOn: nil) {}
                    Divider()
                    Button("All Site Settings…") { afterDismiss { browser.library.openSettings(pane: "privacy") } }
                }
            }
            .padding(10).frame(width: 240)
            .toggleStyle(.switch).controlSize(.small)
            .buttonStyle(.borderless)
        }
        .onChange(of: browser.currentTab?.id) { presentation.wrappedValue = false }
        .onChange(of: siteURL) { presentation.wrappedValue = false }
    }

    @ViewBuilder private func pageActions(_ url: URL) -> some View {
        HStack(spacing: 6) {
            ShareLink(item: browser.settings.cleanedLinkForSharing(url)) {
                Image(systemName: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 30)
                    .background(.quaternary, in: .rect(cornerRadius: 6))
            }.accessibilityLabel("Share").chromeIconHint("Share this page", showsHoverCircle: false)
            if browser.editableSiteStyleHost != nil {
                actionButton("Edit Boosts", icon: "paintbrush") { browser.editSiteStyle() }
            }
            actionButton("Capture a portion of this page", icon: "camera") { browser.selectPageArea(markup: true) }
            actionButton("Capture the full page", icon: "doc.viewfinder") { browser.copyFullPageImage(markup: true) }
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
                .accessibilityLabel(title(ext, state)).chromeIconHint(title(ext, state), showsHoverCircle: false)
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
                .help("View the certificate for this connection")
            } else if url.scheme?.lowercased() == "http" {
                Label("Insecure", systemImage: "lock.slash.fill")
                    .fontWeight(.semibold)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(.quaternary, in: .rect(cornerRadius: 6))
                    .help("This connection uses unencrypted HTTP.")
            } else {
                Text("Certificate unavailable")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu { moreSettings(host: host) } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("More Site Settings").chromeIconHint("More Site Settings")
        }
    }

    private func actionButton(_ label: String, icon: String, perform: @escaping @MainActor () -> Void) -> some View {
        Button { afterDismiss(perform) } label: {
            Image(systemName: icon).frame(maxWidth: .infinity, minHeight: 28)
                .background(.quaternary, in: .rect(cornerRadius: 6))
        }
        .accessibilityLabel(label).chromeIconHint(label, showsHoverCircle: false)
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

    @ViewBuilder private func moreSettings(host: String) -> some View {
        Button("Clear Cache") { clearSiteData(host: host, cookies: false) }
        Button("Clear Cookies") { clearSiteData(host: host, cookies: true) }
        Divider()
        Menu("Manage Boosts…") {
            Button("Edit Site Boost…") { afterDismiss { browser.editSiteStyle() } }
            Button("Import Boost…") { afterDismiss { browser.importSiteStyle() } }
            Button("Export Site Boost…") { afterDismiss { browser.exportSiteStyle(for: host) } }
        }
            .disabled(browser.editableSiteStyleHost == nil)
        Button("New Boost…") { afterDismiss { browser.editSiteStyle() } }
            .disabled(browser.editableSiteStyleHost == nil)
        Divider()
        Button("Manage Extensions…") { afterDismiss { browser.openLibrary() } }.disabled(browser.isPrivateWindow)
        Button("Add Extension…") { afterDismiss { browser.openLibrary("add-extension") } }.disabled(browser.isPrivateWindow)
        Divider()
        Menu("All Site Settings…") {
            additionalSiteSettings(host: host)
            Divider()
            Button("Privacy Settings…") { afterDismiss { browser.library.openSettings(pane: "privacy") } }
        }
    }

    @ViewBuilder private func additionalSiteSettings(host: String) -> some View {
        Menu("Zoom · \(Int((browser.currentZoom * 100).rounded()))%") {
            Button("Zoom In") { browser.zoom(1) }
            Button("Zoom Out") { browser.zoom(-1) }
            Button(PageZoom.resetTitle) { browser.zoom(0) }
        }
        if browser.settings.blockContent {
            checkedAction("Block Ads and Trackers", selected: !browser.blockingDisabledForCurrentSite) {
                browser.toggleBlockingForCurrentSite()
            }
        }
        let permission = mediaPermission(host)
        Menu("Camera and Microphone · \(permission.title)") {
            if permission == .mixed { Text("Mixed").disabled(true) }
            ForEach(SiteMediaPermission.choices, id: \.self) { choice in
                checkedAction(choice.title, selected: permission == choice) { setMediaPermission(host, choice.value) }
            }
        }
        let isPrivate = browser.currentTab?.isPrivate == true
        let answers = TabController.openAppAnswers(browser.library.sitePermissions(for: host, isPrivate: isPrivate))
        ForEach(answers.keys.sorted(), id: \.self) { scheme in
            Menu("Open in \(TabController.appName(forScheme: scheme))") {
                let choices: [(label: String, value: Bool?)] = [("Ask", nil), ("Always Open", true), ("Don’t Open", false)]
                ForEach(choices, id: \.label) { choice in
                    checkedAction(choice.label, selected: answers[scheme] == choice.value) {
                        TabController.setOpenAppAnswer(choice.value, in: browser.library, host: host, scheme: scheme, isPrivate: isPrivate)
                    }
                }
            }
        }
    }

    private func clearSiteData(host: String, cookies: Bool) {
        guard let web = browser.currentController?.page.view as? WKWebView else { return }
        let store = web.configuration.websiteDataStore
        presentation.wrappedValue = false
        Task {
            if cookies {
                let jar = store.httpCookieStore
                for cookie in await jar.allCookies() {
                    let domain = cookie.domain.lowercased()
                    if host == domain || (domain.hasPrefix(".") && (host == String(domain.dropFirst()) || host.hasSuffix(domain))) {
                        await jar.deleteCookie(cookie)
                    }
                }
            } else {
                let types: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache]
                let records = await store.dataRecords(ofTypes: types).filter {
                    let domain = $0.displayName.lowercased()
                    return host == domain || host.hasSuffix("." + domain)
                }
                await store.removeData(ofTypes: types, for: records)
            }
        }
    }

    private func checkedAction(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if selected { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
        .accessibilityValue(selected ? "Selected" : "")
    }

    /// "Fill with 1Password" for a password manager, the extension's name otherwise, with its badge.
    private func title(_ ext: EngineExtension, _ state: EngineActionState?) -> String {
        let managers = ["1password", "bitwarden", "lastpass", "dashlane", "proton pass", "keeper", "nordpass", "roboform", "enpass"]
        let name = state.map(\.label).flatMap { $0.isEmpty ? nil : $0 } ?? ext.name
        let base = managers.contains { ext.name.lowercased().contains($0) } ? "Fill with \(name)" : name
        guard let badge = state?.badgeText, !badge.isEmpty else { return base }
        return "\(base) (\(badge))"
    }

    /// Saved answers for camera and microphone on this site: nil means Ark asks.
    private func mediaPermission(_ host: String) -> SiteMediaPermission {
        let isPrivate = browser.currentTab?.isPrivate == true
        let saved = browser.library.sitePermissions(for: host, isPrivate: isPrivate)
        return SiteMediaPermission(saved: saved)
    }

    private func setMediaPermission(_ host: String, _ value: Bool?) {
        let isPrivate = browser.currentTab?.isPrivate == true
        for p in [EnginePermission.camera, .microphone, .cameraAndMicrophone] {
            browser.library.setSitePermission(p.rawValue, value, for: host, isPrivate: isPrivate)
        }
    }
}

enum SiteMediaPermission: Hashable {
    case ask, allow, block, mixed

    static let choices: [Self] = [.ask, .allow, .block]

    init(saved: [String: Bool]) {
        let values = [EnginePermission.camera, .microphone, .cameraAndMicrophone].map { saved[$0.rawValue] }
        if values.allSatisfy({ $0 == nil }) { self = .ask }
        else if values.allSatisfy({ $0 == true }) { self = .allow }
        else if values.allSatisfy({ $0 == false }) { self = .block }
        else { self = .mixed }
    }

    var title: String {
        switch self {
        case .ask: "Ask"
        case .allow: "Allow"
        case .block: "Block"
        case .mixed: "Mixed"
        }
    }

    var value: Bool? {
        switch self {
        case .allow: true
        case .block: false
        case .ask, .mixed: nil
        }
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
                if !held { dragging.cancelFavoriteDrag() }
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
        browser.library.allTabs.first { $0.favoriteID == favorite.id && $0.call != nil }?.call
    }

    private var audioTab: BrowserTab? {
        guard !browser.currentSpace.isPrivate else { return nil }
        return browser.library.allTabs.first {
            $0.favoriteID == favorite.id && ($0.isPlayingAudio || $0.isAudioMuted)
                && browser.library.space(containing: $0)?.websiteProfileID == browser.currentSpace.websiteProfileID
        }
    }

    private var unreadCount: String? {
        let space = browser.currentSpace
        guard !space.isPrivate, space.id != Preferences.agentSpaceID, favorite.split == nil,
              let tab = browser.matchingTab(for: favorite, in: space.allTabs.filter(browser.lists)),
              tab.hasLiveMacPage, !tab.isPrivate,
              let host = tab.url?.host()?.lowercased(), host == favorite.url.host()?.lowercased() else { return nil }
        return TabRow.unreadCount(title: tab.title, host: host)
    }

    var body: some View {
        let unread = unreadCount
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
                    ShareLink(item: urls.map(\.absoluteString).joined(separator: "\n")) {
                        Label("Share Split View…", systemImage: "square.and.arrow.up")
                    }
                } else {
                    Button("Copy Link", systemImage: "link") {
                        browser.copyLink(favorite.url)
                    }
                    ShareLink(item: favorite.url) { Label("Share…", systemImage: "square.and.arrow.up") }
                }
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
                Divider()
                if favorite.split == nil {
                    Button("Open in New Tab", systemImage: "plus.square.on.square") {
                        browser.newTab(url: favorite.url, in: browser.currentSpace, source: .bookmark)
                    }
                    PreviewLinkButton(url: favorite.url)
                    if let tab = browser.currentSpace.today.first(where: { $0.favoriteID == favorite.id && browser.lists($0) }) {
                        Button("Close Tab", systemImage: "xmark") { browser.close(tab) }
                    }
                }
                Divider()
                Button("Remove from Favourites", systemImage: "star.slash", role: .destructive) {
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
    @AppStorage(Preferences.spacesOnCommandKey) private var spacesOnCommand = false
    @Environment(Browser.self) private var browser
    @Environment(SidebarDragging.self) private var dragging
    /// The space whose theme popover is open, from its right-click menu.
    @State private var theming: UUID?

    let scrollTo: (UUID) -> Void
    @GestureState private var held: UUID?
    @State private var source: UUID?
    @State private var destination: UUID?
    @State private var offset: CGFloat = 0
    @State private var grabOffset: CGFloat = 0

    private func clearDrag() {
        source = nil
        destination = nil
        offset = 0
    }

    private func drag(_ space: Space) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(SidebarDragging.coordinateSpace))
            .updating($held) { _, state, _ in state = space.id }
            .onChanged { value in
                guard !space.isPrivate else { return }
                if source == nil {
                    source = space.id
                    grabOffset = value.startLocation.x - (dragging.spaceFrames[space.id]?.midX ?? value.startLocation.x)
                }
                let viewport = dragging.spaceSwitcherFrame
                let point = value.location
                offset = dragging.spaceFrames[space.id].map { point.x - $0.midX - grabOffset } ?? value.translation.width
                guard viewport.insetBy(dx: -2, dy: -4).contains(point) else { destination = nil; return }
                let visible = browser.shownSpaces.filter { !$0.isPrivate }
                let nearest = visible.compactMap { s -> (Space, CGRect)? in
                    dragging.spaceFrames[s.id].map { (s, $0) }
                }.min { abs($0.1.midX - point.x) < abs($1.1.midX - point.x) }
                destination = nearest?.0.id
                if let (item, frame) = nearest, !viewport.contains(frame) { scrollTo(item.id) }
            }
            .onEnded { value in
                if dragging.spaceSwitcherFrame.insetBy(dx: -2, dy: -4).contains(value.location), source == space.id, let destination { browser.library.moveSpace(space.id, to: destination) }
                clearDrag()
            }
    }

    private func shift(_ index: Int) -> CGFloat {
        let spaces = browser.shownSpaces
        guard let source, let from = spaces.firstIndex(where: { $0.id == source }) else { return 0 }
        if index == from { return offset }
        guard let to = spaces.firstIndex(where: { $0.id == destination }) else { return 0 }
        if from < index && index <= to { return -24 }
        if to <= index && index < from { return 24 }
        return 0
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(browser.shownSpaces.enumerated()), id: \.element.id) { i, s in
                let selected = s.id == browser.selectedSpaceID
                Button { browser.selectSpace(s) } label: {
                    // Every space shows its icon, like Arc; the ones you're not in are dimmed.
                    SpaceSymbolView(s.symbol)
                        .font(.system(size: 12))
                        .frame(width: 22, height: 22)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .opacity(selected ? 1 : 0.45)
                // A tab dragged over the dot: the space shows its icon, ready to take it.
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
                .offset(x: shift(i))
                .zIndex(source == s.id ? 1 : 0)
                .highPriorityGesture(drag(s))
                .id(s.id)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDragging.coordinateSpace)) } action: {
                    dragging.spaceFrames[s.id] = $0
                }
                .onDisappear { dragging.spaceFrames[s.id] = nil }
                .chromeIconHint(s.name, shortcut: i < 9 ? "\(spacesOnCommand ? "⌘" : "⌃")\(i + 1)" : nil, showsHoverCircle: false)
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
                                withAnimation(Motion.spring) { browser.deleteSpace(s) }
                            }
                        }
                    }
                }
            }
        }
        .onChange(of: held) { _, id in
            if id == nil { clearDrag() }
        }
        .onDisappear { clearDrag() }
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
        VStack(alignment: .leading, spacing: 8) {
            ForEach(tools) { tool in
                ToolCard(tool: tool, isExpanded: expanded.contains(tool.id)) { toggle(tool.id) }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.spring, value: tools.map(\.id))
        .animation(Motion.snappy, value: expandedRaw)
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
            .help(isExpanded ? "Collapse \(tool.title)" : "Show \(tool.title)")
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

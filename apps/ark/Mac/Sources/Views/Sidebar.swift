import SwiftUI
import AppKit
import SecurityInterface
import WebKit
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

    @State private var folderName = ""
    @State private var folderSpace: Space?
    @State private var creatingFolder = false

    /// Minimum width that keeps the window controls and four sidebar actions inside the top row.
    static let minimumWidth: CGFloat = 12 + WindowButtons.width + 4 * 28 + 4 * 2 + 12

    var body: some View {
        // Read Browser-backed child views before entering the SwiftUI builder closure. This keeps
        // actor-isolated model reads out of the deferred VStack content closure.
        let topRowView = topRow.introArrival(0)
        let agentDrivingPill = AgentDrivingPill().padding(.horizontal, 10)
        let addressPill = AddressPill()
            .padding(.horizontal, 10)
            .introArrival(1)
        let favorites = FavoritesGrid()
            .padding(.horizontal, 8)
            .introArrival(2)
        let tabs = SpaceTabs(newFolder: newFolder).introArrival(3)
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
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { dragging.originInWindow = $0 }
        .environment(dragging)
        .alert("New Folder", isPresented: $creatingFolder) {
            TextField("Folder Name", text: $folderName)
            Button("Cancel", role: .cancel) { folderSpace = nil }
            Button("Create") {
                if let folderSpace, browser.library.spaces.contains(where: { $0 === folderSpace }),
                   folderSpace.addPinFolder(named: folderName) != nil {
                    browser.library.scheduleSave()
                }
                folderSpace = nil
            }
            .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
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
        let sidebarHelp = horizontal ? "Close Sidebar" : Shortcuts.shared.help(browser.isSidebarDocked ? "Hide Sidebar" : "Keep Sidebar Open", .sidebar)
        let canGoBack = browser.currentTab?.canGoBack == true
        let canGoForward = browser.currentTab?.canGoForward == true
        let isLoading = browser.currentTab?.isLoading == true
        let canReload = browser.currentAddress != nil
        let backHelp = Shortcuts.shared.help("Back", .back)
        let forwardHelp = Shortcuts.shared.help("Forward", .forward)
        let reloadHelp = Shortcuts.shared.help("Reload", .reload)
        let stopHelp = Shortcuts.shared.help("Stop", .stop)
        let windowButtons = WindowButtons(isFullScreen: isFullScreen)
            .frame(width: WindowButtons.width, height: 28)
        let sidebarButton = SidebarIconButton(symbol: sidebarPosition == "right" ? "sidebar.right" : "sidebar.left", help: sidebarHelp) {
            if horizontal { browser.isSidebarPeeking = false } else { browser.toggleSidebar() }
        }
        let backButton = SidebarIconButton(symbol: "chevron.left", help: backHelp, enabled: canGoBack) { browser.goBack() }
        let forwardButton = SidebarIconButton(symbol: "chevron.right", help: forwardHelp, enabled: canGoForward) { browser.goForward() }
        let progressButton = isLoading
            ? SidebarIconButton(symbol: "xmark", help: stopHelp) { browser.stopLoading() }
            : SidebarIconButton(symbol: "arrow.clockwise", help: reloadHelp, enabled: canReload) { browser.reload() }

        return HStack(spacing: 2) {
            // The window's buttons are part of the sidebar, so they come and go with it, docked or
            // floating. In full screen they're here too, as well as dropping down with the menu bar.
            if sidebarPosition != "right" {
                windowButtons
                sidebarButton
                Spacer(minLength: 0)
            }
            backButton
            forwardButton
            progressButton
            if sidebarPosition == "right" {
                Spacer(minLength: 0)
                sidebarButton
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
                    SpaceSwitcher()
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

    @ViewBuilder private var downloadsButton: some View {
        if alwaysShowDownloads || browser.isShowingDownloads || browser.downloads.contains(where: { $0.status == .running }) {
            DownloadsButton()
        }
    }

    private func newFolder(in space: Space) {
        folderName = ""
        folderSpace = space
        creatingFolder = true
    }

    private var addMenu: some View {
        Menu {
            if !browser.currentSpace.isPrivate {
                Button("New Space…", systemImage: "plus.rectangle.on.rectangle") { browser.presentCreation(.space) }
                Button("New Folder…", systemImage: "folder.badge.plus") { newFolder(in: browser.currentSpace) }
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
            Divider()
            if !browser.isPrivateWindow {
                Button("Archived Tabs…", systemImage: "archivebox") { browser.showPanel("archive") }
                Button("Library", systemImage: "square.grid.2x2") { browser.openLibrary() }
            }
            Button("Settings…", systemImage: "gearshape") { browser.library.openSettings() }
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
        .help("Add to Sidebar")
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
                                    .help(entry.tab.isBackgroundPlaybackPaused ? "Resume Playback" : "Pause Playback")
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
    var enabled = true
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 26)
                .background(hovering && enabled ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
                            in: .rect(cornerRadius: 6, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? .secondary : .quaternary)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .help(help)
    }
}

// MARK: - Extensions

/// A button per extension with a toolbar action. Clicking runs the action; a popup opens under the button.
// MARK: - Address

/// The current page's address. Clicking it opens the command bar to edit it (Cmd-L). The favicon opens
/// the site menu; pinned extensions and the extensions menu sit at the right end.
struct AddressPill: View {
    @Environment(Browser.self) private var browser
    @State private var hovering = false

    var body: some View {
        let tab = browser.currentTab
        let zoom = browser.currentZoom
        let isWelcome = Welcome.isWelcome(tab?.url) || LibraryPage.isLibrary(tab?.url)
        HStack(spacing: 8) {
            SiteMenu()
            Button { browser.showCommandBar(.editCurrent) } label: {
                HStack(spacing: 6) {
                    let devServer = RadarStore.shared.server(for: tab?.url)
                    if let devServer, devServer.isWorktree {
                        Image(systemName: "arrow.triangle.branch").font(.system(size: 10)).foregroundStyle(.secondary)
                            .help(Text(verbatim: "Worktree of \(devServer.project), on localhost:\(devServer.port)"))
                    }
                    Text(tab?.url == DownloadsPresentation.tabURL ? "Downloads" : LibraryPage.isLibrary(tab?.url) ? "Library" : isWelcome ? "Welcome to Ark" : devServer?.shortName ?? tab?.url.map(URLNormalizer.displayHost) ?? "Search or enter address")
                        .lineLimit(1)
                        .help(devServer.map { Text(verbatim: "\($0.details) · localhost:\($0.port)") } ?? Text(verbatim: ""))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit address")
            .accessibilityValue(browser.currentAddress?.absoluteString ?? "")
            .help(Shortcuts.shared.help("Search or enter address", .openLocation))
            .contextMenu {
                if let url = browser.currentAddress {
                    Button("Copy URL", systemImage: "link") { browser.copyCurrentLink() }
                    ShareLink(item: url) { Label("Share…", systemImage: "square.and.arrow.up") }
                    if ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                        Divider()
                        Button("Capture…", systemImage: "viewfinder") { browser.selectPageArea() }
                        Button("Capture Full Page", systemImage: "doc.viewfinder") { browser.copyFullPageImage() }
                    }
                }
            }
            if hovering, tab?.url != nil, !isWelcome {
                Button { browser.copyCurrentLink() } label: { Image(systemName: "link") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(Shortcuts.shared.help("Copy Link", .copyLink))
                    .transition(.opacity)
            }
            if abs(zoom - PageZoom.defaultFactor) > 0.01 {
                Button("\(Int((zoom * 100).rounded()))%") { browser.zoom(0) }
                    .buttonStyle(.plain)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .help("Actual Size (⌘0)")
            }
            ForEach(browser.library.pinnedExtensions) { ext in
                PinnedExtensionIcon(ext: ext, pillHovered: hovering)
            }
            ExtensionsMenu()
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(.primary.opacity(hovering ? 0.09 : 0.06), in: .rect(cornerRadius: 9, style: .continuous))
        .contentShape(.rect)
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
private struct SiteMenu: View {
    @Environment(Browser.self) private var browser
    @State private var anchor = PopupAnchor()
    @State private var presented = false

    private var siteURL: URL? {
        guard let url = browser.currentTab?.url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.host() != nil else { return nil }
        return url
    }

    var body: some View {
        Button { presented.toggle() } label: {
            Group {
                if browser.currentTab?.isPrivate == true {
                    Image(systemName: "eye.slash").foregroundStyle(.secondary)
                } else if let url = siteURL {
                    FaviconView(url: url, size: 16)
                } else {
                    Image(systemName: "globe").foregroundStyle(.secondary)
                }
            }
            .frame(width: 16, height: 16)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(AnchorView(anchor: anchor))
        .accessibilityLabel("Site Control Center")
        .help("Site Control Center")
        .popover(isPresented: $presented) {
            VStack(alignment: .leading, spacing: 10) {
                if let url = siteURL {
                    pageActions(url)
                    Divider()
                }
                extensionsSection
                if let url = siteURL, let host = url.host()?.lowercased() {
                    Divider()
                    siteSettings(host)
                    Divider()
                    connectionFooter(url, host: host)
                }
            }
            .padding(12).frame(width: 280)
            .toggleStyle(.switch).controlSize(.small)
            .buttonStyle(.borderless)
        }
        .onChange(of: browser.currentTab?.id) { presented = false }
        .onChange(of: siteURL) { presented = false }
    }

    @ViewBuilder private func pageActions(_ url: URL) -> some View {
        HStack {
            Text(URLNormalizer.displayHost(url)).font(.headline).lineLimit(1)
            Spacer()
            ShareLink(item: browser.settings.cleanedLinkForSharing(url)) {
                Image(systemName: "square.and.arrow.up")
            }.accessibilityLabel("Share").help("Share this page")
        }
        HStack(spacing: 8) {
            if browser.editableSiteStyleHost != nil {
                actionButton("Edit Boosts", icon: "paintbrush") { browser.editSiteStyle() }
            }
            actionButton("Capture a portion of this page", icon: "camera") { browser.selectPageArea() }
            actionButton("Capture the full page", icon: "doc.viewfinder") { browser.copyFullPageImage() }
        }
    }

    @ViewBuilder private var extensionsSection: some View {
        HStack {
            Text("Extensions").font(.subheadline.weight(.semibold))
            Spacer()
            Button { afterDismiss { browser.openLibrary() } } label: { Image(systemName: "plus") }
                .accessibilityLabel("Add Extension").help("Add Extension")
        }
        let extensions = browser.library.actionExtensions
        if !extensions.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(extensions, id: \.id) { ext in
                        let state = browser.library.actionState(ext, for: browser.currentController?.page)
                        Button { afterDismiss { browser.runExtension(ext, anchor: anchor.view) } } label: {
                            HStack {
                                ExtensionIconImage(ext: ext, state: state)
                                Text(title(ext, state)).lineLimit(1)
                                Spacer()
                            }.contentShape(.rect)
                        }.disabled(state?.isEnabled == false)
                    }
                }
            }.frame(height: CGFloat(min(extensions.count, 5)) * 24)
        }
    }

    @ViewBuilder private func siteSettings(_ host: String) -> some View {
        Text("Settings").font(.subheadline.weight(.semibold))
        Toggle("Developer Mode", isOn: Binding(
            get: { browser.developerModeForCurrentSite }, set: { _ in browser.toggleDeveloperModeForCurrentSite() }
        ))
        if browser.currentTab?.isPrivate == false {
            Toggle("Automatic Picture-in-Picture", isOn: Binding(
                get: { !browser.settings.automaticPiPDisabledHosts.contains(host) },
                set: { allowed in
                    if allowed { browser.settings.automaticPiPDisabledHosts.remove(host) }
                    else { browser.settings.automaticPiPDisabledHosts.insert(host) }
                }
            ))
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
                } label: { Label("Certificate", systemImage: "doc.text.magnifyingglass") }
                .help("View the certificate for this connection")
            } else {
                Text(url.scheme?.lowercased() == "http" ? "Unencrypted HTTP" : "Certificate unavailable")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu("More") { moreSettings(host: host) }.fixedSize()
        }
    }

    private func actionButton(_ label: String, icon: String, perform: @escaping @MainActor () -> Void) -> some View {
        Button { afterDismiss(perform) } label: {
            Image(systemName: icon).frame(maxWidth: .infinity, minHeight: 28)
                .background(.quaternary, in: .rect(cornerRadius: 6))
        }
        .accessibilityLabel(label).help(label)
    }

    private func afterDismiss(_ action: @escaping @MainActor () -> Void) {
        presented = false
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
        Menu("Zoom · \(Int((browser.currentZoom * 100).rounded()))%") {
            Button("Zoom In") { browser.zoom(1) }
            Button("Zoom Out") { browser.zoom(-1) }
            Button(PageZoom.resetTitle) { browser.zoom(0) }
        }
        Button(browser.isReaderShowing ? "Hide Reader" : "Reader") { afterDismiss { browser.toggleReader() } }
            .keyboardShortcut("r", modifiers: [.command, .shift])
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

/// A pinned extension in the address pill. Greyscale at rest; in colour while the pointer is over the
/// pill, or when the extension has something for this page (shown with a dot).
private struct PinnedExtensionIcon: View {
    @Environment(Browser.self) private var browser
    let ext: EngineExtension
    let pillHovered: Bool
    @State private var anchor = PopupAnchor()

    var body: some View {
        let state = browser.library.actionState(ext, for: browser.currentController?.page)
        let live = state?.hasSomethingForPage == true
        ExtensionIconImage(ext: ext, state: state)
            .saturation(pillHovered || live ? 1 : 0)
            .opacity(pillHovered || live ? 1 : 0.55)
            .overlay(alignment: .bottomTrailing) {
                if live {
                    Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                        .overlay(Circle().strokeBorder(.background, lineWidth: 1.5))
                        .offset(x: 2, y: 2)
                }
            }
            .background(AnchorView(anchor: anchor))
            .contentShape(.rect)
            .onTapGesture { browser.runExtension(ext, anchor: anchor.view) }
            .contextMenu {
                Button("Unpin") { browser.library.setPinned(ext, false) }
                Button("Manage Extensions…") { browser.openLibrary() }
            }
            .help(state?.badgeText.isEmpty == false ? "\(ext.name): \(state!.badgeText)" : ext.name)
            .animation(Motion.snappy, value: pillHovered)
    }
}

/// Every extension with a toolbar button, in a popover: click a row to run it, click its pin to keep it
/// in the address pill, or manage extensions.
private struct ExtensionsMenu: View {
    @Environment(Browser.self) private var browser
    @State private var anchor = PopupAnchor()
    @State private var isPresented = false

    var body: some View {
        Button { isPresented.toggle() } label: {
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(AnchorView(anchor: anchor))
        .help("Extensions")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            ExtensionsList(anchor: anchor) { isPresented = false }
                .environment(browser)
        }
    }
}

private struct ExtensionsList: View {
    @Environment(Browser.self) private var browser
    let anchor: PopupAnchor
    let dismiss: () -> Void

    var body: some View {
        let library = browser.library
        VStack(alignment: .leading, spacing: 2) {
            if library.actionExtensions.isEmpty {
                Text("No extensions with a toolbar button yet.")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            }
            ForEach(library.actionExtensions, id: \.id) { ext in
                ExtensionRow(ext: ext, pinned: library.isPinned(ext)) {
                    dismiss()
                    // Let the popover close first, so the extension's own popup opens at the pill.
                    DispatchQueue.main.async { browser.runExtension(ext, anchor: anchor.view) }
                } togglePin: {
                    withAnimation(Motion.snappy) { library.setPinned(ext, !library.isPinned(ext)) }
                }
            }
            Divider().padding(.vertical, 4)
            ExtensionFooterButton(title: "Manage Extensions…", symbol: "square.grid.2x2") {
                dismiss()
                browser.openLibrary()
            }
        }
        .padding(6)
        .frame(width: 260)
    }
}

private struct ExtensionRow: View {
    let ext: EngineExtension
    let pinned: Bool
    let run: () -> Void
    let togglePin: () -> Void
    @State private var hovering = false
    @State private var pinHovering = false

    var body: some View {
        HStack(spacing: 10) {
            ExtensionIconImage(ext: ext, state: nil)
            Text(ext.name).lineLimit(1)
            Spacer(minLength: 4)
            Button(action: togglePin) {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .font(.system(size: 12, weight: .medium))
                    .rotationEffect(.degrees(45))
                    .frame(width: 24, height: 24)
                    .background(pinHovering ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .foregroundStyle(pinned ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            .opacity(pinned || hovering ? 1 : 0)
            .onHover { pinHovering = $0 }
            .help(pinned ? "Unpin from Address Bar" : "Pin to Address Bar")
            .accessibilityLabel(pinned ? "Unpin \(ext.name)" : "Pin \(ext.name)")
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: 32)
        .background(hovering ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7, style: .continuous))
        .contentShape(.rect)
        .onTapGesture(perform: run)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
    }
}

private struct ExtensionFooterButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 16)
                Text(title)
                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(hovering ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .onHover { hovering = $0 }
    }
}

// MARK: - Favourites

/// Favourites, shared by every space: a grid of site icons, like Arc's top row.
struct FavoritesGrid: View {
    static let tileHeight: CGFloat = 47
    @Environment(Browser.self) private var browser
    @Environment(SidebarDragging.self) private var dragging
    private let columns = [GridItem(.adaptive(minimum: 72, maximum: 100), spacing: 8)]


    enum GridEntry: Identifiable, Equatable {
        case favorite(Favorite)
        /// A tab about to become a favourite: its id, address and title.
        case pending(UUID, URL, String)
        var id: String {
            switch self {
            case .favorite(let f): "fav:\(f.id)"
            case .pending(let id, _, _): "tab:\(id)"
            }
        }
    }

    /// A tab dragged from the list, shown where it would join the favourites.
    private var liftedEntries: [GridEntry]? {
        guard case .favourite(let i)? = dragging.target, let lift = dragging.lift,
              let tab = browser.currentSpace.allTabs.first(where: { $0.id == lift.tabID }), let url = tab.url else { return nil }
        // Keep the first-favourite drop zone mounted until the drop commits. Replacing it
        // with a pending tile removes its measured frame while the pointer is still over it.
        guard !browser.favorites.isEmpty else { return nil }
        var entries = browser.sortedFavorites.map(GridEntry.favorite)
        entries.insert(.pending(tab.id, url, tab.displayTitle), at: min(i, entries.count))
        return entries
    }

    /// While a tab that could be a favourite is dragged and there are none yet: somewhere to drop it.
    private var showsDropZone: Bool {
        guard let lift = dragging.lift, browser.favorites.isEmpty,
              let tab = browser.currentSpace.allTabs.first(where: { $0.id == lift.tabID }) else { return false }
        return dragging.canFavourite(tab, browser: browser)
    }

    /// A favourite being dragged: it stays in the grid as a dashed gap, which moves to where it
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
            FavouriteDropZone()
                .frame(height: FavoritesGrid.tileHeight)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDragging.coordinateSpace)) } action: {
                    dragging.favouritesFrame = $0
                    dragging.gapFrame = $0
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
        } else if !entries.isEmpty {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(entries) { entry in
                    Group {
                        switch entry {
                        case .favorite(let fav):
                            FavoriteTile(favorite: fav, isLifted: dragging.isLiftedFavourite(fav.id))
                        case .pending(_, let url, let title):
                            PendingFavoriteTile(url: url, title: title)
                        }
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDragging.coordinateSpace)) } action: { r in
                        switch entry {
                        case .favorite(let fav):
                            if dragging.isLiftedFavourite(fav.id) {
                                if dragging.target?.isFavourite == true { dragging.gapFrame = r }
                            } else {
                                dragging.tileFrames[fav.id] = r
                            }
                        case .pending: dragging.gapFrame = r
                        }
                    }
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDragging.coordinateSpace)) } action: {
                dragging.favouritesFrame = $0
            }
            .onDisappear { dragging.favouritesFrame = .zero }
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

/// Shown while a tab is dragged and there are no favourites yet.
private struct FavouriteDropZone: View {
    @Environment(SidebarDragging.self) private var dragging

    var body: some View {
        let targeted = dragging.target?.isFavourite == true
        HStack(spacing: 9) {
            Image(systemName: "star.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(targeted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                .frame(width: 24, height: 24)
                .background(targeted ? AnyShapeStyle(Color.accentColor.opacity(0.14)) : AnyShapeStyle(.primary.opacity(0.06)), in: .circle)
            VStack(alignment: .leading, spacing: 0) {
                Text("Drop here for Favourites")
                    .font(.system(size: 12, weight: .semibold))
                Text("One click away in every space.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
        .background { SunkenSlot(cornerRadius: 12, active: targeted) }
        .animation(Motion.snappy, value: targeted)
    }
}

/// Where a tab dropped on the grid would land: an empty slot pressed into the grid.
private struct PendingFavoriteTile: View {
    let url: URL
    let title: String

    var body: some View {
        SunkenSlot(cornerRadius: 12, active: true)
            .frame(maxWidth: .infinity, minHeight: FavoritesGrid.tileHeight)
    }
}

struct FavoriteTile: View {
    @Environment(Browser.self) private var browser
    let favorite: Favorite
    /// Being dragged to a new spot: drawn as the empty slot it will drop back into.
    var isLifted = false
    @State private var hovering = false
    @State private var previewPages: [HistoryEntry] = []
    @State private var isAppPreviewPresented = false
    @State private var previewTask: Task<Void, Never>?
    @State private var isPreviewHovered = false
    @State private var renaming = false
    @State private var editingAddress = false
    @State private var editingIcon = false
    @Environment(SidebarDragging.self) private var dragging
    @GestureState private var held = false

    /// Showing its own tab (even after the site redirected elsewhere), or a tab on the same address.
    private var isCurrent: Bool {
        if favorite.split != nil { return browser.activeSplit?.favoriteID == favorite.id }
        guard let tab = browser.currentTab else { return false }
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

    /// The app name and its stable history host. Every ordinary web favourite
    /// can offer a local recent-page preview. Known workspace apps use their
    /// root host, so a redirect or `www` favourite also includes workspace
    /// subdomains.
    private var appPreview: (name: String, host: String, includingSubdomains: Bool)? {
        guard favorite.split == nil, !browser.currentSpace.isPrivate, browser.currentSpace.id != Preferences.agentSpaceID,
              let host = favorite.url.host()?.lowercased(),
              favorite.url.scheme == "http" || favorite.url.scheme == "https" else { return nil }
        if host == "notion.so" || host.hasSuffix(".notion.so") { return ("Notion", "notion.so", true) }
        if host == "figma.com" || host.hasSuffix(".figma.com") { return ("Figma", "figma.com", true) }
        if host == "linear.app" || host.hasSuffix(".linear.app") { return ("Linear", "linear.app", true) }
        return (URLNormalizer.displayHost(favorite.url), host, false)
    }

    private func updateAppPreview(hovered: Bool) {
        previewTask?.cancel()
        guard dragging.lift == nil, let appPreview else {
            previewTask = nil
            isAppPreviewPresented = false
            previewPages = []
            return
        }
        if hovered {
            previewTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                let spaceID = browser.selectedSpaceID
                let profileID = browser.currentSpace.websiteProfileID
                let profileRevision = browser.currentSpace.websiteProfileRevision
                let history = browser.library.profileHistory.store(for: profileID)
                let pages = await history.recentVisits(forHost: appPreview.host, limit: 5, includingSubdomains: appPreview.includingSubdomains)
                guard !Task.isCancelled else { return }
                guard browser.selectedSpaceID == spaceID, browser.currentSpace.websiteProfileID == profileID,
                      browser.currentSpace.websiteProfileRevision == profileRevision,
                      let currentPreview = self.appPreview,
                      currentPreview.host == appPreview.host,
                      currentPreview.includingSubdomains == appPreview.includingSubdomains else { return }
                previewPages = pages
                isAppPreviewPresented = !previewPages.isEmpty
            }
        } else {
            previewTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                if !isPreviewHovered { isAppPreviewPresented = false }
            }
        }
    }

    var body: some View {
        FavoriteIcon(url: favorite.url, name: favorite.customName ?? favorite.title, customIcon: favorite.customIcon ?? (favorite.split == nil ? nil : "symbol:rectangle.split.2x1"))
            .overlay(alignment: .topTrailing) {
                if let call {
                    CallBadge(call: call, compact: true)
                        .offset(x: 6, y: -6)
                        .transition(.scale.combined(with: .opacity))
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
            .background { if isLifted { SunkenSlot(cornerRadius: 12, active: dragging.target?.isFavourite == true) } }
            .contentShape(.rect)
            .onTapGesture { browser.clickSidebarFavorite(favorite, modifiers: NSApp.currentEvent?.modifierFlags ?? []) }
            // A tap gesture alone gives VoiceOver nothing to press.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(call == nil ? favorite.displayName : "\(favorite.displayName), in a call")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { browser.open(favorite) }
            .onHover { hovering = $0; updateAppPreview(hovered: $0) }
            .onChange(of: dragging.lift?.tabID) { _, id in
                if id != nil {
                    previewTask?.cancel()
                    isAppPreviewPresented = false
                }
            }
            .onChange(of: favorite.url) { _, _ in
                previewTask?.cancel()
                previewTask = nil
                isAppPreviewPresented = false
                isPreviewHovered = false
                previewPages = []
                if hovering { updateAppPreview(hovered: true) }
            }
            .onChange(of: browser.selectedSpaceID) { _, _ in
                previewTask?.cancel()
                previewTask = nil
                isAppPreviewPresented = false
                isPreviewHovered = false
                previewPages = []
            }
            .onChange(of: browser.currentSpace.websiteProfileRevision) { _, _ in
                previewTask?.cancel()
                previewTask = nil
                isAppPreviewPresented = false
                isPreviewHovered = false
                previewPages = []
            }
            .onDisappear {
                previewTask?.cancel()
                previewTask = nil
                isAppPreviewPresented = false
                isPreviewHovered = false
            }
            .onChange(of: isAppPreviewPresented) { _, presented in
                if !presented { isPreviewHovered = false }
            }
            .popover(isPresented: $isAppPreviewPresented, arrowEdge: .leading) {
                if let appPreview {
                    FavoriteAppPreview(name: appPreview.name, pages: previewPages) { url in
                        browser.newTab(url: url, in: browser.currentSpace, source: .bookmark)
                        isAppPreviewPresented = false
                    }
                    .onHover { inside in
                        isPreviewHovered = inside
                        if !inside && !hovering { updateAppPreview(hovered: false) }
                    }
                    .frame(width: 300)
                }
            }
            .help(favorite.displayName)
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(SidebarDragging.coordinateSpace))
                .updating($held) { _, held, _ in held = true }
                .onChanged { dragging.changed(favorite, from: $0.startLocation, to: $0.location, in: browser.currentSpace, browser: browser) }
                .onEnded { value in
                    dragging.changed(favorite, from: value.startLocation, to: value.location, in: browser.currentSpace, browser: browser)
                    dragging.ended(favorite, in: browser.currentSpace, browser: browser, droppedOnPage: true)
                })
            // A drag the system cancels (no onEnded) still puts it down.
            .onChange(of: held) { _, now in
                if !now, dragging.isLiftedFavourite(favorite.id) { dragging.ended(favorite, in: browser.currentSpace, browser: browser) }
            }
            .contextMenu {
                if let saved = favorite.split {
                    Button("Open Saved Split", systemImage: "rectangle.split.2x1") { browser.open(favorite) }
                    Button("Copy Links", systemImage: "link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(saved.layout.urls.map(\.absoluteString).joined(separator: "\n"), forType: .string)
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
                        let controller = browser.library.existingController(for: audioTab)
                        Button(audioTab.isAudioMuted ? "Unmute" : "Mute",
                               systemImage: audioTab.isAudioMuted ? "speaker.wave.2" : "speaker.slash") {
                            if let controller { controller.toggleAudioMute() }
                            else if audioTab.isAudioMuted { audioTab.isAudioMuted = false }
                        }
                        .disabled(!(controller?.canMuteAudio ?? audioTab.isAudioMuted))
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

/// Recent local pages for a small set of app-like favourites. This deliberately uses only Ark's
/// profile history; service-specific actions or remote account data are outside this preview.
private struct FavoriteAppPreview: View {
    let name: String
    let pages: [HistoryEntry]
    let open: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(name).font(.headline)
            Text("Recent pages").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(pages.enumerated()), id: \.offset) { _, page in
                Button {
                    open(page.url)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(page.title.isEmpty ? (page.url.host() ?? page.url.absoluteString) : page.title)
                            .lineLimit(1)
                        Text(page.url.host() ?? page.url.absoluteString)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Space switcher

struct SpaceSwitcher: View {
    @Environment(Browser.self) private var browser
    @Environment(SidebarDragging.self) private var dragging
    /// The space whose theme popover is open, from its right-click menu.
    @State private var theming: UUID?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(browser.shownSpaces.enumerated()), id: \.element.id) { i, s in
                let selected = s.id == browser.selectedSpaceID
                Button { withAnimation(Motion.spring) { browser.selectSpace(s) } } label: {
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
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 26, height: 26)
                            .background(Color.accentColor.opacity(0.14), in: .circle)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .animation(Motion.bouncy, value: dragging.target == .space(s.id))
                .id(s.id)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDragging.coordinateSpace)) } action: {
                    dragging.spaceFrames[s.id] = $0
                }
                .onDisappear { dragging.spaceFrames[s.id] = nil }
                .help(i < 9 ? "\(s.name) (⌃\(i + 1))" : s.name)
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

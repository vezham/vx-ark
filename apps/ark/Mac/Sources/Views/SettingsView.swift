import SwiftUI
import VxUpdates
import VxAbout
import CoreAudio
import WebKit
import AppKit
import BrowserCore
import BrowserEngine
import WebKitEngine
import Suggest
import Extensibility
import UniformTypeIdentifiers

/// Ark > Settings (Cmd-,): a searchable sidebar and the selected browser settings page.
@MainActor
struct SettingsView: View {
    @Environment(Library.self) private var library
    @AppStorage(SpacePalette.tintEnabledKey) private var tintEnabled = true
    @State private var navigation: SettingsNavigation
    @FocusState private var searchFocused: Bool
    private var page: SettingsNavigation.Page { navigation.page }
    private var selectedCategory: String? {
        page.showingResults ? page.scope : Self.parent(of: page.pane)?.id ?? page.pane
    }

    init() {
        let saved = Preferences.settingsTab
        let pane = Self.panes.contains { $0.id == saved } ? saved : "general"
        _navigation = State(initialValue: SettingsNavigation(pane: pane, parent: Self.parent(of: pane)?.id))
    }

    var body: some View {
        let results = matches
        let scoped = results.filter { page.scope == nil || page.scope == $0.category }
        NavigationSplitView {
            sidebar(matches: results, firstResult: scoped.first)
                .background(settingsTint)
                .frame(width: 215)
                .navigationSplitViewColumnWidth(215)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                if page.showingResults {
                    searchResults(scoped)
                } else {
                    ScrollViewReader { proxy in
                        paneView(page.pane)
                            .id(page.pane)
                            .task(id: page.target) {
                                guard let target = page.target else { return }
                                await Task.yield()
                                guard !Task.isCancelled else { return }
                                proxy.scrollTo(target, anchor: .center)
                            }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(settingsTint)
            .toolbarBackground(.visible, for: .windowToolbar)
            .navigationTitle(page.showingResults ? "Search" : Self.panes.first { $0.id == page.pane }?.title ?? "General")
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button { navigation.back() } label: { Label("Back", systemImage: "chevron.left") }
                        .disabled(!navigation.canGoBack)
                        .keyboardShortcut("[", modifiers: .command)
                        .help("Back")
                    Button { navigation.forward() } label: { Label("Forward", systemImage: "chevron.right") }
                        .disabled(!navigation.canGoForward)
                        .keyboardShortcut("]", modifiers: .command)
                        .help("Forward")
                }
            }
        }
        .frame(minWidth: 880, idealWidth: 900,
               minHeight: min(680, (NSScreen.main?.visibleFrame.height ?? 732) - 52), idealHeight: 710)
        .background(WindowAccessor { window in
            if window.toolbarStyle != .unified { window.toolbarStyle = .unified }
        })
        .onChange(of: page.pane) { _, pane in Preferences.settingsTab = pane }
        .onChange(of: library.requestedSettingsPane, initial: true) { _, pane in
            guard let pane else { return }
            open(pane)
            library.requestedSettingsPane = nil
        }
    }

    private func open(_ pane: String) {
        searchFocused = false
        navigation.open(pane)
    }

    private func sidebar(matches: [SearchHit], firstResult: SearchHit?) -> some View {
        let matching = Set(matches.map(\.category))
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Button { searchFocused = true } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .keyboardShortcut("f", modifiers: .command)
                    .accessibilityLabel("Search Settings")
                TextField("Search Settings", text: Binding(get: { page.query }, set: { navigation.search($0) }))
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onExitCommand { navigation.clearSearch() }
                    .onSubmit {
                        if let hit = firstResult {
                            navigation.showResult(in: hit.pane, target: hit.title)
                        }
                    }
                if page.searching {
                    Button {
                        navigation.clearSearch()
                        searchFocused = true
                    } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityLabel("Clear text")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(.primary.opacity(0.07), in: Capsule())
            .padding(.horizontal, 10)
            .padding(.top, 12)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 12) {
                        if page.searching {
                            Button { navigation.filter(nil) } label: {
                                Label("All Settings", systemImage: "magnifyingglass")
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                                    .background(selectedCategory == nil ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 9))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selectedCategory == nil ? .isSelected : [])
                        }
                        ForEach(Self.groups.indices, id: \.self) { index in
                            let panes = Self.groups[index].filter { !page.searching || matching.contains($0.id) }
                            if !panes.isEmpty {
                                VStack(spacing: 0) {
                                    ForEach(panes) { pane in
                                        sidebarRow(pane).id(pane.id)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                }
                .onChange(of: selectedCategory, initial: true) { _, category in
                    if let category { proxy.scrollTo(category) }
                }
            }
        }
    }

    private func sidebarRow(_ pane: Pane) -> some View {
        let selected = selectedCategory == pane.id
        return Button {
            if page.searching { navigation.filter(pane.id) } else { open(pane.id) }
        } label: {
            HStack(spacing: 9) {
                if pane.id == "app" {
                    VxAppIcon().frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(pane.title).fontWeight(.semibold)
                        Text(AppInfoSettings.appName).font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    pane.icon
                    Text(pane.title).fontWeight(selected ? .semibold : .regular)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(selected ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private struct SearchHit: Identifiable {
        let pane: String
        let category: String
        let path: String
        let title: String
        var id: String { pane + "/" + title }
    }

    private var matches: [SearchHit] {
        guard page.searching else { return [] }
        let terms = page.query.split(whereSeparator: \.isWhitespace)
        return Self.panes.flatMap { pane in
            let parent = Self.parent(of: pane.id)
            let path = [parent?.title, pane.title].compactMap { $0 }.joined(separator: " › ")
            return ([pane.title] + pane.items).compactMap { title -> SearchHit? in
                let text = [path, title, Self.searchAliases[title] ?? ""].joined(separator: " ")
                guard terms.allSatisfy({ text.localizedCaseInsensitiveContains(String($0)) }) else { return nil }
                return SearchHit(pane: pane.id, category: parent?.id ?? pane.id, path: path, title: title)
            }
        }
    }

    @ViewBuilder private func searchResults(_ results: [SearchHit]) -> some View {
        if results.isEmpty {
            ContentUnavailableView.search(text: page.query)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Text(page.scope.flatMap { id in Self.panes.first { $0.id == id }?.title } ?? "All Settings")
                        .font(.headline)
                    Text(results.count == 1 ? "1 result" : "\(results.count) results")
                        .font(.caption).foregroundStyle(.secondary).padding(.bottom, 12)
                    ForEach(results) { hit in
                        Button {
                            navigation.showResult(in: hit.pane, target: hit.title)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(hit.path).font(.caption).foregroundStyle(.secondary)
                                Text(hit.title)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Divider()
                    }
                }.padding(20)
            }.accessibilityLabel("Settings search results")
        }
    }

    private static let searchAliases = [
        "Other agents": "MCP URL bearer token",
        "My Ark": "account app info",
        "Spaces": "profiles",
        "Start with a fresh window": "startup launch session restore",
        "Confirm before quitting Ark": "exit quit",
        "Import from Another Browser…": "browser data bookmarks history Arc repair duplicate profiles spaces",
        "Review Sign-Ins…": "import browser data help me sign in to my sites resume login profiles migration",
        "iCloud Passwords": "apple extension autofill website matching suggestions",
        "Default page zoom": "website scale text size",
        "Conserve power when on low power or running hot": "performance battery energy",
        "Tabs": "tab behavior",
        "Show bookmarks bar above the page": "sidebar bookmarks icons titles",
        "Sync": "icloud cloudkit",
        "Favorites": "favourites",
        "Number keys": "always number shortcuts",
        "Search engine": "Google DuckDuckGo Brave custom",
        "Blank-tab background": "wallpaper image solid color colour gradient presets",
        "Open Ark’s address field from any app": "global shortcut address launcher",
        "Previews Settings…": "preview thumbnails hover recent pages collapsed folders",
        "Archive Today tabs after": "automatic auto archive",
        "Unload idle pages after": "memory sleep sleeping tabs",
        "Float videos when switching tabs or apps": "pip picture in picture",
        "Ark Audio Engine": "microphone calls noise echo cancellation",
        "Show divider handles": "customize panes split",
        "Show developer controls on local sites": "developer mode localhost",
        "Software Update": "updates sparkle install on quit relaunch now when idle",
        "Check for Updates…": "check now last checked",
        "Check frequency": "hourly daily weekly schedule",
        "Membership card": "issued anniversary stamps",
        "Tab layout": "toolbar sidebar above below left right top bottom",
        "Sidebar behavior": "toolbar always show hover",
        "Customize tabs": "toolbar",
        "Color scheme": "appearance colour light dark auto",
        "Interface style": "classic glass",
        "Ctrl-Tab switches to recently used tabs": "keyboard shortcuts",
        "Keep window open after last tab closes": "closing tabs private window incognito",
        "Return to the previous tab on close": "closing a tab goes back private window incognito",
        "Clicking the active tab": "click the active tab to rename it edit its address",
        "Show Inspect Element": "developer inspector",
    ]

    private static var audioSearchTerms: [String] {
        #if DEBUG || ARK_CALL_RECORDING
        ["Ark Audio Engine"] + (PatchedWebKit.isActive ? ["Record calls for tuning"] : [])
        #else
        ["Ark Audio Engine"]
        #endif
    }

    struct Pane: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let color: Color
        let items: [String]
        var children: [Pane] = []

        var icon: some View {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 5))
        }
    }

    private static let releaseNoteItems = ["Show what’s new after updates", "What’s New…"]

    // Sidebar order, group breaks and search destinations share the same catalog.
    private static let groups: [[Pane]] = [
        [
            Pane(id: "app", title: "My Ark", symbol: "app", color: .gray, items: [
                "Version",
                "Build",
                "Browser Profile",
                "Current profile",
                "Manage Profiles…",
                "Sync Settings…",
                "About Ark",
                "Membership card",
            ] + (ArkUpdates.isEnabled ? [] : releaseNoteItems)),
        ],
        [
            Pane(id: "general", title: "General", symbol: "gearshape.fill", color: .gray, items: [
                "Make Default",
                "Default browser",
                "Start with a fresh window",
                "Confirm before quitting Ark",
                "Import from Another Browser…",
                "Review Sign-Ins…",
            ], children: ArkUpdates.isEnabled ? [
                Pane(id: ArkUpdates.settingsPane, title: "Software Update", symbol: "arrow.triangle.2.circlepath",
                     color: .gray, items: ["Check for Updates…"] + VxAutomaticUpdatesSection.searchItems + releaseNoteItems),
            ] : []),
            Pane(id: "spaces", title: "Spaces", symbol: "square.stack.fill", color: .purple, items: [
                "Use Command-1–9 for Spaces and Control-1–9 for tabs",
                "Add Space",
            ]),
            Pane(id: "sync", title: "Sync", symbol: "arrow.triangle.2.circlepath", color: .cyan, items: [
                "Folder",
                "Status",
                "Last synced",
                "Choose Shared Folder…",
                "Sync Now",
                "Delete browser data from iCloud…",
                "Spaces, folders and pins",
                "Favorites",
                "Today tabs",
                "History & Archive",
                "Browser preferences",
                "Tabs from other devices",
            ]),
        ],
        [
            Pane(id: "interface", title: "Interface", symbol: "macwindow", color: .blue, items: [
                "Appearance",
                "Color scheme",
                "Interface style",
                "Tint with Space theme",
                "Use glass for pane headers",
                "Toolbar",
                "Tab layout",
                "Sidebar behavior",
                "Customize tabs",
                "Panes",
                "Pane style",
                "Pane header behavior",
                "Show divider handles",
                "Bookmarks",
                "Show bookmarks bar above the page",
                "Show bookmarks in the sidebar",
                "Show bookmark icons without titles",
                "Show bookmarks bar only on new tabs",
            ]),
            Pane(id: "tabs", title: "Tabs", symbol: "rectangle.on.rectangle", color: .indigo, items: [
                "Show the same tabs in every regular window",
                "New tab position",
                "Open links in front beside their source tab",
                "Ctrl-Tab switches to recently used tabs",
                "Skip pinned tabs in the recent-tab switcher",
                "Show background links first in the recent-tab switcher",
                "Load links opened in background tabs when selected",
                "Return to the previous tab on close",
                "Keep window open after last tab closes",
                "Show New Tab content when the last tab closes beside pins",
                "Archive Today tabs after",
                "Unload idle pages after",
                "Previews Settings…",
                "Sidebar previews",
                "Dim sleeping tabs in the sidebar",
                "Keep tab titles high contrast",
                "Show tab shortcut numbers while holding the modifier",
                "Count folded tab groups as one shortcut",
                "Show the active tab’s site in the sidebar",
                "Show pinned tabs as rows and folders",
                "Clicking the active tab",
                "Sidebar tabs",
            ], children: [
                Pane(id: "newTab", title: "New Tab", symbol: "plus.square", color: .mint, items: [
                    "New Tab page",
                    "Show site tiles in New Tab",
                    "Show recent places in New Tab",
                    "Find open tabs in New Tab",
                    "Import Search Home Sites…",
                    "Blank-tab background",
                    "Colour",
                    "Second colour",
                    "Gradient angle",
                    "Choose Background Image…",
                    "Remove Background Image",
                    "Background intensity",
                ]),
            ]),
            Pane(id: "shortcuts", title: "Shortcuts", symbol: "keyboard", color: .gray, items: [
                "Preset",
                "Include Favorites in numbered tab shortcuts",
                "Use the 9 shortcut for the ninth tab",
                "Number keys",
                "Restore Preset",
            ]),
        ],
        [
            Pane(id: "browsing", title: "Browsing", symbol: "globe", color: .blue, items: [
                "Darken light pages in dark appearance",
                "Hide the page while editing an address",
                "Default page zoom",
                "Backspace goes back a page",
                "Show loading line above pages",
                "Open sized site pop-ups in small windows",
                "Reduce Ark animations",
                "Smooth scrolling with a mouse wheel",
                "Fade scrollbars when scrolling stops",
                "Scroll with the middle mouse button",
                "Reduce page-edge bounce",
                "High-refresh pages",
                "Conserve power when on low power or running hot",
            ], children: [
                Pane(id: "routing", title: "Links & Routing", symbol: "arrow.triangle.branch", color: .indigo, items: [
                    "Open links from other apps in",
                    "Ask which Space opens links from other apps",
                    "Go to a tab that's already open",
                    "Open links from other apps in Little Ark",
                    "Offer the current page with Handoff",
                    "Email links open in",
                    "Use Ark for email links from other apps…",
                    "Links from pinned tabs",
                    "Command-click a pin to open a new tab",
                    "Peek at a link with",
                    "Keep Peek with its source tab",
                    "Option-click opens links in Split View",
                    "Open sites in their Space",
                    "Routing sets",
                    "Custom rules",
                    "Source apps",
                ]),
                Pane(id: "audio", title: "Audio & Video", symbol: "waveform", color: .pink, items: [
                    "Require a click before videos play",
                    "Press Escape twice to leave full screen",
                    "Keep the browser window usable during full-screen video",
                    "Float videos when switching tabs or apps",
                    "Also float them when switching Spaces",
                    "Allow Google Meet document picture-in-picture",
                    "Space and arrow keys control videos",
                    "Swipe to snap and dock Mini Player",
                ] + audioSearchTerms),
            ]),
            Pane(id: "search", title: "Search", symbol: "magnifyingglass", color: .orange, items: [
                "Search engine",
                "Shift-Return searches with",
                "Search suggestions as you type",
                "Use only the selected engine for suggestions",
                "Return opens the top matching place",
                "Search shortcuts",
                "Open Ark’s address field from any app",
                "Open launcher results in Little Ark",
                "Address launcher",
            ]),
            Pane(id: "downloads", title: "Downloads", symbol: "arrow.down.circle.fill", color: .green, items: [
                "Download folder",
                "Choose a folder and filename for each download",
                "Open Downloads in",
                "Preview recent downloads when hovering over ⌘",
                "Open Downloads when a download finishes",
                "Save copied page captures to Downloads",
                "Show new system screenshots in Downloads",
            ]),
        ],
        [
            Pane(id: "privacy", title: "Privacy", symbol: "hand.raised.fill", color: .orange, items: [
                "Blocking",
                "Block ads and trackers",
                "Filter lists",
                "Update Now",
                "Decline cookie banners",
                "Try HTTPS first",
                "Remove tracking from links",
                "Remove only advertising click IDs",
                "Blockers off for",
                "Notifications",
                "Allow sites to ask to send notifications",
                "Site permissions",
                "Trusted certificates",
                "Clear history and website data when Ark quits",
                "Clear Cache",
                "Clear History",
            ]),
            Pane(id: "passwords", title: "Passwords", symbol: "key.fill", color: .teal, items: [
                "Apple Passwords and passkeys",
                "Prefer macOS AutoFill",
                "iCloud Passwords",
                "Passkey access",
                "Touch ID",
                "Offer to fill my contact details",
                "Offer saved accounts on sign-in fields",
                "Offer to save submitted passwords",
                "Saved accounts",
                "Require authentication before filling",
                "Import passwords",
                "Sites never asked to save",
            ]),
        ],
        [
            Pane(id: "engine", title: "Advanced", symbol: "gearshape.2.fill", color: .gray, items: [
                "Web engine",
                "Safari extensions from apps",
                "Show Inspect Element",
                "Show developer controls on local sites",
            ], children: [
                Pane(id: "agents", title: "Agents", symbol: AgentIdentity.symbol, color: .blue, items: [
                    "Let coding agents use Ark",
                    "Status",
                    "Seen this session",
                    "Connect Claude Code",
                    "Connect Codex",
                    "Connect Cursor",
                    "Other agents",
                    "URL",
                    "Header",
                    "Allowed until you quit",
                ]),
            ]),
        ],
    ]

    private static let categories = groups.flatMap { $0 }
    static let panes = categories.flatMap { [$0] + $0.children }

    private static func parent(of id: String) -> Pane? {
        categories.first { category in category.children.contains { $0.id == id } }
    }

    private var settingsTint: Color {
        guard tintEnabled, let space = library.activeWindow?.currentSpace else { return .clear }
        return SpacePalette.color(for: space).opacity(0.055)
    }

    @ViewBuilder private func paneView(_ id: String) -> some View {
        let links = SettingsLinks(pages: Self.categories.first { $0.id == id }?.children ?? [], open: open)
        switch id {
        case "app": AppInfoSettings(navigate: open)
        case ArkUpdates.settingsPane where ArkUpdates.isEnabled: SoftwareUpdateSettings()
        case "interface": InterfaceSettings { navigation.open("tabs", target: "Sidebar tabs") }
        case "tabs": TabSettings(links: links)
        case "newTab": NewTabSettings()
        case "browsing": BrowsingSettings(links: links)
        case "search": SearchSettings()
        case "downloads": DownloadSettings()
        case "spaces": SpacesSettings()
        case "routing": SpaceRoutingSettings()
        case "shortcuts": ShortcutSettings()
        case "privacy": PrivacySettings()
        case "passwords": PasswordSettings()
        case "audio": MediaSettings()
        case "sync": SyncSettings()
        case "agents": AgentSettings(searchTarget: page.target)
        case "engine": EngineSettings(links: links)
        default: GeneralSettings(links: links)
        }
    }
}

struct SettingsLinks: View {
    let pages: [SettingsView.Pane]
    let open: (String) -> Void

    var body: some View {
        Section {
            ForEach(pages) { page in
                Button { open(page.id) } label: {
                    HStack(spacing: 9) {
                        page.icon.accessibilityHidden(true)
                        Text(page.title)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .frame(minHeight: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct SoftwareUpdateSettings: View {
    var body: some View {
        Form {
            Section {
                VxUpdateSettingsRow().id("Check for Updates…")
            }
            VxAutomaticUpdatesSection()
            Section("Release Notes") {
                ReleaseNoteSettings()
            }
        }
        .formStyle(.grouped)
    }
}

private struct ReleaseNoteSettings: View {
    @Environment(Library.self) private var library
    @State private var showingReleaseNotes = false
    @AppStorage("ark.releaseNotes.showAfterUpdates") private var showNotesAfterUpdates = true

    var body: some View {
        Toggle("Show what’s new after updates", isOn: $showNotesAfterUpdates).id("Show what’s new after updates")
        Button("What’s New…") { showingReleaseNotes = true }.id("What’s New…")
            .sheet(isPresented: $showingReleaseNotes) {
                ArkReleaseNotes { library.showInfoPage(.releaseNotes) }
            }
    }
}

private struct AppInfoSettings: View {
    @Environment(Library.self) private var library
    let navigate: (String) -> Void

    static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Ark"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ArkMembershipCard().id("Membership card")
                .padding(.leading, 20).padding(.top, 20)
            if #available(macOS 26.0, *) {
                appDetails.scrollContentBackground(.hidden).scrollEdgeEffectHidden(true, for: .top)
            } else {
                appDetails.scrollContentBackground(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
    }

    private var appDetails: some View {
        Form {
            Section {
                if !ArkUpdates.isEnabled {
                    HStack(spacing: 12) {
                        VxAppIcon().frame(width: 40, height: 40)
                        VStack(alignment: .leading) {
                            Text(Self.appName).font(.headline)
                            Text("Installed on this Mac").foregroundStyle(.secondary)
                        }
                    }
                }
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown").id("Version")
                LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Unknown").id("Build")
                if ArkUpdates.isEnabled {
                    VxUpdateStatusLink { navigate(ArkUpdates.settingsPane) }
                }
            }
            Section("Browser Profile") {
                if let space = library.activeWindow?.currentSpace {
                    LabeledContent("Current profile", value: space.isPrivate ? "Private" : library.websiteProfileName(for: space) ?? "Default").id("Current profile")
                }
                Button("Manage Profiles…") { navigate("spaces") }.id("Manage Profiles…")
                Button("Sync Settings…") { navigate("sync") }.id("Sync Settings…")
            }.id("Browser Profile")
            Section("About Ark") {
                if !ArkUpdates.isEnabled { ReleaseNoteSettings() }
                ArkSignupLink()
            }.id("About Ark")
        }
        .formStyle(.grouped)
    }
}

/// Browser appearance controls, presented as the visual choices they affect.
private struct InterfaceSettings: View {
    @AppStorage(ArkAppearance.key) private var appearance = ""
    @AppStorage("ark.sidebar.position") private var sidebarPosition = "left"
    @Environment(Library.self) private var library

    @AppStorage(SpacePalette.sidebarGlassKey) private var glass = true
    @AppStorage("ark.interface.glass") private var glassHeaders = true
    @AppStorage(SpacePalette.tintEnabledKey) private var spaceTint = true
    @AppStorage("ark.panes.compact") private var compact = false
    @AppStorage("ark.panes.focusedHeaderOnly") private var focusedHeaderOnly = false
    @AppStorage("ark.panes.dividerGrip") private var dividerGrip = true
    @AppStorage("ark.bookmarks.bar") private var bookmarksBar = false
    @AppStorage("ark.bookmarks.iconsOnly") private var bookmarksIconsOnly = false
    @AppStorage("ark.bookmarks.sidebar") private var bookmarksSidebar = false
    @AppStorage("ark.bookmarks.newTabOnly") private var bookmarksNewTabOnly = false
    let customizeTabs: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: 9) {
                    heading("Appearance").id("Appearance")
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 17) {
                            VStack(alignment: .leading, spacing: 9) {
                                Text("Color scheme").foregroundStyle(.secondary).id("Color scheme")
                                HStack(spacing: 12) {
                                    appearanceChoice("Auto", value: "")
                                    appearanceChoice("Light", value: "light")
                                    appearanceChoice("Dark", value: "dark")
                                }
                            }
                            Divider()
                            VStack(alignment: .leading, spacing: 9) {
                                Text("Interface style").foregroundStyle(.secondary).id("Interface style")
                                HStack(spacing: 12) {
                                    styleChoice("Classic", translucent: false)
                                    styleChoice("Glass", translucent: true)
                                }
                            }
                        }
                        .padding(.horizontal, 5)
                        .padding(.top, 12).padding(.bottom, 8)
                        Divider()
                        switchRow("Tint with Space theme", isOn: $spaceTint).id("Tint with Space theme")
                        Divider()
                        switchRow("Use glass for pane headers", isOn: $glassHeaders).id("Use glass for pane headers")
                    }
                    .modifier(InterfaceCard())
                    Label("Auto follows your Mac. A Space can use its own appearance.", systemImage: "info.circle")
                        .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 10)
                }
                VStack(alignment: .leading, spacing: 9) {
                    heading("Toolbar").id("Toolbar")
                    VStack(spacing: 0) {
                        settingRow("Tab layout") {
                            segments("Tab layout", selection: $sidebarPosition, options: [
                                ("top", "Above", "rectangle.topthird.inset.filled"),
                                ("left", "Left", "sidebar.left"), ("right", "Right", "sidebar.right"),
                                ("bottom", "Below", "rectangle.bottomthird.inset.filled"),
                            ])
                        }.frame(minHeight: 44).id("Tab layout")
                        Divider()
                        settingRow("Sidebar behavior") {
                            Picker("Sidebar behavior", selection: Binding(get: {
                                library.activeWindow?.isSidebarDocked ?? Preferences.sidebarDocked
                            }, set: { docked in
                                if let window = library.activeWindow {
                                    window.setSidebarDocked(docked)
                                } else { Preferences.sidebarDocked = docked }
                            })) {
                                Text("Always show").tag(true)
                                Text("Reveal on hover").tag(false)
                            }.labelsHidden().menuStyle(.borderlessButton).fixedSize()
                        }.frame(minHeight: 38).id("Sidebar behavior")
                        Divider()
                        Button(action: customizeTabs) {
                            settingRow("Customize tabs") {
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }
                            .frame(minHeight: 38)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id("Customize tabs")
                    }.modifier(InterfaceCard())
                }
                VStack(alignment: .leading, spacing: 9) {
                    heading("Panes").id("Panes")
                    VStack(spacing: 0) {
                        settingRow("Pane style") {
                            segments("Pane style", selection: $compact, options: [
                                (false, "Comfortable", "rectangle.grid.2x2"), (true, "Compact", "square.grid.2x2"),
                            ])
                        }.frame(minHeight: 44).id("Pane style")
                        Divider()
                        settingRow("Pane header behavior") {
                            Picker("Pane header behavior", selection: $focusedHeaderOnly) {
                                Text("Always show").tag(false)
                                Text("Focused pane only").tag(true)
                            }.labelsHidden().menuStyle(.borderlessButton).fixedSize()
                        }.frame(minHeight: 38).id("Pane header behavior")
                        Divider()
                        switchRow("Show divider handles", isOn: $dividerGrip).id("Show divider handles")
                    }.modifier(InterfaceCard())
                }
                VStack(alignment: .leading, spacing: 9) {
                    heading("Bookmarks").id("Bookmarks")
                    VStack(spacing: 0) {
                        switchRow("Show bookmarks bar above the page", isOn: $bookmarksBar).id("Show bookmarks bar above the page")
                        if bookmarksBar {
                            Divider()
                            switchRow("Show bookmarks in the sidebar", isOn: $bookmarksSidebar).id("Show bookmarks in the sidebar")
                            Divider()
                            switchRow("Show bookmark icons without titles", isOn: $bookmarksIconsOnly).id("Show bookmark icons without titles")
                            Divider()
                            switchRow("Show bookmarks bar only on new tabs", isOn: $bookmarksNewTabOnly).id("Show bookmarks bar only on new tabs")
                                .disabled(bookmarksSidebar)
                        }
                    }.modifier(InterfaceCard())
                }
            }
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 20)
        }
        .toggleStyle(.switch)
    }

    private func settingRow<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(title)
            Spacer()
            control()
        }
    }

    private func switchRow(_ title: String, isOn: Binding<Bool>) -> some View {
        settingRow(title) {
            Toggle(title, isOn: isOn).labelsHidden().controlSize(.mini)
        }.frame(minHeight: 38)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.headline).padding(.leading, 10)
    }

    /// Keep the symbol and label visible together, including at the smallest Settings width.
    private func segments<Value: Hashable>(_ title: String, selection: Binding<Value>,
                                            options: [(value: Value, title: String, symbol: String)]) -> some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                Button {
                    selection.wrappedValue = option.value
                } label: {
                    Label(option.title, systemImage: option.symbol)
                        .labelStyle(.titleAndIcon)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background {
                            if selection.wrappedValue == option.value {
                                Capsule().fill(Color(nsColor: .controlBackgroundColor))
                                    .overlay { Capsule().strokeBorder(.primary.opacity(0.22), lineWidth: 0.5) }
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(.primary.opacity(0.07), in: Capsule())
        .accessibilityRepresentation {
            Picker(title, selection: selection) {
                ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
            }
            .pickerStyle(.segmented)
        }
    }

    private struct InterfaceCard: ViewModifier {
        func body(content: Content) -> some View {
            content.padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func styleChoice(_ title: String, translucent: Bool) -> some View {
        choice(title, selected: glass == translucent, action: { glass = translucent }) {
            Circle().fill(.white.opacity(translucent ? 0.86 : 1)).frame(width: 40, height: 40)
        }
    }

    private func appearanceChoice(_ title: String, value: String) -> some View {
        choice(title, selected: appearance == value, action: {
            appearance = value
            ArkAppearance.apply(value)
        }) { appearancePreview(value) }
    }

    private func choice<Preview: View>(_ title: String, selected: Bool, action: @escaping () -> Void,
                                       @ViewBuilder preview: () -> Preview) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    LinearGradient(colors: [.cyan, .blue, Color(red: 0.02, green: 0.24, blue: 0.66)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Rectangle().fill(.white.opacity(0.11)).rotationEffect(.degrees(32)).offset(x: -55)
                    Rectangle().fill(.black.opacity(0.10)).rotationEffect(.degrees(45)).offset(x: 75)
                    preview()
                }
                    .frame(minWidth: 75, maxWidth: 109)
                    .frame(height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 15)
                            .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
                            .padding(-4)
                    }
                Text(title).font(.callout.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) appearance")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func appearancePreview(_ value: String) -> some View {
        miniatureWindow(dark: value == "dark")
            .overlay {
                if value.isEmpty {
                    miniatureWindow(dark: true)
                        .mask(alignment: .trailing) {
                            Path { path in
                                path.move(to: CGPoint(x: 27, y: 0))
                                path.addLine(to: CGPoint(x: 44, y: 0))
                                path.addLine(to: CGPoint(x: 44, y: 41))
                                path.addLine(to: CGPoint(x: 14, y: 41))
                                path.closeSubpath()
                            }
                        }
                }
            }
            .accessibilityHidden(true)
    }

    private func miniatureWindow(dark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 2) {
                ForEach([Color.red, .yellow, .green], id: \.self) { color in
                    Circle().fill(color).frame(width: 4, height: 4)
                }
            }
            RoundedRectangle(cornerRadius: 3).fill(dark ? Color.black.opacity(0.65) : Color.white.opacity(0.8))
                .frame(height: 14)
            HStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 3).fill(dark ? Color.black.opacity(0.5) : Color.white.opacity(0.6))
                RoundedRectangle(cornerRadius: 3).fill(dark ? Color.black.opacity(0.5) : Color.white.opacity(0.6))
            }.frame(height: 10)
        }
        .padding(4)
        .frame(width: 44, height: 41)
        .background(dark ? Color(red: 0.12, green: 0.16, blue: 0.26) : Color(red: 0.77, green: 0.88, blue: 0.97),
                    in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(.black.opacity(0.18), lineWidth: 0.5)
        }
    }
}

private struct SyncSettings: View {
    @Environment(Library.self) private var library
    @State private var confirmCloudSync = false
    @State private var confirmCloudErase = false
    @State private var choosingFolder = false
    @State private var errorMessage: String?

    private var isSyncing: Bool {
        if case .syncing = library.syncCoordinator.state { return true }
        return false
    }

    private var status: String {
        switch library.syncCoordinator.state {
        case .off: "Off"
        case .ready: "Ready"
        case .syncing: "Syncing…"
        case .synced: "Synced"
        case .failed(let message): message
        }
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Folder", value: library.syncCoordinator.folderName ?? "Not configured").id("Folder")
                LabeledContent("Status", value: status).id("Status")
                if let date = library.syncCoordinator.lastSyncedAt {
                    LabeledContent("Last synced", value: date.formatted(.relative(presentation: .named))).id("Last synced")
                }
                Button("Choose Shared Folder…", systemImage: "folder") { choosingFolder = true }.id("Choose Shared Folder…")
                Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await library.syncNow() }
                }.id("Sync Now")
                .disabled(!library.syncCoordinator.isConfigured || isSyncing)
                if BrowserCloudBridge.containerIdentifier != nil {
                    Button(library.syncCoordinator.usesCloud ? "Disconnect iCloud" : "Sync with private iCloud…") {
                        if library.syncCoordinator.usesCloud {
                            Task { await library.syncCoordinator.setCloudEnabled(false) }
                        } else { confirmCloudSync = true }
                    }
                    .confirmationDialog("Sync Ark with iCloud?", isPresented: $confirmCloudSync, titleVisibility: .visible) {
                        Button("Start Sync") {
                            Task {
                                await library.syncCoordinator.setCloudEnabled(true)
                                if library.syncCoordinator.usesCloud { await library.syncNow() }
                            }
                        }
                    } message: {
                        Text("Sync Spaces, pins, favorites and preferences. Today tabs will mirror across devices, including closures. History & Archive stays off. This replaces shared-folder sync.")
                    }
                    .disabled(isSyncing || library.syncCoordinator.connectingCloud)
                    if library.syncCoordinator.usesCloud {
                        Button("Delete browser data from iCloud…", role: .destructive) { confirmCloudErase = true }.id("Delete browser data from iCloud…")
                            .disabled(isSyncing || library.syncCoordinator.connectingCloud)
                            .alert("Delete browser data from iCloud?", isPresented: $confirmCloudErase) {
                                Button("Cancel", role: .cancel) { }
                                Button("Delete", role: .destructive) { Task { await library.syncCoordinator.eraseCloudData() } }
                            } message: {
                                Text("This removes synced browser data from iCloud. Your membership card, local browser data and shared folders stay intact. Other devices stop syncing browser data on their next sync.")
                            }
                    }
                }
                if library.syncCoordinator.isConfigured {
                    Button("Disconnect", role: .destructive) { library.syncCoordinator.disconnect() }
                }
            }
            SyncOptionsView(coordinator: library.syncCoordinator, sync: { await library.syncNow() })
            Section("Tabs from other devices") {
                if library.syncCoordinator.otherDevices.isEmpty {
                    Text(library.syncCoordinator.sharesOpenTabs
                         ? "No other devices are sharing Today tabs yet."
                         : "Choose Show tabs from other devices under Today tabs to see shared links here.")
                        .foregroundStyle(.secondary)
                }
                ForEach(library.syncCoordinator.otherDevices) { device in
                    VStack(alignment: .leading, spacing: 8) {
                        Label(device.name, systemImage: "desktopcomputer")
                            .font(.headline)
                        ForEach(device.spaces) { space in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(space.name).font(.subheadline).foregroundStyle(.secondary)
                                ForEach(space.tabs) { tab in
                                    Button {
                                        open(tab.url, from: space.id)
                                    } label: {
                                        Label(tab.title, systemImage: "arrow.up.right.square")
                                            .lineLimit(1)
                                    }
                                    .buttonStyle(.link)
                                }
                            }
                        }
                        Text("Updated \(device.updatedAt.formatted(.relative(presentation: .named)))")
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 4)
                }
            }.id("Tabs from other devices")
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case .failure(let error) = result, error is CancellationError { return }
            do {
                try library.syncCoordinator.selectFolder(result.get())
                Task { await library.syncNow() }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        .alert("Ark Sync", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func open(_ url: URL, from spaceID: UUID) {
        guard let browser = library.activeWindow else { return }
        let target = browser.regularSpaces.first { $0.id == spaceID } ?? browser.currentSpace
        browser.newTab(url: url, in: target, source: .link)
        browser.nsWindow?.makeKeyAndOrderFront(nil)
    }
}

@MainActor
private struct SpacesSettings: View {
    @Environment(Library.self) private var browser
    @State private var spacePendingDeletion: Space?
    @State private var scrollPosition = ScrollPosition()
    @AppStorage(Preferences.spacesOnCommandKey) private var spacesOnCommand = false
    /// The space being dragged by its handle, how far it has moved, and the slot it would drop into.
    @State private var dragging: UUID?
    @State private var dragOffset: CGFloat = 0
    @State private var target: Int?
    private static let rowHeight: CGFloat = 44

    var body: some View {
        // Reordering is by the handle only, so a click in the name field focuses it straight away (a List
        // makes the whole row draggable and holds every click while it decides). The dragged row lifts and
        // follows the pointer; the rows it passes slide out of its way.
        let spaces = browser.regularSpaces
        ScrollView {
            VStack(spacing: 14) {
                Toggle("Use Command-1–9 for Spaces and Control-1–9 for tabs", isOn: $spacesOnCommand).id("Use Command-1–9 for Spaces and Control-1–9 for tabs")
                    .onChange(of: spacesOnCommand) { _, _ in
                        DispatchQueue.main.async { NumberedShortcuts.refreshMenus() }
                    }
                VStack(spacing: 0) {
                    ForEach(Array(spaces.enumerated()), id: \.element.id) { i, space in
                        let lifted = dragging == space.id
                        SpaceEditor(space: space,
                                    onDelete: { spacePendingDeletion = space },
                                    onDrag: { drag(space.id, from: i, by: $0, count: spaces.count) },
                                    onDrop: { drop(from: i) })
                            .padding(.horizontal, 12)
                            .frame(height: Self.rowHeight)
                            .background {
                                if lifted {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(.background)
                                        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                                }
                            }
                            .offset(y: lifted ? dragOffset : shift(for: i))
                            .zIndex(lifted ? 1 : 0)
                    }
                }
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 12, style: .continuous))
            }
            .padding(20)
        }
        .scrollPosition($scrollPosition)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    browser.addSpace()
                    scrollPosition.scrollTo(edge: .bottom)
                } label: {
                    Label("Add Space", systemImage: SpaceSymbolView.newSpaceIcon)
                        .labelStyle(.titleAndIcon)
                }
                .id("Add Space")
            }
        }
        .confirmSpaceDeletion($spacePendingDeletion, in: browser)
    }

    /// How far a row slides to make room for the dragged one.
    private func shift(for i: Int) -> CGFloat {
        guard let id = dragging, let target, let from = browser.regularSpaces.firstIndex(where: { $0.id == id })
        else { return 0 }
        if from < target, i > from, i <= target { return -Self.rowHeight }
        if target < from, i >= target, i < from { return Self.rowHeight }
        return 0
    }

    private func drag(_ id: UUID, from: Int, by y: CGFloat, count: Int) {
        if dragging == nil { dragging = id }
        dragOffset = y
        let next = max(0, min(count - 1, from + Int((y / Self.rowHeight).rounded())))
        if next != target { withAnimation(Motion.snappy) { target = next } }
    }

    private func drop(from: Int) {
        let to = target ?? from
        // Settle the lifted row into its slot, then reorder without animation so nothing jumps.
        withAnimation(Motion.snappy) { dragOffset = CGFloat(to - from) * Self.rowHeight }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) {
                if to != from { browser.moveSpaces(fromOffsets: [from], toOffset: to > from ? to + 1 : to) }
                dragging = nil
                dragOffset = 0
                target = nil
            }
        }
    }
}

@MainActor
private struct SpaceEditor: View {
    @State private var sharing: CollectionSnapshot?
    @Environment(Library.self) private var browser
    @Bindable var space: Space
    @State private var websiteProfileDraft: WebsiteProfileDraft?
    @State private var pendingProfileChange: SpaceProfileChange?
    @State private var deletingProfileID: UUID?
    @State private var confirmingProfileDeletion = false
    let onDelete: () -> Void
    /// The handle's drag: how far it has moved down (negative is up), then the drop.
    let onDrag: (CGFloat) -> Void
    let onDrop: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .frame(width: 16, height: 26)
                .contentShape(.rect)
                .help("Drag to reorder")
                .accessibilityHidden(true)
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { onDrag($0.translation.height) }
                    .onEnded { _ in onDrop() })
            SpaceIconPicker(symbol: $space.symbol) { browser.scheduleSave() }
            TextField("Name", text: $space.name, prompt: Text("Name"))
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .onSubmit { browser.scheduleSave() }
            SpaceThemeButton(space: space) { browser.scheduleSave() }
                .padding(.horizontal, 4)
            if space.id != Preferences.agentSpaceID { profileMenu }
            if space.id != Preferences.agentSpaceID,
               let archive = SpaceLinkArchive(space: space, websiteProfileName: browser.websiteProfileName(for: space)) {
                CollectionShareMenu("Share", archive: archive) {
                    sharing = CollectionSnapshot(id: space.id, archive: archive)
                }
                .sheet(item: $sharing) { CollectionLinkSheet($0) }
                .controlSize(.small)
            }
            Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .disabled(browser.regularSpaces.count < 2)
                .accessibilityLabel("Delete \(space.name)")
                .help("Delete space and its tabs")
        }
        .onChange(of: space.name) { browser.scheduleSave() }
        .editWebsiteProfile($websiteProfileDraft, in: browser)
        .confirmProfileChange($pendingProfileChange, in: browser)
        .confirmationDialog("Delete Website Profile?", isPresented: $confirmingProfileDeletion, titleVisibility: .visible) {
            Button("Delete Profile", role: .destructive) {
                guard let id = deletingProfileID else { return }
                Task { await browser.deleteWebsiteProfile(id) }
                deletingProfileID = nil
            }
            Button("Cancel", role: .cancel) { deletingProfileID = nil }
        } message: {
            Text("Spaces using this profile return to Default. Its sign-ins, site data, history, favorites, and bookmarks will be deleted from this Mac.")
        }
    }

    private var profileMenu: some View {
        let selected = browser.settings.websiteProfiles.first { $0.id == space.websiteProfileID }
        return Menu {
            Picker("Website Profile", selection: Binding(
                get: { space.websiteProfileID },
                set: { pendingProfileChange = SpaceProfileChange(space, to: $0) }
            )) {
                Text("Default Profile").tag(UUID?.none)
                ForEach(browser.settings.websiteProfiles) { profile in
                    Text(profile.name).tag(Optional(profile.id))
                }
            }
            Picker("New Documents", selection: Binding(
                get: { browser.settings.newDocumentProvider(for: space.websiteProfileID) },
                set: { provider in
                    if browser.settings.setNewDocumentProvider(provider, for: space.websiteProfileID) { browser.scheduleSave() }
                }
            )) {
                Text("None").tag(Optional<NewDocumentProvider>.none)
                ForEach(NewDocumentProvider.allCases, id: \.self) { provider in
                    Text(provider.title).tag(Optional(provider))
                }
            }
            Divider()
            Button("New Website Profile…") {
                websiteProfileDraft = WebsiteProfileDraft(for: space)
            }
            if let selected {
                let profileIndex = browser.settings.websiteProfiles.firstIndex { $0.id == selected.id }
                Button("Move \(selected.name) Up") {
                    browser.moveWebsiteProfile(selected.id, by: -1)
                }
                .disabled(profileIndex == nil || profileIndex == 0)
                Button("Move \(selected.name) Down") {
                    browser.moveWebsiteProfile(selected.id, by: 1)
                }
                .disabled(profileIndex == nil || profileIndex == browser.settings.websiteProfiles.count - 1)
                Button("Rename \(selected.name)…") {
                    websiteProfileDraft = WebsiteProfileDraft(for: space, renaming: selected)
                }
                Button("Delete \(selected.name)…", role: .destructive) {
                    deletingProfileID = selected.id
                    confirmingProfileDeletion = true
                }
            }
        } label: {
            Label(selected?.name ?? "Default", systemImage: "person.crop.circle")
                .lineLimit(1)
        }
        .frame(maxWidth: 110)
        .controlSize(.small)
        .help("Website Profile for \(space.name)")
    }
}

/// The space's icon as a small square well; clicking it opens a grid of icons to pick from.
private struct SpaceIconPicker: View {
    @Binding var symbol: String
    let onPick: () -> Void
    @State private var open = false
    @State private var hovering = false

    var body: some View {
        Button { open.toggle() } label: {
            SpaceSymbolView(symbol)
                .font(.system(size: 13))
                .frame(width: 26, height: 26)
                .background(.quaternary.opacity(hovering || open ? 1 : 0.6), in: .rect(cornerRadius: 6, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Change icon")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            SpaceIconGrid(symbol: $symbol) { onPick(); open = false }
        }
    }
}

struct SpaceIconGrid: View {
    @Binding var symbol: String
    let onPick: () -> Void
    var body: some View {
        let isEmoji = symbol.hasPrefix("emoji:") || (symbol.count == 1 &&
            symbol.unicodeScalars.contains { $0.properties.isEmoji && !$0.isASCII })
        let current = symbol == "circle.fill" ? nil : (isEmoji ? symbol : "symbol:" + symbol)
        SidebarIconPicker(current: current, resetLabel: "Use Default Space Icon", symbols: SpacePalette.symbols) { selection in
            if let selection, selection.hasPrefix("symbol:") { symbol = String(selection.dropFirst(7)) }
            else { symbol = selection ?? "circle.fill" }
            onPick()
        }
    }
}

private struct PrivacySettings: View {
    @AppStorage(HTTPSFirst.preference) private var httpsFirst = true
    @AppStorage(WebKitEngine.siteNotificationsEnabledKey) private var siteNotificationsEnabled = true
    @Environment(Library.self) private var browser
    @State private var clearing = false
    @State private var permissionSearch = ""

    var body: some View {
        @Bindable var browser = browser
        Form {
            Section("Blocking") {
                Toggle("Block ads and trackers", isOn: $browser.settings.blockContent).id("Block ads and trackers")
                if browser.settings.blockContent {
                    ForEach(FilterGroup.allCases) { group in
                        Toggle(isOn: Binding(
                            get: { browser.settings.filterGroups.contains(group) },
                            set: { on in
                                if on { browser.settings.filterGroups.insert(group) } else { browser.settings.filterGroups.remove(group) }
                            })) {
                            VStack(alignment: .leading) {
                                Text(group.title)
                                Text(group.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.leading, 12)
                    }
                    LabeledContent("Filter lists") {
                        HStack {
                            if browser.filterStatus.isUpdating {
                                ProgressView().controlSize(.small)
                            } else if let date = browser.filterStatus.lastUpdated {
                                Text("\(browser.filterStatus.ruleCount.formatted()) rules, updated \(date.formatted(.relative(presentation: .named)))")
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Starter list").foregroundStyle(.secondary)
                            }
                            if ContentBlocker.rulesBaseURL != nil {
                                Button("Update Now") { Task { await browser.updateFilters(force: true) } }.id("Update Now")
                                    .disabled(browser.filterStatus.isUpdating)
                            }
                        }
                    }.id("Filter lists")
                    if let error = browser.filterStatus.error {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
                Toggle("Decline cookie banners", isOn: $browser.settings.declineCookieBanners).id("Decline cookie banners")
                Toggle("Try HTTPS first", isOn: $httpsFirst).id("Try HTTPS first")
                Toggle("Remove tracking from links", isOn: $browser.settings.cleanLinks).id("Remove tracking from links")
                if browser.settings.cleanLinks {
                    Toggle("Remove only advertising click IDs", isOn: $browser.settings.cleanClickIDsOnly).id("Remove only advertising click IDs")
                }
                Toggle(isOn: $browser.globalPrivacyControl) {
                    VStack(alignment: .leading) {
                        Text("Ask sites not to sell or share my data")
                        Text("Private tabs always request Global Privacy Control. Changes apply on the next page load.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.id("Blocking")
            if !browser.settings.blockingDisabledHosts.isEmpty {
                Section("Blockers off for") {
                    ForEach(browser.settings.blockingDisabledHosts.sorted(), id: \.self) { host in
                        HStack {
                            Text(host)
                            Spacer()
                            Button("Remove") { browser.settings.blockingDisabledHosts.remove(host) }
                                .buttonStyle(.borderless)
                        }
                    }
                }.id("Blockers off for")
            }
            Section("Notifications") {
                Toggle("Allow sites to ask to send notifications", isOn: $siteNotificationsEnabled).id("Allow sites to ask to send notifications")
                Text("Turning this off stops site notifications. Existing site choices are kept; pages may need reloading to show the updated permission.")
                    .font(.caption).foregroundStyle(.secondary)
            }.id("Notifications")
            if !browser.settings.sitePermissions.isEmpty {
                Section("Site permissions") {
                    TextField("Find a site", text: $permissionSearch)
                        .textFieldStyle(.roundedBorder)
                    ForEach(browser.settings.sitePermissions.keys.sorted().filter {
                        permissionSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || $0.localizedCaseInsensitiveContains(permissionSearch.trimmingCharacters(in: .whitespacesAndNewlines))
                    }, id: \.self) { host in
                        HStack {
                            DisclosureGroup {
                                ForEach((browser.settings.sitePermissions[host] ?? [:]).keys.sorted(), id: \.self) { key in
                                    HStack {
                                        Text(permissionTitle(key))
                                        Spacer()
                                        let isOpenChoice = TabController.isOpenAppKey(key)
                                        Text(isOpenChoice
                                             ? ((browser.settings.sitePermissions[host]?[key] ?? false) ? "Always Open" : "Don’t Open")
                                             : ((browser.settings.sitePermissions[host]?[key] ?? false) ? "Allowed" : "Denied"))
                                            .foregroundStyle(.secondary)
                                        Button("Reset") {
                                            browser.setSitePermission(key, nil, for: host, isPrivate: false)
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                }
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(host)
                                    Text(summary(browser.settings.sitePermissions[host] ?? [:]))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("Forget") { browser.forgetPermissions(for: host) }
                                .buttonStyle(.borderless)
                        }
                    }
                }.id("Site permissions")
            }
            if !browser.settings.certificateExceptions.isEmpty {
                Section("Trusted certificates") {
                    ForEach(browser.settings.certificateExceptions.keys.sorted(), id: \.self) { site in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(site.hasSuffix(":443") ? String(site.dropLast(4)) : site)
                                Text("Trusted with Visit Anyway").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Forget") { browser.settings.certificateExceptions[site] = nil }
                                .buttonStyle(.borderless)
                        }
                    }
                }.id("Trusted certificates")
            }
            Section {
                Toggle("Clear history and website data when Ark quits", isOn: $browser.clearDataOnQuit).id("Clear history and website data when Ark quits")
                Button("Clear Cache") {
                    Task { await browser.clearCache(); browser.activeWindow?.showToast("Cache cleared") }
                }.id("Clear Cache")
                Button("Clear History", role: .destructive) {
                    Task { await browser.clearHistory(); browser.activeWindow?.showToast("History cleared") }
                }.id("Clear History")
                Button(clearing ? "Clearing…" : "Clear Cookies and Website Data", role: .destructive) {
                    clearing = true
                    Task {
                        await browser.clearWebsiteData()
                        clearing = false
                        browser.activeWindow?.showToast("Website data cleared")
                    }
                }
                .disabled(clearing)
            } footer: {
                Text("Clearing website data signs you out of sites in regular profiles. Private website data is cleared when the last private tab closes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private static func title(_ permission: EnginePermission) -> String {
        switch permission {
        case .camera: "Camera"
        case .microphone: "Microphone"
        case .cameraAndMicrophone: "Camera and microphone"
        case .location: "Location"
        case .notifications: "Notifications"
        case .screen: "Screen sharing"
        }
    }

    private func permissionTitle(_ key: String) -> String {
        if let permission = EnginePermission(rawValue: key) { return Self.title(permission) }
        return key.hasPrefix("open:") || key.hasPrefix("app:")
            ? "Open in \(TabController.appName(forScheme: String(key.dropFirst(key.hasPrefix("open:") ? 5 : 4))))"
            : key
    }

    private func summary(_ perms: [String: Bool]) -> String {
        var perms = perms
        // A combined camera-and-mic answer covers the single ones saved alongside it.
        if let both = perms[EnginePermission.cameraAndMicrophone.rawValue] {
            for single in [EnginePermission.camera, .microphone] where perms[single.rawValue] == both {
                perms[single.rawValue] = nil
            }
        }
        var parts = perms.filter { !TabController.isOpenAppKey($0.key) }.sorted { $0.key < $1.key }.map { k, v in
            let name = EnginePermission(rawValue: k).map(Self.title)
                ?? k
            return "\(name): \(v ? "Allowed" : "Denied")"
        }
        for (scheme, open) in TabController.openAppAnswers(perms).sorted(by: { $0.key < $1.key }) {
            let app = TabController.appName(forScheme: scheme)
            parts.append(open ? "Always opens in \(app)" : "Doesn’t open \(app)")
        }
        return parts.joined(separator: ", ")
    }
}

/// Settings › Browsing › Audio & Video. The Ark Audio Engine is Ark's own WebKit with call audio built in (echo removal, noise
/// reduction, a steady mic level), on by default where this Mac can run it (Mac/Sources/PatchedWebKit.swift). Off, or
/// where it can't run, calls use WebKit's default audio engine (Apple's, as in Safari). The engine is chosen when Ark starts.
private struct MediaSettings: View {
    /// What the next launch will do (the running one was decided at launch).
    @State private var engineOn = PatchedWebKit.enabled
    #if DEBUG || ARK_CALL_RECORDING
    @State private var recordCalls = CallRecordings.enabled
    @State private var recordingCount = 0
    @State private var confirmDelete = false
    #endif

    var body: some View {
        Form {
            Section {
                // Where it can't run, the switch shows off (greyed out) whatever the saved choice is.
                Toggle(isOn: PatchedWebKit.engineAvailable ? $engineOn : .constant(false)) {
                    HStack {
                        Text("Ark Audio Engine")
                        Spacer()
                        Text("Model Intelligence v1.1")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                    .accessibilityLabel("Ark Audio Engine")
                    .id("Ark Audio Engine")
                    .onChange(of: engineOn) { _, on in PatchedWebKit.enabled = on }
                    .disabled(!PatchedWebKit.engineAvailable)
                if let note = PatchedWebKit.engineNote(wantsOn: engineOn) {
                    Text(note).foregroundStyle(.secondary)
                }
            } header: {
                Text("Audio")
            } footer: {
                Text("Improves echo and noise cancellation on meetings. Turn it off to use WebKit's default audio engine.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            VideoSettingsSections()
            #if DEBUG || ARK_CALL_RECORDING
            // Development and the local daily build only: compiled out of release builds.
            if PatchedWebKit.isActive {
                Section {
                    Toggle("Record calls for tuning", isOn: $recordCalls).id("Record calls for tuning")
                        .onChange(of: recordCalls) { _, on in CallRecordings.enabled = on }
                    HStack {
                        Text(recordingCount == 0 ? "No recordings" : "\(recordingCount) recording\(recordingCount == 1 ? "" : "s")")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Show") { CallRecordings.reveal() }
                        Button("Delete…") { confirmDelete = true }.disabled(recordingCount == 0)
                    }
                } header: {
                    Text("Development")
                } footer: {
                    Text("Saves each call's audio on this Mac: your microphone, what the call played through your speakers and what Ark sent, up to \(CallRecordings.minutesPerCall) minutes per call, the newest \(CallRecordings.keep) calls kept. For measuring echo and tuning; nothing is uploaded. Starts with the next launch of Ark.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .confirmationDialog("Move all call recordings to the Trash?", isPresented: $confirmDelete) {
                    Button("Move to Trash", role: .destructive) { CallRecordings.deleteAll(); recordingCount = CallRecordings.recordings.count }
                }
            }
            #endif
        }
        .formStyle(.grouped)
        #if DEBUG || ARK_CALL_RECORDING
        .onAppear { recordingCount = CallRecordings.recordings.count }
        #endif
    }
}

/// Settings › Advanced: which engine is running, and the switches only some people want.
private struct EngineSettings: View {
    let links: SettingsLinks
    @Environment(Library.self) private var browser

    var body: some View {
        let info = browser.engine.info
        Form {
            links
            DeveloperToolsCatalogSection {
                guard let tab = browser.activeWindow?.currentTab else { return nil }
                return browser.existingController(for: tab)?.page.view as? WKWebView
            }
            Section {
                LabeledContent("Web engine", value: "\(info.name) (\(info.version))").id("Web engine")
            }
            if info.capabilities.contains(.webExtensions) {
                Section {
                    Toggle("Safari extensions from apps", isOn: Bindable(browser).useSafariExtensions).id("Safari extensions from apps")
                } footer: {
                    Text("Experimental. Most Safari extensions need their app, which doesn't work in Ark, so add the Chrome Web Store version from the Library instead.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if info.capabilities.contains(.developerTools) {
                Section {
                    Toggle("Show Inspect Element", isOn: Bindable(browser).developerTools).id("Show Inspect Element")
                    Toggle("Show developer controls on local sites", isOn: Binding(
                        get: { browser.settings.developerModeLocalSites },
                        set: { browser.settings.developerModeLocalSites = $0 })).id("Show developer controls on local sites")
                } footer: {
                    Text("Adds Inspect Element to the right-click menu on pages, for web developers.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Extensions

/// What an extension will be able to do, in plain words, before it runs. Laid out like a macOS
/// alert: icon and question centred, the details in a card that scrolls when they run long, and two
/// large rounded glass buttons side by side.
struct AddExtensionSheet: View {
    let preview: Library.ExtensionPreview
    let add: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                ExtensionIcon(image: preview.icon, size: 64)
                    .padding(.bottom, 4)
                Text("Add \u{201C}\(preview.item.name)\u{201D} to Ark?")
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(preview.item.source.label) · Version \(preview.item.version)")
                    .font(.callout).foregroundStyle(.secondary)
                if preview.item.isApplePasswordsExtension {
                    Label("Apple verification required for AutoFill", systemImage: "key")
                        .font(.caption).foregroundStyle(.secondary)
                } else if preview.item.source.isFromStore {
                    VerifiedTag(isVerified: preview.isVerified)
                }
            }
            if !preview.permissions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("It will be able to").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    ViewThatFits(in: .vertical) {
                        permissionList
                        ScrollView { permissionList }.scrollIndicators(.automatic)
                    }
                    .frame(maxHeight: 240)
                    .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 14))
                }
            }
            if preview.item.source.isFromStore {
                Text("Ark keeps it up to date, and asks again if an update wants more.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button(action: cancel) { Text("Not Now").frame(maxWidth: .infinity) }
                    .buttonStyle(.glass)
                    .keyboardShortcut(.cancelAction)
                Button(action: add) { Text("Add Extension").frame(maxWidth: .infinity) }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .buttonBorderShape(.capsule)
        }
        .padding(24)
        .frame(width: 400)
    }

    private var permissionList: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(preview.permissions, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: line.symbol)
                        .foregroundStyle(.tint)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(line.text).fixedSize(horizontal: false, vertical: true)
                        if !line.sites.isEmpty {
                            Text(line.sites.joined(separator: "\n"))
                                .font(.caption).foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .font(.callout)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An extension's own icon, or a puzzle piece while it has none.
struct ExtensionIcon: View {
    let image: NSImage?
    var size: CGFloat = 32

    var body: some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                .frame(width: size, height: size)
        } else {
            Image(systemName: "puzzlepiece.extension.fill")
                .font(.system(size: size * 0.5))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
                .background(.quaternary, in: .rect(cornerRadius: size * 0.22))
        }
    }
}

/// "Works in Ark" for extensions checked end to end, a quieter "Not tested in Ark yet" otherwise.
struct VerifiedTag: View {
    let isVerified: Bool

    var body: some View {
        // Only the seal carries the colour; the words stay in the normal label colour on a neutral
        // capsule, so they read in light and dark mode (green on green didn't).
        Label {
            Text(isVerified ? "Works in Ark" : "Not tested in Ark yet")
                .foregroundStyle(isVerified ? Color.primary : Color.secondary)
        } icon: {
            Image(systemName: isVerified ? "checkmark.seal.fill" : "questionmark.circle")
                .foregroundStyle(isVerified ? Color.green : Color.secondary)
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(.quaternary, in: .capsule)
    }
}

// MARK: - Agents

private struct AgentSetupPicker: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(AgentClient.allCases) { client in
                AgentButton(agent: client, selected: selection == client.rawValue) {
                    selection = client.rawValue
                }
            }
            AgentButton(agent: nil, selected: selection == AgentButton.other) {
                selection = AgentButton.other
            }
        }
        .accessibilityRepresentation {
            Picker("Connect an Agent", selection: $selection) {
                ForEach(AgentClient.allCases) { Text($0.rawValue).tag($0.rawValue) }
                Text(AgentButton.other).tag(AgentButton.other)
            }
            .pickerStyle(.segmented)
        }
    }
}

/// Coding agents over MCP: on or off, how to connect, which sites they may act on.
private struct AgentSettings: View {
    let searchTarget: String?
    @Environment(Library.self) private var library
    private var agents: AgentBridge { library.agents }

    @AppStorage("ark.agents.setupTab") private var selectedTab = AgentClient.claude.rawValue
    @State private var copied: String?

    // MCP clients can disconnect without notifying Ark. Only report clients we've seen.
    private var seen: String {
        let names = agents.connectedAgents.filter { $0 != AgentDemo.agentName }.map(AgentIdentity.displayName)
        return names.isEmpty ? "No agents yet" : Set(names).sorted().joined(separator: ", ")
    }

    var body: some View {
        Form {
            Section {
                Toggle("Let coding agents use Ark", isOn: Bindable(agents).isEnabled).id("Let coding agents use Ark")
                if agents.isEnabled {
                    LabeledContent("Status") {
                        if let problem = agents.problem {
                            Text(problem).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                            Button("Retry") { agents.retryConnection() }
                        } else if agents.isPaused {
                            Text("Stopped")
                            Button("Resume") { agents.resume() }
                        } else {
                            Text(agents.isRunning ? "Ready on port \(String(AgentBridge.port))" : "Starting…")
                        }
                    }.id("Status")
                    LabeledContent("Seen this session", value: seen).id("Seen this session")
                }
            } footer: {
                Text("Agents connect over MCP on this Mac. New pages open in the Agent Space. To see the Space for each open tab, ask your agent to use Ark’s tabs_list and approve the request on the page or in Tools → Agents.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if agents.isEnabled {
                Section {
                    if selectedTab == AgentButton.other {
                        LabeledContent("URL") {
                            Text(agents.endpoint).textSelection(.enabled)
                            copyButton("Copy URL", id: "URL", value: agents.endpoint)
                        }.id("URL")
                        LabeledContent("Header") {
                            Text("Authorization: Bearer ••••••••").font(.system(.caption, design: .monospaced))
                            copyButton("Copy Header", id: "Header", value: "Authorization: Bearer \(agents.token)")
                        }.id("Header")
                    } else {
                        let client = AgentClient(rawValue: selectedTab) ?? .claude
                        HStack(spacing: 10) {
                            Text(client.configHint).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            copyButton(client == .claude ? "Copy Command" : "Copy Config",
                                       id: client.id, value: agents.setupText(for: client))
                        }.id("Connect \(client.rawValue)")
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Connect an Agent")
                        AgentSetupPicker(selection: $selectedTab)
                            .id("Other agents")
                    }
                    .padding(.bottom, 4)
                } footer: {
                    Text("Copied commands, configurations and headers include your private token. Keep it on this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Text(agents.allowedTabCount == 0 ? "None of your tabs" : agents.allowedTabCount == 1 ? "1 of your tabs" : "\(agents.allowedTabCount) of your tabs")
                    if agents.grants.contains(.yourTabs) { Text("The list of your open tabs") }
                    if !agents.grants.isEmpty { Button("Forget All") { agents.forgetGrants() } }
                } header: {
                    Text("Allowed until you quit")
                } footer: {
                    Text("Your personal tabs require permission. Private tabs are never shared.")
                        .font(.caption).foregroundStyle(.secondary)
                }.id("Allowed until you quit")
            }
        }
        .formStyle(.grouped)
        .onChange(of: searchTarget, initial: true) { _, target in
            guard let target else { return }
            if let client = AgentClient.allCases.first(where: { target == "Connect \($0.rawValue)" }) {
                selectedTab = client.rawValue
            } else if ["Other agents", "URL", "Header"].contains(target) {
                selectedTab = AgentButton.other
            }
        }
        .onChange(of: selectedTab) { copied = nil }
        .onChange(of: agents.token) { copied = nil }
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = nil }
        }
    }

    private func copyButton(_ title: String, id: String, value: String) -> some View {
        Button(copied == id ? "Copied" : title) {
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(value, forType: .string) { copied = id }
        }.fixedSize()
    }
}


// MARK: - Shortcuts

/// Settings › Shortcuts: a preset (Arc's keys, Chrome's or Safari's), then any key you like.
private struct ShortcutSettings: View {
    @AppStorage(Preferences.numberFavoritesKey) private var numberFavorites = false
    @AppStorage(Preferences.ninthTabKey) private var ninthTab = false
    @AppStorage(Preferences.spacesOnCommandKey) private var spacesOnCommand = false
    @Environment(Library.self) private var library
    private var shortcuts: Shortcuts { Shortcuts.shared }
    private var hasMultipleAssignedProfiles: Bool { Set(library.regularSpaces.map(\.websiteProfileID)).count > 1 }
    /// What the last recording did to another action ("Taken from Pin Tab").
    @State private var notes: [ShortcutTarget: String] = [:]

    var body: some View {
        // One scrolling form, so the pane fits the window at any height. The preset sits on its own
        // at the top, not boxed like a setting.
        Form {
            Section {
                VStack(spacing: 8) {
                    Picker("Preset", selection: Binding(get: { shortcuts.preset }, set: { p in
                        notes = [:]
                        shortcuts.usePreset(p)
                    })) {
                        ForEach(ShortcutPreset.allCases) { Text($0.title).tag($0) }
                    }.id("Preset")
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    // Large is the macOS 26 capsule in Liquid Glass; regular is the older squared control.
                    .controlSize(.large)
                    .fixedSize()
                    Text(shortcuts.preset.summary + " Changing the preset clears the keys you've changed.")
                        .font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 360)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            ForEach(ShortcutAction.Group.allCases.filter { $0 != .profiles || hasMultipleAssignedProfiles }) { group in
                Section(group.rawValue) {
                    ForEach(ShortcutAction.allCases.filter { $0.group == group }) { action in
                        row(.command(action))
                    }
                }
            }
            Section("Your Spaces") {
                ForEach(shortcutSpaces) { space in row(.space(space.id)) }
            }
            Section {
                Toggle("Include Favorites in numbered tab shortcuts", isOn: $numberFavorites).id("Include Favorites in numbered tab shortcuts")
                Toggle("Use the 9 shortcut for the ninth tab", isOn: $ninthTab).id("Use the 9 shortcut for the ninth tab")
                    .onChange(of: ninthTab) { _, _ in
                        DispatchQueue.main.async { NumberedShortcuts.refreshMenus() }
                    }
                LabeledContent("Default number keys") {
                    let tabKey = spacesOnCommand ? "⌃" : "⌘"
                    let spaceKey = spacesOnCommand ? "⌘" : "⌃"
                    Text("\(tabKey)1–8 tabs · \(tabKey)9 \(ninthTab ? "ninth tab" : "last tab") · \(spaceKey)1–9 spaces")
                        .foregroundStyle(.secondary)
                }.id("Number keys")
            } footer: {
                HStack {
                    Text("Click a shortcut, then press the keys. Delete removes it, Esc cancels.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Restore Preset") { notes = [:]; shortcuts.resetAll() }.id("Restore Preset")
                        .disabled(!shortcuts.hasChanges)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var shortcutSpaces: [Space] {
        library.activeWindow.flatMap { $0.isPrivateWindow ? nil : $0.shownSpaces } ?? library.regularSpaces
    }

    private func row(_ action: ShortcutTarget) -> some View {
        LabeledContent {
            HStack(spacing: 6) {
                ShortcutRecorder(action: action, spaces: shortcutSpaces) { message in
                    notes = [:]
                    if let message { notes[action] = message }
                }
                Picker("Website priority", selection: Binding(
                    get: { shortcuts.conflictPreference(for: action) },
                    set: { shortcuts.setConflictPreference($0, for: action) }
                )) {
                    Text("Preset behavior").tag(nil as ShortcutConflictPolicy.Priority?)
                    Text("Prefer Ark").tag(Optional(ShortcutConflictPolicy.Priority.browser))
                    Text("Prefer Website").tag(Optional(ShortcutConflictPolicy.Priority.website))
                    Text("Use Both").tag(Optional(ShortcutConflictPolicy.Priority.both))
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel("\(action.title(in: shortcutSpaces)) website priority")
                Button { notes[action] = nil; shortcuts.reset(action, in: shortcutSpaces) } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.borderless)
                .help("Use the preset's key")
                .opacity(shortcuts.isCustom(action, in: shortcutSpaces) ? 1 : 0)
                .disabled(!shortcuts.isCustom(action, in: shortcutSpaces))
            }
        } label: {
            Text(action.title(in: shortcutSpaces))
            if let note = notes[action] {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// The key field: shows the action's keys, and records new ones while it's on.
private struct ShortcutRecorder: View {
    let action: ShortcutTarget
    let spaces: [Space]
    /// Called after recording, with a line to show under the row, if any.
    let recorded: (String?) -> Void
    @State private var recording = false
    @State private var monitor: Any?

    private var shortcuts: Shortcuts { Shortcuts.shared }

    var body: some View {
        Button { recording ? stop() : start() } label: {
            Text(label)
                .foregroundStyle(recording || shortcuts.keys(for: action, in: spaces).isEmpty ? .secondary : .primary)
                .frame(minWidth: 96)
        }
        .buttonStyle(.bordered)
        .tint(recording ? .accentColor : nil)
        .accessibilityLabel("\(action.title(in: spaces)) shortcut")
        .accessibilityValue(label)
        .onDisappear(perform: stop)
    }

    private var label: String {
        if recording { return "Type Shortcut" }
        let keys = shortcuts.keys(for: action, in: spaces)
        return keys.isEmpty ? "None" : keys.map(\.display).joined(separator: "  ")
    }

    private func start() {
        guard monitor == nil else { return }
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func handle(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags.isEmpty, event.keyCode == 53 { stop(); return }                         // Esc
        if flags.isEmpty, event.keyCode == 51 || event.keyCode == 117 {                  // Delete
            shortcuts.set(action, to: nil, in: spaces)
            recorded(nil)
            stop()
            return
        }
        // Printable keys require a command modifier. F12 is also a standalone inspector key.
        guard let combo = KeyCombo(event: event),
              !combo.modifiers.isDisjoint(with: [.command, .control]) || (combo.key == "f12" && combo.modifiers.isEmpty) else { NSSound.beep(); return }
        if let owner = KeyCombo.reserved[combo] {
            recorded("\(combo.display) is kept for \(owner)")
            stop()
            return
        }
        let taken = shortcuts.set(action, to: combo, in: spaces)
        recorded(taken.map { "Taken from \($0.title(in: spaces))" })
        stop()
    }
}

/// Sizes a pane's scrolling form to its content, so the Settings window grows and shrinks with
/// each tab like Safari's does, and only scrolls once a pane is taller than most screens allow.
private struct FitsContent: ViewModifier {
    var maxHeight: CGFloat = 640
    @State private var height: CGFloat?

    func body(content: Content) -> some View {
        content
            // Content height only: the insets change as the window resizes, and counting them
            // fed each resize back into the next until AppKit gave up and crashed.
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height.rounded(.up) } action: { _, h in
                let next = min(max(h, 120), maxHeight)
                if abs(next - (height ?? 0)) > 1 { height = next }
            }
            .frame(height: height ?? 420)
    }
}

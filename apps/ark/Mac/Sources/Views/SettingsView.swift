import SwiftUI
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
    @AppStorage("settingsTab") private var tab = "general"
    @State private var search = ""
    @State private var scope: String?
    @State private var openedResult: String?
    @FocusState private var searchFocused: Bool
    private var searching: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var showingResults: Bool { searching && openedResult == nil }

    @State private var history: [String] = []
    @State private var forwardHistory: [String] = []

    struct Pane: Identifiable {
        let id: String
        let title: String
        let symbol: String
    }

    static let panes: [Pane] = [
        Pane(id: "app", title: "My Ark", symbol: "app"),
        Pane(id: "general", title: "General", symbol: "gearshape"),
        Pane(id: "interface", title: "Interface", symbol: "macwindow"),
        Pane(id: "spaces", title: "Spaces", symbol: "square.stack"),
        Pane(id: "routing", title: "Routing", symbol: "arrow.triangle.branch"),
        Pane(id: "shortcuts", title: "Shortcuts", symbol: "keyboard"),
        Pane(id: "privacy", title: "Privacy", symbol: "hand.raised"),
        Pane(id: "passwords", title: "Passwords", symbol: "key"),
        Pane(id: "audio", title: "Audio", symbol: "waveform"),
        Pane(id: "sync", title: "Sync", symbol: "arrow.triangle.2.circlepath"),
        Pane(id: "agents", title: "Agents", symbol: AgentIdentity.symbol),
        Pane(id: "engine", title: "Advanced", symbol: "gearshape.2"),
    ]

    var body: some View {
        let matchedPanes = searching ? Set(matches.map(\.pane)) : []
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search Settings", text: $search).textFieldStyle(.plain)
                        .focused($searchFocused)
                        .onExitCommand { search = "" }
                    if !search.isEmpty {
                        Button { search = ""; searchFocused = true } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear text")
                    }
                }
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                    .padding(.horizontal, 10)
                    .padding(.top, 13)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if searching {
                            Button {
                                scope = nil; openedResult = nil
                            } label: {
                                Label("All Settings", systemImage: "magnifyingglass")
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                                    .background(scope == nil ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 9))
                            }.buttonStyle(.plain)
                        }
                        ForEach(Self.panes.filter { pane in !searching || matchedPanes.contains(pane.id) }) { pane in
                            Button {
                                if searching {
                                    scope = pane.id; openedResult = nil
                                    return
                                }
                                if tab != pane.id { history.append(tab); forwardHistory.removeAll() }
                                tab = pane.id
                            } label: {
                                HStack(spacing: 10) {
                                    if pane.id == "app" {
                                        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 30, height: 30)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(pane.title).fontWeight((searching ? scope == pane.id : tab == pane.id) ? .semibold : .regular)
                                            Text(AppInfoSettings.appName).font(.caption).foregroundStyle(.secondary)
                                        }
                                    } else {
                                        Image(systemName: pane.symbol)
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(.white)
                                            .frame(width: 20, height: 20)
                                            .background(iconColor(pane.id).gradient, in: RoundedRectangle(cornerRadius: 6))
                                        Text(pane.title)
                                            .fontWeight((searching ? scope == pane.id : tab == pane.id) ? .semibold : .regular)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                                .background((searching ? scope == pane.id : tab == pane.id) ? Color.primary.opacity(0.08) : .clear,
                                            in: RoundedRectangle(cornerRadius: 9))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits((searching ? scope == pane.id : tab == pane.id) ? .isSelected : [])
                            .padding(.top, search.isEmpty && ["general", "interface", "privacy", "sync", "engine"].contains(pane.id) ? 12 : 0)
                        }
                    }
                    .padding(.horizontal, 10)

                }
            }
            .background(settingsTint)
            .frame(width: 215)
            .navigationSplitViewColumnWidth(215)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                if showingResults {
                    searchResults
                } else {
                    ScrollViewReader { proxy in
                        paneView(tab)
                            .task(id: openedResult) {
                                if let openedResult {
                                    await Task.yield()
                                    proxy.scrollTo(openedResult, anchor: .center)
                                }
                            }
                    }
                }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(settingsTint)
                .toolbarBackground(.hidden, for: .windowToolbar)
                .navigationTitle(showingResults ? "Search" : Self.panes.first(where: { $0.id == tab })?.title ?? "General")
                .toolbar {
                    ToolbarItemGroup(placement: .navigation) {
                        Button {
                            if searching {
                                if openedResult != nil { openedResult = nil } else { search = "" }
                                return
                            }
                            if let previous = history.popLast() {
                                forwardHistory.append(tab)
                                tab = previous
                            }
                        } label: {
                            Label("Back", systemImage: "chevron.left")
                        }
                        .disabled(history.isEmpty && !searching)
                        Button {
                            if let next = forwardHistory.popLast() {
                                history.append(tab)
                                tab = next
                            }
                        } label: {
                            Label("Forward", systemImage: "chevron.right")
                        }
                        .disabled(forwardHistory.isEmpty || searching)
                    }
                }
        }
        .frame(minWidth: 880, minHeight: min(664, (NSScreen.main?.visibleFrame.height ?? 716) - 52))
        .background(WindowAccessor { window in
            if window.toolbarStyle != .unified { window.toolbarStyle = .unified }
        })
        .onChange(of: search) { _, _ in scope = nil; openedResult = nil }
    }

    private struct SearchHit: Identifiable {
        let pane: String
        let title: String
        var id: String { pane + "/" + title }
    }

    private var matches: [SearchHit] {
        let terms = search.split(whereSeparator: \.isWhitespace)
        return Self.panes.flatMap { pane in
            ([pane.title] + (Self.searchIndex[pane.id] ?? [])).compactMap { title -> SearchHit? in
                let text = [pane.title, title, Self.searchAliases[title] ?? ""].joined(separator: " ")
                guard terms.allSatisfy({ text.localizedCaseInsensitiveContains(String($0)) }) else { return nil }
                return SearchHit(pane: pane.id, title: title)
            }
        }
    }

    @ViewBuilder private var searchResults: some View {
        let results = matches.filter { scope == nil || scope == $0.pane }
        if results.isEmpty {
            ContentUnavailableView.search(text: search)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Text(scope.flatMap { id in Self.panes.first { $0.id == id }?.title } ?? "All Settings")
                        .font(.headline)
                    Text(results.count == 1 ? "1 result" : "\(results.count) results")
                        .font(.caption).foregroundStyle(.secondary).padding(.bottom, 12)
                    ForEach(results) { hit in
                        Button {
                            if tab != hit.pane { history.append(tab); forwardHistory.removeAll() }
                            tab = hit.pane
                            openedResult = hit.title
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(Self.panes.first { $0.id == hit.pane }?.title ?? "").font(.caption).foregroundStyle(.secondary)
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
        "My Ark": "account app info",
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
        ["Ark Audio Engine", "Record calls for tuning"]
        #else
        ["Ark Audio Engine"]
        #endif
    }

    private static let searchIndex: [String: [String]] = [
        "app": [
            "Check for Updates…",
            "Version",
            "Build",
            "Browser Profile",
            "Current profile",
            "Manage Profiles…",
            "Sync Settings…",
            "About Ark",
            "Show what’s new after updates",
            "What’s New…",
            "Check for updates automatically",
            "Download and install updates automatically",
            "Membership card",
        ],
        "interface": [
            "Appearance",
            "Tint with Space theme",
            "Use glass for pane headers",
            "Toolbar",
            "Tab layout",
            "Sidebar behavior",
            "Customize tabs",
            "Keep tab titles high contrast",
            "Show tab shortcut numbers",
            "Panes",
            "Pane style",
            "Pane header behavior",
            "Customize panes",
            "Show divider handles",
            "Color scheme",
            "Interface style",
        ],
        "sync": [
            "Folder",
            "Status",
            "Last synced",
            "Choose Shared Folder…",
            "Sync Now",
            "Delete Ark data from iCloud…",
            "Spaces, folders and pins", "Favorites", "Today tabs", "History & Archive", "Browser preferences",
            "Tabs from other devices",
        ],
        "general": [
            "Default browser",
            "Make Default",
            "Open Ark’s address field from any app",
            "Open launcher results in Little Ark",
            "Open links from other apps in Little Ark",
            "Press Escape twice to leave full screen",
            "Keep the browser window usable during full-screen video",
            "Ask which Space opens links from other apps",
            "Go to a tab that's already open",
            "Links from pinned tabs",
            "Sidebar previews",
            "Previews Settings…",
            "Start with a fresh window",
            "Return to the previous tab on close",
            "Show New Tab content when the last tab closes beside pins",
            "Keep window open after last tab closes",
            "Show the same tabs in every regular window",
            "New tab position",
            "Open links in front beside their source tab",
            "Reduce Ark animations",
            "Smooth scrolling with a mouse wheel",
            "Fade scrollbars when scrolling stops",
            "High-refresh pages",
            "Scroll with the middle mouse button",
            "Require a click before videos play",
            "Conserve power when on low power or running hot",
            "Show site tiles in New Tab",
            "Show bookmarks bar above the page",
            "Show bookmarks in the sidebar",
            "Show bookmark icons without titles",
            "Show bookmarks bar only on new tabs",
            "Import Search Home Sites…",
            "Open sized site pop-ups in small windows",
            "Show recent places in New Tab",
            "Find open tabs in New Tab",
            "Command-click a pin to open a new tab",
            "Download folder",
            "Choose a folder and filename for each download",
            "Save copied page captures to Downloads",
            "Open Downloads in",
            "Preview recent downloads when hovering over ⌘",
            "Open Downloads when a download finishes",
            "Show new system screenshots in Downloads",
            "New Tab page",
            "Ctrl-Tab switches to recently used tabs",
            "Skip pinned tabs in the recent-tab switcher",
            "Show background links first in the recent-tab switcher",
            "Load links opened in background tabs when selected",
            "Float videos when switching tabs or apps",
            "Darken light pages in dark appearance",
            "Allow Google Meet document picture-in-picture",
            "Also float them when switching Spaces",
            "Space and arrow keys control videos",
            "Swipe to snap and dock Mini Player",
            "Peek at a link with",
            "Keep Peek with its source tab",
            "Option-click opens links in Split View",
            "Import",
            "Import from Another Browser…",
            "Appearance",
            "Blank-tab background",
            "Colour",
            "Second colour",
            "Gradient angle",
            "Choose Background Image…",
            "Remove Background Image",
            "Background intensity",
            "Hide the page while editing an address",
            "Default page zoom",
            "Offer the current page with Handoff",
            "Email links open in",
            "Use Ark for email links from other apps…",
            "Confirm before quitting Ark",
            "Backspace goes back a page",
            "Reduce page-edge bounce",
            "Show loading line above pages",
            "Search engine",
            "Shift-Return searches with",
            "Search suggestions as you type",
            "Use only the selected engine for suggestions",
            "Return opens the top matching place",
            "Archive Today tabs after",
            "Unload idle pages after",
            "Dim sleeping tabs in the sidebar",
            "Keep tab titles high contrast",
            "Show tab shortcut numbers while holding the modifier",
            "Count folded tab groups as one shortcut",
            "Show the active tab’s site in the sidebar",
            "Show pinned tabs as rows and folders",
            "Clicking the active tab",
            "Open links from other apps in",
        ],
        "spaces": [
            "Use Command-1–9 for Spaces and Control-1–9 for tabs",
            "Add Space",
        ],
        "privacy": [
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
        ],
        "audio": audioSearchTerms,
        "engine": [
            "Web engine",
            "Safari extensions from apps",
            "Show Inspect Element",
            "Show developer controls on local sites",
        ],
        "agents": [
            "Let coding agents use Ark",
            "Status",
            "Connect Claude Code",
            "Other agents",
            "URL",
            "Header",
        ],
        "shortcuts": [
            "Preset",
            "Include Favorites in numbered tab shortcuts",
            "Use the 9 shortcut for the ninth tab",
            "Always",
            "Restore Preset",
        ],
        "routing": [
            "Open sites in their Space",
            "Routing sets",
            "Custom rules",
            "Source apps",
        ],
        "passwords": [
            "Offer to fill my contact details",
            "Offer saved accounts on sign-in fields",
            "Offer to save submitted passwords",
            "Saved accounts",
            "Require authentication before filling",
            "Import passwords",
            "Sites never asked to save",
        ],
    ]

    private var settingsTint: Color {
        guard tintEnabled, let space = library.activeWindow?.currentSpace else { return .clear }
        return SpacePalette.color(for: space).opacity(0.055)
    }

    private func iconColor(_ id: String) -> Color {
        switch id {
        case "interface": .blue
        case "spaces": .purple
        case "routing": .indigo
        case "privacy": .orange
        case "passwords": .teal
        case "audio": .green
        case "sync": .cyan
        case "agents": .blue
        default: .gray
        }
    }

    @ViewBuilder private func paneView(_ id: String) -> some View {
        switch id {
        case "app": AppInfoSettings()
        case "interface": InterfaceSettings()
        case "spaces": SpacesSettings()
        case "routing": SpaceRoutingSettings()
        case "shortcuts": ShortcutSettings()
        case "privacy": PrivacySettings()
        case "passwords": PasswordSettings()
        case "audio": AudioSettings()
        case "sync": SyncSettings()
        case "agents": AgentSettings()
        case "engine": EngineSettings()
        default: GeneralSettings()
        }
    }
}

private struct AppInfoSettings: View {
    @Environment(Library.self) private var library
    @State private var showingReleaseNotes = false
    @AppStorage("ark.releaseNotes.showAfterUpdates") private var showNotesAfterUpdates = true
    @Environment(Updates.self) private var updates

    static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Ark"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            MembershipCard(name: memberName)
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

    private var memberName: String {
        if let space = library.activeWindow?.currentSpace, !space.isPrivate,
           let profile = library.websiteProfileName(for: space) { return profile }
        return NSUserName()
    }

    private var appDetails: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
                    VStack(alignment: .leading) {
                        Text(Self.appName).font(.headline)
                        Text("Installed on this Mac").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if Updates.isEnabled {
                        Button("Check for Updates…") { updates.checkForUpdates() }.disabled(!updates.canCheck).id("Check for Updates…")
                    }
                }
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown").id("Version")
                LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Unknown").id("Build")
            }
            Section("Browser Profile") {
                if let space = library.activeWindow?.currentSpace {
                    LabeledContent("Current profile", value: space.isPrivate ? "Private" : library.websiteProfileName(for: space) ?? "Default").id("Current profile")
                }
                Button("Manage Profiles…") { library.openSettings(pane: "spaces") }.id("Manage Profiles…")
                Button("Sync Settings…") { library.openSettings(pane: "sync") }.id("Sync Settings…")
            }.id("Browser Profile")
            Section("About Ark") {
                Toggle("Show what’s new after updates", isOn: $showNotesAfterUpdates).id("Show what’s new after updates")
                Button("What’s New…") { showingReleaseNotes = true }.id("What’s New…")
                    .sheet(isPresented: $showingReleaseNotes) {
                        ArkReleaseNotes {
                            if let browser = library.activeWindow {
                                browser.openReleaseNotesTab()
                                browser.nsWindow?.makeKeyAndOrderFront(nil)
                            } else {
                                library.openWindow(.releaseNotes)
                                library.requestFirstWindowIfNeeded()
                            }
                        }
                    }
            }.id("About Ark")
            if Updates.isEnabled {
                @Bindable var updates = updates
                Section {
                    Toggle("Check for updates automatically", isOn: $updates.checksAutomatically).id("Check for updates automatically")
                    Toggle("Download and install updates automatically", isOn: $updates.installsAutomatically).id("Download and install updates automatically")
                        .disabled(!updates.checksAutomatically)
                }
            }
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
    @AppStorage(Preferences.highContrastTabTextKey) private var highContrast = false
    @AppStorage("ark.tabs.shortcutHints") private var shortcutHints = false

    @State private var customizingTabs = false
    @State private var customizingPanes = false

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
                            }.labelsHidden().menuStyle(.borderlessButton).fixedSize().id("Sidebar behavior")
                        }.frame(minHeight: 38).id("Sidebar behavior")
                        Divider()
                        disclosureRow("Customize tabs", expanded: $customizingTabs).id("Customize tabs")
                        if customizingTabs {
                            switchRow("Keep tab titles high contrast", isOn: $highContrast).id("Keep tab titles high contrast")
                            switchRow("Show tab shortcut numbers", isOn: $shortcutHints).id("Show tab shortcut numbers")
                        }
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
                            }.labelsHidden().menuStyle(.borderlessButton).fixedSize().id("Pane header behavior")
                        }.frame(minHeight: 38).id("Pane header behavior")
                        Divider()
                        disclosureRow("Customize panes", expanded: $customizingPanes).id("Customize panes")
                        if customizingPanes {
                            switchRow("Show divider handles", isOn: $dividerGrip).id("Show divider handles")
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

    private func disclosureRow(_ title: String, expanded: Binding<Bool>) -> some View {
        Button {
            expanded.wrappedValue.toggle()
        } label: {
            settingRow(title) {
                Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded.wrappedValue ? "Expanded" : "Collapsed")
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
                        Button("Delete Ark data from iCloud…", role: .destructive) { confirmCloudErase = true }.id("Delete Ark data from iCloud…")
                            .disabled(isSyncing || library.syncCoordinator.connectingCloud)
                            .alert("Delete Ark data from iCloud?", isPresented: $confirmCloudErase) {
                                Button("Cancel", role: .cancel) { }
                                Button("Delete", role: .destructive) { Task { await library.syncCoordinator.eraseCloudData() } }
                            } message: {
                                Text("This removes Ark’s synced data from your private iCloud database. Local browser data and shared folders stay on your devices. Other connected devices stop syncing with iCloud on their next sync.")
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

private struct GeneralSettings: View {
    @State private var showingPreviewSettings = false
    @State private var homeImportStatus = ""
    @AppStorage(BrowserCore.Space.freshLaunchPreference) private var startsFresh = false
    @AppStorage("ark.confirmQuit") private var confirmQuit = false
    @State private var mailHandlerStatus = ""
    @State private var wallpaperError = ""
    @AppStorage(Webmail.preference) private var webmail = Webmail.none
    @AppStorage(PageCaptureImage.saveCopiesKey) private var saveCaptureCopies = false
    @AppStorage(PageZoom.preference) private var defaultZoom = 100
    @AppStorage(WebpageHandoff.preference) private var webpageHandoff = false
    @Environment(Library.self) private var browser
    @State private var isDefault = false
    @State private var importing = false
    @State private var shortcutKeyword = ""
    @State private var shortcutTemplate = ""
    @AppStorage(Motion.instantKey) private var instantMotion = false
    @AppStorage(Motion.conserveKey) private var conservePower = true
    @AppStorage(ArkAppearance.key) private var appearance = ""
    @AppStorage(Preferences.showPageLoadingLineKey) private var showPageLoadingLine = true
    @State private var launcherShortcutUnavailable = false
    @AppStorage(AddressLauncher.preferenceKey) private var addressLauncher = false
    @AppStorage(AddressLauncher.previewKey) private var launcherPreview = false
    @AppStorage(Preferences.externalLinksInPreviewKey) private var externalLinksInPreview = false
    @AppStorage(Preferences.externalLinksFindExistingTabKey) private var externalLinksFindExistingTab = false
    @AppStorage(Preferences.automaticVideoPiPKey) private var automaticVideoPiP = false
    @AppStorage(Preferences.automaticVideoPiPOnSpaceSwitchKey) private var automaticVideoPiPOnSpaceSwitch = true
    @AppStorage(Preferences.videoKeyControlsKey) private var videoKeyControls = false
    @AppStorage(FullscreenEscape.preferenceKey) private var fullscreenEscapeTwice = false
    @AppStorage("ark.fullscreen.keepBrowserWindow") private var keepBrowserWindowInFullscreen = false
    @AppStorage(Preferences.pinnedLinkActionKey) private var pinnedLinkAction = Preferences.pinnedLinkAction.rawValue
    @AppStorage(Preferences.previousTabScopeKey) private var closeTabGoesBack = Preferences.previousTabScope
    @AppStorage(Preferences.newTabAfterLastKey) private var newTabAfterLast = true
    @AppStorage(Preferences.keepWindowScopeKey) private var keepWindowAfterLast = Preferences.keepWindowScope
    @AppStorage(Preferences.mirrorTabsKey) private var mirrorTabs = false
    @AppStorage("ark.backspaceNavigation") private var backspaceNavigation = false
    @AppStorage("ark.pages.reduceBounce") private var reducePageBounce = false
    @AppStorage("ark.home.theme") private var homeTheme = "off"
    @AppStorage("ark.home.hue") private var homeHue = 0.58
    @AppStorage("ark.home.secondHue") private var homeSecondHue = 0.76
    @AppStorage("ark.home.color") private var homeColor = ""
    @AppStorage("ark.home.solidColor") private var homeSolidColor = ""
    @AppStorage("ark.home.secondColor") private var homeSecondColor = ""
    @AppStorage("ark.home.intensity") private var homeIntensity = 1.0
    @AppStorage("ark.home.angle") private var homeAngle = 135.0
    @AppStorage("ark.home.imageVersion") private var homeImageVersion = 0
    @AppStorage("ark.hidePageDuringAddressEntry") private var hidePageDuringAddressEntry = false
    @AppStorage("ark.newTabTiles.enabled") private var newTabTilesEnabled = false
    @AppStorage("ark.newTab.recentPlaces") private var recentPlacesInNewTab = false
    @AppStorage("ark.newTab.findTabs") private var newTabFindTabs = false
    @AppStorage("ark.bookmarks.bar") private var bookmarksBar = false
    @AppStorage("ark.bookmarks.iconsOnly") private var bookmarksIconsOnly = false
    @AppStorage("ark.bookmarks.sidebar") private var bookmarksSidebar = false
    @AppStorage("ark.bookmarks.newTabOnly") private var bookmarksNewTabOnly = false
    @AppStorage("ark.pins.commandOpensTab") private var commandClickPinOpensTab = false
    @AppStorage(WebKitEngine.downloadsFolderKey) private var downloadsFolder = URL.downloadsDirectory.path
    @AppStorage(WebKitEngine.askDownloadFolderKey) private var askDownloadFolder = false
    @AppStorage(DownloadsPresentation.preference) private var downloadsPresentation = DownloadsPresentation.sidePanel
    @AppStorage(Preferences.previewDownloadsKey) private var previewDownloads = true
    @AppStorage(Library.openDownloadsOnFinishKey) private var openDownloadsOnFinish = false
    @AppStorage("ark.meetDocumentPiP") private var meetDocumentPiP = false
    @AppStorage("ark.darkPages") private var darkPages = false
    @AppStorage(ScreenshotMonitor.preferenceKey) private var screenshotsInDownloads = false
    @AppStorage("ark.newTabExtension") private var newTabExtension = ""
    @AppStorage(Preferences.alternateSearchKey) private var alternateSearch = ""
    @AppStorage(Preferences.alternateCustomKey) private var alternateCustom = ""
    @AppStorage(Preferences.switcherSkipPinsKey) private var switcherSkipPins = false
    @AppStorage(Preferences.switcherBackgroundFirstKey) private var switcherBackgroundFirst = false
    @AppStorage(Preferences.lazyBackgroundLinksKey) private var lazyBackgroundLinks = false
    @AppStorage(Preferences.dimSleepingTabsKey) private var dimSleepingTabs = false
    @AppStorage(Preferences.highContrastTabTextKey) private var highContrastTabText = false
    @AppStorage("ark.tabs.shortcutHints") private var showTabShortcutHints = false
    @AppStorage("ark.tabs.groupedNumbers") private var groupedTabNumbers = false
    @AppStorage("ark.tabs.showActiveAddress") private var showActiveTabAddress = false
    @AppStorage("ark.popups.sizedWindows") private var sizedPopupWindows = false
    @AppStorage("ark.wheel.smooth") private var smoothMouseWheel = false
    @AppStorage(Scrollbars.preference) private var fadeScrollbars = false
    @AppStorage(WebKitEngine.pageFrameRateKey) private var pageFrameRate = "never"
    @AppStorage("ark.autoscroll") private var autoScroll = false
    @AppStorage("ark.video.waitForClick") private var videosWaitForClick = false
    @AppStorage(Preferences.showPinnedRowsKey) private var showPinnedRows = true
    @AppStorage(Preferences.askExternalLinkSpaceKey) private var askExternalLinkSpace = false
    @AppStorage(Preferences.clickActiveTabRenamesKey) private var clickActiveTabRenames = false
    @AppStorage(Preferences.clickActiveTabEditsAddressKey) private var clickActiveTabEditsAddress = false
    @AppStorage(Preferences.newTabPositionKey) private var newTabPosition = "top"
    @AppStorage(Preferences.foregroundLinksBesideKey) private var foregroundLinksBeside = true
    @AppStorage(Preferences.controlTabRecentOrderKey) private var controlTabRecentOrder = true
    @AppStorage("linkPreviewModifier") private var linkPreviewModifier = LinkPreviewModifier.defaultValue.rawValue
    @AppStorage("ark.glance.staysWithTab") private var glanceStaysWithTab = false
    @AppStorage("ark.links.optionSplit") private var optionClickSplits = false
    @AppStorage(ArkVideoFloat.flicksKey) private var miniPlayerFlicks = false

    var body: some View {
        @Bindable var browser = browser
        Form {
            Section("Startup and quitting") {
                LabeledContent("Default browser") {
                    if isDefault {
                        Label("Ark is your default browser", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    } else {
                        Button("Make Default") { makeDefault() }.id("Make Default")
                    }
                }.id("Default browser")
                Toggle("Start with a fresh window", isOn: $startsFresh).id("Start with a fresh window")
                Text("On launch, regular windows keep pins, favourites, groups and named tabs. Other Today tabs close.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Confirm before quitting Ark", isOn: $confirmQuit).id("Confirm before quitting Ark")
                LabeledContent("Import") {
                    Button("Import from Another Browser…") { importing = true }.id("Import from Another Browser…")
                        .sheet(isPresented: $importing) { ImportSheet().environment(browser) }
                }.id("Import")
            }
            Section("Closing tabs") {
                Picker("Return to the previous tab on close", selection: $closeTabGoesBack) {
                    ForEach(WindowScope.allCases, id: \.self) { Text($0.title).tag($0) }
                }.id("Return to the previous tab on close")
                Picker("Keep window open after last tab closes", selection: $keepWindowAfterLast) {
                    ForEach(WindowScope.allCases, id: \.self) { Text($0.title).tag($0) }
                }.id("Keep window open after last tab closes")
                Toggle("Show New Tab content when the last tab closes beside pins", isOn: $newTabAfterLast).id("Show New Tab content when the last tab closes beside pins")
            }
            Section("Opening and switching tabs") {
                Toggle("Show the same tabs in every regular window", isOn: $mirrorTabs).id("Show the same tabs in every regular window")
                    .onChange(of: mirrorTabs) { _, enabled in browser.setTabMirroringEnabled(enabled) }
                Picker("New tab position", selection: $newTabPosition) {
                    Text("Top of Today").tag("top")
                    Text("Bottom of Today").tag("bottom")
                }.id("New tab position")
                Toggle("Open links in front beside their source tab", isOn: $foregroundLinksBeside).id("Open links in front beside their source tab")
                Text("Background links appear beside their source. When this is off, links opened in front use the new tab position.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Ctrl-Tab switches to recently used tabs", isOn: $controlTabRecentOrder).id("Ctrl-Tab switches to recently used tabs")
                Text("Turn it off to move through tabs in sidebar order instead.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Skip pinned tabs in the recent-tab switcher", isOn: $switcherSkipPins).id("Skip pinned tabs in the recent-tab switcher")
                Toggle("Show background links first in the recent-tab switcher", isOn: $switcherBackgroundFirst).id("Show background links first in the recent-tab switcher")
                Toggle("Load links opened in background tabs when selected", isOn: $lazyBackgroundLinks).id("Load links opened in background tabs when selected")
            }
            Section("Archive and memory") {
                Picker("Archive Today tabs after", selection: $browser.settings.archiveAfterHours) {
                    Text("Never").tag(Double.greatestFiniteMagnitude)
                    Text("6 hours").tag(6.0)
                    Text("12 hours").tag(12.0)
                    Text("24 hours").tag(24.0)
                    Text("48 hours").tag(48.0)
                    Text("7 days").tag(168.0)
                    Text("30 days").tag(720.0)
                }.id("Archive Today tabs after")
                Picker("Unload idle pages after", selection: $browser.settings.unloadIdlePagesAfterMinutes) {
                    Text("Never").tag(0.0)
                    Text("10 minutes").tag(10.0)
                    Text("30 minutes").tag(30.0)
                    Text("2 hours").tag(120.0)
                }.id("Unload idle pages after")
                Text("Releases inactive page memory and restores the tab when you return. Pages loading, playing media, on calls, or holding unsaved text stay open.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Address launcher") {
                Toggle("Open Ark’s address field from any app", isOn: $addressLauncher).id("Open Ark’s address field from any app")
                    .onChange(of: addressLauncher) { _, enabled in
                        if !AddressLauncher.shared.setEnabled(enabled) {
                            launcherShortcutUnavailable = true
                            addressLauncher = false
                        } else if enabled {
                            launcherShortcutUnavailable = false
                        }
                    }
                if addressLauncher {
                    LauncherKeyRecorder { launcherShortcutUnavailable = !$0 }
                    Toggle("Open launcher results in Little Ark", isOn: $launcherPreview).id("Open launcher results in Little Ark")
                        .onChange(of: launcherPreview) { AddressLauncher.shared.refreshRegistration() }
                }
                if launcherShortcutUnavailable {
                    Text("The shortcut is already in use.").foregroundStyle(.secondary)
                }
            }
            Section("Links from other apps") {
                Picker("Open links from other apps in", selection: $browser.settings.externalLinksSpaceID) {
                    Text("Current space").tag(UUID?.none)
                    ForEach(browser.regularSpaces) { s in Text(s.name).tag(UUID?.some(s.id)) }
                }.id("Open links from other apps in")
                Toggle("Ask which Space opens links from other apps", isOn: $askExternalLinkSpace).id("Ask which Space opens links from other apps")
                Toggle("Go to a tab that's already open", isOn: $externalLinksFindExistingTab).id("Go to a tab that's already open")
                Text("For links from other apps, reuse an open tab or Little Ark window in the destination’s browsing profile. Links with a Space routing rule open in that Space.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Open links from other apps in Little Ark", isOn: $externalLinksInPreview).id("Open links from other apps in Little Ark")
                Toggle("Offer the current page with Handoff", isOn: $webpageHandoff).id("Offer the current page with Handoff")
                Picker("Email links open in", selection: $webmail) {
                    ForEach(Webmail.allCases) { Text($0.title).tag($0) }
                }.id("Email links open in")
                if webmail != .none && MailLinkHandler.canRegister {
                    Button("Use Ark for email links from other apps…") {
                        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "mailto") { error in
                            Task { @MainActor in
                                mailHandlerStatus = error?.localizedDescription ?? "Ark is your default email link handler."
                            }
                        }
                    }.id("Use Ark for email links from other apps…")
                    if !mailHandlerStatus.isEmpty { Text(mailHandlerStatus).font(.caption) }
                }
            }
            Section("Pins and link previews") {
                Picker("Links from pinned tabs", selection: $pinnedLinkAction) {
                    ForEach(PinnedLinkAction.allCases) { action in
                        Text(action.title).tag(action.rawValue)
                    }
                }.id("Links from pinned tabs")
                Text("Preview in Glance opens links to other sites from pins and Favorites. Same-page and sign-in links stay in the page.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Command-click a pin to open a new tab", isOn: $commandClickPinOpensTab).id("Command-click a pin to open a new tab")
                Text("A pin away from its saved page keeps its current page in Today and returns the pin home.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Peek at a link with", selection: $linkPreviewModifier) {
                    ForEach(LinkPreviewModifier.allCases) { modifier in
                        Text(modifier.title).tag(modifier.rawValue)
                    }
                }.id("Peek at a link with")
                .onChange(of: linkPreviewModifier) { _, value in
                    let modifier = LinkPreviewModifier(rawValue: value) ?? .defaultValue
                    Preferences.linkPreviewModifier = modifier
                    browser.engine.linkPreviewModifier = modifier
                }
                Toggle("Keep Peek with its source tab", isOn: $glanceStaysWithTab).id("Keep Peek with its source tab")
                    .onChange(of: glanceStaysWithTab) { _, enabled in
                        if !enabled { for window in browser.windows where window.parkedGlance != nil { window.closeGlance() } }
                    }
                Toggle("Option-click opens links in Split View", isOn: $optionClickSplits).id("Option-click opens links in Split View")
                if optionClickSplits && linkPreviewModifier == LinkPreviewModifier.option.rawValue {
                    Text("Choose a different modifier for Peek to use Option-click for Split View.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Sidebar tabs") {
                LabeledContent("Sidebar previews") {
                    Button("Previews Settings…") { showingPreviewSettings = true }.id("Previews Settings…")
                        .sheet(isPresented: $showingPreviewSettings) { SidebarPreviewSettings() }
                }.id("Sidebar previews")
                Toggle("Dim sleeping tabs in the sidebar", isOn: $dimSleepingTabs).id("Dim sleeping tabs in the sidebar")
                Toggle("Keep tab titles high contrast", isOn: $highContrastTabText).id("Keep tab titles high contrast")
                Toggle("Show tab shortcut numbers while holding the modifier", isOn: $showTabShortcutHints).id("Show tab shortcut numbers while holding the modifier")
                Toggle("Count folded tab groups as one shortcut", isOn: $groupedTabNumbers).id("Count folded tab groups as one shortcut")
                Text("Numbered shortcuts skip sleeping grouped tabs and count split rows once.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Show the active tab’s site in the sidebar", isOn: $showActiveTabAddress).id("Show the active tab’s site in the sidebar")
                Text("Unsecured and potentially deceptive addresses are marked even when this is off.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Show pinned tabs as rows and folders", isOn: $showPinnedRows).id("Show pinned tabs as rows and folders")
                Picker("Clicking the active tab", selection: Binding(
                    get: { clickActiveTabRenames ? "rename" : (clickActiveTabEditsAddress ? "address" : "select") },
                    set: { action in
                        clickActiveTabRenames = action == "rename"
                        clickActiveTabEditsAddress = action == "address"
                    }
                )) {
                    Text("Select tab").tag("select")
                    Text("Rename tab").tag("rename")
                    Text("Edit address").tag("address")
                }.id("Clicking the active tab")
            }
            Section("New Tab") {
                if !newTabExtension.isEmpty || browser.extensions.contains(where: { $0.newTabURL != nil }) {
                    Picker("New Tab page", selection: $newTabExtension) {
                        Text("Ark").tag("")
                        if !newTabExtension.isEmpty && !browser.extensions.contains(where: { $0.id == newTabExtension && $0.newTabURL != nil }) {
                            Text("Unavailable extension").tag(newTabExtension)
                        }
                        ForEach(browser.extensions.filter { $0.newTabURL != nil }) { item in
                            Text(item.name).tag(item.id)
                        }
                    }.id("New Tab page")
                    Text("Choose an extension to show its page when opening a new tab. Private Spaces use Ark.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Show site tiles in New Tab", isOn: $newTabTilesEnabled).id("Show site tiles in New Tab")
                Toggle("Show recent places in New Tab", isOn: $recentPlacesInNewTab).id("Show recent places in New Tab")
                Text("Shows recently visited pages that are not already open. Private Spaces do not show history.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Find open tabs in New Tab", isOn: $newTabFindTabs).id("Find open tabs in New Tab")
                Text("Matching tabs appear first. Press Return to switch, or Up Arrow to open what you typed.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Import Search Home Sites…") { importSearchHomeSites() }.id("Import Search Home Sites…")
                    .disabled(browser.activeWindow?.currentSpace.isPrivate != false)
                if !homeImportStatus.isEmpty {
                    Text(homeImportStatus).font(.caption).foregroundStyle(.secondary)
                }
                Picker("Blank-tab background", selection: $homeTheme) {
                    Text("Off").tag("off")
                    Text("Solid colour").tag("solid")
                    Text("Gradient").tag("gradient")
                    Text("Image").tag("image")
                }.id("Blank-tab background")
                if homeTheme == "solid" || homeTheme == "gradient" {
                    ColorPicker("Colour", selection: Binding(
                        get: { Color(nsColor: HomeWallpaper.color(hex: homeTheme == "solid" && !homeSolidColor.isEmpty ? homeSolidColor : homeColor) ?? NSColor(calibratedHue: homeHue, saturation: 0.38, brightness: 0.92, alpha: 1)) },
                        set: { if let hex = HomeWallpaper.hex($0) { if homeTheme == "solid" { homeSolidColor = hex } else { homeColor = hex } } }), supportsOpacity: false).id("Colour")
                }
                if homeTheme == "solid" {
                    HStack {
                        Text("Presets")
                        ForEach(["E8DFD0", "F3D9CF", "D9E4D3", "D3DFEA", "E4D8EC", "2B2B2E"], id: \.self) { hex in
                            Button { homeSolidColor = hex } label: {
                                Circle().fill(Color(nsColor: HomeWallpaper.color(hex: hex) ?? .gray)).frame(width: 22, height: 22)
                                    .overlay(Circle().strokeBorder(.primary.opacity(homeSolidColor == hex ? 0.8 : 0.15), lineWidth: homeSolidColor == hex ? 2 : 1))
                            }.buttonStyle(.plain).accessibilityLabel("Colour \(hex)")
                        }
                    }
                }
                if homeTheme == "gradient" {
                    Menu("Gradient Presets") {
                        ForEach(HomeGradientPreset.allCases) { preset in
                            Button(preset.rawValue.capitalized) {
                                (homeColor, homeSecondColor, homeAngle) = preset.colors
                            }
                        }
                    }
                    ColorPicker("Second colour", selection: Binding(
                        get: { Color(nsColor: HomeWallpaper.color(hex: homeSecondColor) ?? NSColor(calibratedHue: homeSecondHue, saturation: 0.38, brightness: 0.92, alpha: 1)) },
                        set: { if let hex = HomeWallpaper.hex($0) { homeSecondColor = hex } }), supportsOpacity: false).id("Second colour")
                    LabeledContent("Gradient angle") { Slider(value: $homeAngle, in: 0...360).frame(width: 180) }.id("Gradient angle")
                }
                if homeTheme == "image" {
                    Button("Choose Background Image…") {
                        if HomeWallpaper.choose() { homeImageVersion += 1; wallpaperError = "" }
                    }.id("Choose Background Image…")
                    if FileManager.default.fileExists(atPath: HomeWallpaper.url.path) {
                        Button("Remove Background Image") {
                            do { try FileManager.default.removeItem(at: HomeWallpaper.url); homeImageVersion += 1; homeTheme = "off"; wallpaperError = "" }
                            catch { wallpaperError = "Couldn’t remove the background image." }
                        }.id("Remove Background Image")
                    }
                    if !wallpaperError.isEmpty { Text(wallpaperError).font(.caption).foregroundStyle(.secondary) }
                }
                if homeTheme != "off" {
                    LabeledContent("Background intensity") { Slider(value: $homeIntensity, in: 0...1).frame(width: 180) }.id("Background intensity")
                }
            }
            Section("Bookmarks") {
                Toggle("Show bookmarks bar above the page", isOn: $bookmarksBar).id("Show bookmarks bar above the page")
                if bookmarksBar {
                    Toggle("Show bookmarks in the sidebar", isOn: $bookmarksSidebar).id("Show bookmarks in the sidebar")
                    Toggle("Show bookmark icons without titles", isOn: $bookmarksIconsOnly).id("Show bookmark icons without titles")
                    Toggle("Show bookmarks bar only on new tabs", isOn: $bookmarksNewTabOnly).id("Show bookmarks bar only on new tabs")
                        .disabled(bookmarksSidebar)
                }
            }
            Section("Appearance and navigation") {
                LabeledContent("Appearance") { AppearanceTabs(value: $appearance) }.id("Appearance")
                // After the pill has slid across: switching every window's appearance mid-slide (and the
                // fade with it) redraws Settings too and cuts the slide short.
                .onChange(of: appearance) {
                    let value = appearance
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { ArkAppearance.apply(value) }
                }
                Text("Auto follows your Mac. A space can keep to Light or Dark in its colour settings.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Darken light pages in dark appearance", isOn: $darkPages).id("Darken light pages in dark appearance")
                    .onChange(of: darkPages) { _, enabled in (browser.engine as? WebKitEngine)?.darkPagesEnabled = enabled }
                Toggle("Hide the page while editing an address", isOn: $hidePageDuringAddressEntry).id("Hide the page while editing an address")
                Picker("Default page zoom", selection: $defaultZoom) {
                    ForEach(PageZoom.percentages, id: \.self) { Text("\($0)%").tag($0) }
                }.id("Default page zoom")
                .onChange(of: defaultZoom) { for controller in browser.controllers.values { controller.refreshZoom(for: controller.tab.url) } }
                Toggle("Backspace goes back a page", isOn: $backspaceNavigation).id("Backspace goes back a page")
                    .onChange(of: backspaceNavigation) { NotificationCenter.default.post(name: .init("ArkBackspaceNavigationChanged"), object: nil) }
                Toggle("Show loading line above pages", isOn: $showPageLoadingLine).id("Show loading line above pages")
                Toggle("Open sized site pop-ups in small windows", isOn: $sizedPopupWindows).id("Open sized site pop-ups in small windows")
            }
            Section("Search and suggestions") {
                Picker("Search engine", selection: $browser.settings.searchEngine) {
                    Text("Google").tag(SearchEngine.google)
                    Text("DuckDuckGo").tag(SearchEngine.duckDuckGo)
                    switch browser.settings.searchEngine {
                    case .brave, .custom:
                        Text(browser.settings.searchEngine.name).tag(browser.settings.searchEngine)
                    default:
                        EmptyView()
                    }
                }.id("Search engine")
                CustomSearchEditor(engine: $browser.settings.searchEngine)
                Picker("Shift-Return searches with", selection: $alternateSearch) {
                    Text("Off").tag("")
                    ForEach(Preferences.alternateSearchTemplates, id: \.0) { name, template in
                        Text(name).tag(template)
                    }
                    Text("Custom").tag("custom")
                }.id("Shift-Return searches with")
                if alternateSearch == "custom" {
                    TextField("Alternate search URL containing %s", text: $alternateCustom)
                    if !SearchShortcut(keyword: "search", template: alternateCustom).isValid {
                        Text("Enter a search URL with a %s placeholder.").font(.caption)
                    }
                }
                Toggle("Search suggestions as you type", isOn: $browser.settings.remoteSuggestions).id("Search suggestions as you type")
                Text("Sends what you type to the search engine for suggestions. Private tabs never do.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Use only the selected engine for suggestions", isOn: $browser.settings.suggestionsFromSelectedEngineOnly).id("Use only the selected engine for suggestions")
                    .disabled(!browser.settings.remoteSuggestions)
                Text("When off, Ark can also ask DuckDuckGo and Wikipedia for suggestions.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Return opens the top matching place", isOn: $browser.settings.returnOpensTopPlace).id("Return opens the top matching place")
            }
            Section("Search shortcuts") {
                ForEach(browser.settings.searchShortcuts) { shortcut in
                    HStack {
                        Text(shortcut.keyword).fontWeight(.medium)
                        Text(shortcut.template).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Spacer()
                        Button("Remove") { browser.settings.searchShortcuts.removeAll { $0.id == shortcut.id } }
                    }
                }
                HStack {
                    TextField("Keyword", text: $shortcutKeyword).frame(maxWidth: 100)
                    TextField("example.com/search?q=%s", text: $shortcutTemplate)
                    Button("Add") {
                        let shortcut = SearchShortcut(keyword: shortcutKeyword, template: shortcutTemplate)
                        guard shortcut.isValid, !browser.settings.searchShortcuts.contains(where: { $0.keyword.caseInsensitiveCompare(shortcut.keyword) == .orderedSame }) else { return }
                        browser.settings.searchShortcuts.append(shortcut)
                        shortcutKeyword = ""
                        shortcutTemplate = ""
                    }
                    .disabled(!SearchShortcut(keyword: shortcutKeyword, template: shortcutTemplate).isValid || browser.settings.searchShortcuts.contains { $0.keyword.caseInsensitiveCompare(shortcutKeyword.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame })
                }
                Text("Type a keyword followed by search words. Use %s once in the address for the words.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Scrolling and motion") {
                Toggle("Reduce Ark animations", isOn: $instantMotion).id("Reduce Ark animations")
                    .onChange(of: instantMotion) { _, enabled in Motion.instant = enabled }
                Toggle("Smooth scrolling with a mouse wheel", isOn: $smoothMouseWheel).id("Smooth scrolling with a mouse wheel")
                Toggle("Fade scrollbars when scrolling stops", isOn: $fadeScrollbars).id("Fade scrollbars when scrolling stops")
                    .onChange(of: fadeScrollbars) { _, enabled in Scrollbars.apply(enabled) }
                Toggle("Scroll with the middle mouse button", isOn: $autoScroll).id("Scroll with the middle mouse button")
                    .onChange(of: autoScroll) { _, enabled in
                        (browser.engine as? WebKitEngine)?.autoScrollEnabled = enabled
                    }
                Toggle("Reduce page-edge bounce", isOn: $reducePageBounce).id("Reduce page-edge bounce")
                    .onChange(of: reducePageBounce) { NotificationCenter.default.post(name: .init("ArkPageBounceChanged"), object: nil) }
                Picker("High-refresh pages", selection: $pageFrameRate) {
                    Text("Off").tag("never")
                    Text("On power").tag("onPower")
                    Text("Always").tag("always")
                }.id("High-refresh pages")
                .onChange(of: pageFrameRate) { WebKitEngine.refreshPageFrameRate() }
                Text("When supported by WebKit and the display. Higher refresh rates can use more power.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Conserve power when on low power or running hot", isOn: $conservePower).id("Conserve power when on low power or running hot")
                    .onChange(of: conservePower) { _, enabled in Motion.conserve = enabled }
            }
            Section("Video and full screen") {
                Toggle("Require a click before videos play", isOn: $videosWaitForClick).id("Require a click before videos play")
                    .onChange(of: videosWaitForClick) { _, enabled in
                        (browser.engine as? WebKitEngine)?.videosWaitForClick = enabled
                    }
                Text("Applies to newly opened pages and, where supported, after the next navigation.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Press Escape twice to leave full screen", isOn: $fullscreenEscapeTwice).id("Press Escape twice to leave full screen")
                Toggle("Keep the browser window usable during full-screen video", isOn: $keepBrowserWindowInFullscreen).id("Keep the browser window usable during full-screen video")
                Toggle("Float videos when switching tabs or apps", isOn: $automaticVideoPiP).id("Float videos when switching tabs or apps")
                Toggle("Also float them when switching Spaces", isOn: $automaticVideoPiPOnSpaceSwitch).id("Also float them when switching Spaces")
                    .disabled(!automaticVideoPiP)
                Toggle("Allow Google Meet document picture-in-picture", isOn: $meetDocumentPiP).id("Allow Google Meet document picture-in-picture")
                    .onChange(of: meetDocumentPiP) { _, enabled in
                        (browser.engine as? WebKitEngine)?.meetDocumentPiPEnabled = enabled
                        if !enabled {
                            for controller in browser.controllers.values { controller.closeDocumentPiP() }
                        }
                    }
                Text("Experimental. Reload Google Meet after changing this setting.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Space and arrow keys control videos", isOn: $videoKeyControls).id("Space and arrow keys control videos")
                    .onChange(of: videoKeyControls) { _, enabled in
                        (browser.engine as? WebKitEngine)?.videoKeyControls = enabled
                    }
                Text("For native video controls after you click a video. Site controls and keys the page handles stay unchanged.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Swipe to snap and dock Mini Player", isOn: $miniPlayerFlicks).id("Swipe to snap and dock Mini Player")
            }
            Section("Downloads and captures") {
                if let engine = browser.engine as? WebKitEngine {
                    LabeledContent("Download folder") {
                        Button(URL(fileURLWithPath: downloadsFolder).lastPathComponent + "…") {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = false
                            panel.canChooseDirectories = true
                            panel.canCreateDirectories = true
                            panel.directoryURL = engine.downloadsDirectory
                            panel.prompt = "Choose"
                            panel.begin { response in
                                if response == .OK, let folder = panel.url { engine.rememberDownloadsDirectory(folder) }
                            }
                        }
                        .help(downloadsFolder)
                    }.id("Download folder")
                    Toggle("Choose a folder and filename for each download", isOn: $askDownloadFolder).id("Choose a folder and filename for each download")
                }
                Toggle("Save copied page captures to Downloads", isOn: $saveCaptureCopies).id("Save copied page captures to Downloads")
                Picker("Open Downloads in", selection: $downloadsPresentation) {
                    ForEach(DownloadsPresentation.allCases, id: \.self) { Text($0.title).tag($0) }
                }.id("Open Downloads in")
                Toggle("Preview recent downloads when hovering over ⌘", isOn: $previewDownloads).id("Preview recent downloads when hovering over ⌘")
                Toggle("Open Downloads when a download finishes", isOn: $openDownloadsOnFinish).id("Open Downloads when a download finishes")
                Toggle("Show new system screenshots in Downloads", isOn: $screenshotsInDownloads).id("Show new system screenshots in Downloads")
                    .onChange(of: screenshotsInDownloads) { _, enabled in browser.screenshotMonitor.watch(enabled) }
                Text("Includes new screenshots of any app saved to your Mac’s screenshot folder.")
                    .font(.caption).foregroundStyle(.secondary)
                if screenshotsInDownloads, let folder = browser.screenshotMonitor.unavailableFolder {
                    Text("Ark can’t read \(folder.path). Check Files and Folders access in System Settings.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Retry Screenshot Folder") { browser.screenshotMonitor.watch(true) }
                }
            }
            ArkSignupLink()

        }
        .formStyle(.grouped)
        .onAppear(perform: refreshDefault)
    }

    private func refreshDefault() {
        let handler = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
        isDefault = handler?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
    }

    private func importSearchHomeSites() {
        guard let space = browser.activeWindow?.currentSpace, !space.isPrivate else { return }
        let profileID = space.websiteProfileID
        let panel = NSOpenPanel()
        panel.title = "Import Search Home Sites"
        panel.message = "Choose Search's bookmarks.json file. Existing sites will be kept."
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 10 * 1024 * 1024 else { homeImportStatus = "The bookmarks file is too large."; return }
            let data = try Data(contentsOf: url)
            guard data.count <= 10 * 1024 * 1024,
                  let roots = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                  let home = roots.first(where: {
                      $0["url"] is NSNull || $0["url"] == nil
                          ? ($0["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("Home") == .orderedSame
                          : false
                  }), let children = home["children"] as? [[String: Any]] else {
                homeImportStatus = "No Home folder was found in that Search bookmarks file."
                return
            }
            guard browser.spaces.contains(where: { $0 === space }), space.websiteProfileID == profileID else {
                homeImportStatus = "The destination profile changed. Try importing again."
                return
            }
            var count = 0
            for entry in children {
                guard let address = entry["url"] as? String,
                      let parsed = URL(string: address), ["http", "https"].contains(parsed.scheme?.lowercased() ?? "") else { continue }
                if browser.saveNewTabTile(id: nil, name: entry["title"] as? String ?? "", address: address, profileID: profileID) {
                    count += 1
                }
            }
            homeImportStatus = count == 1 ? "Imported 1 Home site." : "Imported \(count) Home sites. Existing sites were kept."
        } catch {
            homeImportStatus = "Couldn’t read that bookmarks file."
        }
    }

    private func makeDefault() {
        Task { @MainActor in
            try? await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "http")
            refreshDefault()
        }
    }
}

private struct SidebarPreviewSettings: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PinFolderPreview.enabledKey) private var folderPreviews = true
    @AppStorage(Preferences.pinPreviewsKey) private var pinThumbnails = true
    @AppStorage(MacTabPreviewSettings.accountsKey) private var accountTabs = true
    @AppStorage(MacTabPreviewSettings.recentPagesKey) private var recentPages = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Show Ark Previews").font(.title2.bold())
                Text("Choose what appears when you hover over a folder, pinned tab, or Favorite in the sidebar.")
                    .foregroundStyle(.secondary)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Tabs in collapsed folders", isOn: $folderPreviews)
                    Toggle("Pinned tab thumbnails", isOn: $pinThumbnails)
                    Toggle("Open Gmail and Google Calendar tabs", isOn: $accountTabs)
                    Toggle("Recent pages on Linear, Notion, Figma, and Confluence", isOn: $recentPages)
                }
                .toggleStyle(.checkbox)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 448)
        .onExitCommand { dismiss() }
    }
}

@MainActor
private struct SpacesSettings: View {
    @Environment(Library.self) private var browser
    @State private var spacePendingDeletion: Space?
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
                HStack {
                    Spacer()
                    Button("Add Space", systemImage: SpaceSymbolView.newSpaceIcon) { browser.addSpace() }.id("Add Space")
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                }
            }
            .padding(20)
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
    @Environment(Library.self) private var browser
    @Bindable var space: Space
    @State private var profileName = ""
    @State private var creatingProfile = false
    @State private var renamingProfileID: UUID?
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
                ShareLink(item: archive, preview: SharePreview(space.name)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .controlSize(.small)
            }
            Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .disabled(browser.regularSpaces.count < 2)
                .accessibilityLabel("Delete \(space.name)")
                .help("Delete space and its tabs")
        }
        .onChange(of: space.name) { browser.scheduleSave() }
        .alert(renamingProfileID == nil ? "New Website Profile" : "Rename Website Profile", isPresented: $creatingProfile) {
            TextField("Profile Name", text: $profileName)
            Button("Cancel", role: .cancel) { renamingProfileID = nil }
            Button(renamingProfileID == nil ? "Create" : "Save") {
                if let id = renamingProfileID {
                    browser.renameWebsiteProfile(id, to: profileName)
                    renamingProfileID = nil
                } else {
                    guard let profile = WebsiteProfile(name: profileName) else { return }
                    browser.settings.websiteProfiles.append(profile)
                    browser.assignWebsiteProfile(profile.id, to: space)
                }
            }
            .disabled(profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text("A profile keeps website sign-ins and storage separate. Changing profiles reloads the Space’s tabs.")
        }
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
                set: { browser.assignWebsiteProfile($0, to: space) }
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
                profileName = ""
                renamingProfileID = nil
                creatingProfile = true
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
                    profileName = selected.name
                    renamingProfileID = selected.id
                    creatingProfile = true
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

/// Settings › Audio. The Ark Audio Engine is Ark's own WebKit with call audio built in (echo removal, noise
/// reduction, a steady mic level), on by default where this Mac can run it (Mac/Sources/PatchedWebKit.swift). Off, or
/// where it can't run, calls use WebKit's default audio engine (Apple's, as in Safari). The engine is chosen when Ark starts.
private struct AudioSettings: View {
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
                    .onChange(of: engineOn) { _, on in PatchedWebKit.enabled = on }
                    .disabled(!PatchedWebKit.engineAvailable)
                if let note = PatchedWebKit.engineNote(wantsOn: engineOn) {
                    Text(note).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Improves echo and noise cancellation on meetings. Turn it off to use WebKit's default audio engine.")
                    .font(.caption).foregroundStyle(.secondary)
            }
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
    @Environment(Library.self) private var browser

    var body: some View {
        let info = browser.engine.info
        Form {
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
                if preview.item.source.isFromStore { VerifiedTag(isVerified: preview.isVerified) }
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

/// Coding agents over MCP: on or off, how to connect, which sites they may act on.
private struct AgentSettings: View {
    @Environment(Library.self) private var library
    private var agents: AgentBridge { library.agents }

    var body: some View {
        Form {
            Section {
                Toggle("Let coding agents use Ark", isOn: Bindable(agents).isEnabled).id("Let coding agents use Ark")
                if agents.isEnabled {
                    LabeledContent("Status", value: agents.problem ?? (agents.isRunning ? "Ready on port \(AgentBridge.port)" : "Starting…")).id("Status")
                }
            } footer: {
                Text("Agents such as Claude Code, Codex and Cursor connect over MCP from this Mac only. They open pages in an Agent space you can watch, read and resolve your notes, and ask in the Agents panel before they touch one of your own tabs.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if agents.isEnabled {
                Section("Connect Claude Code") {
                    Text(agents.claudeCodeCommand).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    Button("Copy Command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(agents.claudeCodeCommand, forType: .string)
                    }
                }.id("Connect Claude Code")
                Section("Other agents") {
                    LabeledContent("URL", value: "http://127.0.0.1:\(AgentBridge.port)/mcp").id("URL")
                    LabeledContent("Header") {
                        Text("Authorization: Bearer \(agents.token)").font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }.id("Header")
                }.id("Other agents")
                Section {
                    Text(agents.allowedTabCount == 0 ? "None of your tabs" : agents.allowedTabCount == 1 ? "1 of your tabs" : "\(agents.allowedTabCount) of your tabs")
                    if agents.grants.contains(.yourTabs) { Text("The list of your open tabs") }
                    if !agents.grants.isEmpty { Button("Forget All") { agents.forgetGrants() } }
                } header: {
                    Text("Allowed until you quit")
                } footer: {
                    Text("The Agent space is the agent's own and never asks. Your own tabs ask first, in the Agents panel.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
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

private struct LauncherKeyRecorder: View {
    @Environment(Library.self) private var library
    let recorded: (Bool) -> Void
    @State private var label = AddressLauncher.shared.shortcutLabel
    @State private var monitor: Any?

    var body: some View {
        LabeledContent("Global shortcut") {
            Button(monitor == nil ? label : "Type Shortcut") {
                if monitor != nil { stop(); return }
                AddressLauncher.shared.recording = true
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    if event.keyCode == 53 { stop(); return nil }
                    guard let combo = KeyCombo(event: event), KeyCombo.reserved[combo] == nil,
                          !combo.modifiers.isDisjoint(with: [.command, .control]) else { NSSound.beep(); return nil }
                    switch Shortcuts.shared.target(for: event, in: library.regularSpaces) {
                    case .space: NSSound.beep(); return nil
                    case .command(let action) where action.sidebarItemNumber != nil: NSSound.beep(); return nil
                    default: break
                    }
                    recorded(AddressLauncher.shared.changeShortcut(code: event.keyCode, combo: combo))
                    label = AddressLauncher.shared.shortcutLabel
                    stop()
                    return nil
                }
            }
        }
        .onDisappear(perform: stop)
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        AddressLauncher.shared.recording = false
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

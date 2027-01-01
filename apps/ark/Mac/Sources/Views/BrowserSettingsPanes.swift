import VxUI
import VxShortcuts
import SwiftUI
import VxAbout
import AppKit
import BrowserCore
import BrowserEngine
import WebKitEngine
import Suggest
import Extensibility
import UniformTypeIdentifiers

struct GeneralSettings: View {
    let links: SettingsLinks
    @AppStorage(BrowserCore.Space.freshLaunchPreference) private var startsFresh = false
    @AppStorage("ark.confirmQuit") private var confirmQuit = false
    @Environment(Library.self) private var browser
    @State private var isDefault = false
    @State private var importing = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    VxAppIcon().frame(width: 42, height: 42)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Default browser").font(.headline)
                        Text(isDefault ? "Ark is your default browser" : "Open links from other apps in Ark.")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if isDefault {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green).accessibilityHidden(true)
                    } else {
                        Button("Make Default") { makeDefault() }.id("Make Default")
                    }
                }.id("Default browser")
            }
            links
            Section("Startup and quitting") {
                Toggle(isOn: $startsFresh) {
                    Text("Start with a fresh window")
                    Text("Keep pins, favourites, groups and named tabs when Ark launches. Close other Today tabs in regular windows.")
                }.id("Start with a fresh window")
                Toggle("Confirm before quitting Ark", isOn: $confirmQuit).id("Confirm before quitting Ark")
            }
            Section("Import Browser Data") {
                Button("Import from Another Browser…") { importing = true }.id("Import from Another Browser…")
                    .sheet(isPresented: $importing) { MoveToArkSheet().environment(browser) }
                LabeledContent {
                    Button("Review Sign-Ins…") { browser.openSignInReview() }
                } label: {
                    Text("Help me sign in to my sites")
                    Text("Review sites by profile without importing again. Progress stays on this Mac.")
                }.id("Review Sign-Ins…")
            }
            ArcRepairSection()
        }
        .formStyle(.grouped)
        .onAppear(perform: refreshDefault)
    }

    private func refreshDefault() {
        let handler = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
        isDefault = handler?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
    }

    private func makeDefault() {
        Task { @MainActor in
            try? await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "http")
            refreshDefault()
        }
    }
}

struct TabSettings: View {
    let links: SettingsLinks
    @State private var showingPreviewSettings = false
    @Environment(Library.self) private var browser
    @AppStorage(Preferences.previousTabScopeKey) private var closeTabGoesBack = Preferences.previousTabScope
    @AppStorage(Preferences.newTabAfterLastKey) private var newTabAfterLast = true
    @AppStorage(Preferences.keepWindowScopeKey) private var keepWindowAfterLast = Preferences.keepWindowScope
    @AppStorage(Preferences.mirrorTabsKey) private var mirrorTabs = false
    @AppStorage(Preferences.switcherSkipPinsKey) private var switcherSkipPins = false
    @AppStorage(Preferences.switcherBackgroundFirstKey) private var switcherBackgroundFirst = false
    @AppStorage(Preferences.lazyBackgroundLinksKey) private var lazyBackgroundLinks = false
    @AppStorage(Preferences.dimSleepingTabsKey) private var dimSleepingTabs = false
    @AppStorage(Preferences.highContrastTabTextKey) private var highContrastTabText = false
    @AppStorage("ark.tabs.shortcutHints") private var showTabShortcutHints = false
    @AppStorage("ark.tabs.groupedNumbers") private var groupedTabNumbers = false
    @AppStorage("ark.tabs.showActiveAddress") private var showActiveTabAddress = false
    @AppStorage(Preferences.showPinnedRowsKey) private var showPinnedRows = true
    @AppStorage(Preferences.clickActiveTabRenamesKey) private var clickActiveTabRenames = false
    @AppStorage(Preferences.clickActiveTabEditsAddressKey) private var clickActiveTabEditsAddress = false
    @AppStorage(Preferences.newTabPositionKey) private var newTabPosition = "top"
    @AppStorage(Preferences.foregroundLinksBesideKey) private var foregroundLinksBeside = true
    @AppStorage(Preferences.controlTabRecentOrderKey) private var controlTabRecentOrder = true

    var body: some View {
        @Bindable var browser = browser
        Form {
            links
            Section("Opening and switching tabs") {
                Toggle("Show the same tabs in every regular window", isOn: $mirrorTabs).id("Show the same tabs in every regular window")
                    .onChange(of: mirrorTabs) { _, enabled in browser.setTabMirroringEnabled(enabled) }
                Picker("New tab position", selection: $newTabPosition) {
                    Text("Top of Today").tag("top")
                    Text("Bottom of Today").tag("bottom")
                }.id("New tab position")
                Toggle(isOn: $foregroundLinksBeside) {
                    Text("Open links in front beside their source tab")
                    Text("Background links appear beside their source. When this is off, links opened in front use the new tab position.")
                }.id("Open links in front beside their source tab")
                Toggle(isOn: $controlTabRecentOrder) {
                    Text("Ctrl-Tab switches to recently used tabs")
                    Text("Turn it off to move through tabs in sidebar order instead.")
                }.id("Ctrl-Tab switches to recently used tabs")
                Toggle("Skip pinned tabs in the recent-tab switcher", isOn: $switcherSkipPins).id("Skip pinned tabs in the recent-tab switcher")
                Toggle("Show background links first in the recent-tab switcher", isOn: $switcherBackgroundFirst).id("Show background links first in the recent-tab switcher")
                Toggle("Load links opened in background tabs when selected", isOn: $lazyBackgroundLinks).id("Load links opened in background tabs when selected")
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
            Section("Sidebar tabs") {
                LabeledContent("Sidebar previews") {
                    Button("Previews Settings…") { showingPreviewSettings = true }.id("Previews Settings…")
                        .sheet(isPresented: $showingPreviewSettings) { SidebarPreviewSettings() }
                }.id("Sidebar previews")
                Toggle("Dim sleeping tabs in the sidebar", isOn: $dimSleepingTabs).id("Dim sleeping tabs in the sidebar")
                Toggle("Keep tab titles high contrast", isOn: $highContrastTabText).id("Keep tab titles high contrast")
                Toggle("Show tab shortcut numbers while holding the modifier", isOn: $showTabShortcutHints).id("Show tab shortcut numbers while holding the modifier")
                Toggle(isOn: $groupedTabNumbers) {
                    Text("Count folded tab groups as one shortcut")
                    Text("Numbered shortcuts skip sleeping grouped tabs and count split rows once.")
                }.id("Count folded tab groups as one shortcut")
                Toggle(isOn: $showActiveTabAddress) {
                    Text("Show the active tab’s site in the sidebar")
                    Text("Unsecured and potentially deceptive addresses are marked even when this is off.")
                }.id("Show the active tab’s site in the sidebar")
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
            }.id("Sidebar tabs")
        }
        .formStyle(.grouped)
    }
}

struct NewTabSettings: View {
    @State private var homeImportStatus = ""
    @State private var wallpaperError = ""
    @Environment(Library.self) private var browser
    @State private var importing = false
    @AppStorage("ark.home.theme") private var homeTheme = "off"
    @AppStorage("ark.home.hue") private var homeHue = 0.58
    @AppStorage("ark.home.secondHue") private var homeSecondHue = 0.76
    @AppStorage("ark.home.color") private var homeColor = ""
    @AppStorage("ark.home.solidColor") private var homeSolidColor = ""
    @AppStorage("ark.home.secondColor") private var homeSecondColor = ""
    @AppStorage("ark.home.intensity") private var homeIntensity = 1.0
    @AppStorage("ark.home.angle") private var homeAngle = 135.0
    @AppStorage("ark.home.imageVersion") private var homeImageVersion = 0
    @AppStorage("ark.newTabTiles.enabled") private var newTabTilesEnabled = false
    @AppStorage("ark.newTab.recentPlaces") private var recentPlacesInNewTab = false
    @AppStorage("ark.newTab.findTabs") private var newTabFindTabs = false
    @AppStorage("ark.newTabExtension") private var newTabExtension = ""

    var body: some View {
        Form {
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
                Toggle(isOn: $recentPlacesInNewTab) {
                    Text("Show recent places in New Tab")
                    Text("Shows recently visited pages that are not already open. Private Spaces do not show history.")
                }.id("Show recent places in New Tab")
                Toggle(isOn: $newTabFindTabs) {
                    Text("Find open tabs in New Tab")
                    Text("Matching tabs appear first. Press Return to switch, or Up Arrow to open what you typed.")
                }.id("Find open tabs in New Tab")
                Button("Import Search Home Sites…") { importSearchHomeSites() }.id("Import Search Home Sites…")
                    .disabled(browser.activeWindow?.currentSpace.isPrivate != false)
                if !homeImportStatus.isEmpty {
                    Text(homeImportStatus).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Background") {
                Picker("Blank-tab background", selection: $homeTheme) {
                    Text("Off").tag("off")
                    Text("Solid colour").tag("solid")
                    Text("Gradient").tag("gradient")
                    Text("Image").tag("image")
                }.id("Blank-tab background")
                if homeTheme == "solid" || homeTheme == "gradient" {
                    ColorPicker("Colour", selection: Binding(
                        get: { Color(nsColor: WallpaperImage.color(hex: homeTheme == "solid" && !homeSolidColor.isEmpty ? homeSolidColor : homeColor) ?? NSColor(calibratedHue: homeHue, saturation: 0.38, brightness: 0.92, alpha: 1)) },
                        set: { if let hex = WallpaperImage.hex($0) { if homeTheme == "solid" { homeSolidColor = hex } else { homeColor = hex } } }), supportsOpacity: false).id("Colour")
                }
                if homeTheme == "solid" {
                    HStack {
                        Text("Presets")
                        ForEach(["E8DFD0", "F3D9CF", "D9E4D3", "D3DFEA", "E4D8EC", "2B2B2E"], id: \.self) { hex in
                            Button { homeSolidColor = hex } label: {
                                Circle().fill(Color(nsColor: WallpaperImage.color(hex: hex) ?? .gray)).frame(width: 22, height: 22)
                                    .overlay(Circle().strokeBorder(.primary.opacity(homeSolidColor == hex ? 0.8 : 0.15), lineWidth: homeSolidColor == hex ? 2 : 1))
                            }.buttonStyle(.plain).accessibilityLabel("Colour \(hex)")
                        }
                    }
                }
                if homeTheme == "gradient" {
                    Menu("Gradient Presets") {
                        ForEach(WallpaperPreset.allCases) { preset in
                            Button(preset.rawValue.capitalized) {
                                (homeColor, homeSecondColor, homeAngle) = preset.colors
                            }
                        }
                    }
                    ColorPicker("Second colour", selection: Binding(
                        get: { Color(nsColor: WallpaperImage.color(hex: homeSecondColor) ?? NSColor(calibratedHue: homeSecondHue, saturation: 0.38, brightness: 0.92, alpha: 1)) },
                        set: { if let hex = WallpaperImage.hex($0) { homeSecondColor = hex } }), supportsOpacity: false).id("Second colour")
                    LabeledContent("Gradient angle") { Slider(value: $homeAngle, in: 0...360).frame(width: 180) }.id("Gradient angle")
                }
                if homeTheme == "image" {
                    Button("Choose Background Image…") {
                        if WallpaperImage.choose(copyingTo: HomeBackground.imageURL) { homeImageVersion += 1; wallpaperError = "" }
                    }.id("Choose Background Image…")
                    if FileManager.default.fileExists(atPath: HomeBackground.imageURL.path) {
                        Button("Remove Background Image") {
                            do { try FileManager.default.removeItem(at: HomeBackground.imageURL); homeImageVersion += 1; homeTheme = "off"; wallpaperError = "" }
                            catch { wallpaperError = "Couldn’t remove the background image." }
                        }.id("Remove Background Image")
                    }
                    if !wallpaperError.isEmpty { Text(wallpaperError).font(.caption).foregroundStyle(.secondary) }
                }
                if homeTheme != "off" {
                    LabeledContent("Background intensity") { Slider(value: $homeIntensity, in: 0...1).frame(width: 180) }.id("Background intensity")
                }
            }
        }
        .formStyle(.grouped)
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
}

struct BrowsingSettings: View {
    let links: SettingsLinks
    @AppStorage(PageZoom.preference) private var defaultZoom = 100
    @Environment(Library.self) private var browser
    @AppStorage(Motion.instantKey) private var instantMotion = false
    @AppStorage(Motion.conserveKey) private var conservePower = true
    @AppStorage(Preferences.showPageLoadingLineKey) private var showPageLoadingLine = true
    @AppStorage("ark.backspaceNavigation") private var backspaceNavigation = false
    @AppStorage("ark.pages.reduceBounce") private var reducePageBounce = false
    @AppStorage("ark.hidePageDuringAddressEntry") private var hidePageDuringAddressEntry = false
    @AppStorage("ark.darkPages") private var darkPages = false
    @AppStorage("ark.popups.sizedWindows") private var sizedPopupWindows = false
    @AppStorage("ark.wheel.smooth") private var smoothMouseWheel = false
    @AppStorage(Scrollbars.preference) private var fadeScrollbars = false
    @AppStorage(WebKitEngine.pageFrameRateKey) private var pageFrameRate = "never"
    @AppStorage("ark.autoscroll") private var autoScroll = false

    var body: some View {
        Form {
            links
            Section("Web pages") {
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
            }
            Section("Performance") {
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
        }
        .formStyle(.grouped)
    }
}

struct SearchSettings: View {
    @Environment(Library.self) private var browser
    @State private var shortcutKeyword = ""
    @State private var shortcutTemplate = ""
    @State private var launcherShortcutUnavailable = false
    @AppStorage(AddressLauncher.preferenceKey) private var addressLauncher = false
    @AppStorage(AddressLauncher.previewKey) private var launcherPreview = false
    @AppStorage(Preferences.alternateSearchKey) private var alternateSearch = ""
    @AppStorage(Preferences.alternateCustomKey) private var alternateCustom = ""

    var body: some View {
        @Bindable var browser = browser
        Form {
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
                Toggle(isOn: $browser.settings.remoteSuggestions) {
                    Text("Search suggestions as you type")
                    Text("Sends what you type to the search engine for suggestions. Private tabs never do.")
                }.id("Search suggestions as you type")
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
            }.id("Search shortcuts")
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
            }.id("Address launcher")
        }
        .formStyle(.grouped)
    }
}

struct LinkSettingsSections: View {
    @State private var mailHandlerStatus = ""
    @AppStorage(Webmail.preference) private var webmail = Webmail.none
    @AppStorage(WebpageHandoff.preference) private var webpageHandoff = false
    @Environment(Library.self) private var browser
    @AppStorage(Preferences.externalLinksInPreviewKey) private var externalLinksInPreview = false
    @AppStorage(Preferences.externalLinksFindExistingTabKey) private var externalLinksFindExistingTab = false
    @AppStorage(Preferences.pinnedLinkActionKey) private var pinnedLinkAction = Preferences.pinnedLinkAction.rawValue
    @AppStorage("ark.pins.commandOpensTab") private var commandClickPinOpensTab = false
    @AppStorage(Preferences.askExternalLinkSpaceKey) private var askExternalLinkSpace = false
    @AppStorage("linkPreviewModifier") private var linkPreviewModifier = LinkPreviewModifier.defaultValue.rawValue
    @AppStorage("ark.glance.staysWithTab") private var glanceStaysWithTab = false
    @AppStorage("ark.links.optionSplit") private var optionClickSplits = false

    var body: some View {
        @Bindable var browser = browser
        Section("Links from other apps") {
            Picker("Open links from other apps in", selection: $browser.settings.externalLinksSpaceID) {
                Text("Current space").tag(UUID?.none)
                ForEach(browser.regularSpaces) { space in
                    SpaceSymbolView(space.symbol).menuLabel(space.name).tag(Optional(space.id))
                }
            }.id("Open links from other apps in")
            Toggle("Ask which Space opens links from other apps", isOn: $askExternalLinkSpace).id("Ask which Space opens links from other apps")
            Toggle(isOn: $externalLinksFindExistingTab) {
                Text("Go to a tab that's already open")
                Text("For links from other apps, reuse an open tab or Little Ark window in the destination’s browsing profile. Links with a Space routing rule open in that Space.")
            }.id("Go to a tab that's already open")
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
            Toggle(isOn: $commandClickPinOpensTab) {
                Text("Command-click a pin to open a new tab")
                Text("A pin away from its saved page keeps its current page in Today and returns the pin home.")
            }.id("Command-click a pin to open a new tab")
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
    }
}

struct DownloadSettings: View {
    @AppStorage(PageCaptureImage.saveCopiesKey) private var saveCaptureCopies = false
    @Environment(Library.self) private var browser
    @AppStorage(WebKitEngine.downloadsFolderKey) private var downloadsFolder = URL.downloadsDirectory.path
    @AppStorage(WebKitEngine.askDownloadFolderKey) private var askDownloadFolder = false
    @AppStorage(DownloadsPresentation.preference) private var downloadsPresentation = DownloadsPresentation.sidePanel
    @AppStorage(Preferences.previewDownloadsKey) private var previewDownloads = true
    @AppStorage(Library.openDownloadsOnFinishKey) private var openDownloadsOnFinish = false
    @AppStorage(ScreenshotMonitor.preferenceKey) private var screenshotsInDownloads = false

    var body: some View {
        Form {
            Section("Files") {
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
            }
            Section("Downloads panel") {
                Picker("Open Downloads in", selection: $downloadsPresentation) {
                    ForEach(DownloadsPresentation.allCases, id: \.self) { Text($0.title).tag($0) }
                }.id("Open Downloads in")
                Toggle("Preview recent downloads when hovering over ⌘", isOn: $previewDownloads).id("Preview recent downloads when hovering over ⌘")
                Toggle("Open Downloads when a download finishes", isOn: $openDownloadsOnFinish).id("Open Downloads when a download finishes")
            }
            Section("Screen captures") {
                Toggle("Save copied page captures to Downloads", isOn: $saveCaptureCopies).id("Save copied page captures to Downloads")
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
        }
        .formStyle(.grouped)
    }
}

struct VideoSettingsSections: View {
    @Environment(Library.self) private var browser
    @AppStorage(Preferences.automaticVideoPiPKey) private var automaticVideoPiP = false
    @AppStorage(Preferences.automaticVideoPiPOnSpaceSwitchKey) private var automaticVideoPiPOnSpaceSwitch = true
    @AppStorage(Preferences.videoKeyControlsKey) private var videoKeyControls = false
    @AppStorage(FullscreenEscape.preferenceKey) private var fullscreenEscapeTwice = false
    @AppStorage("ark.fullscreen.keepBrowserWindow") private var keepBrowserWindowInFullscreen = false
    @AppStorage("ark.meetDocumentPiP") private var meetDocumentPiP = false
    @AppStorage("ark.video.waitForClick") private var videosWaitForClick = false
    @AppStorage(ArkVideoFloat.flicksKey) private var miniPlayerFlicks = false

    var body: some View {
        Section("Video and full screen") {
            Toggle("Require a click before videos play", isOn: $videosWaitForClick).id("Require a click before videos play")
                .onChange(of: videosWaitForClick) { _, enabled in
                    (browser.engine as? WebKitEngine)?.videosWaitForClick = enabled
                }
            Text("Applies to newly opened pages and, where supported, after the next navigation.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Press Escape twice to leave full screen", isOn: $fullscreenEscapeTwice).id("Press Escape twice to leave full screen")
            Toggle("Keep the browser window usable during full-screen video", isOn: $keepBrowserWindowInFullscreen).id("Keep the browser window usable during full-screen video")
        }
        Section("Picture in Picture") {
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

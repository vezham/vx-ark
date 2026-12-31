import VxUI
import SwiftUI
import BrowserCore
import Suggest
import UniformTypeIdentifiers
import VxAbout

struct SettingsView: View {
    @State private var sharing: CollectionSnapshot?
    @State private var importingLink = false
    @AppStorage(BrowserState.dimSleepingTabsPreference) private var dimSleepingTabs = false
    @AppStorage(BrowserCore.Space.freshLaunchPreference) private var startsFresh = false
    @AppStorage(GlobalPrivacyControl.preference) private var sendsPrivacySignal = true
    @AppStorage(HTTPSFirst.preference) private var httpsFirst = true
    @AppStorage(Webmail.preference) private var webmail = Webmail.none
    @AppStorage(PageCaptureImage.saveCopiesKey) private var saveCaptureCopies = false
    @AppStorage(PageZoom.preference) private var defaultZoom = 100
    @AppStorage(WebpageHandoff.preference) private var webpageHandoff = false
    @State private var showingResourceTiming = false
    @Environment(BrowserState.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @State private var braveKey = ""
    @State private var shortcutKeyword = ""
    @State private var shortcutTemplate = ""
    @State private var confirmClearHistory = false
    @State private var confirmClearWebsiteData = false
    @State private var spaceExportType: UTType = .json
    @State private var exportDocument: ArkSpaceLinkDocument?
    @State private var isExportingSpace = false
    @State private var isImportingSpace = false
    @State private var isImportingArc = false
    @State private var importingBackup = false
    @State private var exportFilename = "Ark Space"
    @State private var confirmCloudSync = false
    @State private var confirmCloudErase = false
    @State private var isChoosingSyncFolder = false
    @State private var spaceFileMessage: String?

    private func groupBinding(_ group: FilterGroup) -> Binding<Bool> {
        Binding {
            browser.settings.filterGroups.contains(group)
        } set: { on in
            if on { browser.settings.filterGroups.insert(group) } else { browser.settings.filterGroups.remove(group) }
        }
    }

    @ViewBuilder private var filterStatusRow: some View {
        let status = browser.filterStatus
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                if status.isUpdating {
                    Text("Updating filters…")
                } else if let last = status.lastUpdated {
                    Text("\(status.ruleCount.formatted()) rules")
                    Text("Updated \(last.formatted(.relative(presentation: .named)))")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Using the built-in starter list")
                    if ContentBlocker.rulesBaseURL != nil {
                        Text("Full filters download on Wi-Fi or cellular in the background.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let error = status.error {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            if status.isUpdating {
                ProgressView()
            } else if ContentBlocker.rulesBaseURL != nil {
                Button("Update") { Task { await browser.updateFilters() } }
                    .buttonStyle(.borderless)
            }
        }
    }

    private enum EngineChoice: String, CaseIterable, Identifiable {
        case google = "Google", duckDuckGo = "DuckDuckGo", brave = "Brave", custom = "Custom"
        var id: String { rawValue }
    }

    var body: some View {
        @Bindable var browser = browser
        NavigationStack {
            Form {
                Section {
                    Picker("Search engine", selection: engineBinding) {
                        ForEach(EngineChoice.allCases.filter { $0 != .custom || engineBinding.wrappedValue == .custom }) { Text($0.rawValue).tag($0) }
                    }
                    CustomSearchEditor(engine: $browser.settings.searchEngine)
                    if case .brave = browser.settings.searchEngine {
                        SecureField("Brave Search API key", text: $braveKey)
                            .onSubmit { browser.settings.searchEngine = .brave(apiKey: braveKey) }
                    }
                    Toggle("Search suggestions", isOn: $browser.settings.remoteSuggestions)
                    Toggle("Use only the selected engine for suggestions", isOn: $browser.settings.suggestionsFromSelectedEngineOnly)
                        .disabled(!browser.settings.remoteSuggestions)
                    Text("When off, Ark can also ask DuckDuckGo and Wikipedia for suggestions.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Return opens the top matching place", isOn: $browser.settings.returnOpensTopPlace)
                    ForEach(browser.settings.searchShortcuts) { shortcut in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(shortcut.keyword)
                                Text(shortcut.template).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Button("Remove") { browser.settings.searchShortcuts.removeAll { $0.id == shortcut.id } }
                        }
                    }
                    TextField("Keyword", text: $shortcutKeyword).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("example.com/search?q=%s", text: $shortcutTemplate).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Add site shortcut") {
                        let shortcut = SearchShortcut(keyword: shortcutKeyword, template: shortcutTemplate)
                        guard shortcut.isValid, !browser.settings.searchShortcuts.contains(where: { $0.keyword.caseInsensitiveCompare(shortcut.keyword) == .orderedSame }) else { return }
                        browser.settings.searchShortcuts.append(shortcut)
                        shortcutKeyword = ""
                        shortcutTemplate = ""
                    }
                    .disabled(!SearchShortcut(keyword: shortcutKeyword, template: shortcutTemplate).isValid || browser.settings.searchShortcuts.contains { $0.keyword.caseInsensitiveCompare(shortcutKeyword.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame })
                } header: {
                    Text("Search")
                } footer: {
                    Text("Outside private tabs, search suggestions send what you type to \(SuggestEngine.defaultSources(for: browser.settings.searchEngine).map(\.displayName).formatted(.list(type: .and))). Favourites, history, open tabs and the built-in list of popular sites are always matched on the device.")
                }

                Section {
                    Toggle("Save copied page captures to Downloads", isOn: $saveCaptureCopies)
                    Picker("Default page zoom", selection: $defaultZoom) {
                        ForEach(PageZoom.percentages, id: \.self) { Text("\($0)%").tag($0) }
                    }
                    .onChange(of: defaultZoom) { browser.refreshPageZoom() }
                    Toggle("Offer the current page with Handoff", isOn: $webpageHandoff)
                    Picker("Email links open in", selection: $webmail) {
                        ForEach(Webmail.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Desktop sites when unfolded", isOn: $browser.settings.desktopSitesWhenUnfolded)
                    NavigationLink("Website settings") { WebsiteSettingsView() }
                } header: {
                    Text("Websites")
                } footer: {
                    Text("On the inner display, pages ask for the desktop version like iPad Safari. Folded, they get the mobile version. Changes apply to pages you open next.")
                }

                Section("Blank Tab") { MobileHomeSettings() }

                Section("Tabs") {
                    Toggle("Dim sleeping tabs", isOn: $dimSleepingTabs)
                    Toggle("Start with a fresh session", isOn: $startsFresh)
                    Text("When Ark launches again, keep pins, favourites, groups and named tabs. Other Today tabs close.")
                        .font(.caption).foregroundStyle(.secondary)
                    Picker("Archive today tabs after", selection: $browser.settings.archiveAfterHours) {
                        Text("6 hours").tag(6.0)
                        Text("12 hours").tag(12.0)
                        Text("1 day").tag(24.0)
                        Text("2 days").tag(48.0)
                        Text("7 days").tag(168.0)
                        Text("30 days").tag(720.0)
                        Text("Never").tag(Double.greatestFiniteMagnitude)
                    }
                    Picker("Links from other apps open in", selection: $browser.settings.externalLinksSpaceID) {
                        Text("Current space").tag(UUID?.none)
                        ForEach(browser.regularSpaces) { s in Text(s.name).tag(Optional(s.id)) }
                    }
                    NavigationLink("Space Routing") { SpaceRoutingSettings() }
                }

                Section {
                    Toggle("Block ads and trackers", isOn: $browser.settings.blockContent)
                    if browser.settings.blockContent {
                        ForEach(FilterGroup.allCases) { group in
                            Toggle(isOn: groupBinding(group)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(group.title)
                                    Text(group.detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        filterStatusRow
                    }
                    Toggle("Decline cookie banners", isOn: $browser.settings.declineCookieBanners)
                    if GlobalPrivacyControl.available {
                        Toggle("Ask sites not to sell or share my data", isOn: $sendsPrivacySignal)
                        Text("Private tabs always send Global Privacy Control. Changes apply on the next page load.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Try HTTPS first", isOn: $httpsFirst)
                    Toggle("Remove tracking from links", isOn: $browser.settings.cleanLinks)
                    if browser.settings.cleanLinks {
                        Toggle("Remove only advertising click IDs", isOn: $browser.settings.cleanClickIDsOnly)
                    }
                } header: {
                    Text("Privacy")
                } footer: {
                    Text("Uses AdGuard's filter lists, refreshed every few days, and DuckDuckGo's cookie-banner engine, which picks \"reject\" for you. Click-ID-only cleaning keeps campaign tags like utm_source on links you open and copy. Switch everything off for one site from its page menu.")
                }

                Section("Spaces") {
                    ForEach(browser.regularSpaces) { space in
                        SpaceEditorRow(space: space)
                    }
                    Button("Add Space", systemImage: SpaceSymbolView.newSpaceIcon) { browser.addSpace() }
                    Button("Import Shared Link…", systemImage: "link") { importingLink = true }
                    Button("Import Space Links or Bookmarks…", systemImage: "square.and.arrow.down") {
                        importingBackup = false
                        isImportingSpace = true
                    }
                    Button("Import Spaces Backup…", systemImage: "square.and.arrow.down") {
                        importingBackup = true
                        isImportingSpace = true
                    }
                    Button("Import Arc Sidebar…", systemImage: "square.and.arrow.down") { isImportingArc = true }
                    Text("Transfer StorableSidebar.json from Arc’s Application Support folder on your Mac to Files on this device.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Export Spaces Backup…", systemImage: "square.and.arrow.up") {
                        do {
                            exportDocument = ArkSpaceLinkDocument(data: try browser.allSpacesBackupData())
                            exportFilename = "Ark Spaces"
                            spaceExportType = .json
                            isExportingSpace = true
                        } catch { spaceFileMessage = error.localizedDescription }
                    }
                    Button("Export All Spaces as Bookmarks…", systemImage: "bookmark") {
                        exportFilename = "Ark Spaces"
                        spaceExportType = .html
                        exportDocument = ArkSpaceLinkDocument(data: Data(browser.allSpacesBookmarksHTML().utf8))
                        isExportingSpace = true
                    }
                    Menu("Share Space Links…", systemImage: "square.and.arrow.up") {
                        ForEach(browser.regularSpaces) { space in
                            if let archive = SpaceLinkArchive(space: space,
                                                              websiteProfileName: browser.websiteProfileName(for: space)) {
                                CollectionShareMenu("\(space.name)", archive: archive) {
                                    sharing = CollectionSnapshot(id: space.id, archive: archive)
                                }
                            }
                        }
                    }
                    Menu {
                        ForEach(browser.regularSpaces) { space in
                            Button("Export \(space.name)") { exportSpaceLinks(space) }
                        }
                    } label: {
                        Label("Export Space Links…", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                }

                Section {
                    LabeledContent("Folder", value: browser.syncCoordinator.folderName ?? "Not configured")
                    LabeledContent("Status", value: syncStatus)
                    if let lastSyncedAt = browser.syncCoordinator.lastSyncedAt {
                        LabeledContent("Last synced", value: lastSyncedAt.formatted(.relative(presentation: .named)))
                    }
                    Button("Choose Shared Folder…", systemImage: "folder") { isChoosingSyncFolder = true }
                    Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") {
                        Task { await browser.syncNow() }
                    }
                    .disabled(!browser.syncCoordinator.isConfigured || isSyncing)
                    if BrowserCloudBridge.containerIdentifier != nil {
                        Button(browser.syncCoordinator.usesCloud ? "Disconnect iCloud" : "Sync with private iCloud…") {
                            if browser.syncCoordinator.usesCloud {
                                Task { await browser.syncCoordinator.setCloudEnabled(false) }
                            } else { confirmCloudSync = true }
                        }
                        .confirmationDialog("Sync Ark with iCloud?", isPresented: $confirmCloudSync, titleVisibility: .visible) {
                            Button("Start Sync") {
                                Task {
                                    await browser.syncCoordinator.setCloudEnabled(true)
                                    if browser.syncCoordinator.usesCloud { await browser.syncNow() }
                                }
                            }
                        } message: {
                            Text("Sync Spaces, pins, favorites and preferences. Today tabs will mirror across devices, including closures. History & Archive stays off. This replaces shared-folder sync.")
                        }
                        .disabled(isSyncing || browser.syncCoordinator.connectingCloud)
                        if browser.syncCoordinator.usesCloud {
                            Button("Delete browser data from iCloud…", role: .destructive) { confirmCloudErase = true }
                                .disabled(isSyncing || browser.syncCoordinator.connectingCloud)
                                .alert("Delete browser data from iCloud?", isPresented: $confirmCloudErase) {
                                    Button("Cancel", role: .cancel) { }
                                    Button("Delete", role: .destructive) { Task { await browser.syncCoordinator.eraseCloudData() } }
                                } message: {
                                    Text("This removes synced browser data from iCloud. Your membership card, local browser data and shared folders stay intact. Other devices stop syncing browser data on their next sync.")
                                }
                        }
                    }
                    if browser.syncCoordinator.isConfigured {
                        Button("Disconnect", role: .destructive) { browser.syncCoordinator.disconnect() }
                    }
                }
                SyncOptionsView(coordinator: browser.syncCoordinator, sync: { await browser.syncNow() })
                Section("Tabs from other devices") {
                    if browser.syncCoordinator.otherDevices.isEmpty {
                        Text(browser.syncCoordinator.sharesOpenTabs
                             ? "No other devices are sharing Today tabs yet."
                             : "Choose Show tabs from other devices under Today tabs to see shared links here.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(browser.syncCoordinator.otherDevices) { device in
                        VStack(alignment: .leading, spacing: 8) {
                            Label(device.name, systemImage: "iphone.and.arrow.forward")
                                .font(.headline)
                            ForEach(device.spaces) { space in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(space.name).font(.subheadline).foregroundStyle(.secondary)
                                    ForEach(space.tabs) { tab in
                                        Button {
                                            let target = browser.regularSpaces.first { $0.id == space.id } ?? browser.currentSpace
                                            browser.newTab(url: tab.url, in: target, source: .link)
                                            dismiss()
                                        } label: {
                                            Label(tab.title, systemImage: "arrow.up.right.square")
                                                .lineLimit(1)
                                        }
                                    }
                                }
                            }
                            Text("Updated \(device.updatedAt.formatted(.relative(presentation: .named)))")
                                .font(.caption).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section {
                    Button("Clear Cache") { Task { await browser.clearCache() } }
                    Button("Clear History", role: .destructive) { confirmClearHistory = true }
                    Button("Clear Cookies and Site Data", role: .destructive) { confirmClearWebsiteData = true }
                } footer: {
                    Text("Clearing cookies and site data signs you out of websites.")
                }

                DeveloperToolsCatalogSection { browser.currentWebView }
                Button("Resource timing") { showingResourceTiming = true }
                    .disabled(browser.currentWebView == nil)
                    .sheet(isPresented: $showingResourceTiming) {
                        if let page = browser.currentWebView {
                            NavigationStack {
                                ResourceTimingReport(page: page)
                                    .toolbar { Button("Done") { showingResourceTiming = false } }
                            }
                        }
                    }

                Section("About") {
                    NavigationLink("My Ark") {
                        ScrollView {
                            ArkMembershipCard()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 24)
                        }
                        .navigationTitle("My Ark")
                        .navigationBarTitleDisplayMode(.inline)
                    }
                    ArkSignupLink()
                    Link("Ark Website", destination: URL(string: "https://ark.vezham.com")!)
                    NavigationLink {
                        AboutArk()
                            .environment(\.openURL, OpenURLAction { url in
                                browser.newTab(url: url, in: browser.currentSpace, source: .link)
                                dismiss()
                                return .handled
                            })
                    } label: {
                        LabeledContent("About Ark", value: VxAppVersion().display)
                    }
                    .accessibilityIdentifier("ark.settings.about")
                }
            }
            .accessibilityIdentifier("ark.settings.form")
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Clear history, archived tabs and recently closed tabs?", isPresented: $confirmClearHistory, titleVisibility: .visible) {
                Button("Clear History", role: .destructive) { Task { await browser.clearHistory() } }
            }
            .confirmationDialog("Clear all cookies and site data?", isPresented: $confirmClearWebsiteData, titleVisibility: .visible) {
                Button("Clear Cookies and Site Data", role: .destructive) { Task { await browser.clearWebsiteData() } }
            } message: {
                Text("This signs you out of websites. Your tabs, history and favourites stay.")
            }
            .onAppear {
                if case .brave(let key) = browser.settings.searchEngine { braveKey = key }
            }
            .sheet(item: $sharing) { CollectionLinkSheet($0) }
            .sheet(isPresented: $importingLink) {
                CollectionImportSheet { archive in
                    let space = browser.importSpaceLinks(archive)
                    spaceFileMessage = "Imported \(space.name)."
                }
            }
            .fileImporter(isPresented: $isImportingSpace, allowedContentTypes: importingBackup ? [.json] : [.json, .html], onCompletion: importSpaceLinks)
            .fileImporter(isPresented: $isImportingArc, allowedContentTypes: [.json], onCompletion: importArcSidebar)
            .fileImporter(isPresented: $isChoosingSyncFolder, allowedContentTypes: [.folder]) { result in
                if case .failure(let error) = result, error is CancellationError { return }
                do {
                    try browser.syncCoordinator.selectFolder(result.get())
                    Task { await browser.syncNow() }
                } catch {
                    spaceFileMessage = error.localizedDescription
                }
            }
            .fileExporter(isPresented: $isExportingSpace, document: exportDocument, contentType: spaceExportType,
                          defaultFilename: exportFilename) { result in
                if case .failure = result { spaceFileMessage = "Couldn’t export Space links." }
                exportDocument = nil
            }
            .alert("Space Links", isPresented: Binding(get: { spaceFileMessage != nil },
                                                        set: { if !$0 { spaceFileMessage = nil } })) {
                Button("OK", role: .cancel) { spaceFileMessage = nil }
            } message: {
                Text(spaceFileMessage ?? "")
            }
        }
    }

    private var isSyncing: Bool {
        if case .syncing = browser.syncCoordinator.state { return true }
        return false
    }

    private var syncStatus: String {
        switch browser.syncCoordinator.state {
        case .off: "Off"
        case .ready: "Ready"
        case .syncing: "Syncing…"
        case .synced: "Synced"
        case .failed(let message): message
        }
    }

    private func exportSpaceLinks(_ space: Space) {
        guard let archive = SpaceLinkArchive(space: space,
                                             websiteProfileName: browser.websiteProfileName(for: space)) else { return }
        do {
            exportFilename = "Ark Space"
            spaceExportType = .json
            exportDocument = ArkSpaceLinkDocument(data: try archive.encoded())
            isExportingSpace = true
        } catch {
            spaceFileMessage = error.localizedDescription
        }
    }

    private func importArcSidebar(_ result: Result<URL, any Error>) {
        Task {
            do {
                let url = try result.get()
                let sidebar = try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    var coordinatedError: NSError?
                    var imported: Result<ArcSidebarImport, any Error>?
                    NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinatedError) { readableURL in
                        imported = Result {
                            let file = try FileHandle(forReadingFrom: readableURL)
                            defer { try? file.close() }
                            var data = Data()
                            while data.count <= ArcSidebarImport.maximumBytes {
                                let remaining = ArcSidebarImport.maximumBytes + 1 - data.count
                                guard let chunk = try file.read(upToCount: min(65_536, remaining)), !chunk.isEmpty else { break }
                                data.append(chunk)
                            }
                            return try ArcSidebarImport(data: data)
                        }
                    }
                    if let coordinatedError { throw coordinatedError }
                    guard let imported else { throw CocoaError(.fileReadUnknown) }
                    return try imported.get()
                }.value
                browser.importArcSidebar(sidebar)
                spaceFileMessage = "Imported Arc Spaces and favourites."
            } catch let error as ArcSidebarImport.ImportError {
                spaceFileMessage = error.localizedDescription
            } catch {
                spaceFileMessage = "Couldn’t read the Arc sidebar file."
            }
        }
    }

    private func importSpaceLinks(_ result: Result<URL, any Error>) {
        let isBackup = importingBackup
        Task {
            do {
                let url = try result.get()
                if isBackup {
                    let backup = try await Task.detached(priority: .userInitiated) {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        return try BrowserSpacesBackup(data: BrowserSpacesBackup.read(url))
                    }.value
                    try browser.restoreAllSpacesBackup(backup)
                    spaceFileMessage = "Imported Spaces backup."
                    return
                }
                let archive = try await SpaceLinkArchive.readSelectedFile(url)
                let space = browser.importSpaceLinks(archive)
                spaceFileMessage = "Imported \(space.name)."
            } catch let error as SpaceLinkArchive.InvalidArchive {
                spaceFileMessage = error.localizedDescription
            } catch {
                spaceFileMessage = "Couldn’t read the Ark Space file."
            }
        }
    }

    private var engineBinding: Binding<EngineChoice> {
        Binding {
            switch browser.settings.searchEngine {
            case .google: .google
            case .duckDuckGo: .duckDuckGo
            case .custom: .custom
            case .brave: .brave
            }
        } set: { choice in
            switch choice {
            case .google: browser.settings.searchEngine = .google
            case .duckDuckGo: browser.settings.searchEngine = .duckDuckGo
            case .custom: break
            case .brave: browser.settings.searchEngine = .brave(apiKey: braveKey)
            }
        }
    }
}

private struct ArkSpaceLinkDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .html] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct SpaceEditorRow: View {
    @Environment(BrowserState.self) private var browser
    @Bindable var space: Space
    @State private var showsGradient = false
    @State private var profileName = ""
    @State private var creatingProfile = false
    @State private var editingProfileID: UUID?
    @State private var deletingProfileID: UUID?
    @State private var confirmingProfileDeletion = false

    private let symbols = ["house.fill", "briefcase.fill", "book.fill", "gamecontroller.fill",
                           "cart.fill", "airplane", "paintpalette.fill", "hammer.fill"]

    var body: some View {
        HStack {
            Menu {
                ForEach(symbols, id: \.self) { sym in
                    Button(sym, systemImage: sym) { space.symbol = sym; browser.scheduleSave() }
                }
            } label: {
                SpaceSymbolView(space.symbol)
                    .foregroundStyle(SpacePalette.color(space.colorIndex))
                    .frame(width: 28)
            }
            TextField("Name", text: $space.name)
                .onSubmit { browser.scheduleSave() }
            Menu {
                Button("Edit Gradient…") { showsGradient = true }
                ForEach(SpacePalette.colors.indices, id: \.self) { i in
                    Button { space.gradient = nil; space.colorIndex = i; browser.scheduleSave() } label: {
                        Label("Colour \(i + 1)", systemImage: "circle.fill")
                    }
                    .tint(SpacePalette.color(i))
                }
            } label: {
                Circle().fill(SpacePalette.color(space.colorIndex))
                    .overlay { if let gradient = space.gradient { gradient.surface.clipShape(Circle()) } }
                    .frame(width: 18, height: 18)
            }
            profileMenu
        }
        .sheet(isPresented: $showsGradient) {
            NavigationStack {
                Form { VxGradientEditor(gradient: $space.gradient, save: browser.scheduleSave) }
                    .navigationTitle(space.name)
                    .toolbar { Button("Done") { showsGradient = false } }
            }.presentationDetents([.medium, .large])
        }
        .alert(editingProfileID == nil ? "New Website Profile" : "Rename Website Profile", isPresented: $creatingProfile) {
            TextField("Profile Name", text: $profileName)
            Button("Cancel", role: .cancel) { editingProfileID = nil }
            Button(editingProfileID == nil ? "Create" : "Save") {
                if let id = editingProfileID {
                    browser.renameWebsiteProfile(id, to: profileName)
                    editingProfileID = nil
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
            Text("Spaces using this profile return to Default. Its sign-ins, site data, history, and favorites will be deleted from this device.")
        }
        .swipeActions {
            if browser.regularSpaces.count > 1 {
                Button("Delete", role: .destructive) { browser.deleteSpace(space) }
            }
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
            Divider()
            Button("New Website Profile…") {
                profileName = ""
                editingProfileID = nil
                creatingProfile = true
            }
            if let selected {
                Button("Rename \(selected.name)…") {
                    profileName = selected.name
                    editingProfileID = selected.id
                    creatingProfile = true
                }
                Button("Delete \(selected.name)…", role: .destructive) {
                    deletingProfileID = selected.id
                    confirmingProfileDeletion = true
                }
            }
        } label: {
            Image(systemName: "person.crop.circle")
                .foregroundStyle(space.websiteProfileID == nil ? Color.secondary : Color.primary)
        }
        .accessibilityLabel("Website Profile for \(space.name)")
        .accessibilityValue(selected?.name ?? "Default")
    }
}

/// Every site with a remembered permission or a desktop/mobile choice. Swipe to forget.
struct WebsiteSettingsView: View {
    @Environment(BrowserState.self) private var browser

    private var hosts: [String] {
        Set(browser.settings.sitePermissions.keys).union(browser.settings.siteDesktopOverrides.keys)
            .union(browser.settings.blockingDisabledHosts).sorted()
    }

    var body: some View {
        List {
            if hosts.isEmpty {
                ContentUnavailableView("No website settings", systemImage: "globe",
                                       description: Text("Permissions you grant, sites you switch to desktop or mobile, and sites with blockers off show up here."))
            }
            ForEach(hosts, id: \.self) { host in
                VStack(alignment: .leading, spacing: 4) {
                    Text(host).font(.body.weight(.medium))
                    Text(summary(for: host)).font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            .onDelete { idx in
                for host in idx.map({ hosts[$0] }) {
                    browser.forgetPermissions(for: host)
                    browser.settings.siteDesktopOverrides[host] = nil
                    browser.settings.blockingDisabledHosts.remove(host)
                }
            }
        }
        .navigationTitle("Website Settings")
        .toolbar { EditButton() }
    }

    private func summary(for host: String) -> String {
        var parts: [String] = []
        if let d = browser.settings.siteDesktopOverrides[host] { parts.append(d ? "Desktop site" : "Mobile site") }
        if browser.settings.blockingDisabledHosts.contains(host) { parts.append("Blockers off") }
        for (perm, allowed) in (browser.settings.sitePermissions[host] ?? [:]).sorted(by: { $0.key < $1.key }) {
            let name = SitePermission(rawValue: perm).map { p in
                switch p {
                case .camera: "Camera"
                case .microphone: "Microphone"
                case .cameraAndMicrophone: "Camera and microphone"
                case .motion: "Motion"
                }
            } ?? perm
            parts.append("\(name): \(allowed ? "Allow" : "Deny")")
        }
        return parts.joined(separator: " · ")
    }
}

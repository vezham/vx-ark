import SwiftUI
import AppKit
import BrowserCore
import BrowserEngine

/// A page's dialog, sign-in or permission request. Always names the site, so a page can't pass
/// itself off as the browser.
struct PromptSheet: View {
    @Environment(Browser.self) private var browser
    let prompt: Prompt
    @State private var text = ""
    @State private var user = ""
    @State private var password = ""

    var body: some View {
        if case .openApp(let app, let appURL, let host) = prompt.kind {
            OpenAppSheet(app: app, appURL: appURL, host: host) { browser.answer($0) }
        } else {
            dialog
        }
    }

    private var dialog: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            if let message, !message.isEmpty {
                ScrollView { Text(message).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                    .frame(maxHeight: 220)
                    .fixedSize(horizontal: false, vertical: true)
            }
            fields
            HStack {
                Spacer()
                if showsCancel {
                    Button(cancelTitle) { browser.answer(.cancel) }
                        .keyboardShortcut(.cancelAction)
                }
                Button(okTitle) { browser.answer(okResponse) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            if case .dialog(.prompt(_, _, let d)) = prompt.kind { text = d }
        }
    }

    private var title: String {
        switch prompt.kind {
        case .dialog(.alert(let host, _)), .dialog(.confirm(let host, _)), .dialog(.prompt(let host, _, _)):
            "\(host) says"
        case .dialog(.credentials(let host, _)):
            "Sign in to \(host)"
        case .permission(.screen, let host) where browser.glance?.id == prompt.tabID:
            "Choose a window to share with \(host)?"
        case .permission(let p, let host):
            "Allow \(host) to \(p.phrase)?"
        case .openApp(let app, _, let host):
            "Allow \(host) to open \(app)?"
        case .agent(let caller, _, let host):
            "Let \(caller) act on \(host)?"
        }
    }

    private var message: String? {
        switch prompt.kind {
        case .dialog(.alert(_, let m)), .dialog(.confirm(_, let m)), .dialog(.prompt(_, let m, _)): m
        case .dialog(.credentials(_, let realm)): realm.map { "The site says: “\($0)”" }
        case .permission(.screen, _): "macOS will ask you to select what to share."
        case .permission, .openApp: "You can change this later in Settings."
        case .agent(_, let action, _):
            "It wants to \(action.lowercased()). It works as you, in the Agent space where you can watch. You can take this back in Settings > Agents, and Stop pauses every agent."
        }
    }

    @ViewBuilder private var fields: some View {
        switch prompt.kind {
        case .dialog(.prompt):
            TextField("", text: $text).textFieldStyle(.roundedBorder)
        case .dialog(.credentials):
            TextField("User name", text: $user).textFieldStyle(.roundedBorder).textContentType(.username)
            SecureField("Password", text: $password).textFieldStyle(.roundedBorder).textContentType(.password)
        default:
            EmptyView()
        }
    }

    private var showsCancel: Bool {
        if case .dialog(.alert) = prompt.kind { return false }
        return true
    }

    private var cancelTitle: String {
        if case .permission = prompt.kind { return "Don't Allow" }
        if case .openApp = prompt.kind { return "Don't Allow" }
        if case .agent = prompt.kind { return "Don't Allow" }
        return "Cancel"
    }

    private var okTitle: String {
        switch prompt.kind {
        case .permission: "Allow"
        case .openApp(let app, _, _): "Open \(app)"
        case .agent: "Allow on This Site"
        case .dialog(.credentials): "Sign In"
        default: "OK"
        }
    }

    private var okResponse: EngineDialogResponse {
        switch prompt.kind {
        case .dialog(.prompt): .text(text)
        case .dialog(.credentials): .credentials(user: user, password: password)
        default: .ok
        }
    }
}

private struct OpenAppSheet: View {
    let app: String
    let appURL: URL
    let host: String
    let answer: (EngineDialogResponse) -> Void

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                    .resizable().frame(width: 56, height: 56).accessibilityHidden(true)
                Text("Open in \(app)?").font(.title3.weight(.semibold))
                Text("\(host) wants to open this link in \(app).")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Button("Open") { answer(.ok) }
                        .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                    Button("Not Now") { answer(.cancel) }
                        .buttonStyle(.glass).keyboardShortcut(.cancelAction)
                }
                GridRow {
                    Button("Always Open") { answer(Prompt.alwaysOpen) }.buttonStyle(.glass)
                    Button("Don’t Open") { answer(Prompt.neverOpen) }.buttonStyle(.glass)
                }
            }
            .controlSize(.large)
            .buttonBorderShape(.capsule)
            Text("Always Open and Don’t Open are remembered for \(host). Change them from the site menu or Settings › Privacy.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(width: 340)
    }
}

/// Recent entries get a day heading; older entries share a rolling week.
struct LibraryListPeriod: Hashable, Comparable {
    let daysAgo: Int

    init(_ date: Date, today: Date) {
        let calendar = Calendar.current
        let days = max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                                   to: calendar.startOfDay(for: today)).day ?? 0)
        daysAgo = days < 7 ? days : days / 7 * 7
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.daysAgo < rhs.daysAgo }

    var title: String {
        switch daysAgo {
        case 0: "Today"
        case 1: "Yesterday"
        case 2..<7: "\(daysAgo) days ago"
        case 7: "1 week ago"
        default: "\(daysAgo / 7) weeks ago"
        }
    }
}

extension View {
    func libraryPanelRow() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
            .listRowInsets(EdgeInsets(top: 1, leading: 10, bottom: 1, trailing: 8))
            .listRowSeparator(.hidden)
    }
}

struct ArchivePanel: View {
    @Environment(Browser.self) private var browser
    @State private var section: ArchiveSection

    init(initial: ArchiveSection = .archived) { _section = State(initialValue: initial) }

    private var sectionPicker: some View {
        Picker("Archive", selection: $section) {
            ForEach(ArchiveSection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .labelsHidden()
    }

    var body: some View {
        if browser.isPrivateWindow || browser.currentSpace.isPrivate {
            ContentUnavailableView("History Is Private", systemImage: "eye.slash")
        } else {
            VStack(spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    sectionPicker.pickerStyle(.segmented).fixedSize()
                    sectionPicker.pickerStyle(.menu)
                }
                .padding(10)
                Divider()
                switch section {
                case .archived: ArchivedTabList()
                case .history:
                    let profile = browser.currentSpace.websiteProfileID
                    ProfileVisitList(store: browser.library.profileHistory.store(for: profile)) { url in
                        browser.newTab(url: url, in: browser.currentSpace, source: .link)
                    } remove: { urls in
                        await browser.library.removeHistoryVisits(urls, profileID: profile)
                    }.id(profile)
                case .recent:
                    let tabs = browser.recentlyClosed.reversed().filter { $0.websiteSessionProfileID == browser.currentSpace.websiteProfileID }
                    if tabs.isEmpty {
                        ContentUnavailableView("No Recently Closed Tabs", systemImage: "clock")
                    } else {
                        List(tabs) { tab in
                            Button { browser.reopenClosedTab(id: tab.id) } label: {
                                HStack {
                                    TabIcon(tab: tab, size: 16)
                                    Text(tab.displayTitle).lineLimit(1)
                                    Spacer()
                                }.contentShape(.rect)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

private struct ArchivedTabList: View {
    @Environment(Browser.self) private var browser
    @State private var search = ""
    @State private var automatic: Bool?
    @State private var showingFilters = false
    @State private var location = Location.all

    private enum Location: Hashable {
        case all, littleArk, space(UUID)
    }

    private var profileArchive: [BrowserTab] {
        browser.archive.filter { $0.websiteSessionProfileID == browser.currentSpace.websiteProfileID }
    }

    private var filtered: [BrowserTab] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return profileArchive.filter { tab in
            if let automatic, tab.archiveInfo?.automatic != automatic { return false }
            switch location {
            case .littleArk where tab.archiveInfo == nil || tab.archiveInfo?.spaceID != nil: return false
            case .space(let id) where tab.archiveInfo?.spaceID != id: return false
            default: break
            }
            return query.isEmpty || tab.displayTitle.localizedCaseInsensitiveContains(query)
                || tab.url?.absoluteString.localizedCaseInsensitiveContains(query) == true
        }
    }

    private func filterChoice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(selected ? Color.accentColor : Color.secondary.opacity(0.12), in: .capsule)
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var filterControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Filter Archived Tabs").font(.headline)
                Spacer()
                Button("Done") { showingFilters = false }
            }
            Text("How was the tab closed?").font(.subheadline)
            HStack {
                filterChoice("Auto-Closed", selected: automatic == true) { automatic = automatic == true ? nil : true }
                filterChoice("Manually Closed", selected: automatic == false) { automatic = automatic == false ? nil : false }
            }
            Text("Where was the tab?").font(.subheadline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80))], alignment: .leading) {
                filterChoice("Little Ark", selected: location == .littleArk) {
                    location = location == .littleArk ? .all : .littleArk
                }
                ForEach(browser.regularSpaces) { space in
                    let choice = Location.space(space.id)
                    filterChoice(space.name, selected: location == choice) {
                        location = location == choice ? .all : choice
                    }
                }
            }
        }
        .padding(12)
    }

    var body: some View {
        @Bindable var browser = browser
        VStack(spacing: 0) {
            if showingFilters {
                ScrollView { filterControls }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: 210)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack {
                    TextField("Search Archive…", text: $search)
                        .textFieldStyle(.roundedBorder)
                    Button { showingFilters = true } label: {
                        Image(systemName: automatic == nil && location == .all
                              ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Filter Archived Tabs").chromeIconHint("Filter Archived Tabs")
                    Button("Clear All") { browser.confirmingArchiveClear = true }
                        .disabled(profileArchive.isEmpty)
                }
                .padding(12)
            }
            Divider()
            let matches = filtered
            if profileArchive.isEmpty {
                let subtitle = browser.settings.automaticArchiveInterval == nil
                    ? "Automatic archiving is off."
                    : "Inactive Today tabs are archived after \(browser.settings.archiveAfterHours.formatted()) hours."
                ContentUnavailableView("No Archived Tabs", systemImage: "archivebox", description: Text(subtitle))
            } else if matches.isEmpty {
                ContentUnavailableView("No Matching Tabs", systemImage: "archivebox")
            } else {
                let today = Date.now
                let days = Dictionary(grouping: matches) { tab in
                    tab.archiveInfo.map { LibraryListPeriod($0.date, today: today) }
                }
                List {
                    ForEach(days.keys.compactMap { $0 }.sorted(), id: \.self) { day in
                        Section(day.title) {
                            archiveRows(days[day] ?? [])
                        }
                    }
                    if let older = days[nil] {
                        Section("Earlier Archive") { archiveRows(older) }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .confirmationDialog("Clear archived tabs in this profile?", isPresented: $browser.confirmingArchiveClear, titleVisibility: .visible) {
            Button("Clear Archive", role: .destructive) { browser.library.clearArchive(profileID: browser.currentSpace.websiteProfileID) }
        }
    }

    private func archiveRows(_ tabs: [BrowserTab]) -> some View {
        ForEach(tabs) { tab in
            let address = tab.url?.formatted(.url.scheme(.never).user(.never).password(.never)
                .host(.always).port(.always).path(.always).query(.never).fragment(.never))
            Button {
                // A restored row disappears under the pointer before the second click arrives.
                if let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp].contains(event.type),
                   event.clickCount > 1 { return }
                browser.restoreFromArchive(tab)
            } label: {
                HStack(spacing: 10) {
                    TabIcon(tab: tab, size: 16)
                    VStack(alignment: .leading) {
                        Text(tab.displayTitle).lineLimit(1)
                        if let address, !address.isEmpty {
                            Text(address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer()

                }
                .padding(.vertical, 4)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .libraryPanelRow()
            .contextMenu {
                Button("Remove from Archive", role: .destructive) { browser.library.removeArchivedTab(tab.id) }
            }
            .accessibilityLabel("Restore \(tab.displayTitle)")
            .accessibilityValue(Text(address ?? ""))
        }
    }
}

struct BrowsingHistoryPage: View {
    static let url = URL(string: "ark://history")!
    static func matches(_ url: URL?) -> Bool { url?.scheme == "ark" && url?.host() == "history" }

    @Environment(Browser.self) private var browser

    var body: some View { ArchivePanel(initial: .history) }
}

private struct ProfileVisitList: View {
    let store: HistoryStore
    let open: (URL) -> Void
    let remove: (Set<URL>) async -> Void
    @State private var host: String?
    @State private var selection: Set<URL> = []
    @State private var pendingRemoval: Set<URL> = []
    @State private var search = ""
    @State private var limit = 100
    @State private var revision = 0
    @State private var visits: [HistoryStore.ImportedVisit] = []

    private struct Query: Equatable {
        let search: String
        let limit: Int
        let revision: Int
        let host: String?
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search History…", text: $search).textFieldStyle(.roundedBorder)
                if let host {
                    Button { self.host = nil } label: { Label(host, systemImage: "xmark.circle") }
                        .chromeHint("Show all sites")
                }
                if !selection.isEmpty {
                    Button("Delete Selected (\(selection.count))") { pendingRemoval = selection }
                    Button("Deselect All") { selection.removeAll() }
                }
            }.padding(12)
            Divider()
            if visits.isEmpty {
                ContentUnavailableView(search.isEmpty ? "No Browsing History" : "No Matching Pages", systemImage: "clock")
            } else {
                List {
                    ForEach(visits.prefix(limit), id: \.url) { visit in
                        visitRow(visit)
                    }
                    if visits.count > limit { Button("Show More") { limit += 100 } }
                }
            }
        }
        .confirmationDialog("Delete selected pages from history?", isPresented: Binding(
            get: { !pendingRemoval.isEmpty }, set: { if !$0 { pendingRemoval.removeAll() } }
        ), titleVisibility: .visible, presenting: pendingRemoval) { urls in
            Button("Delete from History", role: .destructive) {
                selection.subtract(urls)
                Task { await remove(urls) }
            }
        }
        .onChange(of: search) { limit = 100; selection.removeAll() }
        .onChange(of: host) { limit = 100; selection.removeAll() }
        .onReceive(NotificationCenter.default.publisher(for: HistoryStore.didChange)
            .receive(on: RunLoop.main)) { notification in
                if notification.object as? HistoryStore === store { revision += 1 }
            }
        .task(id: Query(search: search, limit: limit, revision: revision, host: host)) {
            let result = await store.extensionHistory(matching: search, start: .distantPast, end: .distantFuture, limit: limit + 1, host: host)
            if !Task.isCancelled {
                visits = result
                selection.formIntersection(result.prefix(limit).map(\.url))
            }
        }
    }

    private func visitRow(_ visit: HistoryStore.ImportedVisit) -> some View {
        let title = visit.title.isEmpty ? visit.url.absoluteString : visit.title
        return HStack {
            Toggle("Select " + title, isOn: Binding(
                get: { selection.contains(visit.url) },
                set: { if $0 { selection.insert(visit.url) } else { selection.remove(visit.url) } }
            )).toggleStyle(.checkbox).labelsHidden()
            Button { open(visit.url) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).lineLimit(1)
                    Text(visit.url.absoluteString).lineLimit(1).foregroundStyle(.secondary)
                    Text(visit.lastVisit.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }.buttonStyle(.plain)
            Menu {
                if let site = visit.url.host()?.lowercased() {
                    Button("More from this site") { search = ""; host = site }
                }
                Button("Delete from history", role: .destructive) { pendingRemoval = [visit.url] }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("History actions").chromeIconHint("History Actions")
        }.accessibilityElement(children: .contain)
    }
}

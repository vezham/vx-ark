import AppKit
import BrowserCore
import SwiftUI

struct StoragePanel: View {
    @Environment(Browser.self) private var browser
    @State private var showingTrash = false

    var body: some View {
        if browser.showingPrivateContent {
            ContentUnavailableView("Storage Is Private", systemImage: "eye.slash")
        } else {
            @Bindable var browser = browser
            let profile = browser.currentSpace.websiteProfileID
            VStack(spacing: 0) {
                StoragePicker(showingTrash: $showingTrash)
                    .fixedSize().frame(maxWidth: .infinity, alignment: .leading).padding(12)
                Divider()
                if showingTrash {
                    TrashList()
                } else {
                    ArchiveTimeline { browser.confirmingArchiveClear = true }
                }
            }
            .confirmationDialog("Clear closed tabs in this profile? Visited pages will stay in history.",
                                isPresented: $browser.confirmingArchiveClear, titleVisibility: .visible) {
                Button("Clear Closed Tabs", role: .destructive) { browser.library.clearArchive(profileID: profile) }
            }
            .id(profile)
            .onChange(of: browser.confirmingArchiveClear, initial: true) { _, clearing in
                if clearing { showingTrash = false }
            }
        }
    }
}

/// SwiftUI's segmented picker on macOS drops the image from a Label.
private struct StoragePicker: NSViewRepresentable {
    @Binding var showingTrash: Bool

    func makeCoordinator() -> Coordinator { Coordinator($showingTrash) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: ["Archive", "Trash"], trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.select(_:)))
        control.controlSize = .large
        control.setImage(NSImage(systemSymbolName: "archivebox", accessibilityDescription: nil), forSegment: 0)
        control.setImage(NSImage(systemSymbolName: "trash", accessibilityDescription: nil), forSegment: 1)
        control.setAccessibilityLabel("Storage")
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        control.selectedSegment = showingTrash ? 1 : 0
    }

    @MainActor final class Coordinator: NSObject {
        let selection: Binding<Bool>
        init(_ selection: Binding<Bool>) { self.selection = selection }
        @objc func select(_ control: NSSegmentedControl) { selection.wrappedValue = control.selectedSegment == 1 }
    }
}

private struct TrashList: View {
    @Environment(Browser.self) private var browser
    @State private var pending: Set<UUID> = []

    var body: some View {
        let trash = browser.library.trash
        let profile = browser.currentSpace.websiteProfileID
        let entries = trash.items(for: profile)
        VStack(spacing: 0) {
            if entries.isEmpty {
                ContentUnavailableView("Trash Is Empty", systemImage: "trash",
                    description: Text("Deleted Spaces, folders, bookmarks and favourites stay here for 30 days on this Mac."))
            } else {
                List(entries) { entry in
                    HStack(spacing: 10) {
                        Image(systemName: entry.kind.icon).frame(width: 20).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.title).lineLimit(1)
                            Text("\(entry.kind.name) · Expires \(entry.expires.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Button {
                            if !browser.library.restoreTrash(entry.id, in: browser) {
                                browser.showToast("Couldn’t restore \(entry.title). Check for an existing copy.")
                            }
                        } label: { Image(systemName: "arrow.uturn.backward").frame(width: 24, height: 24) }
                        .buttonStyle(.plain).chromeIconHint("Restore").accessibilityLabel("Restore \(entry.title)")
                        Button { pending = [entry.id] } label: { Image(systemName: "trash").frame(width: 24, height: 24) }
                            .buttonStyle(.plain).chromeIconHint("Delete Permanently").accessibilityLabel("Delete \(entry.title) Permanently")
                    }.libraryPanelRow()
                }.listStyle(.plain).scrollContentBackground(.hidden)
                Divider()
                HStack {
                    Text("Kept for 30 days on this Mac").foregroundStyle(.secondary)
                    Spacer()
                    Button("Empty Trash…") { pending = Set(entries.map(\.id)) }
                }.font(.caption).padding(10)
            }
        }
        .confirmationDialog(pending.count == 1 ? "Permanently delete this item?" : "Permanently delete \(pending.count) items from this profile?",
                            isPresented: Binding(get: { !pending.isEmpty }, set: { if !$0 { pending = [] } }),
                            titleVisibility: .visible, presenting: pending) { ids in
            Button("Delete Permanently", role: .destructive) {
                if !trash.remove(ids, profile: profile) { browser.showToast("Couldn’t empty Trash") }
            }
        }
    }
}

struct BrowsingHistoryPage: View {
    static let url = URL(string: "ark://history")!
    static func matches(_ url: URL?) -> Bool { url?.scheme == "ark" && url?.host() == "history" }
    @Environment(Browser.self) private var browser

    var body: some View {
        if browser.showingPrivateContent {
            ContentUnavailableView("History Is Private", systemImage: "eye.slash")
        } else {
            ArchiveTimeline(initial: .visits).id(browser.currentSpace.websiteProfileID)
        }
    }
}

enum ArchiveFilter: String, CaseIterable {
    case all = "All Activity", visits = "Visited Pages", recent = "Recently Closed"
    case manual = "Manually Closed", automatic = "Auto-Closed"
}

struct ArchiveEvent: Identifiable {
    enum Source {
        case tab(BrowserTab)
        case visit(HistoryStore.ImportedVisit)
    }
    enum ID: Hashable { case tab(UUID), visit(URL) }
    let id: ID
    let date: Date
    let source: Source

    @MainActor static func timeline(in browser: Browser, visits: [HistoryStore.ImportedVisit], filter: ArchiveFilter,
                                    search: String = "", space: UUID? = nil, littleArk: Bool = false, unassigned: Bool = false) -> [Self] {
        guard !browser.showingPrivateContent else { return [] }
        let profile = browser.currentSpace.websiteProfileID
        let library = browser.library
        var rows: [Self] = []
        var seen = Set<UUID>()
        var closed: [URL: Date] = [:]
        if filter != .visits {
            for tab in browser.recentlyClosed.reversed() + browser.archive {
                guard !tab.isPrivate, seen.insert(tab.id).inserted else { continue }
                let info = tab.archiveInfo
                guard (info?.needsProfile == true) == unassigned,
                      unassigned || tab.websiteSessionProfileID == profile else { continue }
                let recent = library.recentlyClosedAt[tab.id]
                if filter == .recent && recent == nil { continue }
                if filter == .automatic && info?.automatic != true { continue }
                if filter == .manual && info?.automatic == true { continue }
                if let space, (info?.spaceID ?? library.recentlyClosedPositions[tab.id]?.spaceID) != space { continue }
                if littleArk && info?.isLittleArk != true { continue }
                if !search.isEmpty && !tab.displayTitle.localizedCaseInsensitiveContains(search)
                    && tab.url?.absoluteString.localizedCaseInsensitiveContains(search) != true { continue }
                let date = info?.date ?? recent ?? tab.lastActive
                rows.append(Self(id: .tab(tab.id), date: date, source: .tab(tab)))
                if let url = tab.url { closed[url] = max(date, closed[url] ?? .distantPast) }
            }
        }
        // Keep the restorable row when the visit and closure refer to the same page.
        // A subsequent visit still belongs in the timeline.
        if !unassigned && (filter == .visits || (filter == .all && space == nil && !littleArk)) {
            for visit in visits where (closed[visit.url] ?? .distantPast) < visit.lastVisit {
                rows.append(Self(id: .visit(visit.url), date: visit.lastVisit, source: .visit(visit)))
            }
        }
        return rows.sorted { $0.date > $1.date }
    }
}

private struct ArchiveTimeline: View {
    @Environment(Browser.self) private var browser
    @State private var filter: ArchiveFilter
    @State private var location: Location = .all
    @State private var host: String?
    @State private var selection: Set<URL> = []
    @State private var pendingRemoval: Set<URL> = []
    @State private var search = ""
    @State private var limit = 100
    @State private var revision = 0
    @State private var visits: [HistoryStore.ImportedVisit] = []

    private enum Location: Hashable { case all, littleArk, unassigned, space(UUID) }
    @State private var pendingShared: ArchivedArcSpace?
    @State private var pendingUnassigned: BrowserTab?
    private struct Query: Equatable {
        let search: String
        let limit: Int
        let revision: Int
        let host: String?
    }

    private let clearClosed: (() -> Void)?

    init(initial: ArchiveFilter = .all, clearClosed: (() -> Void)? = nil) {
        _filter = State(initialValue: initial)
        self.clearClosed = clearClosed
    }

    private var profile: UUID? { browser.currentSpace.websiteProfileID }
    private var store: HistoryStore { browser.library.profileHistory.store(for: profile) }
    private var showsVisits: Bool { filter == .visits || (filter == .all && location == .all) }

    var body: some View {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let space: UUID? = if case .space(let id) = location { id } else { nil }
        let rows = ArchiveEvent.timeline(in: browser, visits: Array(visits.prefix(limit)), filter: filter,
                                         search: term, space: space, littleArk: location == .littleArk,
                                         unassigned: location == .unassigned)
        let shared = browser.library.archivedSpaces.filter {
            filter == .all && location == .all && $0.profileID == profile &&
                (term.isEmpty || $0.contents.name.localizedCaseInsensitiveContains(term))
        }
        VStack(spacing: 0) {
            controls
            Divider()
            if rows.isEmpty && shared.isEmpty && !(showsVisits && visits.count > limit) {
                ContentUnavailableView(term.isEmpty && filter == .all && location == .all ? "Archive Is Empty" : "No Matches",
                                       systemImage: "archivebox")
            } else {
                let today = Date.now
                let days = Dictionary(grouping: rows) { LibraryListPeriod($0.date, today: today) }
                List {
                    if !shared.isEmpty {
                        Section("Shared Spaces") {
                            ForEach(shared) { item in
                                Button { pendingShared = item } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "square.stack")
                                        VStack(alignment: .leading) {
                                            Text(item.contents.name).lineLimit(1)
                                            Text("\(item.contents.pins.count) pins · \(item.contents.tabs.count) tabs · \(item.date.formatted(date: .abbreviated, time: .omitted))")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "arrow.uturn.backward")
                                    }.contentShape(.rect)
                                }
                                .buttonStyle(.plain).libraryPanelRow()
                                .accessibilityLabel("Restore shared Space \(item.contents.name)")
                                .contextMenu {
                                    Button("Remove from Archive", role: .destructive) {
                                        if !browser.library.setArchivedSpaces(browser.library.archivedSpaces.filter { $0.id != item.id }) {
                                            browser.showToast("Couldn’t remove shared Space")
                                        }
                                    }
                                }
                            }
                        }
                    }
                    ForEach(days.keys.sorted(), id: \.self) { day in
                        Section(day.title) {
                            ForEach(days[day] ?? []) { row in
                                switch row.source {
                                case .tab(let tab): tabRow(tab, date: row.date)
                                case .visit(let visit): visitRow(visit)
                                }
                            }
                        }
                    }
                    if showsVisits && visits.count > limit { Button("Show More") { limit += 100 } }
                }.listStyle(.plain).scrollContentBackground(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .confirmationDialog("Restore this shared Space as a separate Space?", isPresented: Binding(
            get: { pendingShared != nil }, set: { if !$0 { pendingShared = nil } }
        ), presenting: pendingShared) { item in
            Button("Restore Shared Space") {
                let importer = ArcMigrationMerge(into: browser.library, options: ArcSelection())
                if let space = importer.restoreSharedSpace(item, in: browser) {
                    browser.selectSpace(space)
                } else { browser.showToast("Couldn’t restore shared Space") }
            }
        }
        .confirmationDialog("Open this unassigned tab in the current profile?", isPresented: Binding(
            get: { pendingUnassigned != nil }, set: { if !$0 { pendingUnassigned = nil } }
        ), presenting: pendingUnassigned) { tab in
            Button("Open in This Profile") { browser.restoreFromArchive(tab) }
        }
        .confirmationDialog("Delete selected pages from history?", isPresented: Binding(
            get: { !pendingRemoval.isEmpty }, set: { if !$0 { pendingRemoval.removeAll() } }
        ), titleVisibility: .visible, presenting: pendingRemoval) { urls in
            Button("Delete from History", role: .destructive) {
                selection.subtract(urls)
                let id = profile
                Task { await browser.library.removeHistoryVisits(urls, profileID: id) }
            }
        }
        .onChange(of: search) { limit = 100; selection.removeAll() }
        .onChange(of: host) { limit = 100; selection.removeAll() }
        .onChange(of: filter) { _, next in
            if next != .visits { host = nil }
            if next == .visits { location = .all }
            selection.removeAll()
        }
        .onChange(of: location) { selection.removeAll() }
        .onReceive(NotificationCenter.default.publisher(for: HistoryStore.didChange).receive(on: RunLoop.main)) { notification in
            if notification.object as? HistoryStore === store { revision += 1 }
        }
        .task(id: Query(search: term, limit: limit, revision: revision, host: host)) {
            let result = await store.archiveHistory(matching: term, limit: limit + 1, host: host)
            if !Task.isCancelled {
                visits = result
                selection.formIntersection(result.prefix(limit).map(\.url))
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 6) {
            HStack {
                TextField("Search Archive…", text: $search).textFieldStyle(.roundedBorder)
                Menu {
                    Picker("Activity", selection: $filter) {
                        ForEach(ArchiveFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    if filter != .visits {
                        Picker("Closed in", selection: $location) {
                            Text("All Spaces").tag(Location.all)
                            Text("Little Ark").tag(Location.littleArk)
                            if location == .unassigned || browser.archive.contains(where: { $0.archiveInfo?.needsProfile == true }) {
                                Text("Unassigned").tag(Location.unassigned)
                            }
                            ForEach(browser.regularSpaces.filter { $0.websiteProfileID == profile }) { space in
                                Text(space.name).tag(Location.space(space.id))
                            }
                        }
                    }
                    if let clearClosed {
                        Divider()
                        Button(ShortcutAction.clearArchive.title, role: .destructive, action: clearClosed)
                            .disabled(!browser.hasClosedTabsInProfile)
                    }
                } label: { Image(systemName: "line.3.horizontal.decrease.circle") }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Filter Archive")
            }
            if filter != .all || location != .all {
                HStack {
                    Button { filter = .all; location = .all; host = nil } label: {
                        Label(filterLabel, systemImage: "xmark.circle").lineLimit(1)
                    }.buttonStyle(.plain)
                    Spacer()
                }
            }
            if !selection.isEmpty {
                HStack {
                    Button("Delete Selected (\(selection.count))") { pendingRemoval = selection }
                    Button("Deselect All") { selection.removeAll() }
                }
            }
        }.padding(10)
    }

    private var filterLabel: String {
        switch location {
        case .all: host ?? filter.rawValue
        case .littleArk: "\(filter.rawValue) · Little Ark"
        case .unassigned: "\(filter.rawValue) · Unassigned"
        case .space(let id): "\(filter.rawValue) · " + (browser.regularSpaces.first { $0.id == id }?.name ?? "Space")
        }
    }

    private func tabRow(_ tab: BrowserTab, date: Date) -> some View {
        let status = tab.archiveInfo?.needsProfile == true
            ? (tab.archiveInfo?.isLittleArk == true ? "Little Ark · Unassigned" : "Unassigned")
            : (tab.archiveInfo?.automatic == true ? "Auto-closed" : "Closed")
        return Button {
            if tab.archiveInfo?.needsProfile == true { pendingUnassigned = tab; return }
            if let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp].contains(event.type),
               event.clickCount > 1 { return }
            if browser.library.recentlyClosedPositions[tab.id]?.split != nil || tab.archiveInfo == nil {
                browser.reopenClosedTab(id: tab.id)
            } else {
                browser.restoreFromArchive(tab)
            }
        } label: {
            HStack(spacing: 10) {
                TabIcon(tab: tab, size: 16)
                description(tab.displayTitle, url: tab.url, status: status, date: date)
            }.contentShape(.rect)
        }
        .buttonStyle(.plain).libraryPanelRow()
        .contextMenu {
            Button("Remove from Archive", role: .destructive) { browser.library.removeArchivedTab(tab.id) }
        }
        .accessibilityLabel("Restore \(tab.displayTitle)")
    }

    private func visitRow(_ visit: HistoryStore.ImportedVisit) -> some View {
        let local = visit.url.isFileURL
        let title = local ? visit.url.lastPathComponent : (visit.title.isEmpty ? visit.url.absoluteString : visit.title)
        return HStack(spacing: 10) {
            if filter == .visits {
                Toggle("Select " + title, isOn: Binding(
                    get: { selection.contains(visit.url) },
                    set: { if $0 { selection.insert(visit.url) } else { selection.remove(visit.url) } }
                )).toggleStyle(.checkbox).labelsHidden()
            } else { Image(systemName: "clock").frame(width: 16).foregroundStyle(.secondary) }
            Button {
                if local {
                    guard let file = HistoryStore.localHistoryFile(visit.url) else {
                        browser.showToast("This file is no longer available")
                        return
                    }
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                } else {
                    browser.newTab(url: visit.url, in: browser.currentSpace, source: .link)
                }
            } label: {
                description(title, url: local ? nil : visit.url, status: local ? "Show in Finder" : "Visited", date: visit.lastVisit)
            }.buttonStyle(.plain)
            Menu {
                if !local, let site = visit.url.host()?.lowercased() {
                    Button("More from this site") { search = ""; filter = .visits; host = site }
                }
                Button("Delete from History", role: .destructive) { pendingRemoval = [visit.url] }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("History actions")
        }.libraryPanelRow()
    }

    private func description(_ title: String, url: URL?, status: String, date: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).lineLimit(1)
            HStack(spacing: 5) {
                Text(status)
                if let url { Text(url.formatted(.url.scheme(.never).user(.never).password(.never).host(.always).path(.always))).lineLimit(1) }
                Spacer(minLength: 0)
                Text(date.formatted(date: .omitted, time: .shortened)).monospacedDigit()
            }.font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
    }
}

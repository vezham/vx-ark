import SwiftUI
import BrowserCore
import Suggest

struct ArchiveView: View {
    @Environment(BrowserState.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false
    @State private var section = ArchiveSection.archived
    @State private var search = ""
    @State private var visits: [HistoryStore.ImportedVisit] = []
    @State private var limit = 100
    @State private var revision = 0

    private var tabs: [BrowserTab] {
        let entries = section == .recent ? Array(browser.recentlyClosed.reversed()) : browser.archive
        return entries.filter { tab in
            !tab.isPrivate && tab.websiteSessionProfileID == browser.currentSpace.websiteProfileID &&
            (search.isEmpty || tab.displayTitle.localizedCaseInsensitiveContains(search)
             || tab.url?.absoluteString.localizedCaseInsensitiveContains(search) == true)
        }
    }

    var body: some View {
        NavigationStack {
            VStack {
                if browser.currentSpace.isPrivate {
                    ContentUnavailableView("History Is Private", systemImage: "eye.slash")
                } else {
                    Picker("Archive", selection: $section) {
                        ForEach(ArchiveSection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    if section == .history { historyList } else { tabList }
                }
            }
            .navigationTitle("Archive")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Search Archive")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if !browser.currentSpace.isPrivate && section == .archived && !tabs.isEmpty {
                    ToolbarItem(placement: .destructiveAction) {
                        Button("Clear", role: .destructive) { confirmClear = true }
                    }
                }
            }
            .confirmationDialog("Clear archived tabs in this profile?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear Archive", role: .destructive) { browser.clearArchive() }
            }
        }
    }

    private var tabList: some View {
        let matching = tabs
        return List {
            ForEach(matching) { tab in
                Button {
                    if section == .recent { browser.reopenClosedTab(id: tab.id) }
                    else { browser.restoreFromArchive(tab) }
                    dismiss()
                } label: {
                    row(tab.url, tab.displayTitle, tab.archiveInfo?.date ?? tab.lastActive)
                }
                .buttonStyle(.plain)
            }
            .onDelete { indices in
                let ids = Set(indices.map { matching[$0].id })
                browser.archive.removeAll { ids.contains($0.id) }
                browser.scheduleSave()
            }
            .deleteDisabled(section == .recent)
        }
        .overlay {
            if matching.isEmpty {
                ContentUnavailableView(section == .recent ? "No Recently Closed Tabs" : "No Archived Tabs", systemImage: "archivebox")
            }
        }
    }

    private var historyList: some View {
        let profile = browser.currentSpace.websiteProfileID
        return List {
            ForEach(visits.prefix(limit), id: \.url) { visit in
                Button {
                    browser.newTab(url: visit.url, in: browser.currentSpace, source: .link)
                    dismiss()
                } label: { row(visit.url, visit.title, visit.lastVisit) }
                .buttonStyle(.plain)
            }
            .onDelete { indices in
                let urls = Set(indices.map { visits[$0].url })
                Task { await browser.removeHistoryVisits(urls, profileID: profile) }
            }
            if visits.count > limit { Button("Show More") { limit += 100 } }
        }
        .overlay {
            if visits.isEmpty { ContentUnavailableView("No Browsing History", systemImage: "clock") }
        }
        .onReceive(NotificationCenter.default.publisher(for: HistoryStore.didChange)) { _ in revision += 1 }
        .task(id: "\(profile?.uuidString ?? "")/\(revision)/\(limit)/\(search)") {
            let rows = await browser.historyVisits(matching: search, limit: limit + 1)
            if !Task.isCancelled { visits = rows }
        }
    }

    private func row(_ url: URL?, _ title: String, _ date: Date) -> some View {
        HStack(spacing: 12) {
            if let url { FaviconView(url: url, size: 24) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title.isEmpty ? url?.host ?? "Untitled" : title).lineLimit(1)
                Text(date, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

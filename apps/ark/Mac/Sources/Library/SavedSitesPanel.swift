import SwiftUI
import AppKit
import BrowserCore
import Suggest

extension Browser {
    var currentPageInReadingList: Bool {
        guard !currentSpace.isPrivate, let tab = currentTab, !tab.isPrivate, let url = tab.url else { return false }
        let key = URLNormalizer.key(for: url)
        return library.savedSites.contains { URLNormalizer.key(for: $0.url) == key }
    }

    func toggleSavedSite() {
        guard let tab = currentTab, let result = library.toggleSavedSite(tab, in: currentSpace) else {
            showToast("Open a regular web page to save it")
            return
        }
        showToast(result.saved ? "Saved for later" : "Removed from Reading List")
        guard result.saved, let url = tab.url, let page = library.existingController(for: tab)?.page else { return }
        Task { @MainActor [weak self, weak tab] in
            guard let image = await page.snapshot(), let self, let tab, !tab.isPrivate, tab.url == url,
                  self.library.savedSites.contains(where: { $0.id == result.id }) else { return }
            let scale = min(1, 480 / CGFloat(max(image.width, image.height)))
            let width = max(1, Int(CGFloat(image.width) * scale)), height = max(1, Int(CGFloat(image.height) * scale))
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let preview = context.makeImage(),
                  let data = NSBitmapImageRep(cgImage: preview).representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else { return }
            await self.library.savePreview(data, for: result.id)
        }
    }
}

struct SavedSitesPanel: View {
    @Environment(Browser.self) private var browser

    @State private var search = ""
    @State private var status = Status.all

    private enum Status: String, CaseIterable {
        case all = "All", unread = "Unread", read = "Read"
    }

    var body: some View {
        if browser.currentSpace.isPrivate || browser.currentTab?.isPrivate == true {
            ContentUnavailableView("Reading List Unavailable", systemImage: "hand.raised",
                                   description: Text("Open a regular Space to view your reading list."))
        } else {
            VStack(spacing: 0) {
                HStack {
                    TextField("Search Reading List…", text: $search)
                        .textFieldStyle(.roundedBorder)
                    Menu {
                        Picker("Reading status", selection: $status) {
                            ForEach(Status.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    } label: {
                        Image(systemName: status == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .fixedSize()
                    .accessibilityLabel("Filter Reading List")
                    .accessibilityValue(status.rawValue)
                    .chromeIconHint("Filter Reading List")
                }
                .padding(12)
                Divider()
                if browser.library.savedSites.isEmpty {
                    ContentUnavailableView("Reading List Is Empty", systemImage: "eyeglasses",
                                           description: Text("Choose Save for Later on a page to add it here."))
                } else {
                    let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
                    let matches = browser.library.savedSites.filter { site in
                        (status == .all || (site.isRead == true) == (status == .read))
                            && (query.isEmpty || site.title.localizedCaseInsensitiveContains(query)
                                || site.url.absoluteString.localizedCaseInsensitiveContains(query))
                    }
                    if matches.isEmpty {
                        ContentUnavailableView("No Matching Pages", systemImage: "magnifyingglass")
                    } else {
                        let today = Date.now
                        let days = Dictionary(grouping: matches) { LibraryListPeriod($0.savedAt, today: today) }
                        List {
                            ForEach(days.keys.sorted(), id: \.self) { day in
                                Section(day.title) {
                                    ForEach((days[day] ?? []).sorted { $0.savedAt > $1.savedAt }) { site in
                                        row(site).libraryPanelRow()
                                    }
                                }
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
        }
    }

    private func row(_ site: SavedSite) -> some View {
        Button { browser.newTab(url: site.url, in: browser.currentSpace, source: .bookmark) } label: {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                    if let image = browser.library.savedPreviewImages[site.id] {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else {
                        FaviconView(url: site.url, size: 18, chip: true, letter: site.title, cacheOnly: true)
                    }
                }
                .frame(width: 24, height: 24).clipShape(.rect(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(site.title.isEmpty ? URLNormalizer.displayHost(site.url) : site.title).lineLimit(1)
                    HStack(spacing: 5) {
                        Text(site.url.formatted(.url.scheme(.never).user(.never).password(.never)
                            .host(.always).port(.always).path(.always).query(.never).fragment(.never))).lineLimit(1)
                        if site.isRead == true { Text("Read") }
                    }.font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }.contentShape(.rect)
        }
        .buttonStyle(.plain)
        .task(id: site.id) { await browser.library.loadSavedPreview(site.id) }
        .contextMenu {
            Button("Open in New Tab") { browser.newTab(url: site.url, in: browser.currentSpace, source: .bookmark) }
            Divider()
            Button(site.isRead == true ? "Mark Unread" : "Mark Read") {
                browser.library.setSavedRead(site.id, read: site.isRead != true)
            }
            Button("Copy Address") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(site.url.absoluteString, forType: .string)
            }
            Button("Remove", role: .destructive) { browser.library.removeSavedSite(site.id) }
        }
    }
}

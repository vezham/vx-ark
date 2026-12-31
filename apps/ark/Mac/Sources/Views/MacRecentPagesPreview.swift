import BrowserCore
import Suggest
import SwiftUI
import WebKit

extension BrowserTab {
    /// Use the destination, independent of the page title or a pin's saved home.
    var hoverAddress: String {
        TabAddressAtRest.make(loadError?.url ?? url)?.text ?? displayTitle
    }
}

enum MacTabPreviewSettings {
    static let accountsKey = "ark.previews.openAccountTabs"
    static let recentPagesKey = "ark.previews.recentPages"
}

struct MacRecentPageSource: Equatable {
    enum Kind { case favorite, pin }

    let id: UUID
    let url: URL
    let kind: Kind
    var backingTabID: UUID?
    var tabAddress: String?
    let name: String
    let host: String
    let includingSubdomains: Bool
    let pathPrefix: String?
    let showsEmptyPreview: Bool

    init?(id: UUID, url: URL?, kind: Kind, recentPagesEnabled: Bool) {
        guard let url, let host = url.host()?.lowercased(), !host.isEmpty,
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }
        self.id = id
        self.url = url
        self.kind = kind
        if let provider = MacAccountPreview(rawValue: host), scheme == "https" {
            showsEmptyPreview = false
            name = provider.name
            self.host = host
            includingSubdomains = false
            pathPrefix = nil
        } else if let provider = Self.providers.first(where: { host == $0.host || host.hasSuffix("." + $0.host) }) {
            guard recentPagesEnabled else { return nil }
            showsEmptyPreview = true
            name = provider.name
            self.host = provider.host
            includingSubdomains = true
            pathPrefix = nil
        } else if host.hasSuffix(".atlassian.net"),
                  url.path(percentEncoded: true) == "/wiki" || url.path(percentEncoded: true).hasPrefix("/wiki/") {
            guard recentPagesEnabled else { return nil }
            showsEmptyPreview = true
            name = "Confluence"
            self.host = host
            includingSubdomains = false
            pathPrefix = "/wiki"
        } else {
            return nil
        }
    }

    var accountProvider: MacAccountPreview? { url.scheme?.lowercased() == "https" ? MacAccountPreview(rawValue: host) : nil }

    private static let providers = [(name: "Notion", host: "notion.so"),
                                    (name: "Figma", host: "figma.com"),
                                    (name: "Linear", host: "linear.app")]

    @MainActor
    func accountTab(in browser: Browser) -> (BrowserTab, WKWebView)? {
        let tabs = browser.currentSpace.allTabs.filter { !$0.isPrivate && browser.lists($0) }
        let tab: BrowserTab?
        if kind == .pin || backingTabID != nil {
            tab = tabs.first { $0.id == (backingTabID ?? id) }
        } else if let favorite = browser.favorites.first(where: { $0.id == id }) {
            tab = browser.matchingTab(for: favorite, in: tabs)
        } else { return nil }
        guard let tab, tab.hasLiveMacPage, let view = browser.library.existingController(for: tab)?.page.view as? WKWebView,
              view.url?.scheme == "https", view.url?.host()?.lowercased() == host else { return nil }
        return (tab, view)
    }

    @MainActor
    static func tab(_ tab: BrowserTab, in browser: Browser, recentPagesEnabled: Bool, accountsEnabled: Bool, includesFavorites: Bool = false) -> Self? {
        let space = browser.currentSpace
        guard !tab.isPrivate, !space.isPrivate, space.id != Preferences.agentSpaceID else { return nil }
        var source: Self?
        if let favoriteID = tab.favoriteID {
            guard includesFavorites, let favorite = browser.favorites.first(where: { $0.id == favoriteID }), favorite.split == nil else { return nil }
            source = Self(id: favorite.id, url: favorite.url, kind: .favorite, recentPagesEnabled: recentPagesEnabled)
            source?.backingTabID = tab.id
        } else {
            guard tab.isPinned else { return nil }
            source = Self(id: tab.id, url: tab.pinnedHomeURL ?? tab.url, kind: .pin, recentPagesEnabled: recentPagesEnabled)
        }
        guard var source, browser.split(containing: tab.id, in: space) == nil else { return nil }
        if source.accountProvider != nil, !accountsEnabled || source.accountTab(in: browser) == nil { return nil }
        source.tabAddress = tab.hoverAddress
        return source
    }
}

/// Read the same profile-local history for a pinned page and its corresponding Favorite.
struct MacRecentPagesPreview: ViewModifier {
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    let source: MacRecentPageSource?
    let hovered: Bool
    let suspended: Bool
    var arrowEdge: Edge?
    var fallbackHelp: String?
    var onVisibilityChange: ((Bool) -> Void)?

    // Most URLs have no preview provider. Keep those rows free of popover
    // state, profile observers and history work when a Space first appears.
    func body(content: Content) -> some View {
        if let source {
            content.modifier(RecentPagesPopover(source: source, hovered: hovered, suspended: suspended,
                                                arrowEdge: arrowEdge, fallbackHelp: fallbackHelp,
                                                onVisibilityChange: onVisibilityChange))
        } else if let fallbackHelp, !suspended {
            content.chromeHint(hovered || voiceOver ? fallbackHelp : "")
        } else {
            content
        }
    }
}

private struct RecentPagesPopover: ViewModifier {
    @Environment(Browser.self) private var browser
    @Environment(\.sidebarPreviewEdge) private var sidebarEdge
    @AppStorage(MacTabPreviewSettings.accountsKey) private var accountsEnabled = true
    let source: MacRecentPageSource
    let hovered: Bool
    let suspended: Bool
    var arrowEdge: Edge?
    var fallbackHelp: String?
    var onVisibilityChange: ((Bool) -> Void)?
    @State private var task: Task<Void, Never>?
    @State private var presented: Result?
    @State private var insidePopover = false

    private struct Request: Equatable {
        let source: MacRecentPageSource
        let spaceID: UUID
        let profileID: UUID?
        let profileRevision: UInt64
        var openTabID: UUID?
        var openTabURL: URL?
    }

    private struct Result: Identifiable {
        let request: Request
        let pages: [HistoryEntry]
        var accountItems: [MacAccountPreview.Item] = []
        var accountTabID: UUID?
        var id: UUID { request.source.id }
    }

    private var request: Request? {
        guard !suspended, browser.draftSpace == nil else { return nil }
        if source.accountProvider != nil && !accountsEnabled { return nil }
        let space = browser.currentSpace
        guard !space.isPrivate, space.id != Preferences.agentSpaceID, space.id == browser.selectedSpaceID else { return nil }
        var result = Request(source: source, spaceID: space.id, profileID: space.websiteProfileID,
                             profileRevision: space.websiteProfileRevision)
        if source.accountProvider != nil {
            guard let (tab, _) = source.accountTab(in: browser) else { return nil }
            result.openTabID = tab.id
            result.openTabURL = tab.url
        }
        return result
    }

    func body(content: Content) -> some View {
        anchor(content)
            .onChange(of: hovered, initial: true) { _, hovered in
                if hovered { load() } else { dismissAfterExit() }
            }
            .onChange(of: request) { _, _ in
                clear()
                if hovered { load() }
            }
            .onChange(of: presented != nil) { _, visible in onVisibilityChange?(visible) }
            .onDisappear {
                if presented != nil { onVisibilityChange?(false) }
                clear()
            }
            .popover(item: $presented, arrowEdge: arrowEdge ?? sidebarEdge) { result in
                if result.request == request {
                    Group {
                        if let provider = result.request.source.accountProvider, let tabID = result.accountTabID {
                            MacAccountPreviewList(provider: provider, address: result.request.source.tabAddress, items: result.accountItems, join: { item in
                                Task { @MainActor in
                                    guard isCurrent(result.request),
                                          let (tab, view) = result.request.source.accountTab(in: browser), tab.id == tabID,
                                          let url = await provider.currentMeeting(for: item, in: view),
                                          isCurrent(result.request), presented?.accountItems.contains(where: { $0.id == item.id }) == true,
                                          result.request.source.accountTab(in: browser)?.1 === view else { return }
                                    clear()
                                    browser.newTab(url: url, in: browser.currentSpace)
                                }
                            }) { item in
                                guard isCurrent(result.request), let (tab, view) = result.request.source.accountTab(in: browser), tab.id == tabID else {
                                    clear()
                                    return
                                }
                                clear()
                                browser.select(tab)
                                Task { @MainActor in _ = await provider.open(item, in: view) }
                            }
                        } else {
                            RecentPagesList(name: result.request.source.name, address: result.request.source.tabAddress, pages: result.pages) { url in
                                guard isCurrent(result.request) else { clear(); return }
                                clear()
                                browser.newTab(url: url, in: browser.currentSpace, source: .bookmark)
                            }
                        }
                    }
                    .frame(width: 300)
                    .onHover { inside in
                        insidePopover = inside
                        if inside { task?.cancel() } else if !hovered { dismissAfterExit() }
                    }
                    .onDisappear { insidePopover = false }
                }
            }
    }

    @ViewBuilder
    private func anchor(_ content: Content) -> some View {
        if let provider = request?.source.accountProvider {
            content.accessibilityAction(named: Text(provider.heading)) { load() }
        } else if let fallbackHelp, request == nil, !suspended {
            content.chromeHint(fallbackHelp)
        } else {
            content
        }
    }

    private func isCurrent(_ candidate: Request) -> Bool {
        guard candidate == request else { return false }
        let source = candidate.source
        switch source.kind {
        case .favorite:
            if let tabID = source.backingTabID {
                guard let tab = browser.currentSpace.allTabs.first(where: { $0.id == tabID }), !tab.isPrivate,
                      tab.favoriteID == source.id, browser.lists(tab),
                      browser.split(containing: tabID, in: browser.currentSpace) == nil else { return false }
            }
            return browser.favorites.contains { $0.id == source.id && $0.url == source.url && $0.split == nil }
        case .pin:
            guard let tab = browser.currentSpace.pinned.first(where: { $0.id == source.id }) else { return false }
            return tab.isPinned && !tab.isPrivate && tab.favoriteID == nil && (tab.pinnedHomeURL ?? tab.url) == source.url
                && browser.split(containing: tab.id, in: browser.currentSpace) == nil
        }
    }

    private func load() {
        task?.cancel()
        guard let candidate = request, presented?.request != candidate else { return }
        task = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, isCurrent(candidate) else { return }
            let source = candidate.source
            if let provider = source.accountProvider {
                guard let (tab, view) = source.accountTab(in: browser), let url = view.url else { return }
                let items = await provider.items(in: view)
                guard !Task.isCancelled, isCurrent(candidate), view.url == url, source.accountTab(in: browser)?.1 === view else { return }
                presented = Result(request: candidate, pages: [], accountItems: items, accountTabID: tab.id)
                return
            }
            let store = browser.library.profileHistory.store(for: candidate.profileID)
            let pages = await store.recentVisits(forHost: source.host, limit: 5,
                                                includingSubdomains: source.includingSubdomains, pathPrefix: source.pathPrefix)
            guard !Task.isCancelled, isCurrent(candidate), source.showsEmptyPreview || !pages.isEmpty else { return }
            presented = Result(request: candidate, pages: pages)
        }
    }

    private func dismissAfterExit() {
        task?.cancel()
        guard presented != nil else { return }
        task = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled, !insidePopover { clear() }
        }
    }

    private func clear() {
        task?.cancel()
        task = nil
        presented = nil
        insidePopover = false
    }
}

private struct RecentPagesList: View {
    let name: String
    let address: String?
    let pages: [HistoryEntry]
    let open: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(name).font(.headline)
            if let address { Text(verbatim: address).font(.caption).foregroundStyle(.secondary) }
            if pages.isEmpty {
                Text("No recent pages in this profile")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Text("Recent pages").font(.caption).foregroundStyle(.secondary)
                ViewThatFits(in: .vertical) {
                    rows.fixedSize(horizontal: false, vertical: true)
                    ScrollView { rows }.scrollBounceBehavior(.basedOnSize)
                }
                .frame(maxHeight: 240)
            }
        }
        .padding(14)
        .accessibilityElement(children: .contain)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(pages, id: \.url) { page in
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
    }
}

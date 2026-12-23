import SwiftUI
import AppKit
import Observation
import UniformTypeIdentifiers
import WebKit
import BrowserCore
import Suggest

/// Drives the command bar: recent tabs and top sites until you type, then streamed suggestions.
/// The same logic as the iPhone app's new-tab sheet.
@MainActor @Observable
final class CommandBarModel {
    /// What was actually typed, never the inline completion's tail.
    private(set) var typed = ""
    private(set) var zero: ZeroState?
    private(set) var recentPlaces: [Suggestion]?
    private(set) var results: SuggestResults?
    private(set) var highlighted: Int?
    /// The row across the top (⌘K's tools, or ⌘T's favourites), when the arrow keys are in it: which item.
    /// nil = not in the row.
    private(set) var toolHighlighted: Int?
    private(set) var matchingTabs: [Suggestion] = []
    private var releasedMatchingTab = false
    /// How many items that row has (⌘K: tools plus Get More; ⌘T: favourites), set by the view.
    var toolCount = 0
    /// ⌘T shows the favourites in the row across the top, so the list doesn't repeat them.
    var favouritesInRow = false
    /// What's in the field now, with any inline completion, so the arrows start from the row
    /// Return would open (the one already shown as selected).
    var fieldText = ""

    var inline: InlineCompletion? {
        guard matchingTabs.isEmpty, !releasedMatchingTab, results?.query == typed else { return nil }
        return results?.inline
    }
    var isTyping: Bool { !typed.trimmingCharacters(in: .whitespaces).isEmpty }
    var automaticallySelectedTab: Suggestion? {
        guard !releasedMatchingTab, SuggestEngine.specialRow(for: typed) == nil else { return nil }
        return matchingTabs.first
    }

    var rows: [Suggestion] {
        if commandSource != nil { return commandRows }
        if isTyping {
            guard let r = results, r.query == typed else { return matchingTabs }
            let primary = r.primary.map { [$0] } ?? []
            if !matchingTabs.isEmpty {
                let keys = Set(matchingTabs.compactMap { $0.url.map(Self.pageIdentity) })
                let local = r.local.filter { row in
                    if row.dedupeKey.hasPrefix("cmd:open-split:") { return true }
                    return row.url.map { !keys.contains(Self.pageIdentity($0)) } ?? true
                }
                let special = SuggestEngine.specialRow(for: typed)
                if let special { return [special] + matchingTabs + local.filter { $0.id != special.id } + primary + r.remote }
                return matchingTabs + local + primary + r.remote
            }
            // Without an inline completion, Return searches, so that row leads, like Arc.
            return r.inline == nil ? primary + r.local + r.remote : r.local + primary + r.remote
        }
        if let recentPlaces { return recentPlaces }
        guard let zero else { return [] }
        let rows = zero.recentTabs.map(Self.row(for:)) + zero.topSites
        // Nothing open or visited yet: offer the favourites, so the bar never opens empty.
        return rows.isEmpty && !favouritesInRow ? zero.favorites.map { $0.suggestion(score: 0) } : rows
    }

    static func row(for t: OpenTabSnapshot) -> Suggestion {
        Suggestion(kind: .openTab, title: t.title.isEmpty ? URLNormalizer.displayHost(t.url) : t.title,
                   subtitle: URLNormalizer.displayHost(t.url), action: .switchToTab(id: t.id, url: t.url), score: 0)
    }

    private let engine: SuggestEngine
    private let isPrivate: Bool
    /// Set in ⌘K mode: rows come from these commands, matched here, not from the suggest engine.
    private let commandSource: (@MainActor () -> [BrowserCommand])?
    /// Commands shown before you type in ⌘K mode, by id, in order.
    private let featured: [String]
    private let tabSource: (@MainActor () -> [BrowserTab])?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(engine: SuggestEngine, isPrivate: Bool, commands: (@MainActor () -> [BrowserCommand])? = nil, featured: [String] = [], tabSource: (@MainActor () -> [BrowserTab])? = nil) {
        self.engine = engine
        self.isPrivate = isPrivate
        self.commandSource = commands
        self.featured = featured
        self.tabSource = tabSource
    }

    private static func pageIdentity(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        parts.user = nil
        parts.password = nil
        parts.fragment = nil
        if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
        return parts.string ?? url.absoluteString
    }

    private func matchingOpenTabs(_ text: String) -> [Suggestion] {
        let whole = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let words = whole.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let candidates = (tabSource?() ?? []).compactMap { tab -> (BrowserTab, URL, Int)? in
            guard let url = tab.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            let name = tab.displayTitle.lowercased()
            let address = (url.host() ?? "") + url.path() + (url.query().map { "?" + $0 } ?? "")
            let combined = name + " " + address.lowercased()
            let parts = combined.split { !$0.isLetter && !$0.isNumber }
            let score = name.hasPrefix(whole) || address.lowercased().hasPrefix(whole) ? 3
                : words.allSatisfy { word in parts.contains { $0.hasPrefix(word) } } ? 2
                : whole.count >= 2 && words.allSatisfy { combined.contains($0) } ? 1 : 0
            return score > 0 ? (tab, url, score) : nil
        }.sorted { a, b in a.2 == b.2 ? a.0.lastActive > b.0.lastActive : a.2 > b.2 }
        let ordered = Array(candidates.filter { !$0.0.isPinned }.prefix(3)) + Array(candidates.filter { $0.0.isPinned }.prefix(2))
        return ordered.map { tab, url, score in
            Suggestion(kind: .openTab, title: tab.displayTitle, subtitle: "Switch to tab", action: .switchToTab(id: tab.id, url: url), score: Double(score), dedupeKey: "tab:\(tab.id)")
        }
    }

    /// ⌘K: commands that match, best first, then searching the web as a way out.
    private var commandRows: [Suggestion] {
        let all = commandSource?() ?? []
        let q = typed.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else {
            let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            return featured.compactMap { byID[$0] }.map(Self.row(for:))
        }
        let matched = all.compactMap { c -> Suggestion? in
            var quality = Matcher.titleQuality(query: q, title: c.title, keywords: c.keywords)
            if quality == .none, c.title.localizedCaseInsensitiveContains(q) { quality = .substring }
            guard quality != .none else { return nil }
            return Suggestion(kind: .command, title: c.title, subtitle: c.subtitle, action: .command(id: c.id), score: quality.rawValue)
        }
        .sorted { $0.score > $1.score }
        .prefix(12)
        // A sum or a !bang leads here too, so Return copies the answer or goes to the site.
        let special = SuggestEngine.specialRow(for: q).map { [$0] } ?? []
        return special + Array(matched) + [Suggestion(kind: .searchQuery, title: q, subtitle: "Search the web", action: .search(q), score: 0)]
    }

    static func row(for c: BrowserCommand) -> Suggestion {
        Suggestion(kind: .command, title: c.title, subtitle: c.subtitle, action: .command(id: c.id), score: 0)
    }

    func loadZeroState() async {
        guard commandSource == nil else { return }
        zero = await engine.zeroState()
    }

    func loadFavoritesOnly() async {
        guard commandSource == nil else { return }
        zero = await engine.favoritesOnlyZeroState()
    }

    func loadRecentPlaces(_ entries: [HistoryEntry]) {
        recentPlaces = entries.map {
            Suggestion(kind: .history, title: $0.title.isEmpty ? URLNormalizer.displayHost($0.url) : $0.title,
                       subtitle: URLNormalizer.displayHost($0.url), action: .open($0.url), score: 0)
        }
    }

    func textChanged(_ text: String, lastEditWasInsertion: Bool) {
        typed = text
        fieldText = text
        highlighted = nil
        toolHighlighted = nil
        releasedMatchingTab = false
        matchingTabs = matchingOpenTabs(text)
        task?.cancel()
        guard commandSource == nil else { return }
        guard !text.isEmpty else { results = nil; return }
        // Private typing stays on the Mac.
        let stream = engine.results(for: text, lastEditWasInsertion: lastEditWasInsertion, includeRemote: !isPrivate)
        task = Task { [weak self] in
            for await r in stream {
                guard !Task.isCancelled, let self, self.typed == r.query else { return }
                self.results = r
            }
        }
    }

    /// The row Return would open with nothing picked: shown selected, and where ↓ and ↑ start from.
    func implicitTarget(in rows: [Suggestion]) -> Int? {
        // The field shows the inline completion too, so Return's target includes it.
        let shown = inline.map { $0.typed == fieldText ? $0.fullText : fieldText } ?? fieldText
        guard isTyping, let a = submitAction(fieldText: shown, in: rows) else { return nil }
        return rows.firstIndex { $0.action == a }
    }

    /// Whether the row across the top is showing, so ↓ from the field goes into it first.
    var hasToolRow: Bool { !isTyping && toolCount > 0 }

    /// ↓ and ↑. Order: field, then ⌘K's tool row (if showing), then the list. With nothing picked,
    /// they start from the row shown as selected, so the first ↓ moves off it rather than onto it.
    @discardableResult func moveHighlight(_ delta: Int) -> Bool {
        let rows = self.rows
        let count = rows.count
        if delta < 0, highlighted == nil, commandSource == nil, isTyping,
           SuggestEngine.specialRow(for: typed) == nil,
           automaticallySelectedTab != nil || implicitTarget(in: rows) != nil {
            releasedMatchingTab = true
            return true
        }
        if toolHighlighted != nil {
            if delta > 0, count > 0 { toolHighlighted = nil; highlighted = 0 }
            else if delta < 0 { toolHighlighted = nil; highlighted = nil }
            return false
        }
        switch highlighted ?? implicitTarget(in: rows) {
        case nil:
            if hasToolRow {
                if delta > 0 { toolHighlighted = 0 } else if count > 0 { highlighted = count - 1 }
                return false
            }
            guard count > 0 else { return false }
            highlighted = delta > 0 ? 0 : count - 1
        case let i?:
            let j = i + delta
            if j < 0 {
                highlighted = nil
                if commandSource == nil && isTyping && SuggestEngine.specialRow(for: typed) == nil {
                    releasedMatchingTab = true
                    return true
                }
                if hasToolRow { toolHighlighted = 0 }
            } else {
                highlighted = min(j, count - 1)
            }
        }
        return false
    }

    /// ← and → inside ⌘K's tool row. False when the arrows aren't in it, so the field moves its caret.
    func moveToolHighlight(_ delta: Int) -> Bool {
        guard let t = toolHighlighted else { return false }
        toolHighlighted = max(0, min(toolCount - 1, t + delta))
        return true
    }

    func highlight(_ i: Int?) { highlighted = i; if i != nil { toolHighlighted = nil } }

    /// What Return does with the field's contents.
    func submitAction(fieldText: String) -> SuggestionAction? {
        let rows = highlighted != nil || (commandSource != nil && isTyping) ? self.rows : []
        return submitAction(fieldText: fieldText, in: rows)
    }

    private func submitAction(fieldText: String, in rows: [Suggestion]) -> SuggestionAction? {
        if let highlighted, rows.indices.contains(highlighted) { return rows[highlighted].action }
        // ⌘K: Return runs the best match.
        if commandSource != nil { return isTyping ? rows.first?.action : nil }
        if let tab = automaticallySelectedTab, fieldText == typed { return tab.action }
        if let inline, inline.fullText == fieldText { return .open(inline.url) }
        if !releasedMatchingTab, results?.query == typed, let d = results?.defaultAction, fieldText == typed { return d }
        let t = fieldText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if let url = URLNormalizer.urlIfNavigable(t) { return .open(url) }
        return .search(t)
    }
}

// Small labels need more contrast on glass than the system's secondary label.
private let commandDetail = Color.primary.opacity(0.82)

/// Cmd-T / Cmd-L / Cmd-K: a floating field over the page.
///
/// Cmd-T and Cmd-L lead with the web: suggestions, open tabs, then matching commands.
/// Cmd-K leads with Ark: a row of tools, then commands, with a web search as the last row.
/// Typing ">" as the first character in Cmd-T or Cmd-L switches to Cmd-K.
struct CommandBar: View {
    @Environment(Browser.self) private var browser
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    private static let searchHeight: CGFloat = 56
    let mode: CommandBarMode
    @State private var model: CommandBarModel?
    @State private var fieldText = ""
    @AppStorage("ark.newTabTiles.enabled") private var newTabTilesEnabled = false
    @AppStorage("ark.newTab.recentPlaces") private var recentPlacesEnabled = false
    @AppStorage("ark.newTab.findTabs") private var newTabFindTabs = false
    @State private var tileFocusRequest = 0
    @State private var fieldFocusRequest = 0
    @AppStorage("ark.panes.compact") private var compactPanes = false

    var body: some View {
        overlay
        .task(id: "\(browser.currentSpace.id)-\(String(describing: browser.currentSpace.websiteProfileID))-\(recentPlacesEnabled)-\(newTabFindTabs)") {
            guard mode != .chatGPTMessage else { return }
            let tabSource: (@MainActor () -> [BrowserTab])? = mode == .newTab && newTabFindTabs ? matchingTabSource : nil
            let m = mode == .commands
                ? CommandBarModel(engine: browser.suggest, isPrivate: browser.currentSpace.isPrivate,
                                  commands: { [browser] in browser.availableCommands() }, featured: Self.featured)
                : CommandBarModel(engine: browser.suggest, isPrivate: browser.currentSpace.isPrivate, tabSource: tabSource)
            model = m
            if mode == .newTab && recentPlacesEnabled {
                // Private Spaces never offer history, including the profile's normal history.
                m.loadRecentPlaces([])
                await m.loadFavoritesOnly()
                guard !Task.isCancelled else { return }
                guard !browser.currentSpace.isPrivate else { return }
                let spaceID = browser.currentSpace.id
                let profileID = browser.currentSpace.websiteProfileID
                let openURLs = browser.library.spaces.flatMap { space in
                    space.pinned + browser.today(in: space)
                }.compactMap(\.url)
                let entries = await browser.library.profileHistory.store(for: profileID).recentPages(excluding: openURLs)
                guard !Task.isCancelled, browser.currentSpace.id == spaceID,
                      browser.currentSpace.websiteProfileID == profileID, !browser.currentSpace.isPrivate else { return }
                m.loadRecentPlaces(entries)
            } else {
                await m.loadZeroState()
            }
        }
        .task(id: browser.extensionNewTabFocusWatch?.requestID) {
            await yieldToExtensionFieldIfNeeded()
        }
    }

    @MainActor private func matchingTabSource() -> [BrowserTab] {
        browser.currentSpace.allTabs.filter { $0.id != browser.currentTab?.id && browser.lists($0) }
    }

    private var overlay: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.18)
                .contentShape(.rect)
                .onTapGesture { close() }

            if mode == .editCurrent, let split = browser.activeSplit, let id = browser.currentTab?.id {
                GeometryReader { proxy in
                    // SplitPageView lives inside a separate AppKit column. Use its
                    // window coordinates, including any toolbar and docked sidebar.
                    let window = CGRect(origin: .zero, size: proxy.size)
                    let page = browser.pageCardFrame() ?? window
                    let pane = split.layout.placement(in: page, gutter: compactPanes ? 4 : 8).panes[id] ?? page
                    // Leave room for the address and a suggestion even in a tiny pane.
                    let width = max(0, min(640, window.width - 24, max(272, pane.width - 24)))
                    let left = max(12, min(pane.midX - width / 2, window.maxX - width - 12))
                    let inset = max(compactPanes ? 32.0 : 40.0, min(90, pane.height * 0.1))
                    let top = max(12, min(pane.minY + inset, window.maxY - 160))
                    let available = max(84, min(pane.maxY, window.maxY) - top - Self.searchHeight - 16)
                    panel(resultsHeight: min(420, available))
                        .frame(width: width)
                        .offset(x: left, y: top)
                }
            } else {
                panel()
                    .padding(.top, 96)
                    .padding(.horizontal, 40)
            }
        }
    }

    /// Only the empty, automatically opened bar may yield to this exact new-tab page.
    @MainActor private func yieldToExtensionFieldIfNeeded() async {
        guard mode == .editCurrent, let watch = browser.extensionNewTabFocusWatch else { return }
        defer {
            if browser.extensionNewTabFocusWatch?.requestID == watch.requestID {
                browser.extensionNewTabFocusWatch = nil
            }
        }
        var loadedChecks = 0
        for _ in 0..<30 {
            guard !Task.isCancelled, browser.extensionNewTabFocusWatch?.requestID == watch.requestID,
                  browser.commandBar == .editCurrent, fieldText.isEmpty,
                  let tab = browser.currentTab, tab.id == watch.tabID else { return }
            guard let page = browser.library.existingController(for: tab)?.page,
                  let web = page.view as? WKWebView else {
                try? await Task.sleep(for: .milliseconds(400))
                continue
            }
            if !web.isLoading, web.url?.scheme == "webkit-extension" {
                loadedChecks += 1
                let focused = (try? await web.evaluateJavaScript("""
                (() => {
                  let e = document.activeElement;
                  for (let i = 0; e && e.shadowRoot && e.shadowRoot.activeElement && i < 32; i++) e = e.shadowRoot.activeElement;
                  if (!e || e.disabled || e.readOnly) return false;
                  if (e.isContentEditable || e.tagName === 'TEXTAREA') return true;
                  return e.tagName === 'INPUT' && ['', 'text', 'search', 'url', 'email', 'tel', 'number'].includes((e.getAttribute('type') || '').toLowerCase());
                })()
                """)) as? Bool == true
                guard !Task.isCancelled, browser.extensionNewTabFocusWatch?.requestID == watch.requestID,
                      browser.commandBar == .editCurrent, fieldText.isEmpty,
                      browser.currentTab?.id == watch.tabID,
                      web.url?.scheme == "webkit-extension",
                      browser.library.existingController(for: tab)?.page?.view === web else { return }
                if focused {
                    browser.commandBar = nil
                    if web.window?.isKeyWindow == true { web.window?.makeFirstResponder(web) }
                    return
                }
                if loadedChecks >= 3 { return }
            }
            try? await Task.sleep(for: .milliseconds(400))
        }
    }

    /// What ⌘K suggests before you type.
    static let featured = ["panel", "tool:agents:space", "reopen", "new-space", "sidebar", "settings"]

    private var icon: String {
        switch mode {
        case .newTab: "magnifyingglass"
        case .editCurrent: "magnifyingglass"
        case .chatGPTMessage: "bubble.left"
        case .commands: "command"
        }
    }

    private var placeholder: String {
        switch mode {
        case .newTab, .editCurrent: AddressPrompt.placeholder
        case .chatGPTMessage: "Message ChatGPT…"
        case .commands: "Open a tool or run a command"
        }
    }

    private func panel(resultsHeight: CGFloat = 420) -> some View {
        // A single field-height capsule grows into the results panel without
        // remounting the AppKit editor or losing its selection.
        let shape = RoundedRectangle(cornerRadius: Self.searchHeight / 2, style: .continuous)
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 22))
                    .foregroundStyle(.primary.opacity(0.72))
                CommandField(
                    initialText: mode == .editCurrent && browser.currentAddress?.scheme != "webkit-extension"
                        ? (browser.currentAddress?.absoluteString ?? "") : "",
                    placeholder: placeholder,
                    inline: model?.inline,
                    isSearchPanel: true,
                    focusRequest: fieldFocusRequest,
                    onMount: { browser.commandField = $0 },
                    onChange: { text, inserted in
                        browser.extensionNewTabFocusWatch = nil
                        if mode == .editCurrent, !text.isEmpty { browser.privateStartupTab = nil }
                        if (mode == .newTab || mode == .editCurrent), text == ">" { browser.showCommandBar(.commands); return }
                        fieldText = text
                        model?.textChanged(text, lastEditWasInsertion: inserted)
                    },
                    onMove: { model?.moveHighlight($0) ?? false },
                    onHorizontal: { model?.moveToolHighlight($0) ?? false },
                    onTabToTiles: {
                        guard mode == .newTab, !browser.currentSpace.isPrivate, newTabTilesEnabled, model?.isTyping != true,
                              !(browser.library.newTabTilesByProfile[FavoriteProfileKey.key(for: browser.currentSpace.websiteProfileID)] ?? []).isEmpty else { return false }
                        tileFocusRequest += 1
                        return true
                    },
                    onSubmit: { text in submit(text) },
                    onShiftSubmit: { typed in
                        guard mode == .newTab || mode == .editCurrent,
                              let choice = UserDefaults.standard.string(forKey: Preferences.alternateSearchKey),
                              !choice.isEmpty else { return false }
                        let template = choice == "custom"
                            ? UserDefaults.standard.string(forKey: Preferences.alternateCustomKey) ?? ""
                            : choice
                        guard !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return true }
                        guard let url = SearchShortcut(keyword: "search", template: template).url(forQuery: typed) else {
                            browser.showToast("Check the Shift-Return search URL in Settings")
                            return true
                        }
                        browser.perform(.open(url), mode: mode)
                        return true
                    },
                    onPasteAndGo: (mode == .commands || mode == .chatGPTMessage) ? nil : { url in
                        browser.perform(.open(url), mode: mode, rememberTypedAddress: true)
                    },
                    onPreview: { text in preview(text) },
                    onCancel: { close() })
                    .frame(height: 30)
                if browser.currentSpace.isPrivate {
                    Label("Private", systemImage: "eye.slash")
                        .labelStyle(.titleAndIcon)
                        .font(.caption)
                        .foregroundStyle(commandDetail)
                }
            }
            .padding(.horizontal, 20)
            .frame(height: Self.searchHeight)

            if mode == .commands, model?.isTyping != true {
                Divider().opacity(0.6)
                ToolStrip(highlighted: model?.toolHighlighted) { close() }
                    .onAppear { model?.toolCount = browser.library.workbench.panelTools.count + 1 }
            } else if mode == .newTab, model?.isTyping != true, !browser.favorites.isEmpty {
                // Favourites across the top, so they're a keystroke away even in full screen with the sidebar hidden.
                Divider().opacity(0.6)
                FavouritesStrip(highlighted: model?.toolHighlighted) { close() }
                    .onAppear {
                        model?.toolCount = browser.favorites.count
                        model?.favouritesInRow = true
                    }
            }

            if mode == .newTab, !browser.currentSpace.isPrivate, model?.isTyping != true, newTabTilesEnabled {
                Divider().opacity(0.6)
                NewTabTilesStrip(focusRequest: tileFocusRequest, returnToField: { fieldFocusRequest += 1 }) { close() }
            }

            if let model { suggestionList(for: model, maxHeight: resultsHeight) }
        }
        .frame(maxWidth: 640)
        .clipShape(shape)
        .background {
            if reduceTransparency || contrast == .increased {
                shape.fill(PanelFill()).overlay(shape.strokeBorder(.primary.opacity(0.4)))
            } else {
                // Limit the page brightness behind the material so the AppKit
                // editor and SwiftUI labels stay legible on opposite-colour pages.
                let backing = scheme == .dark ? Color.black.opacity(0.85) : Color.white.opacity(0.56)
                Color.clear.glassEffect(.regular, in: shape)
                    .background(shape.fill(backing))
                    .shadow(color: .black.opacity(0.16), radius: 20, y: 8)
            }
        }
        .animation(Motion.snappy, value: model?.isTyping ?? false)
    }

    @ViewBuilder private func suggestionList(for model: CommandBarModel, maxHeight: CGFloat) -> some View {
        let rows = model.rows
        if let first = rows.first {
            // Use the same rows to choose Return's default and show it as selected.
            let target = model.toolHighlighted != nil ? nil : (model.highlighted ?? model.implicitTarget(in: rows))
            Divider().opacity(0.6)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        if !model.isTyping {
                            sectionLabel(mode == .commands ? "Commands" : first.kind == .favorite ? "Favourites" : "Jump back in")
                        }
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                            SuggestionRow(suggestion: row, highlighted: target == i,
                                          inSearch: model.isTyping, symbol: commandSymbol(row), hint: commandHint(row))
                                .id(i)
                                .onTapGesture { perform(row.action) }
                                .onHover { if $0 { model.highlight(i) } }
                                .contextMenu {
                                    if let url = row.url { PreviewLinkButton(url: url, tab: sourceTab(for: row.action)) }
                                }
                        }
                    }
                    .padding(8)
                }
                .onChange(of: model.highlighted) { _, i in if let i { proxy.scrollTo(i) } }
            }
            .scrollIndicators(.never)
            .frame(maxHeight: maxHeight)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func commandSymbol(_ row: Suggestion) -> String? {
        if case .command(let id) = row.action { return browser.symbol(forCommand: id) }
        return nil
    }

    private func sourceTab(for action: SuggestionAction) -> BrowserTab? {
        guard case .switchToTab(let id, _) = action else { return nil }
        return browser.library.tab(id: id)
    }

    /// The command's keys, so ⌘K teaches them.
    private func commandHint(_ row: Suggestion) -> String? {
        guard case .command(let id) = row.action else { return nil }
        if let action = ShortcutAction(rawValue: id) { return Shortcuts.shared.display(action) }
        return ["zoom-in": "⌘+", "zoom-out": "⌘−", "zoom-reset": "⌘0", "settings": "⌘,"][id]
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(commandDetail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.top, 4)
    }

    private func submit(_ text: String) {
        if mode == .chatGPTMessage {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let provider = Bangs.bang(for: "chatgpt"),
                  let url = provider.url(for: text) else { return }
            browser.perform(.open(url), mode: mode)
            return
        }
        if mode != .commands, model?.highlighted == nil, model?.toolHighlighted == nil, model?.automaticallySelectedTab == nil,
           browser.handOffTypedAppAddress(text) { return }
        if let t = model?.toolHighlighted, mode == .newTab {
            let favourites = browser.sortedFavorites
            close()
            if favourites.indices.contains(t) { browser.open(favourites[t]) }
            return
        }
        if let t = model?.toolHighlighted {
            close()
            let tools = browser.library.workbench.panelTools
            if tools.indices.contains(t) { browser.showPanel(tools[t].id) } else { browser.openLibrary() }
            return
        }
        // A typed site shortcut takes precedence over inline completion and
        // default suggestions; explicitly highlighted rows keep their action.
        let shortcutText = model?.inline?.fullText == text ? (model?.typed ?? text) : text
        if mode != .commands, model?.highlighted == nil,
           browser.settings.searchShortcuts.contains(where: { $0.resolve(shortcutText) != nil }) {
            browser.perform(.search(shortcutText), mode: mode)
            return
        }
        if let action = model?.submitAction(fieldText: text) {
            let typedAddress: Bool
            if case .open = action {
                typedAddress = mode != .commands && model?.highlighted == nil && model?.toolHighlighted == nil
            } else { typedAddress = false }
            let guessedAddress = typedAddress && !text.contains("://")
            browser.perform(action, mode: mode, rememberTypedAddress: typedAddress, guessedAddress: guessedAddress)
        } else if text.isEmpty, mode == .newTab {
            // An empty Space already displays the New Tab content.
            browser.commandBar = nil
            if browser.currentTab != nil { browser.newTab(url: nil) }
        }
    }

    private func preview(_ text: String) -> Bool {
        if let i = model?.toolHighlighted {
            let favorites = browser.sortedFavorites
            guard mode == .newTab, favorites.indices.contains(i) else { return false }
            return browser.previewLink(favorites[i].url, from: nil)
        }
        guard let action = model?.submitAction(fieldText: text) else { return false }
        switch action {
        case .open(let url), .openFavorite(_, let url), .switchToTab(_, let url):
            return browser.previewLink(url, from: sourceTab(for: action))
        case .command, .search:
            return false
        }
    }

    private func perform(_ action: SuggestionAction) {
        browser.perform(action, mode: mode)
    }

    private func close() {
        browser.dismissCommandBar()
    }
}

private struct SuggestionRow: View {
    let suggestion: Suggestion
    let highlighted: Bool
    let inSearch: Bool
    var symbol: String?
    var hint: String?

    var body: some View {
        HStack(spacing: 12) {
            icon.frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(suggestion.title).lineLimit(1)
                if let sub = suggestion.subtitle, !sub.isEmpty {
                    Text(sub).font(.caption).foregroundStyle(commandDetail).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let badge {
                Text(badge)
                    .font(.caption)
                    .foregroundStyle(highlighted ? Color.primary : commandDetail)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.primary.opacity(0.06), in: .capsule)
            }
            if let hint {
                Text(hint).font(.system(size: 12)).foregroundStyle(commandDetail)
            }
            if highlighted {
                Image(systemName: "return").font(.caption).foregroundStyle(commandDetail)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(height: suggestion.subtitle == nil ? 34 : 42)
        .background(highlighted ? AnyShapeStyle(.primary.opacity(0.1)) : AnyShapeStyle(.clear),
                    in: .rect(cornerRadius: 13, style: .continuous))
        .contentShape(.rect)
    }

    @ViewBuilder private var icon: some View {
        switch suggestion.kind {
        case .searchQuery, .searchSuggestion: Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        case .command: SpaceSymbolView(symbol ?? "command").foregroundStyle(.secondary)
        case .entity: Image(systemName: "book.closed").foregroundStyle(.secondary)
        case .archived: Image(systemName: "archivebox").foregroundStyle(.secondary)
        default:
            if let url = suggestion.url { FaviconView(url: url, size: 18, chip: true, letter: suggestion.title) }
            else { Image(systemName: "globe").foregroundStyle(.secondary) }
        }
    }

    private var badge: String? {
        switch suggestion.kind {
        case .openTab: "Switch to Tab"
        case .favorite: "Favourite"
        case .archived: "Archived"
        default: nil
        }
    }
}

// MARK: - Tools

/// ⌘K's top row: every panel tool, one click to open it beside the page.
private struct ToolStrip: View {
    @Environment(Browser.self) private var browser
    /// The item the arrow keys are on (the last index is Get More).
    var highlighted: Int?
    let done: () -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(Array(browser.library.workbench.panelTools.enumerated()), id: \.element.id) { i, tool in
                    Button {
                        done()
                        browser.showPanel(tool.id)
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: tool.symbol)
                                .font(.system(size: 17, weight: .medium))
                                .frame(width: 40, height: 40)
                                .background(.primary.opacity(browser.panel == tool.id ? 0.12 : 0.06), in: .rect(cornerRadius: 10, style: .continuous))
                            Text(tool.title).font(.caption).lineLimit(1)
                        }
                        .frame(width: 72)
                        .padding(.vertical, 4)
                        .background(highlighted == i ? AnyShapeStyle(.primary.opacity(0.08)) : AnyShapeStyle(.clear),
                                    in: .rect(cornerRadius: 10, style: .continuous))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .chromeHint(tool.summary)
                    .id(i)
                }
                Button {
                    done()
                    browser.openLibrary()
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 40, height: 40)
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.15), style: .init(lineWidth: 1, dash: [3])))
                        Text("Get More").font(.caption).foregroundStyle(commandDetail)
                    }
                    .frame(width: 72)
                    .padding(.vertical, 4)
                    .background(highlighted == browser.library.workbench.panelTools.count ? AnyShapeStyle(.primary.opacity(0.08)) : AnyShapeStyle(.clear),
                                in: .rect(cornerRadius: 10, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .chromeHint("Find tools and extensions in the Library")
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
        }
        .scrollIndicators(.never)
    }
}

/// Separately editable sites for New Tab. Private Spaces can open but not edit them.
private struct NewTabTilesStrip: View {
    private static let dragType = UTType(exportedAs: "app.vezham.ark.new-tab-tile")
    @Environment(Browser.self) private var browser
    @State private var editing = false
    @State private var editedID: UUID?
    @State private var editedProfile: UUID?
    @State private var name = ""
    @State private var address = ""
    @State private var invalid = false
    @State private var dragging: (id: UUID, profile: UUID?)?
    @FocusState private var focusedTile: UUID?
    let focusRequest: Int
    let returnToField: () -> Void
    let done: () -> Void

    private var tiles: [NewTabTile] {
        browser.library.newTabTilesByProfile[FavoriteProfileKey.key(for: browser.currentSpace.websiteProfileID)] ?? []
    }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(tiles) { tile in
                    Button {
                        done()
                        browser.newTab(url: tile.url, in: browser.currentSpace, source: .bookmark)
                    } label: {
                        VStack(spacing: 6) {
                            Group {
                                if browser.currentSpace.isPrivate {
                                    Text(tile.title.prefix(1).uppercased()).font(.headline)
                                } else {
                                    FaviconView(url: tile.url, size: 22, chip: true, letter: tile.title, cacheOnly: true)
                                }
                            }
                                .frame(width: 40, height: 40)
                                .background(.primary.opacity(0.06), in: .rect(cornerRadius: 10))
                            Text(tile.title).font(.caption).lineLimit(1)
                        }.frame(width: 72).padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .focusable()
                    .focused($focusedTile, equals: tile.id)
                    .onKeyPress(.leftArrow, phases: [.down, .repeat]) { press in
                        moveFocus(from: tile.id, by: -1, reorder: press.modifiers.contains(.command))
                    }
                    .onKeyPress(.rightArrow, phases: [.down, .repeat]) { press in
                        moveFocus(from: tile.id, by: 1, reorder: press.modifiers.contains(.command))
                    }
                    .onKeyPress(.escape) {
                        focusedTile = nil
                        returnToField()
                        return .handled
                    }
                    .onKeyPress(characters: CharacterSet(charactersIn: "\u{7f}\u{8}")) { _ in
                        guard !browser.currentSpace.isPrivate else { return .handled }
                        let index = tiles.firstIndex(where: { $0.id == tile.id }) ?? 0
                        browser.library.removeNewTabTile(tile.id, profileID: browser.currentSpace.websiteProfileID)
                        let remaining = tiles
                        if remaining.isEmpty { focusedTile = nil; returnToField() }
                        else { focusedTile = remaining[min(index, remaining.count - 1)].id }
                        return .handled
                    }
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.option), !browser.currentSpace.isPrivate else { return .ignored }
                        beginEditing(tile)
                        return .handled
                    }
                    .chromeHint(tile.url.absoluteString)
                    .onDrag {
                        guard !browser.currentSpace.isPrivate else { return NSItemProvider() }
                        dragging = (tile.id, browser.currentSpace.websiteProfileID)
                        let provider = NSItemProvider()
                        let data = Data(tile.id.uuidString.utf8)
                        provider.registerDataRepresentation(forTypeIdentifier: Self.dragType.identifier, visibility: .ownProcess) { done in
                            done(data, nil)
                            return nil
                        }
                        return provider
                    }
                    .onDrop(of: [Self.dragType], isTargeted: nil) { _ in
                        guard !browser.currentSpace.isPrivate, let drag = dragging,
                              drag.profile == browser.currentSpace.websiteProfileID else { dragging = nil; return false }
                        browser.library.moveNewTabTile(drag.id, before: tile.id, profileID: drag.profile)
                        dragging = nil
                        return true
                    }
                    .accessibilityAction(named: "Edit") {
                        if !browser.currentSpace.isPrivate { beginEditing(tile) }
                    }
                    .accessibilityAction(named: "Move Left") {
                        if !browser.currentSpace.isPrivate {
                            browser.library.moveNewTabTile(tile.id, by: -1, profileID: browser.currentSpace.websiteProfileID)
                        }
                    }
                    .accessibilityAction(named: "Move Right") {
                        if !browser.currentSpace.isPrivate {
                            browser.library.moveNewTabTile(tile.id, by: 1, profileID: browser.currentSpace.websiteProfileID)
                        }
                    }
                    .contextMenu {
                        if !browser.currentSpace.isPrivate {
                            Button("Edit") { beginEditing(tile) }
                            Button("Move Left") { browser.library.moveNewTabTile(tile.id, by: -1, profileID: browser.currentSpace.websiteProfileID) }
                            Button("Move Right") { browser.library.moveNewTabTile(tile.id, by: 1, profileID: browser.currentSpace.websiteProfileID) }
                            Divider()
                            Button("Remove", role: .destructive) { browser.library.removeNewTabTile(tile.id, profileID: browser.currentSpace.websiteProfileID) }
                        }
                    }
                }
                if dragging != nil, !browser.currentSpace.isPrivate {
                    Color.clear.frame(width: 24, height: 60)
                        .contentShape(.rect)
                        .onDrop(of: [Self.dragType], isTargeted: nil) { _ in
                            guard let drag = dragging, !browser.currentSpace.isPrivate,
                                  drag.profile == browser.currentSpace.websiteProfileID else { dragging = nil; return false }
                            browser.library.moveNewTabTile(drag.id, before: nil, profileID: drag.profile)
                            dragging = nil
                            return true
                        }
                }
                if !browser.currentSpace.isPrivate, tiles.count < 12 {
                    Button { beginEditing(nil) } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "plus").frame(width: 40, height: 40)
                                .background(.primary.opacity(0.06), in: .rect(cornerRadius: 10))
                            Text("Add Site").font(.caption)
                        }.frame(width: 72).padding(.vertical, 4)
                    }.buttonStyle(.plain)
                }
            }.padding(10)
        }
        .scrollIndicators(.never)
        .onChange(of: focusRequest) { _, _ in focusedTile = tiles.first?.id }
        .alert(editedID == nil ? "Add Site" : "Edit Site", isPresented: $editing) {
            TextField("Name", text: $name)
            TextField("Address", text: $address)
            Button("Cancel", role: .cancel) { }
            Button("Save") {
                guard !browser.currentSpace.isPrivate, browser.currentSpace.websiteProfileID == editedProfile else { return }
                invalid = !browser.library.saveNewTabTile(id: editedID, name: name, address: address, profileID: editedProfile)
            }
        } message: { Text("Enter a web address and an optional name.") }
        .alert("Couldn't save site", isPresented: $invalid) {
            Button("OK") { }
        } message: { Text("Enter a unique web address without a username or password, up to 2,048 bytes.") }
    }

    private func beginEditing(_ tile: NewTabTile?) {
        guard !browser.currentSpace.isPrivate else { return }
        editedID = tile?.id
        editedProfile = browser.currentSpace.websiteProfileID
        name = tile?.title ?? ""
        address = tile?.url.absoluteString ?? ""
        editing = true
    }

    private func moveFocus(from id: UUID, by offset: Int, reorder: Bool) -> KeyPress.Result {
        guard let index = tiles.firstIndex(where: { $0.id == id }), tiles.indices.contains(index + offset) else { return .handled }
        if reorder, !browser.currentSpace.isPrivate {
            browser.library.moveNewTabTile(id, by: offset, profileID: browser.currentSpace.websiteProfileID)
            focusedTile = id
        } else {
            focusedTile = tiles[index + offset].id
        }
        return .handled
    }
}

/// ⌘T's top row: your favourites, one click (or arrows and Return) to open one.
private struct FavouritesStrip: View {
    @Environment(Browser.self) private var browser
    /// The favourite the arrow keys are on.
    var highlighted: Int?
    let done: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Array(browser.sortedFavorites.enumerated()), id: \.element.id) { i, favorite in
                        Button {
                            done()
                            browser.open(favorite)
                        } label: {
                            VStack(spacing: 6) {
                                FaviconView(url: favorite.url, size: 22, chip: true, letter: favorite.customName ?? favorite.title)
                                    .frame(width: 40, height: 40)
                                    .background(.primary.opacity(0.06), in: .rect(cornerRadius: 10, style: .continuous))
                                Text(favorite.siteName).font(.caption).lineLimit(1)
                            }
                            .frame(width: 72)
                            .padding(.vertical, 4)
                            .background(highlighted == i ? AnyShapeStyle(.primary.opacity(0.08)) : AnyShapeStyle(.clear),
                                        in: .rect(cornerRadius: 10, style: .continuous))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .chromeHint(favorite.siteName)
                        .id(i)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 10)
            }
            .scrollIndicators(.never)
            .onChange(of: highlighted) { _, i in if let i { withAnimation(Motion.snappy) { proxy.scrollTo(i) } } }
        }
    }
}

// MARK: - Field

/// An NSTextField, for what SwiftUI's TextField can't do: inline completion with the tail selected,
/// and arrow keys, Return and Escape handled before the field sees them.
struct CommandField: NSViewRepresentable {
    let initialText: String
    let placeholder: String
    let inline: InlineCompletion?
    var isSearchPanel = false
    var focusRequest = 0
    var onMount: ((NSTextField) -> Void)?
    let onChange: (String, Bool) -> Void
    /// True when moving released an automatically selected completion.
    let onMove: (Int) -> Bool
    /// ← and →: true when handled (⌘K's tool row), false to leave them to the field.
    var onHorizontal: (Int) -> Bool = { _ in false }
    var onTabToTiles: () -> Bool = { false }
    let onSubmit: (String) -> Void
    let onShiftSubmit: (String) -> Bool
    let onPasteAndGo: ((URL) -> Void)?
    let onPreview: (String) -> Bool
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> FocusingField {
        let field = FocusingField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        let font = NSFont.systemFont(ofSize: isSearchPanel ? 24 : 17)
        field.font = font
        if isSearchPanel {
            field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
                .font: font, .foregroundColor: NSColor.labelColor.withAlphaComponent(0.64)
            ])
        } else {
            field.placeholderString = placeholder
        }
        field.stringValue = initialText
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.onMount = onMount
        field.delegate = context.coordinator
        field.pasteAndGo = onPasteAndGo
        context.coordinator.parent = self
        context.coordinator.typed = initialText
        return field
    }

    func updateNSView(_ field: FocusingField, context: Context) {
        context.coordinator.parent = self
        field.pasteAndGo = onPasteAndGo
        context.coordinator.applyInline(inline, to: field)
        if context.coordinator.lastFocusRequest != focusRequest {
            context.coordinator.lastFocusRequest = focusRequest
            DispatchQueue.main.async { [weak field] in
                guard let field else { return }
                field.window?.makeFirstResponder(field)
            }
        }
    }

    final class FocusingField: NSTextField {
        override class var cellClass: AnyClass? {
            get { AddressFieldCell.self }
            set {}
        }
        var onMount: ((NSTextField) -> Void)?
        var pasteAndGo: ((URL) -> Void)?
        var pasteboard: NSPasteboard = .general
        fileprivate lazy var addressEditor: AddressEditor = {
            let editor = AddressEditor(frame: .zero)
            editor.isFieldEditor = true
            editor.field = self
            return editor
        }()

        override func menu(for event: NSEvent) -> NSMenu? {
            if pasteAndGo != nil, currentEditor() == nil { window?.makeFirstResponder(self) }
            return (currentEditor() as? AddressEditor)?.menu(for: event) ?? super.menu(for: event)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            onMount?(self)
            window.makeFirstResponder(self)
            // Editing the current address starts with it all selected, like Safari.
            currentEditor()?.selectAll(nil)
        }
    }

    final class AddressFieldCell: NSTextFieldCell {
        override func fieldEditor(for controlView: NSView) -> NSTextView? {
            (controlView as? FocusingField)?.addressEditor ?? super.fieldEditor(for: controlView)
        }
    }

    final class AddressEditor: NSTextView {
        weak var field: FocusingField?

        private func clipboardURL() -> URL? {
            field?.pasteboard.singleWebURL
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            guard let native = super.menu(for: event), let field, field.currentEditor() === self,
                  field.pasteAndGo != nil, clipboardURL() != nil, let menu = native.copy() as? NSMenu else {
                return super.menu(for: event)
            }
            let item = NSMenuItem(title: "Paste and Go", action: #selector(go(_:)), keyEquivalent: "")
            item.target = self
            if let index = menu.items.firstIndex(where: { $0.action == #selector(NSText.paste(_:)) }) {
                menu.insertItem(item, at: index + 1)
            } else { menu.addItem(item) }
            return menu
        }

        @objc private func go(_ sender: NSMenuItem) {
            guard let field, field.currentEditor() === self, let url = clipboardURL() else { return }
            field.pasteAndGo?(url)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CommandField?
        /// What the user typed, without the completion.
        var typed = ""
        private var lastInline: InlineCompletion?
        var lastFocusRequest = 0

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            let text = field.stringValue
            let inserted = text.count > typed.count && text.hasPrefix(typed)
            typed = text
            lastInline = nil
            parent?.onChange(text, inserted)
        }

        /// Shows the completion after what was typed, selected so the next key replaces it.
        func applyInline(_ inline: InlineCompletion?, to field: NSTextField) {
            guard let inline, inline != lastInline, inline.typed == typed, !inline.completion.isEmpty,
                  let editor = field.currentEditor() as? NSTextView,
                  editor.selectedRange().location == (typed as NSString).length else { return }
            lastInline = inline
            field.stringValue = inline.fullText
            editor.setSelectedRange(NSRange(location: (typed as NSString).length, length: (inline.completion as NSString).length))
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if let event = NSApp.currentEvent, event.type == .keyDown, [36, 76].contains(event.keyCode),
               event.modifierFlags.intersection([.shift, .command, .option, .control]) == .shift,
               !textView.hasMarkedText() {
                if parent?.onShiftSubmit(typed) != true { parent?.onSubmit(textView.string) }
                return true
            }
            switch selector {
            case #selector(NSResponder.moveDown(_:)): _ = parent?.onMove(1); return true
            case #selector(NSResponder.moveUp(_:)):
                if parent?.onMove(-1) == true, let inline = lastInline, textView.string == inline.fullText {
                    textView.string = typed
                    textView.setSelectedRange(NSRange(location: (typed as NSString).length, length: 0))
                    lastInline = nil
                }
                return true
            case #selector(NSResponder.moveLeft(_:)): return parent?.onHorizontal(-1) ?? false
            case #selector(NSResponder.moveRight(_:)): return parent?.onHorizontal(1) ?? false
            case #selector(NSResponder.insertNewline(_:)): parent?.onSubmit(textView.string); return true
            case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): return parent?.onPreview(textView.string) ?? false
            case #selector(NSResponder.cancelOperation(_:)): parent?.onCancel(); return true
            case #selector(NSResponder.deleteWordBackward(_:)),
                 #selector(NSResponder.deleteToBeginningOfLine(_:)):
                // Remove only our selected completion before applying the user's delete
                // command to the typed text. Ordinary selections keep AppKit's behavior.
                let selection = textView.selectedRange()
                guard let inline = lastInline, textView.string == inline.fullText,
                      selection.location == (inline.typed as NSString).length,
                      selection.length == (inline.completion as NSString).length,
                      selection.length > 0 else { return false }
                textView.delete(nil)
                if selector == #selector(NSResponder.deleteWordBackward(_:)) {
                    textView.deleteWordBackward(nil)
                } else {
                    textView.deleteToBeginningOfLine(nil)
                }
                return true
            case #selector(NSResponder.insertTab(_:)):
                // Tab accepts the inline completion.
                if textView.selectedRange().length > 0 {
                    textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
                    typed = textView.string
                    parent?.onChange(typed, true)
                } else if parent?.onTabToTiles() == true {
                    return true
                }
                return true
            default: return false
            }
        }
    }
}

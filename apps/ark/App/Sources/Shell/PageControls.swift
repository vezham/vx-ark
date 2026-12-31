import VxUI
import SwiftUI
import WebKit
import BrowserCore
import Suggest

/// Back and forward that work like Safari's: tap to go one step, press and hold for the
/// page's history. `Menu(primaryAction:)` gives exactly that with the system's own menu.
struct HistoryButton: View {
    @Environment(BrowserState.self) private var browser
    let forward: Bool

    var body: some View {
        let tab = browser.currentTab
        let canGo = forward ? (tab?.canGoForward ?? false) : (tab?.canGoBack ?? false)
        // The page is out of sight behind the tab gallery.
        let enabled = canGo && !browser.tabGridCoversPage
        Menu {
            if let tab {
                let wv = browser.session(for: tab).webView
                // Nearest first, like Safari's list.
                let items = forward ? wv.backForwardList.forwardList : wv.backForwardList.backList.reversed()
                ForEach(Array(items.prefix(15).enumerated()), id: \.offset) { _, item in
                    Button {
                        wv.go(to: item)
                    } label: {
                        Text(item.title?.isEmpty == false ? item.title! : URLNormalizer.displayHost(item.url))
                        Text(URLNormalizer.displayHost(item.url))
                    }
                }
            }
        } label: {
            Label(forward ? "Forward" : "Back", systemImage: forward ? "chevron.forward" : "chevron.backward")
        } primaryAction: {
            forward ? browser.goForward() : browser.goBack()
        }
        .disabled(!enabled)
        // Going back or forward in this tab, not landing on another tab (from the gallery, say).
        .sensoryFeedback(.selection, trigger: HistoryStep(tab: tab?.id, url: tab?.url)) { old, new in
            old.tab == new.tab && old.url != new.url
        }
    }
}

private struct HistoryStep: Equatable {
    let tab: UUID?
    let url: URL?
}

/// Opens and closes the tab gallery. Hold it for your recent tabs. Holds no count, so it reads the
/// same however many tabs are open. While the gallery is up it turns into a tick that closes it, so
/// the gallery needs no Done button.
struct TabsButton: View {
    @Environment(BrowserState.self) private var browser

    @Environment(\.duoToolbarVerticalEdge) private var verticalBarEdge

    var body: some View {
        let open = browser.isTabSwitcherPresented
        Group {
            if verticalBarEdge != nil && !open {
                Menu { RecentTabsMenu() } label: { label(open) } primaryAction: {
                    browser.isTabSwitcherPresented = true
                }
            } else {
                Button { browser.isTabSwitcherPresented.toggle() } label: { label(open) }
                    .contextMenu { if !open { RecentTabsMenu() } }
            }
        }
        .accessibilityValue(open ? "" : "\(browser.currentSpace.allTabs.count) open")
        .sensoryFeedback(.selection, trigger: open)
    }

    private func label(_ open: Bool) -> some View {
        Label(open ? "Done" : "Tabs", systemImage: open ? "checkmark" : "square.on.square")
            .contentTransition(.symbolEffect(.replace))
    }
}

/// What holding a tabs or sidebar button offers: the current tab, then the ones you were just on.
/// Press, slide to one and let go, like back and forward's history.
struct RecentTabsMenu: View {
    @Environment(BrowserState.self) private var browser
    private static let limit = 6

    var body: some View {
        let current = browser.currentTab
        let recent = browser.currentSpace.recentTabs(limit: Self.limit)
        ForEach(recent) { tab in
            Button {
                withAnimation(Motion.snappy) { browser.select(tab) }
            } label: {
                if tab.id == current?.id {
                    Label(tab.displayTitle, systemImage: "checkmark")
                } else {
                    Text(tab.displayTitle)
                }
                if let url = tab.url { Text(URLNormalizer.displayHost(url)) }
            }
            .accessibilityIdentifier("recentTabMenuItem")
        }
        if recent.count > 1 {
            Button("Recent Tab Previews", systemImage: "square.grid.2x2") {
                browser.isRecentTabPreviewsPresented = true
            }
        }
    }
}

struct RecentTabPreviews: View {
    @Environment(BrowserState.self) private var browser
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 136, maximum: 240), spacing: 16)], spacing: 16) {
                    ForEach(browser.currentSpace.recentTabs(limit: 8)) { tab in
                        preview(tab)
                    }
                }
                .padding(16)
            }
            .navigationTitle("Recent Tabs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func preview(_ tab: BrowserTab) -> some View {
        let selected = tab.id == browser.currentSpace.selectedTabID
        return Button {
            browser.select(tab)
            browser.isTabSwitcherPresented = false
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                Group {
                    if tab.isPrivate {
                        Color(.secondarySystemGroupedBackground)
                            .overlay { Image(systemName: "eye.slash").foregroundStyle(.secondary) }
                            .clipShape(.rect(cornerRadius: 10))
                    } else {
                        TabThumbnail(tab: tab, image: browser.thumbnails[tab.id], cornerRadius: 10)
                    }
                }
                .frame(height: 102)
                .accessibilityHidden(true)
                Label(tab.displayTitle, systemImage: selected ? "checkmark.circle.fill" : "square.on.square")
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("recent-preview-\(tab.displayTitle)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// Shows in the toolbar while something downloads. A ring fills around the arrow (a spinner if the
/// server didn't give a size), then a tick shows for 5 s and a plain downloads icon for the rest of two minutes (a failure keeps
/// its warning throughout). Tap for the downloads list.
struct DownloadProgressButton: View {
    @Environment(BrowserState.self) private var browser

    var body: some View {
        let progress = browser.downloads.runningProgress
        // Newest first, so this is whichever download ended last.
        let failed = browser.downloads.items.first.map { if case .failed = $0.state { true } else { false } } ?? false
        Button { browser.isDownloadsPresented = true } label: {
            ZStack {
                if let progress, progress == 0 {
                    ProgressView().controlSize(.small)
                } else if let progress {
                    Circle().stroke(.quaternary, lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(.primary, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(Motion.snappy, value: progress)
                    Image(systemName: "arrow.down").font(.system(size: 10, weight: .bold))
                } else {
                    Image(systemName: failed ? "exclamationmark.circle.fill"
                          : browser.downloads.isShowingFinishTick ? "checkmark.circle.fill" : "arrow.down.circle")
                        .font(.system(size: 22))
                        .contentTransition(.symbolEffect(.replace))
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: 22, height: 22)
            .animation(Motion.bouncy, value: progress == nil)
        }
        .accessibilityLabel("Downloads")
        .accessibilityValue(progress.map { "\(Int($0 * 100)) percent" } ?? (failed ? "Failed" : "Finished"))
    }
}

/// Everything else about the page, in one native menu.
struct PageMenu: View {
    @Environment(BrowserState.self) private var browser
    /// In the address sheet, where anything that opens a sheet of its own has to wait for it to go.
    var closesNewTabSheetFirst = false
    /// In the address sheet's page actions row: the whole slot is the button, not just the dots.
    var fillsCell = false

    private func presenting(_ action: @escaping @MainActor () -> Void) {
        if closesNewTabSheetFirst { browser.afterClosingNewTabSheet(action) } else { action() }
    }

    var body: some View {
        let tab = browser.currentTab
        Menu {
            if let tab, let url = tab.url {
                Section {
                    Button("Copy Link", systemImage: "link") {
                        browser.copyToPasteboard(url); browser.showToast("Link copied")
                    }
                    Button("Copy Full Page Image", systemImage: "camera") {
                        presenting { browser.copyFullPageImage(of: tab) }
                    }
                    Button("Copy Page Area…", systemImage: "viewfinder") {
                        presenting { browser.selectPageCapture(.area, of: tab) }
                    }
                    Button("Copy Page Element…", systemImage: "scope") {
                        presenting { browser.selectPageCapture(.element, of: tab) }
                    }
                    if browser.editableSiteStyleHost(of: tab) != nil {
                        Button("Hide Page Element…", systemImage: "eye.slash") {
                            presenting { browser.selectPageCapture(.hideElement, of: tab) }
                        }
                    }
                    ShareLink(item: url)
                }
                Section {
                    Button(browser.isSaved(url) ? "Unsave" : "Save",
                           systemImage: browser.isSaved(url) ? "bookmark.slash" : "bookmark") {
                        browser.toggleSavedForCurrentTab()
                    }
                    Button(browser.isFavorite(url) ? "Remove from Favourites" : "Add to Favourites",
                           systemImage: browser.isFavorite(url) ? "star.slash" : "star") {
                        browser.toggleFavoriteForCurrentTab()
                    }
                    if ["http", "https"].contains(url.scheme?.lowercased()) {
                        Menu("Page Zoom (\(Int((tab.pageZoom * 100).rounded()))%)", systemImage: "plus.magnifyingglass") {
                            Button("Zoom In") { browser.session(for: tab).zoom(by: 1) }
                            Button("Zoom Out") { browser.session(for: tab).zoom(by: -1) }
                            Button(PageZoom.resetTitle) { browser.session(for: tab).zoom(by: 0) }
                        }
                        Button("Translate Page…", systemImage: "translate") { presenting { browser.translationPresented = true } }
                    }
                    Button("Show Reader", systemImage: "doc.plaintext") { presenting { browser.showReader() } }
                    Button("Find on Page", systemImage: "doc.text.magnifyingglass") { presenting { browser.findInPage() } }
                    if browser.currentSpace.activeSplitMembers != nil {
                        let candidates = browser.currentSpace.additionalSplitCandidates
                        if !candidates.isEmpty {
                            Menu("Add Pane", systemImage: "rectangle.split.3x1") {
                                ForEach(candidates) { other in
                                    Button(other.displayTitle) {
                                        presenting {
                                            if browser.currentSpace.addToSplit(other) { browser.scheduleSave() }
                                        }
                                    }
                                }
                            }
                        }
                        Button("Separate Tabs", systemImage: "rectangle.split.2x1") {
                            presenting {
                                browser.currentSpace.separateTabs()
                                browser.scheduleSave()
                            }
                        }
                    } else if !browser.currentSpace.splitCandidates.isEmpty {
                        Menu("Open Split View", systemImage: "rectangle.split.2x1") {
                            ForEach(browser.currentSpace.splitCandidates) { other in
                                Button(other.displayTitle) {
                                    presenting {
                                        if browser.currentSpace.splitWith(other) { browser.scheduleSave() }
                                    }
                                }
                            }
                        }
                    }
                    if browser.editableSiteStyleHost(of: tab) != nil {
                        Button("Edit Site Style…", systemImage: "paintbrush") {
                            presenting { browser.editSiteStyle(of: tab) }
                        }
                    }
                    Button(tab.isDesktopSite ? "Request Mobile Site" : "Request Desktop Site",
                           systemImage: tab.isDesktopSite ? "iphone" : "desktopcomputer") { browser.toggleDesktopSite() }
                    Button("Reload", systemImage: "arrow.clockwise") { browser.reload() }
                }
                Section {
                    // Safari puts this in the page menu too: the quick fix when blocking breaks a site.
                    Button(browser.blockingDisabledForCurrentSite ? "Turn On Blockers for This Site" : "Turn Off Blockers for This Site",
                           systemImage: browser.blockingDisabledForCurrentSite ? "shield.lefthalf.filled" : "shield.slash") {
                        browser.toggleBlockingForCurrentSite()
                    }
                }
            }
            Section {
                Button("Saved", systemImage: "bookmark") { presenting { browser.isSavedPresented = true } }
                Button("Downloads", systemImage: "arrow.down.circle") { presenting { browser.isDownloadsPresented = true } }
                Button("Settings", systemImage: "gearshape") { presenting { browser.isSettingsPresented = true } }
            }
        } label: {
            if fillsCell {
                Label("More", systemImage: "ellipsis").pageActionCell()
            } else {
                Label("More", systemImage: "ellipsis")
            }
        }
    }
}

/// Reload, or stop while the page is loading. Sits at the trailing end of the address capsule.
struct ReloadButton: View {
    @Environment(BrowserState.self) private var browser
    let tab: BrowserTab

    var body: some View {
        Button(tab.isLoading ? "Stop" : "Reload", systemImage: tab.isLoading ? "xmark" : "arrow.clockwise") {
            tab.isLoading ? browser.stopLoading() : browser.reload()
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .frame(width: 32, height: 32)
        .contentShape(.rect)
    }
}

/// Page load progress: a thin line along the bottom of the address capsule, which clips it.
struct LoadingStrip: View {
    let tab: BrowserTab

    var body: some View {
        Rectangle()
            .fill(.blue)
            .frame(height: 3)
            .scaleEffect(x: max(0.03, tab.estimatedProgress), anchor: .leading)
            .opacity(tab.isLoading ? 1 : 0)
            .animation(Motion.snappy, value: tab.estimatedProgress)
            .animation(Motion.snappy, value: tab.isLoading)
            .allowsHitTesting(false)
    }
}

extension View {
    /// An icon button floating in its own glass circle, the same height as the address capsule.
    func glassCircleButton() -> some View {
        labelStyle(.iconOnly)
            .fontWeight(.medium)
            .frame(width: BarMetrics.capsuleHeight, height: BarMetrics.capsuleHeight)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
    }

    /// Like Safari, a web form's keyboard takes the bar's place rather than pushing it up the page.
    func hiddenWhileKeyboardIsUp() -> some View { modifier(HiddenWhileKeyboardIsUp()) }
}

private struct HiddenWhileKeyboardIsUp: ViewModifier {
    @State private var keyboardUp = false
    @Environment(\.posture) private var posture

    func body(content: Content) -> some View {
        content
            .opacity(keyboardUp ? 0 : 1)
            .allowsHitTesting(!keyboardUp)
            // The frame, not show/hide: folding or unfolding with a field focused can move the
            // keyboard between displays without a matching hide, which used to leave the bar gone.
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                let up = Self.isOnScreen(note)
                guard up != keyboardUp else { return }
                if up { keyboardUp = true } else { withAnimation(Motion.snappy) { keyboardUp = false } }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                withAnimation(Motion.snappy) { keyboardUp = false }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                keyboardUp = false
            }
            // A new display: if the keyboard is still up there, it says so again.
            .onChange(of: posture) { keyboardUp = false }
    }

    private static func isOnScreen(_ note: Notification) -> Bool {
        guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return false }
        // A hardware keyboard leaves only a short shortcuts bar, which doesn't cover the bar.
        let screen = (note.object as? UIScreen)?.bounds ?? end
        return end.height > 80 && end.minY < screen.maxY - 1
    }
}

import VxShortcuts
import SwiftUI
import AppKit
import BrowserCore
import BrowserEngine
import WebKit

/// A dismissal belongs to one browser window and is never saved or exposed through extension sessions.
struct ClosedPeek {
    let id: UUID
    let url: URL
    let sourceID: UUID?
    let spaceID: UUID
    let profile: BrowsingProfile
    let profileRevision: UInt64
    let closedAt: Date
}

/// Glance: a configured modified click previews a link in a card over the page, like Zen's Glance and Arc's
/// Peek. Esc or a click outside dismisses it. The expand button, ⌘O and ⌘Return keep it as a tab.
@MainActor @Observable
final class GlanceSession: Identifiable, EnginePageDelegate {
    let id = UUID()
    let page: any EnginePage
    let profile: BrowsingProfile
    let requestedURL: URL
    var isPrivate: Bool { profile == .ephemeral }
    let allowsSiteStyles: Bool
    let sourceTabID: UUID?
    @ObservationIgnored private var visibilityTask: Task<Void, Never>?
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored private var mutedCamera = false
    @ObservationIgnored private var mutedMicrophone = false
    @ObservationIgnored private(set) var screenCaptureGranted = false
    @ObservationIgnored private(set) var navigationGeneration: UInt = 0
    @ObservationIgnored private(set) var loadedURL: URL?
    @ObservationIgnored weak var browser: Browser?

    init(url: URL, profile: BrowsingProfile, browser: Browser, source: BrowserTab?) {
        self.profile = profile
        requestedURL = url
        self.browser = browser
        sourceTabID = source?.id
        allowsSiteStyles = profile != .ephemeral && !(source.map { browser.library.agents.isInAgentSpace($0) } ?? false)
        page = browser.engine.makePage(options: PageOptions(profile: profile, url: url),
                                       delegate: GlanceSession.placeholder)
        page.delegate = self
    }

    /// makePage needs a delegate before `self` exists.
    private static let placeholder = PlaceholderDelegate()
    private final class PlaceholderDelegate: EnginePageDelegate {}

    var url: URL? { page.state.url }

    func setVisible(_ visible: Bool) {
        guard let web = page.view as? WKWebView else { return }
        if !visible { browser?.cancelPrompts(for: id) }
        let previous = visibilityTask
        visibilityTask = Task { @MainActor [weak self, weak web] in
            await previous?.value
            guard let self, let web, !self.isClosed else { return }
            await withCheckedContinuation { continuation in
                web.setAllMediaPlaybackSuspended(!visible) { continuation.resume() }
            }
            guard !self.isClosed else { return }
            if !visible {
                self.mutedCamera = web.cameraCaptureState == .active
                self.mutedMicrophone = web.microphoneCaptureState == .active
                if self.mutedCamera { web.setCameraCaptureState(.muted) {} }
                if self.mutedMicrophone { web.setMicrophoneCaptureState(.muted) {} }
            } else {
                if self.mutedCamera && web.cameraCaptureState == .muted { web.setCameraCaptureState(.active) {} }
                if self.mutedMicrophone && web.microphoneCaptureState == .muted { web.setMicrophoneCaptureState(.active) {} }
                self.mutedCamera = false
                self.mutedMicrophone = false
            }
        }
    }

    func close() {
        isClosed = true
        page.close()
    }

    // Links inside the Glance stay in it; new windows become tabs.
    func page(_ page: any EnginePage, decide request: NavigationRequest) async -> NavigationDecision {
        if request.wantsNewTab {
            browser?.newTab(url: request.url, isPrivate: isPrivate, source: .link, select: request.wantsForeground)
            return .cancel
        }
        return .allow
    }

    func page(_ page: any EnginePage, didCommit url: URL?) {
        navigationGeneration &+= 1
        loadedURL = nil
        browser?.cancelPrompts(for: id)
    }
    func page(_ page: any EnginePage, didFinish url: URL, title: String) {
        loadedURL = url
        guard allowsSiteStyles, let browser, let host = SiteStyles.host(of: url),
              let view = page.view as? WKWebView else { return }
        Task { await browser.library.siteStyles.apply(to: view, on: host) }
    }
    func page(_ page: any EnginePage, didFailWith error: NSError) { loadedURL = nil }
    func pageContentProcessDidTerminate(_ page: any EnginePage) { loadedURL = nil }

    var limitsCaptureToWindow: Bool { true }

    func page(_ page: any EnginePage, requestPermission permission: EnginePermission, host: String) async -> Bool {
        guard permission == .screen, let browser, browser.glance === self else { return false }
        let allowed = await browser.askFromGlance(.permission(permission, host: host), glance: self) == .ok
        guard browser.glance === self else { return false }
        if allowed { screenCaptureGranted = true }
        return allowed
    }

    func linkWindowHandler(for page: any EnginePage, kind: LinkWindowKind) -> ((URL) -> Void)? {
        guard page === self.page, let browser, browser.glance === self,
              browser.library.browsingProfile(in: browser.currentSpace) == profile else { return nil }
        return browser.library.linkWindowHandler(kind, in: browser.currentSpace)
    }

    func page(_ page: any EnginePage, openedPopup popup: any EnginePage, url: URL?) -> (any EnginePageDelegate)? {
        if let url { browser?.newTab(url: url, isPrivate: isPrivate, source: .link) }
        return nil
    }

    func pageDidRequestClose(_ page: any EnginePage) { browser?.closeGlance() }

    /// Blocking already applies (same rules as tabs); say so when a cookie banner goes, as tabs do.
    func pageDidDeclineCookieBanner(_ page: any EnginePage) {
        browser?.showToast("Cookie banner declined")
    }
}

extension Browser {
    static func canPreviewLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), url.host() != nil else { return false }
        return scheme == "http" || scheme == "https"
    }

    @discardableResult
    func previewLink(_ url: URL, from tab: BrowserTab?) -> Bool {
        guard Self.canPreviewLink(url) else { return false }
        let profile = tab.map(library.browsingProfile(for:)) ?? library.browsingProfile(in: currentSpace)
        commandBar = nil
        openGlance(url, profile: profile, source: tab)
        return true
    }

    func openGlance(_ url: URL, profile: BrowsingProfile, source: BrowserTab? = nil) {
        closeGlance()
        glance = GlanceSession(url: url, profile: profile, browser: self, source: source ?? currentTab)
    }

    /// Only an explicit dismissal can be undone. Replacing, parking or promoting the preview
    /// still tears down its old presentation without adding a second reopening step.
    func dismissGlance() {
        guard let glance else { return }
        let url = glance.url ?? glance.requestedURL
        var undoID: UUID?
        if Self.canPreviewLink(url) {
            let peek = ClosedPeek(id: glance.id, url: url, sourceID: glance.sourceTabID, spaceID: currentSpace.id,
                                  profile: glance.profile, profileRevision: currentSpace.websiteProfileRevision, closedAt: .now)
            if anchor(for: peek) != nil {
                closedPeeks.append(peek)
                if closedPeeks.count > 30 { closedPeeks.removeFirst() }
                undoID = peek.id
            }
        }
        // The responder belonging to the dismissed web view disappears with it.
        if let window = nsWindow, let responder = window.firstResponder as? NSView,
           responder === glance.page.view || responder.isDescendant(of: glance.page.view) {
            window.makeFirstResponder(nil)
        }
        closeGlance()
        immediatePeekUndoID = undoID
    }

    private enum PeekAnchor { case emptySpace, tab(BrowserTab) }

    private func anchor(for peek: ClosedPeek) -> PeekAnchor? {
        let space = currentSpace
        guard space.id == peek.spaceID, space.id != Preferences.agentSpaceID,
              space.isPrivate == isPrivateWindow, (peek.profile == .ephemeral) == isPrivateWindow,
              space.websiteProfileRevision == peek.profileRevision, library.browsingProfile(in: space) == peek.profile else { return nil }
        guard let sourceID = peek.sourceID else { return visibleTabIDs.isEmpty ? .emptySpace : nil }
        guard let tab = space.allTabs.first(where: { $0.id == sourceID }),
              tab.isPrivate == isPrivateWindow, lists(tab), library.browsingProfile(for: tab) == peek.profile,
              !library.isOwnedElsewhere(tab, than: self) else { return nil }
        if let window = library.window(showing: tab), window !== self { return nil }
        return .tab(tab)
    }

    var nextClosedPeek: ClosedPeek? {
        guard glance == nil, parkedGlance == nil, isPrivateWindow || currentTab?.isPrivate != true,
              let peek = closedPeeks.last(where: { anchor(for: $0) != nil }) else { return nil }
        let tabDate: Date?
        if isPrivateWindow || currentSpace.isPrivate { tabDate = closedPrivateTabs.last?.closedAt }
        else if isStandaloneWindow {
            let ids = Set(recentlyClosed.map(\.id))
            tabDate = closedStandaloneTabs.last(where: { ids.contains($0.id) })?.closedAt
        } else { tabDate = library.latestTabCloseDate }
        if let tabDate, tabDate > peek.closedAt { return nil }
        return peek
    }

    var reopenCommand: (title: String, subtitle: String)? {
        if let peek = nextClosedPeek { return ("Reopen Closed Peek", peek.url.host() ?? "") }
        return recentlyClosed.last.map { ("Reopen Closed Tab", $0.displayTitle) }
    }

    @discardableResult
    func reopen(_ peek: ClosedPeek) -> Bool {
        guard let anchor = anchor(for: peek) else { return false }
        let source: BrowserTab?
        switch anchor {
        case .emptySpace: source = nil
        case .tab(let tab):
            if !visibleTabIDs.contains(tab.id) { select(tab) }
            guard visibleTabIDs.contains(tab.id) else { return false }
            source = tab
        }
        guard let index = closedPeeks.firstIndex(where: { $0.id == peek.id }) else { return false }
        closedPeeks.remove(at: index)
        openGlance(peek.url, profile: peek.profile, source: source)
        return true
    }

    /// Undo in the page, an editor or a sheet belongs to its responder. The reopening shortcut
    /// in File and History remains available after the user starts another interaction.
    func undoPeekDismissal(in window: NSWindow) -> Bool {
        guard let id = immediatePeekUndoID, let peek = nextClosedPeek, peek.id == id,
              window === nsWindow, window.attachedSheet == nil, commandBar == nil, find == nil,
              window.firstResponder?.undoManager?.canUndo != true, window.undoManager?.canUndo != true else { return false }
        var responder = window.firstResponder as? NSView
        while let view = responder {
            if view is NSText || view is NSTextField || view is WKWebView { return false }
            responder = view.superview
        }
        return reopen(peek)
    }

    func closeGlance() {
        immediatePeekUndoID = nil
        for glance in [glance, parkedGlance].compactMap({ $0 }) {
            clearGlanceReloadPreferences(glance)
            cancelPrompts(for: glance.id)
            glance.close()
        }
        self.glance = nil
        parkedGlance = nil
    }

    func closeGlanceIfSource(_ tabID: UUID) {
        closedPeeks.removeAll { $0.sourceID == tabID }
        if glance?.sourceTabID == tabID || parkedGlance?.sourceTabID == tabID { closeGlance() }
    }

    func followGlance() {
        let visible = Set(visibleTabIDs)
        if let current = glance, let source = current.sourceTabID, !visible.contains(source) {
            if UserDefaults.standard.bool(forKey: "ark.glance.staysWithTab"), !current.screenCaptureGranted {
                current.setVisible(false)
                parkedGlance = current
                glance = nil
            } else { closeGlance() }
        }
        if let parked = parkedGlance, let source = parked.sourceTabID, visible.contains(source) {
            parkedGlance = nil
            glance = parked
            parked.setVisible(true)
        }
    }

    /// Keeps the live document when the destination uses the same website profile and engine.
    func expandGlance() {
        guard let glance else { return }
        guard let url = glance.url else { return closeGlance() }
        clearGlanceReloadPreferences(glance)
        cancelPrompts(for: glance.id)
        self.glance = nil
        newTab(url: url, isPrivate: glance.isPrivate, source: .link, promoting: glance)
    }

    var canExpandGlanceInSplit: Bool {
        guard let glance, let url = glance.url, Self.canPreviewLink(url), canAddSplitPane else { return false }
        return glance.profile == library.browsingProfile(in: currentSpace)
    }

    func expandGlanceInSplit() {
        guard canExpandGlanceInSplit, let glance, let url = glance.url else { return }
        clearGlanceReloadPreferences(glance)
        cancelPrompts(for: glance.id)
        let addingPane = activeSplit != nil
        // Release the overlay's host as the pane takes over the same view.
        var transition = Transaction(animation: nil)
        transition.disablesAnimations = true
        withTransaction(transition) {
            self.glance = nil
            glance.page.view.removeFromSuperview()
            let tab = newTab(url: url, in: currentSpace, source: .link, select: false, promoting: glance)
            // The URL of a still-loading preview may not have reached the new tab yet.
            if tab.url == nil { tab.url = url }
            if addingPane { addToSplit(tab) } else { splitWith(tab) }
            focusSplitPane(tab)
        }
    }

    private func clearGlanceReloadPreferences(_ glance: GlanceSession) {
        let prefix = "\(glance.id.uuidString):"
        library.privateReloadWithoutCacheSites = library.privateReloadWithoutCacheSites.filter { !$0.hasPrefix(prefix) }
    }
}

struct PreviewLinkButton: View {
    @Environment(Browser.self) private var browser
    let url: URL
    var tab: BrowserTab? = nil

    var body: some View {
        if Browser.canPreviewLink(url) {
            Button("Preview Link", systemImage: "rectangle.inset.filled") { browser.previewLink(url, from: tab) }
        }
    }
}

struct GlanceOverlay: View {
    @Environment(Browser.self) private var browser
    let glance: GlanceSession
    @State private var monitor: Any?

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .contentShape(.rect)
                .onTapGesture { browser.dismissGlance() }
            GeometryReader { geometry in
                let inset = min(110, max(54, geometry.size.width * 0.09))
                ZStack(alignment: .topTrailing) {
                    card
                        .padding(.horizontal, inset)
                        .padding(.vertical, 12)
                    VStack(spacing: 10) {
                        action("Close", symbol: "xmark", shortcut: Shortcuts.shared.display(.exitContext), perform: browser.dismissGlance)
                        action("Open as a Tab", symbol: "arrow.up.left.and.arrow.down.right", shortcut: Shortcuts.shared.display(.keepPreview) ?? (Shortcuts.shared.isAvailable(KeyCombo("return")) ? "⌘Return" : nil), perform: browser.expandGlance)
                        if browser.canExpandGlanceInSplit {
                            action("Open in Split View", symbol: "rectangle.split.2x1", shortcut: Shortcuts.shared.isAvailable(KeyCombo("return", [.option, .command])) ? "⌥⌘Return" : nil, perform: browser.expandGlanceInSplit)
                        }
                    }
                    .padding(.top, 19)
                    .padding(.trailing, inset - 46)
                }
            }
        }
        // The dimming stays inside the page card's rounded corners.
        .clipShape(.rect(cornerRadius: PageCard.radius, style: .continuous))
        .onAppear(perform: watchKeys)
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    private var card: some View {
        VStack(spacing: 0) {
            header
            PageHost(view: glance.page.view, focusesPage: true, shouldHost: { browser.glance === glance })
                .overlay(alignment: .top) {
                    // The same hairline as a tab's, under the header.
                    ProgressLine(isLoading: glance.page.state.isLoading, progress: glance.page.state.progress)
                }
        }
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
                .shadow(color: .black.opacity(0.3), radius: 24, y: 10)
        }
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.08)))
    }

    private func action(_ title: String, symbol: String, shortcut: String?, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Color(white: 0.10), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .chromeHint(title, shortcut: shortcut)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button { glance.page.goBack() } label: { Image(systemName: "chevron.left") }
                .disabled(!glance.page.state.canGoBack)
                .chromeHint("Back")
            Button { glance.page.goForward() } label: { Image(systemName: "chevron.right") }
                .disabled(!glance.page.state.canGoForward)
                .chromeHint("Forward")
            if let url = glance.url { FaviconView(url: url, size: 14) }
            VStack(alignment: .leading, spacing: 0) {
                Text(glance.page.state.title.isEmpty ? "Loading…" : glance.page.state.title)
                    .font(.callout.weight(.medium)).lineLimit(1)
                if let host = glance.url?.host() {
                    Text(host).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(PanelFill())
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }

    /// Only the preview in the event's own window handles these shortcuts.
    private func watchKeys() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled = MainActor.assumeIsolated {
                guard let window = browser.nsWindow, event.window === window, window.attachedSheet == nil,
                      browser.glance != nil else { return false }
                let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
                if Shortcuts.shared.matches(.keepPreview, event) {
                    if !event.isARepeat { browser.expandGlance() }
                } else if Shortcuts.shared.target(for: event, in: browser.shownSpaces) != nil {
                    // The owning window handles configured actions; Peek must not consume them.
                    return false
                } else if flags == .command, event.keyCode == 36 {
                    browser.expandGlance()
                } else if flags == [.command, .option], event.keyCode == 36, browser.canExpandGlanceInSplit {
                    browser.expandGlanceInSplit()
                } else {
                    return false
                }
                return true
            }
            return handled ? nil : event
        }
    }
}

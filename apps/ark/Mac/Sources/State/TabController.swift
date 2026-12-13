import AppKit
import Observation
import Network
import Security
import BrowserCore
import BrowserEngine
import Suggest
import WebKit
import WebKitEngine

@MainActor
private final class DNSNetworkMonitor {
    static let shared = DNSNetworkMonitor()
    private final class WeakController {
        weak var value: TabController?
        init(_ value: TabController) { self.value = value }
    }
    private let monitor = NWPathMonitor()
    private var controllers: [WeakController] = []
    private var lastPath: String?

    private init() {
        monitor.pathUpdateHandler = { path in
            let satisfied = path.status == .satisfied
            // Available interfaces may not change when the active route switches.
            let active = path.availableInterfaces.filter { path.usesInterfaceType($0.type) }
                .map(\.name).sorted().joined(separator: ",")
            let shape = "\(satisfied)|\(active)|\(path.isExpensive)|\(path.isConstrained)"
            Task { @MainActor in DNSNetworkMonitor.shared.pathChanged(shape, satisfied: satisfied) }
        }
        monitor.start(queue: .global(qos: .utility))
    }

    func watch(_ controller: TabController) {
        controllers.removeAll { $0.value == nil }
        if !controllers.contains(where: { $0.value === controller }) { controllers.append(WeakController(controller)) }
    }

    private func pathChanged(_ shape: String, satisfied: Bool) {
        defer { lastPath = shape }
        guard let lastPath, lastPath != shape, satisfied else { return }
        controllers.removeAll { $0.value == nil }
        for controller in controllers { controller.value?.dnsNetworkChanged() }
    }
}

/// Ties one tab to its live page: mirrors the page's state onto the tab, and answers the page's
/// questions for the browser.
@MainActor
final class TabController: EnginePageDelegate {
    let tab: BrowserTab
    /// The engine the page runs on (`EngineInfo.id`): WebKit, or Chromium for a call tab.
    let engineID: String
    /// This page was created with an extension's WebKit configuration, including before it commits.
    let usesExtensionConfiguration: Bool
    private(set) var page: (any EnginePage)!
    private weak var library: Library?
    weak var linkPreview: LinkPreviewWindow?
    /// Only pages created by a website may close their own ordinary tab.
    var isPageOpenedPopup = false
    /// The window showing this tab, if any.
    private var window: Browser? { library?.window(showing: tab) }
    /// How the next finished load should count in history.
    private var pendingSource: Frecency.VisitSource?
    private var typedRedirectSource: (url: URL, at: Date, started: Bool)?
    private var pendingGitHubPull: GitHubPullCreation?
    private var guessedAddressHost: String?
    private var dnsRequest: (url: URL, method: String, form: Bool, hasBody: Bool)?
    private var dnsRetryURL: URL?
    private var dnsRetryCount = 0
    private var dnsRetryTask: Task<Void, Never>?
    private var dnsLastError: NSError?
    private var dnsRetryStarting = false
    private var dnsScheduledGeneration: UInt?
    private(set) var navigationGeneration: UInt = 0
    /// The largest inner scrolling surface captured when the WebView was unloaded.
    private var pendingInnerScrollRestore: String?
    private var canCaptureInnerScroll = true
    /// The page's process died while it was out of sight. Reload when it's shown again.
    private var needsRecovery = false
    private var lastTermination: Date?
    private var askingApps: Set<String> = []
    private var declinedApps: Set<String> = []
    private struct SubmittedPassword {
        let id: UUID
        let host: String
        let scheme: String
        let username: String
        let password: String
        let at: Date
    }
    private var submittedPassword: SubmittedPassword?
    private struct SignInName {
        let id: UUID
        let host: String
        let scheme: String
        let username: String
        let at: Date
    }
    private var signInName: SignInName?
    private var approvedDocumentPiP: (width: Double, height: Double, automatic: Bool)?
    private var rejectDocumentPiPPopup = false
    private var documentPiPPanel: CallDocumentPanel?
    private var documentPiPAutoGrant: TimeInterval?
    private var documentPiPPanelAutomatic = false
    var hasAutomaticDocumentPiP: Bool { documentPiPAutoGrant != nil || (documentPiPPanel != nil && documentPiPPanelAutomatic) }

    init(tab: BrowserTab, library: Library, engineID: String? = nil, usesExtensionConfiguration: Bool = false,
         makePage: (TabController) -> any EnginePage) {
        self.tab = tab
        self.engineID = engineID ?? library.engine.info.id
        self.usesExtensionConfiguration = usesExtensionConfiguration
        self.library = library
        page = makePage(self)
        page.delegate = self
        if tab.isAudioMuted, !setAudioMuted(true) { tab.isAudioMuted = false }
        refreshZoom(for: tab.url)
        mirror()
    }

    /// Copies the page's live state onto the tab whenever it changes.
    private func mirror() {
        guard let page else { return }
        withObservationTracking {
            let s = page.state
            _ = (s.url, s.title, s.progress, s.isLoading, s.canGoBack, s.canGoForward, s.isSecure, s.camera, s.microphone, s.isPlayingAudio, s.isBackgroundPlaybackPaused)
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.sync()
                self?.mirror()
            }
        }
        sync()
    }

    private var finishedHistoryURL: URL?

    private func sync() {
        guard let s = page?.state else { return }
        if let url = s.url, tab.url != url { tab.url = url }
        if !s.title.isEmpty, tab.title != s.title {
            tab.title = s.title
            if let url = s.url, url == finishedHistoryURL, !tab.isPrivate, let library,
               library.space(containing: tab)?.isPrivate == false {
                let profile = (page.view as? WKWebView)?.configuration.websiteDataStore.identifier
                let history = library.profileHistory.store(for: profile)
                let title = s.title
                Task { await history.updateTitle(url: url, title: title) }
            }
        }
        // Only real changes, so views watching the tab don't redraw for nothing.
        if tab.estimatedProgress != s.progress { tab.estimatedProgress = s.progress }
        if tab.isLoading != s.isLoading { tab.isLoading = s.isLoading }
        if tab.canGoBack != s.canGoBack { tab.canGoBack = s.canGoBack }
        if tab.canGoForward != s.canGoForward { tab.canGoForward = s.canGoForward }
        if tab.isBackgroundPlaybackPaused != s.isBackgroundPlaybackPaused { tab.isBackgroundPlaybackPaused = s.isBackgroundPlaybackPaused }
        if tab.isPlayingAudio != s.isPlayingAudio { tab.isPlayingAudio = s.isPlayingAudio }
        let call = s.camera == .off && s.microphone == .off ? nil : TabCall(camera: s.camera == .on, microphone: s.microphone == .on)
        if tab.call != call { tab.call = call }
    }

    /// WebKit has no public per-page output mute. Preserve its other mute bits
    /// so this control never changes camera or microphone capture.
    var canMuteAudio: Bool {
        guard let web = page?.view as? WKWebView else { return false }
        return web.responds(to: NSSelectorFromString("_mediaMutedState"))
            && web.responds(to: NSSelectorFromString("_setPageMuted:"))
    }

    @discardableResult
    func setAudioMuted(_ muted: Bool) -> Bool {
        guard canMuteAudio, let web = page?.view as? WKWebView else { return false }
        let readSelector = NSSelectorFromString("_mediaMutedState")
        let writeSelector = NSSelectorFromString("_setPageMuted:")
        typealias Read = @convention(c) (AnyObject, Selector) -> UInt
        typealias Write = @convention(c) (AnyObject, Selector, UInt) -> Void
        let state = unsafeBitCast(web.method(for: readSelector), to: Read.self)(web, readSelector)
        unsafeBitCast(web.method(for: writeSelector), to: Write.self)(web, writeSelector, muted ? state | 1 : state & ~UInt(1))
        tab.isAudioMuted = muted
        return true
    }

    func load(_ url: URL, source: Frecency.VisitSource, rememberTypedAddress: Bool = false, guessedAddress: Bool = false) {
        clearDNSRetry()
        dnsRequest = nil
        pendingGitHubPull = nil
        navigationGeneration &+= 1
        typedRedirectSource = nil
        if linkPreview == nil, let library, library.needsEngineSwap(self, to: url) {
            library.swapEngine(of: tab, to: url, source: source, rememberTypedAddress: rememberTypedAddress, guessedAddress: guessedAddress)
            return
        }
        pendingInnerScrollRestore = nil
        library?.discardSleepingScrollState(for: tab.id)
        pendingSource = source
        tab.loadError = nil
        page.load(url)
        guessedAddressHost = nil
        if rememberTypedAddress { self.rememberTypedAddress(url, guessed: guessedAddress) }
    }

    func rememberTypedAddress(_ url: URL, guessed: Bool = false) {
        guessedAddressHost = guessed ? url.host()?.lowercased() : nil
        guard !tab.isPrivate, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host() != nil, url.user == nil, url.password == nil else { return }
        typedRedirectSource = (library?.cleanedNavigationURL(url, isPrivate: tab.isPrivate) ?? url, .now, false)
    }

    func stopLoading() {
        clearDNSRetry()
        navigationGeneration &+= 1
        typedRedirectSource = nil
        page.stopLoading()
    }

    /// A closed or replaced page must not retain a pending retry or its status message.
    func cancelPendingDNSRetry() {
        clearDNSRetry()
    }

    func registerPromotedPage(url: URL, source: Frecency.VisitSource) {
        pendingSource = source
        self.page(page, didCommit: url)
        self.page(page, didFinish: url, title: page.state.title)
    }

    func freeze() {
        if let state = page?.sessionState() {
            tab.interactionState = state
            tab.websiteSessionProfileID = (page.view as? WKWebView)?.configuration.websiteDataStore.identifier
        }
    }

    func captureInnerScroll() async -> String? {
        guard canCaptureInnerScroll, !tab.isPrivate, let page,
              let position = try? await page.evaluate(Self.captureInnerScroll, inWorld: "page") as? String,
              position.utf8.count <= 16 * 1024 else { return nil }
        return position
    }

    func discardInnerScrollState() {
        canCaptureInnerScroll = false
        pendingInnerScrollRestore = nil
    }

    func restoreInnerScroll(_ position: String) {
        pendingInnerScrollRestore = position
    }

    private static let captureInnerScroll = #"""
        return (() => {
          try {
            const viewport = innerWidth * innerHeight;
            let best = null, area = 0, visited = 0;
            const walk = document.createTreeWalker(document.body || document.documentElement, NodeFilter.SHOW_ELEMENT);
            for (let el = walk.currentNode; el && visited++ < 60000; el = walk.nextNode()) {
              if (el === document.body || el === document.documentElement || !(el.scrollTop || el.scrollLeft)) continue;
              const next = el.clientWidth * el.clientHeight;
              if (next > area) { best = el; area = next; }
            }
            if (!best || area < viewport / 4) return null;
            const step = (el) => {
              let index = 1;
              for (let sibling = el.previousElementSibling; sibling; sibling = sibling.previousElementSibling)
                if (sibling.tagName === el.tagName) index++;
              return el.tagName.toLowerCase() + ':nth-of-type(' + index + ')';
            };
            const path = [];
            let el = best;
            for (; el && el !== document.documentElement; el = el.parentElement) {
              if (el.id && document.querySelectorAll('#' + CSS.escape(el.id)).length === 1) {
                path.unshift('#' + CSS.escape(el.id)); break;
              }
              path.unshift(step(el));
            }
            if (!el || el === document.documentElement) path.unshift('html');
            const classes = [...best.classList].map((name) => '.' + CSS.escape(name)).join('');
            const like = classes ? best.tagName.toLowerCase() + classes : '';
            return JSON.stringify([location.href, path.join(' > '), like, best.scrollTop, best.scrollLeft]);
          } catch (_) { return null; }
        })()
        """#

    private static func restoreInnerScroll(_ position: String) -> String {
        """
        (() => {
          try {
            const saved = \(position);
            const [href, path, like, top, left] = saved;
            if (location.href !== href) return;
            let done = false, placed = null, timer = 0, stableSince = 0;
            const events = ['wheel', 'keydown', 'mousedown', 'pointerdown', 'touchstart'];
            const stop = () => { done = true; clearInterval(timer); for (const type of events) removeEventListener(type, person, true); };
            const person = (event) => { if (event.isTrusted) stop(); };
            for (const type of events) addEventListener(type, person, true);
            const find = () => {
              try { const element = document.querySelector(path); if (element) return element; } catch (_) {}
              if (like) { try { const matches = document.querySelectorAll(like); if (matches.length === 1) return matches[0]; } catch (_) {} }
              return null;
            };
            const until = Date.now() + 8000;
            const look = () => {
              if (done) return;
              if (Date.now() > until || location.href !== href) return stop();
              const element = find();
              if (!element) return;
              const current = [element.scrollTop, element.scrollLeft];
              if (placed && (current[0] !== placed[0] || current[1] !== placed[1]) && (current[0] || current[1])) return stop();
              if (element.scrollHeight - element.clientHeight < top || element.scrollWidth - element.clientWidth < left) return;
              element.scrollTop = top; element.scrollLeft = left;
              placed = [element.scrollTop, element.scrollLeft];
              if (placed[0] === top && placed[1] === left) {
                if (!stableSince) stableSince = Date.now();
                else if (Date.now() - stableSince > 1500) stop();
              }
            };
            timer = setInterval(look, 100);
            addEventListener('DOMContentLoaded', look);
          } catch (_) {}
        })()
        """
    }

    func recoverIfNeeded() {
        guard needsRecovery else { return }
        needsRecovery = false
        page.reload()
    }

    // MARK: Zoom

    /// Zooms the page and keeps the tab's copy in step, so the address bar's badge updates straight away.
    private func setZoom(_ z: Double) {
        page.zoom = z
        if tab.pageZoom != z { tab.pageZoom = z }
    }

    private var zoomPreference = PageZoom()

    func refreshZoom(for url: URL?) {
        let factor = zoomPreference.resolve(for: url)
        if abs(page.zoom - factor) > 0.001 || tab.pageZoom != factor { setZoom(factor) }
    }

    func zoom(by direction: Int) {
        let next = zoomPreference.change(page.zoom, direction: direction, url: tab.url, isPrivate: tab.isPrivate)
        setZoom(next)
        window?.showToast(direction == 0 ? PageZoom.resetTitle : "Zoom \(Int((next * 100).rounded()))%")
    }

    // MARK: EnginePageDelegate

    func pageDidStartNavigation(_ page: any EnginePage) {
        PasswordOffer.shared.dismiss(for: page)
        ContactOffer.shared.dismiss(for: page)
        PointerLock.shared.lost(from: page)
        closeDocumentPiP()
        navigationGeneration &+= 1
        if dnsRetryStarting {
            dnsRetryStarting = false
            tab.loadError = nil
        }
        guard let typed = typedRedirectSource else { return }
        typedRedirectSource = typed.started ? nil : (typed.url, typed.at, true)
    }

    func page(_ page: any EnginePage, didFocusSignInField rect: CGRect, frameID: String?, usernameOnly: Bool) {
        guard let browser = window, browser.currentTab === tab, !tab.isPrivate,
              !browser.currentSpace.isPrivate else { return }
        PasswordOffer.shared.show(for: browser, tab: tab, page: page, rect: rect, frameID: frameID, usernameOnly: usernameOnly)
    }

    func page(_ page: any EnginePage, didFocusContactField rect: CGRect) {
        guard let browser = window, browser.currentTab === tab, !tab.isPrivate,
              !browser.currentSpace.isPrivate else { return }
        ContactOffer.shared.show(for: browser, tab: tab, page: page, rect: rect)
    }

    func pageRequestsPointerLock(_ page: any EnginePage, recentInteraction: Bool) -> Bool {
        guard self.page === page, recentInteraction, NSApp.isActive, let library, !library.agents.isInAgentSpace(tab),
              let browser = window, browser.currentTab === tab,
              let view = page.view as? WKWebView, view.window?.isKeyWindow == true else { return false }
        PointerLock.shared.granted(to: page, view: view)
        return true
    }

    func pageDidLosePointerLock(_ page: any EnginePage) { PointerLock.shared.lost(from: page) }

    func page(_ page: any EnginePage, didSubmitUsername username: String, origin: URL) {
        guard self.page === page, !tab.isPrivate, library?.space(containing: tab)?.isPrivate != true,
              !((library?.agents.isInAgentSpace(tab)) ?? true), let host = origin.host()?.lowercased(),
              !PasswordSavePolicy.isBlocked(host),
              let scheme = origin.scheme?.lowercased(), ["http", "https"].contains(scheme),
              origin.port == nil || (scheme == "https" && origin.port == 443) || (scheme == "http" && origin.port == 80) else { return }
        let id = UUID()
        signInName = SignInName(id: id, host: host, scheme: scheme, username: username, at: .now)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(300))
            guard let self, self.signInName?.id == id else { return }
            self.signInName = nil
        }
    }

    func page(_ page: any EnginePage, didSubmitPassword username: String, password: String, origin: URL) {
        guard self.page === page, !tab.isPrivate, library?.space(containing: tab)?.isPrivate != true,
              !((library?.agents.isInAgentSpace(tab)) ?? true),
              let host = origin.host()?.lowercased(), let scheme = origin.scheme?.lowercased(),
              !PasswordSavePolicy.isBlocked(host),
              ["http", "https"].contains(scheme), origin.port == nil || (scheme == "https" && origin.port == 443) || (scheme == "http" && origin.port == 80)
        else { return }
        let prior = signInName
        let canUsePrior = prior.map { PasswordSite.sameSite($0.host, host) && Date().timeIntervalSince($0.at) < 300
            && ($0.scheme == scheme || ($0.scheme == "http" && scheme == "https")) } ?? false
        let name = username.isEmpty && canUsePrior ? (prior?.username ?? "") : username
        signInName = nil
        let id = UUID()
        submittedPassword = SubmittedPassword(id: id, host: host, scheme: scheme, username: name, password: password, at: .now)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard let self, self.submittedPassword?.id == id else { return }
            self.submittedPassword = nil
        }
    }

    func pagePasswordFormSettled(_ page: any EnginePage) { considerSavingPassword(on: page) }

    func discardPendingSignIn() {
        submittedPassword = nil
        signInName = nil
    }

    private func considerSavingPassword(on page: any EnginePage) {
        guard let pending = submittedPassword else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard let self, self.submittedPassword?.id == pending.id, Date().timeIntervalSince(pending.at) < 45,
                  self.page === page, !self.tab.isPrivate,
                  !PasswordSavePolicy.isBlocked(pending.host),
                  self.library?.space(containing: self.tab)?.isPrivate != true,
                  (self.library?.engine as? WebKitEngine)?.passwordCaptureEffective != false,
                  let browser = self.window, browser.currentTab === self.tab, let window = browser.nsWindow,
                  window.attachedSheet == nil, let web = page.view as? WKWebView, !web.isLoading else { return }
            let script = """
            return Array.from(document.querySelectorAll('input[type="password"]')).some(e =>
              !e.disabled && e.getClientRects().length && (!e.checkVisibility || e.checkVisibility({opacityProperty:true, visibilityProperty:true})));
            """
            guard let stillPresent = try? await page.evaluate(script, inWorld: "ark.password-capture"),
                  let stillPresent = stillPresent as? Bool, !stillPresent,
                  self.submittedPassword?.id == pending.id, self.page === page,
                  browser.currentTab === self.tab, !self.tab.isPrivate,
                  !browser.currentSpace.isPrivate, window.attachedSheet == nil,
                  (self.library?.engine as? WebKitEngine)?.passwordCaptureEffective != false else { return }
            self.submittedPassword = nil
            let entry = PasswordVault.Entry(host: pending.host, account: pending.username)
            if PasswordVault.matchesWithoutPrompt(entry, password: pending.password),
               (pending.scheme == "http") == PasswordVault.permitsHTTP(entry) { return }
            let pageURL = web.url
            let alert = NSAlert()
            alert.messageText = "Save password for \(pending.host)?"
            let account = pending.username.isEmpty ? "No account name" : pending.username
            alert.informativeText = "Account: \(account). An existing Ark password for this account will be updated."
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Not Now")
            alert.addButton(withTitle: "Never for This Site")
            alert.beginSheetModal(for: window) { [weak self, weak browser, weak web] response in
                guard let self, let browser, let web,
                      Date().timeIntervalSince(pending.at) < 45,
                      self.page === page, browser.currentTab === self.tab, !self.tab.isPrivate,
                      !browser.currentSpace.isPrivate, web.url == pageURL,
                      (self.library?.engine as? WebKitEngine)?.passwordCaptureEffective != false else { return }
                if response == .alertThirdButtonReturn {
                    PasswordSavePolicy.block(pending.host)
                    browser.showToast("Ark won’t offer to save passwords for \(pending.host)")
                    return
                }
                guard response == .alertFirstButtonReturn, !PasswordSavePolicy.isBlocked(pending.host) else { return }
                let status = PasswordVault.save(entry, password: pending.password, scheme: pending.scheme)
                browser.showToast(status == errSecSuccess ? "Password saved" : "Could not save the password")
            }
            let submittedAt = pending.at
            Task { @MainActor [weak alert, weak window] in
                let remaining = max(0, 45 - Date().timeIntervalSince(submittedAt))
                try? await Task.sleep(for: .seconds(remaining))
                guard let alert, let window, alert.window.sheetParent === window else { return }
                window.endSheet(alert.window, returnCode: .alertSecondButtonReturn)
            }
        }
    }

    func linkWindowHandler(for page: any EnginePage, kind: LinkWindowKind) -> ((URL) -> Void)? {
        guard page === self.page, let library,
              linkPreview != nil || window != nil,
              let space = linkPreview?.destinationSpace ?? library.space(containing: tab) else { return nil }
        if let parent = linkPreview, parent.profile != library.browsingProfile(in: space) { return nil }
        return library.linkWindowHandler(kind, in: space, from: linkPreview)
    }

    func page(_ page: any EnginePage, decide request: NavigationRequest) async -> NavigationDecision {
        guard let library else { return .allow }
        if request.wantsPrivate {
            guard linkPreview != nil || window?.isShowing(tab.id) == true,
                  ["http", "https"].contains(request.url.scheme?.lowercased() ?? "") else { return .cancel }
            library.openWindow(.privateTab(request.url))
            return .cancel
        }
        if request.wantsGlance {
            if let linkPreview {
                library.showLinkPreview(request.url, from: linkPreview)
                return .cancel
            }
            guard let window else { return .allow }
            window.openGlance(request.url, profile: library.browsingProfile(for: tab), source: tab)
            return .cancel
        }
        if request.wantsSplit {
            return openLinkInSplit(request.url) ? .cancel : .allow
        }
        if request.wantsNewTab {
            if let linkPreview, LinkPreviewWindow.supports(request.url) {
                library.showLinkPreview(request.url, from: linkPreview)
                return .cancel
            }
            library.openInNewTab(request.url, from: tab, foreground: request.wantsForeground)
            return .cancel
        }
        if request.isMainFrame {
            if pendingGitHubPull?.acceptsRedirect(request) != true {
                pendingGitHubPull = nil
            }
            let form: Bool
            switch request.kind {
            case .formSubmit:
                if request.method == "POST", !tab.isPrivate, linkPreview == nil, request.url.host()?.lowercased() == "github.com",
                   !library.agents.isInAgentSpace(tab), let space = library.space(containing: tab) {
                    pendingGitHubPull = GitHubPullCreation(request: request, in: space)
                }
                clearDNSRetry()
                form = true
            case .link, .backForward, .reload:
                clearDNSRetry()
                guessedAddressHost = nil
                form = false
            case .other:
                form = dnsRequest?.form ?? false
            }
            dnsRequest = (request.url, request.method.uppercased(), form, request.hasBody)
        }
        // A new user-initiated navigation supersedes a pending typed address. Redirects arrive
        // as `.other`, so retain the source for that navigation chain.
        if request.isMainFrame {
            switch request.kind {
            case .link, .formSubmit, .backForward, .reload:
                navigationGeneration &+= 1
                typedRedirectSource = nil
            case .other: break
            }
        }
        let scheme = request.url.scheme?.lowercased() ?? ""
        guard ["http", "https", "about", "blob", "data", "file", "javascript", "webkit-extension"].contains(scheme) else {
            // mailto:, zoommtg:, App Store links and the like belong to other apps. Ark asks first (as
            // Chrome does), so a page can't throw you into an app: Zoom's join page fires zoommtg: on its
            // own, and saying no keeps its "join from your browser" option. Email links just open.
            Task { await openInApp(request) }
            return .cancel
        }
        if linkPreview == nil, let window,
           let action = pinnedLinkAction(for: request, currentURL: page.state.url ?? tab.url) {
            switch action {
            case .stayInPin:
                break
            case .today:
                window.newTab(url: request.url, source: .link)
                return .cancel
            case .glance:
                window.openGlance(request.url, profile: library.browsingProfile(for: tab), source: tab)
                return .cancel
            }
        }
        // A call site (or leaving one) moves the tab to the engine it runs on.
        if linkPreview == nil, request.isMainFrame, request.method == "GET", library.needsEngineSwap(self, to: request.url) {
            library.swapEngine(of: tab, to: request.url)
            return .cancel
        }
        if request.isMainFrame, request.method == "GET", let clean = library.cleanedNavigationURL(request.url, isPrivate: tab.isPrivate) {
            return .redirect(clean)
        }
        return .allow
    }

    private func openLinkInSplit(_ url: URL) -> Bool {
        guard linkPreview == nil, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let window, window.isShowing(tab.id),
              window.canSplitPane(tab, on: .sideBySide) || window.canSplitPane(tab, on: .stacked) else { return false }
        window.focusSplitPane(tab)
        let opened = window.newTab(url: url, in: window.currentSpace, source: .link, select: false)
        if window.activeSplit == nil { window.splitWith(opened) } else { window.addToSplit(opened) }
        return true
    }

    /// Search-inspired pin-link behavior. Only plain main-frame HTTP(S) clicks qualify; redirects,
    /// forms, modified clicks, same-document fragments, and common authentication routes stay put.
    private func pinnedLinkAction(for request: NavigationRequest, currentURL: URL?) -> PinnedLinkAction? {
        let action = Preferences.pinnedLinkAction
        guard action != .stayInPin, tab.isPinned || (action == .glance && tab.favoriteID != nil), request.kind == .link,
              request.isMainFrame, request.sourceIsMainFrame, request.method == "GET", !request.hasBody, !request.wantsNewTab, !request.hasModifiers,
              let scheme = request.url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = request.url.host()?.lowercased() else { return nil }
        if action == .glance {
            guard let currentHost = currentURL?.host()?.lowercased(), currentHost != host else { return nil }
        }
        if let currentURL,
           var current = URLComponents(url: currentURL, resolvingAgainstBaseURL: false),
           var target = URLComponents(url: request.url, resolvingAgainstBaseURL: false) {
            current.fragment = nil
            target.fragment = nil
            if current.url == target.url { return nil }
        }
        let authentication = ["login", "log-in", "log_in", "logon", "signin", "sign-in", "sign_in", "signon",
                             "logout", "log-out", "signout", "sign-out", "auth", "oauth", "oauth2", "sso", "saml", "authorize"]
        let firstHostPart = host.split(separator: ".").first.map(String.init) ?? ""
        if authentication.contains(firstHostPart) || ["accounts", "account", "id", "idp"].contains(firstHostPart) { return nil }
        let pathParts = request.url.path.lowercased().split(separator: "/").map(String.init)
        let isAuthenticationPath = pathParts.contains { part in
            authentication.contains(part) || authentication.contains { part.hasPrefix($0 + ".") }
        }
        return isAuthenticationPath ? nil : action
    }

    /// Hands a link to the app that opens it, asking first, as Safari and Chrome do: a page could
    /// otherwise launch Zoom, FaceTime or the App Store by itself. Always Open and Don't Open are
    /// kept per site and link scheme. A frame inside the page may ask after a link click or a
    /// recent trusted interaction authorized by the engine. Email links open straight away.
    private func openInApp(_ request: NavigationRequest) async {
        let url = request.url
        let scheme = url.scheme?.lowercased() ?? ""
        guard request.sourceIsMainFrame || request.kind == .link || request.permitsFrameHandoff else { return }
        if scheme == "mailto" {
            if request.kind == .link, let compose = Webmail.composeURL(for: url), let window {
                window.newTab(url: compose, source: .link)
            } else {
                MailLinkHandler.openInMailApp(url)
            }
            return
        }
        guard let appURL = NSWorkspace.shared.urlForApplication(toOpen: url) else {
            window?.showToast("No app on this Mac opens \(scheme): links")
            return
        }
        // Contact links clicked by the user can open directly; script-driven calls and messages
        // use the site's normal permission prompt instead.
        let clickedContact = ["tel", "facetime", "facetime-audio", "sms"].contains(scheme) && request.kind == .link
        guard !clickedContact, let host = page.state.url?.host() ?? tab.url?.host(), let library else {
            NSWorkspace.shared.open(url)
            return
        }
        switch Self.openAppAnswer(library.sitePermissions(for: host, isPrivate: tab.isPrivate), scheme: scheme) {
        case true?:
            NSWorkspace.shared.open(url)
            return
        case false?:
            if request.kind == .link {
                let app = FileManager.default.displayName(atPath: appURL.path).replacingOccurrences(of: ".app", with: "")
                window?.showToast("\(host) can't open \(app)", actions: [
                    ToastAction(title: "Ask Again") { [weak library] in
                        if let library { Self.setOpenAppAnswer(nil, in: library, host: host, scheme: scheme, isPrivate: self.tab.isPrivate) }
                    }
                ])
            }
            return
        case nil:
            break
        }
        let declineKey = host + " " + scheme
        if request.kind != .link, declinedApps.contains(declineKey) { return }
        guard !askingApps.contains(declineKey) else { return }
        guard let window else { return }
        let app = FileManager.default.displayName(atPath: appURL.path).replacingOccurrences(of: ".app", with: "")
        askingApps.insert(declineKey)
        defer { askingApps.remove(declineKey) }
        let answer = await window.ask(.openApp(app: app, appURL: appURL, host: host), from: tab)
        guard window.currentTab?.id == tab.id else { return }
        if answer == Prompt.alwaysOpen {
            Self.setOpenAppAnswer(true, in: library, host: host, scheme: scheme, isPrivate: tab.isPrivate)
            NSWorkspace.shared.open(url)
        } else if answer == Prompt.neverOpen {
            Self.setOpenAppAnswer(false, in: library, host: host, scheme: scheme, isPrivate: tab.isPrivate)
        } else if answer == .ok {
            NSWorkspace.shared.open(url)
        } else if answer == .cancel, request.kind != .link {
            declinedApps.insert(declineKey)
        }
    }

    /// New saved choices distinguish Don't Open from old negative answers, which meant Not Now.
    private static let openAppPrefix = "open:"
    private static let legacyOpenAppPrefix = "app:"

    static func openAppKey(_ scheme: String) -> String { openAppPrefix + scheme }
    private static func legacyOpenAppKey(_ scheme: String) -> String { legacyOpenAppPrefix + scheme }

    static func setOpenAppAnswer(_ answer: Bool?, in library: Library, host: String, scheme: String, isPrivate: Bool) {
        library.setSitePermission(legacyOpenAppKey(scheme), nil, for: host, isPrivate: isPrivate)
        library.setSitePermission(openAppKey(scheme), answer, for: host, isPrivate: isPrivate)
    }

    /// Always Open (true), Don't Open (false), or ask (nil). Legacy saved yeses remain valid.
    static func openAppAnswer(_ saved: [String: Bool], scheme: String) -> Bool? {
        if let answer = saved[openAppKey(scheme)] { return answer }
        return saved[legacyOpenAppKey(scheme)] == true ? true : nil
    }

    static func openAppAnswers(_ saved: [String: Bool]) -> [String: Bool] {
        var answers: [String: Bool] = [:]
        for (key, value) in saved where key.hasPrefix(legacyOpenAppPrefix) && value {
            answers[String(key.dropFirst(legacyOpenAppPrefix.count))] = true
        }
        for (key, value) in saved where key.hasPrefix(openAppPrefix) {
            answers[String(key.dropFirst(openAppPrefix.count))] = value
        }
        return answers
    }

    static func isOpenAppKey(_ key: String) -> Bool {
        key.hasPrefix(openAppPrefix) || key.hasPrefix(legacyOpenAppPrefix)
    }

    static func appName(forScheme scheme: String) -> String {
        guard let url = URL(string: scheme + "://"),
              let appURL = NSWorkspace.shared.urlForApplication(toOpen: url) else { return scheme + ": links" }
        return FileManager.default.displayName(atPath: appURL.path).replacingOccurrences(of: ".app", with: "")
    }

    func page(_ page: any EnginePage, didCommit url: URL?) {
        finishedHistoryURL = nil
        clearDNSRetry()
        guessedAddressHost = nil
        tab.loadError = nil
        library?.windows.forEach { $0.cancelPrompts(for: tab.id) }
        if let position = pendingInnerScrollRestore {
            pendingInnerScrollRestore = nil
            library?.discardSleepingScrollState(for: tab.id)
            Task { _ = try? await page.evaluate(Self.restoreInnerScroll(position), inWorld: "page") }
        }
        refreshZoom(for: url)
        guard let library, !library.agents.isInAgentSpace(tab), let host = SiteStyles.host(of: url),
              let view = page.view as? WKWebView else { return }
        let styles = tab.isPrivate ? library.privateSiteShapes[tab.id] : library.siteStyles
        guard let styles, styles.hasStyle(for: host) else { return }
        Task { await styles.apply(to: view, on: host) }
    }

    func page(_ page: any EnginePage, didFinish url: URL, title: String) {
        if let creation = pendingGitHubPull {
            pendingGitHubPull = nil
            if let library, !tab.isPrivate, !library.agents.isInAgentSpace(tab), let space = library.space(containing: tab) {
                _ = creation.recordResult(url, status: (page as? WebKitPage)?.mainDocumentHTTPStatus, title: title, in: space)
            }
        }
        if let draft = library?.duplicatedDrafts.object(forKey: tab) {
            library?.duplicatedDrafts.removeObject(forKey: tab)
            if let web = page.view as? WKWebView { draft.restore(in: web, at: url) }
        }
        considerSavingPassword(on: page)
        library?.scheduleSave()
        library?.tabMirroringDidChange(tab)
        let typed = typedRedirectSource
        typedRedirectSource = nil
        guard !tab.isPrivate, let library, library.space(containing: tab)?.isPrivate != true else { pendingSource = nil; return }
        let profileID = (page.view as? WKWebView)?.configuration.websiteDataStore.identifier
        let history = library.profileHistory.store(for: profileID)
        finishedHistoryURL = url
        let visitTitle = title.isEmpty && page.state.url == url ? page.state.title : title
        let source = pendingSource ?? .link
        let mayRecordTyped = !library.agents.isInAgentSpace(tab)
        pendingSource = nil
        Task {
            await history.recordVisit(url: url, title: visitTitle, source: source)
            if mayRecordTyped { await library.reportExtensionHistoryVisit(url, profileID: profileID) }
            if mayRecordTyped, let typed, Date().timeIntervalSince(typed.at) < 30,
               typed.url.host()?.lowercased() != url.host()?.lowercased() {
                await history.recordVisit(url: typed.url, title: title, source: .typed)
                await library.reportExtensionHistoryVisit(typed.url, profileID: profileID)
            }
        }
    }

    func page(_ page: any EnginePage, didFailWith error: NSError) {
        pendingGitHubPull = nil
        typedRedirectSource = nil
        let failed = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? page.state.url
        tab.loadError = LoadError(url: failed, error: error)
        scheduleDNSRetry(error, failedURL: failed)
    }

    private func clearDNSRetry() {
        dnsRetryTask?.cancel()
        if let error = dnsLastError, let url = dnsRetryURL, tab.loadError?.url == url,
           tab.loadError?.detail == "Couldn't find this site. Trying again…" {
            tab.loadError = LoadError(url: url, error: error)
        }
        dnsRetryTask = nil
        dnsRetryURL = nil
        dnsRetryCount = 0
        dnsLastError = nil
        dnsRetryStarting = false
        dnsScheduledGeneration = nil
    }

    /// Retry only lookup failures for a plain web GET, never a submitted form.
    private func scheduleDNSRetry(_ error: NSError, failedURL: URL?, immediate: Bool = false) {
        guard error.domain == NSURLErrorDomain,
              [NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed].contains(error.code),
              let url = failedURL, let host = url.host()?.lowercased(),
              host.split(separator: ".", omittingEmptySubsequences: false).filter({ !$0.isEmpty }).count >= 2,
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let request = dnsRequest, request.url == url, request.method == "GET", !request.form, !request.hasBody else {
            clearDNSRetry()
            return
        }
        if dnsRetryURL != url { clearDNSRetry(); dnsRetryURL = url }
        let delays: [UInt64] = [1, 3, 8]
        guard dnsRetryCount < delays.count else { clearDNSRetry(); return }
        let delay: UInt64 = immediate ? 0 : delays[dnsRetryCount]
        let generation = navigationGeneration
        dnsScheduledGeneration = generation
        let guessed = guessedAddressHost == host
        dnsLastError = error
        DNSNetworkMonitor.shared.watch(self)
        dnsRetryTask?.cancel()
        dnsRetryTask = Task { @MainActor [weak self] in
            guard let self, let library = self.library else { return }
            if guessed {
                guard !self.tab.isPrivate else { self.clearDNSRetry(); return }
                let profileID = (self.page.view as? WKWebView)?.configuration.websiteDataStore.identifier
                let history = library.profileHistory.store(for: profileID)
                let visits = await history.recentVisits(forHost: host, limit: 1, includingSubdomains: false)
                guard !Task.isCancelled, self.navigationGeneration == generation else { return }
                guard !visits.isEmpty else { self.clearDNSRetry(); return }
            }
            guard !Task.isCancelled, self.navigationGeneration == generation, self.tab.loadError?.url == url else { return }
            self.tab.loadError = LoadError(url: url, error: error, retrying: true)
            try? await Task.sleep(for: .seconds(delay))
            while !Task.isCancelled, self.navigationGeneration == generation,
                  library.existingController(for: self.tab) === self, !self.dnsIsVisible {
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard !Task.isCancelled, self.navigationGeneration == generation,
                  library.existingController(for: self.tab) === self, self.dnsIsVisible,
                  self.tab.loadError?.url == url else { return }
            self.dnsRetryCount += 1
            self.dnsRetryTask = nil
            self.dnsRetryStarting = true
            self.page.load(url)
        }
    }

    private var dnsIsVisible: Bool {
        guard let window = window?.nsWindow else { return false }
        return window.isVisible && !window.isMiniaturized
    }

    fileprivate func dnsNetworkChanged() {
        guard dnsRetryTask != nil, dnsScheduledGeneration == navigationGeneration, dnsIsVisible,
              let error = dnsLastError, let url = dnsRetryURL, tab.loadError?.url == url else { return }
        scheduleDNSRetry(error, failedURL: url, immediate: true)
    }

    func page(_ page: any EnginePage, trusts certificate: ServerCertificate) -> Bool {
        guard let library else { return false }
        if tab.isPrivate {
            return library.privateCertificateExceptions[certificate.site] == certificate.fingerprint
        }
        return library.settings.certificateExceptions[certificate.site] == certificate.fingerprint
    }

    /// Trust only the exact leaf certificate shown on this error page, then retry its URL.
    func visitAnyway() {
        guard let error = tab.loadError, let fingerprint = error.certificateFingerprint,
              let url = error.url, let host = url.host(), let library else { return }
        let site = ServerCertificate.site(host: host, port: url.port)
        if tab.isPrivate {
            library.privateCertificateExceptions[site] = fingerprint
        } else {
            library.settings.certificateExceptions[site] = fingerprint
        }
        load(url, source: .typed)
    }

    func pageContentProcessDidTerminate(_ page: any EnginePage) {
        guard window != nil else { needsRecovery = true; return }
        // Dying again straight after a reload is the page itself; reloading would loop.
        let diedRecently = lastTermination.map { Date().timeIntervalSince($0) < 10 } ?? false
        lastTermination = .now
        if diedRecently {
            tab.loadError = LoadError(url: tab.url, error: NSError(domain: "Ark", code: 1,
                                                                   userInfo: [NSLocalizedDescriptionKey: "This page keeps crashing."]))
        } else {
            page.reload()
        }
    }

    func page(_ page: any EnginePage, openedPopup popup: any EnginePage, url: URL?) -> (any EnginePageDelegate)? {
        guard let library else { return nil }
        if let linkPreview { return library.showLinkPreview(url, popup: popup, from: linkPreview).controller }
        return library.openPopup(from: tab, page: popup, url: url)
    }

    func beginAutomaticDocumentPiP() {
        guard UserDefaults.standard.bool(forKey: "ark.meetDocumentPiP"), documentPiPPanel == nil,
              documentPiPAutoGrant == nil, tab.call != nil, let library,
              library.window(showing: tab) == nil, let page, let url = page.state.url,
              url.scheme?.lowercased() == "https", url.host()?.lowercased() == "meet.google.com" else { return }
        let grant = ProcessInfo.processInfo.systemUptime
        documentPiPAutoGrant = grant
        CallPiP.refresh()
        Task { [weak self, weak page] in
            guard let page else { return }
            _ = try? await page.evaluate("window.dispatchEvent(new CustomEvent('__arkDocumentPiPEnter'));", inWorld: "page")
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.documentPiPAutoGrant == grant else { return }
            self.documentPiPAutoGrant = nil
            CallPiP.refresh()
        }
    }

    func returnFromAutomaticDocumentPiP() {
        guard hasAutomaticDocumentPiP else { return }
        documentPiPAutoGrant = nil
        if documentPiPPanelAutomatic { documentPiPPanel?.close() }
        CallPiP.refresh()
    }

    func page(_ page: any EnginePage, isolatePopup request: PopupRequest) -> Bool {
        approvedDocumentPiP = nil
        rejectDocumentPiPPopup = false
        guard request.url?.absoluteString == "about:blank#ark-document-pip" else { return false }
        let grant = documentPiPAutoGrant
        documentPiPAutoGrant = nil
        defer { if grant != nil && approvedDocumentPiP == nil { CallPiP.refresh() } }
        // A marked request must never fall through to an ordinary tab if validation fails.
        rejectDocumentPiPPopup = true
        guard UserDefaults.standard.bool(forKey: "ark.meetDocumentPiP"), page === self.page, linkPreview == nil,
              request.sourceIsMainFrame,
              let url = page.state.url, url.scheme?.lowercased() == "https", url.host()?.lowercased() == "meet.google.com",
              let origin = request.sourceOrigin.flatMap(URL.init(string:)), origin.scheme?.lowercased() == "https",
              origin.host()?.lowercased() == "meet.google.com", origin.port == 443 || origin.port == 0 || origin.port == nil else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        let automatic = grant.map { now >= $0 && now - $0 < 2 } == true && tab.call != nil
            && library?.window(showing: tab) == nil
        guard request.hasRecentMainFrameInteraction || automatic else { return false }
        rejectDocumentPiPPopup = false
        approvedDocumentPiP = (request.width ?? 400, request.height ?? 300, automatic)
        return true
    }

    func page(_ page: any EnginePage, openedPopup popup: any EnginePage, request: PopupRequest) -> (any EnginePageDelegate)? {
        if rejectDocumentPiPPopup {
            rejectDocumentPiPPopup = false
            return nil
        }
        guard let approved = approvedDocumentPiP else {
            if request.wantsBackground, linkPreview == nil, let library, window != nil {
                return library.openPopup(from: tab, page: popup, url: request.url, select: false)
            }
            // The menu requests an ordinary GET. Ark creates its pane directly so WebKit
            // cannot handle the same link again as a new tab on the initial popup navigation.
            if request.wantsSplit, let url = request.url, openLinkInSplit(url) { return nil }
            if UserDefaults.standard.bool(forKey: "ark.popups.sizedWindows"),
               request.width != nil || request.height != nil, let library {
                let width = request.width.flatMap { $0.isFinite ? $0 : nil } ?? 480
                let height = request.height.flatMap { $0.isFinite ? $0 : nil } ?? 600
                let size = NSSize(width: width, height: height)
                let sourceSpace = library.space(containing: tab) ?? library.activeWindow?.currentSpace ?? library.regularSpaces[0]
                return library.showLinkPreview(request.url, popup: popup, from: linkPreview,
                                               destination: sourceSpace, requestedSize: size).controller
            }
            return self.page(page, openedPopup: popup, url: request.url)
        }
        approvedDocumentPiP = nil
        rejectDocumentPiPPopup = false
        documentPiPPanel?.close()
        let panel = CallDocumentPanel(page: popup, width: request.width ?? approved.width, height: request.height ?? approved.height)
        documentPiPPanel = panel
        documentPiPPanelAutomatic = approved.automatic
        panel.onClose = { [weak self, weak panel] in
            guard let self, self.documentPiPPanel === panel else { return }
            self.documentPiPPanel = nil
            self.documentPiPPanelAutomatic = false
            CallPiP.refresh()
        }
        panel.show()
        return panel
    }

    func closeDocumentPiP() {
        let hadAutomatic = hasAutomaticDocumentPiP
        documentPiPAutoGrant = nil
        documentPiPPanelAutomatic = false
        approvedDocumentPiP = nil
        documentPiPPanel?.close()
        documentPiPPanel = nil
        if hadAutomatic { CallPiP.refresh() }
    }

    func pageDidRequestClose(_ page: any EnginePage) {
        guard page === self.page else { return }
        if let linkPreview { linkPreview.close() }
        else if isPageOpenedPopup { library?.close(tab) }
    }

    func pageWillReturnFromPictureInPicture(_ page: any EnginePage) {
        guard page === self.page, let library else { return }
        if let browser = library.window(showing: tab) ?? library.owner(of: tab) ?? library.activeWindow {
            browser.select(tab)
            browser.nsWindow?.makeKeyAndOrderFront(nil)
        } else {
            library.openWindow(.tab(tab))
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func page(_ page: any EnginePage, show dialog: EngineDialog) async -> EngineDialogResponse {
        guard let window else { return .cancel }
        return await window.ask(.dialog(dialog), from: tab)
    }

    func page(_ page: any EnginePage, requestPermission permission: EnginePermission, host: String) async -> Bool {
        guard let library else { return false }
        // Web Notifications are never available in Private. Check before consulting saved
        // decisions so a regular-tab grant cannot leak into a private page via this delegate.
        if permission == .notifications, tab.isPrivate || !WebKitEngine.siteNotificationsEnabled { return false }
        // Screen sharing is asked every time, like other browsers do.
        let remembers = permission != .screen
        let saved = library.sitePermissions(for: host, isPrivate: tab.isPrivate)
        var prompt = permission
        if permission == .cameraAndMicrophone {
            let camera = saved[EnginePermission.camera.rawValue]
            let mic = saved[EnginePermission.microphone.rawValue]
            if camera == false || mic == false { return false }
            if camera == true && mic == true { return true }
            if camera == true { prompt = .microphone }
            if mic == true { prompt = .camera }
        } else if remembers, let decision = saved[permission.rawValue] { return decision }
        guard let window else { return false }
        let answer = await window.ask(.permission(prompt, host: host), from: tab)
        if permission == .notifications {
            guard WebKitEngine.siteNotificationsEnabled, !tab.isPrivate, library.existingController(for: tab)?.page.id == page.id,
                  page.state.url?.host()?.lowercased() == host.lowercased() else { return false }
        }
        // Cancelled because the tab went away: don't remember a "no" the user never gave.
        guard answer != .cancel || window.currentTab?.id == tab.id else { return false }
        let granted = answer == .ok
        // A private tab's answer lasts until the private space closes, and isn't saved.
        if remembers {
            let current = library.sitePermissions(for: host, isPrivate: tab.isPrivate)
            // A site settings edit while the prompt was open takes precedence.
            let devices: [EnginePermission] = permission == .cameraAndMicrophone ? [.camera, .microphone] : [permission]
            guard devices.allSatisfy({ current[$0.rawValue] == saved[$0.rawValue] }) else { return false }
            library.setSitePermission(prompt.rawValue, granted, for: host, isPrivate: tab.isPrivate)
        }
        return granted
    }

    func page(_ page: any EnginePage, showNotification notification: WebNotification) async -> Bool {
        guard !tab.isPrivate, let library, library.existingController(for: tab)?.page.id == page.id,
              library.sitePermissions(for: notification.host, isPrivate: false)[EnginePermission.notifications.rawValue] == true else { return false }
        return await SiteNotifications.shared.show(notification, from: tab, page: page)
    }

    func page(_ page: any EnginePage, closeNotification id: String, tag: String?) {
        guard !tab.isPrivate else { return }
        SiteNotifications.shared.close(tab: tab.id, id: id, tag: tag)
    }

    func page(_ page: any EnginePage, chooseFiles request: FileChooserRequest) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = request.allowsMultiple
        panel.canChooseDirectories = request.allowsDirectories
        panel.canChooseFiles = true
        if let window = page.view.window ?? NSApp.keyWindow {
            return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
        }
        return panel.runModal() == .OK ? panel.urls : nil
    }

    func page(_ page: any EnginePage, didStartDownload download: EngineDownload) {
        guard let library else { return }
        download.isPrivate = tab.isPrivate || library.space(containing: tab)?.isPrivate == true
        library.downloads.insert(download, at: 0)
        if let target = window ?? library.activeWindow, target.showingPrivateContent == download.isPrivate,
           !target.isShowingDownloads {
            let count = target.downloads.filter { $0.status == .running }.count
            target.showToast(count > 1 ? "Downloading \(count) files" : "Downloading \(download.filename)")
        }
        library.watchDownload(download, from: window)
    }

    func pageDidDeclineCookieBanner(_ page: any EnginePage) {
        guard let browser = window, let url = page.state.url,
              browser.lastCookieToastURL != url else { return }
        browser.lastCookieToastURL = url
        browser.showToast("Cookie banner declined")
    }
}

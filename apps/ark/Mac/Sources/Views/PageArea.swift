import VxWorkspace
import SwiftUI
import VxUpdates
import AppKit
import WebKit
import UniformTypeIdentifiers
import BrowserCore
import BrowserEngine
import Extensibility

/// The page, as a card inset into the window, with its progress line, error page, find bar and toasts.
struct PageArea: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(Browser.self) private var browser
    @AppStorage("ark.home.theme") private var homeTheme = "off"
    let sidebarOnRight: Bool
    let bottomBarOverlap: CGFloat

    var body: some View {
        ZStack {
            if let pair = browser.activeSplit,
               let tabs = browser.splitMembers(of: pair, in: browser.currentSpace) {
                SplitPageView(split: pair, tabs: tabs)
            } else if let tab = browser.currentTab, let site = SiteDetailsPage.site(for: tab.url) {
                SiteDetailsPage(tab: tab, site: site).id(site)
            } else if let page = ArkInfoPage(browser.currentTab?.url) {
                page
            } else if let tab = browser.currentTab, PageSourceView.matches(tab.url) {
                PageSourceView(tab: tab)
            } else if BrowsingHistoryPage.matches(browser.currentTab?.url) {
                BrowsingHistoryPage()
            } else if browser.currentTab?.url == DownloadsPresentation.tabURL {
                DownloadsPanel()
            } else if browser.currentTab.map({ Welcome.isWelcome($0.url) }) == true {
                // The full-window setup is hosted above the sidebar and page together.
                if !browser.presentsSetup { WelcomePage() }
            } else if browser.currentTab.map({ LibraryPage.isLibrary($0.url) }) == true {
                LibraryView()
            } else if let tab = browser.currentTab, tab.url == nil, !tab.isLoading, tab.loadError == nil {
                EmptyPage()
                    .background { if homeTheme != "off" { HomeBackground() } else { EmptySpaceBackground() } }
            } else if let tab = browser.currentTab {
                let focuses = browser.commandBar == nil && browser.find == nil && browser.glance == nil
                if browser.isReaderShowing, let reader = browser.reader {
                    PageHost(view: reader.page.view, focusesPage: focuses, holdsWidth: browser.isSidebarMoving)
                } else {
                    DeferredTabPage(tab: tab, focusesPage: focuses, holdsWidth: browser.isSidebarMoving)
                }
                if let server = RadarStore.shared.server(for: tab.url), !server.isUp, !browser.isReaderShowing {
                    RadarStoppedPage(server: server)
                } else if let error = tab.loadError, !browser.isReaderShowing {
                    ErrorPage(error: error, retry: browser.reload, goBack: browser.goBack,
                              visitAnyway: browser.currentController?.visitAnyway)
                }
            } else {
                EmptyPage()
                    .background { if homeTheme != "off" { HomeBackground() } else { EmptySpaceBackground() } }
            }
        }
        .overlay(alignment: .top) {
            // Clipped to the card, so the line follows its rounded top corners.
            if browser.activeSplit == nil, let tab = browser.currentTab {
                ProgressLine(isLoading: tab.isLoading, progress: tab.estimatedProgress)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .clipShape(.rect(cornerRadius: PageCard.radius, style: .continuous))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .top) { AgentPageOverlay() }
        .overlay(alignment: .top) {
            if let url = browser.currentTab?.url, !browser.isReaderShowing { StoreInstallBanner(pageURL: url, pageTitle: browser.currentTab?.title ?? "").padding(.top, 10) }
        }
        .overlay(alignment: .topTrailing) {
            if browser.isReaderShowing {
                ReaderControls()
                    .padding(10)
                    .transition(.opacity)
            } else if browser.find != nil {
                FindBar()
                    .padding(10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            VStack(alignment: .trailing, spacing: 8) {
                if let toast = browser.toast {
                    HStack(spacing: 9) {
                        Image(systemName: browser.toastSymbol)
                            .font(.system(size: 17, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(toast)
                        ForEach(browser.toastActions) { action in
                            Button(action.title) { browser.runToastAction(action) }
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                        }
                        ToastDismissButton(action: browser.dismissToast)
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.leading, 13)
                    .padding(.trailing, 8)
                    .padding(.vertical, 7)
                    .background {
                        if colorScheme == .light {
                            Capsule().fill(Color(red: 0.985, green: 0.98, blue: 0.99))
                        } else {
                            Capsule().fill(.regularMaterial)
                        }
                    }
                    .overlay(Capsule().strokeBorder(.primary.opacity(0.15), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .id(toast)
                }
                CallCapsule()
                if ArkUpdates.isEnabled {
                    VxUpdateNotice(window: browser.windowKey) { dismiss in
                        ToastDismissButton(action: dismiss)
                    }
                }
            }
            .padding(10)
            .padding(.bottom, bottomBarOverlap)
            // Even a leading sidebar can cover the stack in a narrow window.
            .padding(sidebarOnRight ? .trailing : .leading,
                     browser.isSidebarPeeking ? browser.floatingSidebarWidth : 0)
            .animation(Motion.peek, value: browser.isSidebarPeeking)
        }
        .overlay {
            if let glance = browser.glance {
                GlanceOverlay(glance: glance)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(Motion.snappy, value: browser.glance?.id)
        .animation(Motion.snappy, value: browser.toast)
        .animation(Motion.snappy, value: browser.find != nil)
        .animation(Motion.snappy, value: browser.isReaderShowing)
    }
}

struct ToastDismissButton: View {
    var label = "Dismiss notification"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(.primary.opacity(0.08), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .chromeIconHint(label)
    }
}

/// The page card's shape and its distance from the window edge.
enum PageCard {
    static let radius: CGFloat = 10
    static let inset: CGFloat = 6
}

/// Reader's text size and a way out, floating over the article.
private struct ReaderControls: View {
    @AppStorage(ReaderAppearance.key) private var appearance = ReaderAppearance.automatic
    @Environment(Browser.self) private var browser

    var body: some View {
        HStack(spacing: 12) {
            Button { browser.zoom(-1) } label: { Image(systemName: "textformat.size.smaller") }
                .chromeIconHint("Smaller Text", shortcut: "⌘-")
            Button { browser.zoom(1) } label: { Image(systemName: "textformat.size.larger") }
                .chromeIconHint("Larger Text", shortcut: "⌘+")
            ReaderAppearanceMenu(appearance: $appearance)
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .fixedSize()
                .onChange(of: appearance, initial: true) {
                    browser.reader?.page.view.appearance = appearance.viewAppearance
                }
            Divider().frame(height: 14)
            Button { browser.closeReader() } label: { Image(systemName: "doc.plaintext.fill") }
                .chromeIconHint("Hide Reader", shortcut: Shortcuts.shared.display(.reader))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(PanelFill(), in: .capsule)
        .overlay(Capsule().strokeBorder(.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }
}

/// Holds the current page's view. Switching tabs swaps the view inside, so pages aren't rebuilt.
///
/// While the sidebar docks or hides (`holdsWidth`), the page keeps the widest size it will have and
/// the card clips it, so the web view lays out once instead of on every frame of the animation.
/// Creates a tab's controller outside SwiftUI's view update. Controller creation can
/// restore WebKit state and update the observable tab, which must not happen in body.
struct DeferredTabPage: View {
    @Environment(Browser.self) private var browser
    let tab: BrowserTab
    let focusesPage: Bool
    var holdsWidth = false
    var onClick: (() -> Void)? = nil

    private struct PageKey: Equatable {
        let tabID: UUID
        let generation: Int
        let live: Bool
    }

    var body: some View {
        // Library publishes hasLiveMacPage after installing the controller.
        // Use its current view directly so a live switch keeps the host mounted
        // and an unload can't leave a closed web view cached in SwiftUI state.
        let key = PageKey(tabID: tab.id, generation: browser.library.pageSwaps, live: tab.hasLiveMacPage)
        Group {
            if key.live, let page = browser.library.existingController(for: tab)?.page.view {
                PageHost(view: page, focusesPage: focusesPage, holdsWidth: holdsWidth, onClick: onClick)
            } else {
                Color.clear
            }
        }
        .task(id: key) {
            await Task.yield()
            guard !Task.isCancelled else { return }
            // Restore a sleeping page outside the render pass, or update the
            // library's recency order for an already live tab.
            _ = browser.controller(for: tab)
        }
    }
}

struct PageHost: NSViewRepresentable {
    @Environment(Browser.self) private var browser: Browser?
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(SpacePalette.tintEnabledKey) private var tintEnabled = true
    let view: NSView
    let focusesPage: Bool
    var holdsWidth = false
    var onClick: (() -> Void)? = nil
    var shouldHost: () -> Bool = { true }

    func makeNSView(context: Context) -> Container { Container() }

    static func dismantleNSView(_ container: Container, coordinator: ()) {
        container.prepareForRemoval()
    }

    func updateNSView(_ container: Container, context: Context) {
        // A disappearing preview can still update after its page has moved into a tab.
        guard shouldHost() else { return }
        container.show(view, focus: focusesPage)
        container.holdsWidth = holdsWidth
        container.onClick = onClick
        let dark = colorScheme == .dark
        let base = dark ? NSColor(srgbRed: 0.12, green: 0.12, blue: 0.13, alpha: 1)
                        : NSColor(srgbRed: 0.95, green: 0.95, blue: 0.96, alpha: 1)
        if let space = browser?.displayedThemeSpace, tintEnabled, !space.isPrivate {
            let tint = space.gradient?.colors.first.map { NSColor($0) } ?? NSColor(SpacePalette.color(for: space))
            container.linkHintColor = base.blended(withFraction: dark ? 0.3 : 0.16, of: tint) ?? base
        } else {
            container.linkHintColor = base
        }
    }

    static func focusClickedPane(_ event: NSEvent) {
        guard let content = event.window?.contentView else { return }
        // hitTest takes a point in the receiver's superview. The hosting view itself
        // can be flipped, which would map a top tab bar click onto a page below.
        let location = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        var view = content.hitTest(location)
        while let candidate = view {
            if let pane = candidate as? Container {
                pane.onClick?()
                return
            }
            view = candidate.superview
        }
    }

    final class Container: NSView {
        var onClick: (() -> Void)?
        private weak var wantedPage: NSView?
        private weak var awayPage: WKWebView?
        private var fullscreenWatch: NSKeyValueObservation?
        private var landingDeadline: Date?
        private var linkMonitor: Any?
        private var linkWindowObserver: NSObjectProtocol?
        private var linkQueryID = 0
        private var linkDestination: String?
        private let linkHint = LinkHintView()
        var linkHintColor: NSColor = .darkGray {
            didSet { linkHint.applyColors(linkHintColor) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let linkMonitor { NSEvent.removeMonitor(linkMonitor); self.linkMonitor = nil }
            if let linkWindowObserver { NotificationCenter.default.removeObserver(linkWindowObserver); self.linkWindowObserver = nil }
            hideLinkHint()
            guard let window else { return }
            linkWindowObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.hideLinkHint() }
            }
            linkMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .flagsChanged, .leftMouseDown, .scrollWheel]) { [weak self] event in
                guard let self else { return event }
                if event.type == .leftMouseDown || event.type == .scrollWheel {
                    self.hideLinkHint()
                } else if event.type == .flagsChanged {
                    self.updateLinkHint()
                } else {
                    self.queryLink(at: event)
                }
                return event
            }
        }

        private func hideLinkHint() {
            linkQueryID += 1
            linkDestination = nil
            linkHint.isHidden = true
        }

        private func queryLink(at event: NSEvent) {
            guard let window, window.isKeyWindow, event.window === window,
                  let web = wantedPage as? WKWebView, web.superview === self else {
                hideLinkHint()
                return
            }
            let point = web.convert(event.locationInWindow, from: nil)
            guard web.bounds.contains(point), pageUnderPointer(event) === web else {
                hideLinkHint()
                return
            }
            linkQueryID += 1
            let queryID = linkQueryID
            let y = web.isFlipped ? point.y : web.bounds.height - point.y
            let script = """
            (() => {
              let x = \(point.x), y = \(y), doc = document, el;
              for (let i = 0; i < 8; i++) {
                el = doc.elementFromPoint(x, y);
                if (!el) return null;
                while (el.shadowRoot) {
                  const inner = el.shadowRoot.elementFromPoint(x, y);
                  if (!inner || inner === el) break;
                  el = inner;
                }
                const link = el.closest('a[href], area[href]');
                if (link) return link.href;
                if (el.tagName !== 'IFRAME' && el.tagName !== 'FRAME') return null;
                try {
                  const r = el.getBoundingClientRect();
                  x -= r.left + el.clientLeft; y -= r.top + el.clientTop;
                  doc = el.contentDocument;
                  if (!doc) return null;
                } catch (_) { return null; }
              }
              return null;
            })()
            """
            web.evaluateJavaScript(script) { [weak self, weak web] result, _ in
                guard let self, let web, self.wantedPage === web, self.linkQueryID == queryID else { return }
                guard let value = result as? String, !value.isEmpty else { self.hideLinkHint(); return }
                self.linkDestination = value
                self.updateLinkHint()
            }
        }

        private func updateLinkHint() {
            guard let destination = linkDestination else { return }
            let flags = NSEvent.modifierFlags.intersection([.command, .shift, .option, .control])
            let suffix: String
            if flags == .command { suffix = " — Open in a background tab" }
            else if flags == [.command, .shift] { suffix = " — Open in a new tab and focus it" }
            else { suffix = "" }
            linkHint.show(destination + suffix, in: self, color: linkHintColor)
        }

        var holdsWidth = false {
            didSet { if holdsWidth != oldValue { needsLayout = true } }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.cornerRadius = PageCard.radius
            layer?.cornerCurve = .continuous
            layer?.masksToBounds = true
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func show(_ page: NSView, focus: Bool) {
            // Updates to the surrounding chrome can arrive while WebKit has
            // moved this page to its own window. Leave its placeholder intact.
            if let web = page as? WKWebView, page === wantedPage, page.superview !== self,
               web.fullscreenState != .notInFullscreen || subviews.contains(where: Self.isFullscreenPlaceholder) { return }
            if wantedPage !== page {
                if let wantedPage { closeAttachedInspector(for: wantedPage) }
                hideLinkHint()
            }
            if UserDefaults.standard.bool(forKey: "ark.fullscreen.keepBrowserWindow") || awayPage != nil {
                showKeepingFullscreen(page, focus: focus)
                return
            }
            wantedPage = page
            if page.superview !== self {
                subviews.forEach { $0.removeFromSuperview() }
                page.removeFromSuperview()
                page.translatesAutoresizingMaskIntoConstraints = true
                page.autoresizingMask = []
                addSubview(page)
                layoutPage()
                if focus { focusPage(page) }
            }
        }

        private static func isFullscreenPlaceholder(_ view: NSView) -> Bool {
            String(describing: type(of: view)).contains("FullScreenPlaceholder")
        }

        /// WebKit installs its docked inspector as a sibling of the inspected web view and
        /// adjusts both frames. Do not stretch the page over that inspector on the next layout.
        private func attachedInspector(for page: NSView) -> NSView? {
            guard let web = page as? WKWebView else { return nil }
            let getter = NSSelectorFromString("_inspector")
            let frontend = NSSelectorFromString("inspectorWebView")
            guard web.responds(to: getter),
                  let inspector = web.perform(getter)?.takeUnretainedValue() as? NSObject,
                  inspector.responds(to: frontend),
                  let view = inspector.perform(frontend)?.takeUnretainedValue() as? NSView,
                  view.superview === self else { return nil }
            return view
        }

        private func closeAttachedInspector(for page: NSView) {
            guard attachedInspector(for: page) != nil, let web = page as? WKWebView else { return }
            let getter = NSSelectorFromString("_inspector")
            guard let inspector = web.perform(getter)?.takeUnretainedValue() as? NSObject else { return }
            inspector.perform(NSSelectorFromString("hide"))
        }

        func prepareForRemoval() {
            if let wantedPage { closeAttachedInspector(for: wantedPage) }
        }

        private func showKeepingFullscreen(_ page: NSView, focus: Bool) {
            if let old = wantedPage as? WKWebView, old !== page, old.fullscreenState != .notInFullscreen,
               subviews.contains(where: Self.isFullscreenPlaceholder) {
                awayPage = old
                fullscreenWatch = old.observe(\.fullscreenState, options: [.new]) { [weak self] web, _ in
                    MainActor.assumeIsolated {
                        guard web.fullscreenState == .notInFullscreen, let self else { return }
                        if self.wantedPage === web {
                            self.awayPage = nil
                            self.fullscreenWatch = nil
                            DispatchQueue.main.async { [weak self, weak web] in
                                guard let self, let web, self.wantedPage === web else { return }
                                self.showKeepingFullscreen(web, focus: true)
                            }
                            return
                        }
                        self.landingDeadline = Date().addingTimeInterval(2)
                        DispatchQueue.main.async { [weak self] in self?.settleFullscreenViews() }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.05) { [weak self] in self?.settleFullscreenViews() }
                    }
                }
            }
            wantedPage = page
            if page === awayPage { landingDeadline = nil }
            // WebKit owns the page while full screen. Its placeholder stays here.
            if let web = page as? WKWebView, web.fullscreenState != .notInFullscreen, web.superview !== self {
                settleFullscreenViews()
                return
            }
            settleFullscreenViews()
            if page.superview !== self {
                page.removeFromSuperview()
                page.translatesAutoresizingMaskIntoConstraints = true
                page.autoresizingMask = []
                addSubview(page, positioned: .above, relativeTo: nil)
                if focus { focusPage(page) }
            }
            layoutPage()
        }

        private func settleFullscreenViews() {
            // Cleanup from a previous exit can run after the next entry has begun.
            if let web = wantedPage as? WKWebView, web !== awayPage,
               web.fullscreenState != .notInFullscreen, web.superview !== self { return }
            let placeholderPresent = subviews.contains(where: Self.isFullscreenPlaceholder)
            let awayFullscreen = awayPage.map { $0.fullscreenState != .notInFullscreen } ?? false
            let waitingForPaint = landingDeadline.map { Date() < $0 } ?? false
            for view in subviews where view !== wantedPage {
                if let wantedPage, view === attachedInspector(for: wantedPage) { continue }
                if Self.isFullscreenPlaceholder(view), awayFullscreen || (awayPage?.superview === self && waitingForPaint) { continue }
                if let web = view as? WKWebView, web === awayPage, placeholderPresent, waitingForPaint {
                    web.alphaValue = 0
                    continue
                }
                if view === awayPage { view.alphaValue = 1; awayPage = nil; fullscreenWatch = nil; landingDeadline = nil }
                view.removeFromSuperview()
            }
            if let wantedPage, wantedPage.superview === self {
                if wantedPage.alphaValue != 1 { wantedPage.alphaValue = 1 }
                if subviews.last !== wantedPage { addSubview(wantedPage, positioned: .above, relativeTo: nil) }
            }
            layoutPage()
        }

        override func didAddSubview(_ subview: NSView) {
            super.didAddSubview(subview)
            if subview === wantedPage {
                needsLayout = true
            } else if subview === awayPage {
                DispatchQueue.main.async { [weak self] in self?.settleFullscreenViews() }
            }
            if let wantedPage, subview === attachedInspector(for: wantedPage) { needsLayout = true }
        }

        override func willRemoveSubview(_ subview: NSView) {
            super.willRemoveSubview(subview)
            if Self.isFullscreenPlaceholder(subview), window != nil {
                // The placeholder can outlive the fullscreen state change. After a
                // rapid re-entry WebKit can remove both views during that cleanup.
                DispatchQueue.main.async { [weak self, weak page = wantedPage] in
                    guard let self, self.window != nil else { return }
                    self.settleFullscreenViews()
                    guard let web = page as? WKWebView, self.wantedPage === web,
                          web.fullscreenState == .notInFullscreen, web.superview == nil else { return }
                    self.show(web, focus: false)
                }
            }
        }

        override func layout() {
            super.layout()
            layoutPage()
        }

        /// Pinned to the leading edge, so the page moves with the card's edge and the far side is
        /// clipped rather than squeezed.
        private func layoutPage() {
            var width = bounds.width
            if holdsWidth, let window {
                width = max(width, window.contentLayoutRect.width - PageCard.inset * 2)
            }
            let frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
            for page in subviews where page === wantedPage || Self.isFullscreenPlaceholder(page) || page === awayPage || wantedPage == nil {
                var pageFrame = frame
                if let inspector = attachedInspector(for: page) {
                    let panel = inspector.frame.intersection(frame)
                    if !panel.isNull, panel.width >= frame.width - 1 {
                        pageFrame.origin.y = panel.maxY
                        pageFrame.size.height = max(0, frame.maxY - panel.maxY)
                    } else if !panel.isNull, panel.minX <= frame.minX + 1 {
                        pageFrame.origin.x = panel.maxX
                        pageFrame.size.width = max(0, frame.maxX - panel.maxX)
                    } else if !panel.isNull {
                        pageFrame.size.width = max(0, panel.minX - frame.minX)
                    }
                }
                if page.frame != pageFrame { page.frame = pageFrame }
            }
        }

        // MARK: Hover while Ark isn't in front

        /// WebKit only follows the pointer in the key window of the active app, so in Safari a link doesn't light up
        /// until you click into the window. Chrome and Arc show hover in any window, and so does Ark: while this
        /// window isn't the key window of the active app, its own tracking area passes the pointer to the page.
        private var hoverArea: NSTrackingArea?
        /// The page last told the pointer was over it, to tell when it leaves.
        private weak var hoveredPage: WKWebView?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let hoverArea { removeTrackingArea(hoverArea) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            hoverArea = area
        }

        /// WebKit is following the pointer itself.
        private var webKitTracks: Bool { NSApp.isActive && window?.isKeyWindow == true }

        override func mouseMoved(with event: NSEvent) { forwardHover(event) }
        override func mouseEntered(with event: NSEvent) {
            // AppKit only defines trackingArea for enter/exit events. Asking
            // a regular mouseMoved event for it raises an Objective-C exception.
            guard let hoverArea, event.trackingArea === hoverArea else { return }
            forwardHover(event)
        }
        override func mouseExited(with event: NSEvent) { hideLinkHint(); leaveHover() }

        /// Set while handing an event to the page. A web view that doesn't take an event passes it back up the
        /// responder chain to this view, which mustn't hand it on again.
        private var isForwarding = false

        /// Only moves are passed on: WebKit works out entering and leaving links from those itself.
        private func forwardHover(_ event: NSEvent) {
            guard !isForwarding, let window, event.window === window else { return }
            guard !webKitTracks else { hoveredPage = nil; return }
            // Only the page that's actually under the pointer, not one covered by the find bar or a panel.
            let page = pageUnderPointer(event)
            if hoveredPage !== page { leaveHover() }
            guard let page, page === wantedPage, let moved = Self.moveEvent(like: event) else { return }
            hoveredPage = page
            isForwarding = true
            defer { isForwarding = false }
            page.mouseMoved(with: moved)
        }

        /// When the pointer leaves, the page hears it left, so a link stops highlighting as with WebKit's own exit.
        private func leaveHover() {
            guard !isForwarding, let page = hoveredPage else { return }
            hoveredPage = nil
            guard !webKitTracks, let window = page.window,
                  let exited = NSEvent.enterExitEvent(with: .mouseExited, location: window.mouseLocationOutsideOfEventStream,
                                                      modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                      trackingNumber: 0, userData: nil) else { return }
            isForwarding = true
            defer { isForwarding = false }
            page.mouseExited(with: exited)
        }

        /// Entered and exited events become a plain move at the same spot.
        private static func moveEvent(like event: NSEvent) -> NSEvent? {
            if event.type == .mouseMoved { return event }
            return NSEvent.mouseEvent(with: .mouseMoved, location: event.locationInWindow, modifierFlags: event.modifierFlags,
                                      timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                                      eventNumber: 0, clickCount: 0, pressure: 0)
        }

        private func pageUnderPointer(_ event: NSEvent) -> WKWebView? {
            guard let content = window?.contentView, let frame = content.superview ?? Optional(content) else { return nil }
            var view = frame.hitTest(frame.convert(event.locationInWindow, from: nil))
            while let v = view, v !== self {
                if let web = v as? WKWebView { return web }
                view = v.superview
            }
            return nil
        }

        /// Keys go to the page after a tab switch, so Space scrolls and arrows work straight away.
        private func focusPage(_ page: NSView) {
            Task { @MainActor [weak page] in
                guard let page, let window = page.window else { return }
                if !(window.firstResponder is NSTextView) { window.makeFirstResponder(page) }
            }
        }
    }
}

private final class LinkHintCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        let padded = rect.insetBy(dx: 8, dy: 0)
        let height = min(padded.height, super.cellSize(forBounds: padded).height)
        return NSRect(x: padded.minX, y: padded.minY + (padded.height - height) / 2,
                      width: padded.width, height: height)
    }
}

/// A passive link destination label, kept within the page pane.
private final class LinkHintView: NSTextField {
    init() {
        super.init(frame: .zero)
        cell = LinkHintCell(textCell: "")
        alignment = .center
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        font = .systemFont(ofSize: 12, weight: .medium)
        lineBreakMode = .byTruncatingMiddle
        maximumNumberOfLines = 1
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 0.5
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func applyColors(_ color: NSColor) {
        let dark = SpacePalette.luminance(color) < 0.4
        textColor = dark ? .white : .black
        layer?.backgroundColor = color.cgColor
        layer?.borderColor = (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.2).cgColor
    }

    func show(_ value: String, in container: NSView, color: NSColor) {
        stringValue = value
        applyColors(color)
        if superview !== container { removeFromSuperview(); container.addSubview(self) }
        let width = min(max(70, fittingSize.width + 16), max(0, container.bounds.width - 20))
        frame = NSRect(x: 10, y: 10, width: width, height: 22)
        isHidden = false
    }
}

/// A hairline of progress along the top of the page while it loads.
struct ProgressLine: View {
    @AppStorage(Preferences.showPageLoadingLineKey) private var showPageLoadingLine = true
    let isLoading: Bool
    let progress: Double

    var body: some View {
        let visible = showPageLoadingLine && isLoading && progress < 1
        Rectangle()
            .fill(.tint)
            .frame(height: 2)
            .scaleEffect(x: max(0.05, progress), y: 1, anchor: .leading)
            .animation(.easeOut(duration: 0.2), value: progress)
        .opacity(visible ? 1 : 0)
        .animation(.easeOut(duration: visible ? 0.1 : 0.4), value: visible)
        .allowsHitTesting(false)
    }
}

struct ErrorPage: View {
    let error: LoadError
    var handlesReturn = true
    let retry: () -> Void
    let goBack: () -> Void
    var visitAnyway: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: error.symbol)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
            Text(error.title).font(.title2.weight(.semibold))
            Text(error.detail)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if let url = error.url {
                Text(url.absoluteString).font(.callout).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 420)
            }
            if error.canRetry {
                Button("Try Again", action: retry)
                    .keyboardShortcut(handlesReturn ? .defaultAction : nil)
                    .controlSize(.large)
                    .padding(.top, 6)
            } else {
                HStack(spacing: 10) {
                    Button("Go Back", action: goBack)
                    if error.canVisitAnyway, let visitAnyway {
                        Button("Visit Anyway", action: visitAnyway)
                    }
                }
                .controlSize(.large)
                .padding(.top, 6)
                if error.canVisitAnyway {
                    Text("Ark remembers this certificate for this site. A different certificate will be blocked.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                }
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

/// Nothing open in this space.
private struct EmptyPage: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        VStack(spacing: 10) {
            EmptySpaceIdentity(space: browser.currentSpace)
                .id(browser.currentSpace.id)
            Button { browser.showCommandBar(browser.currentTab == nil ? .newTab : .editCurrent) } label: {
                HStack(spacing: 6) {
                    Text("New Tab")
                    if let key = Shortcuts.shared.display(.newTab) { Text(key).foregroundStyle(.secondary) }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct EmptySpaceIdentity: View {
    @Environment(Browser.self) private var browser
    let space: Space
    var focusPane: () -> Void = {}
    @FocusState private var nameFocused: Bool
    @State private var draft = ""
    @State private var selection: TextSelection?
    @State private var renaming = false
    @State private var choosingIcon = false
    private enum Control { case icon, name }
    @State private var hovered: Control?

    var body: some View {
        @Bindable var space = space
        let icon = SpaceSymbolView(space.symbol)
            .font(.system(size: 34, weight: .light))
            .foregroundStyle(SpacePalette.color(for: space).opacity(0.6))
        let name = Text(space.name).font(.title3.weight(.semibold)).lineLimit(1)

        if space.isPrivate || browser.isStandaloneWindow {
            icon
            name
        } else {
            Button {
                focusPane()
                choosingIcon = true
            } label: {
                icon.padding(4)
                    .background(.quaternary.opacity(hovered == .icon ? 1 : 0), in: .rect(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 ? .icon : nil }
            .accessibilityLabel("Change Space Icon")
            .chromeHint("Change Space Icon")
            .popover(isPresented: $choosingIcon) {
                SpaceIconGrid(symbol: $space.symbol) {
                    browser.library.scheduleSave()
                    choosingIcon = false
                }
            }

            if renaming {
                TextField("Space Name", text: $draft, selection: $selection)
                    .textFieldStyle(.plain)
                    .focusEffectDisabled()
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 200)
                    .focused($nameFocused)
                    .task {
                        await Task.yield()
                        nameFocused = true
                        selection = TextSelection(range: draft.startIndex..<draft.endIndex)
                    }
                    .onSubmit { finishRename() }
                    .onExitCommand { renaming = false }
                    .onChange(of: nameFocused) { _, focused in
                        if !focused { finishRename() }
                    }
            } else {
                Button {
                    focusPane()
                    draft = space.name
                    renaming = true
                } label: {
                    name.padding(.horizontal, 6)
                        .background(.quaternary.opacity(hovered == .name ? 1 : 0), in: .rect(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? .name : nil }
                .accessibilityLabel("Rename Space")
                .accessibilityValue(space.name)
                .chromeHint("Rename Space")
            }
        }
    }
    private func finishRename() {
        guard renaming else { return }
        renaming = false
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty && name != space.name {
            space.name = name
            browser.library.scheduleSave()
        }
    }
}

struct EmptySpaceBackground: View {
    @Environment(Browser.self) private var browser
    @Environment(\.colorScheme) private var scheme
    @AppStorage(SpacePalette.tintEnabledKey) private var tinted = true

    var body: some View {
        let space = browser.currentSpace
        Color(nsColor: .textBackgroundColor)
            .overlay {
                if tinted && !space.isPrivate {
                    if let gradient = space.gradient {
                        gradient.surface.opacity(0.03)
                    } else {
                        let surface = SpacePalette.surface(for: space, dark: scheme == .dark)
                        Color(nsColor: surface.color).opacity(0.04)
                    }
                }
            }
            .allowsHitTesting(false)
    }
}

struct HomeBackground: View {
    @AppStorage("ark.home.theme") private var theme = "off"
    @AppStorage("ark.home.hue") private var hue = 0.58
    @AppStorage("ark.home.secondHue") private var secondHue = 0.76
    @AppStorage("ark.home.color") private var colorHex = ""
    @AppStorage("ark.home.solidColor") private var solidColorHex = ""
    @AppStorage("ark.home.secondColor") private var secondColorHex = ""
    @AppStorage("ark.home.intensity") private var intensity = 1.0
    @AppStorage("ark.home.angle") private var angle = 135.0
    @AppStorage("ark.home.imageVersion") private var imageVersion = 0
    @Environment(\.colorScheme) private var colorScheme
    @State private var image: NSImage?

    private func color(_ hex: String, fallback hue: Double) -> Color {
        let base = HomeWallpaper.color(hex: hex) ?? NSColor(calibratedHue: hue, saturation: 0.38, brightness: 0.92, alpha: 1)
        guard let rgb = base.usingColorSpace(.sRGB) else { return Color(nsColor: base) }
        let scale = colorScheme == .dark ? 0.42 : 1.0
        return Color(red: rgb.redComponent * scale, green: rgb.greenComponent * scale, blue: rgb.blueComponent * scale)
    }

    var body: some View {
        ZStack {
            if theme == "solid" { color(solidColorHex.isEmpty ? colorHex : solidColorHex, fallback: hue) }
            else if theme == "gradient" {
                let radians = angle * .pi / 180
                let dx = cos(radians) / 2, dy = sin(radians) / 2
                LinearGradient(colors: [color(colorHex, fallback: hue), color(secondColorHex, fallback: secondHue)],
                               startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy), endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
            }
            else if theme == "image", let image { Image(nsImage: image).resizable().scaledToFill() }
        }
        .opacity(max(0, min(1, intensity)))
        .background(Color(nsColor: .textBackgroundColor))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .task(id: "\(theme):\(imageVersion)") {
            image = theme == "image" ? NSImage(contentsOf: HomeWallpaper.url) : nil
        }
    }
}

enum HomeGradientPreset: String, CaseIterable, Identifiable {
    case dusk, sea, peach, mint, mono
    var id: String { rawValue }
    var colors: (String, String, Double) {
        switch self {
        case .dusk: ("E9B8A0", "8E86B8", 150)
        case .sea: ("BFE0DC", "5E8FA8", 160)
        case .peach: ("FBE0C8", "F0A58F", 135)
        case .mint: ("DDF0DC", "8FC7AA", 140)
        case .mono: ("F1EFEB", "B9B5AE", 90)
        }
    }
}

@MainActor enum HomeWallpaper {
    static var url: URL { Library.defaultSnapshotURL().deletingLastPathComponent().appending(path: "home-wallpaper") }

    static func color(hex: String) -> NSColor? {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
                       blue: CGFloat(value & 255) / 255, alpha: 1)
    }

    static func hex(_ color: Color) -> String? {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return String(format: "%02X%02X%02X", Int((rgb.redComponent * 255).rounded()),
                      Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
    }

    @MainActor static func choose() -> Bool {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let source = panel.url else { return false }
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        guard let values = try? source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size > 0, size <= 15 * 1_024 * 1_024,
              let data = try? Data(contentsOf: source), NSImage(data: data) != nil else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch { return false }
    }
}

// MARK: - Find

private struct FindBar: View {
    @Environment(Browser.self) private var browser
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var browser = browser
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Find on page", text: Binding(
                get: { browser.find?.text ?? "" },
                // Closing tears the field down, which can write once more; without the guard that
                // write ran findNext, which reopened the bar it had just closed.
                set: { guard browser.find != nil else { return }
                       browser.find?.text = $0; browser.find?.found = nil; browser.find?.matches = nil
                       browser.findNext() }))
                .textFieldStyle(.plain)
                .frame(width: 180)
                .focused($focused)
                .onSubmit { browser.findNext() }
                .onKeyPress(.escape) { browser.closeFind(); return .handled }
            if browser.find?.found == false {
                Text("Not found").font(.caption).foregroundStyle(.secondary)
            } else if let m = browser.find?.matches, m.total > 0 {
                let total = m.capped ? "\(m.total)+" : "\(m.total)"
                Text(m.current > 0 ? "\(m.current) of \(total)" : "\(total) found")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .fixedSize()
            }
            Button { browser.findNext(backwards: true) } label: { FindButtonLabel(symbol: "chevron.up") }
                .buttonStyle(.plain).chromeIconHint("Previous", shortcut: Shortcuts.shared.display(.findPrevious))
            Button { browser.findNext() } label: { FindButtonLabel(symbol: "chevron.down") }
                .buttonStyle(.plain).chromeIconHint("Next", shortcut: Shortcuts.shared.display(.findNext))
            Button { browser.closeFind() } label: { FindButtonLabel(symbol: "xmark") }
                .buttonStyle(.plain).chromeIconHint("Done", shortcut: "Esc")
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(PanelFill(), in: .capsule)
        .overlay(Capsule().strokeBorder(.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
        .onAppear { focused = true }
        .onChange(of: browser.findFocusRequest) { focused = true }
    }
}

/// A find bar button that answers clicks across its whole square, not just the glyph.
private struct FindButtonLabel: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .frame(width: 22, height: 22)
            .contentShape(.rect)
    }
}

/// On a Chrome Web Store or Firefox Add-ons page, which only offer to install into their own browser:
/// a glass bar naming the extension, whether it's been checked in Ark, and Add to Ark. After
/// adding, the same bar confirms it and offers to pin it to the address pill.
private struct StoreInstallBanner: View {
    let pageURL: URL
    let pageTitle: String
    @Environment(Browser.self) private var browser
    @State private var preview: Library.ExtensionPreview?
    @State private var working = false
    @State private var problem: String?
    /// Set once added, until the page changes.
    @State private var added: InstalledExtension?

    private var source: ExtensionSource? {
        guard let host = pageURL.host()?.lowercased(),
              host == "chromewebstore.google.com" || host == "chrome.google.com" || host == "addons.mozilla.org" else { return nil }
        return ExtensionSource(link: pageURL.absoluteString)
    }

    /// The extension's name from the store page's title, before anything is downloaded.
    private var name: String? {
        let cut = [" - Chrome Web Store", " \u{2013} Get this Extension", " \u{2013} Get this Add-on", " – Add-ons for Firefox"]
        var title = pageTitle
        for suffix in cut { if let r = title.range(of: suffix) { title = String(title[..<r.lowerBound]) } }
        title = title.trimmingCharacters(in: .whitespaces)
        return title.isEmpty || title.lowercased().contains("chrome web store") ? nil : title
    }

    var body: some View {
        Group {
            if let added, added.source == source {
                addedBar(added)
            } else if let source, !browser.library.extensionCatalog.items.contains(where: { $0.source == source }) {
                offerBar(source)
            }
        }
        .sheet(item: $preview) { p in
            AddExtensionSheet(preview: p) {
                browser.library.install(p)
                preview = nil
                withAnimation(Motion.snappy) { added = p.item }
            } cancel: { preview = nil }
        }
        .onChange(of: pageURL) { added = nil; problem = nil }
    }

    private func offerBar(_ source: ExtensionSource) -> some View {
        bar {
            Image(systemName: "puzzlepiece.extension.fill")
                .font(.title2)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(name ?? "Add this extension to Ark")
                    .font(.headline).lineLimit(1)
                if let problem {
                    Text(problem).font(.caption).foregroundStyle(.red).lineLimit(2)
                } else {
                    VerifiedLine(isVerified: VerifiedExtensions.contains(source))
                }
            }
            Spacer(minLength: 12)
            Button(action: fetch) {
                HStack(spacing: 6) {
                    if working { ProgressView().controlSize(.small) }
                    Text(working ? "Getting…" : "Add to Ark")
                }
            }
            .buttonStyle(.glassProminent)
            .disabled(working)
        }
    }

    private func addedBar(_ item: InstalledExtension) -> some View {
        let loaded = browser.library.extensions.first { $0.id == item.id }
        let pinned = loaded.map(browser.library.isPinned) ?? false
        return bar {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(item.name) is in Ark").font(.headline).lineLimit(1)
                Text(loaded == nil ? "Starting it up…"
                     : pinned ? "Pinned in Site Settings."
                     : loaded?.hasAction == true ? "Find it in Site Settings beside the address."
                     : "It runs on the pages it works with.")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 12)
            if let loaded, loaded.hasAction, !pinned {
                Button("Pin in Site Settings") { browser.library.setPinned(loaded, true) }
                    .buttonStyle(.glass)
            }
            Button("Done") { withAnimation(Motion.snappy) { added = nil } }
                .buttonStyle(.glassProminent)
        }
    }

    private func bar<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12) { content() }
            .controlSize(.large)
            .buttonBorderShape(.capsule)
            .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
            .frame(maxWidth: 560)
            // Glass alone lets busy store headers show through the text; a material under it keeps it legible.
            .background(.regularMaterial, in: .capsule)
            .glassEffect(.regular, in: .capsule)
            .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
            .padding(.horizontal, 16)
            .transition(.move(edge: .top).combined(with: .opacity))
    }

    private func fetch() {
        working = true
        problem = nil
        Task {
            do { preview = try await browser.library.previewExtension(link: pageURL.absoluteString) }
            catch { problem = "Couldn't get it: \(error.localizedDescription)" }
            working = false
        }
    }
}

/// The checked-in-Ark line under an extension's name.
private struct VerifiedLine: View {
    let isVerified: Bool

    var body: some View {
        Label {
            Text(isVerified ? "Works in Ark" : "Not tested in Ark yet").foregroundStyle(.secondary)
        } icon: {
            Image(systemName: isVerified ? "checkmark.seal.fill" : "questionmark.circle")
                .foregroundStyle(isVerified ? Color.green : Color.secondary)
        }
        .font(.caption)
    }
}

struct PageSourceSnapshot {
    let url: URL
    let text: String
    let privateWindowKey: UUID?
}

struct PageSourceView: View {
    @Environment(Browser.self) private var browser
    let tab: BrowserTab

    static func matches(_ url: URL?) -> Bool {
        url?.scheme == "ark" && url?.host() == "page-source"
    }

    private var snapshot: PageSourceSnapshot? {
        guard let value = tab.url?.pathComponents.last, let id = UUID(uuidString: value),
              let snapshot = browser.library.pageSourceSnapshots[id],
              snapshot.privateWindowKey == (tab.isPrivate ? browser.windowKey : nil) else { return nil }
        return snapshot
    }

    var body: some View {
        if let snapshot {
            ScrollView([.horizontal, .vertical]) {
                Text(snapshot.text)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(16)
            }
            .background(Color(nsColor: .textBackgroundColor))
        } else {
            ContentUnavailableView("Source Unavailable", systemImage: "doc.text",
                                   description: Text("Open the page and choose View Page Source again."))
        }
    }
}

import VxUI
import SwiftUI
import BrowserCore
import Suggest

struct RootView: View {
    @Environment(BrowserState.self) private var browser
    @Environment(\.duoToolbarVerticalEdge) private var verticalBarEdge
    @AppStorage(ReaderView.fullScreenKey) private var readerFullScreen = false
    /// Reader is between its sheet and its full-screen cover.
    @State private var readerSwapping = false

    var body: some View {
        @Bindable var browser = browser
        PostureReader { posture in
            Group {
                switch posture {
                case .unfolded: UnfoldedLayout()
                case .folded: FoldedLayout()
                }
            }
            // New pages ask for the desktop site on the inner display, mobile on the outer.
            .onChange(of: posture, initial: true) { _, p in
                browser.isUnfolded = (p == .unfolded)
            }
        }
        // One sheet for both layouts, so an open sheet (and its typed text) survives a fold.
        // On Mac a presented iPad sheet may get its own SwiftUI host. Give each
        // presentation that reads BrowserState the same instance as its window.
        .sheet(isPresented: $browser.isNewTabSheetPresented) {
            NewTabSheet(engine: browser.suggest,
                        isPrivate: browser.currentSpace.isPrivate,
                        initialText: browser.newTabSheetEditsCurrentTab ? (browser.currentTab?.url?.absoluteString ?? "") : "",
                        morphFrom: browser.newTabSheetEditsCurrentTab ? browser.currentTab?.url : nil,
                        showsPageActions: verticalBarEdge == nil)
                .environment(browser)
        }
        .sheet(item: $browser.groupEdit) { request in
            TodayGroupEditor(request: request, save: browser.scheduleSave)
        }
        .sheet(isPresented: $browser.translationPresented) {
            if let web = browser.currentWebView, let state = ArkPageTranslation.existing(web) {
                PageTranslationSheet(page: state)
            }
        }
        .sheet(isPresented: $browser.isSettingsPresented) {
            // Settings keeps the system's control colours.
            SettingsView().environment(browser).tint(Color?.none)
        }
        .sheet(isPresented: $browser.isArchivePresented) {
            ArchiveView().environment(browser)
        }
        // Reader in a sheet, or filling the screen. Its full-screen button swaps one for the other.
        .sheet(item: readerBinding(fullScreen: false)) { ReaderView(article: $0).environment(browser) }
        .fullScreenCover(item: readerBinding(fullScreen: true)) { ReaderView(article: $0).environment(browser) }
        .onChange(of: readerFullScreen) { swapReaderPresentation() }
        .sheet(isPresented: $browser.isDownloadsPresented) {
            DownloadsView().environment(browser)
        }
        .sheet(isPresented: $browser.isSavedPresented) {
            SavedSitesView().environment(browser)
        }
        .sheet(isPresented: $browser.isRecentTabPreviewsPresented) {
            RecentTabPreviews().environment(browser)
        }
        .sheet(isPresented: Binding(get: { browser.siteStyleHost != nil },
                                    set: { if !$0 { browser.siteStyleHost = nil } })) {
            if let host = browser.siteStyleHost {
                SiteStyleEditor(host: host, css: browser.siteStyle(for: host),
                                hiddenElements: browser.hiddenSiteElements(for: host),
                                font: browser.siteStyleFont(for: host), accent: browser.siteStyleAccent(for: host))
                    .environment(browser)
            }
        }
        // A light tap when a download lands, like Safari's downloads button bounce.
        .sensoryFeedback(.success, trigger: browser.downloads.lastFinished)
        // Page dialogs, permission requests and logins, one at a time.
        .modifier(WebPromptAlert())
        .overlay { ToastOverlay() }
        // Neutral chrome, like Safari. A space's colour only tints the sidebar's background.
        .tint(.primary)
    }
}

extension RootView {
    /// The open article, for whichever presentation Reader is using.
    private func readerBinding(fullScreen: Bool) -> Binding<ReaderArticle?> {
        Binding {
            readerSwapping || readerFullScreen != fullScreen ? nil : browser.readerArticle
        } set: { article in
            // Only a real dismissal (Close, or swiping the sheet away) closes Reader.
            guard article == nil, !readerSwapping, readerFullScreen == fullScreen else { return }
            browser.readerArticle = nil
        }
    }

    /// Takes Reader down from one presentation without animation, then puts it up in the other
    /// once UIKit has finished, since it can't present while a dismissal is still running.
    private func swapReaderPresentation() {
        guard browser.readerArticle != nil else { return }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { readerSwapping = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            withTransaction(t) { readerSwapping = false }
        }
    }
}

/// Shows the selected tab's web view, or the start page when there's no tab.
struct WebContentView: View {
    @Environment(BrowserState.self) private var browser
    @AppStorage("ark.home.theme") private var homeTheme = "off"
    var topObscuredInset: CGFloat = 0
    var bottomObscuredInset: CGFloat = 0

    var body: some View {
        if let tabs = browser.currentSpace.activeSplitMembers, let split = browser.currentSpace.splitPair {
            MobileSplitView(split: split, members: tabs) { tab in
                page(tab, topInset: 0, bottomInset: 0, onPageTap: { browser.focusSplitPane(tab) })
            }
            .padding(.top, topObscuredInset)
            .padding(.bottom, bottomObscuredInset)
            .background(Color(.systemBackground))
        } else if let tab = browser.currentTab {
            page(tab, topInset: topObscuredInset, bottomInset: bottomObscuredInset)
                .transition(Motion.tabPush(forward: browser.lastTabSwipeForward))
        } else {
            StartPage()
        }
    }

    private func page(_ tab: BrowserTab, topInset: CGFloat, bottomInset: CGFloat, onPageTap: (() -> Void)? = nil) -> some View {
        // Track this even when the session pool can satisfy the request from memory.
        let profileID = browser.currentSpace.websiteProfileID
        let session = browser.session(for: tab)
        return WebViewHost(session: session, topObscuredInset: topInset,
                    bottomObscuredInset: bottomInset,
                    // Fixed footers ride above the bar, and drop down with it when it shrinks.
                    bottomCoveredInset: tab.isChromeCompact
                        ? min(bottomInset, BarMetrics.compactCoveredInset) : bottomInset,
                    onPageTap: onPageTap)
            .accessibilityHidden(browser.pageCaptureMode(of: tab) != nil)
            .id(ObjectIdentifier(session.webView))
            .id(profileID)
            .overlay {
                if tab.url == nil, !tab.isLoading, homeTheme != "off" {
                    MobileHomeBackground().allowsHitTesting(false)
                }
            }
            .overlay {
                if let error = tab.loadError {
                    ErrorPage(tab: tab, error: error).transition(.opacity)
                }
            }
            .animation(Motion.snappy, value: tab.loadError)
            // A tab that hasn't loaded yet shows its last picture, not a blank page.
            .overlay {
                if tab.isAwaitingFirstPaint, let image = browser.thumbnails[tab.id] {
                    Color.clear
                        // Runs under the status bar like the page it stands in for, rather than
                        // being pushed below it.
                        .overlay(alignment: .top) {
                            Image(uiImage: image).resizable().scaledToFill()
                                .ignoresSafeArea(.container, edges: .vertical)
                        }
                        .clipped()
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(Motion.snappy, value: tab.isAwaitingFirstPaint)
            .overlay {
                if let mode = browser.pageCaptureMode(of: tab) {
                    PageCapturePicker(mode: mode, topInset: topInset, bottomInset: bottomInset,
                                      cancel: { browser.cancelPageCapture(of: tab) },
                                      copy: { browser.copyPageArea($0, of: tab) },
                                      copyElement: {
                                          if mode == .hideElement { browser.hideSiteElement(at: $0, of: tab) }
                                          else { browser.copyPageElement(at: $0, of: tab) }
                                      })
                        .onDisappear { browser.cancelPageCapture(of: tab) }
                }
            }
    }
}

extension View {
    /// Runs the page's background colour out under the system's bars, like Safari, and matches the
    /// status items to it so they stay readable whatever the app's own appearance.
    func pageColoredSurroundings(_ tab: BrowserTab?, isEnabled: Bool = true, galleryIsUp: Bool = false) -> some View {
        let color = isEnabled && !galleryIsUp ? tab?.pageBackground : nil
        // One colour view whose colour changes, rather than one view swapped for another, so the
        // gallery's grey blends into the page's colour over a zoom instead of cutting.
        let fill: Color = galleryIsUp ? Color(.systemGroupedBackground) : color.map { Color(cgColor: $0) } ?? .clear
        return self
            .background { fill.ignoresSafeArea() }
            .toolbarColorScheme(color.map { $0.isLight ? .light : .dark }, for: .navigationBar)
    }
}

private extension CGColor {
    var isLight: Bool {
        var white: CGFloat = 1
        UIColor(cgColor: self).getWhite(&white, alpha: nil)
        return white > 0.5
    }
}

/// Empty state: big plus, plus favourites for one-tap access.
struct StartPage: View {
    @Environment(BrowserState.self) private var browser

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            FavoritesGrid(favorites: browser.favorites.sorted { $0.order < $1.order }, compact: false,
                          onOpen: { browser.openFavorite($0.url) },
                          onRename: { _ in }, onRemove: { browser.removeFavorite($0) })
                .frame(maxWidth: 420)
            Button { browser.presentNewTab() } label: {
                Label("New Tab", systemImage: "plus")
                    .font(.headline)
                    .padding(.horizontal, 20).padding(.vertical, 12)
            }
            .buttonStyle(.glass)
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { MobileHomeBackground() }
    }
}

enum SpacePalette {
    static let colors: [Color] = [.indigo, .orange, .teal, .pink, .green, .purple]
    static func color(_ i: Int) -> Color { colors[((i % colors.count) + colors.count) % colors.count] }
    /// The sidebar's tint for a space. Private is a neutral grey, like Safari's dark private bar.
    @MainActor static func color(for space: Space) -> Color { space.isPrivate ? .gray : color(space.colorIndex) }
    /// How strongly that tint washes the sidebar and the background around the page. Just a hint.
    static let surfaceOpacity = 0.08
}

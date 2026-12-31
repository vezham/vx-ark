import AppKit
import SwiftUI
import BrowserCore

/// The welcome tab: a native page, not a web page, that Ark opens on first launch.
enum Welcome {
    static let url = URL(string: "ark://welcome")!
    static func isWelcome(_ url: URL?) -> Bool { url == Welcome.url }
}

/// The first-launch intro, in order. It plays on the real window, so nothing is swapped at the end:
/// liquid metal grows out of the page colour until it fills the window and the welcome title blurs
/// in, then the frame pulls slowly onto the page card while the metal slows to a crawl, the sidebar
/// arrives, and the getting-started page rises as the metal fades away.
enum IntroPhase: Int, Comparable {
    /// The metal grows from two sources until it fills the window, edge to edge under the traffic lights.
    case fill
    /// The frame pulls in onto the page card on a long ease, the metal still in full colour but
    /// slowing to a crawl as the page lands.
    case settle
    /// The frame takes the space's tint and the sidebar's contents come in.
    case sidebar
    /// The page's title and cards rise while the metal fades to nothing.
    case cards

    static func < (a: IntroPhase, b: IntroPhase) -> Bool { a.rawValue < b.rawValue }

    /// When each phase starts, in seconds from the beginning; `nil` is the end.
    static let timeline: [(IntroPhase?, Double)] = [(.settle, 5.8), (.sidebar, 7.9), (.cards, 8.4), (nil, 11.2)]
    /// The welcome title blurs in once the metal has spread across most of the window.
    static let titleDelay = 2.7
    /// The frame's pull onto the page card: fast at first, then a crawl as it lands.
    static let settleDuration = 4.4
    static var settleCurve: Animation { .timingCurve(0.45, 0, 0.12, 1, duration: settleDuration) }
    /// The metal fading out under the rising page.
    static let fadeDuration = 2.6
}

extension Browser {
    var presentsSetup: Bool {
        #if ARK_LAB
        // The Ark Lab harness drives the individual gallery cards.
        return false
        #else
        return !isPrivateWindow && activeSplit == nil && Welcome.isWelcome(currentTab?.url)
        #endif
    }

    func finishSetup() {
        guard presentsSetup, let welcome = currentTab, !setupFlow.busy else { return }
        WelcomeFilm.shared.pause()
        // This isn't a user closing the last window. Return to their tabs, or the native new tab bar.
        guard library.close(welcome, archiveOnClose: false) else { return }
        if currentTab == nil { showCommandBar(.newTab) }
    }

    /// Before the sidebar's turn: its contents and the space tint wait.
    var isIntroHoldingSidebar: Bool { intro.map { $0 < .sidebar } ?? false }

    /// Opens the welcome tab (or goes to the one already open), optionally playing the intro.
    func openWelcome(playingIntro: Bool) {
        guard !isPrivateWindow else { return }
        Preferences.hasSeenWelcome = true
        let space = currentSpace.isPrivate ? regularSpaces[0] : currentSpace
        if let existing = space.allTabs.first(where: { lists($0) && Welcome.isWelcome($0.url) }) {
            select(existing)
        } else {
            // Inserted without a URL so no web page is made for it, then marked as the welcome tab.
            let tab = library.insertTab(url: nil, in: space, for: self)
            tab.url = Welcome.url
            tab.title = "Welcome"
            select(tab)
        }
        #if ARK_LAB
        if playingIntro { playIntro() }
        #else
        commandBar = nil
        if !setupFlow.busy { setupFlow = ArkSetup(opening: playingIntro) }
        #endif
    }

    /// Runs the intro's phases. Waits for the window to be on screen so the start isn't missed.
    func playIntro() {
        introTask?.cancel()
        guard !Motion.reduced else { intro = nil; return }
        commandBar = nil
        intro = .fill
        introTask = Task { @MainActor [weak self] in
            var waited = 0
            while self?.nsWindow?.isVisible != true, waited < 40 {
                try? await Task.sleep(for: .milliseconds(50))
                waited += 1
            }
            // A beat on the orb before anything moves.
            try? await Task.sleep(for: .milliseconds(250))
            let start = ContinuousClock.now
            for (phase, at) in IntroPhase.timeline {
                try? await Task.sleep(until: start + .milliseconds(Int(at * 1000)), clock: .continuous)
                guard !Task.isCancelled, let self else { return }
                self.intro = phase
            }
        }
    }

    /// A click or a key during the intro jumps to the end.
    func skipIntro() {
        introTask?.cancel()
        introTask = nil
        withAnimation(Motion.snappy) { intro = nil }
    }

    /// The page card's frame in the window, top-left origin, for the intro to settle onto.
    func pageCardFrame() -> CGRect? {
        guard let view = pageCardView, let content = view.window?.contentView else { return nil }
        let r = view.convert(view.bounds, to: content)
        guard r.width > 0, r.height > 0 else { return nil }
        let top = content.isFlipped ? r.minY : content.bounds.height - r.maxY
        return CGRect(x: r.minX, y: top, width: r.width, height: r.height)
    }
}

/// Marks the page card's place so the intro can find it in window coordinates.
struct PageCardMarker: NSViewRepresentable {
    let browser: Browser

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        browser.pageCardView = v
        return v
    }

    func updateNSView(_ v: NSView, context: Context) {
        if browser.pageCardView !== v { browser.pageCardView = v }
    }
}

/// Sidebar content that waits for its turn in the intro, then slides in a beat after the row above.
private struct IntroArrival: ViewModifier {
    @Environment(Browser.self) private var browser
    let index: Int

    func body(content: Content) -> some View {
        let waiting = browser.isIntroHoldingSidebar
        content
            .opacity(waiting ? 0 : 1)
            .offset(x: waiting ? -14 : 0)
            .animation(waiting ? nil : Motion.spring.delay(Double(index) * 0.045), value: waiting)
    }
}

extension View {
    func introArrival(_ index: Int) -> some View { modifier(IntroArrival(index: index)) }
}

#if os(iOS)
import Foundation
import WebKit

/// Keeps at most `capacity` live web views. Least-recently-used sessions are frozen
/// (interactionState saved) and released; selecting their tab rebuilds them.
@MainActor
final class WebViewPool {
    let capacity: Int
    private(set) var sessions: [UUID: TabSession] = [:]
    private var lru: [UUID] = []
    private var contentRulesReady = false
    private var loadsWaitingForContentRules: [() -> Void] = []

    let configuration: WKWebViewConfiguration
    private var namedConfigurations: [UUID: WKWebViewConfiguration] = [:]
    /// Shared by every private tab, so they share a sign-in, like Safari's private tabs.
    /// Its data store is replaced when the last private tab closes, which throws its cookies and storage away.
    let privateConfiguration: WKWebViewConfiguration

    init(capacity: Int = 6) {
        self.capacity = capacity
        configuration = Self.makeConfiguration(store: .default())
        privateConfiguration = Self.makeConfiguration(store: .nonPersistent())
    }

    static func makeConfiguration(store: WKWebsiteDataStore) -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = store
        GlobalPrivacyControl.apply(!store.isPersistent || GlobalPrivacyControl.enabled, in: c.defaultWebpagePreferences)
        c.userContentController.addUserScript(PageActivity.script)
        c.userContentController.add(PageActivity.Handler { view, _, report in
            (view.navigationDelegate as? TabSession)?.updateActivity(report)
        }, contentWorld: PageActivity.world, name: PageActivity.messageName)
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = .all
        c.upgradeKnownHostsToHTTPS = true
        c.defaultWebpagePreferences.preferredContentMode = .mobile
        // Off, like Safari on iPhone. With it on, a site's fullscreen button blew up its own
        // player (the whole element) instead of handing the video to the system player. Off, sites
        // fall back to the video element's native fullscreen: AVKit's player, with
        // picture-in-picture, AirPlay and the system scrubber.
        c.preferences.isElementFullscreenEnabled = false
        // Videos can float in picture-in-picture from the system player, and keep playing when
        // you leave the app (the app has the audio background mode for this).
        c.allowsPictureInPictureMediaPlayback = true
        c.allowsAirPlayForMediaPlayback = true
        // Say "Safari" like Safari does. WKWebView's default user agent leaves out the
        // "Version/… Safari/…" tokens, and some sites (Google among them) then serve older,
        // plainer pages or warn that the browser isn't supported.
        c.applicationNameForUserAgent = SafariUserAgent.mobileApplicationName
        return c
    }

    func session(for tab: BrowserTab, browser: BrowserState) -> TabSession {
        touch(tab.id)
        if let s = sessions[tab.id] { return s }
        let profileID = browser.websiteProfileID(for: tab)
        if tab.websiteSessionProfileID != profileID {
            tab.interactionState = nil
            tab.websiteSessionProfileID = nil
        }
        let config = tab.isPrivate ? privateConfiguration : regularConfiguration(for: profileID)
        let s = TabSession(tab: tab, configuration: config,
                           browser: browser)
        sessions[tab.id] = s
        tab.hasLiveMobilePage = true
        evictIfNeeded(keeping: tab.id, settings: browser.settings, split: browser.currentSpace.activeSplitMembers == nil ? nil : browser.currentSpace.splitPair)
        return s
    }

    func regularConfiguration(for profileID: UUID?) -> WKWebViewConfiguration {
        guard let profileID else { return configuration }
        if let existing = namedConfigurations[profileID] { return existing }
        let configuration = Self.makeConfiguration(store: WKWebsiteDataStore(forIdentifier: profileID))
        namedConfigurations[profileID] = configuration
        return configuration
    }

    func deleteWebsiteDataStore(for profileID: UUID) async {
        let store = namedConfigurations.removeValue(forKey: profileID)?.websiteDataStore
            ?? WKWebsiteDataStore(forIdentifier: profileID)
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    /// Runs `load` once the content rule lists are installed, so a tab restored at launch can't
    /// slip through unblocked while they're still being looked up.
    func afterContentRules(_ load: @escaping () -> Void) {
        if contentRulesReady { load(); return }
        loadsWaitingForContentRules.append(load)
        // Compiling can take a while on a phone. A page without blocking beats a blank one.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.markContentRulesReady()
        }
    }

    func markContentRulesReady() {
        contentRulesReady = true
        let waiting = loadsWaitingForContentRules
        loadsWaitingForContentRules = []
        waiting.forEach { $0() }
    }

    /// Registers a session created by WebKit for a popup (window.open).
    func adopt(_ session: TabSession, settings: BrowserSettings, keeping split: TabSplitPair?) {
        sessions[session.tab.id] = session
        session.tab.hasLiveMobilePage = true
        touch(session.tab.id)
        evictIfNeeded(keeping: session.tab.id, settings: settings, split: split)
    }

    func existingSession(for id: UUID) -> TabSession? { sessions[id] }

    func remove(_ id: UUID) {
        sessions[id]?.webView.stopLoading()
        sessions[id]?.tab.hasLiveMobilePage = false
        sessions[id] = nil
        lru.removeAll { $0 == id }
    }

    func resetSession(for id: UUID) {
        sessions[id]?.retire()
        remove(id)
    }

    /// The Private space closed: forget everything its tabs stored.
    func resetPrivateStore() {
        for (id, s) in sessions where s.tab.isPrivate { remove(id) }
        // Web views copy the configuration when they're made, so the next private tab gets a
        // fresh store and keeps the same blockers and scripts.
        privateConfiguration.websiteDataStore = .nonPersistent()
    }

    func freezeAll() {
        sessions.values.forEach { $0.freeze() }
    }

    private func touch(_ id: UUID) {
        lru.removeAll { $0 == id }
        lru.append(id)
    }

    private func evictIfNeeded(keeping id: UUID, settings: BrowserSettings, split: TabSplitPair?) {
        while lru.count > capacity, let victim = lru.first(where: { candidate in
            guard candidate != id, split?.contains(candidate) != true, let session = sessions[candidate] else { return false }
            return !session.hasPageActivity && !settings.keepsAwake(session.tab)
        }) {
            sessions[victim]?.freeze()
            remove(victim)
        }
    }
}
/// User agent strings that match Safari on this OS version.
enum SafariUserAgent {
    static var version: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)"
    }

    /// Appended to WebKit's mobile UA ("Mozilla/5.0 (iPhone; …) AppleWebKit/605.1.15 (KHTML, like Gecko)").
    static var mobileApplicationName: String { "Version/\(version) Mobile/15E148 Safari/604.1" }

    /// What Safari sends when it asks for the desktop site (the same as Safari on a Mac).
    static var desktop: String {
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(version) Safari/605.1.15"
    }
}
#endif

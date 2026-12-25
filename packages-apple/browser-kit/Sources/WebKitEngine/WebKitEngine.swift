#if os(macOS)
import AppKit
import Security
import WebKit
import OSLog
import BrowserEngine
import BrowserCore

let engineLog = Logger(subsystem: "app.vezham.ark", category: "webkit")

/// The WebKit engine: every page is a WKWebView, the same engine Safari uses.
///
/// Blocking uses BrowserCore's AdGuard-derived content rule lists and DuckDuckGo's autoconsent,
/// exactly like the iOS app.
@MainActor
public final class WebKitEngine: BrowserEngine, CallAudioConfigurable, WebNotificationsConfigurable {
    public static let pageFrameRateKey = PageFrameRate.preference
    public static func refreshPageFrameRate() { PageFrameRate.update() }
    public static let siteNotificationsEnabledKey = "ark.notifications.enabled"
    public static var siteNotificationsEnabled: Bool {
        UserDefaults.standard.object(forKey: siteNotificationsEnabledKey) as? Bool ?? true
    }
    public static let askDownloadFolderKey = "ark.downloads.askFolder"
    public static let downloadsFolderKey = "ark.downloads.folder"
    public let info: EngineInfo
    public var notificationPermissions: [String: Bool] = [:]
    private let notificationControllers = NSHashTable<WKUserContentController>.weakObjects()

    public func notificationClicked(_ id: String, on page: any EnginePage) {
        guard let page = page as? WebKitPage, !page.isClosed,
              WebNotifications.Handler.cleanID(id) != nil else { return }
        page.webView.evaluateJavaScript("window.\(WebNotifications.eventFunction)?.('\(id)', 'click')", in: nil, in: .page) { _ in }
    }
    public var downloadsDirectory: URL
    public var linkPreviewModifier: LinkPreviewModifier = .defaultValue
    public var developerToolsEnabled = false {
        didSet {
            for c in [standardConfiguration, ephemeralConfiguration] { Self.setDeveloperExtras(developerToolsEnabled, on: c) }
            for configuration in namedConfigurations.values {
                Self.setDeveloperExtras(developerToolsEnabled, on: configuration)
            }
            for page in livePages.values.compactMap(\.page) {
                Self.setDeveloperExtras(developerToolsEnabled, on: page.webView.configuration)
            }
        }
    }

    /// WebKit only offers Inspect Element in the context menu with this preference on. It has no
    /// public setter; Safari's Develop menu can inspect Ark's pages either way (`isInspectable`).
    private static func setDeveloperExtras(_ on: Bool, on configuration: WKWebViewConfiguration) {
        configuration.preferences.setValue(on, forKey: "developerExtrasEnabled")
    }

    /// Ark's own mic processing for calls (Resources/call-audio.js) instead of Apple's voice
    /// processing, which lets echo through and over-boosts some audio interfaces. Applies to pages
    /// loaded after it changes.
    public var callAudioProcessing = true {
        didSet { if callAudioProcessing != oldValue { for controller in allContentControllers { install(on: controller, rules: false) } } }
    }
    /// Settings › General. Native media controls accept Space and arrow keys when enabled.
    public var videoKeyControls = false {
        didSet {
            guard videoKeyControls != oldValue else { return }
            for controller in allContentControllers { install(on: controller, rules: false) }
            let enabled = videoKeyControls
            for page in livePages.values.compactMap(\.page) {
                Task { [weak self, weak page] in
                    guard let self, let page, self.videoKeyControls == enabled else { return }
                    let script = enabled ? VideoKeyControls.source : VideoKeyControls.off
                    _ = try? await page.evaluate(script, inFrame: nil, inWorld: VideoKeyControls.worldName)
                    for frame in page.registeredFrameIDs {
                        guard self.videoKeyControls == enabled else { return }
                        _ = try? await page.evaluate(script, inFrame: frame, inWorld: VideoKeyControls.worldName)
                    }
                }
            }
        }
    }
    /// Middle-button autoscroll on Mac pages, applied to existing and future documents.
    public var autoScrollEnabled = UserDefaults.standard.bool(forKey: "ark.autoscroll") {
        didSet {
            guard autoScrollEnabled != oldValue else { return }
            UserDefaults.standard.set(autoScrollEnabled, forKey: "ark.autoscroll")
            for controller in allContentControllers { install(on: controller, rules: false) }
            let enabled = autoScrollEnabled
            for page in livePages.values.compactMap(\.page)
            where !isolatedPopupControllers.contains(ObjectIdentifier(page.webView.configuration.userContentController)) {
                Task { [weak self, weak page] in
                    guard let self, let page, self.autoScrollEnabled == enabled else { return }
                    _ = try? await page.evaluate(enabled ? ArkAutoScroll.script : ArkAutoScroll.off,
                                                 inFrame: nil, inWorld: ArkAutoScroll.worldName)
                }
            }
        }
    }
    /// Let the system provider handle sign-ins without competing Ark suggestions
    /// or save prompts. Preserve the person's individual Ark settings.
    public static let systemAutoFillKey = "ark.passwords.preferSystemAutoFill"
    public var prefersSystemAutoFill = UserDefaults.standard.bool(forKey: WebKitEngine.systemAutoFillKey) {
        didSet {
            guard prefersSystemAutoFill != oldValue else { return }
            UserDefaults.standard.set(prefersSystemAutoFill, forKey: Self.systemAutoFillKey)
            refreshPasswordCapture()
            if #available(macOS 15.4, *) { webExtensions?.broadcastPasswordSavingChange() }
        }
    }

    /// Offer to save submitted sign-ins on persistent Mac pages.
    public var passwordCaptureEnabled = UserDefaults.standard.object(forKey: PasswordCapture.preference) as? Bool ?? true {
        didSet {
            guard passwordCaptureEnabled != oldValue else { return }
            UserDefaults.standard.set(passwordCaptureEnabled, forKey: PasswordCapture.preference)
            refreshPasswordCapture()
            if #available(macOS 15.4, *) { webExtensions?.broadcastPasswordSavingChange() }
        }
    }
    var passwordCaptureSuppressedByExtension = false {
        didSet { if oldValue != passwordCaptureSuppressedByExtension { refreshPasswordCapture() } }
    }
    public var passwordCaptureEffective: Bool {
        passwordCaptureEnabled && !prefersSystemAutoFill && !passwordCaptureSuppressedByExtension
    }

    private func refreshPasswordCapture() {
        for controller in allContentControllers { install(on: controller, rules: false) }
        let enabled = passwordCaptureEffective
        for page in livePages.values.compactMap(\.page) where page.webView.configuration.websiteDataStore.isPersistent {
            Task { [weak self, weak page] in
                guard let self, let page, self.passwordCaptureEffective == enabled else { return }
                _ = try? await page.evaluate("window.__arkSavePasswords = \(enabled ? "true" : "false");", inFrame: nil, inWorld: "ark.password-capture")
            }
        }
    }
    /// Apply to newly created page views; existing views also follow on their next navigation
    /// where WebKit exposes a per-navigation autoplay policy.
    public var videosWaitForClick = UserDefaults.standard.bool(forKey: "ark.video.waitForClick") {
        didSet {
            guard videosWaitForClick != oldValue else { return }
            UserDefaults.standard.set(videosWaitForClick, forKey: "ark.video.waitForClick")
            let policy: WKAudiovisualMediaTypes = AudioBench.isEnabled ? [] : (videosWaitForClick ? .all : .audio)
            for configuration in [standardConfiguration, ephemeralConfiguration] + Array(namedConfigurations.values) {
                configuration.mediaTypesRequiringUserActionForPlayback = policy
            }
            for page in livePages.values.compactMap(\.page) {
                page.webView.configuration.mediaTypesRequiringUserActionForPlayback = policy
            }
        }
    }
    /// A frame may register after the preference changed while it was loading.
    func syncVideoKeys(in page: WebKitPage, frameID: String) {
        Task { [weak self, weak page] in
            guard let self, let page else { return }
            let script = self.videoKeyControls ? VideoKeyControls.source : VideoKeyControls.off
            _ = try? await page.evaluate(script, inFrame: frameID, inWorld: VideoKeyControls.worldName)
        }
    }
    /// Settings › Audio. Pages read it about once a second while a call runs, so changes apply live;
    /// switching processing to the system's applies to pages loaded after.
    public var callAudio = CallAudioTuning() {
        didSet { callAudioProcessing = callAudio.processing == .ark }
    }
    public var onCallAudioStats: ((CallAudioStats) -> Void)?
    public var darkPagesEnabled = UserDefaults.standard.bool(forKey: "ark.darkPages") {
        didSet {
            guard darkPagesEnabled != oldValue else { return }
            UserDefaults.standard.set(darkPagesEnabled, forKey: "ark.darkPages")
            for controller in allContentControllers { install(on: controller, rules: false) }
            for page in livePages.values.compactMap(\.page) { page.updateDarkPages(enabled: darkPagesEnabled) }
        }
    }
    private let darkPageChoicesKey = "ark.darkPages.siteChoices"

    func darkPageChoice(for host: String) -> Bool? {
        UserDefaults.standard.dictionary(forKey: darkPageChoicesKey)?[host] as? Bool
    }

    func setDarkPageChoice(_ choice: Bool?, host: String) {
        var choices = UserDefaults.standard.dictionary(forKey: darkPageChoicesKey) ?? [:]
        choices[host] = choice
        UserDefaults.standard.set(choices, forKey: darkPageChoicesKey)
        for page in livePages.values.compactMap(\.page) where page.profile != .ephemeral && page.darkPageHost == host {
            page.applyDarkPageChoice(choice)
        }
    }
    public var meetDocumentPiPEnabled = UserDefaults.standard.bool(forKey: "ark.meetDocumentPiP") {
        didSet {
            guard meetDocumentPiPEnabled != oldValue else { return }
            UserDefaults.standard.set(meetDocumentPiPEnabled, forKey: "ark.meetDocumentPiP")
            for controller in allContentControllers { install(on: controller, rules: false) }
            if !meetDocumentPiPEnabled {
                for page in livePages.values.compactMap(\.page) {
                    guard let url = page.state.url, url.scheme?.lowercased() == "https",
                          url.host()?.lowercased() == "meet.google.com" else { continue }
                    Task { [weak page] in
                        _ = try? await page?.evaluate("if (location.protocol === 'https:' && location.hostname === 'meet.google.com') window.dispatchEvent(new CustomEvent('__arkDocumentPiPDisable'));", inWorld: "page")
                    }
                }
            }
        }
    }
    private static let callAudioScript: WKUserScript? = {
        guard let url = Bundle.module.url(forResource: "call-audio", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return WKUserScript(source: "{\n" + PageBridge.pageHelper + "\n" + source + "\n}",
                            injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
    }()

    private let standardConfiguration: WKWebViewConfiguration
    private var ephemeralConfiguration: WKWebViewConfiguration
    private var namedConfigurations: [UUID: WKWebViewConfiguration] = [:]
    /// For pages the app renders (Reader): no storage, no JavaScript, no rules or scripts.
    private let staticConfiguration: WKWebViewConfiguration
    private var ruleLists: [WKContentRuleList] = []
    private var blocking = BlockingConfiguration(isEnabled: false, ruleGroups: [], allowlist: [], declineCookieBanners: false)
    /// Pages that are alive, to reach their content controllers and map script messages back.
    private var livePages: [ObjectIdentifier: WeakPage] = [:]

    /// Includes private pages, popups and extension panels that have no corresponding tab.
    /// Expose only aggregate activity, never the pages or their contents.
    public var livePageActivity: (capturing: Bool, playing: Bool, unsavedInput: Bool) {
        var capturing = false, playing = false, unsavedInput = false
        for entry in livePages.values {
            guard let state = entry.page?.state else { continue }
            capturing = capturing || state.isCapturing || state.isCapturingMedia
                || state.camera != .off || state.microphone != .off
            playing = playing || state.isPlayingMedia || state.isPlayingAudio
            unsavedInput = unsavedInput || state.hasUnsavedInput
        }
        return (capturing, playing, unsavedInput)
    }

    private var rulesReady = false
    private var waitingForRules: [() -> Void] = []
    let downloads = DownloadBridge()
    /// `WebKitExtensions` on macOS 15.4 and later. Typed loosely: stored properties can't be gated by OS version.
    private let extensionSupport: AnyObject?
    @available(macOS 15.4, *)
    var webExtensions: WebKitExtensions? { extensionSupport as? WebKitExtensions }
    #if DEBUG
    /// Debug checks: each loaded extension's id, name, popup page and manifest.
    public func debugExtensionPopups() -> [(id: String, name: String, popup: URL?, manifest: [String: Any], errors: [String])] {
        if #available(macOS 15.4, *) { return webExtensions?.debugPopups() ?? [] }
        return []
    }
    #endif

    public init(downloadsDirectory: URL = URL.downloadsDirectory) {
        if downloadsDirectory.standardizedFileURL == URL.downloadsDirectory.standardizedFileURL,
           let path = UserDefaults.standard.string(forKey: Self.downloadsFolderKey), !path.isEmpty {
            self.downloadsDirectory = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            self.downloadsDirectory = downloadsDirectory
        }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var caps: EngineCapabilities = [.contentBlocking, .isolatedScripts, .sessionRestore, .pageZoom, .findInPage, .developerTools]
        if let task = SecTaskCreateFromSelf(nil),
           SecTaskCopyValueForEntitlement(task, "com.apple.developer.web-browser.public-key-credential" as CFString, nil) as? Bool == true {
            caps.insert(.passkeys)
        }
        standardConfiguration = Self.makeConfiguration(store: .default())
        ephemeralConfiguration = Self.makeConfiguration(store: .nonPersistent())
        // Extensions only reach web views made from a configuration that already has the controller.
        if #available(macOS 15.4, *) {
            let ext = WebKitExtensions()
            standardConfiguration.webExtensionController = ext.controller
            ephemeralConfiguration.webExtensionController = ext.controller
            extensionSupport = ext
            caps.insert(.webExtensions)
        } else {
            extensionSupport = nil
        }
        info = EngineInfo(id: "webkit", name: "WebKit", version: "macOS \(os.majorVersion).\(os.minorVersion)", capabilities: caps)
        staticConfiguration = Self.makeConfiguration(store: .nonPersistent())
        staticConfiguration.defaultWebpagePreferences.allowsContentJavaScript = false
        downloads.engine = self
        if #available(macOS 15.4, *) { webExtensions?.engine = self }
    }

    public func rememberDownloadsDirectory(_ folder: URL) {
        downloadsDirectory = folder
        UserDefaults.standard.set(folder.path, forKey: Self.downloadsFolderKey)
    }

    static func makeConfiguration(store: WKWebsiteDataStore) -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = store
        c.upgradeKnownHostsToHTTPS = true
        // Sound waits for a click, as in Safari; muted video can still autoplay for previews and loops.
        c.mediaTypesRequiringUserActionForPlayback = AudioBench.isEnabled ? []
            : (UserDefaults.standard.bool(forKey: "ark.video.waitForClick") ? .all : .audio)
        c.defaultWebpagePreferences.preferredContentMode = .desktop
        // Sites' own fullscreen buttons (YouTube, Netflix) work on the Mac.
        c.preferences.isElementFullscreenEnabled = true
        c.preferences.isTextInteractionEnabled = true
        c.allowsAirPlayForMediaPlayback = true
        // WKWebView's default user agent leaves out Safari's "Version/… Safari/…" tokens, and some
        // sites then serve older pages or call the browser unsupported.
        c.applicationNameForUserAgent = SafariUserAgent.applicationName
        return c
    }

    // MARK: Pages

    public func makePage(options: PageOptions, delegate: any EnginePageDelegate) -> any EnginePage {
        if !options.allowsJavaScript {
            PageFrameRate.prepare(staticConfiguration.preferences)
            let page = WebKitPage(configuration: staticConfiguration, engine: self, profile: .ephemeral)
            PageFrameRate.register(page.webView)
            page.delegate = delegate
            if let url = options.url { page.load(url) }
            return page
        }
        var configuration = configuration(for: options.profile)
        if #available(macOS 15.4, *), let url = options.url, let own = webExtensions?.configuration(for: url) {
            configuration = own
        }
        PageFrameRate.prepare(configuration.preferences)
        let page = WebKitPage(configuration: configuration, engine: self, profile: options.profile)
        page.delegate = delegate
        if options.suppressAutomaticFocus {
            let selector = NSSelectorFromString("_setShouldSuppressFirstResponderChanges:")
            if page.webView.responds(to: selector) {
                typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
                unsafeBitCast(page.webView.method(for: selector), to: Setter.self)(page.webView, selector, true)
            }
        }
        register(page)
        if options.sessionState != nil || options.url != nil {
            afterRules { [weak page] in
                guard let page else { return }
                if let state = options.sessionState {
                    page.restore(state, fallback: options.url)
                } else if let url = options.url {
                    page.load(url)
                }
            }
        }
        return page
    }

    /// A popup WebKit asked for. It must be built from WebKit's own configuration.
    func makePopup(configuration: WKWebViewConfiguration, opener: WebKitPage, isolated: Bool = false) -> WebKitPage {
        if isolated { configuration.userContentController = WKUserContentController() }
        PageFrameRate.prepare(configuration.preferences)
        let page = WebKitPage(configuration: configuration, engine: self, profile: opener.profile)
        if isolated { isolatedPopupControllers.insert(ObjectIdentifier(configuration.userContentController)) }
        register(page, isolated: isolated)
        return page
    }

    private var isolatedPopupControllers: Set<ObjectIdentifier> = []

    func register(_ page: WebKitPage, isolated: Bool = false) {
        PageFrameRate.register(page.webView)
        livePages[ObjectIdentifier(page.webView)] = WeakPage(page: page)
        livePages = livePages.filter { $0.value.page != nil }
        // A popup can bring its own content controller; give it the current rules and scripts.
        if !isolated { install(on: page.webView.configuration.userContentController) }
        if #available(macOS 15.4, *), !isolated, page.webView.configuration.webExtensionController != nil {
            webExtensions?.pageOpened(page)
        }
    }

    private func configuration(for profile: BrowsingProfile) -> WKWebViewConfiguration {
        switch profile {
        case .standard: return standardConfiguration
        case .ephemeral: return ephemeralConfiguration
        case .named(let id):
            if let existing = namedConfigurations[id] { return existing }
            let configuration = Self.makeConfiguration(store: WKWebsiteDataStore(forIdentifier: id))
            Self.setDeveloperExtras(developerToolsEnabled, on: configuration)
            // vx-bot/NOTE: Extensions are shared across profiles; website cookies and storage stay in this profile's store.
            if #available(macOS 15.4, *) { configuration.webExtensionController = webExtensions?.controller }
            namedConfigurations[id] = configuration
            return configuration
        }
    }

    func shouldPreviewLink(on flags: NSEvent.ModifierFlags) -> Bool {
        let flags = flags.intersection([.option, .shift, .command, .control])
        return switch linkPreviewModifier {
        case .option: flags == [.option]
        case .shift: flags == [.shift]
        case .optionShift: flags == [.option, .shift]
        case .optionCommand: flags == [.option, .command]
        case .disabled: false
        }
    }

    func unregister(_ page: WebKitPage) {
        livePages[ObjectIdentifier(page.webView)] = nil
        let isolated = isolatedPopupControllers.remove(ObjectIdentifier(page.webView.configuration.userContentController)) != nil
        if #available(macOS 15.4, *), !isolated { webExtensions?.pageClosed(page) }
    }

    func extensionPageChanged(_ page: WebKitPage) {
        if #available(macOS 15.4, *) { webExtensions?.pageChanged(page) }
    }

    // MARK: Extensions

    public func extensionSessionsChanged() {
        if #available(macOS 15.4, *) { webExtensions?.sessionsChanged() }
    }

    public func extensionHistoryEvent(kind: String, detail: [String: Any]) {
        if #available(macOS 15.4, *) { webExtensions?.historyEvent(kind: kind, detail: detail) }
    }

    public func extensionBookmarkEvent(kind: String, id: String, detail: [String: Any]) {
        if #available(macOS 15.4, *) { webExtensions?.bookmarkEvent(kind: kind, id: id, detail: detail) }
    }

    public func extensionReadingListEvent(kind: String, detail: [String: Any]) {
        if #available(macOS 15.4, *) { webExtensions?.readingListEvent(kind: kind, detail: detail) }
    }

    public var hasExtensionHistoryRecipients: Bool {
        if #available(macOS 15.4, *) { return webExtensions?.hasHistoryRecipients ?? false }
        return false
    }

    public func extensionNotificationClicked(extensionID: String, notificationID: String) {
        if #available(macOS 15.4, *) { webExtensions?.notificationClicked(extensionID: extensionID, notificationID: notificationID) }
    }

    public var extensions: [EngineExtension] {
        if #available(macOS 15.4, *) { return webExtensions?.loaded ?? [] }
        return []
    }

    public var extensionHost: (any EngineExtensionHost)? {
        get {
            if #available(macOS 15.4, *) { return webExtensions?.host }
            return nil
        }
        set {
            if #available(macOS 15.4, *) { webExtensions?.host = newValue }
        }
    }

    public func loadInstalledExtensions() async -> [String] {
        await loadInstalledExtensions(folders: [], includeApps: true)
    }

    public func loadInstalledExtensions(folders: [ExtensionFolder], includeApps: Bool) async -> [String] {
        guard #available(macOS 15.4, *), let ext = webExtensions else { return ["needs macOS 15.4"] }
        let problems = await ext.loadInstalled(folders: folders, includeApps: includeApps)
        for controller in allContentControllers { install(on: controller, rules: false) }
        if let script = ExternalMessageScript.make(ext.externalMessageListings) {
            for page in livePages.values.compactMap(\.page) {
                guard !page.isClosed,
                      !isolatedPopupControllers.contains(ObjectIdentifier(page.webView.configuration.userContentController)) else { continue }
                page.webView.evaluateJavaScript(script.source, completionHandler: nil)
            }
        }
        return problems
    }

    public func unloadExtensions() {
        if #available(macOS 15.4, *) { webExtensions?.unloadAll() }
        for controller in allContentControllers { install(on: controller, rules: false) }
    }

    public func extensionAllowedInPrivate(id: String) -> Bool { WebKitExtensionsPrivacy.isAllowed(id) }

    @discardableResult public func setExtension(id: String, allowedInPrivate: Bool) -> String? {
        WebKitExtensionsPrivacy.set(id, allowed: allowedInPrivate)
        if #available(macOS 15.4, *) { return webExtensions?.applyPrivateAccess(id) }
        return nil
    }

    public func forgetExtension(id: String) {
        WebKitExtensionsPrivacy.set(id, allowed: false)
    }

    public func performAction(extensionID: String, for page: (any EnginePage)?, anchor: NSView?) {
        if #available(macOS 15.4, *) { webExtensions?.performAction(extensionID: extensionID, for: page as? WebKitPage, anchor: anchor) }
    }

    public func extensionActionState(extensionID: String, for page: (any EnginePage)?) -> EngineActionState? {
        if #available(macOS 15.4, *) { return webExtensions?.actionState(extensionID: extensionID, for: page as? WebKitPage) }
        return nil
    }

    public func extensionWindowDidOpen(id: UUID, isPrivate: Bool) {
        if #available(macOS 15.4, *) { webExtensions?.windowOpened(id: id, isPrivate: isPrivate) }
    }

    public func extensionWindowDidClose(id: UUID, isPrivate: Bool) {
        if #available(macOS 15.4, *) { webExtensions?.windowClosed(id: id, isPrivate: isPrivate) }
    }

    public func pageDidBecomeActive(_ page: any EnginePage) {
        guard #available(macOS 15.4, *), let page = page as? WebKitPage else { return }
        webExtensions?.pageActivated(page)
    }

    public func pagePinDidChange(_ page: any EnginePage) {
        guard #available(macOS 15.4, *), let page = page as? WebKitPage else { return }
        webExtensions?.pagePinChanged(page)
    }

    func page(for webView: WKWebView) -> WebKitPage? { livePages[ObjectIdentifier(webView)]?.page }

    // MARK: Blocking

    public func applyBlocking(_ configuration: BlockingConfiguration) async {
        blocking = configuration
        let groups = Set(configuration.ruleGroups.compactMap(FilterGroup.init(rawValue:)))
        let lists = configuration.isEnabled
            ? await ContentBlocker.shared.lists(for: groups, allowlist: configuration.allowlist) : []
        guard blocking == configuration else { return }   // a newer call won
        ruleLists = lists
        for controller in allContentControllers { install(on: controller) }
        markRulesReady()
    }

    public func updateBlockingRules(force: Bool) async throws -> Date? {
        guard ContentBlocker.rulesBaseURL != nil else { return nil }
        let blocker = ContentBlocker.shared
        if force || blocker.needsUpdate {
            _ = try await blocker.update(groups: Set(FilterGroup.allCases))
            await applyBlocking(blocking)
        }
        return blocker.metadata.lastUpdated
    }

    /// Rule counts per group from the last download, for Settings.
    public var blockingRuleCount: Int {
        let meta = ContentBlocker.shared.metadata
        return blocking.ruleGroups.reduce(0) { $0 + (meta.ruleCounts[$1] ?? 0) }
    }

    var sendsGlobalPrivacyControl: Bool { blocking.globalPrivacyControl }

    private var allContentControllers: [WKUserContentController] {
        var seen = Set<ObjectIdentifier>()
        return ([standardConfiguration.userContentController, ephemeralConfiguration.userContentController]
            + livePages.values.compactMap { $0.page?.webView.configuration.userContentController })
            .filter { !isolatedPopupControllers.contains(ObjectIdentifier($0)) && seen.insert(ObjectIdentifier($0)).inserted }
    }

    private func install(on controller: WKUserContentController, rules: Bool = true) {
        // Audio script changes do not change blocking rules. Avoid sending
        // the same compiled lists back to every page process in that case.
        if rules {
            controller.removeAllContentRuleLists()
            ruleLists.forEach(controller.add)
        }
        controller.removeAllUserScripts()
        if #available(macOS 15.4, *),
           let listings = webExtensions?.externalMessageListings,
           let script = ExternalMessageScript.make(listings) {
            controller.addUserScript(script)
        }
        controller.removeScriptMessageHandler(forName: CookieBannerHandler.messageName, contentWorld: CookieBannerHandler.world)
        let cookieScripts = blocking.declineCookieBanners ? CookieBannerHandler.scripts(skipping: blocking.allowlist) : []
        if !cookieScripts.isEmpty {
            cookieScripts.forEach(controller.addUserScript)
            let handler = CookieBannerHandler { [weak self] webView in
                guard let page = self?.page(for: webView) else { return }
                page.delegate?.pageDidDeclineCookieBanner(page)
            }
            controller.add(handler, contentWorld: CookieBannerHandler.world, name: CookieBannerHandler.messageName)
        }
        controller.addUserScript(ImageBackdrop.userScript)
        controller.addUserScript(PageActivity.script)
        controller.addUserScript(PageActivity.hiddenFrameZoom)
        controller.addUserScript(ShortcutObservation.script)
        controller.removeScriptMessageHandler(forName: ShortcutObservation.name, contentWorld: ShortcutObservation.world)
        controller.add(ShortcutObservation.Handler { [weak self] webView, frame, report in
            self?.page(for: webView)?.shortcutObservationReceived(id: report.id, claimed: report.claimed)
            #if DEBUG
            if ProcessInfo.processInfo.environment["ARK_SHORTCUT_OBSERVATION_CHECK"] == "1",
               let path = ProcessInfo.processInfo.environment["ARK_SHORTCUT_OBSERVATION_REPORT"] {
                let result = "id=\(report.id.uuidString) claimed=\(report.claimed) mainFrame=\(frame.isMainFrame)\n"
                try? Data(result.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
            }
            #endif
        }, contentWorld: ShortcutObservation.world, name: ShortcutObservation.name)
        controller.removeScriptMessageHandler(forName: ContactFocus.name, contentWorld: ContactFocus.world)
        if controller !== ephemeralConfiguration.userContentController {
            controller.addUserScript(ContactFocus.script)
            controller.addUserScript(ContactFocus.trackSelections)
            controller.add(ContactFocus.Handler { [weak self] webView, rect in
                guard UserDefaults.standard.bool(forKey: "ark.contacts.suggestions"),
                      let page = self?.page(for: webView) else { return }
                page.delegate?.page(page, didFocusContactField: rect)
            }, contentWorld: ContactFocus.world, name: ContactFocus.name)
        }
        controller.removeScriptMessageHandler(forName: PasswordCapture.name, contentWorld: PasswordCapture.world)
        if controller !== ephemeralConfiguration.userContentController {
            controller.addUserScript(PasswordCapture.script(enabled: passwordCaptureEffective))
            controller.add(PasswordCapture.Handler { [weak self] webView, frame, body in
                guard let self, self.passwordCaptureEffective, let page = self.page(for: webView), let url = webView.url,
                      let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                      let host = url.host()?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil,
                      frame.securityOrigin.protocol.lowercased() == scheme, frame.securityOrigin.host.lowercased() == host else { return }
                let port = url.port ?? (scheme == "https" ? 443 : 80)
                let framePort = frame.securityOrigin.port == 0 ? (scheme == "https" ? 443 : 80) : frame.securityOrigin.port
                guard port == framePort, let kind = body["kind"] as? String else { return }
                if kind == "settled" { page.delegate?.pagePasswordFormSettled(page); return }
                if kind == "name", let user = body["user"] as? String, !user.isEmpty, user.count <= 1024 {
                    page.delegate?.page(page, didSubmitUsername: user, origin: url)
                    return
                }
                guard kind == "submit", let user = body["user"] as? String, user.count <= 1024,
                      let password = body["password"] as? String, !password.isEmpty, password.count <= 4096 else { return }
                page.delegate?.page(page, didSubmitPassword: user, password: password, origin: url)
            }, contentWorld: PasswordCapture.world, name: PasswordCapture.name)
        }
        controller.addUserScript(PasswordFocus.script)
        controller.removeScriptMessageHandler(forName: PasswordFocus.name, contentWorld: PasswordFocus.world)
        controller.add(PasswordFocus.Handler { [weak self] webView, frame, rect, usernameOnly in
            guard let self, !self.prefersSystemAutoFill, webView.configuration.websiteDataStore.isPersistent,
                  let page = self.page(for: webView), let url = webView.url,
                  let scheme = url.scheme?.lowercased(), let host = url.host()?.lowercased(),
                  frame.securityOrigin.protocol.lowercased() == scheme,
                  frame.securityOrigin.host.lowercased() == host else { return }
            let port = url.port ?? (scheme == "https" ? 443 : scheme == "http" ? 80 : 0)
            let framePort = frame.securityOrigin.port == 0 ? (scheme == "https" ? 443 : scheme == "http" ? 80 : 0) : frame.securityOrigin.port
            guard port == framePort else { return }
            let frameID = page.rememberPasswordFrame(frame)
            page.delegate?.page(page, didFocusSignInField: rect, frameID: frameID, usernameOnly: usernameOnly)
        }, contentWorld: PasswordFocus.world, name: PasswordFocus.name)
        if darkPagesEnabled, let url = Bundle.module.url(forResource: "dark-pages", withExtension: "js"),
           let source = try? String(contentsOf: url, encoding: .utf8) {
            controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: false, in: PageActivity.world))
        }
        controller.removeScriptMessageHandler(forName: "officeDusk", contentWorld: PageActivity.world)
        controller.add(DarkPageHandler { [weak self] webView, frame, body in
            self?.page(for: webView)?.darkPageMessage(frame: frame, body: body)
        }, contentWorld: PageActivity.world, name: "officeDusk")
        controller.removeScriptMessageHandler(forName: PageActivity.messageName, contentWorld: PageActivity.world)
        controller.add(PageActivity.Handler { [weak self] webView, frameInfo, report in
            self?.page(for: webView)?.activityChanged(report, in: frameInfo)
        }, contentWorld: PageActivity.world, name: PageActivity.messageName)
        if meetDocumentPiPEnabled { controller.addUserScript(PageActivity.documentPiPPage) }
        if videoKeyControls { controller.addUserScript(VideoKeyControls.script) }
        if autoScrollEnabled { controller.addUserScript(ArkAutoScroll.userScript) }
        controller.removeScriptMessageHandler(forName: CallAudioHandler.name, contentWorld: .page)
        controller.removeScriptMessageHandler(forName: CallAudioHandler.name, contentWorld: PageBridge.world)
        controller.addUserScript(PageBridge.relay)
        // Start with no cached grants, including in private configurations; the
        // handler returns the authoritative state for each live page.
        controller.addUserScript(WebNotifications.script(saved: [:]))
        if !notificationControllers.contains(controller) {
            controller.addScriptMessageHandler(WebNotifications.Handler(page: { [weak self] in self?.page(for: $0) },
                                                                           saved: { [weak self] in self?.notificationPermissions ?? [:] }),
                                               contentWorld: PageBridge.world, name: WebNotifications.messageName)
            notificationControllers.add(controller)
        }
        if callAudioProcessing, let script = Self.callAudioScript {
            controller.addUserScript(script)
            controller.addScriptMessageHandler(CallAudioHandler(tuning: { [weak self] in self?.callAudio ?? CallAudioTuning() },
                                                               stats: { [weak self] in self?.onCallAudioStats?($0) }),
                                              contentWorld: PageBridge.world, name: CallAudioHandler.name)
        }
        if blocking.isEnabled, blocking.ruleGroups.contains(FilterGroup.ads.rawValue) {
            YouTubeAds.scripts(skipping: blocking.allowlist).forEach(controller.addUserScript)
        }
        if let fixes = SiteOptimisations.script { controller.addUserScript(fixes) }
        if !GlobalPrivacyControl.available, blocking.globalPrivacyControl || controller === ephemeralConfiguration.userContentController {
            controller.addUserScript(WKUserScript(source: Self.globalPrivacyControlScript, injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: false, in: .page))
        }
    }


    /// Global Privacy Control: sites that honour it treat the visitor as opted out of the sale or
    /// sharing of their data. Defined on the page's own Navigator so the page's scripts see it.
    private static let globalPrivacyControlScript = """
    (() => {
      try {
        if ('globalPrivacyControl' in Navigator.prototype) return;
        Object.defineProperty(Navigator.prototype, 'globalPrivacyControl', {
          get() { return true }, configurable: true, enumerable: true
        });
      } catch (e) {}
    })();
    """

    /// Restored tabs wait for the rule lists, so they can't load unblocked at launch.
    private func afterRules(_ work: @escaping () -> Void) {
        if rulesReady { work(); return }
        waitingForRules.append(work)
        // A page without blocking beats a blank one if compiling takes long.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.markRulesReady()
        }
    }

    private func markRulesReady() {
        rulesReady = true
        let waiting = waitingForRules
        waitingForRules = []
        waiting.forEach { $0() }
    }

    // MARK: Data

    public func websiteDataStore(for profile: BrowsingProfile) -> WKWebsiteDataStore {
        configuration(for: profile).websiteDataStore
    }

    public func clearCache(for profile: BrowsingProfile) async {
        await configuration(for: profile).websiteDataStore.clearCachedResources()
    }

    public func clearWebsiteData(for profile: BrowsingProfile) async {
        let store = configuration(for: profile).websiteDataStore
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        if profile == .standard { HTTPCookieStorage.shared.removeCookies(since: .distantPast) }
    }

    /// Remove only requested WebKit categories from one profile's store.
    public func clearExtensionWebsiteData(_ categories: Set<String>, since: Date, for profile: BrowsingProfile) async {
        let mapping: [String: Set<String>] = [
            "cache": [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache],
            "cacheStorage": [WKWebsiteDataTypeFetchCache],
            "appcache": [WKWebsiteDataTypeOfflineWebApplicationCache],
            "cookies": [WKWebsiteDataTypeCookies],
            "localStorage": [WKWebsiteDataTypeLocalStorage, WKWebsiteDataTypeSessionStorage],
            "indexedDB": [WKWebsiteDataTypeIndexedDBDatabases],
            "serviceWorkers": [WKWebsiteDataTypeServiceWorkerRegistrations],
            "webSQL": [WKWebsiteDataTypeWebSQLDatabases],
            "fileSystems": [WKWebsiteDataTypeFileSystem],
        ]
        let types = categories.reduce(into: Set<String>()) { $0.formUnion(mapping[$1] ?? []) }
        guard !types.isEmpty else { return }
        await configuration(for: profile).websiteDataStore.removeData(ofTypes: types, modifiedSince: since)
    }

    public func cookies(for profile: BrowsingProfile, url: URL) async -> [HTTPCookie] {
        let cookies = await configuration(for: profile).websiteDataStore.httpCookieStore.allCookies()
        guard let host = url.host?.lowercased() else { return [] }
        return cookies.filter { cookie in
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let domainMatches = host == domain || host.hasSuffix("." + domain)
            let pathMatches = url.path.hasPrefix(cookie.path)
            return domainMatches && pathMatches && (!cookie.isSecure || url.scheme?.lowercased() == "https")
        }
    }

    public func deleteWebsiteDataStore(for profile: BrowsingProfile) async {
        guard case .named(let id) = profile else { return }
        var store = namedConfigurations.removeValue(forKey: id)?.websiteDataStore
        if let store {
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        }
        store = nil
        try? await WKWebsiteDataStore.remove(forIdentifier: id)
    }

    public func resetEphemeralProfile() {
        // Web views copy their configuration when made, so the next private page gets a fresh
        // store and keeps the same rules and scripts.
        ephemeralConfiguration.websiteDataStore = .nonPersistent()
    }
}

private struct WeakPage {
    weak var page: WebKitPage?
}

/// User agent tokens that match Safari on this Mac.
enum SafariUserAgent {
    static let applicationName = "Version/\(safariVersion) Safari/605.1.15"

    private static var safariVersion: String {
        for path in ["/System/Cryptexes/App/System/Applications/Safari.app", "/Applications/Safari.app"] {
            if let version = Bundle(path: path)?.infoDictionary?["CFBundleShortVersionString"] as? String {
                return version
            }
        }
        // If Safari's bundle version is unavailable, preserve the previous conservative OS fallback.
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)"
    }
}
/// Hands the call audio script WebRTC's audio processing (WebAssembly, about a megabyte) when a page
/// first opens a processed mic, so pages that never use the mic don't carry it. Page world: sites can
/// ask for it too, which costs nothing but the bytes.
final class CallAudioHandler: NSObject, WKScriptMessageHandlerWithReply {
    static let name = "arkCallAudio"
    @MainActor private static var apmBase64: String?? = nil
    private let tuning: @MainActor () -> CallAudioTuning
    private let stats: @MainActor (CallAudioStats) -> Void

    init(tuning: @escaping @MainActor () -> CallAudioTuning, stats: @escaping @MainActor (CallAudioStats) -> Void) {
        self.tuning = tuning
        self.stats = stats
    }

    @MainActor
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        let body = message.body as? [String: Any] ?? [:]
        switch body["type"] as? String {
        case "settings":
            return replyHandler(tuning().scriptValue, nil)
        case "event":
            CallAudioLog.write(message, what: body["what"] as? String ?? "?", detail: body["detail"] as? String ?? "")
            return replyHandler(nil, nil)
        case "stats":
            // Only the main frame's numbers, so an embedded frame can't fake them.
            guard message.frameInfo.isMainFrame else { return replyHandler(nil, nil) }
            func num(_ k: String) -> Double? { (body[k] as? NSNumber)?.doubleValue.nilIfNaN }
            CallAudioLog.stats(message, body)
            stats(CallAudioStats(micDb: num("levelDb") ?? -120, gainDb: num("gainDb"), echoRemovedDb: num("erle"),
                                 delayMs: num("delayMs"), echoLeakLikelihood: num("residual"),
                                 engine: body["engine"] as? String ?? "none", hasReference: (num("references") ?? 0) > 0))
            return replyHandler(nil, nil)
        case "apm":
            break
        default:
            return replyHandler(nil, "unknown request")
        }
        if Self.apmBase64 == nil {
            Self.apmBase64 = Bundle.module.url(forResource: "call-audio-apm", withExtension: "wasm")
                .flatMap { try? Data(contentsOf: $0) }?.base64EncodedString()
        }
        replyHandler(Self.apmBase64 ?? nil, nil)
    }
}
/// ~/Library/Logs/Ark/call-audio.log: one line per call audio event (took over the mic, engine
/// loaded, call audio found, fell back) and a stats line every 10 s, so a call that went wrong can
/// be explained afterwards. Private windows aren't logged. Kept under 1 MB.
@MainActor
enum CallAudioLog {
    private static var lastStats = Date.distantPast
    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Logs/Ark/call-audio.log")
    private static let stamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()

    static func write(_ message: WKScriptMessage, what: String, detail: String) {
        guard message.webView?.configuration.websiteDataStore.isPersistent ?? false else { return }
        let host = message.frameInfo.securityOrigin.host
        let frame = message.frameInfo.isMainFrame ? "" : " (frame)"
        append("\(stamp.string(from: Date())) \(host)\(frame) \(what) \(detail)\n")
    }

    static func stats(_ message: WKScriptMessage, _ body: [String: Any]) {
        guard Date().timeIntervalSince(lastStats) >= 10 else { return }
        lastStats = Date()
        func f(_ k: String) -> String {
            guard let n = (body[k] as? NSNumber)?.doubleValue, n.isFinite else { return "-" }
            return String(format: "%.2f", n)
        }
        write(message, what: "stats", detail: "mic=\(f("levelDb"))dB gain=\(f("gainDb"))dB erle=\(f("erle"))dB delay=\(f("delayMs"))ms "
              + "residual=\(f("residual")) engine=\(body["engine"] as? String ?? "-") references=\(f("references"))")
    }

    private static func append(_ line: String) {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 1_000_000 {
            try? fm.removeItem(at: url.deletingPathExtension().appendingPathExtension("old.log"))
            try? fm.moveItem(at: url, to: url.deletingPathExtension().appendingPathExtension("old.log"))
        }
        guard let data = line.data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd(); try? h.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}

private extension Double {
    var nilIfNaN: Double? { isNaN || isInfinite ? nil : self }
}
#endif

/// tools/audio-bench: `ARK_AUDIO_BENCH=1` lets its page at http://localhost use the mic and play sound
/// with nobody there to click. Never in the daily-driver build (app.vezham.ark).
public enum AudioBench {
    public static let isEnabled: Bool = ProcessInfo.processInfo.environment["ARK_AUDIO_BENCH"] == "1"
        && Bundle.main.bundleIdentifier != "app.vezham.ark"
    /// Seconds between scripted tab switches during a bench call (ARK_AUDIO_BENCH_TAB_SWITCH), or nil.
    public static var tabSwitchSeconds: Double? {
        guard isEnabled, let s = ProcessInfo.processInfo.environment["ARK_AUDIO_BENCH_TAB_SWITCH"], let v = Double(s), v >= 2 else { return nil }
        return v
    }
    /// A page to open at launch (the bench's URL).
    public static var launchURL: URL? {
        guard isEnabled, let s = ProcessInfo.processInfo.environment["ARK_AUDIO_BENCH_URL"], let url = URL(string: s),
              ["localhost", "127.0.0.1"].contains(url.host ?? "") else { return nil }
        return url
    }
}

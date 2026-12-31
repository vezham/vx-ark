#if os(macOS)
import AppKit
import WebKit
import CoreServices
import CryptoKit
import Security
import BrowserEngine
import BrowserCore

/// WebKit reports non-element audio through this private key when the OS provides it.
@MainActor
private final class WebKitAudioWatch: NSObject {
    private static let key = "_isPlayingAudio"
    private weak var webView: WKWebView?
    private var onChange: ((Bool) -> Void)?

    func start(_ webView: WKWebView, onChange: @escaping (Bool) -> Void) {
        guard webView.responds(to: NSSelectorFromString(Self.key)) else { return }
        self.webView = webView
        self.onChange = onChange
        webView.addObserver(self, forKeyPath: Self.key, options: [.initial, .new], context: nil)
    }

    func stop() {
        guard let webView, onChange != nil else { return }
        webView.removeObserver(self, forKeyPath: Self.key)
        self.webView = nil
        onChange = nil
    }

    nonisolated override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                                           change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        guard keyPath == "_isPlayingAudio" else { return }
        let playing = change?[.newKey] as? Bool ?? false
        Task { @MainActor [weak self] in self?.onChange?(playing) }
    }

    #if compiler(>=6.2)
    isolated deinit { stop() }
    #else
    deinit { MainActor.assumeIsolated { stop() } }
    #endif
}

struct FrameHandoffGesture {
    let time: TimeInterval
    let origin: String
    let mainFrame: Bool

    static func take(_ gesture: inout FrameHandoffGesture?, from origin: String?, now: TimeInterval) -> Bool {
        guard let current = gesture, let origin, !origin.isEmpty else { return false }
        let age = now - current.time
        guard age >= 0, age <= 5, current.mainFrame || current.origin == origin else { return false }
        gesture = nil
        return true
    }
}

/// Limits app-initiated loads whose views are not yet visible. A visible view bypasses the queue.
@MainActor
private final class BackgroundLoadTurns {
    static let shared = BackgroundLoadTurns()
    private final class Waiting {
        weak var page: WebKitPage?
        let url: URL
        init(_ page: WebKitPage, _ url: URL) { self.page = page; self.url = url }
    }
    private final class Turn {
        let token = UUID()
        weak var page: WebKitPage?
        var observation: NSKeyValueObservation?
        var started = false
        var timers: [DispatchWorkItem] = []
        init(_ page: WebKitPage) { self.page = page }
    }
    private var waiting: [Waiting] = []
    private var active: [ObjectIdentifier: Turn] = [:]
    private var limit: Int { min(8, max(2, ProcessInfo.processInfo.activeProcessorCount / 2)) }

    func start(_ page: WebKitPage, url: URL) {
        cancel(page, drain: false)
        if visible(page) { page.webView.load(URLRequest(url: url)) }
        else if active.count < limit { run(page, url: url) }
        else { waiting.append(Waiting(page, url)) }
        drain()
    }

    func shown(_ page: WebKitPage) {
        guard visible(page) else { return }
        finish(ObjectIdentifier(page), drain: false)
        if let index = waiting.firstIndex(where: { $0.page === page }) {
            let item = waiting.remove(at: index)
            page.webView.load(URLRequest(url: item.url))
        }
        drain()
    }

    func cancel(_ page: WebKitPage, drain shouldDrain: Bool = true) {
        waiting.removeAll { $0.page == nil || $0.page === page }
        finish(ObjectIdentifier(page), drain: false)
        if shouldDrain { drain() }
    }

    private func visible(_ page: WebKitPage) -> Bool {
        guard let window = page.webView.window else { return false }
        return !window.isMiniaturized && !page.webView.isHiddenOrHasHiddenAncestor
            && NSScreen.screens.contains { $0.frame.intersects(window.frame) }
    }

    private func run(_ page: WebKitPage, url: URL) {
        let id = ObjectIdentifier(page)
        let turn = Turn(page)
        let token = turn.token
        active[id] = turn
        turn.observation = page.webView.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
            MainActor.assumeIsolated {
                guard let self, let turn = self.active[id], turn.token == token else { return }
                if view.isLoading { turn.started = true }
                else if turn.started { self.finish(id) }
            }
        }
        for (delay, onlyIfNotStarted) in [(2.0, true), (20.0, false)] {
            let timer = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let turn = self.active[id], turn.token == token,
                          !(onlyIfNotStarted && turn.started) else { return }
                    self.finish(id)
                }
            }
            turn.timers.append(timer)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: timer)
        }
        page.webView.load(URLRequest(url: url))
        if page.webView.isLoading { turn.started = true }
    }

    private func finish(_ id: ObjectIdentifier, drain shouldDrain: Bool = true) {
        guard let turn = active.removeValue(forKey: id) else { return }
        turn.observation?.invalidate()
        turn.timers.forEach { $0.cancel() }
        if shouldDrain { drain() }
    }

    private func drain() {
        for (id, turn) in active where turn.page == nil { finish(id, drain: false) }
        while active.count < limit, !waiting.isEmpty {
            let item = waiting.removeFirst()
            guard let page = item.page else { continue }
            if visible(page) { page.webView.load(URLRequest(url: item.url)) }
            else { run(page, url: item.url) }
        }
    }
}

/// One WKWebView, behind the engine-neutral `EnginePage`.
@MainActor
public final class WebKitPage: NSObject, EnginePage {
    public let id = UUID()
    public let state = PageState()
    public private(set) var mainDocumentHTTPStatus: Int?
    public weak var delegate: (any EnginePageDelegate)?
    let webView: ArkWebView
    let profile: BrowsingProfile
    /// WebKit fixes the effective media setting when the view is created.
    private let playbackAtCreation: WKAudiovisualMediaTypes
    private(set) weak var engine: WebKitEngine?
    private(set) var isClosed = false
    private var provisionalNavigation: WKNavigation?
    private var archiveToDisplay: (url: URL, bytes: Data)?
    private var archiveHistoryRecovery: Task<Void, Never>?
    private var observations: [NSKeyValueObservation] = []
    private let audioWatch = WebKitAudioWatch()
    private var webKitPlayingAudio = false
    private var backgroundPlaybackTransition: Task<Void, Never>?
    /// The page's ordinary window before WebKit moves it into its own fullscreen window.
    private weak var preFullscreenWindow: NSWindow?
    /// Set while a restored session hasn't shown a page yet. WebKit can sit on a restored history
    /// entry forever (reload just retries it), where a fresh load of the same address works.
    private var awaitingRestore = false
    /// Certificates observed for the current navigation, used to offer a scoped exception on error.
    private var seenCertificates: [String: String] = [:]
    /// WebKit's private display-capture callback is asynchronous; retain it so closing the page
    /// can deny a request that no longer belongs to a live page.
    private var displayCaptureRequest: (id: UUID, decision: (Int) -> Void)?

    public var view: NSView { webView }

    init(configuration: WKWebViewConfiguration, engine: WebKitEngine, profile: BrowsingProfile) {
        self.engine = engine
        self.profile = profile
        playbackAtCreation = configuration.mediaTypesRequiringUserActionForPlayback
        webView = ArkWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.onVisibilityChanged = { [weak self] in
            guard let self else { return }
            BackgroundLoadTurns.shared.shown(self)
        }
        webView.onEditorWillDetach = { [weak self] in
            self?.evaluateInActivityFrames("window.__arkRememberEditorViewport?.()")
        }
        webView.onEditorFocusRestored = { [weak self] in
            self?.evaluateInActivityFrames("window.__arkRestoreEditorViewport?.(); window.__arkRefreshEditing?.()")
        }
        webView.canOpenLinkWindow = { [weak self] kind in
            guard let self else { return false }
            return self.delegate?.linkWindowHandler(for: self, kind: kind) != nil
        }
        webView.navigationDelegate = self
        webView.uiDelegate = self
        if #available(macOS 26, iOS 26, *) { ArkPageTranslation.attach(to: webView) }
        webView.allowsBackForwardNavigationGestures = true
        updateBackspaceNavigation()
        NotificationCenter.default.addObserver(self, selector: #selector(updateBackspaceNavigation),
                                               name: .init("ArkBackspaceNavigationChanged"), object: nil)
        webView.allowsMagnification = true
        updatePageBounce()
        NotificationCenter.default.addObserver(self, selector: #selector(updatePageBounce),
                                               name: .init("ArkPageBounceChanged"), object: nil)
        webView.allowsLinkPreview = true
        if #available(macOS 13.3, *) { webView.isInspectable = true }
        observe()
        audioWatch.start(webView) { [weak self] playing in
            guard let self, !self.isClosed else { return }
            self.webKitPlayingAudio = playing
            self.updateActivity()
        }
    }

    @objc private func updateBackspaceNavigation() {
        let preferences = webView.configuration.preferences
        let setter = NSSelectorFromString("_setBackspaceKeyNavigationEnabled:")
        guard preferences.responds(to: setter) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(preferences.method(for: setter), to: Setter.self)(
            preferences, setter, UserDefaults.standard.bool(forKey: "ark.backspaceNavigation"))
    }

    /// WebKit's edge mask avoids CSS overscroll changes that can break wheel scrolling.
    @objc private func updatePageBounce() {
        let setter = NSSelectorFromString("_setRubberBandingEnabled:")
        guard webView.responds(to: setter) else { return }
        guard UserDefaults.standard.object(forKey: "ark.pages.reduceBounce") != nil else { return }
        let reduced = UserDefaults.standard.bool(forKey: "ark.pages.reduceBounce")
        let horizontal: UInt = webView.magnification > 1 || !reduced ? (1 << 0) | (1 << 2) : 0
        let vertical: UInt = reduced ? 0 : (1 << 1) | (1 << 3)
        typealias Setter = @convention(c) (AnyObject, Selector, UInt) -> Void
        unsafeBitCast(webView.method(for: setter), to: Setter.self)(webView, setter, horizontal | vertical)
    }

    private func observe() {
        let state = self.state
        observations = [
            webView.observe(\.magnification, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updatePageBounce() }
            },
            webView.observe(\.url, options: [.initial, .new]) { [weak self] wv, _ in
                MainActor.assumeIsolated {
                    guard let u = wv.url else { return }
                    let changed = state.url != u
                    state.url = u
                    if changed, self?.engine?.darkPagesEnabled == true {
                        wv.evaluateJavaScript("window.__officeDusk && window.__officeDusk.again()", in: nil,
                                              in: PageActivity.world) { _ in }
                    }
                }
            },
            webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
                MainActor.assumeIsolated {
                    state.title = wv.title ?? ""
                    self?.nameFullscreenWindow()
                }
            },
            webView.observe(\.fullscreenState, options: [.new]) { [weak self] wv, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    switch wv.fullscreenState {
                    case .enteringFullscreen: self.preFullscreenWindow = wv.window
                    case .inFullscreen: self.nameFullscreenWindow()
                    case .notInFullscreen: self.preFullscreenWindow = nil
                    default: break
                    }
                }
            },
            webView.observe(\.estimatedProgress, options: [.new]) { wv, _ in
                MainActor.assumeIsolated { state.progress = wv.estimatedProgress }
            },
            webView.observe(\.isLoading, options: [.new]) { wv, _ in
                MainActor.assumeIsolated { state.isLoading = wv.isLoading }
            },
            webView.observe(\.canGoBack, options: [.new]) { wv, _ in
                MainActor.assumeIsolated { state.canGoBack = wv.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.new]) { wv, _ in
                MainActor.assumeIsolated { state.canGoForward = wv.canGoForward }
            },
            webView.observe(\.hasOnlySecureContent, options: [.new]) { wv, _ in
                MainActor.assumeIsolated { state.isSecure = wv.hasOnlySecureContent }
            },
            webView.observe(\.cameraCaptureState, options: [.new]) { wv, _ in
                MainActor.assumeIsolated { state.isCapturingMedia = wv.cameraCaptureState == .active || wv.microphoneCaptureState == .active }
            },
            webView.observe(\.microphoneCaptureState, options: [.new]) { wv, _ in
                MainActor.assumeIsolated { state.isCapturingMedia = wv.cameraCaptureState == .active || wv.microphoneCaptureState == .active }
            },
            webView.observe(\.themeColor, options: [.new]) { wv, _ in
                MainActor.assumeIsolated { state.themeColor = wv.themeColor?.cgColor }
            },
            webView.observe(\.cameraCaptureState, options: [.new]) { wv, _ in
                MainActor.assumeIsolated {
                    state.isCapturing = wv.cameraCaptureState != .none || wv.microphoneCaptureState != .none
                    state.camera = CaptureState(wv.cameraCaptureState)
                }
            },
            webView.observe(\.microphoneCaptureState, options: [.new]) { wv, _ in
                MainActor.assumeIsolated {
                    state.isCapturing = wv.cameraCaptureState != .none || wv.microphoneCaptureState != .none
                    state.microphone = CaptureState(wv.microphoneCaptureState)
                }
            },
        ]
    }

    /// Screen-sharing pickers use window titles. Leave the ordinary browser window untouched.
    private func nameFullscreenWindow() {
        guard webView.fullscreenState == .inFullscreen, let original = preFullscreenWindow,
              let window = webView.window, window !== original else { return }
        let title = (webView.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let label = title.isEmpty ? (webView.url?.host() ?? "Ark") : title
        window.isExcludedFromWindowsMenu = true
        if window.title != label { window.title = label }
    }

    /// What each frame last said about sound and typing, by the frame's own token.
    private var frameActivity: [String: PageActivity.Report] = [:]
    private var editingFrame: String?
    private var frameInfos: [String: WKFrameInfo] = [:]
    private var shortcutObservation: (id: UUID, deadline: TimeInterval, callback: @MainActor (Bool) -> Void)?

    /// The DOM physical-key name for an AppKit virtual key code, if supported by the observer.
    public static func shortcutDOMCode(for keyCode: UInt16) -> String? {
        ShortcutObservation.domCode(for: keyCode)
    }

    /// Arm registered frames before delivering a key. A caller must separately validate window,
    /// selected page, navigation and deadline when receiving the callback.
    public func armShortcutObservation(id: UUID, code: String, modifiers: Int,
                                       onReport: @escaping @MainActor (Bool) -> Void) async {
        guard !isClosed, !code.isEmpty, code.utf8.count <= 32, (0...15).contains(modifiers) else { return }
        shortcutObservation = (id, ProcessInfo.processInfo.systemUptime + 0.5, onReport)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, self.shortcutObservation?.id == id else { return }
            self.shortcutObservation = nil
        }
        let frames: [WKFrameInfo?] = [nil] + frameInfos.values.filter { !$0.isMainFrame }.map { Optional($0) }
        for frame in frames {
            guard shortcutObservation?.id == id, !isClosed else { return }
            _ = try? await webView.callAsyncJavaScript(
                "window.__arkShortcutObserver?.arm(id, code, modifiers);",
                arguments: ["id": id.uuidString, "code": code, "modifiers": modifiers],
                in: frame, contentWorld: ShortcutObservation.world)
        }
    }

    public func cancelShortcutObservation() { shortcutObservation = nil }

    func shortcutObservationReceived(id: UUID, claimed: Bool) {
        guard !isClosed, let pending = shortcutObservation, pending.id == id else { return }
        shortcutObservation = nil
        guard ProcessInfo.processInfo.systemUptime <= pending.deadline else { return }
        pending.callback(claimed)
    }
    private var passwordFrameID: String?
    private var passwordFrame: WKFrameInfo?

    /// One short-lived frame reference for the most recently focused password field.
    func rememberPasswordFrame(_ frame: WKFrameInfo) -> String? {
        passwordFrameID = nil
        passwordFrame = nil
        guard !frame.isMainFrame else { return nil }
        let id = "password-\(UUID().uuidString)"
        passwordFrameID = id
        passwordFrame = frame
        return id
    }
    private var darkPageFrames: [String: WKFrameInfo] = [:]
    private var darkPageShown = false
    private var darkPageChoiceApplied = false

    var darkPageHost: String? {
        guard let url = webView.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Private choices affect this page only and never enter the persistent site settings.
    public func setDarkPageChoice(_ choice: Bool?) {
        guard engine?.darkPagesEnabled == true, let host = darkPageHost else { return }
        if profile == .ephemeral { applyDarkPageChoice(choice) }
        else { engine?.setDarkPageChoice(choice, host: host) }
    }

    func applyDarkPageChoice(_ choice: Bool?) {
        guard engine?.darkPagesEnabled == true else { return }
        darkPageChoiceApplied = true
        state.darkPageChoice = choice
        let value = choice.map { $0 ? "true" : "false" } ?? "null"
        webView.evaluateJavaScript("window.__officeDusk && window.__officeDusk.force(\(value))", in: nil,
                                   in: PageActivity.world) { _ in }
    }

    func darkPageMessage(frame: WKFrameInfo, body: [String: Any]) {
        guard engine?.darkPagesEnabled == true else { return }
        if frame.isMainFrame {
            if !darkPageChoiceApplied, profile != .ephemeral, let host = darkPageHost,
               let choice = engine?.darkPageChoice(for: host) { applyDarkPageChoice(choice) }
            darkPageShown = body["on"] as? Bool ?? false
            for (id, child) in darkPageFrames { tellDarkFrame(child, id: id, on: darkPageShown) }
        } else if body["frame"] as? Bool == true, let id = body["frameID"] as? String,
                  id.count <= 32, darkPageFrames.count < 128 || darkPageFrames[id] != nil {
            darkPageFrames[id] = frame
            tellDarkFrame(frame, id: id, on: darkPageShown)
        }
    }

    private func tellDarkFrame(_ frame: WKFrameInfo, id: String, on: Bool) {
        webView.evaluateJavaScript("window.__officeDusk && window.__officeDusk.top(\(on))", in: frame,
                                   in: PageActivity.world) { [weak self, weak frame] result in
            guard case .failure = result, let self, let frame else { return }
            if self.darkPageFrames[id] === frame { self.darkPageFrames[id] = nil }
        }
    }

    func updateDarkPages(enabled: Bool) {
        let script: String
        if enabled, let url = Bundle.module.url(forResource: "dark-pages", withExtension: "js"),
           let source = try? String(contentsOf: url, encoding: .utf8) { script = source }
        else { script = "window.__officeDusk && window.__officeDusk.update({on:false})" }
        webView.evaluateJavaScript(script, in: nil, in: PageActivity.world) { _ in }
        for frame in frameInfos.values where !frame.isMainFrame {
            webView.evaluateJavaScript(script, in: frame, in: PageActivity.world) { _ in }
        }
        if enabled, let host = darkPageHost,
           let choice = profile == .ephemeral ? state.darkPageChoice : engine?.darkPageChoice(for: host) {
            applyDarkPageChoice(choice)
        }
        if !enabled { darkPageShown = false }
    }
    private var handoffGesture: FrameHandoffGesture?
    private var popupGesture: (time: TimeInterval, origin: String)?
    private var pointerGesture: TimeInterval?
    private var notificationGesture: (time: TimeInterval, origin: String)?

    private func frameOrigin(_ frame: WKFrameInfo) -> String {
        let origin = frame.securityOrigin
        return "\(origin.protocol.lowercased())://\(origin.host.lowercased()):\(origin.port)"
    }

    /// Tokens for live main and subframes registered by Ark's isolated page-activity script.
    public var registeredFrameIDs: [String] { Array(frameInfos.keys) }

    private func evaluateInActivityFrames(_ script: String) {
        guard !isClosed, webView.window != nil else { return }
        let frames: [WKFrameInfo?] = [nil] + frameInfos.values.filter { !$0.isMainFrame }
        for frame in frames {
            webView.evaluateJavaScript(script, in: frame, in: PageActivity.world) { _ in }
        }
    }

    /// Runs code in a registered frame's isolated world, including a cross-origin iframe.
    public func evaluate(_ body: String, arguments: [String: Any] = [:], inFrame frameID: String?, inWorld world: String) async throws -> Any? {
        let contentWorld: WKContentWorld = world == "page" ? .page : .world(name: world)
        if let frameID {
            guard let frame = frameID == passwordFrameID ? passwordFrame : frameInfos[frameID] else { return nil }
            return try await webView.callAsyncJavaScript(body, arguments: arguments, in: frame, contentWorld: contentWorld)
        }
        return try await webView.callAsyncJavaScript(body, arguments: arguments, in: nil, contentWorld: contentWorld)
    }

    /// A frame's activity script reported in.
    func activityChanged(_ report: PageActivity.Report, in frameInfo: WKFrameInfo) {
        if let editing = report.editing {
            if editing { editingFrame = report.frame }
            else if editingFrame == report.frame { editingFrame = nil }
            state.isEditingText = editingFrame != nil
            return
        }
        if report.interaction {
            guard !frameInfo.securityOrigin.host.isEmpty else { return }
            pointerGesture = ProcessInfo.processInfo.systemUptime
            if frameInfo.isMainFrame {
                popupGesture = (ProcessInfo.processInfo.systemUptime, frameOrigin(frameInfo))
                notificationGesture = (ProcessInfo.processInfo.systemUptime, frameOrigin(frameInfo))
            }
            handoffGesture = FrameHandoffGesture(time: ProcessInfo.processInfo.systemUptime,
                                                origin: frameOrigin(frameInfo), mainFrame: frameInfo.isMainFrame)
            return
        }
        if report.unregistered {
            if editingFrame == report.frame { editingFrame = nil; state.isEditingText = false }
            darkPageFrames.removeValue(forKey: report.frame)
            frameInfos.removeValue(forKey: report.frame)
            frameActivity.removeValue(forKey: report.frame)
            updateActivity()
            return
        }
        if report.registered {
            if frameInfos.count >= 64, frameInfos[report.frame] == nil { return }
            frameInfos[report.frame] = frameInfo
            engine?.syncVideoKeys(in: self, frameID: report.frame)
            return
        }
        frameInfos[report.frame] = frameInfo
        frameActivity[report.frame] = report
        updateActivity()
    }

    /// Consume a recent trusted interaction from this exact main-frame origin.
    func takeNotificationGesture(from frame: WKFrameInfo) -> Bool {
        guard frame.isMainFrame, let gesture = notificationGesture else { return false }
        notificationGesture = nil
        let age = ProcessInfo.processInfo.systemUptime - gesture.time
        return age >= 0 && age <= 2 && gesture.origin == frameOrigin(frame)
    }

    private func updateActivity() {
        let playing = webKitPlayingAudio || frameActivity.values.contains { $0.audible }
        let media = playing || frameActivity.values.contains { $0.playing }
        if state.isPlayingMedia != media { state.isPlayingMedia = media }
        let typed = frameActivity.values.contains { $0.typed }
        if state.isPlayingAudio != playing { state.isPlayingAudio = playing }
        if state.hasUnsavedInput != typed { state.hasUnsavedInput = typed }
    }

    // MARK: EnginePage

    public var supportsBackgroundPlaybackControl: Bool { true }

    private func enqueueBackgroundPlayback(_ action: @escaping @MainActor (WKWebView) async -> Void) {
        let previous = backgroundPlaybackTransition
        let view = webView
        backgroundPlaybackTransition = Task { @MainActor in
            await previous?.value
            await action(view)
        }
    }

    private func backgroundPlaybackFrames() -> [WKFrameInfo?] {
        [nil] + frameInfos.values.filter { !$0.isMainFrame }.map { Optional($0) }
    }

    private static func runBackgroundPlaybackScript(_ script: String, in view: WKWebView, frames: [WKFrameInfo?]) async {
        for frame in frames {
            _ = try? await view.callAsyncJavaScript(script, arguments: [:], in: frame, contentWorld: PageActivity.world)
        }
    }

    public func setBackgroundPlaybackPaused(_ paused: Bool) {
        guard !isClosed, state.isBackgroundPlaybackPaused != paused else { return }
        if paused && !state.isPlayingAudio { return }
        state.isBackgroundPlaybackPaused = paused
        let frames = backgroundPlaybackFrames()
        enqueueBackgroundPlayback { view in
            if paused {
                await Self.runBackgroundPlaybackScript("""
                    const held = Array.from(document.querySelectorAll('audio,video')).filter(media => !media.paused);
                    globalThis.__arkBackgroundPausedMedia = held;
                    held.forEach(media => media.pause());
                    return true;
                    """, in: view, frames: frames)
            }
            await withCheckedContinuation { continuation in
                view.setAllMediaPlaybackSuspended(paused) { continuation.resume() }
            }
            if !paused {
                await Self.runBackgroundPlaybackScript("""
                    const held = globalThis.__arkBackgroundPausedMedia || [];
                    globalThis.__arkBackgroundPausedMedia = [];
                    held.forEach(media => {
                        if (!media.isConnected || !media.paused) return;
                        try { Promise.resolve(media.play()).catch(() => {}); } catch (_) {}
                    });
                    return true;
                    """, in: view, frames: frames)
            }
        }
    }

    public func handoffBackgroundPlayback() {
        guard state.isBackgroundPlaybackPaused else { return }
        state.isBackgroundPlaybackPaused = false
        let frames = backgroundPlaybackFrames()
        enqueueBackgroundPlayback { view in
            await withCheckedContinuation { continuation in
                view.pauseAllMediaPlayback { continuation.resume() }
            }
            await withCheckedContinuation { continuation in
                view.setAllMediaPlaybackSuspended(false) { continuation.resume() }
            }
            // Some WebKit versions resume an element while lifting suspension even after
            // pauseAllMediaPlayback. Pause again before returning control to the page.
            await withCheckedContinuation { continuation in
                view.pauseAllMediaPlayback { continuation.resume() }
            }
            await Self.runBackgroundPlaybackScript("globalThis.__arkBackgroundPausedMedia = []; return true;", in: view, frames: frames)
        }
    }

    private func prepareBackgroundPlaybackForNavigation() async {
        handoffBackgroundPlayback()
        await backgroundPlaybackTransition?.value
    }

    public func load(_ url: URL) {
        archiveHistoryRecovery?.cancel()
        awaitingRestore = false
        provisionalNavigation = nil
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            BackgroundLoadTurns.shared.cancel(self)
            webView.load(URLRequest(url: url))
            return
        }
        BackgroundLoadTurns.shared.start(self, url: url)
    }

    public func loadHTML(_ html: String, baseURL: URL?) { provisionalNavigation = nil; BackgroundLoadTurns.shared.cancel(self); webView.loadHTMLString(html, baseURL: baseURL) }

    public func reload() {
        provisionalNavigation = nil
        BackgroundLoadTurns.shared.cancel(self)
        if awaitingRestore, let url = webView.url ?? state.url {
            // The restored entry never loaded: start over with a plain request instead.
            awaitingRestore = false
            webView.stopLoading()
            load(url)
        } else if webView.url != nil { webView.reload() }
        else if let url = state.url { load(url) }
    }

    public func reloadFromOrigin() { provisionalNavigation = nil; BackgroundLoadTurns.shared.cancel(self); webView.reloadFromOrigin() }
    public func stopLoading() {
        archiveHistoryRecovery?.cancel()
        provisionalNavigation = nil
        BackgroundLoadTurns.shared.cancel(self)
        webView.stopLoading()
    }

    public func goBack() { navigateHistory(back: true) }
    public func goForward() { navigateHistory(back: false) }

    private func navigateHistory(back: Bool) {
        archiveHistoryRecovery?.cancel()
        provisionalNavigation = nil
        BackgroundLoadTurns.shared.cancel(self)
        let history = webView.backForwardList
        let target = back ? history.backItem : history.forwardItem
        let previous = webView.url
        if back { webView.goBack() } else { webView.goForward() }

        // WebKit 26 can select a restored archive in history but leave the old
        // document on screen. Retry the file request once through WebKit's
        // ordinary navigation policy, only while that exact entry is current.
        guard let target, target.url.isFileURL, ["mht", "mhtml"].contains(target.url.pathExtension.lowercased()),
              target.url != previous else { return }
        archiveHistoryRecovery = Task { [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self, !self.isClosed else { return }
                guard !webView.isLoading else { continue }
                guard webView.backForwardList.currentItem === target, webView.url == previous else { return }
                webView.load(URLRequest(url: target.url))
                return
            }
        }
    }

    public var zoom: Double {
        get { webView.pageZoom }
        set { webView.pageZoom = newValue }
    }

    public var customUserAgent: String? {
        get { webView.customUserAgent }
        set { if webView.customUserAgent != newValue { webView.customUserAgent = newValue } }
    }

    public func find(_ text: String, backwards: Bool) async -> Bool {
        guard !text.isEmpty else { clearFind(); return false }
        let config = WKFindConfiguration()
        config.backwards = backwards
        config.caseSensitive = false
        config.wraps = true
        let found = (try? await webView.find(text, configuration: config).matchFound) ?? false
        // WebKit marks the match only as a selection, which goes grey while the find field has
        // focus, so it looked like nothing was found. Paint it with a CSS custom highlight too.
        _ = try? await webView.evaluateJavaScript(found ? Self.highlightMatch : Self.clearHighlight,
                                                  contentWorld: .defaultClient)
        return found
    }

    public func findMatches(_ text: String) async -> FindMatches? {
        guard !text.isEmpty,
              let result = try? await webView.callAsyncJavaScript(Self.countMatches, arguments: ["q": text],
                                                                   contentWorld: .defaultClient) as? [Int],
              result.count == 3 else { return nil }
        return FindMatches(current: result[0], total: result[1], capped: result[2] == 1)
    }

    public func clearFind() {
        webView.evaluateJavaScript("window.getSelection().removeAllRanges();" + Self.clearHighlight,
                                   in: nil, in: .defaultClient)
    }

    private static let highlightMatch = """
        (() => {
          const sel = getSelection();
          if (!sel.rangeCount || !window.CSS || !CSS.highlights) return;
          let sheet = document.__arkFindSheet;
          if (!sheet) {
            sheet = new CSSStyleSheet();
            document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
            document.__arkFindSheet = sheet;
          }
          // The match is the page's selection, which paints over a highlight, so colour that too
          // while find is open. Separate rules, so one selector a build doesn't know can't drop all.
          const mark = 'background-color: #ffd60a !important; color: #000 !important;';
          sheet.replaceSync('');
          for (const sel of ['::highlight(ark-find)', '::selection', '::selection:window-inactive']) {
            try { sheet.insertRule(sel + ' { ' + mark + ' }', sheet.cssRules.length); } catch (e) {}
          }
          // The other matches, softer, like Safari and Chrome.
          try { sheet.insertRule('::highlight(ark-find-all) { background-color: rgba(255, 214, 10, 0.35); }', 0); } catch (e) {}
          CSS.highlights.set('ark-find', new Highlight(sel.getRangeAt(0).cloneRange()));
        })();
        """
    /// Counts visible matches of `q` (case-insensitive, within single text nodes, up to 1000), marks
    /// them all, and works out which one the selection is on. Returns [current, total, capped].
    private static let countMatches = """
        const needle = q.toLocaleLowerCase();
        const sel = getSelection();
        const cur = sel.rangeCount ? sel.getRangeAt(0) : null;
        const root = document.body || document.documentElement;
        const skip = new Set(['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE']);
        const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
          acceptNode(node) {
            const el = node.parentElement;
            if (!el || skip.has(el.tagName) || !el.getClientRects().length) return NodeFilter.FILTER_REJECT;
            return NodeFilter.FILTER_ACCEPT;
          }
        });
        const limit = 1000;
        const ranges = [];
        let current = 0;
        let node;
        while ((node = walker.nextNode()) && ranges.length < limit) {
          const text = node.data.toLocaleLowerCase();
          let i = text.indexOf(needle);
          while (i !== -1 && ranges.length < limit) {
            const r = document.createRange();
            r.setStart(node, i);
            r.setEnd(node, i + needle.length);
            ranges.push(r);
            if (cur && !current && r.compareBoundaryPoints(Range.START_TO_START, cur) === 0) current = ranges.length;
            i = text.indexOf(needle, i + needle.length);
          }
        }
        if (window.CSS && CSS.highlights) CSS.highlights.set('ark-find-all', new Highlight(...ranges));
        return [current, ranges.length, ranges.length >= limit ? 1 : 0];
        """

    private static let clearHighlight = """
        if (window.CSS && CSS.highlights) { CSS.highlights.delete('ark-find'); CSS.highlights.delete('ark-find-all'); }
        if (document.__arkFindSheet) document.__arkFindSheet.replaceSync('');
        """

    public func sessionState() -> Data? { webView.interactionState as? Data }

    /// Restoring saved state can come to nothing, so load the URL if the page stays empty.
    /// Restoring saved state can come to nothing, or hang on the restored entry, so if no page has
    /// been committed shortly after, load the address afresh.
    func restore(_ data: Data, fallback: URL?) {
        BackgroundLoadTurns.shared.cancel(self)
        state.url = fallback
        awaitingRestore = true
        webView.interactionState = data
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.awaitingRestore else { return }
            if self.webView.url == nil, !self.webView.isLoading, let fallback {
                self.awaitingRestore = false
                self.load(fallback)
                return
            }
            // Still loading the restored entry: give it a little longer, then start over.
            try? await Task.sleep(for: .seconds(4))
            guard self.awaitingRestore, let url = self.webView.url ?? fallback else { return }
            self.awaitingRestore = false
            self.webView.stopLoading()
            self.load(url)
        }
    }

    public func evaluate(_ body: String, inWorld world: String) async throws -> Any? {
        // "page" is the page's own world, where its scripts and globals live.
        try await webView.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: world == "page" ? .page : .world(name: world))
    }

    public func snapshot() async -> CGImage? {
        guard webView.window != nil else { return nil }
        let image = try? await webView.takeSnapshot(configuration: nil)
        return image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    public func close() {
        NotificationCenter.default.removeObserver(self, name: .init("ArkBackspaceNavigationChanged"), object: nil)
        guard !isClosed else { return }
        handoffBackgroundPlayback()
        isClosed = true
        archiveHistoryRecovery?.cancel()
        cancelShortcutObservation()
        provisionalNavigation = nil
        BackgroundLoadTurns.shared.cancel(self)
        finishDisplayCapture(0)
        // AppKit can retain a dismissed view during a transition. Release its
        // capture source immediately, even while the WebKit page is still alive.
        let stopCapture = NSSelectorFromString("_stopMediaCapture")
        if webView.responds(to: stopCapture) { webView.perform(stopCapture) }
        webView.stopLoading()
        audioWatch.stop()
        observations = []
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
        engine?.unregister(self)
    }

    private func host(of frame: WKFrameInfo) -> String {
        let h = frame.securityOrigin.host
        return h.isEmpty ? (webView.url?.host() ?? "This page") : h
    }
}

// MARK: - Navigation

extension WebKitPage: WKNavigationDelegate {
    public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        cancelShortcutObservation()
        provisionalNavigation = navigation
        archiveToDisplay = nil
        editingFrame = nil
        state.isEditingText = false
        mainDocumentHTTPStatus = nil
        handoffBackgroundPlayback()
        // User scripts register each new document at document start, before didCommit arrives.
        frameInfos.removeAll(keepingCapacity: true)
        passwordFrameID = nil
        passwordFrame = nil
        darkPageFrames.removeAll(keepingCapacity: true)
        darkPageShown = false
        darkPageChoiceApplied = false
        frameActivity = [:]
        updateActivity()
        handoffGesture = nil
        popupGesture = nil
        pointerGesture = nil
        notificationGesture = nil
        delegate?.pageDidStartNavigation(self)
    }

    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                        preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        HTTPSFirst.apply(to: preferences, for: navigationAction)
        if navigationAction.targetFrame?.isMainFrame ?? true, !AudioBench.isEnabled {
            VideoAutoplayPolicy.apply(to: preferences, waits: engine?.videosWaitForClick == true,
                                      made: playbackAtCreation)
        }
        GlobalPrivacyControl.apply(engine?.sendsGlobalPrivacyControl == true || !webView.configuration.websiteDataStore.isPersistent, in: preferences)
        let flags = navigationAction.modifierFlags.intersection([.shift, .command, .option, .control])
        let link = navigationAction.request
        // WKNavigationAction uses button masks on macOS (left = 1, middle = 4).
        if navigationAction.navigationType == .linkActivated, navigationAction.buttonNumber == 1,
           let url = link.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
           (link.httpMethod ?? "GET").uppercased() == "GET", link.httpBody == nil, link.httpBodyStream == nil,
           let delegate {
            if engine?.shouldPreviewLink(on: flags) == true {
                let glance = NavigationRequest(url: url, kind: .link, isMainFrame: true, method: "GET", wantsGlance: true)
                if await delegate.page(self, decide: glance) == .cancel { return (.cancel, preferences) }
            } else if flags == .shift, !navigationAction.shouldPerformDownload,
                      let open = delegate.linkWindowHandler(for: self, kind: .browser) {
                open(url)
                return (.cancel, preferences)
            } else if flags == .option, UserDefaults.standard.bool(forKey: "ark.links.optionSplit") {
                let split = NavigationRequest(url: url, kind: .link, isMainFrame: true, method: "GET", wantsSplit: true)
                if await delegate.page(self, decide: split) == .cancel { return (.cancel, preferences) }
            }
        }
        if navigationAction.shouldPerformDownload { return (.download, preferences) }
        guard let url = navigationAction.request.url else {
            if navigationAction.targetFrame?.isMainFrame == true { await prepareBackgroundPlaybackForNavigation() }
            return (.allow, preferences)
        }
        if #available(macOS 15.4, *), ExtensionAuth.isChromiumAppURL(url) {
            if navigationAction.targetFrame?.isMainFrame ?? true { _ = ExtensionAuth.intercept(url, from: self) }
            return (.cancel, preferences)
        }
        let kind: NavigationRequest.Kind = switch navigationAction.navigationType {
        case .linkActivated: .link
        case .formSubmitted, .formResubmitted: .formSubmit
        case .backForward: .backForward
        case .reload: .reload
        default: .other
        }
        let scheme = url.scheme?.lowercased() ?? ""
        var permitsFrameHandoff = false
        if !navigationAction.sourceFrame.isMainFrame,
           !["http", "https", "about", "blob", "data", "file", "javascript", "webkit-extension"].contains(scheme) {
            let source = navigationAction.sourceFrame.securityOrigin.host.isEmpty ? nil : frameOrigin(navigationAction.sourceFrame)
            permitsFrameHandoff = FrameHandoffGesture.take(&handoffGesture, from: source, now: ProcessInfo.processInfo.systemUptime)
        }
        var newTab = kind == .link && (flags.contains(.command) || navigationAction.buttonNumber == 4)
        // An extension's page (its own web view setup) leaving for the web, e.g. 1Password's Sign In: the
        // web page goes in a normal tab, so it gets Ark's usual web view.
        let fromExtension = webView.url?.scheme == "webkit-extension" && (navigationAction.targetFrame?.isMainFrame ?? true)
            && (url.scheme == "http" || url.scheme == "https")
        if fromExtension { newTab = true }
        let request = NavigationRequest(url: url, kind: kind,
                                        isMainFrame: navigationAction.targetFrame?.isMainFrame ?? true,
                                        method: navigationAction.request.httpMethod ?? "GET",
                                        hasBody: navigationAction.request.httpBody != nil || navigationAction.request.httpBodyStream != nil,
                                        permitsFrameHandoff: permitsFrameHandoff,
                                        sourceIsMainFrame: navigationAction.sourceFrame.isMainFrame,
                                        formSourceURL: kind == .formSubmit ? navigationAction.sourceFrame.request.url : nil,
                                        wantsNewTab: newTab, wantsForeground: newTab && (flags.contains(.shift) || fromExtension),
                                        hasModifiers: !flags.intersection([.shift, .command, .option, .control]).isEmpty)
        guard let delegate else {
            if navigationAction.targetFrame?.isMainFrame == true { await prepareBackgroundPlaybackForNavigation() }
            return (.allow, preferences)
        }
        switch await delegate.page(self, decide: request) {
        case .allow:
            await captureProgrammaticFormSubmission(navigationAction)
            if navigationAction.targetFrame?.isMainFrame == true { await prepareBackgroundPlaybackForNavigation() }
            return (.allow, preferences)
        case .cancel:
            return (.cancel, preferences)
        case .download:
            return (.download, preferences)
        case .redirect(let target):
            if navigationAction.targetFrame?.isMainFrame == true { await prepareBackgroundPlaybackForNavigation() }
            var r = navigationAction.request
            r.url = target
            webView.load(r)
            return (.cancel, preferences)
        case .allowWith(let desktop, let ua):
            await captureProgrammaticFormSubmission(navigationAction)
            if navigationAction.targetFrame?.isMainFrame == true { await prepareBackgroundPlaybackForNavigation() }
            preferences.preferredContentMode = desktop ? .desktop : .mobile
            customUserAgent = ua
            return (.allow, preferences)
        }
    }

    private func captureProgrammaticFormSubmission(_ action: WKNavigationAction) async {
        guard action.navigationType == .formSubmitted, action.sourceFrame.isMainFrame,
              action.targetFrame?.isMainFrame == true, engine?.passwordCaptureEffective == true,
              webView.configuration.websiteDataStore.isPersistent, let origin = webView.url,
              let scheme = origin.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = origin.host(), !host.isEmpty, origin.user == nil, origin.password == nil,
              action.sourceFrame.securityOrigin.protocol.lowercased() == scheme,
              action.sourceFrame.securityOrigin.host.lowercased() == host.lowercased() else { return }
        let port = origin.port ?? (scheme == "https" ? 443 : 80)
        let framePort = action.sourceFrame.securityOrigin.port == 0 ? (scheme == "https" ? 443 : 80) : action.sourceFrame.securityOrigin.port
        guard port == framePort,
              let result = try? await webView.callAsyncJavaScript("return window.__arkFormSubmitted?.() || null;", arguments: [:], in: nil, contentWorld: PasswordCapture.world) as? [String: Any],
              webView.url == origin, let kind = result["kind"] as? String,
              let user = result["user"] as? String, user.count <= 1024 else { return }
        if kind == "name", !user.isEmpty {
            delegate?.page(self, didSubmitUsername: user, origin: origin)
        } else if kind == "submit", let password = result["password"] as? String,
                  !password.isEmpty, password.count <= 4096 {
            delegate?.page(self, didSubmitPassword: user, password: password, origin: origin)
        }
    }

    public func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if navigationResponse.isForMainFrame {
            mainDocumentHTTPStatus = (navigationResponse.response as? HTTPURLResponse)?.statusCode
        }
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().hasPrefix("attachment") {
            return .download
        }
        if navigationResponse.canShowMIMEType { return .allow }
        // Read a file only after WebKit has granted this main-frame navigation access.
        if navigationResponse.isForMainFrame, let url = navigationResponse.response.url,
           url.isFileURL, ["mht", "mhtml"].contains(url.pathExtension.lowercased()),
           let navigation = provisionalNavigation {
            let archive = await Task.detached(priority: .userInitiated) { () -> Data? in
                guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      info.isRegularFile == true, let size = info.fileSize, size <= 256 * 1024 * 1024,
                      let file = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
                return try? MHTMLArchive.webArchive(from: file)
            }.value
            guard provisionalNavigation === navigation, !isClosed else { return .cancel }
            if let archive {
                archiveToDisplay = (url, archive)
                return .cancel
            }
        }
        return .download
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        archiveHistoryRecovery?.cancel()
        if #available(macOS 26, iOS 26, *) { ArkPageTranslation.existing(webView)?.navigationCommitted() }
        finishDisplayCapture(0)
        awaitingRestore = false
        seenCertificates = [:]
        state.darkPageChoice = profile == .ephemeral ? nil : darkPageHost.flatMap { engine?.darkPageChoice(for: $0) }
        // A new document: the old one's sound and drafts are gone, and its frames report afresh.
        frameActivity = [:]
        updateActivity()
        delegate?.page(self, didCommit: webView.url)
        engine?.extensionPageChanged(self)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if #available(macOS 26, iOS 26, *) { ArkPageTranslation.existing(webView)?.pageFinished() }
        guard let url = webView.url else { return }
        if !darkPageChoiceApplied, profile != .ephemeral, let host = darkPageHost,
           let choice = engine?.darkPageChoice(for: host) { applyDarkPageChoice(choice) }
        delegate?.page(self, didFinish: url, title: webView.title ?? "")
        engine?.extensionPageChanged(self)
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        let ns = error as NSError
        if let navigation, provisionalNavigation === navigation, let archive = archiveToDisplay,
           ns.domain == "WebKitErrorDomain", ns.code == 102 {
            archiveToDisplay = nil
            awaitingRestore = false
            let mime = "application/x-webarchive"
            if webView.backForwardList.currentItem?.url == archive.url {
                // Reload and restored history already have an entry. Filling it preserves Forward.
                webView.load(archive.bytes, mimeType: mime, characterEncodingName: "utf-8", baseURL: archive.url)
            } else {
                // A simulated request creates a native history entry at the original MHTML URL.
                let response = URLResponse(url: archive.url, mimeType: mime,
                                           expectedContentLength: archive.bytes.count, textEncodingName: nil)
                webView.loadSimulatedRequest(URLRequest(url: archive.url), response: response, responseData: archive.bytes)
            }
            return
        }
        report(error)
    }

    // A failure after the page committed leaves the page up, so it isn't reported as an error page.

    private func report(_ error: any Error) {
        var ns = error as NSError
        // Cancelled loads and "frame load interrupted" (a download took over) aren't failures.
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        if ns.domain == "WebKitErrorDomain" && [102, 204].contains(ns.code) { return }
        if ns.domain == NSURLErrorDomain, Self.certificateErrors.contains(ns.code),
           let url = (ns.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? webView.url,
           let host = url.host(),
           let fingerprint = seenCertificates[ServerCertificate.site(host: host, port: url.port)] {
            var info = ns.userInfo
            info[ServerCertificate.errorUserInfoKey] = fingerprint
            ns = NSError(domain: ns.domain, code: ns.code, userInfo: info)
        }
        delegate?.page(self, didFailWith: ns)
    }

    private static let certificateErrors: Set<Int> = [
        NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate,
        NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
        NSURLErrorServerCertificateNotYetValid,
    ]

    // Copying the chain can synchronously evaluate trust. Keep that work off
    // WebKit's UI delegate queue, including on first contact with a new host.
    private nonisolated static func certificate(for space: URLProtectionSpace) -> ServerCertificate? {
        guard let trust = space.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else {
            return nil
        }
        let fingerprint = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
            .map { String(format: "%02x", $0) }.joined()
        return ServerCertificate(host: space.host, port: space.port, fingerprint: fingerprint)
    }

    private func serverTrust(_ challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        let result = await Task.detached(priority: .userInitiated) { Self.certificate(for: space) }.value
        guard !Task.isCancelled, let certificate = result, let delegate else { return (.performDefaultHandling, nil) }
        seenCertificates[certificate.site] = certificate.fingerprint
        guard delegate.page(self, trusts: certificate), let trust = space.serverTrust else { return (.performDefaultHandling, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        engineLog.error("web process terminated: \(webView.url?.host() ?? "no host", privacy: .public)")
        delegate?.pageContentProcessDidTerminate(self)
    }

    public func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let method = challenge.protectionSpace.authenticationMethod
        if method == NSURLAuthenticationMethodServerTrust { return await serverTrust(challenge) }
        guard [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM].contains(method),
              let delegate else { return (.performDefaultHandling, nil) }
        guard challenge.previousFailureCount < 3 else { return (.cancelAuthenticationChallenge, nil) }
        let answer = await delegate.page(self, show: .credentials(host: challenge.protectionSpace.host,
                                                                  realm: challenge.protectionSpace.realm))
        guard case .credentials(let user, let password) = answer else { return (.cancelAuthenticationChallenge, nil) }
        return (.useCredential, URLCredential(user: user, password: password, persistence: .forSession))
    }

    public func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        engine?.downloads.adopt(download, from: self)
    }

    public func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        engine?.downloads.adopt(download, from: self)
    }

    /// WebKit creates downloads from its page context menu through this delegate callback.
    @objc(_webView:contextMenuDidCreateDownload:)
    public func webView(_ webView: WKWebView, contextMenuDidCreateDownload download: WKDownload) {
        engine?.downloads.adopt(download, from: self)
    }
}

// MARK: - UI

extension WebKitPage: WKUIDelegate {
    @objc(_webViewDidRequestPointerLock:completionHandler:)
    func requestPointerLock(_ view: WKWebView, completionHandler: @escaping (Bool) -> Void) {
        guard view === webView else { completionHandler(false); return }
        let age = pointerGesture.map { ProcessInfo.processInfo.systemUptime - $0 }
        let trusted = age.map { $0 >= 0 && $0 <= 5 } == true
        completionHandler(delegate?.pageRequestsPointerLock(self, recentInteraction: trusted) ?? false)
    }

    @objc(_webViewDidLosePointerLock:)
    func losePointerLock(_ view: WKWebView) {
        guard view === webView else { return }
        delegate?.pageDidLosePointerLock(self)
    }
    /// WebKit's system PiP close control uses this private delegate selector. The tab may live in
    /// another Space, so let the app select its owning page before PiP returns inline.
    @objc(webViewFullscreenMayReturnToInline:)
    func webViewFullscreenMayReturnToInline(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        delegate?.pageWillReturnFromPictureInPicture(self)
    }

    public func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let engine, let delegate else { return nil }
        let destination = (webView as? ArkWebView)?.takeMenuDestination()
        if case let .window(kind) = destination {
            let request = navigationAction.request
            if let url = request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
               (request.httpMethod ?? "GET").uppercased() == "GET", request.httpBody == nil, request.httpBodyStream == nil {
                delegate.linkWindowHandler(for: self, kind: kind)?(url)
            }
            return nil
        }
        if destination == .privateWindow {
            if let url = navigationAction.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
               (navigationAction.request.httpMethod ?? "GET").uppercased() == "GET",
               navigationAction.request.httpBody == nil, navigationAction.request.httpBodyStream == nil {
                let request = NavigationRequest(url: url, kind: .link, isMainFrame: true, method: "GET", wantsPrivate: true)
                Task { _ = await delegate.page(self, decide: request) }
            }
            return nil
        }
        let frame = navigationAction.sourceFrame
        let origin = frame.securityOrigin.host.isEmpty ? nil : frameOrigin(frame)
        let gesture = popupGesture
        popupGesture = nil
        let age = gesture.map { ProcessInfo.processInfo.systemUptime - $0.time }
        let trusted = frame.isMainFrame && origin != nil && gesture?.origin == origin
            && age.map { $0 >= 0 && $0 <= 2 } == true
        let request = PopupRequest(url: navigationAction.request.url, sourceIsMainFrame: frame.isMainFrame,
                                   width: windowFeatures.width?.doubleValue, height: windowFeatures.height?.doubleValue,
                                   sourceOrigin: origin, hasRecentMainFrameInteraction: trusted,
                                   wantsSplit: destination == .split
                                       && (navigationAction.request.httpMethod ?? "GET").uppercased() == "GET"
                                       && navigationAction.request.httpBody == nil && navigationAction.request.httpBodyStream == nil,
                                   wantsBackground: destination == .background)
        let isolated = delegate.page(self, isolatePopup: request)
        let popup = engine.makePopup(configuration: configuration, opener: self, isolated: isolated)
        if #available(macOS 15.4, *), !isolated { ExtensionAuth.registerPopup(from: self, popup: popup) }
        guard let popupDelegate = delegate.page(self, openedPopup: popup, request: request) else {
            popup.close()
            return nil
        }
        popup.delegate = popupDelegate
        return popup.webView
    }

    public func webViewDidClose(_ webView: WKWebView) {
        delegate?.pageDidRequestClose(self)
    }

    public func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                        initiatedByFrame frame: WKFrameInfo) async {
        _ = await delegate?.page(self, show: .alert(host: host(of: frame), message: message))
    }

    public func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                        initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await delegate?.page(self, show: .confirm(host: host(of: frame), message: message)) == .ok
    }

    public func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                        defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        let answer = await delegate?.page(self, show: .prompt(host: host(of: frame), message: prompt, defaultText: defaultText ?? ""))
        if case .text(let t) = answer { return t }
        return nil
    }

    public func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
                        initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
        // tools/audio-bench runs unattended: its local page gets the mic without asking (test builds only).
        if AudioBench.isEnabled {
            FileHandle.standardError.write(Data("AudioBench: media capture asked by \(origin.host), type \(type.rawValue)\n".utf8))
            if type == .microphone, ["localhost", "127.0.0.1"].contains(origin.host) { return .grant }
        }
        guard let delegate else { return .deny }
        let kind: EnginePermission = switch type {
        case .camera: .camera
        case .microphone: .microphone
        default: .cameraAndMicrophone
        }
        return await delegate.page(self, requestPermission: kind, host: origin.host) ? .grant : .deny
    }

    /// WebKit exposes display-capture permission through this private delegate selector on macOS.
    /// Ark still asks in its own site permission sheet; the page is never granted silently.
    @objc(_webView:requestDisplayCapturePermissionForOrigin:initiatedByFrame:withSystemAudio:decisionHandler:)
    func webView(_ webView: WKWebView, requestDisplayCapturePermissionForOrigin origin: WKSecurityOrigin,
                 initiatedBy frame: WKFrameInfo, withSystemAudio systemAudio: Bool,
                 decisionHandler: @escaping (Int) -> Void) {
        guard displayCaptureRequest == nil, delegate != nil else { decisionHandler(0); return }
        let requestID = UUID()
        displayCaptureRequest = (requestID, decisionHandler)
        Task { @MainActor [weak self] in
            guard let self, let delegate = self.delegate else { return }
            let allowed = await delegate.page(self, requestPermission: .screen, host: origin.host)
            guard self.displayCaptureRequest?.id == requestID else { return }
            // WKDisplayCapturePermissionDecision: deny, screen prompt, window prompt.
            let picker = delegate.limitsCaptureToWindow ? 2 : 1
            self.finishDisplayCapture(allowed ? picker : 0)
        }
    }

    private func finishDisplayCapture(_ decision: Int) {
        guard let request = displayCaptureRequest else { return }
        displayCaptureRequest = nil
        request.decision(decision)
    }

    public func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                        initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        await delegate?.page(self, chooseFiles: FileChooserRequest(allowsMultiple: parameters.allowsMultipleSelection,
                                                                   allowsDirectories: parameters.allowsDirectories))
    }
}

/// Items the app adds to a page's right-click menu (Add Note, say). Given the web view and the
/// click point in it, top-left origin, in CSS pixels at zoom 1.
@MainActor
public enum PageMenuItems {
    public static var provider: ((NSView, CGPoint) -> [NSMenuItem])?
    #if DEBUG
    static var copyBoard: NSPasteboard?

    public static func checkCleanLinkMenu(in view: NSView) async -> String {
        guard let web = view as? ArkWebView, let window = web.window,
              let event = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [],
                                            timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                            eventNumber: 1, clickCount: 1, pressure: 1) else { return "fixture unavailable" }
        let board = NSPasteboard(name: .init("ark-clean-menu-\(UUID().uuidString)"))
        copyBoard = board
        defer { copyBoard = nil; board.releaseGlobally() }
        let target = CleanLinkMenuFixture(board: board)
        let menu = NSMenu()
        let original = NSMenuItem(title: "Copy Link", action: #selector(CleanLinkMenuFixture.copyLink(_:)), keyEquivalent: "")
        original.identifier = .init("WKMenuItemIdentifierCopyLink")
        original.target = target
        menu.addItem(original)
        web.willOpenMenu(menu, with: event)
        guard let clean = menu.items.first(where: { $0.identifier?.rawValue == "ArkCopyCleanLink" }),
              let action = clean.action else { return "clean menu item missing" }
        target.text = "https://example.com/path?keep=1&utm_source=fixture#section"
        target.delay = 0.1
        NSApp.sendAction(action, to: clean.target, from: clean)
        try? await Task.sleep(for: .milliseconds(350))
        let delayed = board.string(forType: .string) == "https://example.com/path?keep=1#section"
        target.text = "https://example.com/?utm_source=fixture&sig=abc"
        target.delay = 0
        NSApp.sendAction(action, to: clean.target, from: clean)
        try? await Task.sleep(for: .milliseconds(100))
        let signed = board.string(forType: .string) == target.text
        return "normal item retained: \(menu.items.contains(original)), delayed copy cleaned: \(delayed), signed URL preserved: \(signed)"
    }
    #endif
}

#if DEBUG
@MainActor private final class CleanLinkMenuFixture: NSObject {
    let board: NSPasteboard
    var text = ""
    var delay = 0.0
    init(board: NSPasteboard) { self.board = board }
    @objc func copyLink(_ sender: Any?) {
        let text = text
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [board] in
            board.clearContents()
            board.setString(text, forType: .string)
        }
    }
}
#endif

/// WKWebView with Ark's link menu wording: windows are tabs here.
final class ArkWebView: WKWebView {
    private let pageUndoManager = UndoManager()
    private var isMovingBetweenWindows = false

    override var undoManager: UndoManager? {
        isMovingBetweenWindows ? nil : pageUndoManager
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if window != nil, newWindow == nil { onEditorWillDetach?() }
        // WebKit clears its entries from the old window's undo manager here.
        // The page owns these entries, including while its tab is detached.
        isMovingBetweenWindows = true
        defer { isMovingBetweenWindows = false }
        super.viewWillMove(toWindow: newWindow)
    }

    var onVisibilityChanged: (() -> Void)?
    var onEditorWillDetach: (() -> Void)?
    var onEditorFocusRestored: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onEditorFocusRestored?() }
        return accepted
    }

    private lazy var wheelGlide = WheelGlide(self)

    override func otherMouseDown(with event: NSEvent) {
        switch event.buttonNumber {
        case 3 where canGoBack: goBack()
        case 4 where canGoForward: goForward()
        default: super.otherMouseDown(with: event)
        }
    }

    override func swipe(with event: NSEvent) {
        if event.deltaX > 0, canGoBack { goBack() }
        else if event.deltaX < 0, canGoForward { goForward() }
        else { super.swipe(with: event) }
    }

    override func scrollWheel(with event: NSEvent) {
        if wheelGlide.take(event) { return }
        if event.hasPreciseScrollingDeltas || !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            wheelGlide.stop()
        }
        super.scrollWheel(with: event)
    }

    /// Send a smoothed wheel step directly to WebKit without smoothing it again.
    func glide(_ event: NSEvent) { super.scrollWheel(with: event) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didDeminiaturizeNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowVisibilityChanged),
                                                   name: NSWindow.didDeminiaturizeNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(windowVisibilityChanged),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        onVisibilityChanged?()
    }
    override func viewDidUnhide() {
        super.viewDidUnhide()
        onVisibilityChanged?()
    }
    @objc private func windowVisibilityChanged() { onVisibilityChanged?() }
    private weak var linkCopyTarget: AnyObject?
    private var linkCopyAction: Selector?
    private weak var linkOpenTarget: AnyObject?
    private var linkOpenAction: Selector?
    enum MenuDestination: Equatable { case background, split, window(LinkWindowKind), privateWindow }
    var canOpenLinkWindow: ((LinkWindowKind) -> Bool)?
    private var menuAction: (destination: MenuDestination, time: TimeInterval)?

    func takeMenuDestination() -> MenuDestination? {
        defer { menuAction = nil }
        guard let menuAction else { return nil }
        let age = ProcessInfo.processInfo.systemUptime - menuAction.time
        return (0..<1).contains(age) ? menuAction.destination : nil
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        var p = convert(event.locationInWindow, from: nil)
        if !isFlipped { p.y = bounds.height - p.y }
        p = CGPoint(x: p.x / pageZoom, y: p.y / pageZoom)
        if let items = PageMenuItems.provider?(self, p), !items.isEmpty {
            menu.insertItem(.separator(), at: 0)
            for item in items.reversed() { menu.insertItem(item, at: 0) }
        }
        if let index = menu.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierOpenLinkInNewWindow" }),
           let split = menu.items[index].copy() as? NSMenuItem {
            let original = menu.items[index]
            linkOpenTarget = original.target as AnyObject?
            linkOpenAction = original.action
            var insertAt = index + 1
            if let background = original.copy() as? NSMenuItem {
                background.title = "Open Link in Background Tab"
                background.identifier = NSUserInterfaceItemIdentifier("ArkOpenLinkInBackgroundTab")
                background.target = self
                background.action = #selector(openLinkInBackground(_:))
                background.keyEquivalent = ""
                background.isAlternate = false
                menu.insertItem(background, at: insertAt)
                insertAt += 1
            }
            split.title = "Open Link in Split View"
            split.identifier = NSUserInterfaceItemIdentifier("ArkOpenLinkInSplitView")
            split.target = self
            split.action = #selector(openLinkInSplit(_:))
            split.keyEquivalent = ""
            split.isAlternate = false
            menu.insertItem(split, at: insertAt)
            insertAt += 1
            for kind in [LinkWindowKind.browser, .compact] {
                guard let item = original.copy() as? NSMenuItem else { continue }
                let compact = kind == .compact
                item.title = compact ? "Open Link in Little Ark" : "Open Link in New Window"
                item.identifier = NSUserInterfaceItemIdentifier(compact ? "ArkOpenLinkInLittleArk" : "ArkOpenLinkInNewWindow")
                item.target = self
                item.action = canOpenLinkWindow?(kind) == true
                    ? (compact ? #selector(openLinkInLittleArk(_:)) : #selector(openLinkInBrowserWindow(_:))) : nil
                item.isEnabled = item.action != nil
                item.keyEquivalent = ""
                item.isAlternate = false
                menu.insertItem(item, at: insertAt)
                insertAt += 1
            }
            if configuration.websiteDataStore.isPersistent, let privateItem = original.copy() as? NSMenuItem {
                privateItem.title = "Open Link in Private Window"
                privateItem.identifier = NSUserInterfaceItemIdentifier("ArkOpenLinkInPrivateTab")
                privateItem.target = self
                privateItem.action = #selector(openLinkInPrivate(_:))
                privateItem.keyEquivalent = ""
                privateItem.isAlternate = false
                menu.insertItem(privateItem, at: insertAt)
            }
        }
        if let index = menu.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierCopyLink" }),
           let clean = menu.items[index].copy() as? NSMenuItem {
            let original = menu.items[index]
            linkCopyTarget = original.target as AnyObject?
            linkCopyAction = original.action
            clean.title = "Copy Clean Link"
            clean.identifier = NSUserInterfaceItemIdentifier("ArkCopyCleanLink")
            clean.target = self
            clean.action = #selector(copyCleanLink(_:))
            clean.keyEquivalent = ""
            clean.isAlternate = false
            menu.insertItem(clean, at: index + 1)
        }
        for item in menu.items {
            switch item.identifier?.rawValue {
            case "WKMenuItemIdentifierOpenLinkInNewWindow": item.title = "Open Link in New Tab"
            case "WKMenuItemIdentifierOpenImageInNewWindow": item.title = "Open Image in New Tab"
            case "WKMenuItemIdentifierOpenMediaInNewWindow": item.title = "Open Video in New Tab"
            case "WKMenuItemIdentifierOpenFrameInNewWindow": item.title = "Open Frame in New Tab"
            default: break
            }
        }
    }

    private func openLink(_ item: NSMenuItem, in destination: MenuDestination) {
        guard let linkOpenAction else { return }
        menuAction = (destination, ProcessInfo.processInfo.systemUptime)
        if !NSApp.sendAction(linkOpenAction, to: linkOpenTarget, from: item) { menuAction = nil }
    }

    @objc private func openLinkInSplit(_ item: NSMenuItem) { openLink(item, in: .split) }
    @objc private func openLinkInBackground(_ item: NSMenuItem) { openLink(item, in: .background) }
    @objc private func openLinkInPrivate(_ item: NSMenuItem) { openLink(item, in: .privateWindow) }
    @objc private func openLinkInBrowserWindow(_ item: NSMenuItem) { openLink(item, in: .window(.browser)) }
    @objc private func openLinkInLittleArk(_ item: NSMenuItem) { openLink(item, in: .window(.compact)) }

    @objc private func copyCleanLink(_ item: NSMenuItem) {
        guard let linkCopyAction else { return }
        #if DEBUG
        let board = PageMenuItems.copyBoard ?? NSPasteboard.general
        #else
        let board = NSPasteboard.general
        #endif
        let previousChange = board.changeCount
        NSApp.sendAction(linkCopyAction, to: linkCopyTarget, from: item)
        Self.cleanCopiedLink(on: board, after: previousChange, attempts: 20)
    }

    private static func cleanCopiedLink(on board: NSPasteboard, after change: Int, attempts: Int) {
        guard board.changeCount != change else {
            if attempts > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    cleanCopiedLink(on: board, after: change, attempts: attempts - 1)
                }
            }
            return
        }
        guard let text = board.string(forType: .URL) ?? board.string(forType: .string),
              let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let cleaned = LinkCleaner.clean(url) else { return }
        board.clearContents()
        board.setString(cleaned.absoluteString, forType: .string)
    }
}

// MARK: - Downloads

/// Saves WKDownloads into the engine's downloads folder and mirrors them onto `EngineDownload`s.
@MainActor
final class DownloadBridge: NSObject, WKDownloadDelegate {
    weak var engine: WebKitEngine?
    private var items: [ObjectIdentifier: EngineDownload] = [:]
    private var progress: [ObjectIdentifier: NSKeyValueObservation] = [:]
    /// The page each download started from, for its quarantine record.
    private var origins: [ObjectIdentifier: URL] = [:]
    /// Names asked for up front (an extension's chrome.downloads.download({ filename })).
    private var requestedNames: [ObjectIdentifier: String] = [:]
    private var destinationFolders: [ObjectIdentifier: URL] = [:]
    private var partialFiles: [ObjectIdentifier: URL] = [:]
    // A resumed WebKit transfer can outlive the tab (or process) it came from.
    private var resumeViews: [ObjectIdentifier: WKWebView] = [:]
    private var stopped: [UUID: Checkpoint] = [:]

    private struct Checkpoint: Codable {
        let data: Data
        let partial: URL
        let destination: URL
        let source: URL
        let origin: URL?
        let profile: UUID?
        let date: Date
        let received: Int64
        let total: Int64
        let modified: Date

        var isIntact: Bool {
            guard partial.isFileURL, destination.isFileURL,
                  partial.deletingLastPathComponent() == destination.deletingLastPathComponent(),
                  partial.lastPathComponent.hasPrefix(".ark-"), partial.pathExtension == "download",
                  let info = try? partial.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
            else { return false }
            return info.isRegularFile == true && info.isSymbolicLink == false &&
                info.fileSize == Int(received) && info.contentModificationDate == modified
        }
    }
    private final class SourcePage {
        weak var page: WebKitPage?
        init(_ page: WebKitPage) { self.page = page }
    }
    private var pages: [ObjectIdentifier: SourcePage] = [:]
    private var retried: Set<ObjectIdentifier> = []
    private struct RefusedDownload {
        let item: EngineDownload
        let page: SourcePage
        let request: URLRequest
        let origin: URL?
        let filename: String
        let folder: URL
    }
    private var refused: [RefusedDownload] = []
    private var choosingFolder = false

    @discardableResult func adopt(_ download: WKDownload, from page: WebKitPage, filename: String? = nil) -> EngineDownload {
        let request = download.originalRequest
        let source = request?.url
        let item = EngineDownload(filename: source?.lastPathComponent ?? "Download", sourceURL: source)
        if case .named(let id) = page.profile { item.profileID = id }
        // Use the originating WebKit session. Do not keep cookies, headers or form data
        // in a retry closure, or retry a POST, blob or extension-supplied path.
        if filename == nil, let request, Self.canRestart(request) {
            item.retryHandler = { [weak self, weak page] item in
                guard let self, let page, !page.isClosed, let url = item.sourceURL else {
                    item.retryHandler = nil
                    item.status = .failed("Reopen the original page to download again.")
                    return
                }
                self.start(item, from: page, request: URLRequest(url: url), origin: url)
            }
        }
        track(download, as: item, from: page, origin: page.webView.url, filename: filename)
        page.delegate?.page(page, didStartDownload: item)
        return item
    }

    nonisolated static func canRestart(_ request: URLRequest) -> Bool {
        guard let url = request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil else { return false }
        return request.httpMethod?.uppercased() == "GET" && request.httpBody == nil && request.httpBodyStream == nil
    }

    private func track(_ download: WKDownload, as item: EngineDownload, from page: WebKitPage?,
                       origin: URL?, filename: String?, folder: URL? = nil, resuming: Bool = false) {
        let key = ObjectIdentifier(download)
        if let filename, !filename.isEmpty { requestedNames[key] = filename }
        origins[key] = origin
        if let page { pages[key] = SourcePage(page) }
        if resuming { retried.insert(key) }
        if let folder {
            destinationFolders[key] = folder
            retried.insert(key)
        }
        items[key] = item
        item.cancelHandler = { [weak self, weak download] in
            // WKDownload cancellation doesn't guarantee a subsequent failure callback.
            self?.finish(key)
            download?.cancel { _ in }
        }
        if resuming { enableStop(download, item: item) }
        progress[key] = download.progress.observe(\.completedUnitCount) { [weak self] p, _ in
            let received = p.completedUnitCount, total = p.totalUnitCount
            Task { @MainActor in
                guard let item = self?.items[key], item.status == .running else { return }
                if resuming && total <= 0 && received == 0 { return }
                item.bytesReceived = max(0, received)
                item.totalBytes = total > 0 ? total : -1
                item.progress = total > 0 ? min(1, Double(item.bytesReceived) / Double(total)) : 0
            }
        }
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let key = ObjectIdentifier(download)
        guard let item = items[key], item.status == .running else { return nil }
        if let response = response as? HTTPURLResponse, response.statusCode >= 400 {
            item.status = .failed("Server returned HTTP \(response.statusCode).")
            finish(key)
            return nil
        }
        item.finalURL = response.url
        item.mimeType = response.mimeType
        item.totalBytes = response.expectedContentLength
        var dir = destinationFolders[key] ?? engine?.downloadsDirectory ?? URL.downloadsDirectory
        var name = Self.downloadName(requestedNames[key] ?? suggestedFilename)
        let asksForFolder = UserDefaults.standard.bool(forKey: WebKitEngine.askDownloadFolderKey)
        var chosenFile: URL?
        if destinationFolders[key] == nil, asksForFolder {
            let chooser = NSSavePanel()
            chooser.nameFieldStringValue = name
            chooser.message = "Choose where to save this download."
            chooser.directoryURL = dir
            chooser.canCreateDirectories = true
            let response = await chooser.begin()
            guard items[key]?.status == .running, response == .OK, let file = chooser.url else {
                if items[key]?.status == .running { items[key]?.status = .cancelled }
                finish(key)
                return nil
            }
            dir = file.deletingLastPathComponent()
            name = Self.downloadName(file.lastPathComponent)
            chosenFile = file
        } else if destinationFolders[key] == nil, let requested = requestedNames[key] {
            dir = Self.extensionDownloadFolder(requested, in: dir)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        requestedNames[key] = name
        let reserved = Set(items.values.compactMap { $0.fileURL?.standardizedFileURL.path })
            .union(stopped.values.map { $0.destination.standardizedFileURL.path })
        let dest = chosenFile.map { Self.confirmedDestination($0, reserved: reserved) }
            ?? Self.uniqueDestination(for: name, in: dir, reserved: reserved)
        item.filename = dest.lastPathComponent
        item.fileURL = dest
        // WebKit can leave a cancelled transfer at its destination. Stage alongside
        // the file so completion is a same-volume move and retries keep the name.
        let partial = dir.appending(path: ".ark-\(UUID().uuidString).download")
        partialFiles[key] = partial
        if item.retryHandler != nil { enableStop(download, item: item) }
        return partial
    }

    private func enableStop(_ download: WKDownload, item: EngineDownload) {
        let key = ObjectIdentifier(download)
        item.stopHandler = { [weak self, weak download, weak item] in
            guard let self, let item, let download else {
                item?.cancel()
                return
            }
            // Only this callback owns the partial file until WebKit has flushed it.
            item.cancelHandler = nil
            download.cancel { [self, item] data in
                guard items[key] === item else { return }
                if item.status == .stopping {
                    keepPartial(key, item: item, data: data)
                    item.status = .stopped
                } else {
                    finish(key)
                }
            }
        }
    }

    private func keepPartial(_ key: ObjectIdentifier, item: EngineDownload, data: Data?) {
        guard let data, !data.isEmpty, let source = item.sourceURL, item.retryHandler != nil,
              let partial = partialFiles[key], let destination = item.fileURL,
              let info = try? partial.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let modified = info.contentModificationDate, let size = info.fileSize, size > 0 else {
            finish(key)
            return
        }
        let point = Checkpoint(data: data, partial: partial, destination: destination, source: source,
                               origin: origins[key], profile: item.profileID, date: item.startedAt,
                               received: Int64(size), total: item.totalBytes, modified: modified)
        partialFiles[key] = nil
        finish(key)
        install(point, on: item)
    }

    private func install(_ point: Checkpoint, on item: EngineDownload) {
        stopped[item.id] = point
        item.fileURL = point.destination
        item.bytesReceived = point.received
        item.totalBytes = point.total
        item.progress = point.total > 0 ? min(1, Double(point.received) / Double(point.total)) : 0
        item.cancelHandler = { [weak self, id = item.id] in
            guard let point = self?.stopped.removeValue(forKey: id), point.isIntact else { return }
            Self.discardPartial(point.partial)
        }
        item.resumeHandler = { [weak self] item in self?.resume(item) }
    }

    private func resume(_ item: EngineDownload) {
        guard let point = stopped.removeValue(forKey: item.id), let engine, point.isIntact else {
            item.cancelHandler = nil
            item.status = .failed("Partial file changed or missing")
            return
        }
        let config = WKWebViewConfiguration()
        let profile: BrowsingProfile = item.isPrivate ? .ephemeral : point.profile.map(BrowsingProfile.named) ?? .standard
        config.websiteDataStore = engine.websiteDataStore(for: profile)
        let view = WKWebView(frame: .zero, configuration: config)
        let attempt = Progress(totalUnitCount: 1)
        item.cancelHandler = { attempt.cancel() }
        // WebKit retains the destination in its opaque resume data. A resumed download
        // skips decideDestinationUsing, so reconnect the existing file and observer here.
        view.resumeDownload(fromResumeData: point.data) { [self, view] download in
            guard !attempt.isCancelled, item.status == .running else {
                download.cancel { _ in Self.discardPartial(point.partial) }
                return
            }
            let key = ObjectIdentifier(download)
            resumeViews[key] = view
            partialFiles[key] = point.partial
            track(download, as: item, from: nil, origin: point.origin, filename: nil, resuming: true)
        }
    }

    func checkpoint(for item: EngineDownload) -> Data? {
        guard !item.isPrivate, item.canResume, let point = stopped[item.id] else { return nil }
        return try? PropertyListEncoder().encode(point)
    }

    func restore(_ data: Data) -> EngineDownload? {
        guard let point = try? PropertyListDecoder().decode(Checkpoint.self, from: data),
              Self.canRestart(URLRequest(url: point.source)), point.isIntact else { return nil }
        let item = EngineDownload(filename: point.destination.lastPathComponent, sourceURL: point.source, startedAt: point.date)
        item.profileID = point.profile
        item.status = .stopped
        // Allow a second stop even when the originating tab has gone away.
        item.retryHandler = { [weak self] item in
            guard let self, let engine, let url = item.sourceURL else { item.status = .failed("Source unavailable"); return }
            let config = WKWebViewConfiguration()
            config.websiteDataStore = engine.websiteDataStore(for: item.profileID.map(BrowsingProfile.named) ?? .standard)
            let view = WKWebView(frame: .zero, configuration: config)
            let attempt = Progress(totalUnitCount: 1)
            item.cancelHandler = { attempt.cancel() }
            view.startDownload(using: URLRequest(url: url)) { [self, view] download in
                guard !attempt.isCancelled, item.status == .running else { download.cancel { _ in }; return }
                resumeViews[ObjectIdentifier(download)] = view
                track(download, as: item, from: nil, origin: url, filename: nil)
            }
        }
        install(point, on: item)
        return item
    }

    func downloadDidFinish(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        guard let item = items[key], item.status == .running else { return }
        defer { finish(key) }
        guard let partial = partialFiles[key], let destination = item.fileURL,
              let size = try? partial.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            item.status = .failed("The downloaded file is unavailable.")
            return
        }
        // Another app may have saved a file here while the download was running.
        let reserved = Set(items.compactMap { $0.key == key ? nil : $0.value.fileURL?.standardizedFileURL.path })
        let url = Self.uniqueDestination(for: destination.lastPathComponent, in: destination.deletingLastPathComponent(),
                                         reserved: reserved)
        Self.quarantine(partial, source: item.sourceURL, origin: origins[key])
        do { try FileManager.default.moveItem(at: partial, to: url) }
        catch {
            item.status = .failed(error.localizedDescription)
            return
        }
        partialFiles[key] = nil
        item.filename = url.lastPathComponent
        item.fileURL = url
        item.fileSize = Int64(size)
        item.bytesReceived = Int64(size)
        item.totalBytes = Int64(size)
        item.progress = 1
        item.retryHandler = nil
        item.status = .finished
        DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: url.path)
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        let key = ObjectIdentifier(download)
        if let item = items[key], item.status == .running, download.progress.completedUnitCount == 0,
           !retried.contains(key), Self.folderRefused(error), let source = pages[key], source.page?.isClosed == false,
           let request = download.originalRequest, (request.httpMethod ?? "GET").uppercased() == "GET",
           request.httpBody == nil, request.httpBodyStream == nil,
           let scheme = request.url?.scheme?.lowercased(), ["http", "https"].contains(scheme),
           let folder = item.fileURL?.deletingLastPathComponent() {
            let entry = RefusedDownload(item: item, page: source, request: request, origin: origins[key],
                                        filename: requestedNames[key] ?? item.filename, folder: folder)
            finish(key)
            if !UserDefaults.standard.bool(forKey: WebKitEngine.askDownloadFolderKey), let engine,
               engine.downloadsDirectory.standardizedFileURL != folder.standardizedFileURL {
                retry(entry, in: engine.downloadsDirectory)
                return
            }
            refused.append(entry)
            chooseDownloadFolder()
            return
        }
        if let item = items[key], item.status == .running {
            keepPartial(key, item: item, data: resumeData)
            switch (error as? URLError)?.code {
            case .networkConnectionLost: item.status = .failed("Connection lost")
            case .timedOut: item.status = .failed("Timed out")
            case .notConnectedToInternet: item.status = .failed("Offline")
            default: item.status = .failed(error.localizedDescription)
            }
        }
    }

    private func chooseDownloadFolder() {
        guard !choosingFolder, !refused.isEmpty else { return }
        choosingFolder = true
        let panel = NSOpenPanel()
        panel.message = "Choose a folder for downloads."
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.begin { [weak self] result in
            MainActor.assumeIsolated {
                guard let self else { return }
                let pending = self.refused
                self.refused.removeAll()
                self.choosingFolder = false
                guard result == .OK, let folder = panel.url else {
                    for entry in pending where entry.item.status == .running {
                        entry.item.status = .failed("The downloads folder refused access.")
                    }
                    return
                }
                if let engine = self.engine, pending.contains(where: {
                    $0.item.status == .running && $0.page.page?.isClosed == false &&
                    $0.folder.standardizedFileURL == engine.downloadsDirectory.standardizedFileURL
                }) { engine.rememberDownloadsDirectory(folder) }
                for entry in pending { self.retry(entry, in: folder) }
            }
        }
    }

    private func retry(_ entry: RefusedDownload, in folder: URL) {
        guard entry.item.status == .running else { return }
        guard let page = entry.page.page, !page.isClosed else {
            entry.item.status = .failed("The page that started the download was closed.")
            return
        }
        start(entry.item, from: page, request: entry.request, origin: entry.origin, filename: entry.filename, folder: folder)
    }

    private func start(_ item: EngineDownload, from page: WebKitPage, request: URLRequest, origin: URL?,
                       filename: String? = nil, folder: URL? = nil) {
        // A cancel and a second retry can both land before WebKit returns the first handle.
        let attempt = Progress(totalUnitCount: 1)
        item.cancelHandler = { attempt.cancel() }
        page.webView.startDownload(using: request) { [weak self] download in
            guard !attempt.isCancelled, item.status == .running else { download.cancel { _ in }; return }
            guard let self, !page.isClosed else {
                download.cancel { _ in }
                item.status = .failed("The page that started the download was closed.")
                return
            }
            item.fileURL = nil
            item.bytesReceived = 0
            item.totalBytes = -1
            item.progress = 0
            self.track(download, as: item, from: page, origin: origin, filename: filename, folder: folder)
        }
    }

    nonisolated static func folderRefused(_ error: Error) -> Bool {
        var current: NSError? = error as NSError
        var seen = Set<ObjectIdentifier>()
        while let found = current, seen.insert(ObjectIdentifier(found)).inserted {
            switch found.domain {
            case NSURLErrorDomain where [NSURLErrorCannotCreateFile, NSURLErrorCannotOpenFile, NSURLErrorNoPermissionsToReadFile].contains(found.code): return true
            case NSCocoaErrorDomain where [NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError].contains(found.code): return true
            case NSPOSIXErrorDomain where [Int(EPERM), Int(EACCES), Int(EROFS)].contains(found.code): return true
            default: current = found.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        return false
    }

    private func finish(_ key: ObjectIdentifier) {
        progress[key] = nil
        if let partial = partialFiles.removeValue(forKey: key) { Self.discardPartial(partial) }
        resumeViews[key] = nil
        items[key]?.stopHandler = nil
        items[key]?.cancelHandler = nil
        items[key] = nil
        origins[key] = nil
        requestedNames[key] = nil
        destinationFolders[key] = nil
        pages[key] = nil
        retried.remove(key)
    }

    private static func discardPartial(_ partial: URL) {
        // Never recursively remove a replacement directory.
        _ = partial.withUnsafeFileSystemRepresentation { path in path.map { unlink($0) } }
    }

    /// Marks a finished download as coming from the internet, so Gatekeeper checks an app or
    /// installer before it first opens, as it does for Safari's downloads. Ark isn't sandboxed,
    /// so macOS doesn't do this for it. A file that already carries the mark keeps it.
    nonisolated static func quarantine(_ file: URL, source: URL?, origin: URL?) {
        var url = file
        if let existing = try? url.resourceValues(forKeys: [.quarantinePropertiesKey]), existing.quarantineProperties != nil { return }
        var props: [String: Any] = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
            kLSQuarantineAgentNameKey as String: Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Ark",
            kLSQuarantineAgentBundleIdentifierKey as String: Bundle.main.bundleIdentifier ?? "app.vezham.ark",
            kLSQuarantineTimeStampKey as String: Date(),
        ]
        // Only real web addresses are recorded: a data: or blob: URL can be huge and says nothing.
        if let source, ["http", "https"].contains(source.scheme?.lowercased() ?? "") { props[kLSQuarantineDataURLKey as String] = source }
        if let origin, ["http", "https"].contains(origin.scheme?.lowercased() ?? "") { props[kLSQuarantineOriginURLKey as String] = origin }
        var values = URLResourceValues()
        values.quarantineProperties = props
        do { try url.setResourceValues(values) } catch { print("Couldn't quarantine \(file.lastPathComponent): \(error)") }
    }

    nonisolated static func downloadName(_ proposed: String) -> String {
        let name = (proposed as NSString).lastPathComponent
        return ["", ".", "..", "/"].contains(name) ? "Download" : name
    }

    /// The save panel has already confirmed replacement. Keep the old file recoverable in Trash;
    /// if it cannot be moved, or another download reserved the name, use a numbered destination.
    nonisolated static func confirmedDestination(_ file: URL, reserved: Set<String>) -> URL {
        let fm = FileManager.default
        guard !reserved.contains(file.standardizedFileURL.path) else {
            return uniqueDestination(for: file.lastPathComponent, in: file.deletingLastPathComponent(), reserved: reserved)
        }
        guard fm.fileExists(atPath: file.path) else { return file }
        if (try? fm.trashItem(at: file, resultingItemURL: nil)) != nil, !fm.fileExists(atPath: file.path) { return file }
        return uniqueDestination(for: file.lastPathComponent, in: file.deletingLastPathComponent(), reserved: reserved)
    }

    /// Extension-supplied paths are relative to Downloads. Reject traversal and symlinked
    /// directories; a rejected or unavailable path falls back to the downloads folder.
    nonisolated static func extensionDownloadFolder(_ proposed: String, in base: URL) -> URL {
        let parts = proposed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count > 1, !proposed.hasPrefix("/"), !proposed.hasPrefix("~"),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains(":") && !$0.contains("\\") }) else { return base }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: base, withIntermediateDirectories: true)
            var folder = base
            for component in parts.dropLast() {
                folder.append(path: component, directoryHint: .isDirectory)
                if let values = try? folder.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]) {
                    guard values.isSymbolicLink != true, values.isDirectory == true else { return base }
                } else {
                    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
                }
            }
            return folder
        } catch {
            return base
        }
    }

    /// "report.pdf" becomes "report 2.pdf" if taken.
    nonisolated static func uniqueDestination(for filename: String, in dir: URL, reserved: Set<String> = []) -> URL {
        let fm = FileManager.default
        let safeName = downloadName(filename)
        let base = (safeName as NSString).deletingPathExtension
        let ext = (safeName as NSString).pathExtension
        var candidate = dir.appending(path: safeName)
        var n = 2
        while fm.fileExists(atPath: candidate.path) || reserved.contains(candidate.standardizedFileURL.path) {
            candidate = dir.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}

extension WebKitEngine {
    /// May contain sensitive request details. Only persist encrypted and locally.
    public func downloadCheckpoint(for item: EngineDownload) -> Data? { downloads.checkpoint(for: item) }
    public func restoreStoppedDownload(_ data: Data) -> EngineDownload? { downloads.restore(data) }
}
#endif

private extension CaptureState {
    init(_ state: WKMediaCaptureState) {
        switch state {
        case .active: self = .on
        case .muted: self = .muted
        default: self = .off
        }
    }
}

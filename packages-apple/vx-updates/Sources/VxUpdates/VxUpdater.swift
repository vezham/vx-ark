import AppKit
import Observation
@preconcurrency import Sparkle

/// One Sparkle session shared by Settings, the application menu and all app windows.
@MainActor
@Observable
public final class VxUpdater: NSObject, SPUUpdaterDelegate {
    public let isEnabled: Bool
    let appName: String
    private let activity: @MainActor () -> Set<UpdateBlocker>
    private let noticeTarget: @MainActor (UUID?) -> UUID?
    let openSettings: @MainActor () -> Void

    enum Status: Equatable {
        case idle, checking, current, available, downloading, preparing, ready, waitingForIdle
        case onQuit, restarting, retryRelaunch, unavailable, failed
    }

    private(set) var status = Status.idle
    private(set) var version = ""
    private(set) var lastChecked: Date?
    private(set) var progress: Double?
    private(set) var noticeWindow: UUID?
    private(set) var noticeVisible = false
    private(set) var blockedBy: Set<UpdateBlocker> = []
    private var sparkleCanCheck = false
    // Sparkle allows "Check for Updates" to refocus an existing offer. After
    // cancellation we need a fresh check, so wait for that session to finish.
    private var endingSession = false
    private var previousStatus = Status.idle
    @ObservationIgnored private var updater: SPUUpdater?
    @ObservationIgnored private var observation: NSKeyValueObservation?
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    @ObservationIgnored private var automaticRelaunch = false
    @ObservationIgnored private var reply: ((SPUUserUpdateChoice) -> Void)?
    @ObservationIgnored private var retryTermination: (() -> Void)?
    @ObservationIgnored private var expectedBytes: UInt64 = 0
    @ObservationIgnored private var receivedBytes: UInt64 = 0
    fileprivate var cancellation: (() -> Void)?

    public var canCheck: Bool { isEnabled && sparkleCanCheck && !endingSession && !busy && !canRelaunch && status != .available }
    var busy: Bool { status == .checking || status == .downloading || status == .preparing || status == .restarting }
    var canRelaunch: Bool { status == .ready || status == .waitingForIdle || status == .retryRelaunch }
    var canCancel: Bool { cancellation != nil && (status == .checking || status == .downloading) }

    // Keep a previous explicit Sparkle opt-out. Its silent install driver is disabled
    // in Info.plist so it cannot bypass our progress UI or restart policy.
    private static let downloadKey = "SUAutomaticallyUpdate"
    var downloadsAutomatically: Bool = {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: VxUpdater.downloadKey) == nil || defaults.bool(forKey: VxUpdater.downloadKey)
    }() {
        didSet { UserDefaults.standard.set(downloadsAutomatically, forKey: Self.downloadKey) }
    }

    var checksAutomatically: Bool {
        get { access(keyPath: \.checksAutomatically); return updater?.automaticallyChecksForUpdates ?? false }
        set {
            withMutation(keyPath: \.checksAutomatically) { updater?.automaticallyChecksForUpdates = newValue }
        }
    }

    var checkInterval: TimeInterval {
        get { access(keyPath: \.checkInterval); return updater?.updateCheckInterval ?? 86_400 }
        set {
            withMutation(keyPath: \.checkInterval) { updater?.updateCheckInterval = newValue }
        }
    }

    /// Use one updater per app. The host opts in only for direct distribution builds.
    public init(
        enabled: Bool,
        appName: String? = nil,
        activity: @escaping @MainActor () -> Set<UpdateBlocker> = { [] },
        noticeTarget: @escaping @MainActor (UUID?) -> UUID? = { $0 },
        openSettings: @escaping @MainActor () -> Void
    ) {
        self.isEnabled = enabled
        self.appName = appName ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? ProcessInfo.processInfo.processName
        self.activity = activity
        self.noticeTarget = noticeTarget
        self.openSettings = openSettings
        super.init()
        guard enabled else { return }
        UpdateActivity.startMonitoringSession()
        let driver = UpdateDriver(hostBundle: .main, delegate: nil)
        driver.updates = self
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
        self.updater = updater
        do {
            try updater.start()
        } catch {
            status = .failed
            NSAlert(error: error).runModal()
            return
        }
        lastChecked = updater.lastUpdateCheckDate
        observation = updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, change in
            MainActor.assumeIsolated { self?.sparkleCanCheck = change.newValue ?? false }
        }
    }

    public func checkForUpdates(in window: UUID? = nil) {
        guard canCheck, let updater else { return }
        previousStatus = status
        noticeWindow = window
        noticeVisible = window != nil
        status = .checking
        updater.checkForUpdates()
    }

    func showsNotice(in window: UUID?) -> Bool {
        noticeVisible && noticeTarget(noticeWindow) == window
    }

    private func blockers() -> Set<UpdateBlocker> {
        UpdateActivity.blockers().union(activity())
    }

    public func dismissNotice() {
        noticeVisible = false
        noticeWindow = nil
    }

    func cancel() {
        guard canCancel, let cancel = cancellation else { return }
        endingSession = true
        cancellation = nil
        status = status == .checking ? previousStatus : .idle
        dismissNotice()
        cancel()
    }

    fileprivate func offer(_ item: SUAppcastItem, state: SPUUserUpdateState,
                           reply: @escaping (SPUUserUpdateChoice) -> Void) {
        lastChecked = .now
        version = item.displayVersionString
        cancellation = nil
        if state.stage == .installing {
            ready(reply)
            return
        }
        self.reply = reply
        status = .available
        if (state.userInitiated || canPrepareWithoutAuthorization)
            && (state.stage == .downloaded || (checksAutomatically && downloadsAutomatically)) {
            download()
        } else {
            noticeVisible = true
        }
    }

    // Sparkle may ask for admin privileges during preparation. On shared or
    // managed installs wait for an explicit action instead of interrupting work.
    private var canPrepareWithoutAuthorization: Bool {
        let app = Bundle.main.bundleURL
        let files = FileManager.default
        guard files.isWritableFile(atPath: app.path),
              files.isWritableFile(atPath: app.deletingLastPathComponent().path),
              let attributes = try? files.attributesOfItem(atPath: app.path),
              let owner = attributes[.ownerAccountID] as? NSNumber else { return false }
        return owner.uint32Value == geteuid()
    }

    func download() {
        guard status == .available, let reply else { return }
        self.reply = nil
        progress = nil
        status = .downloading
        // At the offer stage Sparkle's install choice starts download and
        // preparation only. It asks again before terminating the application.
        reply(.install)
    }

    func remindLater() {
        guard status == .available, let reply else { return }
        endingSession = true
        self.reply = nil
        status = .idle
        dismissNotice()
        reply(.dismiss)
    }

    fileprivate func startDownload(_ cancellation: @escaping () -> Void) {
        // A failed delta can start a second download for the full archive.
        self.cancellation = cancellation
        progress = nil
        receivedBytes = 0
        expectedBytes = 0
        status = .downloading
    }

    fileprivate func received(length: UInt64 = 0, expected: UInt64? = nil) {
        guard status == .downloading else { return }
        if let expected { expectedBytes = expected }
        receivedBytes += length
        if expectedBytes > 0 { progress = min(1, Double(receivedBytes) / Double(expectedBytes)) }
    }

    fileprivate func preparing(_ fraction: Double? = nil) {
        cancellation = nil
        status = .preparing
        progress = fraction.map { min(max($0, 0), 1) }
    }

    func ready(_ reply: @escaping (SPUUserUpdateChoice) -> Void) {
        self.reply = reply
        cancellation = nil
        progress = nil
        status = .ready
        noticeVisible = true
    }

    func installOnQuit() {
        guard canRelaunch, let action = reply else { return }
        stopWaiting()
        endingSession = true
        self.reply = nil
        status = .onQuit
        dismissNotice()
        // The prepared Sparkle installer watches for natural termination.
        // Dismissing releases the session without sending a quit or relaunch event.
        action(.dismiss)
    }

    func relaunchWhenIdle() {
        guard status == .ready else { return }
        status = .waitingForIdle
        blockedBy = blockers()
        dismissNotice()
        // Require a continuous quiet interval, not a transient Space switch or
        // a window disappearing briefly during a full-screen transition.
        idleTask = Task { [weak self] in
            var interval = IdleInterval()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard let self, self.status == .waitingForIdle else { return }
                let blockers = self.blockers()
                if self.blockedBy != blockers { self.blockedBy = blockers }
                if interval.isReady(blocked: !blockers.isEmpty) {
                    self.relaunch(automatic: true)
                    return
                }
            }
        }
    }

    private func stopWaiting() {
        idleTask?.cancel()
        idleTask = nil
        blockedBy = []
    }

    func relaunchNow() { relaunch(automatic: false) }

    private func relaunch(automatic: Bool) {
        guard canRelaunch, reply != nil || retryTermination != nil else { return }
        stopWaiting()
        automaticRelaunch = automatic
        status = .restarting
        let action = reply
        let retry = retryTermination
        reply = nil
        // Sparkle supplies the retry callback only once, even if a second quit is vetoed.
        if let action { action(.install) } else { retry?() }
    }

    // Sparkle invokes this on the main thread just before it asks its installer
    // to terminate the app. Explicit relaunches still use the host’s quit guards.
    public func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        guard automaticRelaunch else { return true }
        guard blockers().isEmpty else {
            automaticRelaunch = false
            status = .onQuit
            return false
        }
        return true
    }

    public func allowTermination() -> Bool {
        guard automaticRelaunch else { return true }
        automaticRelaunch = false
        guard blockers().isEmpty else {
            terminationCancelled()
            return false
        }
        return true
    }

    fileprivate func installing(retry: @escaping () -> Void) {
        retryTermination = retry
    }

    public func terminationCancelled() {
        guard status == .restarting else { return }
        automaticRelaunch = false
        // Sparkle has already sent a quit event. Only its retry callback remains.
        status = .retryRelaunch
        noticeVisible = true
    }

    public func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        let reason = (error as NSError).userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber
        switch reason.flatMap({ SPUNoUpdateFoundReason(rawValue: $0.int32Value) }) {
        case .onLatestVersion, .onNewerThanLatestVersion:
            status = .current
        default:
            dismissNotice()
            status = .unavailable
        }
        lastChecked = .now
    }

    public func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        endingSession = false
        cancellation = nil
        reply = nil
        retryTermination = nil
        automaticRelaunch = false
        stopWaiting()
        if busy || canRelaunch || status == .available {
            status = error == nil ? .idle : .failed
        }
    }

    fileprivate func failed() {
        cancellation = nil
        status = .failed
    }
}

/// Use Sparkle's standard presentations for special upgrades, permissions,
/// compatibility and installation errors. Regular updates use the shared controls.
@MainActor
private final class UpdateDriver: SPUStandardUserDriver {
    weak var updates: VxUpdater?
    private var useStandardUI = false

    override func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        updates?.cancellation = cancellation
    }

    override func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                                  reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard let updates, !appcastItem.isInformationOnlyUpdate, !appcastItem.isMajorUpgrade,
              appcastItem.signingValidationStatus != .failed else {
            useStandardUI = true
            super.showUpdateFound(with: appcastItem, state: state, reply: reply)
            return
        }
        updates.offer(appcastItem, state: state, reply: reply)
    }

    override func showUpdateInFocus() {
        if useStandardUI { super.showUpdateInFocus() } else { updates?.openSettings() }
    }

    override func showDownloadInitiated(cancellation: @escaping () -> Void) {
        if useStandardUI { super.showDownloadInitiated(cancellation: cancellation) }
        else { updates?.startDownload(cancellation) }
    }

    override func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        if useStandardUI { super.showDownloadDidReceiveExpectedContentLength(expectedContentLength) }
        else { updates?.received(expected: expectedContentLength) }
    }

    override func showDownloadDidReceiveData(ofLength length: UInt64) {
        if useStandardUI { super.showDownloadDidReceiveData(ofLength: length) }
        else { updates?.received(length: length) }
    }

    override func showDownloadDidStartExtractingUpdate() {
        if useStandardUI { super.showDownloadDidStartExtractingUpdate() }
        else { updates?.preparing() }
    }

    override func showExtractionReceivedProgress(_ progress: Double) {
        if useStandardUI { super.showExtractionReceivedProgress(progress) }
        else { updates?.preparing(progress) }
    }

    override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        if useStandardUI { super.showReady(toInstallAndRelaunch: reply) }
        else { updates?.ready(reply) }
    }

    override func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool,
                                       retryTerminatingApplication retry: @escaping () -> Void) {
        if useStandardUI {
            super.showInstallingUpdate(withApplicationTerminated: applicationTerminated, retryTerminatingApplication: retry)
        } else if !applicationTerminated {
            updates?.installing(retry: retry)
        }
    }

    override func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        if updates?.status == .current { acknowledgement() }
        else { super.showUpdateNotFoundWithError(error, acknowledgement: acknowledgement) }
    }

    override func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        let problem = error as NSError
        updates?.failed()
        guard !useStandardUI, problem.domain == SUSparkleErrorDomain,
              problem.code == SUError.downloadError.rawValue || problem.code == SUError.appcastError.rawValue else {
            super.showUpdaterError(error, acknowledgement: acknowledgement)
            return
        }
        acknowledgement()
    }

    override func dismissUpdateInstallation() {
        useStandardUI = false
        super.dismissUpdateInstallation()
    }
}

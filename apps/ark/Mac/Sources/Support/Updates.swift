import SwiftUI
@preconcurrency import Sparkle

/// Sparkle owns feed validation, downloads and installation. Only the initial check
/// uses Ark's inline feedback, and only when there's a window to show it in.
@MainActor
@Observable
final class Updates: NSObject, SPUUpdaterDelegate {
    static let isEnabled = Bundle.main.object(forInfoDictionaryKey: "ArkUpdates") as? String == "YES"

    enum Status: Equatable {
        case idle, checking, current, available(String), unavailable, failed

        var buttonTitle: String {
            switch self {
            case .failed: "Try Again"
            case .available: "View Update"
            default: "Check Now"
            }
        }

        var title: String {
            switch self {
            case .idle: "Ark"
            case .checking: "Checking for updates…"
            case .current: "Ark is up to date"
            case .available(let version): "Ark \(version) is available"
            case .unavailable: "No compatible update"
            case .failed: "Couldn’t check for updates"
            }
        }
    }

    private(set) var status = Status.idle
    private(set) var lastChecked: Date?
    private(set) var noticeWindow: UUID?
    private var sparkleCanCheck = false
    var canCheck: Bool { sparkleCanCheck && status != .checking }
    @ObservationIgnored var settingsVisible = false
    @ObservationIgnored private var updater: SPUUpdater?
    @ObservationIgnored private var observation: NSKeyValueObservation?
    @ObservationIgnored fileprivate var cancelCheck: (() -> Void)?
    @ObservationIgnored private var previousStatus = Status.idle

    override init() {
        super.init()
        // Development builds must never replace themselves with a release.
        guard Self.isEnabled else { return }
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

    func checkForUpdates(in window: UUID? = nil) {
        guard canCheck, let updater else { return }
        // A second command should bring an existing install offer to the front.
        if !updater.sessionInProgress {
            previousStatus = status
            noticeWindow = window
            status = .checking
        }
        updater.checkForUpdates()
    }

    func cancel() {
        cancelCheck?()
        cancelCheck = nil
    }

    func dismissNotice(in window: UUID) {
        if noticeWindow == window { noticeWindow = nil }
    }

    fileprivate var hasInlineFeedback: Bool { noticeWindow != nil || settingsVisible }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        noticeWindow = nil
        cancelCheck = nil
        status = .available(item.displayVersionString)
        lastChecked = .now
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        let reason = (error as NSError).userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber
        switch reason.flatMap({ SPUNoUpdateFoundReason(rawValue: $0.int32Value) }) {
        case .onLatestVersion, .onNewerThanLatestVersion:
            status = .current
        default:
            // Let Sparkle explain system requirements or a skipped update.
            noticeWindow = nil
            status = .unavailable
        }
        lastChecked = .now
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        cancelCheck = nil
        if status == .checking {
            if error != nil {
                status = .failed
            } else {
                noticeWindow = nil
                status = previousStatus
            }
        }
    }

    var checksAutomatically: Bool {
        get { access(keyPath: \.checksAutomatically); return updater?.automaticallyChecksForUpdates ?? false }
        set {
            withMutation(keyPath: \.checksAutomatically) { updater?.automaticallyChecksForUpdates = newValue }
        }
    }

    var installsAutomatically: Bool {
        get { access(keyPath: \.installsAutomatically); return updater?.automaticallyDownloadsUpdates ?? false }
        set {
            withMutation(keyPath: \.installsAutomatically) { updater?.automaticallyDownloadsUpdates = newValue }
        }
    }
}

@MainActor
private final class UpdateDriver: SPUStandardUserDriver {
    weak var updates: Updates?

    override func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        guard let updates, updates.hasInlineFeedback else {
            super.showUserInitiatedUpdateCheck(cancellation: cancellation)
            return
        }
        updates.cancelCheck = cancellation
    }

    override func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        guard let updates, updates.hasInlineFeedback, updates.status == .current else {
            super.showUpdateNotFoundWithError(error, acknowledgement: acknowledgement)
            return
        }
        acknowledgement()
    }

    override func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        // Only a feed request failure belongs in the row. Keep Sparkle's detailed
        // alerts for signing, compatibility and installation failures.
        let problem = error as NSError
        guard let updates, updates.hasInlineFeedback, updates.status == .checking,
              problem.domain == SUSparkleErrorDomain,
              problem.code == SUError.downloadError.rawValue || problem.code == SUError.appcastError.rawValue else {
            super.showUpdaterError(error, acknowledgement: acknowledgement)
            return
        }
        acknowledgement()
    }
}

struct UpdateSettingsRow: View {
    @Environment(Updates.self) private var updates

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 38, height: 38)
                .overlay(alignment: .bottomTrailing) {
                    if updates.status == .current {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette).foregroundStyle(.white, .green)
                            .background(.white, in: Circle())
                    }
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(updates.status.title).font(.headline)
                Group {
                    if let date = updates.lastChecked {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text("Last checked \(date.formatted(.relative(presentation: .named, unitsStyle: .wide)))")
                        }
                    } else if updates.status == .failed {
                        Text("Try again later.")
                    } else {
                        Text("Installed on this Mac")
                    }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if updates.status == .checking {
                ProgressView().controlSize(.small).accessibilityLabel("Checking for updates")
                Button("Cancel") { updates.cancel() }.buttonBorderShape(.capsule)
            } else {
                Button(updates.status.buttonTitle) { updates.checkForUpdates() }
                    .buttonBorderShape(.capsule)
                    .disabled(!updates.canCheck)
            }
        }
        .onAppear { updates.settingsVisible = true }
        .onDisappear { updates.settingsVisible = false }
    }
}

struct UpdateNotice: View {
    let window: UUID
    @Environment(Updates.self) private var updates

    var body: some View {
        if updates.noticeWindow == window {
            HStack(spacing: 9) {
                if updates.status == .checking {
                    ProgressView().controlSize(.small)
                    Text("Checking for updates")
                    ToastDismissButton(label: "Cancel update check") { updates.cancel() }
                } else {
                    Image(systemName: updates.status == .current ? "checkmark.circle.fill" : "exclamationmark.triangle")
                        .accessibilityHidden(true)
                    Text(updates.status.title)
                    if updates.status == .failed {
                        Button("Try Again") { updates.checkForUpdates(in: window) }
                            .foregroundStyle(Color.accentColor)
                            .fixedSize()
                    } else if updates.status == .current {
                        ToastDismissButton { updates.dismissNotice(in: window) }
                    }
                }
            }
            .font(.body.weight(.medium))
            .foregroundStyle(.primary)
            .buttonStyle(.plain)
            .padding(.leading, 16)
            .padding(.trailing, updates.status == .failed ? 16 : 8)
            .padding(.vertical, 8)
            .frame(minHeight: 40, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 20))
            .task(id: updates.status) {
                guard updates.status != .checking else { return }
                do { try await Task.sleep(for: .seconds(updates.status == .failed ? 6 : 3)) }
                catch { return }
                updates.dismissNotice(in: window)
            }
        }
    }
}

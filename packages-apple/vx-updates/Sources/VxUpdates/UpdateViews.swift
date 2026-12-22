import SwiftUI
import VxAbout

extension VxUpdater {
    var compactStatus: String {
        switch status {
        case .idle: "Check for Updates"
        case .checking: "Checking…"
        case .current: "Up to Date"
        case .available: "Update Available"
        case .downloading: "Downloading…"
        case .preparing: "Preparing…"
        case .ready: "Ready to Install"
        case .waitingForIdle: "Waiting for Idle"
        case .onQuit: "Installs on Quit"
        case .restarting: "Relaunching…"
        case .retryRelaunch: "Relaunch Paused"
        case .unavailable: "No Compatible Update"
        case .failed: "Update Failed"
        }
    }

    var title: String {
        switch status {
        case .idle: appName
        case .checking: "Checking for updates…"
        case .current: "\(appName) is up to date"
        case .available: "\(appName) \(version) is available"
        case .downloading: "Downloading \(appName) \(version)"
        case .preparing: "Preparing \(appName) \(version)"
        case .ready: "\(appName) \(version) is ready"
        case .waitingForIdle: "Relaunch when idle"
        case .onQuit: "\(appName) \(version) will install on quit"
        case .restarting: "Relaunching \(appName)…"
        case .retryRelaunch: "Relaunch paused"
        case .unavailable: "No compatible update"
        case .failed: "Couldn’t update \(appName)"
        }
    }

    var waitingReason: String {
        if blockedBy.contains(.call) { return "Waiting for your call to end." }
        if blockedBy.contains(.playback) { return "Waiting for media playback to stop." }
        if blockedBy.contains(.download) { return "Waiting for downloads to finish." }
        if blockedBy.contains(.unsavedInput) { return "Waiting for you to finish editing." }
        if blockedBy.contains(.prompt) { return "Waiting for a prompt to close." }
        if blockedBy.contains(.displayUnavailable) { return "Waiting for your Mac to wake and unlock." }
        for blocker in blockedBy {
            if case let .other(reason) = blocker { return reason }
        }
        return "\(appName) will relaunch once all its windows are out of sight."
    }
}

/// A shortcut to the host's update page. Opening it never starts a check or an install.
public struct VxUpdateStatusLink: View {
    @Environment(VxUpdater.self) private var updates
    private let action: () -> Void

    public init(action: @escaping () -> Void) {
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Text("Software Update")
                Spacer()
                Text(updates.compactStatus)
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Software Update")
        .accessibilityValue(updates.compactStatus)
    }
}

public struct VxUpdateSettingsRow: View {
    @Environment(VxUpdater.self) private var updates

    public init() {}

    public var body: some View {
        HStack(spacing: 8) {
            VxAppIcon().frame(width: 38, height: 38)
                .overlay(alignment: .bottomTrailing) {
                    if updates.status == .current {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette).foregroundStyle(.white, .green)
                            .background(.white, in: Circle())
                    }
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(updates.title).font(.headline)
                if updates.status == .downloading || updates.status == .preparing {
                    UpdateProgress()
                } else {
                    detail.font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            UpdateActions()
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder private var detail: some View {
        switch updates.status {
        case .waitingForIdle: Text(updates.waitingReason)
        case .ready: Text("Installs when you quit.")
        case .onQuit: Text("You can keep working.")
        case .retryRelaunch: Text("Finish your work before retrying. \(updates.appName) will reopen when you quit.")
        case .failed: Text("Please try again later.")
        default:
            if let date = updates.lastChecked {
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    Text("Last checked \(date.formatted(.relative(presentation: .named, unitsStyle: .wide)))")
                }
            } else {
                Text("Installed on this Mac")
            }
        }
    }
}

/// Inline controls for a grouped Software Update form. Search destinations use the row titles.
public struct VxAutomaticUpdatesSection: View {
    public static let searchItems = [
        "Automatic Updates", "Check for updates automatically", "Check frequency", "Download updates automatically",
    ]

    @Environment(VxUpdater.self) private var updates

    public init() {}

    public var body: some View {
        @Bindable var updates = updates
        Section {
            Toggle("Check for updates automatically", isOn: $updates.checksAutomatically)
                .id("Check for updates automatically")
            Picker("Check frequency", selection: $updates.checkInterval) {
                Text("Hourly").tag(3_600.0)
                Text("Daily").tag(86_400.0)
                Text("Weekly").tag(604_800.0)
            }
            .pickerStyle(.menu)
            .disabled(!updates.checksAutomatically)
            .id("Check frequency")
            Toggle("Download updates automatically", isOn: $updates.downloadsAutomatically)
                .disabled(!updates.checksAutomatically)
                .id("Download updates automatically")
        } header: {
            Text("Automatic Updates").id("Automatic Updates")
        } footer: {
            Text("Downloaded updates install when you quit \(updates.appName). You can also relaunch now or when idle.")
        }
        .toggleStyle(.switch)
    }
}

private struct UpdateProgress: View {
    @Environment(VxUpdater.self) private var updates

    var body: some View {
        HStack(spacing: 8) {
            if let fraction = updates.progress {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .accessibilityLabel(updates.title)
                Text(fraction, format: .percent.precision(.fractionLength(0)))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
                    .accessibilityLabel(updates.title)
            }
        }
        .frame(maxWidth: 220)
    }
}

/// The same choices are available after the floating notice has been dismissed.
private struct RelaunchOptions: View {
    let updates: VxUpdater

    var body: some View {
        if updates.status == .ready {
            Button("Relaunch When Idle", systemImage: "moon") { updates.relaunchWhenIdle() }
        }
        if updates.status != .retryRelaunch {
            Button("Install on Quit", systemImage: "power") { updates.installOnQuit() }
        }
    }
}

private struct UpdateActions: View {
    @Environment(VxUpdater.self) private var updates

    var body: some View {
        HStack(spacing: 6) {
            if updates.status == .retryRelaunch {
                Button("Retry Relaunch") { updates.relaunchNow() }.buttonStyle(.glassProminent)
            } else if updates.canRelaunch {
                Button("Relaunch Now") { updates.relaunchNow() }
                    .buttonStyle(.glassProminent)
                Menu {
                    RelaunchOptions(updates: updates)
                } label: {
                    Image(systemName: "chevron.down").frame(width: 16)
                }
                .menuIndicator(.hidden)
                .buttonStyle(.glass)
                .accessibilityLabel("More update options")
                .help("More update options")
            } else if updates.status == .available {
                Button("Download") { updates.download() }.buttonStyle(.glassProminent)
                Button("Later") { updates.remindLater() }.buttonStyle(.glass)
            } else if updates.busy {
                if updates.status == .checking || updates.status == .restarting {
                    ProgressView().controlSize(.small)
                }
                if updates.canCancel {
                    Button("Cancel") { updates.cancel() }.buttonStyle(.glass)
                }
            } else {
                Button(updates.status == .failed ? "Try Again" : "Check Now") { updates.checkForUpdates() }
                    .buttonStyle(.glass)
                    .disabled(!updates.canCheck)
            }
        }
        .buttonBorderShape(.capsule)
        .fixedSize()
    }
}

public struct VxUpdateNotice<Dismiss: View>: View {
    private let window: UUID?
    private let dismissButton: ((@escaping () -> Void) -> Dismiss)?
    @Environment(VxUpdater.self) private var updates

    public init(window: UUID? = nil) where Dismiss == EmptyView {
        self.window = window
        self.dismissButton = nil
    }

    public init(window: UUID? = nil, @ViewBuilder dismissButton: @escaping (@escaping () -> Void) -> Dismiss) {
        self.window = window
        self.dismissButton = dismissButton
    }

    public var body: some View {
        if updates.showsNotice(in: window) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { summary; controls }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 8) { summary; controls }
            }
            .font(.body.weight(.medium))
            .buttonStyle(.plain)
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 8)
            .frame(minHeight: 40)
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
            .task(id: updates.status) {
                guard updates.status == .current || updates.status == .failed else { return }
                do { try await Task.sleep(for: .seconds(updates.status == .failed ? 6 : 3)) }
                catch { return }
                updates.dismissNotice()
            }
        }
    }

    private var summary: some View {
        HStack(spacing: 8) {
            if updates.status == .current {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            } else if updates.status == .failed {
                Image(systemName: "exclamationmark.triangle")
            } else {
                Image(systemName: "arrow.down.circle")
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(updates.title)
                if updates.status == .downloading || updates.status == .preparing {
                    UpdateProgress().frame(width: 150)
                }
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if updates.status == .failed {
                Button("Try Again") { updates.checkForUpdates(in: window) }
                    .foregroundStyle(Color.accentColor)
            } else if updates.status != .current {
                UpdateActions()
            }
            if updates.status != .checking && updates.status != .available {
                if let dismissButton {
                    dismissButton(updates.dismissNotice)
                } else {
                    Button("Dismiss notification", systemImage: "xmark", action: updates.dismissNotice)
                        .labelStyle(.iconOnly)
                        .help("Dismiss notification")
                }
            }
        }
    }
}

/// Insert in the app menu next to About. If no window can host a notice, open Settings.
public struct VxUpdateMenuItems: View {
    private let updates: VxUpdater
    private let keyWindow: @MainActor () -> UUID?

    public init(updates: VxUpdater, keyWindow: @escaping @MainActor () -> UUID? = { nil }) {
        self.updates = updates
        self.keyWindow = keyWindow
    }

    public var body: some View {
        if updates.isEnabled {
            if updates.canRelaunch {
                Button(updates.status == .retryRelaunch ? "Retry Relaunch" : "Relaunch Now") { updates.relaunchNow() }
                RelaunchOptions(updates: updates)
            } else if updates.status == .available {
                Button("Download \(updates.appName) \(updates.version)") { updates.download() }
            } else if updates.busy {
                Button(updates.title) { updates.openSettings() }
            } else {
                Button("Check for Updates…") {
                    let window = keyWindow()
                    if window == nil { updates.openSettings() }
                    updates.checkForUpdates(in: window)
                }
                .disabled(!updates.canCheck)
            }
        }
    }
}

import SwiftUI

extension Updates {
    var title: String {
        switch status {
        case .idle: "Ark"
        case .checking: "Checking for updates…"
        case .current: "Ark is up to date"
        case .available: "Ark \(version) is available"
        case .downloading: "Downloading Ark \(version)"
        case .preparing: "Preparing Ark \(version)"
        case .ready: "Ark \(version) is ready"
        case .waitingForIdle: "Relaunch when idle"
        case .onQuit: "Ark \(version) will install on quit"
        case .restarting: "Relaunching Ark…"
        case .retryRelaunch: "Relaunch paused"
        case .unavailable: "No compatible update"
        case .failed: "Couldn’t update Ark"
        }
    }

    var waitingReason: String {
        if blockedBy.contains(.call) { return "Waiting for your call to end." }
        if blockedBy.contains(.playback) { return "Waiting for media playback to stop." }
        if blockedBy.contains(.download) { return "Waiting for downloads to finish." }
        if blockedBy.contains(.unsavedInput) { return "Waiting for you to finish editing." }
        if blockedBy.contains(.prompt) { return "Waiting for a prompt to close." }
        if blockedBy.contains(.displayUnavailable) { return "Waiting for your Mac to wake and unlock." }
        return "Ark will relaunch once all its windows are out of sight."
    }
}

struct UpdateSettingsRow: View {
    @Environment(Updates.self) private var updates

    var body: some View {
        HStack(spacing: 12) {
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
        case .onQuit: Text("You can keep browsing.")
        case .retryRelaunch: Text("Finish your work before retrying. Ark will reopen when you quit.")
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

private struct UpdateProgress: View {
    @Environment(Updates.self) private var updates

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
struct RelaunchOptions: View {
    let updates: Updates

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
    @Environment(Updates.self) private var updates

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

struct UpdateNotice: View {
    let window: UUID
    @Environment(Updates.self) private var updates
    @Environment(Browser.self) private var browser

    var body: some View {
        if updates.showsNotice(in: browser) {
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
                ToastDismissButton { updates.dismissNotice() }
            }
        }
    }
}

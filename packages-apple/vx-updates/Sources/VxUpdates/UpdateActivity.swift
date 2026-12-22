import AppKit

/// Conditions that must clear before an automatic relaunch.
public enum UpdateBlocker: Hashable, Sendable {
    case visibleWindow, displayUnavailable, call, playback, download, unsavedInput, prompt
    case other(String)
}

/// A brief Space or full-screen transition should never trigger an idle relaunch.
struct IdleInterval {
    private var quietSince: ContinuousClock.Instant?

    mutating func isReady(blocked: Bool, at now: ContinuousClock.Instant = .now) -> Bool {
        if blocked {
            quietSince = nil
            return false
        }
        guard let quietSince else {
            quietSince = now
            return false
        }
        return quietSince.duration(to: now) >= .seconds(10)
    }
}

@MainActor
enum UpdateActivity {
    private static var suspended: Set<Notification.Name> = []
    private static var observers: [NSObjectProtocol] = []

    /// A sleeping screen can make every window appear occluded. Track each reason separately
    /// so a wake notification alone cannot unblock a Mac that is still locked.
    static func startMonitoringSession() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let pairs: [(NotificationCenter, Notification.Name, Notification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
            (workspace, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification),
            (DistributedNotificationCenter.default(), .init("com.apple.screenIsLocked"), .init("com.apple.screenIsUnlocked"))
        ]
        for (center, pause, resume) in pairs {
            observers.append(center.addObserver(forName: pause, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { _ = suspended.insert(pause) }
            })
            observers.append(center.addObserver(forName: resume, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { _ = suspended.remove(pause) }
            })
        }
    }

    static func blockers() -> Set<UpdateBlocker> {
        var result: Set<UpdateBlocker> = []
        if !suspended.isEmpty || CGDisplayIsActive(CGMainDisplayID()) == 0 {
            result.insert(.displayUnavailable)
        }
        if NSApp.windows.contains(where: {
            $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible)
        }) {
            result.insert(.visibleWindow)
        }
        if NSApp.modalWindow != nil { result.insert(.prompt) }
        return result
    }
}

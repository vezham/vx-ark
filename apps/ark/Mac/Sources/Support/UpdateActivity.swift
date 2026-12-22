import AppKit
import WebKitEngine

/// An idle relaunch must be safe for the whole app, even when the active Space is empty.
@MainActor
enum UpdateActivity {
    enum Blocker: Hashable {
        case visibleWindow, displayUnavailable, call, playback, download, unsavedInput, prompt
    }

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

    static func blockers(in library: Library) -> Set<Blocker> {
        var result: Set<Blocker> = []
        if !suspended.isEmpty || CGDisplayIsActive(CGMainDisplayID()) == 0 {
            result.insert(.displayUnavailable)
        }
        if NSApp.windows.contains(where: {
            $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible)
        }) {
            result.insert(.visibleWindow)
        }
        if NSApp.modalWindow != nil || library.windows.contains(where: { $0.activePrompt != nil })
            || !library.agents.requests.isEmpty {
            result.insert(.prompt)
        }
        if library.downloads.contains(where: { $0.isActive }) { result.insert(.download) }
        if library.pipTabID != nil { result.insert(.call) }
        if library.videoMiniPlayer.tabID != nil || WelcomeFilm.shared.isPlaying { result.insert(.playback) }

        let webKit = library.engine as? WebKitEngine
        if let activity = webKit?.livePageActivity {
            if activity.capturing { result.insert(.call) }
            if activity.playing { result.insert(.playback) }
            if activity.unsavedInput { result.insert(.unsavedInput) }
        }
        for controller in library.controllers.values {
            let tab = controller.tab
            if tab.call != nil || controller.hasAutomaticDocumentPiP { result.insert(.call) }
            if tab.isPlayingAudio || library.videoPictureInPicture.isFloating(tab.id) { result.insert(.playback) }

            // A call tab can use another engine. Read its state directly before the tab mirror catches up.
            guard controller.engineID != webKit?.info.id, let state = controller.page?.state else { continue }
            if state.isCapturing || state.isCapturingMedia || state.camera != .off || state.microphone != .off {
                result.insert(.call)
            }
            if state.isPlayingMedia || state.isPlayingAudio { result.insert(.playback) }
            if state.hasUnsavedInput { result.insert(.unsavedInput) }
        }
        return result
    }
}

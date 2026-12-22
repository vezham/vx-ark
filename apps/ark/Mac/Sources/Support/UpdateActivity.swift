import Foundation
import VxUpdates
import WebKitEngine

@MainActor
enum ArkUpdates {
    static let settingsPane = "softwareUpdate"
    static let isEnabled = Bundle.main.object(forInfoDictionaryKey: "ArkUpdates") as? String == "YES"

    static func makeUpdater(for library: Library) -> VxUpdater {
        VxUpdater(
            enabled: isEnabled,
            activity: { blockers(in: library) },
            noticeTarget: { requested in
                library.windows.first { $0.windowKey == requested }?.windowKey ?? library.activeWindow?.windowKey
            },
            openSettings: { library.openSettings(pane: settingsPane) }
        )
    }

    /// Check every Space and engine, including hidden windows and background calls.
    static func blockers(in library: Library) -> Set<UpdateBlocker> {
        var result: Set<UpdateBlocker> = []
        if library.windows.contains(where: { $0.activePrompt != nil })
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

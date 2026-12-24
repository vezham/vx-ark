import AppKit
import SwiftUI
import VxVideoPlayer

enum SetupStage: Hashable {
    case launch, home, overview
    case step(WelcomeStop)
    var stop: WelcomeStop? {
        if case .step(let s) = self { return s }
        return nil
    }
}
enum SetupCinemaPhase: Equatable {
    case idle, preparing, open, closing
    var visible: Bool { self != .idle }
    var expanded: Bool { self == .open }
}
@MainActor @Observable final class ArkSetup {
    init(opening: Bool = false) {
        stage = opening ? .launch : .home
    }

    private(set) var stage: SetupStage
    func complete(_ stop: WelcomeStop) { WelcomeProgress.shared.complete(stop) }

    private(set) var cinema = SetupCinemaPhase.idle
    var watchRect = CGRect.zero
    var screeningAppearance = ColorScheme.light
    func presentFilm() {
        guard stage == .home, !cinema.visible else { return }
        cinema = .preparing
    }
    func expandFilm() {
        guard cinema == .preparing else { return }
        cinema = .open
    }
    func closeFilm() {
        guard cinema == .open || cinema == .preparing else { return }
        WelcomeFilm.shared.pause()
        cinema = .closing
    }
    func removeFilm() {
        guard cinema == .closing else { return }
        cinema = .idle
    }
    func filmFinished() {
        complete(.tour)
    }
    func showsDone(_ stop: WelcomeStop) -> Bool {
        WelcomeProgress.shared.done.contains(stop) && (stop != .tour || WelcomeFilm.shared.state == .finished)
    }
    func handle(_ e: NSEvent, in browser: Browser) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = e.charactersIgnoringModifiers?.lowercased() ?? ""
        if cinema.visible || stage.stop == .tour, mods.isEmpty {
            let player = WelcomeFilm.shared
            switch e.keyCode {
            case 53 where cinema.visible:
                closeFilm()
                return true
            case 123, 124:
                player.skip(seconds: e.keyCode == 123 ? -5 : 5)
                return true
            case 49 where cinema.visible:
                if !e.isARepeat && cinema == .open && (player.state == .playing || player.state == .paused) {
                    player.toggle(for: screeningAppearance) { [weak self] in self?.filmFinished() }
                }
                return true
            default:
                if key == "m" {
                    if !e.isARepeat { player.isMuted.toggle() }
                    return true
                }
            }
        }
        return false
    }
}

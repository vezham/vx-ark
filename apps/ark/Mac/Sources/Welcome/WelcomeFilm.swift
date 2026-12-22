import Foundation
import VxVideoPlayer

@MainActor
enum WelcomeFilm {
    static let shared = VxVideoPlayback(
        lightURL: Bundle.main.url(forResource: "ark-film", withExtension: "mp4"),
        darkURL: Bundle.main.url(forResource: "ark-film-dark", withExtension: "mp4")
    )

    static var action: (title: String, symbol: String, label: String) {
        switch shared.state {
        case .ready: ("Watch the film", "play.fill", "Play the film")
        case .playing: ("Pause", "pause.fill", "Pause the film")
        case .paused: ("Resume", "play.fill", "Resume the film")
        case .finished: ("Replay", "arrow.counterclockwise", "Replay the film")
        }
    }
}

# VxVideoPlayer

A SwiftUI video player for macOS 26 and later. Add the local Swift package and link the
`VxVideoPlayer` product. Keep media in the consuming app's resources.

```swift
import SwiftUI
import VxVideoPlayer

struct Demo: View {
    @Environment(\.colorScheme) private var scheme
    @State private var playback = VxVideoPlayback(
        lightURL: Bundle.main.url(forResource: "demo", withExtension: "mp4"),
        darkURL: Bundle.main.url(forResource: "demo-dark", withExtension: "mp4")
    )

    var body: some View {
        VStack {
            VxVideoPlayer(playback, onFinish: completed)
            Button(actionTitle) {
                playback.toggle(for: scheme, onFinish: completed)
            }
        }
    }

    private var actionTitle: String {
        switch playback.state {
        case .ready: "Play"
        case .playing: "Pause"
        case .paused: "Resume"
        case .finished: "Replay"
        }
    }

    private func completed() {
        // vx-bot/NOTE: The host handles completion once per finished play.
    }
}
```

Keep a playback instance alive for each independent video. For a single video, omit
`darkURL`. A missing appearance falls back to the other URL. The default aspect ratio
is 16:9. Pass `appearance:` when the video's surrounding card forces a different color
scheme from the page. Use that same scheme for any external controls.

The selected video stays in place through pauses and holds the closing frame until
replay. Tapping the surface or using the external action restarts in the current
appearance with the same mute setting. Disappearing from the view hierarchy pauses
playback.

While playing, the controls fade after two seconds without input. Moving the pointer
or seeking brings them back. They stay visible while paused, dragging, navigating
the controls with the keyboard or using VoiceOver. For a modal player, supply both
`onClose:` and `onFinish:` to include a Close button.

Click or drag the timeline to see the destination time. With the player focused,
Left and Right seek by five seconds per press. The glass handle shows the net jump
until one second after the last press. Reversing direction subtracts from the total.
At the start and end of the video, only the available time counts.

Run `pnpm nx run vx-video-player-apple:test-swift` from the workspace root.

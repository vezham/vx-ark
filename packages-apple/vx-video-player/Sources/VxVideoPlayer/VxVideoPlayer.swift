import AVKit
import SwiftUI

/// A video surface with tap-to-toggle playback. The last frame stays clear for replay.
public struct VxVideoPlayer: View {
    private let playback: VxVideoPlayback
    private let appearance: ColorScheme?
    private let aspectRatio: CGFloat
    private let unavailableMessage: LocalizedStringKey
    private let onFinish: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    public init(_ playback: VxVideoPlayback, appearance: ColorScheme? = nil,
                aspectRatio: CGFloat = 16.0 / 9.0, unavailableMessage: LocalizedStringKey = "Video unavailable",
                onFinish: @escaping () -> Void = {}) {
        self.playback = playback
        self.appearance = appearance
        self.aspectRatio = aspectRatio
        self.unavailableMessage = unavailableMessage
        self.onFinish = onFinish
    }

    private var scheme: ColorScheme { appearance ?? colorScheme }

    private var actionLabel: LocalizedStringKey {
        switch playback.state {
        case .ready: "Play video"
        case .playing: "Pause video"
        case .paused: "Resume video"
        case .finished: "Replay video"
        }
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            if let player = playback.player {
                VideoSurface(player: player)
                    .allowsHitTesting(false)
                Button {
                    playback.toggle(for: scheme, onFinish: onFinish)
                } label: {
                    Color.clear
                        .contentShape(.rect)
                        .overlay {
                            if playback.state == .ready || playback.state == .paused {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 22, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 58, height: 58)
                                    .glassEffect(.regular.interactive(), in: .circle)
                                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(actionLabel)
                if playback.state != .finished {
                    muteButton
                }
                if playback.isPlaying {
                    GeometryReader { geo in
                        Capsule().fill(.white.opacity(0.85))
                            .frame(width: geo.size.width * playback.progress, height: 2)
                    }
                    .frame(height: 2)
                    .allowsHitTesting(false)
                }
            } else {
                Label(unavailableMessage, systemImage: "film")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity)
            }
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1)))
        .animation(.smooth(duration: 0.25), value: playback.state)
        .onChange(of: scheme, initial: true) { playback.prepare(for: scheme) }
        .onDisappear { playback.pause() }
    }

    private var muteButton: some View {
        Button {
            playback.isMuted.toggle()
        } label: {
            Image(systemName: playback.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .contentTransition(.symbolEffect(.replace))
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playback.isMuted ? "Unmute video" : "Mute video")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(10)
    }
}

private struct VideoSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard let layer = view.layer as? AVPlayerLayer, layer.player !== player else { return }
        layer.player = player
    }
}

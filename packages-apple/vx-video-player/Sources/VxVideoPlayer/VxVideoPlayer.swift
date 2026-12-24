import AVKit
import SwiftUI

/// A shared playback surface. Only a modal host supplies an onClose action.
public struct VxVideoPlayer: View {
    private let playback: VxVideoPlayback
    private let appearance: ColorScheme?
    private let aspectRatio: CGFloat
    private let unavailableMessage: LocalizedStringKey
    private let showsPausedTime: Bool
    private var replayButtonPosition: UnitPoint?
    private let onClose: (() -> Void)?
    private let onFinish: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var lastPoint: CGPoint?
    @State private var lastInput = ContinuousClock.now
    @State private var idle = false
    @FocusState private var controlFocus: Control?
    private enum Control: Hashable { case surface, close, sound, timeline }

    public init(_ playback: VxVideoPlayback, appearance: ColorScheme? = nil,
                aspectRatio: CGFloat = 16.0 / 9.0, unavailableMessage: LocalizedStringKey = "Video unavailable",
                showsPausedTime: Bool = false, replayButtonPosition: UnitPoint? = nil,
                onFinish: @escaping () -> Void = {}) {
        self.init(playback, appearance: appearance, aspectRatio: aspectRatio, unavailableMessage: unavailableMessage,
                  showsPausedTime: showsPausedTime, onClose: nil, onFinish: onFinish)
        self.replayButtonPosition = replayButtonPosition
    }

    public init(
        _ playback: VxVideoPlayback, appearance: ColorScheme? = nil,
        aspectRatio: CGFloat = 16.0 / 9.0, unavailableMessage: LocalizedStringKey = "Video unavailable",
        showsPausedTime: Bool = false, onClose: (() -> Void)?, onFinish: @escaping () -> Void
    ) {
        self.playback = playback
        self.appearance = appearance
        self.aspectRatio = aspectRatio
        self.unavailableMessage = unavailableMessage
        self.showsPausedTime = showsPausedTime
        self.onClose = onClose
        self.onFinish = onFinish
    }

    private var scheme: ColorScheme { appearance ?? colorScheme }
    private var controlsVisible: Bool {
        let usingControl = controlFocus != nil && controlFocus != .surface
        return playback.state != .finished
            && (!idle || voiceOver || !playback.isPlaying || playback.isScrubbing || usingControl)
    }

    private var actionLabel: LocalizedStringKey {
        switch playback.state {
        case .ready: "Play video"
        case .playing: "Pause video"
        case .paused: "Resume video"
        case .finished: "Replay video"
        }
    }

    private func reveal() {
        idle = false
        lastInput = .now
    }

    private func markLocation(_ phase: HoverPhase) {
        switch phase {
        case .active(let location):
            guard location != lastPoint else { return }
            lastPoint = location
            reveal()
        case .ended: lastPoint = nil
        }
    }

    private var transportPosition: UnitPoint? {
        switch playback.state {
        case .ready: .center
        case .paused: playback.isScrubbing ? nil : .center
        case .playing: nil
        case .finished: replayButtonPosition
        }
    }

    private var transport: some View {
        Button {
            playback.toggle(for: scheme, onFinish: onFinish)
        } label: {
            Color.clear.contentShape(.rect)
                .overlay {
                    if let point = transportPosition {
                        GeometryReader { geo in
                            Image(systemName: playback.state == .finished ? "arrow.counterclockwise" : "play.fill")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 58, height: 58)
                                .glassEffect(.regular.interactive(), in: .circle)
                                .pointerStyle(enabled ? .link : nil)
                                .position(x: geo.size.width * point.x, y: geo.size.height * point.y)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: point)))
                    }
                }
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($controlFocus, equals: .surface)
        .focusEffectDisabled()
        .accessibilityLabel(actionLabel)
    }

    private func button(
        _ corner: Control, _ symbol: String, _ label: LocalizedStringKey,
        _ action: @escaping () -> Void
    ) -> some View {
        Button {
            reveal()
            action()
        } label: {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30).contentShape(.circle)
                .contentTransition(.symbolEffect(.replace))
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .pointerStyle(enabled && controlsVisible ? .link : nil)
        .focused($controlFocus, equals: corner)
        .accessibilityLabel(label)
        .help(label)
        .padding(10)
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            if let player = playback.player {
                VideoSurface(player: player, isPlaying: playback.isPlaying).allowsHitTesting(false)
                transport
                if showsPausedTime, playback.state == .paused, !playback.showsScrubTime,
                   let seconds = playback.remainingSeconds {
                    Text(String(format: "%d:%02d remaining", seconds / 60, seconds % 60))
                        .font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(.white)
                        .padding(.horizontal, 13).padding(.vertical, 7)
                        .background(.black.opacity(0.53), in: .capsule)
                        .padding(.bottom, 44)
                        .allowsHitTesting(false)
                }
                ZStack(alignment: .bottom) {
                    if playback.state != .finished {
                        if let onClose {
                            button(.close, "xmark", "Close video", onClose)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                        button(
                            .sound, playback.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            playback.isMuted ? "Unmute video" : "Mute video"
                        ) {
                            playback.isMuted.toggle()
                        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }
                    if playback.canSeek {
                        GlassTimeline(
                            player: playback,
                            onInteraction: {
                                controlFocus = .surface
                                reveal()
                            },
                            controlsVisible: controlsVisible, focused: controlFocus == .timeline
                        )
                        .focusable(true, interactions: .activate)
                        .focused($controlFocus, equals: .timeline)
                        .focusEffectDisabled()
                    }
                }
                .opacity(controlsVisible ? 1 : 0)
                .allowsHitTesting(controlsVisible)
                .animation(
                    reduceMotion ? nil : .easeOut(duration: controlsVisible ? 0.14 : 0.24),
                    value: controlsVisible
                )
            } else {
                Label(unavailableMessage, systemImage: "film").font(.system(size: 12))
                    .foregroundStyle(.secondary).frame(maxHeight: .infinity)
            }
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1))
                .allowsHitTesting(false)
        )
        .contentShape(.rect)
        .onGeometryChange(for: CGSize.self) {
            $0.size
        } action: { size in
            playback.contrast.configure(size: size, inset: GlassTimeline.inset, restingInset: GlassTimeline.restingInset)
        }
        // vx-bot/NOTE: Scope arrow repeats to the focused player so editors and other videos keep their own keys.
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
            guard playback.canSeek, !playback.isScrubbing,
                press.modifiers.isDisjoint(with: [.command, .option, .control, .shift])
            else { return .ignored }
            playback.skip(seconds: press.key == .leftArrow ? -KeyboardSeek.step : KeyboardSeek.step)
            return .handled
        }
        .onContinuousHover(perform: markLocation)
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: playback.state)
        .onChange(of: scheme, initial: true) { playback.prepare(for: scheme) }
        .onChange(of: playback.state, initial: true) { _, state in
            reveal()
            controlFocus = (state == .playing || state == .paused) ? .surface : nil
        }
        .onChange(of: playback.keyboardSeek?.instant) { _, instant in
            if instant != nil { reveal() }
        }
        .onChange(of: playback.isMuted) { reveal() }
        .onChange(of: playback.isScrubbing) { reveal() }
        .onChange(of: controlFocus) { reveal() }
        .task(id: lastInput) {
            guard playback.isPlaying, !playback.isScrubbing else { return }
            let input = lastInput
            try? await Task.sleep(until: input.advanced(by: .seconds(2)), clock: .continuous)
            guard !Task.isCancelled, input == lastInput else { return }
            idle = true
        }
        .onDisappear { playback.pause() }
    }
}

private struct VideoSurface: NSViewRepresentable {
    let player: AVPlayer
    let isPlaying: Bool

    func makeNSView(context: Context) -> VideoSurfaceView {
        let view = VideoSurfaceView()
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: VideoSurfaceView, context: Context) {
        view.isPlaying = isPlaying
        guard let layer = view.layer as? AVPlayerLayer, layer.player !== player else { return }
        layer.player = player
    }
}

final class VideoSurfaceView: NSView {
    // vx-bot/NOTE: Only manage windows where a playing video enabled mouse moves.
    // Other players in the window still need continuous hover when one pauses.
    private static let players = NSMapTable<NSWindow, NSHashTable<VideoSurfaceView>>.weakToStrongObjects()
    private weak var trackingWindow: NSWindow?

    var isPlaying = false {
        didSet {
            if oldValue != isPlaying { updateMouseMoves() }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateMouseMoves()
    }

    private func updateMouseMoves() {
        let target = isPlaying ? window : nil
        guard target !== trackingWindow else { return }
        if let old = trackingWindow, let players = Self.players.object(forKey: old) {
            players.remove(self)
            if players.allObjects.isEmpty {
                Self.players.removeObject(forKey: old)
                old.acceptsMouseMovedEvents = false
            }
        }

        trackingWindow = target
        guard let target else { return }
        if let players = Self.players.object(forKey: target) {
            players.add(self)
        } else if !target.acceptsMouseMovedEvents {
            let players = NSHashTable<VideoSurfaceView>.weakObjects()
            players.add(self)
            Self.players.setObject(players, forKey: target)
            target.acceptsMouseMovedEvents = true
        }
    }
}

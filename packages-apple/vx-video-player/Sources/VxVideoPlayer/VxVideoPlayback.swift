import AVFoundation
import SwiftUI

/// Own one instance per video. The view and any external controls share its state.
@MainActor @Observable
public final class VxVideoPlayback {
    public enum State: Equatable, Sendable {
        case ready, playing, paused, finished
    }

    public private(set) var state: State = .ready
    public private(set) var progress: Double = 0
    /// Whole seconds left in the current play, rounded up. Nil until the duration is known.
    public private(set) var remainingSeconds: Int?
    public var isPlaying: Bool { state == .playing }
    public var isMuted = false {
        didSet { player?.isMuted = isMuted }
    }

    let player: AVPlayer?
    private let lightURL: URL?
    private let darkURL: URL?
    @ObservationIgnored private var onFinish: (() -> Void)?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    /// With a single URL, both appearances use the same video.
    public init(lightURL: URL?, darkURL: URL? = nil) {
        self.lightURL = lightURL
        self.darkURL = darkURL
        guard lightURL != nil || darkURL != nil else { player = nil; return }
        let player = AVPlayer()
        self.player = player
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying else { return }
                self.updateTiming()
            }
        }
    }

    isolated deinit {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    private func updateTiming(fromStart: Bool = false) {
        guard let item = player?.currentItem else { return }
        let duration = item.duration.seconds
        let time = fromStart ? 0 : item.currentTime().seconds
        guard time.isFinite, duration.isFinite, duration > 0 else { return }
        let elapsed = min(duration, max(0, time))
        progress = elapsed / duration
        let remaining = Int(exactly: (duration - elapsed).rounded(.up))
        if remaining != remainingSeconds { remainingSeconds = remaining }
    }

    /// Update the initial preview without interrupting a session or replacing the closing frame.
    public func prepare(for scheme: ColorScheme) {
        guard state == .ready, let player,
              let url = scheme == .dark ? (darkURL ?? lightURL) : (lightURL ?? darkURL),
              (player.currentItem?.asset as? AVURLAsset)?.url != url else { return }

        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self, weak item] _ in
            MainActor.assumeIsolated {
                guard let self, let item, self.player?.currentItem === item, let finish = self.onFinish else { return }
                self.onFinish = nil
                self.state = .finished
                self.progress = 1
                self.remainingSeconds = 0
                finish()
            }
        }
    }

    public func toggle(for scheme: ColorScheme, onFinish: @escaping () -> Void = {}) {
        guard let player else { return }
        if isPlaying {
            pause()
            return
        }
        if state == .finished {
            let previous = player.currentItem
            state = .ready
            progress = 0
            remainingSeconds = nil
            prepare(for: scheme)
            if player.currentItem === previous { player.seek(to: .zero) }
        } else if state == .ready {
            prepare(for: scheme)
        }
        if state == .ready { updateTiming(fromStart: true) }
        self.onFinish = onFinish
        state = .playing
        player.play()
    }

    public func pause() {
        guard isPlaying else { return }
        player?.pause()
        updateTiming()
        // vx-bot/NOTE: A paused player can outlive its host. Resume supplies a fresh callback.
        onFinish = nil
        state = .paused
    }
}

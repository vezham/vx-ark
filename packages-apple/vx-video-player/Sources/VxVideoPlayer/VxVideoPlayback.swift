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
    /// Total length of the selected video, rounded up like the remaining time.
    public var durationSeconds: Int? {
        duration > 0 ? Int(exactly: duration.rounded(.up)) : nil
    }
    /// Whole seconds left in the current play, rounded up. Nil until the duration is known.
    public private(set) var remainingSeconds: Int?
    public var isPlaying: Bool { state == .playing }
    public var isMuted = false {
        didSet { player?.isMuted = isMuted }
    }

    private(set) var duration: TimeInterval = 0
    private(set) var isScrubbing = false
    private(set) var showsScrubTime = false
    private(set) var keyboardSeek: KeyboardSeek?
    var canSeek: Bool { duration > 0 && (isPlaying || state == .paused) }
    let contrast = FilmContrast()
    let player: AVPlayer?
    private let lightURL: URL?
    private let darkURL: URL?
    @ObservationIgnored private var onFinish: (() -> Void)?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var durationObserver: NSKeyValueObservation?
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    @ObservationIgnored private var feedbackTask: Task<Void, Never>?
    @ObservationIgnored private var lastSample: TimeInterval = -1
    @ObservationIgnored private var pendingTarget: TimeInterval?
    @ObservationIgnored private var seeking = false

    /// With a single URL, both appearances use the same video.
    public init(lightURL: URL?, darkURL: URL? = nil) {
        self.lightURL = lightURL
        self.darkURL = darkURL
        guard lightURL != nil || darkURL != nil else { player = nil; return }
        let player = AVPlayer()
        self.player = player
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying, !self.isScrubbing, !self.seeking else { return }
                self.updateTiming()
            }
        }
    }

    isolated deinit {
        feedbackTask?.cancel()
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    private func updateTiming(fromStart: Bool = false) {
        guard let item = player?.currentItem else { return }
        let duration = item.duration.seconds
        let time = fromStart ? 0 : item.currentTime().seconds
        guard time.isFinite, duration.isFinite, duration > 0 else { return }
        if self.duration != duration { self.duration = duration }
        displayTime(min(duration, max(0, time)))
        if abs(time - lastSample) >= 0.1 || !isPlaying {
            contrast.read(item.currentTime())
            lastSample = time
        }
    }

    private func displayTime(_ elapsed: TimeInterval) {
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
        clearFeedback()
        pendingTarget = nil
        seeking = false
        duration = 0
        lastSample = -1
        let item = AVPlayerItem(url: url)
        contrast.attach(to: item)
        player.replaceCurrentItem(with: item)
        // The preview needs the total before the playback clock starts.
        durationObserver = item.observe(\.duration, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor [weak self, weak item] in
                guard let self, let item, self.player?.currentItem === item else { return }
                let seconds = item.duration.seconds
                if seconds.isFinite, seconds > 0, self.duration != seconds { self.duration = seconds }
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self, weak item] _ in
            MainActor.assumeIsolated {
                guard let self, let item, self.player?.currentItem === item, self.isPlaying,
                      !self.isScrubbing, !self.seeking, let finish = self.onFinish else { return }
                self.onFinish = nil
                self.clearFeedback()
                self.state = .finished
                self.progress = 1
                self.remainingSeconds = 0
                finish()
            }
        }
    }

    public func toggle(for scheme: ColorScheme, onFinish: @escaping () -> Void = {}) {
        guard let player, !isScrubbing else { return }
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
        if !seeking { player.play() }
    }

    public func pause() {
        clearFeedback()
        isScrubbing = false
        guard isPlaying else { return }
        player?.pause()
        if !seeking { updateTiming() }
        // vx-bot/NOTE: A paused player can outlive its host. Resume supplies a fresh callback.
        onFinish = nil
        state = .paused
    }

    func scrub(to fraction: Double) {
        guard canSeek, fraction.isFinite else { return }
        if !isScrubbing {
            clearFeedback()
            isScrubbing = true
            showsScrubTime = true
            player?.pause()
        }
        seek(to: min(1, max(0, fraction)) * duration)
    }

    func releaseScrub() {
        guard isScrubbing else { return }
        isScrubbing = false
        dismissFeedback(after: .milliseconds(1250))
        if !seeking && isPlaying { player?.play() }
    }

    /// Seek relative to the latest intended playhead, even while a previous seek is pending.
    public func skip(seconds: TimeInterval) {
        guard canSeek, !isScrubbing, seconds.isFinite, seconds != 0 else { return }
        let current = progress * duration
        let jump = KeyboardSeek(from: current, by: seconds, duration: duration, previous: keyboardSeek)
        keyboardSeek = jump
        showsScrubTime = false
        dismissFeedback(after: KeyboardSeek.timeout)
        guard jump.target != current else { return }
        if isPlaying && !seeking { player?.pause() }
        seek(to: jump.target)
    }

    private func clearFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
        keyboardSeek = nil
        showsScrubTime = false
    }

    private func dismissFeedback(after delay: Duration) {
        feedbackTask?.cancel()
        feedbackTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                self?.keyboardSeek = nil
                self?.showsScrubTime = false
            } catch {}
        }
    }

    private func seek(to target: TimeInterval) {
        displayTime(target)
        // vx-bot/NOTE: Hold the last frame until playback resumes. Dragging alone must never complete a film.
        pendingTarget = min(target, max(0, duration - 1.0 / 600))
        performPendingSeek()
    }

    /// Serialize AVPlayer seeks and keep only the latest pending destination.
    private func performPendingSeek() {
        guard !seeking, let target = pendingTarget, let player, let item = player.currentItem else { return }
        pendingTarget = nil
        seeking = true
        let tolerance = isScrubbing ? CMTime(value: 1, timescale: 60) : .zero
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: tolerance, toleranceAfter: .zero) { [weak self, weak item] _ in
            Task { @MainActor [weak self, weak item] in
                guard let self, let item, self.player?.currentItem === item else { return }
                self.seeking = false
                if self.pendingTarget != nil {
                    self.performPendingSeek()
                    return
                }
                self.contrast.read(item.currentTime())
                if !self.isScrubbing && self.isPlaying { self.player?.play() }
            }
        }
    }
}

struct KeyboardSeek {
    static let timeout: Duration = .seconds(1)
    static let step: TimeInterval = 5
    let instant: ContinuousClock.Instant
    let target: TimeInterval
    let offset: TimeInterval

    init(from current: TimeInterval, by seconds: TimeInterval, duration: TimeInterval,
         previous: KeyboardSeek?, now: ContinuousClock.Instant = .now) {
        instant = now
        target = min(duration, max(0, current + seconds))
        // vx-bot/NOTE: Count only the jump itself. The clock also advances between taps during playback.
        let prior = previous.flatMap { now - $0.instant < Self.timeout ? $0.offset : nil } ?? 0
        offset = prior + (target - current)
    }

    var label: String {
        let seconds = offset.rounded()
        if seconds == 0 { return "0" }
        return (seconds > 0 ? "+" : "−") + String(format: "%.0f", abs(seconds))
    }
}

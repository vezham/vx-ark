import AVFoundation
import SwiftUI
import Testing
@testable import VxVideoPlayer

@MainActor
struct PlaybackTests {
    private let light = URL.temporaryDirectory.appending(path: "light-\(UUID()).mp4")
    private let dark = URL.temporaryDirectory.appending(path: "dark-\(UUID()).mp4")

    @Test func mouseMovesFollowPlayingSurfaces() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 180),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.acceptsMouseMovedEvents = false
        let host = try #require(window.contentView)
        let first = VideoSurfaceView()
        let second = VideoSurfaceView()
        host.addSubview(first)
        #expect(!window.acceptsMouseMovedEvents)
        first.isPlaying = true
        #expect(window.acceptsMouseMovedEvents)
        second.isPlaying = true
        host.addSubview(second)
        first.isPlaying = false
        #expect(window.acceptsMouseMovedEvents)
        second.removeFromSuperview()
        #expect(!window.acceptsMouseMovedEvents)

        host.addSubview(second)
        #expect(window.acceptsMouseMovedEvents)
        second.isPlaying = false
        #expect(!window.acceptsMouseMovedEvents)

        window.acceptsMouseMovedEvents = true
        first.isPlaying = true
        first.isPlaying = false
        #expect(window.acceptsMouseMovedEvents)
    }

    @Test func playPauseResumeAndReplay() throws {
        let playback = VxVideoPlayback(lightURL: light, darkURL: dark)
        var finishes = 0
        func toggle(_ scheme: ColorScheme) {
            playback.toggle(for: scheme) { finishes += 1 }
        }

        playback.prepare(for: .light)
        let player = try #require(playback.player)
        let original = try #require(player.currentItem)
        #expect(playback.state == .ready)
        #expect(playback.remainingSeconds == nil)
        #expect((original.asset as? AVURLAsset)?.url == light)

        playback.isMuted = true
        toggle(.light)
        #expect(playback.state == .playing)
        #expect(playback.isPlaying)
        playback.prepare(for: .dark)
        #expect(player.currentItem === original)
        toggle(.dark)
        #expect(playback.state == .paused)
        #expect(!playback.isPlaying)
        playback.prepare(for: .dark)
        toggle(.dark)
        #expect(playback.state == .playing)
        #expect(player.currentItem === original)
        #expect(finishes == 0)

        // vx-bot/NOTE: Drive the item notification directly so the test needs no codec or media fixture.
        for _ in 0..<2 {
            NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: original)
        }
        playback.pause()
        playback.prepare(for: .dark)
        #expect(playback.state == .finished)
        #expect(!playback.isPlaying)
        #expect(playback.progress == 1)
        #expect(playback.remainingSeconds == 0)
        #expect(player.currentItem === original)
        #expect(finishes == 1)

        toggle(.dark)
        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: original)
        #expect(playback.state == .playing)
        #expect(playback.progress == 0)
        #expect(playback.remainingSeconds == nil)
        #expect((player.currentItem?.asset as? AVURLAsset)?.url == dark)
        #expect(player.isMuted)
        #expect(finishes == 1)
        playback.pause()
    }

    @Test func durationFollowsAppearanceBeforePlayback() async throws {
        // Short silent items exercise AVPlayerItem metadata without bundled test videos.
        func silentItem(at url: URL, frames: AVAudioFrameCount) throws {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
            buffer.frameLength = frames
            buffer.floatChannelData?[0].update(repeating: 0, count: Int(frames))
            try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        }
        let lightItem = light.deletingPathExtension().appendingPathExtension("caf")
        let darkItem = dark.deletingPathExtension().appendingPathExtension("caf")
        defer {
            try? FileManager.default.removeItem(at: lightItem)
            try? FileManager.default.removeItem(at: darkItem)
        }
        try silentItem(at: lightItem, frames: 8000)
        try silentItem(at: darkItem, frames: 20000)
        let playback = VxVideoPlayback(lightURL: lightItem, darkURL: darkItem)
        for (scheme, expected) in [(ColorScheme.light, 1), (.dark, 3), (.light, 1)] {
            playback.prepare(for: scheme)
            #expect(playback.durationSeconds == nil)
            let deadline = ContinuousClock.now + .seconds(5)
            while playback.durationSeconds == nil && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(playback.durationSeconds == expected)
            #expect(playback.state == .ready)
            #expect(playback.remainingSeconds == nil)
        }
    }

    @Test func fallsBackToTheAvailableAppearance() {
        let lightOnly = VxVideoPlayback(lightURL: light)
        lightOnly.prepare(for: .dark)
        #expect((lightOnly.player?.currentItem?.asset as? AVURLAsset)?.url == light)
        let darkOnly = VxVideoPlayback(lightURL: nil, darkURL: dark)
        darkOnly.prepare(for: .light)
        #expect((darkOnly.player?.currentItem?.asset as? AVURLAsset)?.url == dark)
    }

    @Test func missingMediaCannotStartOrComplete() {
        let playback = VxVideoPlayback(lightURL: nil)
        playback.toggle(for: .light) { Issue.record("Missing video completed") }
        #expect(playback.durationSeconds == nil)
        #expect(playback.state == .ready)
        #expect(playback.progress == 0)
        #expect(!playback.isPlaying)
    }

    @Test func pausingReleasesTheCompletionHandler() {
        let playback = VxVideoPlayback(lightURL: light)
        weak var owner: NSObject?
        do {
            let host = NSObject()
            owner = host
            playback.toggle(for: .light) { _ = host }
        }
        #expect(owner != nil)
        playback.pause()
        #expect(owner == nil)
    }
}

struct KeyboardSeekTests {
    @Test(arguments: [1.0, -1.0])
    func collectsFiveSecondStepsInEitherDirection(_ direction: Double) {
        let start = ContinuousClock.now
        var previous: KeyboardSeek?
        for press in 1...3 {
            let jump = KeyboardSeek(from: previous?.target ?? 20, by: direction * KeyboardSeek.step,
                                    duration: 40, previous: previous, now: start + .milliseconds(press * 200))
            #expect(jump.target == 20 + direction * Double(press * 5))
            #expect(jump.label == (direction > 0 ? "+" : "−") + String(press * 5))
            previous = jump
        }
    }

    @Test func countsOnlyNetMovementAndRestartsAfterInactivity() {
        let start = ContinuousClock.now
        let first = KeyboardSeek(from: 5, by: 5, duration: 40, previous: nil, now: start)
        let second = KeyboardSeek(from: 10.4, by: 5, duration: 40, previous: first, now: start + .milliseconds(400))
        #expect(second.label == "+10")
        let reversed = KeyboardSeek(from: 16, by: -5, duration: 40, previous: second, now: start + .seconds(1))
        #expect(reversed.label == "+5")
        let zero = KeyboardSeek(from: 11.2, by: -5, duration: 40, previous: reversed, now: start + .milliseconds(1200))
        #expect(zero.label == "0")
        let fresh = KeyboardSeek(from: 8, by: 5, duration: 40, previous: reversed, now: start + .seconds(2))
        #expect(fresh.label == "+5")
    }

    @Test func countsOnlyAvailableTimeAtBothEnds() {
        let backward = KeyboardSeek(from: 2, by: -5, duration: 40, previous: nil)
        #expect(backward.target == 0)
        #expect(backward.label == "−2")
        let forward = KeyboardSeek(from: 37, by: 5, duration: 40, previous: nil)
        #expect(forward.target == 40)
        #expect(forward.label == "+3")
    }

    @MainActor @Test func ignoresInputBeforeASeekableItemIsAvailable() {
        let playback = VxVideoPlayback(lightURL: nil)
        playback.skip(seconds: 5)
        playback.scrub(to: 0.5)
        playback.releaseScrub()
        #expect(playback.keyboardSeek == nil)
        #expect(!playback.isScrubbing)
        #expect(!playback.showsScrubTime)
        #expect(playback.progress == 0)
    }
}

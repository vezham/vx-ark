import AVFoundation
import SwiftUI
import Testing
@testable import VxVideoPlayer

@MainActor
struct PlaybackTests {
    private let light = URL.temporaryDirectory.appending(path: "light-\(UUID()).mp4")
    private let dark = URL.temporaryDirectory.appending(path: "dark-\(UUID()).mp4")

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

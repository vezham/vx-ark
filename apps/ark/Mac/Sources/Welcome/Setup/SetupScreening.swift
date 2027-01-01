import VxOnboarding
import SwiftUI
import VxVideoPlayer

struct SetupWatchBounds: PreferenceKey {
    static let defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let frame = nextValue()
        if !frame.isEmpty { value = frame }
    }
}

func setupCinemaMotion(opening: Bool, reduced: Bool) -> Animation {
    if reduced { return .easeInOut(duration: 0.16) }
    return opening
        ? .timingCurve(0.2, 0.76, 0.23, 1, duration: 0.48)
        : .timingCurve(0.48, 0.02, 0.38, 1, duration: 0.4)
}

struct SetupWatchButton: View {
    let m: ArkSetup
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false
    @FocusState private var focused: Bool
    private var playback: VxVideoPlayback { WelcomeFilm.shared }
    private var title: String {
        switch playback.state {
        case .finished: "Replay"
        case .paused: "Resume"
        default: "Watch the film"
        }
    }
    var body: some View {
        Button {
            m.screeningAppearance = scheme
            m.presentFilm()
        } label: {
            HStack(spacing: 9) {
                Image(
                    systemName: playback.state == .finished
                        ? "arrow.counterclockwise.circle.fill" : "play.circle.fill")
                Text(title).fontWeight(.medium)
                if playback.state == .paused, let t = playback.remainingSeconds {
                    Text(String(format: "%d:%02d remaining", t / 60, t % 60)).monospacedDigit()
                        .foregroundStyle(.secondary)
                } else if playback.state == .ready, let seconds = playback.durationSeconds {
                    Text(Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
            }.font(.system(size: 15)).padding(.horizontal, 12).frame(height: 32)
                .contentShape(.capsule).background(.primary.opacity(hovering ? 0.06 : 0), in: .capsule)
        }
        .buttonStyle(.plain)
        .setupButtonPointer()
        .keyboardShortcut(m.cinema.visible ? nil : KeyboardShortcut(.space, modifiers: []))
        .focused($focused)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityHint("Opens the film over Welcome")
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: SetupWatchBounds.self, value: geo.frame(in: .named("welcomeWindow")))
            }
        )
        .onChange(of: m.cinema) { old, phase in
            if old == .closing && phase == .idle { focused = true }
        }
        .onChange(of: scheme, initial: true) { _, value in
            if !m.cinema.visible { playback.prepare(for: value) }
        }
    }
}

struct SetupFilmBackdrop: View {
    let visible: Bool
    let onTap: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dim: Double = opaque ? 0.72 : (scheme == .dark ? 0.31 : 0.14)
        ZStack {
            if !opaque {
                Rectangle().fill(.ultraThinMaterial).opacity(visible ? 1 : 0).allowsHitTesting(false)
            }
            Color.black.opacity(visible ? dim : 0).contentShape(.rect)
                .onTapGesture(perform: onTap)
        }
        .accessibilityHidden(true)
    }
}

struct SetupWelcomeScreening: View {
    let m: ArkSetup
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(Browser.self) private var browser
    @State private var acceptingInput = false
    private var player: VxVideoPlayback { WelcomeFilm.shared }
    var expanded: Bool { m.cinema.expanded }
    var body: some View {
        GeometryReader { g in
            let w = min(1120, g.size.width - 152, (g.size.height - 126) * 16 / 9)
            let origin =
                m.watchRect == .zero
                ? CGPoint(x: g.size.width * 0.5, y: g.size.height * 0.71)
                : CGPoint(x: m.watchRect.midX, y: m.watchRect.midY)
            let centered = expanded || reduceMotion
            ZStack {
                SetupFilmBackdrop(visible: expanded) { m.closeFilm() }
                surface.frame(width: w, height: w * 9 / 16)
                    .shadow(color: .black.opacity(scheme == .dark ? 0.46 : 0.23), radius: 30, y: 17)
                    .scaleEffect(centered ? 1 : max(0.13, m.watchRect.width / w))
                    .opacity(expanded ? 1 : 0)
                    .position(
                        x: centered ? g.size.width / 2 : origin.x, y: centered ? g.size.height / 2 : origin.y)
            }
            .frame(width: g.size.width, height: g.size.height)
            .animation(setupCinemaMotion(opening: expanded, reduced: reduceMotion), value: expanded)
        }
        .accessibilityAddTraits(.isModal)
        .task(id: m.cinema) { [m] in
            do {
                switch m.cinema {
                case .preparing:
                    try await Task.sleep(for: .milliseconds(25))
                    m.expandFilm()
                case .open:
                    try await Task.sleep(for: .milliseconds(reduceMotion ? 100 : 255))
                    guard m.cinema == .open else { return }
                    if !player.isPlaying {
                        player.toggle(for: m.screeningAppearance) { [weak m] in m?.filmFinished() }
                    }
                    acceptingInput = true
                case .closing:
                    acceptingInput = false
                    try await Task.sleep(for: .milliseconds(reduceMotion ? 175 : 415))
                    m.removeFilm()
                case .idle: break
                }
            } catch {}
        }
        .task(id: player.state) {
            guard player.state == .finished, acceptingInput, expanded else { return }
            do {
                try await Task.sleep(for: .milliseconds(300))
                if player.state == .finished && expanded { m.closeFilm() }
            } catch {}
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willMiniaturizeNotification)) {
            note in if (note.object as? NSWindow) === browser.nsWindow { player.pause() }
        }
        .onDisappear {
            player.pause()
            m.closeFilm()
            m.removeFilm()
        }
    }
    private var surface: some View {
        VxVideoPlayer(player, appearance: m.screeningAppearance, showsPausedTime: acceptingInput,
                      onClose: { m.closeFilm() }) { [weak m] in
            m?.filmFinished()
        }
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(acceptingInput && player.state != .finished)
        .accessibilityHidden(!acceptingInput || player.state == .finished)
    }
}

struct SetupFilm: View {
    let m: ArkSetup
    @Environment(\.colorScheme) var scheme
    var body: some View {
        // Leave the wordmark in the closing frame unobstructed.
        VxVideoPlayer(WelcomeFilm.shared, appearance: scheme, showsPausedTime: true,
                      replayButtonPosition: UnitPoint(x: 0.5, y: 0.76)) { [weak m] in
            m?.filmFinished()
        }
        .environment(\.colorScheme, .dark)
        // The keyboard shortcut must use the same film as the inline Play and Replay buttons.
        .onChange(of: scheme, initial: true) { m.screeningAppearance = $1 }
        .frame(maxWidth: 662)
        .shadow(color: .black.opacity(0.15), radius: 13, y: 7)
        .padding(.vertical, 12)
    }
}

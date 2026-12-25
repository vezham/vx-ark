import AppKit
import SwiftUI

struct GlassTimeline: View {
    static let inset: CGFloat = 20
    static let restingInset: CGFloat = 8
    let player: VxVideoPlayback
    let onInteraction: () -> Void
    let controlsVisible: Bool
    let focused: Bool
    @State private var pointing = false
    @State private var overHandle = false
    @State private var pushedCursor: NSCursor?
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    private var seeking: Bool { player.showsScrubTime || player.keyboardSeek != nil }
    private var engaged: Bool { (pointing && controlsVisible) || focused || seeking }
    private var expanded: Bool { engaged || player.state == .paused }
    private var inkMap: [Bool] { expanded ? player.contrast.expandedInk : player.contrast.restingInk }
    private var barHeight: CGFloat { expanded ? 5 : (contrast == .increased ? 3 : 2.5) }
    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.19) }

    private var cursor: NSCursor? {
        guard enabled, controlsVisible else { return nil }
        if player.isScrubbing { return .closedHand }
        guard pointing else { return nil }
        return overHandle ? .openHand : .pointingHand
    }

    // The handle and track share one cursor, including when a drag leaves the track.
    private func setCursor(_ next: NSCursor?) {
        guard pushedCursor != next else { return }
        if pushedCursor != nil { NSCursor.pop() }
        next?.push()
        pushedCursor = next
    }

    private func timeString(_ seconds: TimeInterval) -> String {
        let time = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", time / 60, time % 60)
    }

    private func coating(_ ink: Bool, _ played: Bool) -> Color {
        let base =
            ink ? Color(red: 0.06, green: 0.095, blue: 0.135) : Color(red: 0.94, green: 0.98, blue: 1.0)
        let high = opaque || contrast == .increased
        if played { return base.opacity(high ? 1 : (expanded ? 0.87 : 0.76)) }
        return base.opacity(high ? 0.39 : (expanded ? 0.25 : 0.21))
    }

    private func trackGradient(_ played: Bool) -> LinearGradient {
        let map = inkMap
        let stops = map.indices.flatMap { i -> [Gradient.Stop] in
            let color = coating(map[i], played)
            return [
                Gradient.Stop(color: color, location: (Double(i) + 0.12) / Double(map.count)),
                Gradient.Stop(color: color, location: (Double(i) + 0.88) / Double(map.count)),
            ]
        }
        return LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
    }

    private var knob: some View {
        let map = inkMap
        let index = min(map.count - 1, max(0, Int(player.progress * Double(map.count))))
        let ink = map[index]
        let wide = seeking || (pointing && controlsVisible)
        let keyed = player.keyboardSeek != nil
        let face = ink ? Color.white : Color(red: 0.045, green: 0.09, blue: 0.115)
        let text = ink ? Color(red: 0.035, green: 0.085, blue: 0.11) : .white
        let glass = (ink ? Color.black : Color.white).opacity(opaque ? 0.85 : 0.105)
        return Capsule()
            .fill(keyed ? face.opacity(opaque || contrast == .increased ? 1 : 0.80) : glass)
            .frame(width: keyed ? 48 : (wide ? 36 : 27), height: keyed ? 27 : (wide ? 21 : 17))
            .glassEffect(.regular.interactive(), in: .capsule)
            .environment(\.colorScheme, ink ? .light : .dark)
            .overlay(
                Capsule().strokeBorder(
                    .linearGradient(
                        colors: [.white.opacity(0.88), .white.opacity(0.18), .white.opacity(0.5)],
                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.85)
            )
            .shadow(color: .black.opacity(ink ? 0.28 : 0.42), radius: 4, y: 1.7)
            .overlay {
                if let label = player.keyboardSeek?.label {
                    Text(verbatim: label)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(text)
                        .lineLimit(1).minimumScaleFactor(0.76)
                        .padding(.horizontal, 5)
                        .transition(.opacity)
                } else {
                    Capsule().fill((ink ? Color.black : Color.white).opacity(0.62)).frame(
                        width: 1.5, height: wide ? 10 : 8
                    )
                    .transition(.opacity)
                }
            }
            .overlay {
                if focused && !pointing {
                    Capsule().stroke(Color.accentColor, lineWidth: 2).padding(-2)
                }
            }
            .animation(motion, value: keyed)
            .animation(motion, value: wide)
    }

    var body: some View {
        GeometryReader { geo in
            let inset = Self.inset
            let width = max(1, geo.size.width - 2 * inset)
            // Keep the hit area fixed while the track lifts to make room for the glass handle.
            let center = geo.size.height - (expanded ? inset : Self.restingInset)
            let x = inset + width * player.progress
            let margin: CGFloat = player.keyboardSeek == nil ? inset : max(28, inset)
            let handleX = max(margin, min(geo.size.width - margin, x))
            ZStack(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Capsule().fill(trackGradient(false))
                    Capsule().fill(trackGradient(true)).mask(alignment: .leading) {
                        Capsule().frame(width: max(0, width * player.progress))
                    }
                }
                .frame(width: width, height: barHeight)
                .overlay {
                    if expanded {
                        Capsule().strokeBorder(
                            .linearGradient(
                                colors: [.white.opacity(0.35), .black.opacity(0.08)], startPoint: .top,
                                endPoint: .bottom), lineWidth: 0.65)
                    }
                }
                .shadow(color: .black.opacity(0.12), radius: 0.7, y: 0.5)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.105), value: inkMap)
                .offset(x: inset, y: center - geo.size.height / 2)
                .animation(motion, value: expanded)
                knob
                    .contentShape(.capsule)
                    .onHover { overHandle = $0 }
                    .position(x: handleX, y: center)
                    .opacity(expanded ? 1 : 0)
                    .animation(motion, value: expanded)
                if player.showsScrubTime {
                    Text(timeString(player.duration * player.progress)).monospacedDigit().font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.46), in: .capsule)
                        .glassEffect(.regular, in: .capsule).environment(\.colorScheme, .dark)
                        .fixedSize().position(x: min(geo.size.width - 42, max(42, x)), y: center - 36)
                        .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { event in
                        player.scrub(to: (event.location.x - inset) / width)
                    }
                    .onEnded { event in
                        player.scrub(to: (event.location.x - inset) / width)
                        player.releaseScrub()
                        onInteraction()
                    })
        }
        .frame(height: 2 * Self.inset)
        .onHover { pointing = $0 }
        .onChange(of: cursor) { _, next in setCursor(next) }
        .onDisappear {
            pointing = false
            overHandle = false
            setCursor(nil)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Film position")
        .accessibilityValue("\(timeString(player.duration * player.progress)) of \(timeString(player.duration))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: player.skip(seconds: KeyboardSeek.step)
            case .decrement: player.skip(seconds: -KeyboardSeek.step)
            @unknown default: return
            }
        }
    }
}

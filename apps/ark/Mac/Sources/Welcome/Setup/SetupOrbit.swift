import VxOnboarding
import SwiftUI

/// One illustration persists through the import steps. Data tiles settle into
/// the center as each category completes. Everything is drawn by SwiftUI.
struct SetupOrbit: View {
    let flow: SetupMigration
    @Environment(\.accessibilityReduceMotion) var reduce
    @Environment(\.colorScheme) var scheme
    @State private var arrived = false
    var night: Bool { scheme == .dark }
    var complete: Bool { flow.phase == .summary }
    var markColor: Color { night ? .hex(0x5ee2c9) : .hex(0x04866e) }
    var items: [MigrationItem] {
        switch flow.phase {
        case .moving, .summary: flow.items
        case .options: flow.browsing + (flow.passwords.selected ? [.passwords] : [])
        case .extensions, .permissions: []
        default: [.bookmarks, .passwords, .history, .spaces, .favourites]
        }
    }
    var showingTools: Bool { flow.phase == .extensions || flow.phase == .permissions }
    var body: some View {
        ZStack {
            Circle().fill(
                RadialGradient(
                    colors: [.mint.opacity(night ? 0.34 : 0.29), .cyan.opacity(0.09), .clear],
                    center: .center, startRadius: 4, endRadius: 217))
            ForEach([158, 234, 307, 381], id: \.self) { diameter in
                Circle().fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(night ? 0.045 : 0.26), .white.opacity(0), .mint.opacity(0.04),
                        ], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .overlay(
                    Circle().stroke(
                        LinearGradient(
                            colors: [
                                .white.opacity(night ? 0.35 : 0.96), markColor.opacity(0.17),
                                .white.opacity(night ? 0.18 : 0.82),
                            ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.25)
                )
                .frame(width: CGFloat(diameter), height: CGFloat(diameter))
            }
            if flow.phase == .moving || complete {
                Circle().trim(from: 0, to: CGFloat(flow.progress) / CGFloat(max(1, flow.items.count)))
                    .stroke(markColor.gradient, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .frame(width: 234, height: 234).rotationEffect(.degrees(-90))
            }
            ZStack {
                SetupArkMark(side: 125)
                if complete {
                    Image(systemName: "checkmark").font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.white).frame(width: 57, height: 57).background(
                            Color.jade.gradient, in: .circle
                        )
                        .overlay(Circle().stroke(.white.opacity(0.75), lineWidth: 2))
                        .shadow(color: .jade.opacity(0.26), radius: 10, y: 3)
                        .offset(x: 52, y: 52).transition(.scale.combined(with: .opacity))
                }
            }
            if showingTools {
                let tools = flow.phase == .permissions ? flow.extensions.reviewed : flow.extensions.available
                ForEach(Array(tools.prefix(8).enumerated()), id: \.element) { i, e in
                    badge("puzzlepiece.extension.fill", e.color, i, min(8, tools.count), false)
                }
            } else {
                ForEach(Array(items.enumerated()), id: \.element) { i, item in
                    badge(
                        item.glyph, item.color, i, items.count,
                        complete || (flow.phase == .moving && i < flow.progress))
                }
            }
        }.frame(width: 420, height: 420).scaleEffect(arrived || reduce ? 1 : 0.92)
            .onAppear { arrived = true }
            .animation(reduce ? nil : .smooth(duration: 0.68), value: arrived)
            .animation(reduce ? nil : .smooth(duration: 0.6), value: items)
            .animation(reduce ? nil : .smooth(duration: 0.58), value: flow.progress)
            .animation(reduce ? nil : .smooth(duration: 0.54), value: flow.phase)
            .accessibilityHidden(true).allowsHitTesting(false)
    }
    func badge(_ symbol: String, _ color: Color, _ index: Int, _ count: Int, _ settled: Bool)
        -> some View
    {
        let angle = -2.18 + Double(index) * (Double.pi * 2 / Double(max(1, count)))
        let distance: CGFloat = settled || (!arrived && !reduce) ? 0 : (index % 2 == 0 ? 190 : 153)
        let size: CGFloat = count >= 6 ? 54 : (index % 2 == 0 ? 70 : 57)
        return Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(color.gradient)
            .frame(width: size, height: size)
            .background((night ? Color.hex(0x203846) : .white).opacity(0.79), in: .circle)
            .glassEffect(.regular, in: .circle)
            .overlay(Circle().stroke(.white.opacity(night ? 0.22 : 0.87), lineWidth: 1.2))
            .shadow(color: Color.hex(0x102b42).opacity(night ? 0.27 : 0.11), radius: 14, y: 7)
            .scaleEffect(settled ? 0.24 : 1).opacity(settled ? 0 : 1)
            .offset(x: CGFloat(cos(angle)) * distance, y: CGFloat(sin(angle)) * distance)
            .transition(.opacity.combined(with: .scale(scale: reduce ? 1 : 0.6)))
    }
}

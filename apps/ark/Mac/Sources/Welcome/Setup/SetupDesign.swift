import AppKit
import CoreText
import SwiftUI

@MainActor private func setupAsset(_ file: String) -> NSImage {
    NSImage(named: NSImage.Name(file)) ?? NSApp.applicationIconImage ?? NSImage()
}
extension Color {
    static func hex(_ v: Int) -> Self {
        Color(
            red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255,
            blue: Double(v & 255) / 255)
    }
    static let jade = Color.hex(0x04866e)
}
struct SetupDisplay: View {
    private static let registerFont: Void = {
        if let url = Bundle.main.url(forResource: "Poppins-Medium", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()
    var title: String
    var size: CGFloat
    init(_ title: String, _ size: CGFloat = 35) {
        _ = Self.registerFont
        self.title = title
        self.size = size
    }
    var body: some View {
        Text(title).font(.custom("Poppins-Medium", size: size)).tracking(-size * 0.037).lineLimit(1)
            .minimumScaleFactor(0.81)
    }
}
struct SetupArkMark: View {
    @Environment(\.colorScheme) var scheme
    var side: CGFloat
    var caret: Double = 1
    var body: some View {
        let tag = scheme == .dark ? "dark" : "light"
        ZStack {
            Image(nsImage: setupAsset("no-caret-" + tag + ".png")).resizable().interpolation(.high)
            Image(nsImage: setupAsset("icon-" + tag + ".png")).resizable().interpolation(.high).opacity(caret)
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: side * 0.233))
        .overlay(
            RoundedRectangle(cornerRadius: side * 0.233).stroke(.white.opacity(0.14), lineWidth: 0.75)
        )
        .shadow(
            color: .black.opacity(scheme == .dark ? 0.38 : 0.14), radius: side * 0.145, y: side * 0.08
        )
        .accessibilityLabel("Ark")
    }
}
struct SetupTintTile: View {
    var symbol: String
    var color: Color
    var size: CGFloat
    init(_ s: String, _ c: Color, _ size: CGFloat = 36) {
        symbol = s
        color = c
        self.size = size
    }
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.48, weight: .semibold)).foregroundStyle(
            .white
        )
        .frame(width: size, height: size)
        .background(color.gradient, in: .rect(cornerRadius: size * 0.25))
        .overlay(
            RoundedRectangle(cornerRadius: size * 0.25).strokeBorder(.white.opacity(0.35), lineWidth: 0.8)
        )
        .shadow(color: color.opacity(0.2), radius: size * 0.13, y: size * 0.07)
    }
}
struct SetupPaper: ViewModifier {
    @Environment(\.colorScheme) var scheme
    var radius: CGFloat
    var interactive: Bool
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        let glass: Glass = interactive ? .regular.interactive() : .regular
        content
            .background {
                shape.fill(dark ? Color.hex(0x1d2731).opacity(0.86) : .white.opacity(0.79)).glassEffect(
                    glass, in: shape)
            }
            .overlay(
                shape.strokeBorder(Color.white.opacity(dark ? 0.135 : 0.82), lineWidth: 1).allowsHitTesting(
                    false)
            )
            .shadow(color: Color.hex(0x06192d).opacity(dark ? 0.25 : 0.085), radius: 18, y: 7)
    }
}
private struct SetupButtonPointer: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    @State private var pushed = false

    func body(content: Content) -> some View {
        // Keep tracking the pointer while disabled, but preserve the button's real enabled state.
        content
            .environment(\.isEnabled, enabled)
            .onHover { hovering = $0 }
            .environment(\.isEnabled, true)
            .onChange(of: enabled && hovering) { _, active in setHand(active) }
            .onDisappear {
                hovering = false
                setHand(false)
            }
    }

    // Panels can replace a hovered button without sending a mouse exit.
    private func setHand(_ active: Bool) {
        guard active != pushed else { return }
        pushed = active
        if active { NSCursor.pointingHand.push() } else { NSCursor.pop() }
    }
}
extension View {
    func setupButtonPointer() -> some View {
        modifier(SetupButtonPointer())
    }
    func paper(_ radius: CGFloat = 24, active: Bool = false) -> some View {
        modifier(SetupPaper(radius: radius, interactive: active))
    }
    func soft(_ radius: CGFloat = 14) -> some View {
        background(Color.primary.opacity(0.053), in: .rect(cornerRadius: radius))
    }
    func noteStyle() -> some View {
        font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
    }
}
struct SetupAction: View {
    var label: String, glyph: String
    var primary: Bool
    var action: () -> Void
    init(_ s: String, _ symbol: String = "", primary: Bool = true, _ action: @escaping () -> Void) {
        label = s
        glyph = symbol
        self.primary = primary
        self.action = action
    }
    var body: some View {
        let item = Button(action: action) {
            HStack(spacing: 8) {
                Text(label).lineLimit(1)
                if !glyph.isEmpty { Image(systemName: glyph).imageScale(.small) }
            }
            .font(.system(size: 14, weight: .semibold)).padding(.horizontal, 18).frame(minHeight: 40)
            .foregroundStyle(primary ? Color.white : Color.primary).contentShape(.capsule)
        }.controlSize(.large).buttonBorderShape(.capsule)
        item.buttonStyle(.plain).setupButtonPointer().background {
            Capsule().fill(primary ? Color.jade : Color.primary.opacity(0.075)).glassEffect(
                primary ? .regular.tint(Color.jade).interactive() : .regular.interactive(), in: .capsule)
        }
    }
}
struct SetupWave: Shape {
    let n: Int
    func path(in r: CGRect) -> Path {
        let w = r.width
        let h = r.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * h) }
        var path = Path()
        if n == 0 {
            path.move(to: p(-0.01, 0.33))
            path.addCurve(to: p(1.05, 0.93), control1: p(0.23, 0.94), control2: p(0.5, 0.97))
        } else if n == 1 {
            path.move(to: p(-0.02, 0.84))
            path.addCurve(to: p(1.03, 0.24), control1: p(0.43, 1.17), control2: p(0.82, 0.75))
        } else {
            path.move(to: p(-0.03, 0.65))
            path.addCurve(to: p(1.05, 0.82), control1: p(0.37, 1.19), control2: p(0.68, 0.58))
        }
        path.addLine(to: p(1.06, 1.1))
        path.addLine(to: p(-0.05, 1.1))
        path.closeSubpath()
        return path
    }
}
struct SetupAtmosphere: View {
    @Environment(\.colorScheme) var scheme
    var body: some View {
        let night = scheme == .dark
        let colors = (night ? [0x19343c, 0x101923, 0x102636] : [0xdaf5f6, 0xf7faff, 0xcfebfc]).map {
            Color.hex($0)
        }
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(
                colors: [night ? .indigo.opacity(0.14) : .white.opacity(0.85), .clear],
                center: UnitPoint(x: 0.53, y: 0.34), startRadius: 0, endRadius: 540)
            ForEach(0..<3, id: \.self) { i in
                let tint: [Color] = [.blue, .mint, .teal]
                let shape = SetupWave(n: i)
                shape.fill(
                    LinearGradient(
                        colors: [tint[i].opacity(night ? 0.17 : 0.22), .clear, tint[i].opacity(0.26)],
                        startPoint: .leading, endPoint: .trailing))
                shape.stroke(.white.opacity(night ? 0.13 : 0.66), lineWidth: 1)
            }
        }.ignoresSafeArea().accessibilityHidden(true)
    }
}
struct SetupSceneImage: View {
    let name: String
    let width: CGFloat, height: CGFloat
    var radius: CGFloat = 18
    var body: some View {
        Image(nsImage: setupAsset("supper-" + name + ".jpg")).resizable().interpolation(.high).scaledToFill()
            .frame(width: width, height: height).clipShape(.rect(cornerRadius: radius))
    }
}
struct SetupTag: View {
    let text: String
    init(_ s: String) { text = s }
    var body: some View {
        Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(
            .horizontal, 10
        ).padding(.vertical, 5).soft(12)
    }
}
struct SetupRowButton<Body: View>: View {
    let action: () -> Void
    let content: Body
    @State private var over = false
    init(_ action: @escaping () -> Void, @ViewBuilder content: () -> Body) {
        self.action = action
        self.content = content()
    }
    var body: some View {
        Button(action: action) { content.contentShape(.rect) }
            .buttonStyle(.plain)
            .setupButtonPointer()
            .background(.primary.opacity(over ? 0.066 : 0), in: .rect(cornerRadius: 11))
            .onHover { over = $0 }
    }
}

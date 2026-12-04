import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MembershipCard: View {
    private static let cardWidth: CGFloat = 218
    private static let cardHeight: CGFloat = 327
    let name: String
    @AppStorage("ark.membership.design") private var design = 0
    @State private var issued = Self.issueDate()
    @State private var pointer: UnitPoint?
    @State private var back = false
    @State private var exportError: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static func issueDate() -> Date {
        let key = "ark.membership.issued"
        let defaults = UserDefaults.standard
        if let date = defaults.object(forKey: key) as? Date { return date }
        let directory = Library.defaultSnapshotURL().deletingLastPathComponent()
        let creation = try? directory.resourceValues(forKeys: [.creationDateKey]).creationDate
        let date = min(creation ?? .now, .now)
        defaults.set(date, forKey: key)
        return date
    }

    private let palettes: [[Color]] = [
        [.orange, Color(red: 0.95, green: 0.62, blue: 0.43), .pink],
        [.mint, .teal, .indigo],
        [.cyan, .blue, .purple],
        [.pink, .purple, .orange]
    ]
    private let ink = Color(red: 0.34, green: 0.18, blue: 0.13)
    private let stampInk = Color(red: 0.23, green: 0.20, blue: 0.76)

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { time in
            let calendar = Calendar.current
            let years = max(0, calendar.dateComponents([.year], from: calendar.startOfDay(for: issued),
                                                        to: calendar.startOfDay(for: time.date)).year ?? 0)
            VStack(spacing: 10) {
                let light = reduceMotion ? nil : pointer
                face(years: years, light: light)
                    .rotation3DEffect(.degrees(((light?.y ?? 0.5) - 0.5) * -8), axis: (1, 0, 0))
                    .rotation3DEffect(.degrees(((light?.x ?? 0.5) - 0.5) * 10), axis: (0, 1, 0))
                    .shadow(color: .black.opacity(light == nil ? 0.08 : 0.12),
                            radius: light == nil ? 2 : 4, y: light == nil ? 1 : 2)
                    .animation(reduceMotion ? nil : .interactiveSpring(response: 0.16, dampingFraction: 1), value: light)
                    .frame(width: Self.cardWidth, height: Self.cardHeight)
                    .contentShape(Rectangle())
                    .overlay {
                        GeometryReader { geometry in
                            Color.clear.contentShape(.rect).onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    guard !reduceMotion, NSEvent.pressedMouseButtons == 0 else {
                                        pointer = nil
                                        return
                                    }
                                    pointer = UnitPoint(x: min(1, max(0, location.x / geometry.size.width)),
                                                        y: min(1, max(0, location.y / geometry.size.height)))
                                case .ended:
                                    pointer = nil
                                }
                            }
                        }
                    }
                    .onTapGesture { flipCard() }
                    .focusable(false)
                    .focusEffectDisabled()
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { flipCard() }
                    .accessibilityLabel("\(name)’s Ark membership card")
                    .accessibilityValue("Issued \(issued.formatted(date: .long, time: .omitted)), \(years) anniversaries")
                    .accessibilityHint(back ? "Show the front of the card" : "Show the stamp collection")
                    .help(back ? "Show card front" : "View membership stamps")

                HStack(spacing: 16) {
                    Button { flipCard() } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                        .help("Flip card").accessibilityLabel("Flip card")
                    Button { design = (design + 1) % palettes.count } label: { Image(systemName: "dice") }
                        .help("Change card design").accessibilityLabel("Change card design")
                    Button { export(years: years) } label: { Image(systemName: "square.and.arrow.down") }
                        .help("Save card as PNG").accessibilityLabel("Save card as PNG")
                }
                .buttonStyle(.borderless)
            }
        }
        .alert("Couldn’t save membership card", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK") { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    private func flipCard() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { back.toggle() }
    }

    private func face(years: Int, light: UnitPoint? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if back {
                Text("ARK  /  MEMBERSHIP").font(.caption.monospaced().bold())
                Text("Stamp collection").font(.title2.bold())
                Divider()
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 7) {
                    ForEach(max(1, years - 15)..<(years + 1), id: \.self) { year in stamp(year) }
                }
            } else {
                let colors = palettes[palettes.indices.contains(design) ? design : 0]
                let artwork = UnevenRoundedRectangle(topLeadingRadius: 88, bottomLeadingRadius: 3,
                                       bottomTrailingRadius: 88, topTrailingRadius: 3)
                artwork
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay {
                        if let light {
                            artwork.fill(LinearGradient(colors: [.clear, .cyan.opacity(0.10), .white.opacity(0.19),
                                                                 .pink.opacity(0.09), .clear],
                                                        startPoint: UnitPoint(x: light.x * 1.4 - 0.7, y: light.y - 0.45),
                                                        endPoint: UnitPoint(x: light.x * 1.4 + 0.3, y: light.y + 0.45)))
                                .blendMode(.screen)
                        }
                    }
                    .frame(height: 162)
                Text(name).font(.system(size: 23, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.65)
                Text("ARK MEMBER").font(.caption.monospaced().bold())
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                stamp(0)
                if !back {
                    ForEach(max(1, years - 2)..<(years + 1), id: \.self) { year in
                        stamp(year).opacity(year == years ? 1 : 0.58)
                    }
                }
            }
        }
        .padding(14).frame(width: Self.cardWidth, height: Self.cardHeight, alignment: .topLeading)
        .foregroundStyle(ink)
        .background(Color(red: 1, green: 0.985, blue: 0.91), in: RoundedRectangle(cornerRadius: 7))
        .contentShape(.rect)
    }

    @ViewBuilder
    private func stamp(_ year: Int) -> some View {
        if year == 0 {
            let copper = Color(red: 0.64, green: 0.25, blue: 0.12)
            HStack(spacing: 3) {
                Text("ARK")
                Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: 0, y: 14))
                }
                .stroke(style: StrokeStyle(lineWidth: 0.7, dash: [2, 1]))
                .frame(width: 1, height: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text("ISSUED")
                    Text(issued.formatted(.dateTime.day().month(.abbreviated).year()))
                        .font(.system(size: 5, weight: .bold, design: .monospaced))
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .font(.system(size: 6, weight: .heavy, design: .monospaced))
            .frame(width: 73, height: 26)
            .overlay {
                Canvas { context, size in
                    let rect = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
                    var border = Path(roundedRect: rect, cornerRadius: 2)
                    for x in [rect.minX, rect.maxX] {
                        let notch = CGRect(x: x - 3, y: rect.midY - 3, width: 6, height: 6)
                        border = border.subtracting(Path(ellipseIn: notch))
                    }
                    context.stroke(border, with: .color(copper), lineWidth: 1)
                }
            }
            .foregroundStyle(copper)
            .rotationEffect(.degrees(-5))
        } else {
            ZStack {
                ScallopedSeal().stroke(stampInk, lineWidth: 1.2)
                Text("ARK")
                    .font(.system(size: 3.9, weight: .black, design: .monospaced))
                    .offset(y: -9.3)
                Text(String(year))
                    .font(.system(size: 14, weight: .black, design: .rounded))
                Text(year == 1 ? "YEAR" : "YEARS")
                    .font(.system(size: 3.9, weight: .heavy, design: .monospaced))
                    .offset(y: 9.3)
            }
            .foregroundStyle(stampInk).frame(width: 35, height: 35)
            .rotationEffect(.degrees(year.isMultiple(of: 2) ? -5 : 5))
        }
    }

    private func export(years: Int) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Ark Membership Card.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let renderer = ImageRenderer(content: face(years: years))
        renderer.scale = 3
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            exportError = "The card image could not be rendered."
            return
        }
        do { try data.write(to: url, options: .atomic) }
        catch { exportError = error.localizedDescription }
    }
}

private struct ScallopedSeal: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2 - 1
        return Path { path in
            for step in 0..<168 {
                let angle = 2 * Double.pi * Double(step) / 168
                let edge = radius * (0.965 + 0.035 * cos(14 * angle))
                let point = CGPoint(x: rect.midX + edge * cos(angle), y: rect.midY + edge * sin(angle))
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
    }
}

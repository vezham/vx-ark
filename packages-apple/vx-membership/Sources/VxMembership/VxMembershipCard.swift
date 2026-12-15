import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A local membership card with four designs, anniversary stamps and PNG export.
public struct VxMembershipCard: View {
    private static let cardWidth: CGFloat = 218
    private static let cardHeight: CGFloat = 327
    private let appName: String
    private let stampCode: String
    private let name: String
    private let issued: Date
    @AppStorage private var design: Int
    @State private var pointer: UnitPoint?
    @State private var back = false
    @State private var exportError: String?
    #if os(iOS)
    @State private var document: CardPNG?
    @State private var showingExporter = false
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    /// Use a stable storage key across launches and a short stamp code for longer product names.
    /// The installation directory seeds the first issue date. Without it the card starts today.
    public init(appName: String, memberName: String, stampCode: String? = nil,
                storageKey: String, installationDirectory: URL? = nil) {
        self.appName = appName
        self.stampCode = stampCode ?? appName.uppercased()
        name = memberName
        _design = AppStorage(wrappedValue: 0, "\(storageKey).design")
        issued = Self.issueDate(key: "\(storageKey).issued", directory: installationDirectory)
    }

    static func issueDate(key: String, directory: URL?, defaults: UserDefaults = .standard) -> Date {
        if let date = defaults.object(forKey: key) as? Date { return date }
        let creation = try? directory?.resourceValues(forKeys: [.creationDateKey]).creationDate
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

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { time in
            let calendar = Calendar.current
            let years = max(0, calendar.dateComponents([.year], from: calendar.startOfDay(for: issued),
                                                        to: calendar.startOfDay(for: time.date)).year ?? 0)
            VStack(spacing: 10) {
                let light = reduceMotion ? nil : pointer
                face(years: years, back: back, light: light)
                    .rotation3DEffect(.degrees(((light?.y ?? 0.5) - 0.5) * -8), axis: (1, 0, 0))
                    .rotation3DEffect(.degrees(((light?.x ?? 0.5) - 0.5) * 10), axis: (0, 1, 0))
                    .shadow(color: .black.opacity(light == nil ? 0.08 : 0.12),
                            radius: light == nil ? 2 : 4, y: light == nil ? 1 : 2)
                    .animation(reduceMotion ? nil : .interactiveSpring(response: 0.16, dampingFraction: 1), value: light)
                    .frame(width: Self.cardWidth, height: Self.cardHeight)
                    .contentShape(Rectangle())
                    #if os(macOS)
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
                    #endif
                    .onTapGesture { flipCard() }
                    .focusable(false)
                    .focusEffectDisabled()
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { flipCard() }
                    .accessibilityLabel("\(name)’s \(appName) membership card")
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
                #if os(macOS)
                .buttonStyle(.borderless)
                #else
                .controlSize(.large)
                .buttonBorderShape(.circle)
                .buttonStyle(.bordered)
                #endif
            }
        }
        #if os(iOS)
        .fileExporter(isPresented: $showingExporter, document: document, contentType: .png,
                      defaultFilename: exportName) { result in
            document = nil
            if case .failure(let error) = result { exportError = error.localizedDescription }
        }
        #endif
        .alert("Couldn’t save membership card", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK") { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    private func flipCard() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { back.toggle() }
    }

    private var vezhamMark: some View {
        Image("VezhamMark", bundle: .module).resizable().scaledToFit().accessibilityHidden(true)
    }

    private func face(years: Int, back: Bool, light: UnitPoint? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if back {
                HStack(spacing: 5) {
                    vezhamMark
                        .frame(width: 18, height: 18)
                        .frame(width: 13, height: 13) // Keep the visible mark within the caption line.
                    Text("\(appName)  /  MEMBERSHIP").font(.caption.monospaced().bold())
                        .lineLimit(1).minimumScaleFactor(0.65)
                }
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
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(appName.uppercased()) MEMBER").font(.caption.monospaced().bold())
            }
            Spacer(minLength: 0)
            if !back && years > 0 {
                HStack(spacing: 1) {
                    ForEach(max(1, years - 4)...years, id: \.self) { year in
                        stamp(year)
                            .opacity(1 - Double(years - year) * 0.18)
                            .offset(y: year.isMultiple(of: 2) ? 1 : -1)
                    }
                }
                .frame(height: 31)
            }
            HStack(spacing: 2) {
                stamp(0)
                if !back {
                    Spacer(minLength: 6)
                    vezhamMark
                        .frame(width: 34, height: 34)
                        .padding(-4) // Align the mark inside the SVG's clear margins with the ticket.
                }
            }
        }
        .padding(14).frame(width: Self.cardWidth, height: Self.cardHeight, alignment: .topLeading)
        .foregroundStyle(ink)
        .background(Color(red: 1, green: 0.985, blue: 0.91), in: RoundedRectangle(cornerRadius: 7))
        .contentShape(.rect)
        #if os(iOS)
        // Keep the printed face at its designed size. Buttons follow the system text size.
        .dynamicTypeSize(.large)
        #endif
    }

    @ViewBuilder
    private func stamp(_ year: Int) -> some View {
        if year == 0 {
            let copper = Color(red: 0.64, green: 0.25, blue: 0.12)
            HStack(spacing: 3) {
                Text(stampCode)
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
                Text(stampCode)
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

    private var exportName: String { "\(appName) Membership Card.png" }

    func pngData(years: Int, back: Bool, appearance: ColorScheme) -> Data? {
        let renderer = ImageRenderer(content: face(years: years, back: back).environment(\.colorScheme, appearance))
        renderer.scale = 3
        #if os(macOS)
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        #else
        return renderer.uiImage?.pngData()
        #endif
    }

    private func export(years: Int) {
        guard let data = pngData(years: years, back: back, appearance: colorScheme) else {
            exportError = "The card image could not be rendered."
            return
        }
        #if os(macOS)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = exportName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic) }
        catch { exportError = error.localizedDescription }
        #else
        document = CardPNG(data: data)
        showingExporter = true
        #endif
    }
}

#if os(iOS)
private struct CardPNG: FileDocument {
    static let readableContentTypes: [UTType] = [.png]
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
#endif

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

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MembershipCard: View {
    let name: String
    @AppStorage("ark.membership.design") private var design = 0
    @State private var issued = Self.issueDate()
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
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { back.toggle() }
                } label: {
                    face(years: years)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(name)’s Ark membership card")
                .accessibilityValue("Issued \(issued.formatted(date: .long, time: .omitted)), \(years) anniversaries")
                .accessibilityHint(back ? "Show the front of the card" : "Show the stamp collection")
                .help(back ? "Show card front" : "View membership stamps")

                HStack(spacing: 16) {
                    Button { back.toggle() } label: { Image(systemName: "arrow.triangle.2.circlepath") }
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

    private func face(years: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if back {
                Text("ARK  /  MEMBERSHIP").font(.caption.monospaced().bold())
                Text("Stamp collection").font(.title2.bold())
                Divider()
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 7) {
                    ForEach(max(0, years - 15)...years, id: \.self) { year in stamp(year) }
                }
            } else {
                let colors = palettes[palettes.indices.contains(design) ? design : 0]
                UnevenRoundedRectangle(topLeadingRadius: 88, bottomLeadingRadius: 3,
                                       bottomTrailingRadius: 88, topTrailingRadius: 3)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(height: 162)
                Text(name).font(.system(size: 23, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.65)
                Text("ARK MEMBER").font(.caption.monospaced().bold())
                Spacer(minLength: 0)
                HStack(spacing: -2) {
                    ForEach(max(0, years - 3)...years, id: \.self) { year in
                        stamp(year).opacity(year == years ? 1 : 0.58)
                    }
                }
            }
            Spacer(minLength: 0)
            HStack {
                Text("ARK").bold()
                Divider()
                Text(issued.formatted(date: .abbreviated, time: .omitted))
            }
            .font(.caption2.monospaced()).fixedSize().padding(4)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(ink))
        }
        .padding(14).frame(width: 218, height: 327, alignment: .topLeading)
        .foregroundStyle(ink)
        .background(Color(red: 1, green: 0.985, blue: 0.91), in: RoundedRectangle(cornerRadius: 7))
        .contentShape(.rect)
    }

    private func stamp(_ year: Int) -> some View {
        ZStack {
            Circle().strokeBorder(stampInk, lineWidth: 1.5)
            Circle().inset(by: 3).strokeBorder(stampInk, style: StrokeStyle(lineWidth: 0.7, dash: [1, 2]))
            VStack(spacing: -1) {
                Text("ARK").font(.system(size: 5, weight: .black, design: .monospaced))
                if year == 0 {
                    Image(systemName: "sparkle").font(.system(size: 12, weight: .black))
                } else {
                    Text(String(year)).font(.system(size: 14, weight: .black, design: .rounded))
                }
                Text(year == 0 ? "ISSUED" : "ANNIV.").font(.system(size: 5, weight: .heavy, design: .monospaced))
            }
        }
        .foregroundStyle(stampInk).frame(width: 35, height: 35)
        .rotationEffect(.degrees(year.isMultiple(of: 2) ? -9 : 6))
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

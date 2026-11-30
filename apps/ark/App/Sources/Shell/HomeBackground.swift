import SwiftUI
import BrowserCore
import ImageIO
import UniformTypeIdentifiers

/// Local wallpaper preferences use the same values as the Mac implementation.
enum MobileHomeWallpaper {
    static var url: URL { AppFolders.support.appending(path: "home-wallpaper") }

    static func color(_ hex: String, fallbackHue: Double) -> Color {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else {
            return Color(hue: fallbackHue, saturation: 0.38, brightness: 0.92)
        }
        return Color(red: Double((value >> 16) & 255) / 255,
                     green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }

    static func hex(_ color: Color) -> String? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return String(format: "%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }

    static func copyImage(_ source: URL) -> Bool {
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        guard let values = try? source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size > 0, size <= 15 * 1_024 * 1_024,
              let data = try? Data(contentsOf: source),
              let image = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 10_000, height <= 10_000,
              width * height <= 40_000_000, UIImage(data: data) != nil else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch { return false }
    }
}

private enum MobileGradientPreset: String, CaseIterable, Identifiable {
    case dusk, sea, peach, mint, mono
    var id: String { rawValue }
    var colors: (String, String, Double) {
        switch self {
        case .dusk: ("E9B8A0", "8E86B8", 150)
        case .sea: ("BFE0DC", "5E8FA8", 160)
        case .peach: ("FBE0C8", "F0A58F", 135)
        case .mint: ("DDF0DC", "8FC7AA", 140)
        case .mono: ("F1EFEB", "B9B5AE", 90)
        }
    }
}

struct MobileHomeBackground: View {
    @AppStorage("ark.home.theme") private var theme = "off"
    @AppStorage("ark.home.hue") private var hue = 0.58
    @AppStorage("ark.home.secondHue") private var secondHue = 0.76
    @AppStorage("ark.home.color") private var colorHex = ""
    @AppStorage("ark.home.solidColor") private var solidHex = ""
    @AppStorage("ark.home.secondColor") private var secondHex = ""
    @AppStorage("ark.home.intensity") private var intensity = 1.0
    @AppStorage("ark.home.angle") private var angle = 135.0
    @AppStorage("ark.home.imageVersion") private var imageVersion = 0
    @Environment(\.colorScheme) private var scheme
    @State private var image: UIImage?

    private func color(_ hex: String, hue: Double) -> Color {
        let base = UIColor(MobileHomeWallpaper.color(hex, fallbackHue: hue))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard base.getRed(&r, green: &g, blue: &b, alpha: &a) else { return Color(base) }
        let scale: CGFloat = scheme == .dark ? 0.42 : 1
        return Color(red: r * scale, green: g * scale, blue: b * scale)
    }

    var body: some View {
        ZStack {
            if theme == "solid" { color(solidHex.isEmpty ? colorHex : solidHex, hue: hue) }
            else if theme == "gradient" {
                let radians = angle * .pi / 180
                let dx = cos(radians) / 2, dy = sin(radians) / 2
                LinearGradient(colors: [color(colorHex, hue: hue), color(secondHex, hue: secondHue)],
                               startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy), endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
            } else if theme == "image", let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .opacity(max(0, min(1, intensity)))
        .background(Color(uiColor: .systemBackground))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .task(id: "\(theme):\(imageVersion)") {
            image = theme == "image" ? UIImage(contentsOfFile: MobileHomeWallpaper.url.path) : nil
        }
    }
}

struct MobileHomeSettings: View {
    @AppStorage("ark.home.theme") private var theme = "off"
    @AppStorage("ark.home.color") private var colorHex = ""
    @AppStorage("ark.home.solidColor") private var solidHex = ""
    @AppStorage("ark.home.secondColor") private var secondHex = ""
    @AppStorage("ark.home.intensity") private var intensity = 1.0
    @AppStorage("ark.home.angle") private var angle = 135.0
    @AppStorage("ark.home.imageVersion") private var imageVersion = 0
    @State private var choosingImage = false
    @State private var imageError = ""

    var body: some View {
        Picker("Blank-tab background", selection: $theme) {
            Text("Off").tag("off")
            Text("Solid colour").tag("solid")
            Text("Gradient").tag("gradient")
            Text("Image").tag("image")
        }
        if theme == "solid" || theme == "gradient" {
            ColorPicker("Colour", selection: Binding(
                get: { MobileHomeWallpaper.color(theme == "solid" && !solidHex.isEmpty ? solidHex : colorHex, fallbackHue: 0.58) },
                set: { if let value = MobileHomeWallpaper.hex($0) { if theme == "solid" { solidHex = value } else { colorHex = value } } }), supportsOpacity: false)
        }
        if theme == "solid" {
            HStack {
                Text("Presets")
                Spacer()
                ForEach(["E8DFD0", "F3D9CF", "D9E4D3", "D3DFEA", "E4D8EC", "2B2B2E"], id: \.self) { hex in
                    Button { solidHex = hex } label: {
                        Circle().fill(MobileHomeWallpaper.color(hex, fallbackHue: 0.58)).frame(width: 24, height: 24)
                            .overlay(Circle().strokeBorder(.primary.opacity(solidHex == hex ? 0.8 : 0.15), lineWidth: solidHex == hex ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Colour \(hex)")
                }
            }
        }
        if theme == "gradient" {
            Menu("Gradient Presets") {
                ForEach(MobileGradientPreset.allCases) { preset in
                    Button(preset.rawValue.capitalized) { (colorHex, secondHex, angle) = preset.colors }
                }
            }
            ColorPicker("Second colour", selection: Binding(
                get: { MobileHomeWallpaper.color(secondHex, fallbackHue: 0.76) },
                set: { if let value = MobileHomeWallpaper.hex($0) { secondHex = value } }), supportsOpacity: false)
            VStack(alignment: .leading) { Text("Gradient angle"); Slider(value: $angle, in: 0...360) }
        }
        if theme == "image" {
            Button("Choose Background Image…") { choosingImage = true }
                .fileImporter(isPresented: $choosingImage, allowedContentTypes: [.image]) { result in
                    guard case .success(let url) = result else { return }
                    if MobileHomeWallpaper.copyImage(url) { imageVersion += 1; imageError = "" }
                    else { imageError = "Couldn’t use that image. Choose an image under 15 MB and 40 megapixels." }
                }
            if FileManager.default.fileExists(atPath: MobileHomeWallpaper.url.path) {
                Button("Remove Background Image", role: .destructive) {
                    do { try FileManager.default.removeItem(at: MobileHomeWallpaper.url); imageVersion += 1; theme = "off"; imageError = "" }
                    catch { imageError = "Couldn’t remove the background image." }
                }
            }
            if !imageError.isEmpty { Text(imageError).font(.caption).foregroundStyle(.secondary) }
        }
        if theme != "off" {
            VStack(alignment: .leading) { Text("Background intensity"); Slider(value: $intensity, in: 0...1) }
        }
    }
}

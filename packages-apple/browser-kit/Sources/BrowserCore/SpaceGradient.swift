import SwiftUI

/// Portable Space gradient used by Search's version-one Spaces export.
public struct SpaceGradient: Codable, Equatable, Sendable {
    public let colours: [String]
    public let angle: Double
    public let grain: Bool

    public init?(colours: [String], angle: Double, grain: Bool) {
        let valid = colours.lazy.filter {
            $0.utf8.count == 7 && $0.first == "#" && $0.dropFirst().allSatisfy { $0.isHexDigit && $0.isASCII }
        }
        self.colours = Array(valid.prefix(3))
        guard self.colours.count >= 2, angle.isFinite else { return nil }
        self.angle = angle
        self.grain = grain
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        guard let value = Self(colours: try fields.decode([String].self, forKey: .colours),
                               angle: (try? fields.decode(Double.self, forKey: .angle)) ?? 135,
                               grain: (try? fields.decode(Bool.self, forKey: .grain)) ?? false) else {
            throw DecodingError.dataCorruptedError(forKey: .colours, in: fields, debugDescription: "A gradient needs two RGB colours and a finite angle.")
        }
        self = value
    }

    public var colors: [Color] {
        colours.compactMap { hex in
            guard let rgb = UInt32(hex.dropFirst(), radix: 16) else { return nil }
            return Color(.sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                         blue: Double(rgb & 255) / 255)
        }
    }

    @MainActor public var surface: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width), height = max(1, proxy.size.height)
            let radians = angle.truncatingRemainder(dividingBy: 360) * .pi / 180
            let x = sin(radians), y = -cos(radians)
            let length = abs(width * x) + abs(height * y)
            let dx = x * length / (2 * width), dy = y * length / (2 * height)
            LinearGradient(colors: colors, startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
                           endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
                .overlay {
                    if grain, let tile = Self.grainTile {
                        Rectangle().fill(ImagePaint(image: Image(decorative: tile, scale: 1), scale: 1))
                            .opacity(0.14)
                    }
                }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    @MainActor private static let grainTile: CGImage? = {
        var state: UInt32 = 17
        let bytes = (0..<4096).map { _ -> UInt8 in
            state = state &* 1664525 &+ 1013904223
            return UInt8(state >> 24)
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: 64, height: 64, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: 64,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }()
}

import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Space icons use SF Symbol names, or an `emoji:` prefix for a custom emoji.
public struct SpaceSymbolView: View {
    public static let newSpaceIcon = "rectangle.stack.badge.plus"

    private let symbol: String

    public init(_ symbol: String) { self.symbol = symbol }

    private var emoji: Character? {
        if symbol.hasPrefix("emoji:") { return symbol.dropFirst(6).first }
        guard symbol.count == 1,
              symbol.unicodeScalars.contains(where: { $0.properties.isEmoji && !$0.isASCII }) else { return nil }
        return symbol.first
    }

    public var body: some View {
        if let emoji {
            Text(String(emoji))
        } else {
            Image(systemName: symbol)
        }
    }

    /// AppKit reserves a separate icon column. A text prefix would indent only the emoji rows.
    @ViewBuilder public func menuLabel(_ name: String) -> some View {
        if let emoji {
            #if os(macOS)
            Label {
                Text(verbatim: name)
            } icon: {
                Image(nsImage: Self.menuImage(for: emoji))
            }
            .labelStyle(.titleAndIcon)
            #else
            Text(verbatim: "\(emoji)  \(name)")
            #endif
        } else {
            Label(name, systemImage: symbol)
                .labelStyle(.titleAndIcon)
        }
    }

    #if os(macOS)
    /// Keep native NSMenuItems and SwiftUI labels in the same leading icon column.
    @MainActor public var menuIcon: NSImage? {
        if let emoji { return Self.menuImage(for: emoji) }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }

    private static func menuImage(for emoji: Character) -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { bounds in
            let glyph = NSAttributedString(string: String(emoji), attributes: [.font: NSFont.menuFont(ofSize: 13)])
            let size = glyph.size()
            glyph.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
            return true
        }
    }
    #endif
}

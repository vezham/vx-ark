import SwiftUI

/// Space icons use SF Symbol names, or an `emoji:` prefix for a custom emoji.
public struct SpaceSymbolView: View {
    public static let newSpaceIcon = "rectangle.stack.badge.plus"

    private let symbol: String

    public init(_ symbol: String) { self.symbol = symbol }

    public var body: some View {
        if symbol.hasPrefix("emoji:"), let emoji = symbol.dropFirst(6).first {
            Text(String(emoji))
        } else if symbol.count == 1, let character = symbol.first,
                  character.unicodeScalars.contains(where: { $0.properties.isEmoji && !$0.isASCII }) {
            Text(symbol)
        } else {
            Image(systemName: symbol)
        }
    }
}

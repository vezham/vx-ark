import SwiftUI

public enum Vezham {
    public static let website = URL(string: "https://vezham.com")!
    public static var year: Int { Calendar(identifier: .gregorian).component(.year, from: .now) }
    public static var copyright: String { "© \(year) Vezham Technologies Private Limited" }
}

/// The template mark takes the foreground colour of its surrounding label or card.
public struct VezhamMark: View {
    public init() {}

    public var body: some View {
        Image("VezhamMark", bundle: .module).resizable().scaledToFit().accessibilityHidden(true)
    }
}

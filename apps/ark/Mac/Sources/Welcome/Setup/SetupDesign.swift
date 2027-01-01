import AppKit
import CoreText
import SwiftUI

@MainActor private func setupAsset(_ file: String) -> NSImage {
    NSImage(named: NSImage.Name(file)) ?? NSApp.applicationIconImage ?? NSImage()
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
struct SetupSceneImage: View {
    let name: String
    let width: CGFloat, height: CGFloat
    var radius: CGFloat = 18
    var body: some View {
        Image(nsImage: setupAsset("supper-" + name + ".jpg")).resizable().interpolation(.high).scaledToFill()
            .frame(width: width, height: height).clipShape(.rect(cornerRadius: radius))
    }
}

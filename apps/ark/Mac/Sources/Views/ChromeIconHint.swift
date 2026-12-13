import SwiftUI
import VxUI

extension EnvironmentValues {
    @Entry var chromeHoverDiameter: CGFloat = 26
}

extension View {
    func chromeIconHint(_ title: String, shortcut: String? = nil) -> some View {
        modifier(ChromeIconHint(title: title, shortcut: shortcut))
    }

    func chromeHint(_ title: String, shortcut: String? = nil) -> some View {
        vxTooltip(title, shortcut: shortcut)
    }
}

private struct ChromeIconHint: ViewModifier {
    let title: String
    let shortcut: String?
    @Environment(\.chromeHoverDiameter) private var diameter

    func body(content: Content) -> some View {
        content.vxTooltip(title, shortcut: shortcut, hoverDiameter: diameter)
    }
}

import SwiftUI
import VxUI
import BrowserCore

struct SpaceThemeEditor: View {
    @Bindable var space: Space
    let save: () -> Void

    var body: some View {
        VxThemeEditor(hue: $space.themeHue, shade: $space.themeShade, appearance: $space.appearance,
                      gradient: $space.gradient, presets: SpacePalette.presets, resolvedHue: SpacePalette.hue(of: space),
                      defaultShade: SpacePalette.defaultShade, saturation: SpacePalette.saturation,
                      appearanceHint: "Auto follows Ark's appearance in Settings › Interface.", save: save)
    }
}

/// Preview the same solid colour or gradient in New Space and Settings.
struct SpaceThemeSwatch: View {
    let space: Space

    var body: some View {
        Circle()
            .fill(SpacePalette.color(for: space))
            .overlay { if let gradient = space.gradient { gradient.surface.clipShape(Circle()) } }
    }
}

/// The space's colour as a swatch that opens its theme.
struct SpaceThemeButton: View {
    @Bindable var space: Space
    let save: () -> Void
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            SpaceThemeSwatch(space: space)
                .frame(width: 18, height: 18)
                .overlay(Circle().strokeBorder(.primary.opacity(0.15)))
                .overlay(alignment: .bottomTrailing) {
                    if space.appearance != nil {
                        Image(systemName: space.appearance == "dark" ? "moon.fill" : "sun.max.fill")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(.secondary)
                            .padding(2)
                            .background(.background, in: .circle)
                            .offset(x: 4, y: 4)
                    }
                }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help("Change colour and appearance")
        .accessibilityLabel("Theme for \(space.name)")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            SpaceThemeEditor(space: space, save: save)
        }
    }
}


typealias AppearanceTabs = VxAppearanceTabs

import SwiftUI
import AppKit
import BrowserCore
import Suggest

/// Space colours, the same six as the iPhone app.
enum SpacePalette {
    static let sidebarGlassKey = "ark.interface.sidebarGlass"
    static let tintEnabledKey = "ark.interface.spaceTint"
    static let colors: [Color] = [.indigo, .orange, .teal, .pink, .green, .purple]
    /// The theme's suggested colours, one for each colour of the rainbow and magenta to close the strip,
    /// in the strip's order.
    static let presets: [(name: String, hue: Double)] = [
        ("Red", 0), ("Orange", 24), ("Yellow", 46), ("Green", 135),
        ("Blue", 208), ("Indigo", 236), ("Violet", 276), ("Magenta", 318),
    ]
    static func color(_ i: Int) -> Color { colors[((i % colors.count) + colors.count) % colors.count] }
    /// The hue a space has before you pick one, from its palette colour (the iPhone's six, in its order).
    static let paletteHues: [Double] = [236, 24, 180, 340, 135, 276]
    /// How saturated a space's colour is: kept soft, so no hue on the strip turns loud.
    static let saturation = 0.55
    static let defaultShade = 0.3
    /// How much of the colour lies over the sidebar's glass. Fixed, so the material stays the Mac's own.
    static let tintOpacity = 0.5

    @MainActor static func hue(of space: Space) -> Double {
        space.themeHue ?? paletteHues[((space.colorIndex % paletteHues.count) + paletteHues.count) % paletteHues.count]
    }

    /// A space's colour at full strength, for small accents (and the theme swatch). Private is a neutral grey.
    @MainActor static func color(for space: Space) -> Color {
        guard !space.isPrivate else { return .gray }
        // Untouched (the classic look): the palette colour itself.
        guard space.themeHue != nil || space.themeShade != nil else { return color(space.colorIndex) }
        return Color(nsColor: hsl(hue(of: space), saturation, 0.55))
    }

    /// What a space lays over the sidebar's glass: its colour at its shade, and how opaque that layer is.
    /// Shade moves lighter or darker inside the window's range: 88% to 55% lightness in light, 32% to 16%
    /// in dark, so a space on Auto keeps its character when the Mac switches.
    @MainActor static func surface(for space: Space, dark: Bool) -> (color: NSColor, opacity: Double, isDark: Bool) {
        // No colour or shade picked (a new space, or after Reset): the original subtle wash, the space's
        // palette colour lightly over the glass.
        if space.isPrivate || (space.themeHue == nil && space.themeShade == nil) {
            let base = space.isPrivate ? NSColor.gray : NSColor(color(space.colorIndex))
            return (base, dark ? 0.10 : 0.06, dark)
        }
        let shade = space.isPrivate ? defaultShade : (space.themeShade ?? defaultShade)
        let lightness = dark ? 0.32 - shade * 0.16 : 0.88 - shade * 0.33
        let color = hsl(hue(of: space), space.isPrivate ? 0 : (dark ? saturation * 0.8 : saturation), lightness)
        // Roughly how light the sidebar ends up, over the material, to pick dark or light text on it.
        let material = dark ? 0.2 : 0.9
        let result = material * (1 - tintOpacity) + luminance(color) * tintOpacity
        return (color, tintOpacity, result < 0.5)
    }

    /// The window appearance a space keeps to, or nil to follow Ark's own setting.
    @MainActor static func appearance(for space: Space) -> NSAppearance? {
        switch space.isPrivate ? nil : space.appearance {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
    }

    static func hsl(_ hue: Double, _ saturation: Double, _ lightness: Double) -> NSColor {
        let s = max(0, min(1, saturation)), l = max(0, min(1, lightness))
        let a = s * min(l, 1 - l)
        func f(_ n: Double) -> Double {
            let k = (n + hue / 30).truncatingRemainder(dividingBy: 12)
            return l - a * max(-1, min(k - 3, 9 - k, 1))
        }
        return NSColor(srgbRed: f(0), green: f(8), blue: f(4), alpha: 1)
    }

    static func luminance(_ c: NSColor) -> Double {
        guard let c = c.usingColorSpace(.sRGB) else { return 0.5 }
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
    }

    /// Symbols offered for a space.
    static let symbols = [
        // Places and everyday
        "house.fill", "briefcase.fill", "building.2.fill", "cup.and.saucer.fill", "fork.knife", "cart.fill",
        "bag.fill", "creditcard.fill", "gift.fill", "bed.double.fill", "sofa.fill", "tent.fill",
        // Work and making
        "hammer.fill", "wrench.and.screwdriver.fill", "chevron.left.forwardslash.chevron.right", "terminal.fill",
        "cpu.fill", "server.rack", "chart.bar.fill", "chart.pie.fill", "doc.text.fill", "folder.fill",
        "tray.full.fill", "paperplane.fill", "envelope.fill", "calendar", "checklist", "lightbulb.fill",
        "pencil.and.ruler.fill", "paintpalette.fill", "paintbrush.pointed.fill", "camera.fill", "photo.fill", "scissors",
        // Learning and play
        "book.fill", "books.vertical.fill", "graduationcap.fill", "globe.americas.fill", "atom", "flask.fill",
        "gamecontroller.fill", "puzzlepiece.fill", "dice.fill", "music.note", "headphones", "guitars.fill",
        "film.fill", "tv.fill", "theatermasks.fill", "sportscourt.fill", "figure.run", "dumbbell.fill",
        // Nature and travel
        "leaf.fill", "tree.fill", "mountain.2.fill", "sun.max.fill", "moon.fill", "cloud.fill",
        "snowflake", "flame.fill", "drop.fill", "pawprint.fill", "airplane", "car.fill",
        "bicycle", "sailboat.fill", "map.fill", "location.fill",
        // People and feelings
        "person.fill", "person.2.fill", "figure.2.and.child.holdinghands", "heart.fill", "star.fill", "sparkles",
        "bolt.fill", "crown.fill", "flag.fill", "bookmark.fill", "tag.fill", "bell.fill",
        "lock.fill", "shield.fill", "eye.fill", "circle.fill", "square.fill", "triangle.fill",
    ]
}

/// One motion vocabulary, shared with the iPhone app. Reduce Motion turns springs into short eases.
enum Motion {
    static let instantKey = "ark.motion.instant"
    static let conserveKey = "ark.motion.conserve"
    @MainActor static var instant = UserDefaults.standard.bool(forKey: instantKey)
    @MainActor static var conserve = UserDefaults.standard.object(forKey: conserveKey) as? Bool ?? true
    @MainActor static var savingPower: Bool { conserve && ProcessInfo.processInfo.isLowPowerModeEnabled }
    @MainActor static var reduced: Bool {
        instant || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || savingPower
            || (conserve && ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue)
    }
    @MainActor private static var calm: Animation { .easeInOut(duration: instant ? 0 : 0.18) }

    @MainActor static var spring: Animation { reduced ? calm : .interpolatingSpring(mass: 1, stiffness: 320, damping: 30) }
    @MainActor static var snappy: Animation { reduced ? calm : .snappy(duration: 0.26) }
    @MainActor static var bouncy: Animation { reduced ? calm : .bouncy(duration: 0.35, extraBounce: 0.08) }
    /// The sidebar docking or hiding. No overshoot: the page edge follows it and must not bounce.
    @MainActor static var dockDuration: Double { instant ? 0 : reduced ? 0.18 : 0.3 }
    @MainActor static var dock: Animation { reduced ? calm : .smooth(duration: dockDuration) }
    /// The undocked sidebar sliding over the page.
    @MainActor static var peek: Animation { reduced ? calm : .interpolatingSpring(mass: 1, stiffness: 380, damping: 34) }
}

// MARK: - Space switch cascade

/// A tab row arriving because the space changed slides in from the new space's side, each a beat
/// after the last. Rows that appear for any other reason just appear.
private struct SpaceCascade: ViewModifier {
    let index: Int
    let distance: CGFloat
    let forward: Bool
    @State private var arrived: Bool

    init(index: Int, distance: CGFloat, spaceSwitch: SpaceSwitch?) {
        self.index = index
        self.distance = distance
        forward = spaceSwitch?.forward ?? true
        let justSwitched = spaceSwitch.map { Date().timeIntervalSince($0.at) < 0.3 } ?? false
        _arrived = State(initialValue: !justSwitched)
    }

    func body(content: Content) -> some View {
        content
            .offset(x: arrived || Motion.reduced ? 0 : (forward ? distance : -distance))
            .opacity(arrived ? 1 : 0)
            .onAppear {
                guard !arrived else { return }
                if Motion.instant { arrived = true; return }
                withAnimation(Motion.spring.delay(Double(min(index, 8)) * 0.035)) { arrived = true }
            }
    }
}

/// Ark's own appearance: Auto (follows the Mac), Light or Dark. A space set to Light or Dark keeps
/// its windows that way over this.
enum ArkAppearance {
    static let key = "arkAppearance"

    @MainActor static func apply(_ value: String? = nil) {
        let value = value ?? UserDefaults.standard.string(forKey: key) ?? ""
        let appearance: NSAppearance? = switch value {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
        guard NSApp.appearance?.name != appearance?.name else { return }
        // Cross-fade every window rather than snapping.
        for window in NSApp.windows where window.isVisible {
            guard let layer = window.contentView?.superview?.layer ?? window.contentView?.layer else { continue }
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.3
            layer.add(fade, forKey: "appearance")
        }
        NSApp.appearance = appearance
    }
}

/// Text and icons in the sidebar stay readable on the space's colour: on a deep, solid colour in a light
/// window they turn light, and on a pale one in a dark window they turn dark.
private struct SpaceContrast: ViewModifier {
    @AppStorage(SpacePalette.tintEnabledKey) private var tintEnabled = true
    @Environment(Browser.self) private var browser
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let dark = SpacePalette.surface(for: browser.displayedThemeSpace, dark: scheme == .dark).isDark
        content.environment(\.colorScheme, tintEnabled ? (dark ? .dark : .light) : scheme)
    }
}

extension View {
    func spaceContrast() -> some View { modifier(SpaceContrast()) }

    func spaceCascade(index: Int, distance: CGFloat = 120, spaceSwitch: SpaceSwitch?) -> some View {
        modifier(SpaceCascade(index: index, distance: distance, spaceSwitch: spaceSwitch))
    }
}

extension AnyTransition {
    /// The outgoing list slides all the way out the way the fingers went (toward the side away from
    /// the new space), fully opaque so the movement reads (the sidebar clips it), while the new rows
    /// cascade in from the other side.
    ///
    /// The direction is read when the list leaves, not when it was shown: a removal transition is
    /// the one the view carried from its last render, so a direction baked in then was the previous
    /// switch's, and switching back the other way slid the old tabs out the wrong side.
    @MainActor static var spaceListChange: AnyTransition {
        guard !Motion.reduced else { return .opacity }
        return .asymmetric(insertion: .identity,
                           removal: .modifier(active: SpaceListLeaving(active: true), identity: SpaceListLeaving(active: false)))
    }
}

private struct SpaceListLeaving: ViewModifier {
    let active: Bool
    @Environment(Browser.self) private var browser

    func body(content: Content) -> some View {
        let forward = browser.lastSpaceSwitch?.forward ?? true
        let active = active
        content.visualEffect { effect, proxy in
            effect.offset(x: active ? (forward ? -proxy.size.width : proxy.size.width) : 0)
        }
    }
}

// MARK: - Favicons

/// Site icon from DuckDuckGo's icon service (sends only the host), with a letter tile meanwhile.
struct FaviconView: View {
    let url: URL
    var size: CGFloat = 16
    /// A light tile behind the icon, so dark logos (GitHub, Apple) show on dark tints.
    var chip = false
    /// Shown until the icon loads. Defaults to the host's first letter.
    var letter: String?
    /// A private tab's icon: fetched without the disk cache, so the site isn't left in Caches.
    var isPrivate = false
    /// Use an icon already loaded by browsing, without starting a request.
    var cacheOnly = false

    private var host: String { URLNormalizer.displayHost(url) }

    /// DuckDuckGo gives every Google app the plain "G". Google's own icon service tells Gmail, Meet,
    /// Drive, Calendar, Docs and Sheets apart by host and first path segment ("docs.google.com/
    /// spreadsheets"), so Google pages ask it, and send it no more than that.
    private var iconURL: URL? {
        let h = host.lowercased()
        if h == "google.com" || h.hasSuffix(".google.com") {
            let first = url.pathComponents.dropFirst().first.map { "/\($0)/" } ?? "/"
            var c = URLComponents(string: "https://t1.gstatic.com/faviconV2")
            c?.queryItems = [.init(name: "client", value: "SOCIAL"), .init(name: "type", value: "FAVICON"),
                             .init(name: "fallback_opts", value: "TYPE,SIZE,URL"),
                             .init(name: "url", value: "https://\(h)\(first)"), .init(name: "size", value: "64")]
            return c?.url
        }
        return URL(string: "https://icons.duckduckgo.com/ip3/\(host).ico")
    }

    var body: some View {
        // Cached in memory, so a row that's rebuilt (dragged to another section, a space switch)
        // shows its icon straight away instead of flashing its letter while it loads again.
        FaviconImage(url: iconURL, isPrivate: isPrivate, cacheOnly: cacheOnly) { image in
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .padding(chip ? size * 0.12 : 0)
                    .background(chip ? AnyShapeStyle(Color.white.opacity(0.92)) : AnyShapeStyle(.clear),
                                in: .rect(cornerRadius: size * 0.28, style: .continuous))
            } else {
                Text((letter ?? host).prefix(1).uppercased())
                    .font(.system(size: size * 0.6, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.7))
                    .frame(width: size, height: size)
                    .background(.quaternary, in: .rect(cornerRadius: size * 0.26, style: .continuous))
            }
        }
        .frame(width: size, height: size)
    }
}

/// GitHub's monochrome favicon needs a light foreground against a dark sidebar.
struct FavoriteIcon: View {
    @Environment(\.colorScheme) private var colorScheme
    let url: URL
    let name: String
    var customIcon: String? = nil

    var body: some View {
        if let customIcon, customIcon.hasPrefix("emoji:") {
            Text(String(customIcon.dropFirst(6))).font(.system(size: 19))
        } else if let customIcon, customIcon.hasPrefix("symbol:") {
            Image(systemName: String(customIcon.dropFirst(7))).font(.system(size: 16, weight: .medium))
        } else {
            let icon = FaviconView(url: url, size: 16, letter: name)
            if colorScheme == .dark && url.host()?.lowercased() == "github.com" {
                icon.colorInvert()
            } else {
                icon
            }
        }
    }
}

/// The raised look of the selected tab or favourite: a light pill in light mode, a lifted
/// translucent one in dark mode, never darker than the sidebar.
/// A slot routed into the sidebar, where something dragged will land. Lit from above: a chamfered
/// rim that's dark along the top edge and catches the light along the bottom, a soft shadow cast
/// down inside from the top lip, and a floor a shade darker at the top than the bottom. Deeper
/// while it's the target.
struct SunkenSlot: View {
    var cornerRadius: CGFloat = 9
    var active = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let depth = active ? 1.0 : 0.8
        shape
            .fill(LinearGradient(colors: dark
                                    ? [.black.opacity(0.34 * depth), .black.opacity(0.2 * depth)]
                                    : [.black.opacity(0.085 * depth), .black.opacity(0.03 * depth)],
                                 startPoint: .top, endPoint: .bottom)
                .shadow(.inner(color: .black.opacity((dark ? 0.6 : 0.22) * depth), radius: 3, y: 2.5)))
            .overlay {
                // The chamfer: shadowed where it faces down, lit where it faces up.
                shape.strokeBorder(LinearGradient(stops: dark
                    ? [.init(color: .black.opacity(0.7 * depth), location: 0), .init(color: .black.opacity(0.3 * depth), location: 0.45),
                       .init(color: .white.opacity(0.14), location: 1)]
                    : [.init(color: .black.opacity(0.2 * depth), location: 0), .init(color: .black.opacity(0.06 * depth), location: 0.45),
                       .init(color: .white.opacity(0.95), location: 1)],
                    startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
            }
            .animation(Motion.snappy, value: active)
    }
}

struct SelectedFill: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        environment.colorScheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.88)
    }
}

/// The opaque surface of floating panels (command bar, toasts, find), in the window's appearance.
struct PanelFill: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        environment.colorScheme == .dark ? Color(white: 0.17) : Color(white: 0.985)
    }
}

/// A tab's icon: its favicon, or a globe before it has a page.
@MainActor private enum FaviconCache {
    static var images: [URL: NSImage] = [:]
    /// No disk cache or cookies, for private tabs' icons.
    static let ephemeral = URLSession(configuration: .ephemeral)
}

/// Loads a site icon once per launch and keeps it in memory.
private struct FaviconImage<Content: View>: View {
    let url: URL?
    var isPrivate = false
    var cacheOnly = false
    @ViewBuilder let content: (NSImage?) -> Content
    @State private var image: NSImage?

    var body: some View {
        content(image ?? url.flatMap { FaviconCache.images[$0] })
            .task(id: url) {
                guard let url else { image = nil; return }
                if let hit = FaviconCache.images[url] { image = hit; return }
                image = nil
                guard !cacheOnly else { return }
                guard let (data, response) = try? await (isPrivate ? FaviconCache.ephemeral : .shared).data(from: url),
                      (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
                      let loaded = NSImage(data: data) else { return }
                if !isPrivate { FaviconCache.images[url] = loaded }
                image = loaded
            }
    }
}

struct TabIcon: View {
    let tab: BrowserTab
    var size: CGFloat = 16

    var body: some View {
        if let icon = tab.customIcon, icon.hasPrefix("emoji:") {
            Text(String(icon.dropFirst(6))).font(.system(size: size)).frame(width: size, height: size)
        } else if let icon = tab.customIcon, icon.hasPrefix("symbol:") {
            Image(systemName: String(icon.dropFirst(7))).font(.system(size: size * 0.85, weight: .medium))
                .frame(width: size, height: size)
        } else if LibraryPage.isLibrary(tab.url) || tab.url == DownloadsPresentation.tabURL {
            Image(systemName: tab.url == DownloadsPresentation.tabURL ? "arrow.down.circle" : "square.grid.2x2.fill")
                .font(.system(size: size * 0.75))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        } else if Welcome.isWelcome(tab.url) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else if let url = tab.url {
            FaviconView(url: url, size: size, isPrivate: tab.isPrivate)
        } else {
            Image(systemName: tab.isPrivate ? "eye.slash" : "globe")
                .font(.system(size: size * 0.8))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}

// MARK: - AppKit bridges

/// Reaches the hosting NSWindow, to set it up and hide the traffic lights with the sidebar.
struct WindowAccessor: NSViewRepresentable {
    let configure: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> Probe {
        let v = Probe()
        v.configure = configure
        return v
    }

    func updateNSView(_ v: Probe, context: Context) {
        v.configure = configure
        if let w = v.window { configure(w) }
    }

    final class Probe: NSView {
        var configure: (@MainActor (NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { configure?(window) }
        }
    }
}

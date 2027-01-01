import VxMarkup
import AppKit
import SwiftUI
import BrowserCore

// The capture editor: a window that opens with every capture, showing the picture with one row of tools above
// it. Markup is live straight away (drag to circle something). Copy, Save PNG and Save PDF finish the job and
// close the window; Trash throws the capture away; closing the window any other way saves it to Downloads as
// a PNG, so a capture is never lost by accident (`CaptureFate` in BrowserCore is that rule).

// MARK: - Tools

enum CaptureTool: String, CaseIterable, Identifiable {
    // In toolbar order. Ellipse is first and the one a new editor starts with, for circling things.
    case ellipse, arrow, rectangle, line, pen, text, select

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ellipse: "Ellipse"
        case .arrow: "Arrow"
        case .rectangle: "Rectangle"
        case .line: "Line"
        case .pen: "Pen"
        case .text: "Text"
        case .select: "Select and Move"
        }
    }

    var symbol: String {
        switch self {
        case .ellipse: "circle"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .line: "line.diagonal"
        case .pen: "scribble"
        case .text: "textformat"
        case .select: "cursorarrow"
        }
    }

    /// The key that picks the tool, pressed on its own.
    var key: Character {
        switch self {
        case .ellipse: "o"
        case .arrow: "a"
        case .rectangle: "r"
        case .line: "l"
        case .pen: "p"
        case .text: "t"
        case .select: "v"
        }
    }
}

/// The three line weights. Sizes are in points and are multiplied up to the picture's pixels (`markupUnit`).
enum CaptureStroke: String, CaseIterable, Identifiable {
    case thin, medium, thick

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var lineWidth: CGFloat { [.thin: 2, .medium: 4, .thick: 7][self] ?? 4 }
    var fontSize: CGFloat { [.thin: 14, .medium: 20, .thick: 30][self] ?? 20 }
}

// MARK: - Model

/// One open capture: the picture, its marks, the tool in hand, and what has been done with it.
@MainActor @Observable
final class CaptureEditorModel {
    let image: CGImage
    /// Pixels per point: 2 for a capture from a Retina display.
    let scale: CGFloat
    /// Pixels per point of markup (line widths, text sizes).
    let unit: CGFloat
    /// The page the capture is of, for the downloads list. Nil for a private tab.
    let sourceURL: URL?

    var document = AnnotationDocument()
    var tool = CaptureTool.ellipse
    var color = AnnotationColor.red
    var stroke = CaptureStroke.medium
    var selection: UUID?
    /// A short line in the toolbar when something went wrong ("Couldn't save").
    var message: String?
    private(set) var fate = CaptureFate.untouched

    @ObservationIgnored private weak var library: Library?
    @ObservationIgnored private weak var browser: Browser?
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored weak var canvas: AnnotationCanvasView?

    init(image: CGImage, scale: CGFloat, sourceURL: URL?, library: Library, browser: Browser?) {
        self.image = image
        self.scale = scale
        self.unit = CaptureGeometry.markupUnit(pixelWidth: image.width, scale: scale)
        self.sourceURL = sourceURL
        self.library = library
        self.browser = browser
    }

    var lineWidth: CGFloat { stroke.lineWidth * unit }
    var fontSize: CGFloat { stroke.fontSize * unit }
    /// The picture's size on screen at 100%.
    var pointSize: CGSize { CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale) }

    // MARK: Editing

    func undo() { canvas?.endTextEditing(); document.undo(); dropStaleSelection() }
    func redo() { canvas?.endTextEditing(); document.redo(); dropStaleSelection() }

    func deleteSelection() {
        guard let selection else { return }
        document.remove(selection)
        self.selection = nil
    }

    /// Picks a colour for what's drawn next, and recolours the selected mark if there is one.
    func use(_ color: AnnotationColor) {
        self.color = color
        guard var selected = document.annotation(selection) else { return }
        selected.color = color
        document.replace(selected)
    }

    /// Picks a weight for what's drawn next, and applies it to the selected mark if there is one.
    func use(_ stroke: CaptureStroke) {
        self.stroke = stroke
        guard var selected = document.annotation(selection) else { return }
        selected.lineWidth = lineWidth
        if case .text(let origin, let string, _, _) = selected.shape {
            selected.shape = .text(origin: origin, string: string, fontSize: fontSize,
                                   size: AnnotationRenderer.textSize(string, fontSize: fontSize))
        }
        document.replace(selected)
    }

    private func dropStaleSelection() {
        if document.annotation(selection) == nil { selection = nil }
    }

    // MARK: Ways out

    /// The picture with its marks, to the clipboard. Then the window closes.
    func copy() {
        canvas?.endTextEditing()
        guard let png = AnnotationRenderer.pngData(image, annotations: document.annotations, scale: scale) else {
            message = "Couldn't copy the capture"
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        if sourceURL == nil { pasteboard.setData(Data(), forType: .init("org.nspasteboard.TransientType")) }
        pasteboard.setData(png, forType: .png)
        // Some older apps only paste TIFF. Skipped for very large captures, where it would run to hundreds of megabytes.
        if image.width * image.height < 30_000_000, let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation(using: .lzw, factor: 0) {
            pasteboard.setData(tiff, forType: .tiff)
        }
        browser?.showToast("Copied the capture")
        finish(.exported)
    }

    func savePNG() {
        canvas?.endTextEditing()
        if writePNG() { finish(.exported) } else { message = "Couldn't save the capture" }
    }

    func savePDF() {
        canvas?.endTextEditing()
        guard let library, let pdf = AnnotationRenderer.pdfData(image, annotations: document.annotations, scale: scale),
              library.saveScreenshot(pdf, fileExtension: "pdf", sourceURL: sourceURL, in: browser) else {
            message = "Couldn't save the capture"
            return
        }
        finish(.exported)
    }

    /// Throws the capture away: the window closes and nothing is written.
    func trash() {
        canvas?.cancelTextEditing()
        finish(.trashed)
    }

    /// Done, Esc, ⌘W and the close button: the window closes, which saves the capture (`windowClosing`).
    func close() {
        window?.performClose(nil)
    }

    private func finish(_ fate: CaptureFate) {
        self.fate = fate
        window?.close()
    }

    /// The window is closing, or Ark is quitting with it open. An untouched capture is saved to Downloads
    /// as a PNG, once: quitting calls this and then the window closes and calls it again.
    func windowClosing() {
        canvas?.endTextEditing()
        if fate.close() == .saveToDownloads, sourceURL != nil { writePNG() }
    }

    @discardableResult
    private func writePNG() -> Bool {
        guard let library, let png = AnnotationRenderer.pngData(image, annotations: document.annotations, scale: scale) else { return false }
        return library.saveScreenshot(png, fileExtension: "png", sourceURL: sourceURL, in: browser)
    }
}

// MARK: - Windows

/// The open capture editors. Each capture gets its own window; several can be open at once.
@MainActor
final class CaptureEditors: NSObject, NSWindowDelegate {
    static let shared = CaptureEditors()

    private var open: [(window: NSWindow, model: CaptureEditorModel)] = []

    /// The toolbar row's height, and the narrowest the window can be with every button showing.
    static let barHeight: CGFloat = 50
    // The controls fold away as the window narrows (see `CaptureToolbar`), so it can be quite small.
    static let minimumSize = CGSize(width: 460, height: 360)

    func open(_ image: CGImage, scale: CGFloat, sourceURL: URL?, library: Library, browser: Browser?) {
        let model = CaptureEditorModel(image: image, scale: scale, sourceURL: sourceURL, library: library, browser: browser)
        let screen = browser?.nsWindow?.screen ?? NSScreen.main
        let room = screen?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        let fit = Self.fit(model.pointSize, into: CGSize(width: room.width * 0.86, height: room.height * 0.86 - Self.barHeight))

        let window = CaptureEditorWindow(contentRect: CGRect(origin: .zero, size: CGSize(width: fit.window.width, height: fit.window.height + Self.barHeight)),
                                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                         backing: .buffered, defer: false)
        window.model = model
        window.title = "Capture"
        // No bar across the top: the title bar is see-through and the controls float in its place, on the
        // same backdrop as the picture.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // The window takes the colour of the picture's top edge, so a page's own background carries on up
        // behind the controls and around the picture, and light or dark controls are chosen to suit it.
        if let edge = Self.topEdgeColor(of: image) {
            window.backgroundColor = edge.color
            window.appearance = NSAppearance(named: edge.isDark ? .darkAqua : .aqua)
        } else {
            window.backgroundColor = .underPageBackgroundColor
        }
        window.isReleasedWhenClosed = false
        window.contentMinSize = Self.minimumSize
        let content = NSHostingView(rootView: CaptureEditorView(model: model, initialZoom: fit.zoom))
        // The window's size is set here, from the picture; SwiftUI isn't to resize it to suit itself.
        content.sizingOptions = []
        window.contentView = content
        window.setContentSize(CGSize(width: fit.window.width, height: fit.window.height + Self.barHeight))
        window.delegate = self
        model.window = window
        // Over the browser window it came from, each new one a little down and right of the last.
        window.center()
        if let last = open.last?.window { window.setFrameTopLeftPoint(window.cascadeTopLeft(from: CGPoint(x: last.frame.minX, y: last.frame.maxY))) }
        open.append((window, model))
        window.makeKeyAndOrderFront(nil)
    }

    /// The colour along the top of a picture, a little in from the edge, and whether it's a dark one.
    static func topEdgeColor(of image: CGImage) -> (color: NSColor, isDark: Bool)? {
        guard image.width > 8, image.height > 8,
              let strip = image.cropping(to: CGRect(x: 4, y: 2, width: image.width - 8, height: 2)) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        // Drawn into one pixel, which averages the strip.
        context.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let r = CGFloat(pixel[0]) / 255, g = CGFloat(pixel[1]) / 255, b = CGFloat(pixel[2]) / 255
        return (NSColor(srgbRed: r, green: g, blue: b, alpha: 1), 0.2126 * r + 0.7152 * g + 0.0722 * b < 0.5)
    }

    /// How big to show a picture of `size` (points) in `room`: at full size if it fits; shrunk to fit if not;
    /// and a tall one (a full-page capture) only shrunk to fit the width, then scrolled.
    static func fit(_ size: CGSize, into room: CGSize) -> (zoom: CGFloat, window: CGSize) {
        guard size.width > 0, size.height > 0 else { return (1, minimumSize) }
        var zoom = min(1, room.width / size.width)
        let isTall = size.height * zoom > room.height * 2
        if !isTall { zoom = min(zoom, room.height / size.height) }
        return (zoom, CGSize(width: max(minimumSize.width, (size.width * zoom).rounded(.up)),
                             height: max(minimumSize.height - barHeight, min(room.height, (size.height * zoom).rounded(.up)))))
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let i = open.firstIndex(where: { $0.window === window }) else { return }
        open[i].model.windowClosing()
        open.remove(at: i)
    }

    /// Ark is quitting: every capture still open is saved as closing its window would have saved it.
    func saveOpenCaptures() {
        for entry in open { entry.model.windowClosing() }
    }
}

/// The editor's window. Its keys are handled here, ahead of the menu bar, whose ⌘Z, ⌘C and ⌘W belong to the
/// browser windows.
final class CaptureEditorWindow: NSWindow {
    weak var model: CaptureEditorModel?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let model, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command, key == "w" {
            model.close()
            return true
        }
        // While a text mark is being typed, ⌘Z, ⌘C and the rest are the text field's.
        if firstResponder is NSText { return super.performKeyEquivalent(with: event) }
        switch (flags, key) {
        case (.command, "z"): model.undo()
        case ([.command, .shift], "z"): model.redo()
        case (.command, "c"): model.copy()
        case (.command, "s"): model.savePNG()
        case (.command, "p"), ([.command, .shift], "s"): model.savePDF()
        case (.command, "="), (.command, "+"), ([.command, .shift], "="), ([.command, .shift], "+"): model.canvas?.zoom(by: 1.25)
        case (.command, "-"): model.canvas?.zoom(by: 0.8)
        case (.command, "0"): model.canvas?.zoom(to: 1)
        default:
            if flags == .command, event.keyCode == 51 {   // ⌘⌫
                model.trash()
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
        return true
    }

    /// Plain keys (tool letters, ⌫) when the picture doesn't have the keyboard, after a click in the toolbar say.
    override func keyDown(with event: NSEvent) {
        if let canvas = model?.canvas, canvas.handleKey(event) { return }
        super.keyDown(with: event)
    }

    /// Esc, when nothing in the window wanted it.
    override func cancelOperation(_ sender: Any?) { model?.close() }
}

// MARK: - Views

struct CaptureEditorView: View {
    let model: CaptureEditorModel
    let initialZoom: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            CaptureToolbar(model: model)
                .frame(height: CaptureEditors.barHeight)
            AnnotationCanvasHost(model: model, initialZoom: initialZoom,
                                 document: model.document, selection: model.selection, tool: model.tool)
        }
    }
}

/// The controls, floating over the top of the window where its title bar would be: tools, colour and
/// undo in one glass capsule on the left; the ways out as glass buttons on the right.
///
/// As the window narrows the row folds, least needed first. The spare tools go into a menu, then all
/// the tools do; after that Discard and Done go into a "more" menu, and last the save buttons
/// lose their names. Copy, PDF and PNG are always there and always one click.
private struct CaptureToolbar: View {
    @Bindable var model: CaptureEditorModel
    @State private var showsStyle = false

    private enum Tools { case all, few, menu }
    private enum Exits { case all, saves, icons }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(.all, .all)
            row(.few, .all)
            row(.menu, .all)
            row(.menu, .saves)
            row(.menu, .icons)
        }
        // The row sits under the close, minimise and zoom buttons, in line with them at the left.
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
    }

    private func row(_ tools: Tools, _ exits: Exits) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                toolButtons(tools)
                separator
                styleButton
                separator
                iconButton("arrow.uturn.backward", "Undo", shortcut: "⌘Z") { model.undo() }
                    .disabled(!model.document.canUndo)
                iconButton("arrow.uturn.forward", "Redo", shortcut: "⇧⌘Z") { model.redo() }
                    .disabled(!model.document.canRedo)
            }
            .padding(.horizontal, 8)
            .frame(height: 38)
            .glassEffect(.regular, in: .capsule)

            Spacer(minLength: 8)

            if let message = model.message {
                Text(message).font(.callout).foregroundStyle(.red).lineLimit(1)
            }

            HStack(spacing: 8) {
                if exits == .all {
                    Button { model.trash() } label: { Image(systemName: "trash") }
                        .chromeHint("Discard This Capture", shortcut: "⌘⌫")
                        .accessibilityLabel("Discard capture")
                }
                Group {
                    Button { model.copy() } label: { Label("Copy", systemImage: "doc.on.doc") }
                        .chromeHint("Copy the Picture and Close", shortcut: "⌘C")
                        .accessibilityLabel("Copy")
                    Button { model.savePDF() } label: { Label("PDF", systemImage: "doc.richtext") }
                        .chromeHint("Save to Downloads as a PDF and Close", shortcut: "⌘P")
                        .accessibilityLabel("Save as PDF")
                    Button { model.savePNG() } label: { Label("PNG", systemImage: "photo") }
                        .chromeHint("Save to Downloads as a PNG and Close", shortcut: "⌘S")
                        .accessibilityLabel("Save as PNG")
                }
                .labelStyle(exits == .icons ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(.titleAndIcon))
                if exits == .all {
                    Button("Done") { model.close() }
                        .buttonStyle(.glassProminent)
                        .chromeHint("Close", shortcut: "Esc")
                        .accessibilityHint("Closes the editor")
                } else {
                    Menu {
                        Button("Done", systemImage: "checkmark") { model.close() }
                        Divider()
                        Button("Discard This Capture", systemImage: "trash", role: .destructive) { model.trash() }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuIndicator(.hidden)
                    .chromeHint("More")
                    .accessibilityLabel("More")
                }
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .buttonBorderShape(.capsule)
            .fixedSize()
        }
    }

    private var separator: some View {
        Divider().frame(height: 18).padding(.horizontal, 4)
    }

    // MARK: Tools

    @ViewBuilder private func toolButtons(_ tools: Tools) -> some View {
        switch tools {
        case .all:
            ForEach(CaptureTool.allCases) { toolButton($0) }
        case .few:
            // The two used most, the one in hand if it's another, and the rest in a menu.
            let shown = [CaptureTool.ellipse, .arrow] + ([.ellipse, .arrow].contains(model.tool) ? [] : [model.tool])
            ForEach(shown) { toolButton($0) }
            toolMenu(CaptureTool.allCases.filter { !shown.contains($0) }) {
                Image(systemName: "ellipsis").frame(width: 28, height: 28).contentShape(.rect)
            }
            .chromeHint("More Tools")
            .accessibilityLabel("More tools")
        case .menu:
            toolMenu(CaptureTool.allCases) {
                HStack(spacing: 3) {
                    Image(systemName: model.tool.symbol)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(height: 28).padding(.horizontal, 6).contentShape(.rect)
            }
            .chromeHint("Tool: \(model.tool.title)")
            .accessibilityLabel("Tool")
            .accessibilityValue(model.tool.title)
        }
    }

    private func pick(_ tool: CaptureTool) {
        model.tool = tool
        if tool != .select { model.selection = nil }
    }

    private func toolButton(_ tool: CaptureTool) -> some View {
        Button { pick(tool) } label: {
            Image(systemName: tool.symbol)
                .frame(width: 28, height: 28)
                .background(model.tool == tool ? AnyShapeStyle(.tint.opacity(0.22)) : AnyShapeStyle(.clear), in: .circle)
                .foregroundStyle(model.tool == tool ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .chromeHint(tool.title, shortcut: String(tool.key).uppercased())
        .accessibilityLabel(tool.title)
        .accessibilityAddTraits(model.tool == tool ? .isSelected : [])
    }

    private func toolMenu<L: View>(_ tools: [CaptureTool], @ViewBuilder label: () -> L) -> some View {
        Menu {
            ForEach(tools) { tool in
                Toggle(isOn: Binding(get: { model.tool == tool }, set: { if $0 { pick(tool) } })) {
                    Label(tool.title, systemImage: tool.symbol)
                }
            }
        } label: {
            label()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func iconButton(_ symbol: String, _ name: String, shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 28, height: 28).contentShape(.rect) }
            .buttonStyle(.plain)
            .chromeHint(name, shortcut: shortcut)
            .accessibilityLabel(name)
    }

    // MARK: Colour and line

    private func swatch(_ color: AnnotationColor) -> Color { Color(red: color.red, green: color.green, blue: color.blue) }

    /// One button showing the colour in hand; the colours and line weights are in its popover.
    private var styleButton: some View {
        Button { showsStyle.toggle() } label: {
            Circle()
                .fill(swatch(model.color))
                .frame(width: 18, height: 18)
                .overlay(Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 0.5))
                .frame(width: 28, height: 28)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .chromeHint("Colour and Line")
        .accessibilityLabel("Colour and line")
        .popover(isPresented: $showsStyle, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    ForEach(AnnotationColor.palette, id: \.color) { entry in
                        Button { model.use(entry.color) } label: {
                            Circle()
                                .fill(swatch(entry.color))
                                .frame(width: 22, height: 22)
                                .overlay(Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 0.5))
                                .padding(3)
                                .overlay(Circle().strokeBorder(.tint, lineWidth: model.color == entry.color ? 2 : 0))
                                .contentShape(.circle)
                        }
                        .buttonStyle(.plain)
                        .chromeHint(entry.name)
                        .accessibilityLabel(entry.name)
                        .accessibilityAddTraits(model.color == entry.color ? .isSelected : [])
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Colour")
                HStack(spacing: 6) {
                    ForEach(CaptureStroke.allCases) { stroke in
                        Button { model.use(stroke) } label: {
                            Capsule()
                                .fill(model.stroke == stroke ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                                .frame(width: 30, height: max(1.5, stroke.lineWidth))
                                .frame(maxWidth: .infinity, minHeight: 28)
                                .background(model.stroke == stroke ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.quaternary), in: .capsule)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .chromeHint("\(stroke.title) Line")
                        .accessibilityLabel("\(stroke.title) line")
                        .accessibilityAddTraits(model.stroke == stroke ? .isSelected : [])
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Line weight")
            }
            .padding(14)
        }
    }
}

/// Lets one expression choose between label styles.
private struct AnyLabelStyle: LabelStyle {
    private let make: (Configuration) -> AnyView
    init<S: LabelStyle>(_ style: S) { make = { c in AnyView(Label { c.title } icon: { c.icon }.labelStyle(style)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

import VxMarkup
import AppKit
import SwiftUI
import BrowserCore

/// The capture editor's picture, in a scroll view that zooms (pinch, or ⌘+ and ⌘-) and scrolls tall captures.
/// `document`, `selection` and `tool` are passed only so SwiftUI calls `updateNSView` when they change.
struct AnnotationCanvasHost: NSViewRepresentable {
    let model: CaptureEditorModel
    let initialZoom: CGFloat
    let document: AnnotationDocument
    let selection: UUID?
    let tool: CaptureTool

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.contentView = CenteringClipView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        // The window's own colour shows around the picture (see `CaptureEditors.open`).
        scroll.drawsBackground = false
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.05
        scroll.maxMagnification = 8
        let canvas = AnnotationCanvasView(model: model)
        scroll.documentView = canvas
        scroll.magnification = initialZoom
        model.canvas = canvas
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let canvas = scroll.documentView as? AnnotationCanvasView else { return }
        canvas.needsDisplay = true
        canvas.window?.invalidateCursorRects(for: canvas)
    }
}

/// Keeps a picture smaller than the window in the middle of it, instead of in the corner.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let document = documentView else { return rect }
        if rect.width > document.frame.width { rect.origin.x = (document.frame.width - rect.width) / 2 }
        if rect.height > document.frame.height { rect.origin.y = (document.frame.height - rect.height) / 2 }
        return rect
    }
}

/// Draws the capture with its marks and turns the mouse into marks: drag to draw with the tool in hand; with
/// the Select tool, click a mark to select it and drag to move it. The marks themselves live in the model's
/// `AnnotationDocument`; this view only holds what's in the middle of being drawn, moved or typed.
///
/// The view is the picture's size in points. Marks are stored in the picture's pixels, so mouse positions are
/// multiplied by `model.scale` on the way in and drawing is scaled down by it on the way out.
final class AnnotationCanvasView: NSView, NSTextFieldDelegate {
    private let model: CaptureEditorModel

    private enum Drag {
        /// A new mark being dragged out from `start`.
        case drawing(Annotation, start: CGPoint)
        /// An existing mark being moved; `from` is where the mouse went down.
        case moving(Annotation, from: CGPoint, by: CGVector)
    }
    private var drag: Drag?

    /// The field a text mark is typed into, the mark it's rewording (nil for a new one), and where the text goes.
    private var textField: NSTextField?
    private var editing: Annotation?
    private var textOrigin = CGPoint.zero

    init(model: CaptureEditorModel) {
        self.model = model
        super.init(frame: CGRect(origin: .zero, size: model.pointSize))
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Capture. Drag to draw on it with the chosen tool.")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Keys (tool letters, ⌫, Esc) work from the moment the window opens.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.textField == nil else { return }
            self.window?.makeFirstResponder(self)
        }
    }

    override func resetCursorRects() {
        let cursor: NSCursor = switch model.tool {
        case .select: .arrow
        case .text: .iBeam
        default: .crosshair
        }
        addCursorRect(visibleRect, cursor: cursor)
    }

    // MARK: Zoom

    private var magnification: CGFloat { enclosingScrollView?.magnification ?? 1 }

    func zoom(by factor: CGFloat) { zoom(to: magnification * factor) }

    func zoom(to value: CGFloat) {
        guard let scroll = enclosingScrollView else { return }
        let clamped = min(max(value, scroll.minMagnification), scroll.maxMagnification)
        scroll.setMagnification(clamped, centeredAt: CGPoint(x: visibleRect.midX, y: visibleRect.midY))
    }

    // MARK: Drawing

    /// The marks as they should look right now: the one being moved where it's been dragged to, the one being
    /// reworded left out (its text field is showing instead), and the one being drawn on top.
    private var shownAnnotations: [Annotation] {
        var shown = model.document.annotations.filter { $0.id != editing?.id }
        switch drag {
        case .moving(let annotation, _, let by):
            if let i = shown.firstIndex(where: { $0.id == annotation.id }) { shown[i] = annotation.moved(by: by) }
        case .drawing(let draft, _):
            shown.append(draft)
        case nil:
            break
        }
        return shown
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let shown = shownAnnotations
        context.saveGState()
        // From the view's points to the picture's pixels, which is what the renderer and the marks use.
        context.scaleBy(x: 1 / model.scale, y: 1 / model.scale)
        AnnotationRenderer.draw(model.image, annotations: shown, in: context)
        if let selected = shown.first(where: { $0.id == model.selection }) {
            // A dashed box round the selected mark, the same thickness on screen at any zoom.
            let onePoint = model.scale / magnification
            let box = selected.bounds.insetBy(dx: -4 * onePoint, dy: -4 * onePoint)
            context.setLineWidth(1.5 * onePoint)
            context.setStrokeColor(NSColor.white.cgColor)
            context.stroke(box)
            context.setStrokeColor(NSColor.controlAccentColor.cgColor)
            context.setLineDash(phase: 0, lengths: [5 * onePoint, 4 * onePoint])
            context.stroke(box)
        }
        context.restoreGState()
    }

    // MARK: Mouse

    private func picturePoint(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x * model.scale, y: p.y * model.scale)
    }

    /// How near a click must be to a line to count as on it: a few points on screen, in picture pixels.
    private var hitTolerance: CGFloat { 5 * model.scale / magnification }

    override func mouseDown(with event: NSEvent) {
        // A click away from text being typed just finishes the text.
        if textField != nil {
            endTextEditing()
            return
        }
        window?.makeFirstResponder(self)
        let point = picturePoint(event)
        let hit = model.document.annotation(at: point, tolerance: hitTolerance)
        switch model.tool {
        case .select:
            model.selection = hit?.id
            guard let hit else { break }
            if event.clickCount == 2, case .text = hit.shape {
                beginText(rewording: hit)
            } else {
                drag = .moving(hit, from: point, by: .zero)
            }
        case .text:
            model.selection = nil
            if let hit, case .text = hit.shape { beginText(rewording: hit) } else { beginText(at: point) }
        default:
            model.selection = nil
            drag = .drawing(draft(from: point, to: point, shift: false, extending: nil), start: point)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let point = picturePoint(event)
        switch drag {
        case .drawing(let current, let start):
            drag = .drawing(draft(from: start, to: point, shift: event.modifierFlags.contains(.shift), extending: current), start: start)
        case .moving(let annotation, let from, _):
            drag = .moving(annotation, from: from, by: CGVector(dx: point.x - from.x, dy: point.y - from.y))
        case nil:
            return
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            drag = nil
            needsDisplay = true
        }
        switch drag {
        case .drawing(let draft, _):
            // A click without a drag draws nothing.
            let smallest = 3 * model.scale / magnification
            let box = draft.bounds.insetBy(dx: draft.lineWidth / 2, dy: draft.lineWidth / 2)
            if max(box.width, box.height) >= smallest { model.document.add(draft) }
        case .moving(let annotation, _, let by):
            if by != .zero { model.document.replace(annotation.moved(by: by)) }
        case nil:
            break
        }
    }

    /// The mark a drag from `start` to `end` makes with the tool in hand. Shift keeps lines to the compass
    /// points and boxes square. The pen adds `end` to the stroke so far (`current`).
    private func draft(from start: CGPoint, to end: CGPoint, shift: Bool, extending current: Annotation?) -> Annotation {
        let shape: Annotation.Shape
        switch model.tool {
        case .arrow: shape = .arrow(from: start, to: shift ? AnnotationGeometry.snappedToCompass(from: start, to: end) : end)
        case .line: shape = .line(from: start, to: shift ? AnnotationGeometry.snappedToCompass(from: start, to: end) : end)
        case .rectangle: shape = .rectangle(AnnotationGeometry.box(from: start, to: end, square: shift))
        case .pen:
            var points = [start]
            if let current, case .pen(let soFar) = current.shape { points = soFar }
            if let last = points.last, hypot(end.x - last.x, end.y - last.y) >= 0.5 * model.scale { points.append(end) }
            shape = .pen(points)
        default: shape = .ellipse(AnnotationGeometry.box(from: start, to: end, square: shift))
        }
        return Annotation(id: current?.id ?? UUID(), shape: shape, color: model.color, lineWidth: model.lineWidth)
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        if !handleKey(event) { super.keyDown(with: event) }
    }

    /// The editor's plain keys: a letter picks a tool, ⌫ deletes the selected mark, Esc closes the window.
    func handleKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        switch event.keyCode {
        case 51, 117:   // ⌫ and ⌦
            model.deleteSelection()
            return true
        case 53:        // Esc
            model.close()
            return true
        default:
            break
        }
        guard let key = event.charactersIgnoringModifiers?.lowercased().first,
              let tool = CaptureTool.allCases.first(where: { $0.key == key }) else { return false }
        model.tool = tool
        if tool != .select { model.selection = nil }
        return true
    }

    // MARK: Text

    private func beginText(at point: CGPoint) {
        // The click lands on the middle of the line of text, not its top.
        let height = AnnotationRenderer.textSize("Ag", fontSize: model.fontSize).height
        showTextField(origin: CGPoint(x: point.x, y: point.y - height / 2), string: "", fontSize: model.fontSize, color: model.color)
    }

    private func beginText(rewording annotation: Annotation) {
        guard case .text(let origin, let string, let fontSize, _) = annotation.shape else { return }
        editing = annotation
        model.selection = nil
        showTextField(origin: origin, string: string, fontSize: fontSize, color: annotation.color)
    }

    private func showTextField(origin: CGPoint, string: String, fontSize: CGFloat, color: AnnotationColor) {
        textOrigin = origin
        let field = NSTextField(string: string)
        field.font = AnnotationRenderer.font(size: fontSize / model.scale) as NSFont
        field.textColor = NSColor(cgColor: AnnotationRenderer.cgColor(color))
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel("Text for the capture")
        // The field draws its text 2 points in from its edge; shifting it left by that keeps the letters
        // where they'll be drawn once the text is a mark.
        let x = origin.x / model.scale - 2, y = origin.y / model.scale
        let height = AnnotationRenderer.textSize("Ag", fontSize: fontSize).height / model.scale + 4
        field.frame = CGRect(x: x, y: y, width: max(80, bounds.maxX - x - 4), height: height)
        addSubview(field)
        textField = field
        window?.makeFirstResponder(field)
        needsDisplay = true
    }

    /// Finishes typing: the words become a mark (or replace the one being reworded; emptied, they delete it).
    func endTextEditing() { finishText(keeping: true) }

    /// Esc while typing: the words are dropped and a mark being reworded stays as it was.
    func cancelTextEditing() { finishText(keeping: false) }

    private func finishText(keeping: Bool) {
        // Taking the field away ends its editing, which calls back in here: clearing it first makes that a no-op.
        guard let field = textField else { return }
        textField = nil
        let string = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let was = editing
        editing = nil
        field.removeFromSuperview()
        window?.makeFirstResponder(self)
        needsDisplay = true
        guard keeping else { return }
        if var annotation = was, case .text(let origin, _, let fontSize, _) = annotation.shape {
            if string.isEmpty {
                model.document.remove(annotation.id)
            } else {
                annotation.shape = .text(origin: origin, string: string, fontSize: fontSize,
                                         size: AnnotationRenderer.textSize(string, fontSize: fontSize))
                model.document.replace(annotation)
            }
        } else if !string.isEmpty {
            let fontSize = model.fontSize
            model.document.add(Annotation(shape: .text(origin: textOrigin, string: string, fontSize: fontSize,
                                                       size: AnnotationRenderer.textSize(string, fontSize: fontSize)),
                                          color: model.color, lineWidth: model.lineWidth))
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) { endTextEditing() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        cancelTextEditing()
        return true
    }
}

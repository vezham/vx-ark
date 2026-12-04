import Foundation
import CoreGraphics

// Markup on a capture: the arrows, circles and words drawn over a screenshot before it's saved.
// Everything here is in the picture's own pixels, with the origin at its top left and y running down.
// The marks stay as shapes in a list until the picture is exported, so they can be moved, deleted and undone.

/// A markup colour, as red, green and blue from 0 to 1.
public struct AnnotationColor: Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// From a hex number such as 0xFF3B30.
    public init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    public static let red = AnnotationColor(hex: 0xFF3B30)
    public static let orange = AnnotationColor(hex: 0xFF9500)
    public static let yellow = AnnotationColor(hex: 0xFFCC00)
    public static let green = AnnotationColor(hex: 0x34C759)
    public static let blue = AnnotationColor(hex: 0x007AFF)
    public static let black = AnnotationColor(hex: 0x000000)
    public static let white = AnnotationColor(hex: 0xFFFFFF)

    /// The colours offered in the editor, with the names VoiceOver reads. Red comes first and is the default.
    public static let palette: [(name: String, color: AnnotationColor)] = [
        ("Red", .red), ("Orange", .orange), ("Yellow", .yellow), ("Green", .green),
        ("Blue", .blue), ("Black", .black), ("White", .white),
    ]
}

/// One mark on a capture.
public struct Annotation: Identifiable, Equatable, Sendable {
    public enum Shape: Equatable, Sendable {
        case arrow(from: CGPoint, to: CGPoint)
        case line(from: CGPoint, to: CGPoint)
        case rectangle(CGRect)
        case ellipse(CGRect)
        /// A freehand stroke through these points.
        case pen([CGPoint])
        /// A line of text. `origin` is its top left corner; `size` is how much room it takes when drawn at
        /// `fontSize`, measured by whoever made it (measuring text needs a font, which this package doesn't have).
        case text(origin: CGPoint, string: String, fontSize: CGFloat, size: CGSize)
    }

    public let id: UUID
    public var shape: Shape
    public var color: AnnotationColor
    /// Stroke width in picture pixels. Text ignores it.
    public var lineWidth: CGFloat

    public init(id: UUID = UUID(), shape: Shape, color: AnnotationColor = .red, lineWidth: CGFloat) {
        self.id = id
        self.shape = shape
        self.color = color
        self.lineWidth = lineWidth
    }

    /// The smallest rectangle around everything the mark draws, stroke width and arrowhead included.
    public var bounds: CGRect {
        let half = lineWidth / 2
        switch shape {
        case .arrow(let from, let to):
            let head = ArrowGeometry.head(from: from, to: to, lineWidth: lineWidth)
            return AnnotationGeometry.box(around: [from, to, head.left, head.right]).insetBy(dx: -half, dy: -half)
        case .line(let from, let to):
            return AnnotationGeometry.box(around: [from, to]).insetBy(dx: -half, dy: -half)
        case .rectangle(let rect), .ellipse(let rect):
            return rect.standardized.insetBy(dx: -half, dy: -half)
        case .pen(let points):
            return AnnotationGeometry.box(around: points).insetBy(dx: -half, dy: -half)
        case .text(let origin, _, _, let size):
            return CGRect(origin: origin, size: size)
        }
    }

    /// Whether a click at `point` lands on the mark. Outlines are hit on the line itself, not the empty
    /// middle, so a circle drawn round something doesn't stop you selecting what's inside it.
    /// `tolerance` is how far off the line still counts, in picture pixels.
    public func contains(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        let reach = lineWidth / 2 + tolerance
        switch shape {
        case .arrow(let from, let to):
            if AnnotationGeometry.distance(from: point, toSegment: from, to) <= reach { return true }
            let head = ArrowGeometry.head(from: from, to: to, lineWidth: lineWidth)
            return AnnotationGeometry.triangle(head.tip, head.left, head.right, contains: point)
        case .line(let from, let to):
            return AnnotationGeometry.distance(from: point, toSegment: from, to) <= reach
        case .rectangle(let rect):
            let r = rect.standardized
            return r.insetBy(dx: -reach, dy: -reach).contains(point)
                && !(r.width > reach * 2 && r.height > reach * 2 && r.insetBy(dx: reach, dy: reach).contains(point))
        case .ellipse(let rect):
            return AnnotationGeometry.isOnEllipse(point, rect: rect.standardized, reach: reach)
        case .pen(let points):
            guard let first = points.first else { return false }
            if points.count == 1 { return hypot(point.x - first.x, point.y - first.y) <= reach }
            return zip(points, points.dropFirst()).contains { AnnotationGeometry.distance(from: point, toSegment: $0, $1) <= reach }
        case .text(let origin, _, _, let size):
            return CGRect(origin: origin, size: size).insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    /// The same mark, moved.
    public func moved(by d: CGVector) -> Annotation {
        func shift(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + d.dx, y: p.y + d.dy) }
        var copy = self
        switch shape {
        case .arrow(let from, let to): copy.shape = .arrow(from: shift(from), to: shift(to))
        case .line(let from, let to): copy.shape = .line(from: shift(from), to: shift(to))
        case .rectangle(let rect): copy.shape = .rectangle(rect.offsetBy(dx: d.dx, dy: d.dy))
        case .ellipse(let rect): copy.shape = .ellipse(rect.offsetBy(dx: d.dx, dy: d.dy))
        case .pen(let points): copy.shape = .pen(points.map(shift))
        case .text(let origin, let string, let fontSize, let size):
            copy.shape = .text(origin: shift(origin), string: string, fontSize: fontSize, size: size)
        }
        return copy
    }
}

/// The filled triangle at the end of an arrow.
public enum ArrowGeometry {
    public struct Head: Equatable, Sendable {
        /// The point of the arrow: where it was dragged to.
        public var tip: CGPoint
        public var left: CGPoint
        public var right: CGPoint
        /// Where the shaft should stop, at the middle of the head's base, so its square end doesn't
        /// poke out past the point.
        public var shaftEnd: CGPoint
    }

    /// The head for an arrow from `from` to `to`. It grows with the line width, and shrinks on a short
    /// arrow so it's never longer than most of the arrow itself.
    public static func head(from: CGPoint, to: CGPoint, lineWidth: CGFloat) -> Head {
        let dx = to.x - from.x, dy = to.y - from.y
        let length = hypot(dx, dy)
        guard length > 0 else { return Head(tip: to, left: to, right: to, shaftEnd: to) }
        let ux = dx / length, uy = dy / length
        let headLength = min(max(lineWidth * 4, 10), length * 0.7)
        let halfWidth = headLength * 0.55
        let base = CGPoint(x: to.x - ux * headLength, y: to.y - uy * headLength)
        // (-uy, ux) is the direction at right angles to the arrow.
        return Head(tip: to,
                    left: CGPoint(x: base.x - uy * halfWidth, y: base.y + ux * halfWidth),
                    right: CGPoint(x: base.x + uy * halfWidth, y: base.y - ux * halfWidth),
                    shaftEnd: base)
    }
}

/// Small pieces of geometry the marks share.
public enum AnnotationGeometry {
    public static func box(around points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// How far `p` is from the nearest point on the line from `a` to `b`.
    public static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    public static func triangle(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, contains p: CGPoint) -> Bool {
        func side(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat { (p.x - b.x) * (a.y - b.y) - (a.x - b.x) * (p.y - b.y) }
        let d1 = side(p, a, b), d2 = side(p, b, c), d3 = side(p, c, a)
        let hasNegative = d1 < 0 || d2 < 0 || d3 < 0
        let hasPositive = d1 > 0 || d2 > 0 || d3 > 0
        return !(hasNegative && hasPositive)
    }

    /// Whether `point` is within `reach` of the outline of the ellipse inside `rect`: inside the ellipse
    /// grown by `reach`, and not inside the one shrunk by it.
    public static func isOnEllipse(_ point: CGPoint, rect: CGRect, reach: CGFloat) -> Bool {
        func inside(_ r: CGRect) -> Bool {
            guard r.width > 0, r.height > 0 else { return false }
            let x = (point.x - r.midX) / (r.width / 2), y = (point.y - r.midY) / (r.height / 2)
            return x * x + y * y <= 1
        }
        guard inside(rect.insetBy(dx: -reach, dy: -reach)) else { return false }
        let inner = rect.insetBy(dx: reach, dy: reach)
        // A shape too small to have a middle is all outline.
        if inner.isNull || inner.width <= 0 || inner.height <= 0 { return true }
        return !inside(inner)
    }

    /// Where a drag from `start` ends when Shift is held: on the nearest of the eight compass directions.
    public static func snappedToCompass(from start: CGPoint, to end: CGPoint) -> CGPoint {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return end }
        let step = CGFloat.pi / 4
        let angle = (atan2(dy, dx) / step).rounded() * step
        return CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
    }

    /// The box a drag from `start` to `end` draws; a square when `square` is true (Shift held).
    public static func box(from start: CGPoint, to end: CGPoint, square: Bool) -> CGRect {
        var w = end.x - start.x, h = end.y - start.y
        if square {
            let side = max(abs(w), abs(h))
            w = w < 0 ? -side : side
            h = h < 0 ? -side : side
        }
        return CGRect(x: min(start.x, start.x + w), y: min(start.y, start.y + h), width: abs(w), height: abs(h))
    }
}

/// The marks on one capture, in drawing order (later ones on top), with undo and redo.
/// Every change goes through here, so undo steps back through the list of shapes, never through pixels.
public struct AnnotationDocument: Equatable, Sendable {
    public private(set) var annotations: [Annotation] = []
    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []

    public init() {}

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var isEmpty: Bool { annotations.isEmpty }

    public mutating func add(_ annotation: Annotation) {
        change { $0.append(annotation) }
    }

    public mutating func remove(_ id: UUID) {
        guard annotations.contains(where: { $0.id == id }) else { return }
        change { $0.removeAll { $0.id == id } }
    }

    /// Swaps in a changed copy of a mark (moved, recoloured, reworded), found by its id. One undo step.
    public mutating func replace(_ annotation: Annotation) {
        guard let i = annotations.firstIndex(where: { $0.id == annotation.id }), annotations[i] != annotation else { return }
        change { $0[i] = annotation }
    }

    public mutating func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(annotations)
        annotations = previous
    }

    public mutating func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(annotations)
        annotations = next
    }

    /// The mark on top at `point`, if any.
    public func annotation(at point: CGPoint, tolerance: CGFloat) -> Annotation? {
        annotations.last { $0.contains(point, tolerance: tolerance) }
    }

    public func annotation(_ id: UUID?) -> Annotation? {
        guard let id else { return nil }
        return annotations.first { $0.id == id }
    }

    private mutating func change(_ body: (inout [Annotation]) -> Void) {
        undoStack.append(annotations)
        redoStack = []
        body(&annotations)
    }
}

/// What becomes of a capture when its editor window goes away. The rule: a capture is never lost by
/// accident. Closing the window (the close button, ⌘W, Esc, Done, or quitting Browsa) saves it to
/// Downloads as a PNG, unless it has already gone somewhere (copied, saved) or was thrown away on purpose.
public enum CaptureFate: Equatable, Sendable {
    /// Open in the editor; nothing has been done with it yet.
    case untouched
    /// Copied, or saved as a PNG or PDF (including the save that closing does).
    case exported
    /// Thrown away with the Trash button. Nothing is written.
    case trashed

    public enum CloseAction: Equatable, Sendable {
        case saveToDownloads
        case nothing
    }

    /// What to do as the window closes.
    public var onClose: CloseAction { self == .untouched ? .saveToDownloads : .nothing }

    /// Decides what closing does and records it, so a second close (the window closing during quit,
    /// after quit already saved) does nothing.
    public mutating func close() -> CloseAction {
        let action = onClose
        if action == .saveToDownloads { self = .exported }
        return action
    }
}

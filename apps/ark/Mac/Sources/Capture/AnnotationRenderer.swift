import AppKit
import CoreText
import BrowserCore

/// Draws a capture and its markup. The editor's canvas and every export (PNG, PDF, the clipboard, sharing) all
/// draw through `draw`, so what's saved is what was on screen.
///
/// `draw` expects a context whose units are the picture's pixels with the origin at the top left and y running
/// down, which is how the marks are stored. Each caller sets that up for its own kind of context first.
enum AnnotationRenderer {
    static func draw(_ image: CGImage, annotations: [Annotation], in context: CGContext) {
        let size = CGSize(width: image.width, height: image.height)
        context.saveGState()
        context.clip(to: CGRect(origin: .zero, size: size))
        // Core Graphics draws pictures the other way up from these coordinates, so turn it over.
        context.saveGState()
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        context.restoreGState()
        for annotation in annotations { draw(annotation, in: context) }
        context.restoreGState()
    }

    static func draw(_ annotation: Annotation, in context: CGContext) {
        let color = cgColor(annotation.color)
        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineWidth(annotation.lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        switch annotation.shape {
        case .line(let from, let to):
            context.move(to: from)
            context.addLine(to: to)
            context.strokePath()
        case .arrow(let from, let to):
            let head = ArrowGeometry.head(from: from, to: to, lineWidth: annotation.lineWidth)
            // The shaft stops at the head's base with a flat end, so nothing blunts the point.
            context.setLineCap(.butt)
            context.move(to: from)
            context.addLine(to: head.shaftEnd)
            context.strokePath()
            context.move(to: head.tip)
            context.addLine(to: head.left)
            context.addLine(to: head.right)
            context.closePath()
            context.fillPath()
        case .rectangle(let rect):
            context.setLineJoin(.miter)
            context.stroke(rect.standardized)
        case .ellipse(let rect):
            context.strokeEllipse(in: rect.standardized)
        case .pen(let points):
            guard let first = points.first else { return }
            if points.count == 1 {
                let r = annotation.lineWidth / 2
                context.fillEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2))
                return
            }
            context.move(to: first)
            for p in points.dropFirst() { context.addLine(to: p) }
            context.strokePath()
        case .text(let origin, let string, let fontSize, _):
            let line = textLine(string, fontSize: fontSize, color: color)
            var ascent: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, nil, nil)
            // Text, like pictures, is drawn y-up; this turns just the letters the right way round.
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = CGPoint(x: origin.x, y: origin.y + ascent)
            CTLineDraw(line, context)
        }
    }

    // MARK: Text

    /// The font markup text is drawn in: the system's bold. The editor's text field uses the same one.
    static func font(size: CGFloat) -> CTFont {
        CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
    }

    /// How much room a line of text takes at `fontSize`. Stored with the mark, for selecting and moving it.
    static func textSize(_ string: String, fontSize: CGFloat) -> CGSize {
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(textLine(string, fontSize: fontSize, color: nil), &ascent, &descent, nil)
        return CGSize(width: ceil(width), height: ceil(ascent + descent))
    }

    private static func textLine(_ string: String, fontSize: CGFloat, color: CGColor?) -> CTLine {
        var attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font(size: fontSize)]
        if let color { attributes[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = color }
        return CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
    }

    static func cgColor(_ color: AnnotationColor) -> CGColor {
        CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
    }

    // MARK: Export

    /// The capture with its markup drawn in, at the picture's full pixel size.
    static func flattened(_ image: CGImage, annotations: [Annotation]) -> CGImage? {
        if annotations.isEmpty { return image }
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(image.height))
        context.scaleBy(x: 1, y: -1)
        draw(image, annotations: annotations, in: context)
        return context.makeImage()
    }

    /// `scale` is pixels per point, written into the file so it opens at the size it was on screen.
    static func pngData(_ image: CGImage, annotations: [Annotation], scale: CGFloat) -> Data? {
        guard let flat = flattened(image, annotations: annotations) else { return nil }
        let rep = NSBitmapImageRep(cgImage: flat)
        rep.size = NSSize(width: CGFloat(flat.width) / scale, height: CGFloat(flat.height) / scale)
        return rep.representation(using: .png, properties: [:])
    }

    /// A one-page PDF the size the capture was on screen (pixels divided by `scale`), holding the picture at
    /// full resolution with the markup over it as real shapes and text, which stay sharp at any zoom.
    static func pdfData(_ image: CGImage, annotations: [Annotation], scale: CGFloat) -> Data? {
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &page, nil) else { return nil }
        context.beginPDFPage(nil)
        context.translateBy(x: 0, y: page.height)
        context.scaleBy(x: 1 / scale, y: -1 / scale)
        draw(image, annotations: annotations, in: context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}

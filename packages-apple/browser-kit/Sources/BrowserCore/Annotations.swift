import Foundation
import CoreGraphics
import VxMarkup

public typealias AnnotationColor = VxMarkup.AnnotationColor
public typealias Annotation = VxMarkup.Annotation
public typealias ArrowGeometry = VxMarkup.ArrowGeometry
public typealias AnnotationGeometry = VxMarkup.AnnotationGeometry
public typealias AnnotationDocument = VxMarkup.AnnotationDocument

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

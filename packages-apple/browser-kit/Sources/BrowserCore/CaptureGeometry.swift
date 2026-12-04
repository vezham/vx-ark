import Foundation
import CoreGraphics

/// Layout and export naming shared by the capture editor.
public enum CaptureGeometry {
    /// How many picture pixels one "point" of markup is. Line widths and text sizes are multiplied by this,
    /// so an arrow looks the same weight on a Retina capture as on a plain one, and stays visible on a very
    /// wide picture that's shown shrunk to fit.
    public static func markupUnit(pixelWidth: Int, scale: CGFloat) -> CGFloat {
        max(1, scale, CGFloat(pixelWidth) / 1000)
    }

    // MARK: File names

    /// "Ark Screenshot 2026-12-03 at 14.05.09.png", or with " 2", " 3"… before the extension when
    /// `isTaken` says that name is in use.
    public static func filename(at date: Date, fileExtension: String, timeZone: TimeZone = .current,
                                isTaken: (String) -> Bool = { _ in false }) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ n: Int?) -> String { String(format: "%02d", n ?? 0) }
        let stamp = "\(c.year ?? 0)-\(two(c.month))-\(two(c.day)) at \(two(c.hour)).\(two(c.minute)).\(two(c.second))"
        var name = "Ark Screenshot \(stamp).\(fileExtension)"
        var n = 2
        while isTaken(name) {
            name = "Ark Screenshot \(stamp) \(n).\(fileExtension)"
            n += 1
        }
        return name
    }
}

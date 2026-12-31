import OSLog
import SwiftUI
import VxUI

struct PostureReader<Content: View>: View {
    private static var logger: Logger { Logger(subsystem: "app.vezham.ark", category: "posture") }
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ViewBuilder var content: (Posture) -> Content

    private var preferred: Posture? {
        #if DEBUG
        if let forced = UITestSupport.forcedUnfolded { return forced ? .unfolded : .folded }
        #endif
        return nil
    }

    var body: some View {
        VxPostureReader(preferred: preferred) { posture in
            content(posture)
                .onChange(of: posture) { old, new in
                    let detail = "posture \(old) -> \(new), size class: \(String(describing: sizeClass))"
                    Self.logger.notice("\(detail, privacy: .public)")
                }
        }
    }
}

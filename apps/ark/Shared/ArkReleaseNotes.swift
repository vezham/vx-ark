import SwiftUI
import VxAbout

private let history = VxReleaseHistory()

#if os(macOS)
struct ArkReleaseNotes: View {
    let viewAll: () -> Void

    var body: some View {
        VxReleaseNotes(history: history, viewAll: viewAll)
    }
}
#endif

struct ArkReleaseHistoryPage: View {
    var body: some View {
        VxReleaseHistoryPage(history: history)
    }
}

import SwiftUI
import VxAbout

private let history = VxReleaseHistory()
private let heading = "What’s New in Ark"

#if os(macOS)
struct ArkReleaseNotes: View {
    let viewAll: () -> Void

    var body: some View {
        VxReleaseNotes(title: heading, history: history, viewAll: viewAll)
    }
}
#endif

struct ArkReleaseHistoryPage: View {
    var body: some View {
        VxReleaseHistoryPage(title: heading, history: history)
    }
}

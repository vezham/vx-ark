import VxWorkspace
import SwiftUI
import BrowserCore

struct MobileSplitView<Page: View>: View {
    @Environment(BrowserState.self) private var browser
    let split: TabSplitPair
    let members: [BrowserTab]
    @ViewBuilder var page: (BrowserTab) -> Page

    var body: some View {
        WorkspaceMobileSplit(members: members, shares: split.shares, selectedID: browser.currentTab?.id,
                             title: { $0.displayTitle }, select: { browser.focusSplitPane($0) },
                             resized: { split.resizedShares(after: $0, by: $1) },
                             resize: updateSplit, page: page)
    }

    private func updateSplit(after index: Int, by delta: Double) {
        browser.currentSpace.resizeSplit(after: index, by: delta)
        browser.scheduleSave()
    }
}

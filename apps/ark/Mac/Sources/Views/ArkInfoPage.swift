import SwiftUI

/// Native pages available from About, including when no browser window is open.
enum ArkInfoPage: String, View {
    case releaseNotes = "whats-new"
    case credits

    init?(_ address: URL?) {
        guard address?.scheme?.lowercased() == "ark", let host = address?.host()?.lowercased() else { return nil }
        self.init(rawValue: host)
    }

    var url: URL { URL(string: "ark://\(rawValue)")! }

    var title: String {
        switch self {
        case .releaseNotes: "What’s New"
        case .credits: "Credits"
        }
    }

    var body: some View {
        switch self {
        case .releaseNotes: ArkReleaseHistoryPage()
        case .credits: ArkCreditsPage()
        }
    }
}

extension Library {
    func showInfoPage(_ page: ArkInfoPage) {
        if let browser = activeWindow {
            browser.openInfoTab(page)
            browser.nsWindow?.makeKeyAndOrderFront(nil)
        } else {
            openWindow(.info(page))
            requestFirstWindowIfNeeded()
        }
    }
}

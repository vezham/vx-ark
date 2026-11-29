import BrowserCore
import SwiftUI

struct WebpageHandoff: ViewModifier {
    static let preference = "ark.webpageHandoff"
    @AppStorage(Self.preference) private var enabled = false

    let tab: BrowserTab?
    let space: BrowserCore.Space

    private struct Page: Equatable {
        let url: URL
        let title: String
    }

    static func accepts(_ url: URL) -> Bool {
        ["https", "http"].contains(url.scheme?.lowercased()) && url.host?.isEmpty == false
            && url.user == nil && url.password == nil
    }

    static func offeredURL(enabled: Bool, tab: BrowserTab?, space: BrowserCore.Space) -> URL? {
        guard enabled, !space.isPrivate, !space.isSyncLocalOnly, space.websiteProfileID == nil,
              let tab, !tab.isPrivate, tab.websiteSessionProfileID == nil,
              let url = tab.url, Self.accepts(url) else { return nil }
        return url
    }

    private var page: Page? {
        guard let url = Self.offeredURL(enabled: enabled, tab: tab, space: space), let tab else { return nil }
        return Page(url: url, title: tab.title)
    }

    func body(content: Content) -> some View {
        content.userActivity(NSUserActivityTypeBrowsingWeb, element: page) { page, activity in
            activity.webpageURL = page.url
            activity.title = page.title
            activity.isEligibleForHandoff = true
            activity.isEligibleForSearch = false
            activity.isEligibleForPublicIndexing = false
        }
    }
}

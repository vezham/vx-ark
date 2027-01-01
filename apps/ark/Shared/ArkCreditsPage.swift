import SwiftUI
import VxAbout

struct ArkCreditsPage: View {
    private typealias Notice = VxCreditsView.Notice

    var body: some View {
        #if os(macOS)
        let introduction = "Ark uses WebKit to display web pages and Sparkle for software updates."
        #else
        let introduction = "Ark uses WebKit to display web pages."
        #endif
        VxCreditsView(introduction: introduction, notices: Self.notices)
    }

    // Reuse Ark's published notices and the licences already shipped in the Swift packages.
    private static let notices = VxLicenseNotices.discover(
        names: ["emoji": "Unicode Emoji", "dark-pages": "Dark Pages", "autoconsent": "Autoconsent"])
}

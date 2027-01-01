import SwiftUI
import VxAbout
import WebKit

struct AboutArk: View {
    static let product = VxAppName("Ark")
    @State private var showingNotes = false
    #if os(macOS)
    static let windowID = "about-ark"
    @Environment(Library.self) private var library
    @Environment(\.dismissWindow) private var dismissWindow
    #else
    @State private var showingCredits = false
    #endif

    var body: some View {
        VxAboutView(appName: Self.product.short, icon: Self.icon, badge: Self.badge, detail: Self.engine,
                    repository: URL(string: "https://github.com/vezham/vx-ark"),
                    whatsNew: { showingNotes = true }, credits: showCredits)
            #if os(macOS)
            .environment(\.openURL, OpenURLAction { url in
                if let browser = library.activeWindow {
                    browser.newTab(url: url, source: .link)
                    browser.nsWindow?.makeKeyAndOrderFront(nil)
                } else {
                    library.openExternal(url, inLinkWindow: false)
                }
                return .handled
            })
            .background {
                Button("Close About Ark", role: .cancel) { dismissWindow(id: Self.windowID) }
                    .keyboardShortcut(.cancelAction)
                    .hidden()
            }
            .sheet(isPresented: $showingNotes) { ArkReleaseNotes { library.showInfoPage(.releaseNotes) } }
            #else
            .navigationTitle(Self.product.aboutTitle)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $showingNotes) { ArkReleaseHistoryPage() }
            .navigationDestination(isPresented: $showingCredits) { ArkCreditsPage() }
            #endif
    }

    static var icon: Image? {
        #if os(iOS)
        // CFBundleIconFiles only supplies the light compatibility PNG.
        Image(.aboutAppIcon)
        #else
        nil
        #endif
    }

    private func showCredits() {
        #if os(macOS)
        library.showInfoPage(.credits)
        #else
        showingCredits = true
        #endif
    }

    #if DEBUG
    private static let badge = "Dev"
    #else
    private static let badge: String? = nil
    #endif

    // Some Mac builds load Ark's bundled WebKit instead of the system framework.
    private static let engine: String = {
        let webKit = Bundle(for: WKWebView.self)
        let number = webKit.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            ?? webKit.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return number.map { "WebKit \($0)" } ?? "WebKit"
    }()
}

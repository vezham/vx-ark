import AppKit
import SwiftUI
import WebKit

@objc(ArkResourceTimingController)
final class ResourceTimingController: NSViewController {
    override func loadView() {
        guard let page = representedObject as? WKWebView else {
            view = NSTextField(labelWithString: "Open a webpage in Ark first.")
            return
        }
        view = NSHostingView(rootView: ResourceTimingReport(page: page))
        preferredContentSize = NSSize(width: 560, height: 460)
    }
}

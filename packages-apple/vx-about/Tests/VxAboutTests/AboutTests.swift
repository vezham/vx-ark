import SwiftUI
import Testing
@testable import VxAbout

@Test func handlesMissingVersionMetadata() {
    #expect(VxAppVersion(version: "2.1", build: "15").display == "2.1 (15)")
    #expect(VxAppVersion(version: "2.1", build: nil).display == "2.1")
    #expect(VxAppVersion(version: "", build: "").display == "Unknown")
    #expect(VxAppVersion(version: nil, build: "3").display == "Unknown (3)")
}

@MainActor
@Test func reportsOnlySuppliedAppDetails() {
    let version = VxAppVersion(version: "2.1", build: "15")
    let plain = version.report(appName: "Notes", badge: nil, detail: nil)
    #expect(plain.hasPrefix("Notes Version 2.1 (15)\n"))
    #expect(plain.components(separatedBy: "\n").count == 3)
    #expect(plain.contains("\nArchitecture: "))
    let beta = version.report(appName: "Notes", badge: "Beta", detail: "Engine 11")
    #expect(beta.hasPrefix("Notes Beta Version 2.1 (15)\nEngine 11\n"))
    let dev = VxAppVersion(version: "2.1", build: "15", displayName: "Vezham Notes Dev")
    #expect(dev.report(appName: "Notes", badge: "Dev", detail: nil).hasPrefix("Vezham Notes Dev Version"))
}

#if os(macOS)
@MainActor
@Test func appIconFitsTabAndWelcomeSizes() throws {
    // Exercise the AppKit view in a host. ImageRenderer skips native controls.
    func imageView(in view: NSView) -> NSImageView? {
        if let image = view as? NSImageView { return image }
        for subview in view.subviews {
            if let image = imageView(in: subview) { return image }
        }
        return nil
    }

    for side in [15, 32, 64, 96] as [CGFloat] {
        let host = NSHostingView(rootView: VxAppIcon().frame(width: side, height: side))
        let size = CGSize(width: side, height: side)
        host.setFrameSize(size)
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize == size)
        let icon = try #require(imageView(in: host))
        #expect(icon.bounds.size == size)
        #expect(icon.image != nil)
    }
}

@MainActor
@Test func layoutsFitWithOptionalActions() throws {
    let icon = Image(systemName: "note.text")
    let basic = VxAboutView(appName: "Notes", icon: icon)
    let full = VxAboutView(appName: "Notes", icon: icon, badge: "Dev", detail: "Engine 11",
                           repository: URL(string: "https://github.com/vezham"), whatsNew: {}, credits: {})
    for scheme in [ColorScheme.light, .dark] {
        let simple = try #require(ImageRenderer(content: basic.environment(\.colorScheme, scheme)).cgImage)
        let expanded = try #require(ImageRenderer(content: full.environment(\.colorScheme, scheme)).cgImage)
        #expect(simple.width == expanded.width)
        #expect(simple.height > 0)
        #expect(expanded.height > simple.height)
    }
}
#endif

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

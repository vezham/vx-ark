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
    private static let notices: [Notice] = {
        var entries: [Notice] = []
        if let url = Bundle.main.url(forResource: "THIRD-PARTY-NOTICES", withExtension: "md"),
           let markdown = try? String(contentsOf: url, encoding: .utf8) {
            for section in markdown.components(separatedBy: "\n## ").dropFirst() {
                let parts = section.split(separator: "\n", maxSplits: 1)
                if parts.count == 2 {
                    entries.append(Notice(title: String(parts[0]), text: parts[1].trimmingCharacters(in: .whitespacesAndNewlines)))
                }
            }
        }
        let names = ["emoji": "Unicode Emoji", "dark-pages": "Dark Pages", "autoconsent": "Autoconsent"]
        let packages = Bundle.main.urls(forResourcesWithExtension: "bundle", subdirectory: nil) ?? []
        for bundle in [Bundle.main] + packages.compactMap(Bundle.init(url:)) {
            for url in bundle.urls(forResourcesWithExtension: "txt", subdirectory: nil) ?? [] {
                let filename = url.lastPathComponent
                let suffix = "-LICENSE.txt"
                guard filename.hasSuffix(suffix), let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                let key = String(filename.dropLast(suffix.count))
                entries.append(Notice(title: names[key] ?? key, text: text))
            }
        }
        return entries.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }()
}

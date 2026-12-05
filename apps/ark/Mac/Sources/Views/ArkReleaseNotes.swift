import SwiftUI

enum ArkReleaseHistory {
    static let url = URL(string: "ark://whats-new")!

    static func matches(_ address: URL?) -> Bool {
        address?.scheme?.lowercased() == "ark" && address?.host()?.lowercased() == "whats-new"
    }

    struct Release: Identifiable {
        let title: String
        let body: String
        var id: String { title }
    }

    static let releases: [Release] = {
        guard let file = Bundle.main.url(forResource: "whats-new", withExtension: "md"),
              let markdown = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return markdown.components(separatedBy: "\n## ").dropFirst().compactMap { section in
            guard let newline = section.firstIndex(of: "\n") else { return nil }
            return Release(title: String(section[..<newline]),
                           body: section[newline...].trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }()
}

private struct ReleaseList: View {
    let releases: ArraySlice<ArkReleaseHistory.Release>

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if releases.isEmpty { Text("Release notes are unavailable in this build.") }
                ForEach(releases) { release in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(release.title).font(.headline).accessibilityAddTraits(.isHeader)
                        Text(.init(release.body))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
    }
}

struct ArkReleaseNotes: View {
    @Environment(\.dismiss) private var dismiss
    let viewAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("What’s New in Ark").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ReleaseList(releases: ArkReleaseHistory.releases.prefix(5))
            Divider()
            Button("View all releases") {
                dismiss()
                viewAll()
            }
        }
        .padding(20)
        .frame(minWidth: 550, minHeight: 450)
    }
}

struct ArkReleaseHistoryPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("What’s New in Ark").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            ReleaseList(releases: ArkReleaseHistory.releases[...])
        }
        .padding(24)
        .frame(maxWidth: 800)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

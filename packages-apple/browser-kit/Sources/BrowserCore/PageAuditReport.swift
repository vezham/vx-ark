import SwiftUI
import WebKit

struct PageAudit: Identifiable {
    let id = UUID()
    let page: WKWebView
}

/// A snapshot of the current main document. No page content is sent to the catalog.
struct PageAuditReport: View {
    let audit: PageAudit
    @Environment(\.dismiss) private var dismiss
    @State private var result: [String: Int]?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Page audit").font(.headline)
                Spacer()
                Button("Done") { dismiss() }
            }
            if let result {
                LabeledContent("Page title", value: result["title"] == 1 ? "Present" : "Missing")
                LabeledContent("Document language", value: result["language"] == 1 ? "Present" : "Missing")
                LabeledContent("Meta description", value: result["description"] == 1 ? "Present" : "Missing")
                LabeledContent("Images missing alt attributes", value: String(result["images"] ?? 0))
                if let load = result["load"], load > 0 {
                    LabeledContent("Navigation load time", value: "\(load) ms")
                }
            } else if failed {
                Text("The page could not be inspected.")
            } else {
                ProgressView()
            }
        }
        .padding()
        .frame(minWidth: 280)
        .task {
            do {
                let value = try await audit.page.callAsyncJavaScript("""
                    const navigation = performance.getEntriesByType('navigation')[0];
                    return {
                        title: Number(Boolean(document.title.trim())),
                        language: Number(Boolean(document.documentElement.lang.trim())),
                        description: Number(Boolean(document.querySelector('meta[name="description" i]')?.content.trim())),
                        images: document.querySelectorAll('img:not([alt])').length,
                        load: Math.round(navigation?.loadEventEnd || 0)
                    };
                    """, arguments: [:], in: nil, contentWorld: WKContentWorld.world(name: "ark.page-audit"))
                result = value as? [String: Int]
                failed = result == nil
            } catch {
                failed = true
            }
        }
    }
}

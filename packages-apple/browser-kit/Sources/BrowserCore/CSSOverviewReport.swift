import SwiftUI
import WebKit

struct CSSOverviewReport: View {
    let page: WKWebView
    @Environment(\.dismiss) private var dismiss
    @State private var report: DeveloperCSSOverview.Report?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("CSS overview").font(.headline)
                Spacer()
                Button("Done") { dismiss() }
            }
            if let report {
                List {
                    LabeledContent("Elements", value: String(report.summary.elements))
                    if report.summary.truncated { Text("Styles sampled for the first 4,000 elements.") }
                    LabeledContent("Style rules", value: String(report.summary.styleRules))
                    LabeledContent("Distinct colors", value: String(report.colors.unique))
                    Section("Fonts") {
                        ForEach(report.fonts) { font in LabeledContent(font.family, value: String(font.count)) }
                    }
                    Section("Media queries") {
                        ForEach(report.media) { query in LabeledContent(query.text, value: String(query.count)) }
                    }
                    Section("Potential contrast issues") {
                        ForEach(report.contrast) { issue in
                            LabeledContent("\(issue.text.hex) on \(issue.background.hex)", value: String(format: "%.2f:1", issue.ratio))
                        }
                    }
                    Section("Unused declarations") {
                        ForEach(report.unused) { group in LabeledContent(group.reason, value: String(group.count)) }
                    }
                }
            } else if let message { Text(message) } else { ProgressView() }
        }
        .padding()
        .frame(minWidth: 280, minHeight: 320)
        .task {
            do {
                guard let url = Bundle.module.url(forResource: "css-overview", withExtension: "js") else {
                    throw CocoaError(.fileNoSuchFile)
                }
                let script = try String(contentsOf: url, encoding: .utf8)
                let value = try await page.evaluateJavaScript(script, in: nil, in: WKContentWorld.world(name: "ark.css-overview"))
                guard let data = value as? [String: Any] else { throw URLError(.cannotDecodeContentData) }
                report = DeveloperCSSOverview.report(data)
            } catch { message = error.localizedDescription }
        }
    }
}

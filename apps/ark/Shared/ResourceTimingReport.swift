import SwiftUI
import WebKit

/// WebKit's local resource timing buffer, captured only when this tool is opened.
struct ResourceTimingReport: View {
    let page: WKWebView
    @State private var rows: [Timing] = []
    @State private var message = "Reading resource timings…"
    @State private var revision = 0

    private struct Timing: Decodable, Identifiable {
        let id: Int
        let name: String
        let kind: String
        let duration: Double
        let bytes: Int
    }

    var body: some View {
        VStack {
            HStack {
                Text("Resource timing").font(.headline)
                Spacer()
                Button("Refresh") { revision += 1 }
            }
            if rows.isEmpty {
                Text(message).foregroundStyle(.secondary)
            } else {
                List(rows) { row in
                    VStack(alignment: .leading) {
                        Text(row.name).lineLimit(2)
                        Text("\(row.kind) · \(row.duration.formatted(.number.precision(.fractionLength(0)))) ms · \(row.bytes) transferred bytes")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding()
        .frame(minWidth: 280, minHeight: 260)
        .task(id: revision) {
            do {
                let value = try await page.callAsyncJavaScript("""
                    const entries = performance.getEntriesByType('resource').slice(-800);
                    return JSON.stringify(entries.map((entry, id) => {
                        const url = new URL(entry.name, document.baseURI);
                        const name = /^(https?:)$/.test(url.protocol) ? url.host + url.pathname : url.protocol;
                        return {id, name, kind: entry.initiatorType || 'other',
                            duration: entry.duration, bytes: entry.transferSize || 0};
                    }));
                    """, arguments: [:], in: nil, contentWorld: WKContentWorld.world(name: "ark.resource-timing"))
                guard let json = value as? String else { throw URLError(.cannotParseResponse) }
                let result = try JSONDecoder().decode([Timing].self, from: Data(json.utf8))
                try Task.checkCancellation()
                rows = result.sorted { $0.duration > $1.duration }
                message = "WebKit has no resource timing entries for this page."
            } catch {
                guard !Task.isCancelled else { return }
                rows = []
                message = error.localizedDescription
            }
        }
    }
}

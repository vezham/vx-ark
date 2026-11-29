import SwiftUI
import QuickLook
import BrowserCore

/// Downloads list. Finished files open in Quick Look (the same viewer Files uses) and can be
/// shared or dragged out. Everything also lives in Files > On My iPhone > Ark > Downloads.
struct DownloadsView: View {
    @Environment(BrowserState.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @State private var preview: URL?

    @State private var query = ""

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = browser.downloads.items.filter {
            term.isEmpty || $0.filename.localizedCaseInsensitiveContains(term)
                || $0.sourceURL?.host()?.localizedCaseInsensitiveContains(term) == true
        }
        NavigationStack {
            Group {
                if browser.downloads.items.isEmpty {
                    ContentUnavailableView("No downloads", systemImage: "arrow.down.circle",
                                           description: Text("Files you download appear here and in the Files app."))
                } else if visible.isEmpty {
                    ContentUnavailableView.search(text: term)
                } else {
                    List {
                        ForEach(visible) { item in row(item) }
                            .onDelete { idx in
                                idx.map { visible[$0] }.forEach(browser.downloads.remove)
                            }
                    }
                }
            }
            .searchable(text: $query, prompt: "Find a download")
            .navigationTitle("Downloads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .quickLookPreview($preview)
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ item: DownloadManager.Item) -> some View {
        Button {
            preview = item.availableFile
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon(for: item))
                    .font(.title3)
                    .foregroundStyle(item.state == .finished ? Color.accentColor : .secondary)
                    .frame(width: 28)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.filename).lineLimit(1)
                    switch item.state {
                    case .running:
                        ProgressView(value: item.progress).progressViewStyle(.linear)
                    case .finished:
                        if let host = item.sourceURL?.host() {
                            Text(host).font(.caption).foregroundStyle(.secondary)
                        }
                    case .failed(let msg):
                        Text(msg).font(.caption).foregroundStyle(.red).lineLimit(2)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let url = item.availableFile { ShareLink(item: url) }
            if item.state == .finished {
                Button("Delete", systemImage: "trash", role: .destructive) { browser.downloads.remove(item) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func icon(for item: DownloadManager.Item) -> String {
        switch item.state {
        case .running: "arrow.down.circle"
        case .finished: "doc.fill"
        case .failed: "exclamationmark.circle"
        }
    }
}

private extension DownloadManager.Item {
    var availableFile: URL? {
        guard state == .finished, let url = fileURL, url.isFileURL,
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }
}

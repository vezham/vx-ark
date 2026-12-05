import SwiftUI
import BrowserCore

/// Keep the publisher credential in this sheet's memory. Only titles and web URLs leave Ark.
struct HostedCollectionSheet: View {
    let collectionID: UUID
    let archive: SpaceLinkArchive
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ark.collectionServiceOrigin") private var origin = ""
    @State private var credential = ""
    @State private var readerURL: URL?
    @State private var busy = false
    @State private var message = ""

    private struct Link: Encodable { let title: String; let url: URL }
    private struct Collection: Encodable { let name: String; let links: [Link] }
    private struct Receipt: Decodable { let token: String }

    private var service: URL? {
        guard let url = URL(string: origin), let host = url.host,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              ["", "/"].contains(url.path),
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
        else { return nil }
        return url
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Share “\(archive.name)”").font(.headline)
            Text("Anyone with the link can read the titles and URLs of the \(archive.pinned.count + archive.today.count) links in this snapshot.")
            TextField("Collection service URL", text: $origin)
            SecureField("Publisher key", text: $credential)
            if let readerURL {
                HStack {
                    Text(readerURL.absoluteString).textSelection(.enabled).lineLimit(2)
                    ShareLink(item: readerURL)
                }
            }
            if !message.isEmpty { Text(message).font(.callout) }
            HStack {
                Button("Publish Snapshot") { perform("PUT") }
                    .disabled(archive.pinned.isEmpty && archive.today.isEmpty)
                Button("Find Link") { perform("GET") }
                Button("Revoke Link", role: .destructive) { perform("DELETE") }
                    .disabled(readerURL == nil)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .disabled(busy)
        }
        .disabled(busy)
        .onChange(of: origin) { readerURL = nil; message = ""; credential = "" }
        .padding(20).frame(width: 480)
    }

    private func perform(_ method: String) {
        guard let service, !credential.isEmpty else {
            message = "Enter the HTTPS service URL and publisher key. Local QA can use HTTP on localhost."
            return
        }
        busy = true
        message = ""
        Task { @MainActor in
            defer { busy = false }
            let session = URLSession(configuration: .ephemeral, delegate: CollectionRedirectPolicy(), delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            var request = URLRequest(url: service.appending(path: "v1/collections/\(collectionID.uuidString)"))
            request.httpMethod = method
            request.timeoutInterval = 15
            request.setValue("Bearer " + credential, forHTTPHeaderField: "Authorization")
            do {
                if method == "PUT" {
                    let links = (archive.pinned + archive.today).map { Link(title: $0.title, url: $0.url) }
                    request.httpBody = try JSONEncoder().encode(Collection(name: archive.name, links: links))
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                }
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode
                if status == 404 { readerURL = nil; message = "This collection has no published link."; return }
                if status == 401 { message = "The service rejected the publisher key."; return }
                guard status == 200 || (method == "DELETE" && status == 204) else {
                    message = "The service returned HTTP \(status ?? 0)."; return
                }
                if method == "DELETE" { readerURL = nil; message = "Link revoked."; return }
                let token = try JSONDecoder().decode(Receipt.self, from: data).token
                guard token.wholeMatch(of: #/[A-Za-z0-9_-]{32}/#) != nil else { throw URLError(.badServerResponse) }
                readerURL = service.appending(path: "c/\(token)")
            } catch { message = error.localizedDescription }
        }
    }
}

private final class CollectionRedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

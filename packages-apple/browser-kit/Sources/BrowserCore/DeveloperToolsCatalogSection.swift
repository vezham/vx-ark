import Foundation
import SwiftUI
import WebKit

/// Lists the developer tools published for Ark. Catalog entries are display metadata.
public struct DeveloperToolsCatalogSection: View {
    private struct Catalog: Decodable {
        let devtools: [Offer]
    }

    private struct Offer: Decodable, Identifiable {
        let id: String
        let name: String
        let summary: String
        let display: String
        #if os(macOS)
        let macPackage: MacDeveloperTool.Package?
        #endif
    }

    #if os(macOS)
    @State private var installedIDs = MacDeveloperTool.installedIDs
    #endif
    @State private var offers: [Offer] = []
    @State private var loading = false
    @State private var message: String?

    private let currentPage: @MainActor () -> WKWebView?
    @State private var cssAudit: PageAudit?
    @State private var audit: PageAudit?

    public init(currentPage: @escaping @MainActor () -> WKWebView?) {
        self.currentPage = currentPage
    }


    private var feed: URL? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "ArkDeveloperToolsFeedURL") as? String,
              let url = URL(string: raw), url.scheme == "https", let host = url.host,
              !host.lowercased().hasSuffix(".invalid") else { return nil }
        return url
    }

    public var body: some View {
        Section("Developer Tools") {
            Button("Audit current webpage") {
                if let page = currentPage() { audit = PageAudit(page: page) }
            }
            .disabled(!["http", "https"].contains(currentPage()?.url?.scheme?.lowercased() ?? ""))
            .sheet(item: $audit) { audit in PageAuditReport(audit: audit) }
            Button("Capture CSS overview") {
                if let page = currentPage() { cssAudit = PageAudit(page: page) }
            }
            .disabled(!["http", "https"].contains(currentPage()?.url?.scheme?.lowercased() ?? ""))
            .sheet(item: $cssAudit) { audit in CSSOverviewReport(page: audit.page) }
            if let feed {
                Button(loading ? "Checking catalog…" : "Check developer tools catalog") {
                    Task { await refresh(feed) }
                }
                .disabled(loading)
                ForEach(offers) { offer in
                    VStack(alignment: .leading) {
                        Text("\(offer.name) · \(offer.display)")
                        Text(offer.summary).foregroundStyle(.secondary)
                        #if os(macOS)
                        if let package = offer.macPackage, MacDeveloperTool.validID(offer.id) {
                            Button("Install \(offer.name)") {
                                Task { await install(package, offer: offer, feed: feed) }
                            }
                            .disabled(loading)
                        }
                        #endif
                    }
                }

            } else {
                Text("The developer tools catalog has not been published yet.").foregroundStyle(.secondary)
            }
            #if os(macOS)
            ForEach(installedIDs, id: \.self) { id in
                Button("Open " + (offers.first { $0.id == id }?.name ?? id)) {
                    guard let page = currentPage() else { return }
                    do { try MacDeveloperTool.open(id, page: page) }
                    catch { message = error.localizedDescription }
                }
                .disabled(currentPage() == nil)
            }
            #endif
            if let message { Text(message).foregroundStyle(.secondary) }
        }
    }

    #if os(macOS)
    @MainActor private func install(_ package: MacDeveloperTool.Package, offer: Offer, feed: URL) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            try await MacDeveloperTool.install(package, id: offer.id, feed: feed)
            installedIDs = MacDeveloperTool.installedIDs
            message = "\(offer.name) installed."
        } catch {
            message = error.localizedDescription
        }
    }
    #endif

    @MainActor private func refresh(_ url: URL) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url?.scheme == "https" else { throw URLError(.badServerResponse) }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 256 * 1024 else { throw URLError(.dataLengthExceedsMaximum) }
                data.append(byte)
            }
            let entries = try JSONDecoder().decode(Catalog.self, from: data).devtools
            guard entries.count <= 100, Set(entries.map(\.id)).count == entries.count,
                  entries.allSatisfy({ !$0.id.isEmpty && !$0.name.isEmpty }) else { throw URLError(.cannotParseResponse) }
            offers = entries
            message = entries.isEmpty ? "No tools have been published yet." : nil
        } catch {
            message = "Couldn’t refresh the developer tools catalog. \(error.localizedDescription)"
        }
    }
}

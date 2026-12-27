import SwiftUI
import VxShare

public struct CollectionSnapshot: Identifiable {
    public let id: UUID
    public let archive: SpaceLinkArchive

    public init(id: UUID, archive: SpaceLinkArchive) {
        self.id = id
        self.archive = archive
    }
}

private func store() throws -> CloudSnapshots {
    guard let container = BrowserCloudBridge.containerIdentifier else { throw ShareError.unavailable }
    return CloudSnapshots(container: container, product: "ark")
}

private func failureMessage(_ error: Error) -> String {
    if BrowserCloudBridge.containerIdentifier == nil { return "Link sharing requires an iCloud-enabled build of Ark." }
    if let error = error as? ShareError { return error.localizedDescription }
    if let error = error as? SpaceLinkArchive.InvalidArchive { return error.localizedDescription }
    return "Couldn’t reach the collection in iCloud. Check your connection and try again."
}

private struct SnapshotPreview: View {
    let archive: SpaceLinkArchive
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: archive.name).font(.title2.bold()).lineLimit(2)
            Text("\(archive.pinned.count) pinned · \(archive.today.count) open · \(archive.pinFolders?.count ?? 0) folders")
                .foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    let links = archive.pinned + archive.today
                    ForEach(links.indices, id: \.self) { index in
                        let link = links[index]
                        VStack(alignment: .leading) {
                            Text(verbatim: link.title).lineLimit(1)
                            Text(verbatim: link.url.absoluteString).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 60, maxHeight: 180)
        }
    }
}

public struct CollectionLinkSheet: View {
    private let collection: CollectionSnapshot
    @Environment(\.dismiss) private var dismiss
    @State private var reader: URL?
    @State private var missingKeyID: String?
    @State private var working = false
    @State private var loaded = false
    @State private var confirming = false
    @State private var message = ""

    public init(_ collection: CollectionSnapshot) { self.collection = collection }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Share as Link", systemImage: "link").font(.headline)
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            SnapshotPreview(archive: collection.archive)
            Text("Anyone with the link can read this snapshot, including full URLs and query strings. Changes stay private until you update the link.")
                .font(.callout).foregroundStyle(.secondary)
            if !message.isEmpty { Text(message).font(.callout) }
            if let reader {
                HStack {
                    ShareLink(item: reader) { Label("Share", systemImage: "square.and.arrow.up") }
                    Button("Copy Link") {
                        #if os(macOS)
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(reader.absoluteString, forType: .string)
                        #else
                        UIPasteboard.general.url = reader
                        #endif
                        message = "Link copied."
                    }
                    Spacer()
                    Button("Revoke", role: .destructive) { confirming = true }
                }
            }
            if loaded {
                Button(reader == nil ? "Create Link" : "Update Link") { Task { await perform(.publish) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(collection.archive.pinned.isEmpty && collection.archive.today.isEmpty)
            } else if !working {
                HStack {
                    Button("Try Again") { Task { await perform(.find) } }
                    if missingKeyID != nil {
                        Spacer()
                        Button("Revoke", role: .destructive) { confirming = true }
                    }
                }
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 460)
        #endif
        .disabled(working)
        .interactiveDismissDisabled(working)
        .task { await perform(.find) }
        .confirmationDialog("Revoke this link?", isPresented: $confirming) {
            Button("Revoke Link", role: .destructive) { Task { await perform(.revoke) } }
        } message: { Text("Saved copies will remain available to their recipients.") }
    }

    private enum Operation { case find, publish, revoke }
    private func perform(_ operation: Operation) async {
        guard !working else { return }
        working = true
        defer { working = false }
        message = ""
        do {
            let cloud = try store()
            switch operation {
            case .find: reader = try await cloud.find(collection.id)
            case .publish:
                let bytes = try collection.archive.sharedData()
                reader = try await cloud.publish(bytes, object: collection.id, replacing: reader)
                message = "Link ready."
            case .revoke:
                if let reader {
                    try await cloud.revoke(collection.id, expected: reader)
                } else if let missingKeyID {
                    try await cloud.revoke(collection.id, expectedID: missingKeyID)
                } else { return }
                self.reader = nil
                message = "Link revoked."
            }
            missingKeyID = nil
            loaded = true
        } catch {
            if case ShareError.keyUnavailable(let id) = error { missingKeyID = id }
            else { missingKeyID = nil }
            reader = nil
            loaded = false
            message = failureMessage(error)
        }
    }
}

public struct CollectionImportSheet: View {
    @State private var link = ""
    @State private var archive: SpaceLinkArchive?
    @State private var message = ""
    @State private var working = false
    @Environment(\.dismiss) private var dismiss
    private let close: (() -> Void)?
    private let accept: (SpaceLinkArchive) -> Void

    public init(close: (() -> Void)? = nil, accept: @escaping (SpaceLinkArchive) -> Void) {
        self.close = close
        self.accept = accept
    }

    private func finish() {
        if let close { close() } else { dismiss() }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import Shared Link").font(.headline)
            SecureField("Paste a go.vezham.app/ark/ link", text: $link)
                .textFieldStyle(.roundedBorder)
                .onChange(of: link) { _, _ in archive = nil; message = "" }
            if let archive { SnapshotPreview(archive: archive) }
            if !message.isEmpty { Text(message).font(.callout) }
            HStack {
                Button("Cancel") { finish() }.keyboardShortcut(.cancelAction)
                Spacer()
                if working { ProgressView().controlSize(.small) }
                if let archive {
                    Button("Import as New Space") { finish(); accept(archive) }.buttonStyle(.borderedProminent)
                } else {
                    Button("Preview") {
                        let value = link.trimmingCharacters(in: .whitespacesAndNewlines)
                        working = true
                        Task {
                            defer { working = false }
                            do {
                                let data = try await store().read(value)
                                archive = try SpaceLinkArchive(sharedData: data)
                                message = ""
                            } catch { message = failureMessage(error) }
                        }
                    }.disabled(link.isEmpty)
                }
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 460)
        #endif
        .disabled(working)
    }
}

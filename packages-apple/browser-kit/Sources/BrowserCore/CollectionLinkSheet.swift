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
    public init(_ collection: CollectionSnapshot) { self.collection = collection }

    public var body: some View {
        SnapshotLinkSheet(objectID: collection.id,
                          canPublish: !collection.archive.pinned.isEmpty || !collection.archive.today.isEmpty,
                          disclosure: "Anyone with the link can read this snapshot, including full URLs and query strings. Changes stay private until you update the link.",
                          store: store, data: { try collection.archive.sharedData() }, failureMessage: failureMessage) {
            SnapshotPreview(archive: collection.archive)
        }
    }
}

public struct CollectionImportSheet: View {
    private let close: (() -> Void)?
    private let accept: (SpaceLinkArchive) -> Void

    public init(close: (() -> Void)? = nil, accept: @escaping (SpaceLinkArchive) -> Void) {
        self.close = close
        self.accept = accept
    }

    public var body: some View {
        SnapshotImportSheet(prompt: "Paste a go.vezham.app/ark/ link", button: "Import as New Space", close: close,
                            fetch: { value in
            let data = try await store().read(value)
            return try SpaceLinkArchive(sharedData: data)
        }, failureMessage: failureMessage, accept: accept) { archive in
            SnapshotPreview(archive: archive)
        }
    }
}

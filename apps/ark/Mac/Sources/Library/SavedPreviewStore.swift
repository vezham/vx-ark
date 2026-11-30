import Foundation

/// Local, disposable previews; never part of the browser sync snapshot.
actor SavedPreviewStore {
    private let directory: URL
    init(directory: URL) { self.directory = directory }
    private func file(_ id: UUID) -> URL { directory.appending(path: "\(id.uuidString).jpg") }

    func load(_ id: UUID) -> Data? { try? Data(contentsOf: file(id), options: .mappedIfSafe) }
    func save(_ data: Data, id: UUID) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file(id), options: .atomic)
        } catch { }
    }
    func remove(_ id: UUID) { try? FileManager.default.removeItem(at: file(id)) }
}

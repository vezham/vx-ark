import Foundation
import Testing
@testable import BrowserCore

@Suite struct ArcLocalHistoryTests {
    @Test func saturatedSnapshotStillAcceptsVisitsAndImports() async throws {
        let store = HistoryStore(fileURL: nil)
        let url = try #require(URL(string: "https://example.org/page"))
        let fragment = try #require(URL(string: "https://example.org/page#section"))
        let date = Date(timeIntervalSinceReferenceDate: 100)
        let page = HistoryStore.ImportedVisit(url: url, title: "Page", visitCount: Int.max - 1,
                                              lastVisit: date, isBookmark: false)
        let section = HistoryStore.ImportedVisit(url: fragment, title: "Section", visitCount: 2,
                                                 lastVisit: date.addingTimeInterval(1), isBookmark: false)
        let first = await store.mergeHistorySnapshot([page, section])
        #expect(first.added == 1)
        #expect(await store.extensionHistoryEntry(for: url)?.visitCount == Int.max)

        let next = date.addingTimeInterval(2)
        await store.recordVisit(url: url, title: "Revisited", source: .typed, at: next)
        await store.importVisits([section])
        let replay = await store.mergeHistorySnapshot([page, section])
        #expect(replay.existing == 1)
        let current = await store.extensionHistoryEntry(for: fragment)
        #expect(current?.visitCount == Int.max)
        #expect(current?.lastVisit == next)
        #expect(current?.title == "Revisited")
    }

    @Test func localFilesAreOptionalAndRemainOnThisMac() async throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: directory) }
        let image = directory.appending(path: "Local test.png")
        try Data().write(to: image)
        let link = directory.appending(path: "link")
        try manager.createSymbolicLink(at: link, withDestinationURL: image)
        let remote = try #require(URL(string: "file://network.example.org/private.png"))
        let urls = [image, link, directory, directory.appending(path: "missing"), remote]
        let visits = urls.map {
            HistoryStore.ImportedVisit(url: $0, title: "ignored", visitCount: 1,
                                       lastVisit: Date(timeIntervalSinceReferenceDate: 1), isBookmark: false)
        }
        let database = directory.appending(path: "history.json")
        let store = HistoryStore(fileURL: database)
        let disabled = await store.mergeHistorySnapshot(visits)
        #expect(disabled.skipped == urls.count)
        let first = await store.mergeHistorySnapshot(visits, allowLocalFiles: true)
        #expect(first.added == 1)
        #expect(first.skipped == 4)
        await store.saveNow()

        let restored = HistoryStore(fileURL: database)
        let repeatImport = await restored.mergeHistorySnapshot(visits, allowLocalFiles: true)
        #expect(repeatImport.existing == 1)
        #expect(repeatImport.updated == 0)
        let rows = await restored.archiveHistory(matching: "Local test", limit: 5)
        #expect(rows.count == 1)
        #expect(rows.first?.title == "Local test.png")
        #expect(rows.first?.visitCount == 1)
        #expect(await restored.syncVisits(profile: nil).isEmpty)
        #expect(await restored.extensionHistoryEntry(for: image) == nil)
        #expect(await restored.extensionHistory(matching: "", start: .distantPast, end: .distantFuture, limit: 5).isEmpty)
        #expect(await restored.candidates(matching: "Local", limit: 5).isEmpty)
        #expect(await restored.recentPages(excluding: []).isEmpty)
        #expect(await restored.topSites(limit: 5).isEmpty)
        #expect(await restored.removeExtensionVisits().isEmpty)
        try manager.removeItem(at: image)
        #expect(HistoryStore.localHistoryFile(image) == nil)
        #expect(await restored.removeVisits(at: [image]).count == 1)
        #expect(await restored.archiveHistory(matching: "", limit: 5).isEmpty)
    }
}

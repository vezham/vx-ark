import Foundation
import Testing
@testable import BrowserCore

@Suite struct ArcLocalHistoryTests {
    @Test func skippedHistoryReasonsCountRejectedRowsOnly() async throws {
        let store = HistoryStore(fileURL: nil)
        let rows = [
            "https://example.org/", "https://example.org/#section",
            "chrome-extension://test/strictblock.html#blocked", "chrome-extension://test/dashboard.html",
            "data:image/png;base64,AAAA", "data:IMAGE/svg+xml,test", "data:text/plain,test",
            "blob:https://example.org/object", "file://remote.example.org/photo.png",
            "https://user@example.org/", "https://example.org/no-visits"
        ]
        let visits = try rows.map { address in
            HistoryStore.ImportedVisit(url: try #require(URL(string: address)), title: "",
                                       visitCount: address.hasSuffix("/no-visits") ? 0 : 1,
                                       lastVisit: Date(timeIntervalSinceReferenceDate: 100), isBookmark: false)
        }
        let first = await store.mergeHistorySnapshotWithReasons(visits, allowLocalFiles: true)
        #expect(first.added == 1)
        #expect(first.skipped == 9)
        #expect(first.skipReasons == [.extensionBlock: 1, .extensionPage: 1, .inlineImage: 2,
                                      .temporaryLink: 1, .localFile: 1, .noVisits: 1, .unsupportedURL: 2])
        let replay = await store.mergeHistorySnapshotWithReasons(visits, allowLocalFiles: true)
        #expect(replay.existing == 1)
        #expect(replay.added + replay.updated == 0)
        #expect(replay.skipReasons == first.skipReasons)
    }

    @Test func archiveSkipsRespectSpaceAndUnscopedSelection() throws {
        let data = Data(#"""
        {"items":[
          "a",{"archivedAt":1,"source":{"space":{"_0":"A"}},"sidebarItem":{"data":{"tab":{"savedURL":"about:blank"}}}},
          "b",{"archivedAt":2,"source":{"space":{"_0":"A"}},"sidebarItem":{"data":{"tab":{"savedURL":""}}}},
          "c",{"archivedAt":3,"source":{"space":{"_0":"B"}},"sidebarItem":{"data":{"tab":{"savedURL":"arc://library"}}}},
          "d",{"source":{"space":{"_0":"B"}}},
          "e",{"archivedAt":4,"source":{"littleArc":{}},"sidebarItem":{"data":{"tab":{}}}},
          "f",{"archivedAt":5,"source":{"space":{"_0":"gone"}},"sidebarItem":{"data":{"sharedObject":{}}}},
          "g",{"archivedAt":6,"source":{"space":{"_0":"A"}},"sidebarItem":{"data":{"tab":{"savedURL":"https://example.org/"}}}}
        ]}
        """#.utf8)
        let archive = try ArcArchiveImport(data: data, spaceIDs: ["A", "B"])
        #expect(archive.entries.map(\.id) == ["g"])
        #expect(archive.unsupported == 6)
        #expect(archive.skipReasons == [.blankPage: 1, .missingURL: 2, .unsupportedURL: 1, .unsupportedObject: 2])
        #expect(archive.skipReasons(spaceIDs: ["A"], includeUnscoped: false) == [.blankPage: 1, .missingURL: 1])
        #expect(archive.skipReasons(spaceIDs: ["B"], includeUnscoped: false) == [.unsupportedURL: 1, .unsupportedObject: 1])
        #expect(archive.skipReasons(spaceIDs: [], includeUnscoped: true) == [.missingURL: 1, .unsupportedObject: 1])
        #expect(archive.skipReasons(spaceIDs: ["A", "B"], includeUnscoped: true) == archive.skipReasons)
    }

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

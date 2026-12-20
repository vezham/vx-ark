import Foundation
import Testing
@testable import BrowserCore

@Suite struct ArcMigrationTests {
    @Test func preservesIdentitiesAndAppearance() throws {
        let data = Data(#"""
        {"sidebar":{"containers":[{"spaces":[
          {"id":"A","title":"Work","profile":{"custom":{"_0":{"directoryBasename":"Profile 3"}}},
           "customInfo":{"iconType":{"emoji_v2":"🧑🏽‍💻"},"windowTheme":{"background":{"single":{"_0":{
             "contentOverBackgroundAppearance":"dark","style":{"color":{"_0":{"blendedGradient":{"_0":{
               "baseColors":[{"red":1,"green":0,"blue":0},{"red":0,"green":0,"blue":1}],"modifiers":{"noiseFactor":1}
             }}}}}}}}}},"newContainerIDs":[{"pinned":{}},"pin"]},
          {"id":"B","title":"Work","customInfo":{"iconType":{"icon":"planet"},"windowTheme":{"primaryColorPalette":{"midTone":{"red":0,"green":1,"blue":0}}}}}
        ],"items":[{"id":"pin","childrenIds":["outer"]},{"id":"outer","title":"Outer","data":{"list":{}},"childrenIds":["inner"]},
        {"id":"inner","title":"Inner","data":{"list":{"customInfo":{"iconType":{"emoji_v2":"📌"}}}},"childrenIds":["s","bad"]},
        {"id":"s","data":{"splitView":{"layoutOrientation":"vertical","itemWidthFactors":["a",2,"b",1],"focusItemID":"b"}},"childrenIds":["a","b"]},
        {"id":"a","title":"Title","data":{"tab":{"savedURL":"https://example.org/"}}},
        {"id":"b","data":{"tab":{"savedURL":"https://example.org/"}}},
        {"id":"bad","data":{"tab":{"savedURL":"file:///tmp/test"}}}]}]}}
        """#.utf8)
        let result = try ArcSidebarImport(data: data)
        let space = try #require(result.spaces.first)
        #expect(space.profileKey == "Profile 3")
        #expect(space.symbol == "emoji:🧑🏽‍💻")
        #expect(space.theme?.appearance == "dark")
        #expect(space.theme?.gradient?.colours == ["#FF0000", "#0000FF"])
        #expect(space.theme?.gradient?.grain == true)
        #expect(result.spaces.last?.symbol == "globe")
        #expect(result.spaces.last?.theme?.hue == 120)
        #expect(space.folders.last?.parentID == "outer")
        #expect(space.folders.last?.icon == "📌")
        #expect(space.pins.map(\.sourceID) == ["a", "b"])
        #expect(space.pins.first?.customTitle == "Title")
        #expect(space.skippedPins == 1)
        #expect(space.pinSplits.first?.weights == [2, 1])
        #expect(space.pinSplits.first?.focusedOffset == 1)
        #expect(space.pinSplits.first?.stacked == true)
    }

    @Test func archiveOwnershipAndDates() throws {
        let data = Data(#"""
        {"items":["id1",{"archivedAt":123,"reason":"auto","source":{"space":{"_0":"A"}},"sidebarItem":{"data":{"tab":{"savedURL":"https://example.org"}}}},
        "id2",{"archivedAt":125,"source":{"littleArc":{}},"sidebarItem":{"data":{"tab":{"savedURL":"https://example.org"}}}},
        "id3",{"archivedAt":127,"source":{"space":{"_0":"B"}},"sidebarItem":{"data":{"tab":{"savedURL":"https://example.org"}}}},
        "id4",{"archivedAt":124,"source":{"space":{"_0":"A"}},"sidebarItem":{"data":{"tab":{"savedURL":"https://user@example.org"}}}}]}
        """#.utf8)
        var result = try ArcArchiveImport(data: data, spaceIDs: ["A"])
        #expect(result.entries.map(\.owner) == [.unassigned, .unassigned, .space("A")])
        #expect(result.unsupported == 1)
        #expect(result.entries.map(\.id) == ["id3", "id2", "id1"])
        #expect(result.entries.last?.automatic == true)
        #expect(result.entries.last?.date.timeIntervalSinceReferenceDate == 123)
        result.matchProfiles(visits: ["": ["https://example.org": [.now]]])
        #expect(result.entries.map(\.owner) == [.address(""), .address(""), .space("A")])
        #expect(result.entries.map(\.origin) == [.space, .littleArk, .space])
    }

    @Test func archiveMatchesTimeBeforeAddressAndPreservesAmbiguity() throws {
        let data = Data(#"""
        {"items":["a",{"archivedAt":150,"source":{"littleArc":{}},"sidebarItem":{"createdAt":120,"data":{"tab":{"savedURL":"https://example.org/"}}}},
        "b",{"archivedAt":170,"source":{"unknown":{}},"sidebarItem":{"createdAt":140,"data":{"tab":{"savedURL":"https://example.org/"}}}},
        "c",{"archivedAt":190,"source":{"unknown":{}},"sidebarItem":{"createdAt":180,"data":{"tab":{"savedURL":"https://example.org/"}}}},
        "a",{"archivedAt":150,"source":{"littleArc":{}},"sidebarItem":{"createdAt":120,"data":{"tab":{"savedURL":"https://example.org/"}}}}]}
        """#.utf8)
        var result = try ArcArchiveImport(data: data, spaceIDs: [])
        result.matchProfiles(visits: ["A": ["https://example.org/": [Date(timeIntervalSinceReferenceDate: 142)]],
                                       "B": ["https://example.org/": [Date(timeIntervalSinceReferenceDate: 170)]]])
        #expect(result.entries.map(\.owner) == [.unassigned, .unassigned, .visit("A")])
        #expect(result.entries.allSatisfy { $0.spaceID == nil })
        #expect(TabArchiveInfo(date: .now, automatic: false, spaceID: nil).isLittleArk)
        #expect(!TabArchiveInfo(date: .now, automatic: false, spaceID: nil, origin: .unknown).isLittleArk)
    }

    @Test func repeatedHistorySnapshot() async throws {
        let store = HistoryStore(fileURL: nil)
        let url = try #require(URL(string: "https://example.org/"))
        var page = HistoryStore.ImportedVisit(url: url, title: "First", visitCount: 2,
                                              lastVisit: Date(timeIntervalSinceReferenceDate: 1), isBookmark: false)
        // A favourite may have created a bookmark-only record in this import.
        await store.setBookmarked(url, true)
        let initial = await store.mergeHistorySnapshot([page])
        #expect(initial.added == 1)
        let again = await store.mergeHistorySnapshot([page])
        #expect(again.existing == 1)
        page.visitCount = 4
        page.title = "Second"
        page.lastVisit = Date(timeIntervalSinceReferenceDate: 2)
        let changed = await store.mergeHistorySnapshot([page])
        #expect(changed.updated == 1)
        let stored = await store.extensionHistoryEntry(for: url)
        #expect(stored?.visitCount == 4)
        #expect(stored?.title == "Second")
        #expect(stored?.lastVisit == page.lastVisit)
    }
}

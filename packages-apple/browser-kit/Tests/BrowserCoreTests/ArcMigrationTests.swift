import Foundation
import Testing
@testable import BrowserCore

@Suite struct ArcMigrationTests {
    @Test func preservesSidebarIconsWithoutGuessingFromSpaceNames() throws {
        let data = Data(#"""
        {"sidebar":{"containers":[{"spaces":[
          {"id":"a","title":"Work","customInfo":{"iconType":{"icon":"book"}}},
          {"id":"b","customInfo":{"iconType":{"icon":"bookmark"}}},
          {"id":"c","customInfo":{"iconType":{"icon":"terminal"}}},
          {"id":"d","customInfo":{"iconType":{"icon":"airplane"}}},
          {"id":"e","customInfo":{"iconType":{"icon":"square"}}},
          {"id":"f","customInfo":{"iconType":{"icon":"video"}}},
          {"id":"g","customInfo":{"iconType":{"icon":"people"}}},
          {"id":"h","customInfo":{"iconType":{"emoji_v2":"⚠️","emoji":11036}}},
          {"id":"i","customInfo":{"iconType":{"emoji":129297}}},
          {"id":"j","title":"AI"},
          {"id":"k","title":"Work","customInfo":{"iconType":{"icon":"unknown"}}}
        ]}]}}
        """#.utf8)
        let symbols = try ArcSidebarImport(data: data).spaces.map(\.symbol)
        #expect(symbols == [
            "book.fill", "bookmark.fill", "terminal.fill", "airplane", "square.fill", "video.fill",
            "person.2.fill", "emoji:⚠️", "emoji:🤑", "circle.fill", "circle.fill",
        ])
    }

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

    @Test func nestedSplitsPreserveOrderFocusAndBothDividerWeights() throws {
        let data = Data(#"""
        {"sidebar":{"containers":[{"spaces":[{"id":"A","containerIDs":["pinned","p"]}],"items":[
          {"id":"p","childrenIds":["f"]},{"id":"f","data":{"list":{}},"childrenIds":["before","outer","after"]},
          {"id":"before","data":{"tab":{"savedURL":"https://example.org/"}}},
          {"id":"outer","childrenIds":["a","inner"],"data":{"splitView":{"focusItemID":"inner","itemWidthFactors":["a",1,"inner",3]}}},
          {"id":"inner","childrenIds":["b","c"],"data":{"splitView":{"layoutOrientation":"vertical","focusItemID":"c","itemWidthFactors":["b",2,"c",3]}}},
          {"id":"a","data":{"tab":{"savedURL":"https://example.org/"}}},
          {"id":"b","data":{"tab":{"savedURL":"https://example.org/"}}},
          {"id":"c","data":{"tab":{"savedURL":"https://example.org/"}}},
          {"id":"after","data":{"tab":{"savedURL":"https://example.org/"}}}
        ]}]}}
        """#.utf8)
        let parsed = try ArcSidebarImport(data: data)
        let space = try #require(parsed.spaces.first)
        #expect(space.pins.compactMap(\.sourceID) == ["before", "a", "b", "c", "after"])
        #expect(space.pins.allSatisfy { $0.folderID == "f" })
        #expect(space.pinSplits.count == 1)
        let split = try #require(space.pinSplits.first)
        #expect(split.members == 1..<4)
        #expect(split.focusedOffset == 2)
        let saved = try JSONEncoder().encode(split)
        let decoded = try JSONDecoder().decode(ArcSidebarImport.Split.self, from: saved)
        let dividers = try #require(decoded.nestedDividers)
        #expect(dividers == [.init(leftCount: 1, stacked: false, fraction: 0.25),
                             .init(leftCount: 1, stacked: true, fraction: 0.4)])
    }

    @Test func sixNestedPanesWrapIntoOneGroupAndMixedSplitsKeepTheirWebLinks() throws {
        let data = Data(#"""
        {"sidebar":{"containers":[{"spaces":[{"id":"A","containerIDs":["unpinned","root"]}],"items":[
          {"id":"root","childrenIds":["outer","mixed","single"]},
          {"id":"outer","childrenIds":["a","b","c","d","inner"],"data":{"splitView":{"focusItemID":"c","itemWidthFactors":["a",0.25,"b",0.25,"d",0.25]}}},
          {"id":"inner","childrenIds":["e","f"],"data":{"splitView":{"itemWidthFactors":["e",0.5]}}},
          {"id":"a","data":{"tab":{"savedURL":"https://example.org/"}}},
          {"id":"b","data":{"tab":{"savedURL":"https://example.org/"}}},
          {"id":"c","data":{"tab":{"savedURL":"https://example.org/"}}},
          {"id":"d","data":{"tab":{"savedURL":"https://example.org/"}}},
          {"id":"e","data":{"tab":{"savedURL":"https://example.org/"}}},
          {"id":"f","data":{"tab":{"savedURL":"https://example.org/"}}},
          {"id":"mixed","childrenIds":["g","arc","h"],"data":{"splitView":{"focusItemID":"h"}}},
          {"id":"arc","data":{"tab":{"savedURL":"arc://net-internals"}}},
          {"id":"g","data":{"tab":{"savedURL":"https://example.org/"}}},
          {"id":"h","data":{"tab":{"savedURL":"https://example.org/"}}},
          {"id":"single","childrenIds":["board","i"],"data":{"splitView":{}}},
          {"id":"board","data":{"easel":{}}},
          {"id":"i","data":{"tab":{"savedURL":"https://example.org/"}}}
        ]}]}}
        """#.utf8)
        let parsed = try ArcSidebarImport(data: data)
        let space = try #require(parsed.spaces.first)
        #expect(space.tabs.compactMap(\.sourceID) == ["a", "b", "c", "d", "e", "f", "g", "h", "i"])
        #expect(space.tabSplits.map(\.members) == [0..<6, 6..<8])
        #expect(space.tabSplits.map(\.focusedOffset) == [2, 1])
        let tree = try #require(space.tabSplits.first?.nestedDividers)
        #expect(tree.first?.stacked == true)
        #expect(tree.first?.leftCount == 3)
        #expect(tree.last?.fraction == 0.5)
        #expect(BrowserSyncSplit(tabs: (0..<6).map { _ in UUID() }, dividers: tree).valid)
        #expect(space.tabOmissions?.adaptedSplits == 1)
        #expect(space.tabOmissions?.partialSplits == 1)
        #expect(space.tabOmissions?.incompleteSplits == 1)
        #expect(space.tabOmissions?.easels == 1)
        #expect(space.tabOmissions?.links[.arcPage] == 1)
    }

    @Test func largeSidebarPreservesAllSpacesAndSplitRows() throws {
        // Reproduce the mix of 5,225 reachable items that exhausted the old shared traversal budget.
        var items = [[String: Any]]()
        var spaces = [[String: Any]]()
        var pinned = Array(repeating: [String](), count: 30)
        let tabs = (0..<3_971).map { "tab\($0)" }
        for id in tabs {
            items.append(["id": id, "data": ["tab": ["savedURL": "https://example.org/\(id)"]]])
        }
        for i in 0..<769 {
            let pair = [tabs[i * 2], tabs[i * 2 + 1]]
            let split = "split\(i)"
            items.append(["id": split, "childrenIds": pair, "data": ["splitView": ["focusItemID": pair[1]]]])
            if i < 396 {
                let folder = "folder\(i)"
                items.append(["id": folder, "data": ["list": [String: Any]()], "childrenIds": [split]])
                pinned[i % pinned.count].append(folder)
            } else {
                pinned[i % pinned.count].append(split)
            }
        }
        for i in 0..<11 {
            items.append(["id": "doc\(i)", "data": ["arcDocument": [String: Any]()]])
            pinned[i].append("doc\(i)")
        }
        let favourites = (0..<18).map { "favourites\($0)" }
        for (id, tab) in zip(favourites, tabs.suffix(favourites.count)) {
            items.append(["id": id, "childrenIds": [tab]])
        }
        for i in pinned.indices {
            let open = stride(from: 769 * 2 + i, to: tabs.count - favourites.count, by: pinned.count).map { tabs[$0] }
            items.append(["id": "pins\(i)", "childrenIds": pinned[i]])
            items.append(["id": "open\(i)", "childrenIds": open])
            spaces.append(["id": "space\(i)", "containerIDs": ["pinned", "pins\(i)", "unpinned", "open\(i)"]])
        }
        #expect(items.count == 5_225)
        let container: [String: Any] = ["spaces": spaces, "items": items, "topAppsContainerIDs": favourites]
        let data = try JSONSerialization.data(withJSONObject: ["sidebar": ["containers": [container]]])
        let result = try ArcSidebarImport(data: data, allowEmpty: true)
        #expect(result.spaces.count == 30)
        #expect(result.spaces.flatMap(\.folders).count == 396)
        #expect(result.spaces.flatMap(\.pinSplits).count == 769)
        #expect(result.spaces.last?.pinSplits.last?.focusedOffset == 1)
        #expect(result.spaces.first?.pins.first?.folderID == "folder0")
        #expect(result.favorites.count == 18)
        let links = result.spaces.flatMap { $0.pins + $0.tabs } + result.favorites
        #expect(links.count == tabs.count)
        #expect(Set(links.compactMap(\.sourceID)) == Set(tabs))
    }

    @Test func sidebarDistinguishesItemAndDepthLimits() throws {
        func sidebar(children: [String], items: [[String: Any]]) throws -> Data {
            let space: [String: Any] = ["id": "A", "containerIDs": ["pinned", "root"]]
            let root: [String: Any] = ["id": "root", "childrenIds": children]
            let container: [String: Any] = ["spaces": [space], "items": [root] + items]
            return try JSONSerialization.data(withJSONObject: ["sidebar": ["containers": [container]]])
        }
        let ids = (0..<20_000).map { "node\($0)" }
        let wide = try sidebar(children: ids, items: ids.map { ["id": $0] })
        #expect(throws: ArcSidebarImport.ImportError.tooManyItems) { try ArcSidebarImport(data: wide) }

        let chain: [[String: Any]] = (0..<64).map { ["id": ids[$0], "childrenIds": [ids[$0 + 1]]] }
        let deep = try sidebar(children: [ids[0]], items: chain)
        #expect(throws: ArcSidebarImport.ImportError.tooDeep) { try ArcSidebarImport(data: deep) }

        // Include both legal post-order assembly at depth 63 and an over-limit
        // split-only chain on the test runner's small worker thread stack.
        func nestedSplits(_ count: Int) throws -> Data {
            var items: [[String: Any]] = (0..<count).map { index in
                let children = index == count - 1 ? ["left", "right"] : [ids[index + 1]]
                return ["id": ids[index], "data": ["splitView": [String: Any]()], "childrenIds": children]
            }
            for id in ["left", "right"] {
                items.append(["id": id, "data": ["tab": ["savedURL": "https://example.org/\(id)"]]])
            }
            return try sidebar(children: [ids[0]], items: items)
        }
        let boundary = try ArcSidebarImport(data: nestedSplits(62))
        #expect(boundary.spaces.first?.pins.compactMap(\.sourceID) == ["left", "right"])
        #expect(boundary.spaces.first?.pinSplits.count == 1)
        let overLimit = try nestedSplits(64)
        #expect(throws: ArcSidebarImport.ImportError.tooDeep) { try ArcSidebarImport(data: overLimit) }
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

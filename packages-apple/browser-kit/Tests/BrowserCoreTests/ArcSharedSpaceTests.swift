import Foundation
import Testing
@testable import BrowserCore

@Suite struct ArcSharedSpaceTests {
    @Test func preservesSharedGraphWithoutUsingSenderIdentity() throws {
        let json = Data(#"""
        {"space":{"id":"live","title":"Research","profile":{"custom":{"_0":{"directoryBasename":"Sender"}}},
          "customInfo":{"iconType":{"emoji_v2":"🧪"},"windowTheme":{"primaryColorPalette":{"midTone":{"red":0,"green":1,"blue":0}}}},
          "newContainerIDs":[{"unpinned":{"_0":{"shared":{}}}},"today",{"pinned":{}},"pins"]},
         "items":[{"id":"pins","childrenIds":["folder"]},
           {"id":"folder","title":"Research","data":{"list":{}},"childrenIds":["nested"]},
           {"id":"nested","data":{"list":{}},"childrenIds":["pair","unsafe"]},
           {"id":"pair","data":{"splitView":{"focusItemID":"b","itemWidthFactors":["a",1,"b",2]}},"childrenIds":["a","b"]},
           {"id":"a","data":{"tab":{"savedURL":"https://example.org/1"}}},
           {"id":"b","data":{"tab":{"savedURL":"https://example.org/2"}}},
           {"id":"unsafe","data":{"tab":{"savedURL":"file:///tmp/test"}}},
           {"id":"today","childrenIds":["t"]},{"id":"t","data":{"tab":{"savedURL":"https://example.org/3"}}}]}
        """#.utf8)
        let payload = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
        let parsed = try ArcSidebarImport.archivedSpace(payload, id: "shared:1")
        let encoded = try JSONEncoder().encode(parsed)
        let space = try JSONDecoder().decode(ArcSidebarImport.ImportedSpace.self, from: encoded)
        #expect(space.id == "shared:1")
        #expect(space.profileKey == nil)
        #expect(space.name == "Research")
        #expect(space.symbol == "emoji:🧪")
        #expect(space.theme?.hue == 120)
        #expect(space.folders.last?.parentID == "folder")
        #expect(space.pins.first?.folderID == "nested")
        #expect(space.pins.map(\.sourceID) == ["shared:1:a", "shared:1:b"])
        #expect(space.pinSplits.first?.members == 0..<2)
        #expect(space.pinSplits.first?.weights == [1, 2])
        #expect(space.pinSplits.first?.focusedOffset == 1)
        #expect(space.tabs.map(\.sourceID) == ["shared:1:t"])
        #expect(space.skippedPins == 1)
        let another = try ArcSidebarImport.archivedSpace(payload, id: "shared:2")
        #expect(another.pins.first?.sourceID != space.pins.first?.sourceID)
    }

    @Test func rejectsMissingOrOverlappingContainers() {
        let items: [[String: Any]] = [
            ["id": "root", "childrenIds": ["tab"]],
            ["id": "tab", "data": ["tab": ["savedURL": "https://example.org/"]]]
        ]
        for ids in [["pinned", "absent"], ["pinned", "root", "unpinned", "root"]] {
            let payload: [String: Any] = ["space": ["containerIDs": ids], "items": items]
            #expect(throws: ArcSidebarImport.ImportError.self) {
                try ArcSidebarImport.archivedSpace(payload, id: "shared:1")
            }
        }
    }
}

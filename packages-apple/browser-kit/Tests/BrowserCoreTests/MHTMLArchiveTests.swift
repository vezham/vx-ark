import Foundation
import Testing
@testable import BrowserCore

@Suite struct MHTMLArchiveTests {
    private func resource(_ url: String, _ text: String, name: String? = nil) -> [String: Any] {
        var result: [String: Any] = ["WebResourceURL": url, "WebResourceData": Data(text.utf8),
                                    "WebResourceMIMEType": "text/html", "WebResourceTextEncodingName": "UTF-8",
                                    "WebResourceResponse": Data("Set-Cookie: private-secret".utf8)]
        if let name { result["WebResourceFrameName"] = name }
        return result
    }

    @Test func preservesFrameTreeAndDuplicateURLsWithoutResponseHeaders() throws {
        let child: [String: Any] = ["WebMainResource": resource("https://example.test/frame", "child", name: "<!--frame1-->"),
                                    "WebSubresources": [resource("https://example.test/shared", "child resource")]]
        let root: [String: Any] = ["WebMainResource": resource("https://example.test/", "main", name: ""),
                                   "WebSubresources": [resource("https://example.test/shared", "main resource")],
                                   "WebSubframeArchives": [child]]
        let archive = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        let mhtml = try MHTMLArchive.encode(archive)
        let decoded = try MHTMLArchive.webArchive(from: mhtml)
        let bytes = try #require(decoded)
        let rebuilt = try #require(PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any])
        let main = try #require(rebuilt["WebMainResource"] as? [String: Any])
        let resources = try #require(rebuilt["WebSubresources"] as? [[String: Any]])
        let childFrame = try #require((rebuilt["WebSubframeArchives"] as? [[String: Any]])?.first)
        let childMain = try #require(childFrame["WebMainResource"] as? [String: Any])
        let childResource = try #require((childFrame["WebSubresources"] as? [[String: Any]])?.first)
        #expect(main["WebResourceData"] as? Data == Data("main".utf8))
        #expect(resources.first?["WebResourceData"] as? Data == Data("main resource".utf8))
        #expect(childMain["WebResourceData"] as? Data == Data("child".utf8))
        #expect(childMain["WebResourceFrameName"] as? String == "<!--frame1-->")
        #expect(childResource["WebResourceData"] as? Data == Data("child resource".utf8))
        #expect(resources.first?["WebResourceResponse"] == nil)
        #expect(!String(decoding: mhtml, as: UTF8.self).contains("private-secret"))
    }

    @Test func rejectsMalformedOrUnsafeInput() throws {
        let bad: [String: Any] = ["WebMainResource": resource("https://example.test/\r\nInjected: yes", "text")]
        let input = try PropertyListSerialization.data(fromPropertyList: bad, format: .binary, options: 0)
        #expect(throws: MHTMLArchive.ArchiveError.invalidArchive) { try MHTMLArchive.encode(input) }
        #expect(try MHTMLArchive.webArchive(from: Data("unrelated".utf8)) == nil)
        #expect(throws: MHTMLArchive.ArchiveError.invalidArchive) {
            try MHTMLArchive.webArchive(from: Data("From: <Saved by Ark>\r\nnot an archive".utf8))
        }
    }

    @Test func rejectsTruncatedAndTamperedArchives() throws {
        let root: [String: Any] = ["WebMainResource": resource("https://example.test/", "hello")]
        let input = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        let encoded = try MHTMLArchive.encode(input)
        let text = String(decoding: encoded, as: UTF8.self)
        let truncated = Data(encoded.dropLast(4))
        let tampered = Data(text.replacingOccurrences(of: "aGVsbG8=", with: "aGVs!G8=").utf8)
        let duplicateID = Data(text.replacingOccurrences(of: "Content-ID: <ark-frame-index>",
                                                        with: "Content-ID: <ark-resource-0>").utf8)
        for damaged in [truncated, tampered, duplicateID] {
            #expect(throws: (any Error).self) { try MHTMLArchive.webArchive(from: damaged) }
        }
    }

    @Test func preservesEmptyResourcesAndNestedFrames() throws {
        let grandchild: [String: Any] = ["WebMainResource": resource("https://example.test/deep", "", name: "deep")]
        let child: [String: Any] = ["WebMainResource": resource("https://example.test/child", "child", name: "child"),
                                    "WebSubframeArchives": [grandchild]]
        let root: [String: Any] = ["WebMainResource": resource("https://example.test/", "root"),
                                   "WebSubresources": [resource("https://example.test/empty", "")],
                                   "WebSubframeArchives": [child]]
        let input = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        let encoded = try MHTMLArchive.encode(input)
        let decoded = try MHTMLArchive.webArchive(from: encoded)
        let data = try #require(decoded)
        let output = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let empty = try #require((output["WebSubresources"] as? [[String: Any]])?.first)
        let first = try #require((output["WebSubframeArchives"] as? [[String: Any]])?.first)
        let second = try #require((first["WebSubframeArchives"] as? [[String: Any]])?.first)
        let main = try #require(second["WebMainResource"] as? [String: Any])
        #expect(empty["WebResourceData"] as? Data == Data())
        #expect(main["WebResourceData"] as? Data == Data())
        #expect(main["WebResourceFrameName"] as? String == "deep")
    }
}

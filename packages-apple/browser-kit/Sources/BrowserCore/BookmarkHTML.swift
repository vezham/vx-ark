import Foundation

/// Reads bookmark export tags without rendering the document or loading linked resources.
enum BookmarkHTML {
    struct Entry {
        let title: String
        let url: URL
        let folderID: UUID?
    }

    static func parse(_ data: Data) throws -> (links: [Entry], folders: [PinFolder]) {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              text.range(of: "<dl", options: .caseInsensitive) != nil else { throw SpaceLinkArchive.InvalidArchive.invalidBookmarkFile }
        let html = text as NSString
        var links: [Entry] = []
        var folders: [PinFolder] = []
        var stack: [(folder: UUID?, depth: Int)] = []
        var heading: String?
        var exceeded = false
        tagExpression.enumerateMatches(in: text, range: NSRange(location: 0, length: html.length)) { match, _, stop in
            guard let match else { return }
            if match.range(at: 1).location != NSNotFound {
                let tag = html.substring(with: match.range(at: 1)).uppercased()
                let attrs = html.substring(with: match.range(at: 2))
                let title = clean(html.substring(with: match.range(at: 3)))
                if tag == "H3" {
                    heading = attribute(toolbarExpression, in: attrs)?.lowercased() == "true" ? nil : title
                } else if let href = attribute(hrefExpression, in: attrs), let url = URL(string: href),
                          ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil, url.user == nil, url.password == nil {
                    links.append(.init(title: title.isEmpty ? url.host ?? href : title, url: url, folderID: stack.last?.folder))
                }
            } else if html.substring(with: match.range(at: 4)).isEmpty {
                let parent = stack.last ?? (folder: nil, depth: 0)
                if let name = heading, parent.depth < PinFolder.maxDepth {
                    let folder = PinFolder(id: UUID(), name: name.isEmpty ? "Folder" : name, parentID: parent.folder, isCollapsed: false)
                    folders.append(folder)
                    stack.append((folder.id, parent.depth + 1))
                } else { stack.append(parent) }
                heading = nil
            } else {
                _ = stack.popLast()
                heading = nil
            }
            if links.count > 5000 || folders.count > 5000 { exceeded = true; stop.pointee = true }
        }
        if exceeded { throw SpaceLinkArchive.InvalidArchive.tooLarge }
        guard !links.isEmpty || !folders.isEmpty else { throw SpaceLinkArchive.InvalidArchive.invalidBookmarkFile }
        return (links, folders)
    }

    private static let tagExpression = try! NSRegularExpression(
        pattern: #"<(H3|A)\b([^>]*)>(.*?)</\1\s*>|<(/?)DL\b[^>]*>"#, options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let hrefExpression = attributeExpression("HREF")
    private static let toolbarExpression = attributeExpression("PERSONAL_TOOLBAR_FOLDER")
    private static let entityExpression = try! NSRegularExpression(
        pattern: #"&(amp|lt|gt|quot|apos|nbsp|#[0-9]+|#x[0-9a-f]+);"#, options: .caseInsensitive)
    private static let namedEntities = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]

    private static func attributeExpression(_ name: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: #"(?<![a-zA-Z0-9_:-])"# + name + #"\s*=\s*("([^"]*)"|'([^']*)'|([^\s>]+))"#, options: .caseInsensitive)
    }

    private static func attribute(_ expression: NSRegularExpression, in text: String) -> String? {
        let ns = text as NSString
        guard let match = expression.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        for group in 2...4 where match.range(at: group).location != NSNotFound {
            return decode(ns.substring(with: match.range(at: group)))
        }
        return nil
    }

    /// A title without any markup left in it, its entities decoded.
    private static func clean(_ text: String) -> String {
        let bare = text.contains("<") ? text.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression) : text
        return decode(bare).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let source = text as NSString
        var output = ""
        var cursor = 0
        entityExpression.enumerateMatches(in: text, range: NSRange(location: 0, length: source.length)) { match, _, _ in
            guard let match else { return }
            let name = source.substring(with: match.range(at: 1)).lowercased()
            let value: String?
            if name.hasPrefix("#") {
                let hex = name.hasPrefix("#x")
                let code = UInt32(name.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10)
                value = code.flatMap(Unicode.Scalar.init).map(String.init)
            } else {
                value = namedEntities[name]
            }
            guard let value else { return }
            output += source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            output += value
            cursor = NSMaxRange(match.range)
        }
        if cursor == 0 { return text }
        output += source.substring(from: cursor)
        return output
    }
}

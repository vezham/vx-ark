import Foundation

/// Netscape bookmark HTML import, adapted from Search's BookmarksFile at ac1ecd3.
enum BookmarkHTMLImport {
    enum ImportError: Error { case invalidFile, tooLarge, tooDeep }
    private struct Folder {
        var title: String?
        var createdAt: Date?
        var nodes: [ArkBookmark] = []
    }

    static func read(_ file: URL) throws -> [ArkBookmark] {
        let limit = 10 * 1024 * 1024
        guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= limit else { throw ImportError.tooLarge }
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard data.count <= limit else { throw ImportError.tooLarge }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              text.range(of: "<dl", options: .caseInsensitive) != nil else { throw ImportError.invalidFile }
        let source = text as NSString
        var stack: [Folder] = [], roots: [ArkBookmark] = []
        var heading: String?, toolbar = false, failure: ImportError?
        var headingDate: Date?
        func append(_ node: ArkBookmark) {
            if stack.isEmpty { roots.append(node) } else { stack[stack.count - 1].nodes.append(node) }
        }
        func close(_ list: Folder) {
            if let title = list.title { append(ArkBookmark(title: title, children: list.nodes, createdAt: list.createdAt)) }
            else if stack.isEmpty { roots.append(contentsOf: list.nodes) }
            else { stack[stack.count - 1].nodes.append(contentsOf: list.nodes) }
        }
        tags.enumerateMatches(in: text, range: NSRange(location: 0, length: source.length)) { match, _, stop in
            guard let match else { return }
            if match.range(at: 1).location != NSNotFound {
                let tag = source.substring(with: match.range(at: 1)).uppercased()
                let attributes = source.substring(with: match.range(at: 2))
                let title = clean(source.substring(with: match.range(at: 3)))
                if tag == "H3" {
                    heading = title
                    headingDate = creationDate(attributes)
                    toolbar = attribute(toolbarAttribute, in: attributes)?.lowercased() == "true"
                } else if let href = attribute(hrefAttribute, in: attributes), let parts = URLComponents(string: href),
                          let scheme = parts.scheme?.lowercased(), ["http", "https", "file"].contains(scheme),
                          (scheme == "file" || parts.host != nil), parts.user == nil, parts.password == nil, let url = parts.url {
                    append(ArkBookmark(title: title, url: url, createdAt: creationDate(attributes)))
                }
            } else if source.substring(with: match.range(at: 4)).isEmpty {
                guard stack.count < 64 else { failure = .tooDeep; stop.pointee = true; return }
                let title = (heading == nil && stack.isEmpty && roots.isEmpty) || (toolbar && stack.count <= 1) ? nil : (heading ?? "Folder")
                stack.append(Folder(title: title, createdAt: headingDate))
                heading = nil; headingDate = nil; toolbar = false
            } else if let list = stack.popLast() { close(list) }
        }
        if let failure { throw failure }
        while let list = stack.popLast() { close(list) }
        return roots
    }

    private static let tags = try! NSRegularExpression(pattern: #"<(H3|A)\b([^>]*)>(.*?)</\1\s*>|<(/?)DL\b[^>]*>"#, options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let hrefAttribute = attributeExpression("HREF")
    private static let toolbarAttribute = attributeExpression("PERSONAL_TOOLBAR_FOLDER")
    private static let dateAttribute = attributeExpression("ADD_DATE")
    private static let entities = try! NSRegularExpression(pattern: #"&(amp|lt|gt|quot|apos|nbsp|#[0-9]+|#x[0-9a-f]+);"#, options: .caseInsensitive)

    private static func attributeExpression(_ name: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: #"(?<![a-zA-Z0-9_:-])"# + name + #"\s*=\s*("([^"]*)"|'([^']*)'|([^\s>]+))"#, options: .caseInsensitive)
    }
    private static func attribute(_ regex: NSRegularExpression, in text: String) -> String? {
        let source = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: source.length)) else { return nil }
        for index in 2...4 where match.range(at: index).location != NSNotFound { return decode(source.substring(with: match.range(at: index))) }
        return nil
    }
    private static func clean(_ text: String) -> String {
        decode(text.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func creationDate(_ attributes: String) -> Date? {
        guard let raw = attribute(dateAttribute, in: attributes), let seconds = Double(raw), seconds.isFinite,
              (0...253_402_300_799).contains(seconds) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
    private static func decode(_ text: String) -> String {
        let source = text as NSString
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]
        var result = "", cursor = 0
        for match in entities.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let name = source.substring(with: match.range(at: 1)).lowercased()
            let value: String?
            if name.hasPrefix("#") {
                let hex = name.hasPrefix("#x")
                value = UInt32(name.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10).flatMap(Unicode.Scalar.init).map(String.init)
            } else { value = named[name] }
            guard let value else { continue }
            result += source.substring(with: NSRange(location: cursor, length: match.range.location - cursor)) + value
            cursor = NSMaxRange(match.range)
        }
        return result + source.substring(from: cursor)
    }
}

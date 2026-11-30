import Foundation

/// Netscape bookmark HTML is accepted by Search and other desktop browsers.
enum BookmarkExport {
    static func html(_ nodes: [ArkBookmark]) -> (text: String, skipped: Int) {
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
        var output = "<!DOCTYPE NETSCAPE-Bookmark-file-1>\n<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">\n<TITLE>Ark Bookmarks</TITLE>\n<H1>Ark Bookmarks</H1>\n<DL><p>\n"
        var skipped = 0
        func write(_ nodes: [ArkBookmark], depth: Int) {
            let indent = String(repeating: "    ", count: depth)
            for node in nodes {
                let seconds = node.createdAt?.timeIntervalSince1970
                let date = seconds.flatMap { value in
                    value.isFinite && (0...253_402_300_799).contains(value) ? " ADD_DATE=\"\(Int64(value))\"" : nil
                } ?? ""
                if let children = node.children {
                    output += "\(indent)<DT><H3\(date)>\(escape(node.title))</H3>\n\(indent)<DL><p>\n"
                    write(children, depth: depth + 1)
                    output += "\(indent)</DL><p>\n"
                } else if let url = node.url, let scheme = url.scheme?.lowercased(),
                          ["http", "https", "file"].contains(scheme),
                          (scheme == "file" || url.host != nil), url.user == nil, url.password == nil {
                    output += "\(indent)<DT><A HREF=\"\(escape(url.absoluteString))\"\(date)>\(escape(node.title))</A>\n"
                } else {
                    skipped += 1
                }
            }
        }
        write(nodes, depth: 1)
        return (output + "</DL><p>\n", skipped)
    }
}

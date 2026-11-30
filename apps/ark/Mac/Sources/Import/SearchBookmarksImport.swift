import Foundation

/// Search's profile bookmark files contain an array of folders and links.
enum SearchBookmarksImport {
    private struct Item: Decodable {
        let title: String
        let url: String?
        let children: [Item]?
    }

    enum ImportError: Error { case tooLarge, tooDeep }

    static func read(_ file: URL) throws -> [ArkBookmark] {
        let limit = 10 * 1024 * 1024
        guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= limit else { throw ImportError.tooLarge }
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard data.count <= limit else { throw ImportError.tooLarge }
        let items = try JSONDecoder().decode([Item].self, from: data)
        func convert(_ item: Item, depth: Int) throws -> ArkBookmark? {
            guard depth <= 64 else { throw ImportError.tooDeep }
            if let raw = item.url {
                guard let parts = URLComponents(string: raw), let scheme = parts.scheme?.lowercased(),
                      ["http", "https", "file"].contains(scheme), parts.user == nil, parts.password == nil,
                      (scheme == "file" || parts.host != nil), let url = parts.url else { return nil }
                return ArkBookmark(title: item.title, url: url, createdAt: nil)
            }
            return ArkBookmark(title: item.title, children: try (item.children ?? []).compactMap { try convert($0, depth: depth + 1) }, createdAt: nil)
        }
        return try items.compactMap { try convert($0, depth: 0) }
    }
}

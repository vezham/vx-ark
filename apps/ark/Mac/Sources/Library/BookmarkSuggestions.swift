import Foundation
import Suggest

/// Searches the current profile's saved bookmark tree alongside history and favorites.
struct BookmarkSuggestions: SuggestionProvider {
    let bookmarks: @Sendable () async -> [ArkBookmark]
    let isCurrent: @Sendable () async -> Bool

    func suggestions(for query: String, limit: Int) async -> [Suggestion] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, limit > 0 else { return [] }
        var pending = await bookmarks().reversed().map { $0 }
        var matches: [Suggestion] = []
        while let node = pending.popLast() {
            if let children = node.children { pending.append(contentsOf: children.reversed()); continue }
            guard let url = node.url else { continue }
            let quality = Matcher.quality(query: query, url: url, title: node.title)
            guard quality != .none else { continue }
            let action = node.tabID.map { SuggestionAction.switchToTab(id: $0, url: url) } ?? .open(url)
            matches.append(Suggestion(kind: .bookmark,
                                      title: node.title.isEmpty ? URLNormalizer.displayHost(url) : node.title,
                                      subtitle: URLNormalizer.displayHost(url), action: action, score: quality.rawValue))
        }
        guard await isCurrent() else { return [] }
        return Array(matches.sorted { $0.score == $1.score ? $0.title < $1.title : $0.score > $1.score }.prefix(limit))
    }
}

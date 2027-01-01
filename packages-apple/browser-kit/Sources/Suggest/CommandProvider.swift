import VxCommands
import Foundation

public typealias BrowserCommand = CommandItem

/// Matches typed text against the commands available right now (they depend on the current tab
/// and spaces, so they're fetched per query).
public struct CommandProvider: SuggestionProvider {
    let commands: @Sendable () async -> [BrowserCommand]

    public init(commands: @escaping @Sendable () async -> [BrowserCommand]) {
        self.commands = commands
    }

    public func suggestions(for query: String, limit: Int) async -> [Suggestion] {
        // Commands need at least two letters so "g" still means google.com, not "Go to Settings".
        guard query.trimmingCharacters(in: .whitespaces).count >= 2 else { return [] }
        return CommandRegistry(await commands()).suggestions(for: query, limit: limit).map { match in
            let c = match.item
            return Suggestion(kind: .command, title: c.title, subtitle: c.subtitle,
                              action: .command(id: c.id), score: match.score)
        }
    }
}

/// Archived tabs, so the command bar can bring one back.
public struct ArchivedTabsProvider: SuggestionProvider {
    let tabs: @Sendable () async -> [OpenTabSnapshot]

    public init(tabs: @escaping @Sendable () async -> [OpenTabSnapshot]) {
        self.tabs = tabs
    }

    public func suggestions(for query: String, limit: Int) async -> [Suggestion] {
        await tabs().compactMap { t in
            let q = Matcher.quality(query: query, url: t.url, title: t.title)
            guard q != .none else { return nil }
            return Suggestion(kind: .archived, title: t.title.isEmpty ? URLNormalizer.displayHost(t.url) : t.title,
                              subtitle: "Archived",
                              action: .command(id: "restore:" + t.id.uuidString), score: q.rawValue,
                              dedupeKey: "archived:" + URLNormalizer.key(for: t.url))
        }
        .prefix(limit).map { $0 }
    }
}

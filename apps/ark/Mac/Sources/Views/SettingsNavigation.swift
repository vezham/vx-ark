import Foundation

/// Keep a search (including its scope) in history as one visit, not one per keystroke.
struct SettingsNavigation {
    struct Page: Equatable {
        var pane: String
        var query = ""
        var scope: String?
        var target: String?

        var searching: Bool { query.contains { !$0.isWhitespace } }
        var showingResults: Bool { searching && target == nil }
    }

    private(set) var page: Page
    private var previous: [Page] = []
    private var next: [Page] = []
    var canGoBack: Bool { !previous.isEmpty }
    var canGoForward: Bool { !next.isEmpty }

    init(pane: String, parent: String? = nil) {
        page = Page(pane: pane)
        // A restored detail page still needs a way back to its category.
        if let parent { previous = [Page(pane: parent)] }
    }

    mutating func open(_ pane: String, target: String? = nil) {
        visit(Page(pane: pane, target: target))
    }

    mutating func search(_ query: String) {
        if !query.contains(where: { !$0.isWhitespace }) {
            clearSearch()
        } else if page.searching {
            page.query = query
            page.scope = nil
            page.target = nil
            next.removeAll()
        } else {
            visit(Page(pane: page.pane, query: query))
        }
    }

    mutating func filter(_ scope: String?) {
        page.scope = scope
        page.target = nil
        next.removeAll()
    }

    mutating func showResult(in pane: String, target: String) {
        visit(Page(pane: pane, query: page.query, scope: page.scope, target: target))
    }

    mutating func clearSearch() {
        while page.searching && canGoBack { back() }
    }

    mutating func back() {
        guard let last = previous.popLast() else { return }
        next.append(page)
        page = last
    }

    mutating func forward() {
        guard let first = next.popLast() else { return }
        previous.append(page)
        page = first
    }

    private mutating func visit(_ destination: Page) {
        guard destination != page else { return }
        previous.append(page)
        next.removeAll()
        page = destination
    }
}

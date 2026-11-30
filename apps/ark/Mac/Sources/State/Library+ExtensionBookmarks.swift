import Foundation
import WebKitEngine

extension Library {
    func reportBookmarkChanges(profile: UUID?, before: [ArkBookmark], after: [ArkBookmark], target: UUID?) {
        guard let window = activeWindow, !window.currentSpace.isPrivate, window.currentTab?.isPrivate != true,
              window.currentSpace.websiteProfileID == profile, let engine = engine as? WebKitEngine else { return }
        typealias Entry = (node: ArkBookmark, parent: String, index: Int)
        func flatten(_ nodes: [ArkBookmark], parent: String, into result: inout [Entry]) {
            for (index, node) in nodes.enumerated() {
                result.append((node, parent, index))
                flatten(node.children ?? [], parent: node.id.uuidString, into: &result)
            }
        }
        var old: [Entry] = [], new: [Entry] = []
        flatten(before, parent: "1", into: &old); flatten(after, parent: "1", into: &new)
        let oldByID = Dictionary(old.map { ($0.node.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newByID = Dictionary(new.map { ($0.node.id, $0) }, uniquingKeysWith: { first, _ in first })
        func url(_ node: ArkBookmark) -> String? {
            guard let source = node.url, var parts = URLComponents(url: source, resolvingAgainstBaseURL: false) else { return nil }
            parts.user = nil; parts.password = nil
            return parts.url?.absoluteString
        }
        func nodeRecord(_ entry: Entry, deep: Bool = false) -> [String: Any] {
            var result: [String: Any] = ["id": entry.node.id.uuidString, "title": entry.node.title,
                                         "parentId": entry.parent, "index": entry.index]
            if let address = url(entry.node) { result["url"] = address }
            if let date = entry.node.createdAt { result["dateAdded"] = date.timeIntervalSince1970 * 1000 }
            if deep, let children = entry.node.children {
                result["children"] = children.enumerated().map {
                    nodeRecord(($0.element, entry.node.id.uuidString, $0.offset), deep: true)
                }
            }
            return result
        }
        for entry in new where oldByID[entry.node.id] == nil && (target == nil || target == entry.node.id) {
            engine.extensionBookmarkEvent(kind: "created", id: entry.node.id.uuidString, detail: nodeRecord(entry))
        }
        guard let target else { return }
        if let previous = oldByID[target], let current = newByID[target] {
            var changes: [String: Any] = [:]
            if previous.node.title != current.node.title { changes["title"] = current.node.title }
            if url(previous.node) != url(current.node), let address = url(current.node) { changes["url"] = address }
            if !changes.isEmpty { engine.extensionBookmarkEvent(kind: "changed", id: target.uuidString, detail: changes) }
            if previous.parent != current.parent || previous.index != current.index {
                engine.extensionBookmarkEvent(kind: "moved", id: target.uuidString,
                    detail: ["parentId": current.parent, "index": current.index, "oldParentId": previous.parent, "oldIndex": previous.index])
            }
        } else if let previous = oldByID[target] {
            engine.extensionBookmarkEvent(kind: "removed", id: target.uuidString,
                detail: ["parentId": previous.parent, "index": previous.index, "node": nodeRecord(previous, deep: true)])
        }
    }

    func extensionBookmarks(action: String, query: [String: Any]) -> Any? {
        guard let window = activeWindow, !window.currentSpace.isPrivate, window.currentTab?.isPrivate != true else { return nil }
        let roots = bookmarks.nodes(for: window.currentSpace.websiteProfileID)
        typealias Entry = (node: ArkBookmark, parent: String, index: Int)
        func flatten(_ nodes: [ArkBookmark], parent: String) -> [Entry] {
            nodes.enumerated().flatMap { index, node -> [Entry] in
                [(node, parent, index)] + flatten(node.children ?? [], parent: node.id.uuidString)
            }
        }
        let all = flatten(roots, parent: "1")
        func record(_ node: ArkBookmark, parent: String, index: Int, deep: Bool) -> [String: Any] {
            var output: [String: Any] = ["id": node.id.uuidString, "parentId": parent, "index": index, "title": node.title]
            if let date = node.createdAt { output["dateAdded"] = date.timeIntervalSince1970 * 1000 }
            if let url = node.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                parts.user = nil; parts.password = nil
                output["url"] = parts.url?.absoluteString ?? ""
            }
            if deep, let children = node.children {
                output["children"] = children.enumerated().map { record($0.element, parent: node.id.uuidString, index: $0.offset, deep: true) }
            }
            return output
        }
        func bar(_ deep: Bool) -> [String: Any] {
            var result: [String: Any] = ["id": "1", "parentId": "0", "index": 0, "title": "Bookmarks"]
            if deep { result["children"] = roots.enumerated().map { record($0.element, parent: "1", index: $0.offset, deep: true) } }
            return result
        }
        func root(_ deep: Bool) -> [String: Any] {
            var result: [String: Any] = ["id": "0", "title": ""]
            if deep { result["children"] = [bar(true)] }
            return result
        }
        func one(_ id: String, deep: Bool) -> [String: Any]? {
            if id == "0" { return root(deep) }
            if id == "1" { return bar(deep) }
            guard let found = all.first(where: { $0.node.id.uuidString.caseInsensitiveCompare(id) == .orderedSame }) else { return nil }
            return record(found.node, parent: found.parent, index: found.index, deep: deep)
        }
        func validURL(_ raw: String) -> URL? {
            guard raw.count <= 8192, let parts = URLComponents(string: raw),
                  ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
                  parts.host != nil, parts.user == nil, parts.password == nil else { return nil }
            return parts.url
        }
        func fresh(_ id: UUID) -> [String: Any]? {
            (extensionBookmarks(action: "get", query: ["id": id.uuidString]) as? [[String: Any]])?.first
        }
        let profile = window.currentSpace.websiteProfileID
        switch action {
        case "create":
            let title = query["title"] as? String ?? ""
            guard title.count <= 8192, query["title"] == nil || query["title"] is String,
                  query["parentId"] == nil || query["parentId"] is String else { return nil }
            let parentText = query["parentId"] as? String ?? "1"
            let parent = parentText == "1" ? nil : UUID(uuidString: parentText)
            guard parentText == "1" || parent != nil else { return nil }
            let index = query["index"] as? Int
            guard query["index"] == nil || index != nil else { return nil }
            var node: ArkBookmark
            if let raw = query["url"] as? String {
                guard let url = validURL(raw) else { return nil }
                node = ArkBookmark(title: title, url: url)
            } else {
                guard query["url"] == nil else { return nil }
                node = ArkBookmark(title: title, children: [])
            }
            guard bookmarks.add(node, to: parent, index: index, profile: profile) else { return nil }
            return fresh(node.id)
        case "update":
            guard let raw = query["id"] as? String, let id = UUID(uuidString: raw),
                  let found = all.first(where: { $0.node.id == id }) else { return nil }
            let title = query["title"] as? String ?? found.node.title
            guard title.count <= 8192, query["title"] == nil || query["title"] is String else { return nil }
            var url = found.node.url
            if let address = query["url"] as? String {
                guard !found.node.isFolder, let valid = validURL(address) else { return nil }
                url = valid
            } else if query["url"] != nil { return nil }
            guard bookmarks.update(id, title: title, url: url, profile: profile) else { return nil }
            return fresh(id)
        case "move":
            guard let raw = query["id"] as? String, let id = UUID(uuidString: raw),
                  let found = all.first(where: { $0.node.id == id }) else { return nil }
            let parentText = query["parentId"] as? String ?? found.parent
            let parent = parentText == "1" ? nil : UUID(uuidString: parentText)
            let index = query["index"] as? Int
            guard (query["parentId"] == nil || query["parentId"] is String),
                  (parentText == "1" || parent != nil), (query["index"] == nil || index != nil),
                  bookmarks.move(id, to: parent, index: index, profile: profile) else { return nil }
            return fresh(id)
        case "remove", "removeTree":
            guard let raw = query["id"] as? String, let id = UUID(uuidString: raw),
                  let found = all.first(where: { $0.node.id == id }),
                  action == "removeTree" || (found.node.children ?? []).isEmpty,
                  bookmarks.remove(id, profile: profile) else { return nil }
            return true
        case "getTree": return [root(true)]
        case "getSubTree":
            guard let id = query["id"] as? String, let node = one(id, deep: true) else { return nil }
            return [node]
        case "getChildren":
            guard let id = query["id"] as? String else { return nil }
            if id == "0" { return [bar(false)] }
            if id == "1" { return roots.enumerated().map { record($0.element, parent: "1", index: $0.offset, deep: false) } }
            guard let found = all.first(where: { $0.node.id.uuidString.caseInsensitiveCompare(id) == .orderedSame }),
                  let children = found.node.children else { return nil }
            return children.enumerated().map { record($0.element, parent: found.node.id.uuidString, index: $0.offset, deep: false) }
        case "get":
            let ids = (query["ids"] as? [String]) ?? (query["id"] as? String).map { [$0] } ?? []
            guard !ids.isEmpty, ids.count <= 1000 else { return nil }
            let nodes = ids.compactMap { one($0, deep: false) }
            return nodes.count == ids.count ? nodes : nil
        case "getRecent":
            guard let count = query["count"] as? Int, (0...1000).contains(count) else { return nil }
            let recent = all.enumerated().filter { !$0.element.node.isFolder }.sorted {
                let left = $0.element.node.createdAt ?? .distantPast
                let right = $1.element.node.createdAt ?? .distantPast
                return left == right ? $0.offset > $1.offset : left > right
            }.prefix(count)
            return recent.map { record($0.element.node, parent: $0.element.parent, index: $0.element.index, deep: false) }
        case "search":
            let text = query["text"] as? String ?? ""
            let title = query["title"] as? String
            let url = query["url"] as? String
            let terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
            guard text.count <= 8192, (title?.count ?? 0) <= 8192, (url?.count ?? 0) <= 8192 else { return nil }
            return all.filter { entry in
                let address = entry.node.url?.absoluteString ?? ""
                return terms.allSatisfy { entry.node.title.localizedCaseInsensitiveContains($0) || address.localizedCaseInsensitiveContains($0) }
                    && (title == nil || entry.node.title == title)
                    && (url == nil || address == url)
            }.map { record($0.node, parent: $0.parent, index: $0.index, deep: false) }
        default: return nil
        }
    }
}

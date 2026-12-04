import Foundation

/// Reads a transferred Arc StorableSidebar.json without importing browser state or credentials.
public struct ArcSidebarImport: Sendable {
    public struct Link: Sendable {
        public let title: String
        public let url: URL
        public let folderID: String?
    }
    public struct Folder: Sendable {
        public let id: String
        public let name: String
        public let parentID: String?
        public let isExpanded: Bool?
        public var icon: String? = nil
    }
    public struct Split: Sendable {
        public let members: Range<Int>
        public let focusedOffset: Int
        public let stacked: Bool
        public let weights: [Double]
    }
    public struct ImportedSpace: Sendable {
        public let id: String
        public let name: String
        /// Closest supported SF Symbol for Arc's icon, emoji or Space name.
        public let symbol: String
        /// Arc's custom profile directory identifier; nil denotes its default profile.
        public let profileKey: String?
        public let pins: [Link]
        public let folders: [Folder]
        public let tabs: [Link]
        public var pinSplits: [Split] = []
        public var tabSplits: [Split] = []
    }
    public enum ImportError: LocalizedError {
        case tooLarge, invalidFile
        public var errorDescription: String? {
            switch self {
            case .tooLarge: "The Arc sidebar file is too large or deeply nested to import."
            case .invalidFile: "Choose an Arc StorableSidebar.json file containing Spaces or favourites."
            }
        }
    }

    public static let maximumBytes = 20 * 1_024 * 1_024
    public let spaces: [ImportedSpace]
    public let favorites: [Link]
    /// Top apps grouped by Arc profile. The empty key denotes the default profile.
    public let favoritesByProfile: [String: [Link]]

    public init(data: Data, allowEmpty: Bool = false) throws {
        guard data.count <= Self.maximumBytes else { throw ImportError.tooLarge }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let containers = (root["sidebar"] as? [String: Any])?["containers"] as? [Any],
              let main = containers.compactMap({ $0 as? [String: Any] }).first(where: { $0["spaces"] is [Any] }),
              let rawSpaces = main["spaces"] as? [Any] else {
            throw ImportError.invalidFile
        }
        let items = (main["items"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        func profileKey(_ value: Any?) -> String? {
            guard let custom = (value as? [String: Any])?["custom"] as? [String: Any] else { return nil }
            let inner = custom["_0"] as? [String: Any] ?? custom
            guard let raw = inner["directoryBasename"] as? String else { return nil }
            return raw.isEmpty ? nil : raw
        }
        let byID = Dictionary(items.compactMap { item in (item["id"] as? String).map { ($0, item) } },
                              uniquingKeysWith: { first, _ in first })
        var budget = 5_000
        func contents(_ rootID: String, keepFolders: Bool) throws -> (pins: [Link], folders: [Folder], splits: [Split]) {
            var pins: [Link] = [], folders: [Folder] = []
            var splits: [Split] = []
            var visited = Set<String>()
            func read(_ id: String, parent: String?, depth: Int) throws {
                guard visited.insert(id).inserted, let item = byID[id] else { return }
                guard depth < 64, budget > 0 else { throw ImportError.tooLarge }
                budget -= 1
                let payload = item["data"] as? [String: Any]
                if let tab = payload?["tab"] as? [String: Any] {
                    guard let address = tab["savedURL"] as? String, let url = URL(string: address),
                          let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                          let host = url.host(), !host.isEmpty, url.user == nil, url.password == nil else { return }
                    pins.append(Link(title: item["title"] as? String ?? tab["savedTitle"] as? String ?? "",
                                     url: url, folderID: parent))
                    return
                }
                var destination = parent
                if keepFolders, depth > 0, payload?["list"] != nil {
                    let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let list = payload?["list"] as? [String: Any]
                    let info = list?["customInfo"] as? [String: Any]
                    let iconType = info?["iconType"] as? [String: Any]
                    folders.append(Folder(id: id, name: title.flatMap { $0.isEmpty ? nil : $0 } ?? "Folder",
                                          parentID: parent, isExpanded: item["isExpanded"] as? Bool,
                                          icon: Self.folderIcon(iconType)))
                    destination = id
                }
                let children = (item["childrenIds"] as? [Any] ?? []).compactMap { $0 as? String }
                if let split = payload?["splitView"] as? [String: Any],
                   children.allSatisfy({ (byID[$0]?["data"] as? [String: Any])?["tab"] != nil }) {
                    let start = pins.count
                    let factors = split["itemWidthFactors"] as? [Any] ?? []
                    var weightsByID: [String: Double] = [:]
                    for index in stride(from: 0, to: max(0, factors.count - 1), by: 2) {
                        if let key = factors[index] as? String, let weight = factors[index + 1] as? Double,
                           weight.isFinite, weight > 0 { weightsByID[key] = weight }
                    }
                    var weights: [Double] = []
                    var focused = 0
                    for child in children {
                        let offset = pins.count - start
                        try read(child, parent: destination, depth: depth + 1)
                        if pins.count > start + offset {
                            if split["focusItemID"] as? String == child { focused = offset }
                            weights.append(weightsByID[child] ?? 1)
                        }
                    }
                    if weights.count >= 2 {
                        splits.append(.init(members: start..<pins.count, focusedOffset: focused,
                                            stacked: split["layoutOrientation"] as? String == "vertical", weights: weights))
                    }
                } else {
                    for child in children { try read(child, parent: destination, depth: depth + 1) }
                }
            }
            try read(rootID, parent: nil, depth: 0)
            return (pins, folders, splits)
        }
        func container(_ kind: String, in space: [String: Any]) -> String? {
            for key in ["newContainerIDs", "containerIDs"] {
                let ids = space[key] as? [Any] ?? []
                for index in stride(from: 0, to: max(0, ids.count - 1), by: 2) {
                    let marker = ids[index]
                    if (marker as? String == kind || (marker as? [String: Any])?[kind] != nil),
                       let id = ids[index + 1] as? String, byID[id] != nil { return id }
                }
            }
            return nil
        }
        var result: [ImportedSpace] = []
        for item in rawSpaces.compactMap({ $0 as? [String: Any] }) {
            guard item["id"] as? String != nil || item["title"] as? String != nil else { continue }
            let pinned = try container("pinned", in: item).map { try contents($0, keepFolders: true) }
            let tabs = try container("unpinned", in: item).map { try contents($0, keepFolders: false) }
            let name = (item["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Space"
            let icon = (item["customInfo"] as? [String: Any])?["iconType"] as? [String: Any]
            result.append(ImportedSpace(id: item["id"] as? String ?? name, name: name,
                                        symbol: Self.spaceSymbol(icon: icon?["icon"] as? String, emoji: icon?["emoji_v2"] as? String, name: name),
                                        profileKey: profileKey(item["profile"]),
                                        pins: pinned?.pins ?? [], folders: pinned?.folders ?? [], tabs: tabs?.pins ?? [],
                                        pinSplits: pinned?.splits ?? [], tabSplits: tabs?.splits ?? []))
        }
        var top: [Link] = []
        var grouped: [String: [Link]] = [:]
        let topIDs = main["topAppsContainerIDs"] as? [Any] ?? []
        for (index, entry) in topIDs.enumerated() {
            guard let id = entry as? String else { continue }
            let links = try contents(id, keepFolders: false).pins
            top += links
            let key = index > 0 ? (profileKey(topIDs[index - 1]) ?? "") : ""
            grouped[key, default: []] += links
        }
        guard !result.isEmpty || !top.isEmpty || (allowEmpty && rawSpaces.isEmpty && topIDs.isEmpty) else {
            throw ImportError.invalidFile
        }
        spaces = result
        favorites = top
        favoritesByProfile = grouped
    }

    /// Arc's Markdown file records heading hierarchy and bare URLs, without tab roles or profile IDs.
    public init(markdown data: Data) throws {
        guard data.count <= Self.maximumBytes else { throw ImportError.tooLarge }
        guard let document = String(data: data, encoding: .utf8) else { throw ImportError.invalidFile }
        var result: [ImportedSpace] = []
        var name: String?
        var occurrences: [String: Int] = [:]
        var folders: [Folder] = []
        var path: [(level: Int, id: String)] = []
        var pins: [Link] = []
        var count = 0
        func finishSpace() {
            guard let name else { return }
            let occurrence = occurrences[name, default: 0] + 1
            occurrences[name] = occurrence
            let id = "markdown-\(occurrence)-\(name)"
            result.append(ImportedSpace(id: id, name: name, symbol: Self.spaceSymbol(icon: nil, emoji: nil, name: name),
                                        profileKey: nil, pins: pins, folders: folders, tabs: []))
        }
        for raw in document.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            count += 1
            guard count <= 5_000 else { throw ImportError.tooLarge }
            let level = line.prefix(while: { $0 == "#" }).count
            if level > 0 {
                let rest = line.dropFirst(level)
                guard rest.first == " ", level <= 64 else { throw ImportError.invalidFile }
                let heading = rest.trimmingCharacters(in: .whitespaces)
                if level == 1 {
                    finishSpace()
                    name = heading.isEmpty ? "Space" : heading
                    folders = []
                    pins = []
                    path = []
                } else {
                    guard name != nil else { throw ImportError.invalidFile }
                    while let last = path.last, last.level >= level { path.removeLast() }
                    let id = String(folders.count)
                    folders.append(Folder(id: id, name: heading.isEmpty ? "Folder" : heading,
                                          parentID: path.last?.id, isExpanded: nil))
                    path.append((level, id))
                }
            } else {
                guard name != nil, line.hasPrefix("- ") else { throw ImportError.invalidFile }
                let address = String(line.dropFirst(2))
                guard let url = URL(string: address), SpaceLinkArchive.Link.isSafeWebURL(url) else { continue }
                pins.append(Link(title: url.host() ?? address, url: url, folderID: path.last?.id))
            }
        }
        finishSpace()
        guard !result.isEmpty else { throw ImportError.invalidFile }
        spaces = result
        favorites = []
        favoritesByProfile = [:]
    }

    private static func folderIcon(_ type: [String: Any]?) -> String? {
        if let emoji = type?["emoji_v2"] as? String, let character = emoji.first {
            return String(character)
        }
        guard let icon = type?["icon"] as? String else { return nil }
        let symbol: String
        switch icon.lowercased() {
        case "construction": symbol = "hammer"
        case "code": symbol = "chevron.left.forwardslash.chevron.right"
        default:
            guard let known = namedSymbols[icon.lowercased()] else { return nil }
            symbol = known
        }
        return "symbol:" + symbol
    }

    private static let namedSymbols = ["construction": "chevron.left.forwardslash.chevron.right", "people": "heart",
                                       "star": "sparkles", "bulb": "lightbulb", "leaf": "leaf", "pizza": "cup.and.saucer"]

    /// Search's Arc icon families, adapted to the symbols Ark uses for Spaces.
    private static func spaceSymbol(icon: String?, emoji: String?, name: String) -> String {
        if let icon, let result = namedSymbols[icon.lowercased()] { return result }
        let groups: [(String, [String])] = [
            ("briefcase", ["💼", "👔", "📊", "📈", "🗂"]), ("building.2", ["🏢", "🏛", "🏙"]),
            ("house", ["🏠", "🏡", "🛋"]), ("desktopcomputer", ["🖥"]), ("laptopcomputer", ["💻"]),
            ("terminal", ["⌨", "🧑‍💻", "👨‍💻", "👩‍💻"]),
            ("chevron.left.forwardslash.chevron.right", ["🧑‍🔧", "🛠", "🔧", "⚙"]),
            ("sparkles", ["✨", "🤖", "🪄", "⭐", "🌟"]), ("brain.head.profile", ["🧠"]),
            ("lightbulb", ["💡"]), ("gamecontroller", ["🎮", "🕹", "👾"]),
            ("beach.umbrella", ["🏖", "🌴", "⛱", "🏝"]), ("cup.and.saucer", ["☕", "🍵", "🫖"]),
            ("music.note", ["🎵", "🎶", "🎧", "🎸", "🎹"]), ("film", ["🎬", "🍿", "📺", "🎥"]),
            ("paintpalette", ["🎨", "🖌", "🖍", "✏"]), ("camera", ["📷", "📸"]),
            ("book", ["📚", "📖", "📕", "📘", "📰"]), ("graduationcap", ["🎓", "🏫", "✍"]),
            ("cart", ["🛒", "🛍", "💸", "💰", "💳"]), ("airplane", ["✈", "🧳", "🌍", "🌎", "🌏", "🗺"]),
            ("dumbbell", ["🏋", "💪", "🏃", "⚽", "🏀"]), ("leaf", ["🌿", "🌱", "🍃", "🦋", "🌸", "🌳"]),
            ("heart", ["❤", "💖", "💕", "🥰", "😍"]),
        ]
        if let emoji {
            let bare = String(String.UnicodeScalarView(emoji.unicodeScalars.filter { $0.value != 0xFE0F }))
            if let result = groups.first(where: { $0.1.contains(bare) }) { return result.0 }
        }
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let names: [(String, [String])] = [
            ("briefcase", ["work", "job", "office", "boulot", "travail", "client"]),
            ("house", ["home", "perso", "personal", "maison", "family", "famille"]),
            ("chevron.left.forwardslash.chevron.right", ["code", "dev", "github", "eng"]),
            ("sparkles", ["ai", "gpt", "claude", "llm"]),
            ("graduationcap", ["school", "study", "studies", "course", "cours", "uni", "école"]),
            ("book", ["read", "lecture", "news", "research"]), ("paintpalette", ["design", "art", "creative", "figma"]),
            ("music.note", ["music", "musique"]), ("gamecontroller", ["game", "gaming", "jeu"]),
            ("cart", ["shop", "achat", "money", "finance"]), ("airplane", ["travel", "trip", "voyage"]),
            ("dumbbell", ["sport", "gym", "fitness"]), ("film", ["film", "movie", "video", "watch"]),
        ]
        return names.first { _, keys in keys.contains { key in words.contains { $0 == key || (key.count >= 4 && $0.hasPrefix(key)) } } }?.0 ?? "briefcase"
    }
}

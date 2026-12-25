import Foundation

/// Reads a transferred Arc StorableSidebar.json without importing browser state or credentials.
public struct ArcSidebarImport: Sendable {
    public struct Link: Codable, Sendable {
        public let title: String
        public let url: URL
        public let folderID: String?
        public var sourceID: String?
        public var customTitle: String?
        public var icon: String?
    }
    public struct Folder: Codable, Sendable {
        public let id: String
        public let name: String
        public let parentID: String?
        public let isExpanded: Bool?
        public var icon: String? = nil
    }
    /// Keep only counts, scoped to the same container as the imported items.
    /// A missing pane is counted once as a link, never again as a skipped tab.
    public struct Omissions: Codable, Sendable {
        public enum Reason: String, Codable, Sendable {
            case arcPage, extensionPage, blank, unsupported
        }
        public internal(set) var links: [Reason: Int] = [:]
        public internal(set) var documents = 0
        public internal(set) var easels = 0
        public internal(set) var welcomeItems = 0
        public internal(set) var incompleteSplits = 0
        public internal(set) var partialSplits = 0
        public internal(set) var adaptedSplits = 0
        var linkCount: Int { links.values.reduce(0, +) }

        mutating func reject(_ address: String?) {
            let reason: Reason
            switch address?.lowercased() {
            case nil, "", "about:blank": reason = .blank
            case let value? where value.hasPrefix("arc:"): reason = .arcPage
            case let value? where value.hasPrefix("chrome-extension:"): reason = .extensionPage
            default: reason = .unsupported
            }
            links[reason, default: 0] += 1
        }
    }
    public struct Split: Codable, Sendable {
        public let members: Range<Int>
        public let focusedOffset: Int
        public let stacked: Bool
        public let weights: [Double]
        /// Same pre-order divider tree as sync, with leaf IDs bound only after import.
        public var nestedDividers: [BrowserSyncSplit.Divider]?
    }

    private struct Region {
        var columns = 1
        var rows = 1
        var dividers: [BrowserSyncSplit.Divider] = []
        var shares: [Double] = [1]
        var focus = 0

        /// A child can occupy a single slot in this strip while containing several panes.
        static func strip(_ parts: [Region], weights: [Double], stacked: Bool) -> Region {
            var result = Region(columns: 0, rows: 0, shares: [])
            for (i, part) in parts.enumerated() {
                result.columns = stacked ? max(result.columns, part.columns) : result.columns + part.columns
                result.rows = stacked ? result.rows + part.rows : max(result.rows, part.rows)
                if i < parts.count - 1 {
                    let fraction = weights[i] / weights[i...].reduce(0, +)
                    result.dividers.append(.init(leftCount: part.shares.count, stacked: stacked,
                                                 fraction: min(0.85, max(0.15, fraction))))
                }
                result.dividers += part.dividers
                let total = part.shares.reduce(0, +)
                result.shares += part.shares.map { $0 / total * weights[i] }
            }
            return result
        }
    }
    public struct ImportedSpace: Codable, Sendable {
        public let id: String
        public let name: String
        /// Ark emoji identifier or the closest SF Symbol.
        public let symbol: String
        /// Arc's custom profile directory identifier; nil denotes its default profile.
        public let profileKey: String?
        public let pins: [Link]
        public let folders: [Folder]
        public let tabs: [Link]
        public var pinSplits: [Split] = []
        public var tabSplits: [Split] = []
        public var theme: Theme?
        public var skippedPins = 0
        public var skippedTabs = 0
        public var pinOmissions: Omissions?
        public var tabOmissions: Omissions?
    }
    public enum ImportError: LocalizedError {
        case tooLarge, tooManyItems, tooDeep, invalidFile
        public var errorDescription: String? {
            switch self {
            case .tooLarge: "This Arc file exceeds the import size limit."
            case .tooManyItems: "This Arc sidebar contains too many items to import."
            case .tooDeep: "The Arc sidebar is nested too deeply. Move some folders closer to the top level and try again."
            case .invalidFile: "Choose an Arc StorableSidebar.json file containing Spaces or favourites."
            }
        }
    }

    public static let maximumBytes = 20 * 1_024 * 1_024
    // Arc stores split groups, folders and profile containers as items too.
    // Bound total traversal across Spaces, including repeated references from different roots.
    private static let sidebarItemBudget = 20_000
    public let spaces: [ImportedSpace]
    public let favorites: [Link]
    /// Top apps grouped by Arc profile. The empty key denotes the default profile.
    public let favoritesByProfile: [String: [Link]]
    public private(set) var skippedFavorites: [String: Int] = [:]
    public private(set) var favoriteOmissions: [String: [Omissions]] = [:]

    public init(data: Data, allowEmpty: Bool = false) throws {
        guard data.count <= Self.maximumBytes else { throw ImportError.tooLarge }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let containers = (root["sidebar"] as? [String: Any])?["containers"] as? [Any],
              let main = containers.compactMap({ $0 as? [String: Any] }).first(where: { $0["spaces"] is [Any] }),
              let rawSpaces = main["spaces"] as? [Any] else {
            throw ImportError.invalidFile
        }
        try self.init(rawSpaces: rawSpaces, rawItems: main["items"] as? [Any] ?? [],
                      topIDs: main["topAppsContainerIDs"] as? [Any] ?? [], allowEmpty: allowEmpty,
                      itemBudget: Self.sidebarItemBudget)
    }

    /// A shared snapshot has its own item graph. Its author's profile and tab
    /// identities must never select a local profile or move a live sidebar tab.
    public static func archivedSpace(_ payload: [String: Any], id: String) throws -> ImportedSpace {
        guard !id.isEmpty, var space = payload["space"] as? [String: Any],
              let items = payload["items"] as? [Any] else { throw ImportError.invalidFile }
        guard id.utf8.count <= 1_024, items.count <= 10_000 else { throw ImportError.tooLarge }
        space["id"] = id
        space.removeValue(forKey: "profile")
        let parsed = try Self(rawSpaces: [space], rawItems: items, topIDs: [],
                              allowEmpty: false, itemBudget: 5_000, sourcePrefix: id + ":")
        guard let result = parsed.spaces.first,
              Set(result.pins.compactMap(\.sourceID)).isDisjoint(with: result.tabs.compactMap(\.sourceID)),
              !result.pins.isEmpty || !result.tabs.isEmpty || !result.folders.isEmpty else {
            throw ImportError.invalidFile
        }
        return result
    }

    private init(rawSpaces: [Any], rawItems: [Any], topIDs: [Any],
                 allowEmpty: Bool, itemBudget: Int, sourcePrefix: String = "") throws {
        let items = rawItems.compactMap { $0 as? [String: Any] }
        func profileKey(_ value: Any?) -> String? {
            guard let custom = (value as? [String: Any])?["custom"] as? [String: Any] else { return nil }
            let inner = custom["_0"] as? [String: Any] ?? custom
            guard let raw = inner["directoryBasename"] as? String else { return nil }
            return raw.isEmpty ? nil : raw
        }
        let byID = Dictionary(items.compactMap { item in (item["id"] as? String).map { ($0, item) } },
                              uniquingKeysWith: { first, _ in first })
        var budget = itemBudget
        func contents(_ rootID: String, keepFolders: Bool) throws -> (pins: [Link], folders: [Folder], splits: [Split], skipped: Omissions) {
            var pins: [Link] = [], folders: [Folder] = []
            var splits: [Split] = []
            var skipped = Omissions()
            var visited = Set<String>()
            // Arc can nest lists and split views to the depth limit. Keep one frame per
            // open container on the heap instead of using the Swift worker thread's stack.
            struct Frame {
                let id: String
                let destination: String?
                let children: [String]
                let split: [String: Any]?
                let start: Int
                let firstGroup: Int
                var index = 0
                var parts: [(id: String, region: Region)] = []
            }
            func finish(_ frame: Frame, split: [String: Any], inSplit: Bool) -> Region? {
                let factors = split["itemWidthFactors"] as? [Any] ?? []
                var weightsByID: [String: Double] = [:]
                for index in stride(from: 0, to: max(0, factors.count - 1), by: 2) {
                    if let key = factors[index] as? String, let weight = factors[index + 1] as? Double,
                       weight.isFinite, weight > 0 { weightsByID[key] = weight }
                }
                // Leave any valid inner groups intact when their parent cannot be represented.
                let members = frame.start..<pins.count
                let parts = frame.parts.map { $0.region }
                guard (2...6).contains(members.count), parts.count >= 2,
                      parts.reduce(0, { $0 + $1.shares.count }) == members.count,
                      pins[members].allSatisfy({ $0.folderID == frame.destination }) else {
                    skipped.incompleteSplits += 1
                    return parts.count == 1 && parts.first?.shares.count == members.count ? parts.first : nil
                }
                if parts.count < frame.children.count { skipped.partialSplits += 1 }
                let stacked = split["layoutOrientation"] as? String == "vertical"
                let nested = parts.count != members.count
                // Partial percentage factors are common inside nested groups. Give missing
                // slots a typical sibling's share, while preserving existing flat imports.
                let factorsBySlot = frame.parts.map { weightsByID[$0.id] }
                let known = factorsBySlot.compactMap { $0 }
                let fallback = (inSplit || nested) && !known.isEmpty ? known.reduce(0, +) / Double(known.count) : 1
                let weights = factorsBySlot.map { $0 ?? fallback }
                var region = Region.strip(parts, weights: weights, stacked: stacked)
                if nested && (region.columns > 3 || region.rows > 2) {
                    // Wrap the leaves without splitting up the last nested pair when possible.
                    let vertical = parts.last?.dividers.first?.stacked ?? stacked
                    let width = vertical ? 2 : 3
                    let bands = stride(from: 0, to: members.count, by: width).map { i in
                        let band = Array(region.shares[i..<min(i + width, members.count)])
                        return Region.strip(Array(repeating: Region(), count: band.count), weights: band, stacked: vertical)
                    }
                    region = Region.strip(bands, weights: bands.map { $0.shares.reduce(0, +) }, stacked: !vertical)
                    skipped.adaptedSplits += 1
                }
                region.focus = parts[0].focus
                if let focus = split["focusItemID"] as? String {
                    let target = sourcePrefix + focus
                    if let leaf = pins[members].firstIndex(where: { $0.sourceID == target }) {
                        region.focus = leaf - frame.start
                    } else if let i = frame.parts.firstIndex(where: { $0.id == focus }) {
                        region.focus = parts.prefix(i).reduce(parts[i].focus) { $0 + $1.shares.count }
                    }
                }
                splits.removeSubrange(frame.firstGroup...)
                splits.append(.init(members: members, focusedOffset: region.focus,
                                    stacked: stacked, weights: region.shares,
                                    nestedDividers: nested ? region.dividers : nil))
                return region
            }
            var stack = [Frame(id: "", destination: nil, children: [rootID], split: nil, start: 0, firstGroup: 0)]
            while !stack.isEmpty {
                let parentIndex = stack.count - 1
                let index = stack[parentIndex].index
                if index == stack[parentIndex].children.count {
                    let frame = stack.removeLast()
                    let inSplit = stack.last?.split != nil
                    if let split = frame.split, let region = finish(frame, split: split, inSplit: inSplit), inSplit {
                        stack[stack.count - 1].parts.append((frame.id, region))
                    }
                    continue
                }
                let id = stack[parentIndex].children[index]
                let parent = stack[parentIndex].destination
                let depth = parentIndex
                stack[parentIndex].index += 1
                guard visited.insert(id).inserted, let item = byID[id] else { continue }
                guard depth < 64 else { throw ImportError.tooDeep }
                guard budget > 0 else { throw ImportError.tooManyItems }
                budget -= 1
                let payload = item["data"] as? [String: Any]
                if let tab = payload?["tab"] as? [String: Any] {
                    guard let address = tab["savedURL"] as? String, let url = URL(string: address),
                          SpaceLinkArchive.Link.isSafeWebURL(url) else {
                        skipped.reject(tab["savedURL"] as? String)
                        continue
                    }
                    let custom = (item["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    let info = (tab["customInfo"] ?? item["customInfo"]) as? [String: Any]
                    let icon = Self.folderIcon(info?["iconType"] as? [String: Any])
                    pins.append(Link(title: custom ?? tab["savedTitle"] as? String ?? "",
                                     url: url, folderID: parent, sourceID: sourcePrefix + id, customTitle: custom,
                                     icon: icon.map { $0.hasPrefix("symbol:") ? $0 : "emoji:" + $0 }))
                    if stack[parentIndex].split != nil { stack[parentIndex].parts.append((id, Region())) }
                    continue
                }
                if payload?["arcDocument"] != nil { skipped.documents += 1 }
                if payload?["easel"] != nil { skipped.easels += 1 }
                if payload?["welcomeToArc"] != nil { skipped.welcomeItems += 1 }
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
                stack.append(Frame(id: id, destination: destination, children: children,
                                   split: payload?["splitView"] as? [String: Any],
                                   start: pins.count, firstGroup: splits.count))
            }
            return (pins, folders, splits, skipped)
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
            let info = item["customInfo"] as? [String: Any]
            let icon = info?["iconType"] as? [String: Any]
            result.append(ImportedSpace(id: item["id"] as? String ?? name, name: name,
                                        symbol: Self.spaceSymbol(icon),
                                        profileKey: profileKey(item["profile"]),
                                        pins: pinned?.pins ?? [], folders: pinned?.folders ?? [], tabs: tabs?.pins ?? [],
                                        pinSplits: pinned?.splits ?? [], tabSplits: tabs?.splits ?? [],
                                        theme: Theme(info?["windowTheme"] as? [String: Any]),
                                        skippedPins: pinned?.skipped.linkCount ?? 0, skippedTabs: tabs?.skipped.linkCount ?? 0,
                                        pinOmissions: pinned?.skipped, tabOmissions: tabs?.skipped))
        }
        var top: [Link] = []
        var grouped: [String: [Link]] = [:]
        for (index, entry) in topIDs.enumerated() {
            guard let id = entry as? String else { continue }
            let links = try contents(id, keepFolders: false)
            top += links.pins
            let key = index > 0 ? (profileKey(topIDs[index - 1]) ?? "") : ""
            grouped[key, default: []] += links.pins
            skippedFavorites[key, default: 0] += links.skipped.linkCount
            favoriteOmissions[key, default: []].append(links.skipped)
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
            result.append(ImportedSpace(id: id, name: name, symbol: Self.markdownSymbol(for: name),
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

    private static func emoji(_ type: [String: Any]?) -> String? {
        if let text = type?["emoji_v2"] as? String, let first = text.first { return String(first) }
        if let code = type?["emoji"] as? UInt32, let scalar = Unicode.Scalar(code) { return String(scalar) }
        return nil
    }

    private static func folderIcon(_ type: [String: Any]?) -> String? {
        if let emoji = emoji(type) { return emoji }
        guard let icon = type?["icon"] as? String else { return nil }
        let symbol: String
        switch icon.lowercased() {
        case "construction": symbol = "hammer"
        case "code", "github": symbol = "chevron.left.forwardslash.chevron.right"
        default:
            guard let known = namedSymbols[icon.lowercased()] else { return nil }
            symbol = known
        }
        return "symbol:" + symbol
    }

    private static let namedSymbols = [
        "flag": "flag.fill", "planet": "globe", "code": "chevron.left.forwardslash.chevron.right",
        "construction": "hammer.fill", "people": "person.2.fill", "star": "sparkles",
        "bulb": "lightbulb", "leaf": "leaf", "pizza": "cup.and.saucer",
        "book": "book.fill", "bookmark": "bookmark.fill", "terminal": "terminal.fill",
        "airplane": "airplane", "square": "square.fill", "video": "video.fill",
    ]

    // In a sidebar snapshot, no icon means the default. A Space name isn't an icon choice.
    private static func spaceSymbol(_ type: [String: Any]?) -> String {
        if let emoji = emoji(type) { return "emoji:" + emoji }
        if let icon = type?["icon"] as? String, let symbol = namedSymbols[icon.lowercased()] { return symbol }
        return "circle.fill"
    }

    /// Markdown exports contain headings but no icon metadata.
    private static func markdownSymbol(for name: String) -> String {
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

extension ArcSidebarImport {
    /// Arc stores RGB stops in a tagged style. Ark uses a hue/shade for a solid
    /// theme and up to three sRGB stops for a gradient.
    public struct Theme: Codable, Sendable, Equatable {
        public let gradient: SpaceGradient?
        public let hue: Double
        public let shade: Double
        public let appearance: String?

        fileprivate init?(_ value: [String: Any]?) {
            typealias Object = [String: Any]
            func object(_ root: Object?, _ path: String...) -> Object? {
                path.reduce(root) { $0?[$1] as? Object }
            }
            let background = object(value, "background", "single", "_0")
            let color = object(background, "style", "color", "_0")
            let blend = object(color, "blendedGradient", "_0")
            let solid = object(color, "blendedSingleColor", "_0", "color")
            let palette = object(value, "primaryColorPalette", "midTone")
            func rgb(_ raw: Object?) -> [Double]? {
                guard let raw, (raw["alpha"] as? Double ?? 1) > 0 else { return nil }
                let channels = ["red", "green", "blue"].compactMap { raw[$0] as? Double }
                guard channels.count == 3, channels.allSatisfy(\.isFinite) else { return nil }
                return channels.map { min(1, max(0, $0)) }
            }
            let stops = (blend?["baseColors"] as? [Object] ?? []).compactMap(rgb)
            guard let base = stops.first ?? rgb(solid) ?? rgb(palette),
                  let high = base.max(), let low = base.min() else { return nil }
            let delta = high - low
            let h: Double
            if delta == 0 { h = 0 }
            else if high == base[0] { h = (base[1] - base[2]) / delta }
            else if high == base[1] { h = 2 + (base[2] - base[0]) / delta }
            else { h = 4 + (base[0] - base[1]) / delta }
            hue = (h * 60 + 360).truncatingRemainder(dividingBy: 360)
            shade = 1 - (high + low) / 2
            let hex = stops.map { "#" + $0.map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined() }
            let noise = object(blend, "modifiers")?["noiseFactor"] as? Double ?? 0
            gradient = SpaceGradient(colours: hex, angle: blend?["angle"] as? Double ?? 135, grain: noise > 0)
            let mode = background?["contentOverBackgroundAppearance"] as? String
            appearance = mode == "light" || mode == "dark" ? mode : nil
        }
    }
}

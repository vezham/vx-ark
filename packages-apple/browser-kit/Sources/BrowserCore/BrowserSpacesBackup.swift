import Foundation
import Suggest

private struct SpacesBackup: Codable {
    struct SpaceEntry: Codable {
        let links: SpaceLinkArchive
        let symbol: String?
        let colorIndex: Int?
        let gradient: SpaceGradient?
        let themeHue: Double?
        let themeShade: Double?
        let appearance: String?
        let order: Int?
        var safe: Bool {
            (symbol.map { !$0.isEmpty && $0.count <= 100 } ?? true)
                && (colorIndex.map { (-10000...10000).contains($0) } ?? true)
                && (themeHue.map { $0.isFinite && (0...360).contains($0) } ?? true)
                && (themeShade.map { $0.isFinite && (0...1).contains($0) } ?? true)
                && (appearance.map { $0 == "light" || $0 == "dark" } ?? true)
                && (order.map { (0...10000).contains($0) } ?? true)
        }

        @MainActor init?(_ space: Space, profileName: String?, order: Int) {
            guard let links = SpaceLinkArchive(space: space, websiteProfileName: profileName) else { return nil }
            self.links = links
            symbol = space.symbol
            colorIndex = space.colorIndex
            gradient = space.gradient
            themeHue = space.themeHue
            themeShade = space.themeShade
            appearance = space.appearance
            self.order = order
        }

        init(from decoder: any Decoder) throws {
            if let container = try? decoder.container(keyedBy: CodingKeys.self), container.contains(.links) {
                links = try container.decode(SpaceLinkArchive.self, forKey: .links)
                symbol = try container.decodeIfPresent(String.self, forKey: .symbol)
                colorIndex = try container.decodeIfPresent(Int.self, forKey: .colorIndex)
                gradient = try? container.decodeIfPresent(SpaceGradient.self, forKey: .gradient)
                themeHue = try container.decodeIfPresent(Double.self, forKey: .themeHue)
                themeShade = try container.decodeIfPresent(Double.self, forKey: .themeShade)
                appearance = try container.decodeIfPresent(String.self, forKey: .appearance)
                order = try container.decodeIfPresent(Int.self, forKey: .order)
            } else {
                links = try SpaceLinkArchive(from: decoder)
                gradient = nil; symbol = nil; colorIndex = nil; themeHue = nil; themeShade = nil; appearance = nil; order = nil
            }
        }
    }
    struct FavoriteLink: Codable {
        let title: String
        let url: URL
        let customName: String?
        let customIcon: String?
        let split: FavoriteSplit?

        var safe: Bool {
            guard SpaceLinkArchive.Link.isSafeWebURL(url) else { return false }
            guard let split else { return true }
            func dimensions(_ node: FavoriteSplit.Layout) -> (columns: Int, rows: Int)? {
                switch node {
                case .page: return (1, 1)
                case let .divided(stacked, fraction, first, second):
                    guard fraction > 0, fraction < 1,
                          let a = dimensions(first), let b = dimensions(second) else { return nil }
                    let columns = stacked ? max(a.columns, b.columns) : a.columns + b.columns
                    let rows = stacked ? a.rows + b.rows : max(a.rows, b.rows)
                    return columns <= 3 && rows <= 2 ? (columns, rows) : nil
                }
            }
            guard dimensions(split.layout) != nil else { return false }
            let panes = split.layout.urls
            return panes.count >= 2 && panes.first == url && panes.indices.contains(split.focusedIndex)
                && panes.allSatisfy(SpaceLinkArchive.Link.isSafeWebURL)
        }
    }
    struct Profile: Codable {
        let name: String?
        let favorites: [FavoriteLink]
        let spaces: [SpaceEntry]
    }
    let format: String
    let version: Int
    let profiles: [Profile]

    func validate() throws {
        guard format == "ark-spaces", version == 1, profiles.count <= 100,
              profiles.reduce(0, { $0 + $1.spaces.count }) <= 500,
              profiles.allSatisfy({ $0.favorites.count <= 5000 && $0.favorites.allSatisfy(\.safe)
                  && $0.spaces.allSatisfy(\.safe) && ($0.name.map { WebsiteProfile(name: $0) != nil } ?? true) }) else {
            throw SpaceLinkArchive.InvalidArchive.invalidLink
        }
    }
}

/// Search's portable JSON contains links and local organization, never website data.
private struct SearchSpacesBackup: Decodable {
    struct Link: Decodable { let title: String; let url: String; let folder: String?; let group: String?; let listed: Bool? }
    struct Group: Decodable { let id: String; let name: String }
    struct Folder: Decodable { let id: String; let name: String; let parent: String?; let feed: String?; let items: [Link]? }
    struct Space: Decodable {
        let name: String
        let colour: Int
        let gradient: SpaceGradient?
        let icon: String?
        let pins: [Link]
        let folders: [Folder]
        let tabs: [Link]
        let groups: [Group]

        private enum CodingKeys: String, CodingKey { case name, colour, gradient, icon, pins, folders, tabs, groups }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            name = try fields.decode(String.self, forKey: .name)
            colour = try fields.decode(Int.self, forKey: .colour)
            gradient = try? fields.decode(SpaceGradient.self, forKey: .gradient)
            icon = try fields.decodeIfPresent(String.self, forKey: .icon)
            pins = try fields.decode([Link].self, forKey: .pins)
            folders = try fields.decode([Folder].self, forKey: .folders)
            tabs = try fields.decode([Link].self, forKey: .tabs)
            groups = try fields.decodeIfPresent([Group].self, forKey: .groups) ?? []
        }
    }
    struct Profile: Decodable { let name: String; let everySpace: [Link]; let spaces: [Space] }
    let format: String
    let version: Int
    let profiles: [Profile]

    func arkBackup(cachedArticles: inout [UUID: [LiveFolderFeed.Article]]) throws -> SpacesBackup {
        guard format == "search-spaces", version == 1, profiles.count <= 100,
              profiles.reduce(0, { $0 + $1.spaces.count }) <= 500 else {
            throw SpaceLinkArchive.InvalidArchive.unsupportedVersion
        }
        func link(_ value: Link, folders: [String: String] = [:], pinned: Bool = false) -> [String: Any]? {
            guard let url = URL(string: value.url),
                  let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = url.host(), !host.isEmpty, url.user == nil, url.password == nil else { return nil }
            var result: [String: Any] = ["title": value.title, "url": url.absoluteString]
            if let folder = value.folder.flatMap({ folders[$0] }) { result["pinFolderID"] = folder }
            if pinned {
                result["pinnedHomeURL"] = url.absoluteString
                result["pinAsRow"] = value.listed
            }
            return result
        }
        var output: [[String: Any]] = []
        var order = 0
        for profile in profiles {
            guard WebsiteProfile(name: profile.name) != nil, profile.everySpace.count <= 5000 else {
                throw SpaceLinkArchive.InvalidArchive.invalidLink
            }
            var spaces: [[String: Any]] = []
            for space in profile.spaces {
                guard space.groups.count <= 5000, space.folders.count <= 5000,
                      space.pins.count + space.tabs.count <= 5000 else {
                    throw SpaceLinkArchive.InvalidArchive.tooLarge
                }
                var ids: [String: String] = [:]
                for folder in space.folders {
                    guard !folder.id.isEmpty, ids[folder.id] == nil else { throw SpaceLinkArchive.InvalidArchive.invalidLink }
                    ids[folder.id] = UUID().uuidString
                }
                let parents = Dictionary(uniqueKeysWithValues: space.folders.map { ($0.id, $0.parent) })
                var validatedAncestors = Set<String>()
                var folders: [[String: Any]] = []
                for folder in space.folders {
                    var visited: Set<String> = [folder.id]
                    var parent = folder.parent
                    while let current = parent, ids[current] != nil, !validatedAncestors.contains(current) {
                        guard visited.insert(current).inserted else { throw SpaceLinkArchive.InvalidArchive.invalidLink }
                        parent = parents[current] ?? nil
                    }
                    validatedAncestors.formUnion(visited)
                    guard let folderID = ids[folder.id] else { throw SpaceLinkArchive.InvalidArchive.invalidLink }
                    var record: [String: Any] = ["id": folderID, "name": folder.name, "isCollapsed": false]
                    if let id = folder.parent.flatMap({ ids[$0] }) { record["parentID"] = id }
                    if let feed = folder.feed, let url = LiveFolderFeed.webURL(feed) {
                        record["feed"] = ["source": url.absoluteString, "title": folder.name, "articles": []]
                        if let items = folder.items, let id = UUID(uuidString: folderID) {
                            var seen = Set<URL>()
                            var articles: [LiveFolderFeed.Article] = []
                            for item in items {
                                guard let url = LiveFolderFeed.webURL(item.url), seen.insert(url).inserted else { continue }
                                articles.append(.init(title: item.title.isEmpty ? url.absoluteString : item.title, url: url))
                                if articles.count == LiveFolderFeed.articleLimit { break }
                            }
                            cachedArticles[id] = articles
                        }
                    }
                    folders.append(record)
                }
                var groups: [String: TodayTabGroup] = [:]
                for group in space.groups where !group.id.isEmpty && groups[group.id] == nil {
                    groups[group.id] = TodayTabGroup(name: group.name)
                }
                let tabs = space.tabs.compactMap { tab -> [String: Any]? in
                    guard var result = link(tab) else { return nil }
                    if let id = tab.group, let group = groups[id] {
                        result["todayGroup"] = ["id": group.id.uuidString, "name": group.name]
                    }
                    return result
                }
                let archive: [String: Any] = ["version": 1, "name": space.name,
                    "pinned": space.pins.compactMap { link($0, folders: ids, pinned: true) },
                    "today": tabs, "pinFolders": folders]
                var entry: [String: Any] = ["links": archive, "colorIndex": max(-10000, min(10000, space.colour)), "order": order]
                if let gradient = space.gradient {
                    entry["gradient"] = ["colours": gradient.colours, "angle": gradient.angle, "grain": gradient.grain] as [String: Any]
                }
                if let icon = space.icon, !icon.isEmpty, icon.count <= 100 { entry["symbol"] = icon }
                spaces.append(entry)
                order += 1
            }
            output.append(["name": profile.name, "favorites": profile.everySpace.compactMap { link($0) }, "spaces": spaces])
        }
        let data = try JSONSerialization.data(withJSONObject: ["format": "ark-spaces", "version": 1, "profiles": output])
        let backup = try JSONDecoder().decode(SpacesBackup.self, from: data)
        try backup.validate()
        return backup
    }
}

private enum SpacesBackupExportError: LocalizedError {
    case missingProfile(String)

    var errorDescription: String? {
        switch self {
        case .missingProfile(let space):
            "The website profile for \(space) is missing. Assign a profile in Spaces settings, then try again."
        }
    }
}

public struct BrowserSpacesBackup: Sendable {
    private let backup: SpacesBackup
    private let cachedArticles: [UUID: [LiveFolderFeed.Article]]

    @MainActor public static func encode(spaces exportSpaces: [Space], websiteProfiles: [WebsiteProfile],
                                         favoritesByProfile: [String: [Favorite]]) throws -> Data {
        let profiles: [(UUID?, String?)] = [(nil, nil)] + websiteProfiles.map { ($0.id, $0.name) }
        let knownProfiles = Set(websiteProfiles.map(\.id))
        if let orphan = exportSpaces.first(where: { space in
            !space.isPrivate && (space.websiteProfileID.map { !knownProfiles.contains($0) } ?? false)
        }) { throw SpacesBackupExportError.missingProfile(orphan.name) }
        let backup = SpacesBackup(format: "ark-spaces", version: 1, profiles: profiles.compactMap { id, name in
            let spaces = exportSpaces.enumerated().compactMap { index, space in
                space.websiteProfileID == id ? SpacesBackup.SpaceEntry(space, profileName: name, order: index) : nil
            }
            let favorites = (favoritesByProfile[FavoriteProfileKey.key(for: id)] ?? []).sorted { $0.order < $1.order }.map { SpacesBackup.FavoriteLink(title: $0.title, url: $0.url, customName: $0.customName, customIcon: $0.customIcon, split: $0.split) }
                .filter(\.safe)
            return spaces.isEmpty && favorites.isEmpty ? nil : SpacesBackup.Profile(name: name, favorites: favorites, spaces: spaces)
        })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(backup)
        guard data.count <= 10 * 1024 * 1024 else { throw SpaceLinkArchive.InvalidArchive.tooLarge }
        // Reuse the import validation, including each nested SpaceLinkArchive's decoder.
        let decoded = try JSONDecoder().decode(SpacesBackup.self, from: data)
        try decoded.validate()
        return data
    }

    public static func read(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 10 * 1024 * 1024 + 1) ?? Data()
        guard data.count <= 10 * 1024 * 1024 else { throw SpaceLinkArchive.InvalidArchive.tooLarge }
        return data
    }

    /// Read and validate a selected backup without holding the UI thread.
    public static func readSelectedFile(_ url: URL) async throws -> Self {
        try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try Self(data: read(url))
        }.value
    }

    public init(data: Data) throws {
        guard data.count <= 10 * 1024 * 1024 else { throw SpaceLinkArchive.InvalidArchive.tooLarge }
        let decoder = JSONDecoder()
        var articles: [UUID: [LiveFolderFeed.Article]] = [:]
        if let search = try? decoder.decode(SearchSpacesBackup.self, from: data), search.format == "search-spaces" {
            backup = try search.arkBackup(cachedArticles: &articles)
        } else {
            backup = try decoder.decode(SpacesBackup.self, from: data)
        }
        try backup.validate()
        cachedArticles = articles
    }

    /// Append a restored tile, keeping existing tiles and their order on repeated imports.
    @discardableResult
    public static func appendFavorite(_ favorite: Favorite, to items: inout [Favorite]) -> Bool {
        let duplicate = items.contains { existing in
            if let split = favorite.split {
                return existing.split == split && existing.displayName == favorite.displayName && existing.customIcon == favorite.customIcon
            }
            return existing.split == nil && URLNormalizer.key(for: existing.url) == URLNormalizer.key(for: favorite.url)
        }
        guard !duplicate else { return false }
        var appended = favorite
        appended.order = (items.map(\.order).max() ?? -1) + 1
        items.append(appended)
        return true
    }

    @MainActor public func restore(existingProfiles: [WebsiteProfile], spaceCount: Int,
                                   windowKey: UUID? = nil) throws -> (profiles: [WebsiteProfile],
        favorites: [(url: URL, title: String, profileID: UUID?)], spaces: [Space]) {
        let result = try restoreWithFavoriteDetails(existingProfiles: existingProfiles, spaceCount: spaceCount, windowKey: windowKey)
        return (result.profiles, result.favorites.map { ($0.favorite.url, $0.favorite.customName ?? $0.favorite.title, $0.profileID) }, result.spaces)
    }

    @MainActor public func restoreWithFavoriteDetails(existingProfiles: [WebsiteProfile], spaceCount: Int,
                                          windowKey: UUID? = nil) throws -> (profiles: [WebsiteProfile],
        favorites: [(favorite: Favorite, profileID: UUID?)], spaces: [Space]) {
        var profiles = existingProfiles
        var plans: [(SpacesBackup.Profile, UUID?)] = []
        for profile in backup.profiles {
            let profileID: UUID?
            if let name = profile.name {
                let base = String("Imported \(name)".prefix(70))
                let existing = Set(profiles.map { $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) })
                var candidate = base
                var suffix = 2
                while existing.contains(candidate.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)) {
                    let ending = " \(suffix)"
                    candidate = String(base.prefix(80 - ending.count)) + ending
                    suffix += 1
                }
                guard let imported = WebsiteProfile(name: candidate) else { throw SpaceLinkArchive.InvalidArchive.invalidLink }
                profiles.append(imported)
                profileID = imported.id
            } else { profileID = nil }
            plans.append((profile, profileID))
        }
        var favorites: [(favorite: Favorite, profileID: UUID?)] = []
        var restoredSpaces: [(order: Int?, sequence: Int, space: Space)] = []
        for (profile, profileID) in plans {
            for (order, link) in profile.favorites.enumerated() {
                var favorite = Favorite(url: link.url, title: link.title, customName: link.customName, customIcon: link.customIcon, order: order)
                favorite.split = link.split
                favorites.append((favorite, profileID))
            }
            for entry in profile.spaces {
                let space = entry.links.makeSpace(colorIndex: entry.colorIndex ?? spaceCount, websiteProfileID: profileID, windowKey: windowKey, cachedArticles: cachedArticles)
                if let symbol = entry.symbol, !symbol.isEmpty, symbol.count <= 100 { space.symbol = symbol }
                space.gradient = entry.gradient
                space.themeHue = entry.themeHue
                space.themeShade = entry.themeShade
                if entry.appearance == "light" || entry.appearance == "dark" { space.appearance = entry.appearance }
                restoredSpaces.append((entry.order, restoredSpaces.count, space))
            }
        }
        restoredSpaces.sort { left, right in
            (left.order ?? left.sequence, left.sequence) < (right.order ?? right.sequence, right.sequence)
        }
        return (profiles, favorites, restoredSpaces.map(\.space))
    }
}

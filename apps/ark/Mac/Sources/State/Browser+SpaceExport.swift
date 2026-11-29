import AppKit
import BrowserCore
import UniformTypeIdentifiers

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
        var safe: Bool {
            guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = url.host(), !host.isEmpty else { return false }
            return url.user == nil && url.password == nil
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
    struct Link: Decodable { let title: String; let url: String; let folder: String?; let group: String? }
    struct Group: Decodable { let id: String; let name: String }
    struct Folder: Decodable { let id: String; let name: String; let parent: String?; let feed: String? }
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

    func arkBackup() throws -> SpacesBackup {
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
            if pinned { result["pinnedHomeURL"] = url.absoluteString }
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
                guard space.groups.count <= 5000, space.folders.count <= 5000, space.pins.count + space.tabs.count <= 5000 else {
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
                    if let feed = folder.feed, let url = URL(string: feed),
                       let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                       url.host()?.isEmpty == false, url.user == nil, url.password == nil {
                        record["feed"] = ["source": url.absoluteString, "title": folder.name, "articles": []]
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

extension Browser {
    func allSpacesBackupData() throws -> Data {
        let profiles: [(UUID?, String?)] = [(nil, nil)] + library.settings.websiteProfiles.map { ($0.id, $0.name) }
        let knownProfiles = Set(library.settings.websiteProfiles.map(\.id))
        let exportSpaces = library.regularSpaces.filter { $0.id != Preferences.agentSpaceID }
        if let orphan = library.regularSpaces.first(where: { space in
            space.id != Preferences.agentSpaceID && (space.websiteProfileID.map { !knownProfiles.contains($0) } ?? false)
        }) { throw SpacesBackupExportError.missingProfile(orphan.name) }
        let backup = SpacesBackup(format: "ark-spaces", version: 1, profiles: profiles.compactMap { id, name in
            let spaces = exportSpaces.enumerated().compactMap { index, space in
                space.websiteProfileID == id ? SpacesBackup.SpaceEntry(space, profileName: name, order: index) : nil
            }
            let favorites = library.sortedFavorites(for: id).map { SpacesBackup.FavoriteLink(title: $0.customName ?? $0.title, url: $0.url) }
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

    func exportAllSpacesBackup() {
        guard let window = nsWindow, window.attachedSheet == nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Ark Spaces.json"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                guard let self else { return }
                try self.allSpacesBackupData().write(to: url, options: .atomic)
                self.showToast("Spaces exported")
            } catch let error as SpacesBackupExportError {
                self?.showToast(error.localizedDescription)
            } catch { self?.showToast("Couldn’t export Spaces") }
        }
    }

    func importAllSpacesBackup() {
        guard let window = nsWindow, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            do {
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: 10 * 1024 * 1024 + 1) ?? Data()
                guard data.count <= 10 * 1024 * 1024 else { throw SpaceLinkArchive.InvalidArchive.tooLarge }
                try self.restoreAllSpacesBackup(data)
                showToast("Spaces imported")
            } catch { showToast("Couldn’t import Spaces") }
        }
    }

    func restoreAllSpacesBackup(_ data: Data) throws {
                guard data.count <= 10 * 1024 * 1024 else { throw SpaceLinkArchive.InvalidArchive.tooLarge }
                let decoder = JSONDecoder()
                let backup: SpacesBackup
                if let search = try? decoder.decode(SearchSpacesBackup.self, from: data), search.format == "search-spaces" {
                    backup = try search.arkBackup()
                } else {
                    backup = try decoder.decode(SpacesBackup.self, from: data)
                }
                try backup.validate()
                var profiles = library.settings.websiteProfiles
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
                library.settings.websiteProfiles = profiles
                var restoredSpaces: [(order: Int?, sequence: Int, space: Space)] = []
                for (profile, profileID) in plans {
                    for favorite in profile.favorites { library.addFavorite(url: favorite.url, title: favorite.title, profileID: profileID) }
                    for entry in profile.spaces {
                        let space = entry.links.makeSpace(colorIndex: entry.colorIndex ?? library.regularSpaces.count, websiteProfileID: profileID, windowKey: windowKey)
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
                for item in restoredSpaces { library.spaces.insert(item.space, at: library.regularSpaces.count) }
                library.scheduleSave()
    }

    /// Portable bookmarks for all regular Spaces; account data and internal pages never leave Ark.
    func allSpacesBookmarksHTML() -> String {
        SpaceLinkArchive.bookmarksHTML(spaces: library.regularSpaces.filter { $0.id != Preferences.agentSpaceID },
                                       websiteProfiles: library.settings.websiteProfiles,
                                       favoritesByProfile: library.favoritesByProfile)
    }

    func exportAllSpacesBookmarks() {
        guard let window = nsWindow, window.attachedSheet == nil else { return }
        let html = allSpacesBookmarksHTML()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = "Ark Spaces.html"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try Data(html.utf8).write(to: url, options: .atomic)
                self?.showToast("Spaces exported")
            } catch { self?.showToast("Couldn’t export Spaces") }
        }
    }

    var canExportSpaceLinks: Bool {
        let space = currentSpace
        return !space.isPrivate && space.id != Preferences.agentSpaceID
    }

    func exportSpaceLinks() {
        guard canExportSpaceLinks, let window = nsWindow, window.attachedSheet == nil else { return }
        guard let export = SpaceLinkArchive(space: currentSpace,
                                            websiteProfileName: library.websiteProfileName(for: currentSpace)) else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Ark Space.json"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try export.encoded().write(to: url, options: .atomic)
                self?.showToast("Space links exported")
            } catch {
                self?.showToast("Couldn’t export Space links")
            }
        }
    }

    func importSpaceLinks() {
        guard let window = nsWindow, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .html]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            Task { @MainActor in
                do {
                    let archive = try await SpaceLinkArchive.readSelectedFile(url)
                    let profileID = archive.makeImportedWebsiteProfile(in: &library.settings.websiteProfiles)
                    let space = archive.makeSpace(colorIndex: library.regularSpaces.count,
                                                  websiteProfileID: profileID, windowKey: windowKey)
                    library.spaces.insert(space, at: library.regularSpaces.count)
                    library.scheduleSave()
                    showToast("Imported \(space.name)")
                } catch let error as SpaceLinkArchive.InvalidArchive {
                    showToast(error.localizedDescription)
                } catch {
                    showToast("Couldn’t read the Ark Space file")
                }
            }
        }
    }
}

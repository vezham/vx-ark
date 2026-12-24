import BrowserCore
import Foundation
import SwiftUI

enum MigrationItem: String, Hashable, Sendable {
    case bookmarks = "Bookmarks"
    case history = "History"
    case spaces = "Spaces"
    case archive = "Archived tabs"
    case favourites = "Favourites"
    case pinned = "Pinned tabs"
    case tabs = "Open tabs"
    case passwords = "Saved passwords"

    var glyph: String {
        switch self {
        case .bookmarks: "bookmark.fill"
        case .history: "clock.fill"
        case .spaces: "rectangle.stack.fill"
        case .archive: "archivebox.fill"
        case .favourites: "star.fill"
        case .pinned: "pin.fill"
        case .tabs: "square.on.square"
        case .passwords: "key.fill"
        }
    }
    var color: Color {
        switch self {
        case .bookmarks: .blue
        case .history: .purple
        case .spaces: .indigo
        case .archive: .brown
        case .favourites: .orange
        case .pinned: .pink
        case .tabs: .cyan
        case .passwords: .teal
        }
    }
}

extension ImportSource {
    var hasSpaceFavourites: Bool { id == "dia" || id == "yab" || id == "ardia" }

    var setupCategories: [MigrationItem] {
        if isArc { return [.spaces, .favourites, .pinned, .tabs, .bookmarks, .history, .archive] }
        if id == "dia" { return [.spaces, .favourites, .pinned, .bookmarks, .history] }
        if hasSpaceFavourites { return [.spaces, .favourites, .pinned, .tabs, .bookmarks, .history] }
        if supportsSpaces { return [.spaces, .pinned, .tabs, .bookmarks, .history] }
        return [.bookmarks, .history]
    }

    var setupDescription: String {
        if isArc { return "Spaces, favourites, pinned and open tabs, bookmarks, history and archived tabs." }
        if id == "dia" { return "Spaces, favourites, pinned tabs, bookmarks and history. Unpinned tabs stay in Dia." }
        if hasSpaceFavourites { return "Spaces, favourites, pinned and open tabs, bookmarks and history." }
        if supportsSpaces { return "Spaces, pinned and open tabs, bookmarks and browsing history." }
        return "Bookmarks and browsing history."
    }

    /// Only physical profiles from browser detection are eligible for optional add-ons.
    /// Arc sidebar-only profile IDs never become directory names.
    func selectedDirectories(_ selected: Set<String>) -> [URL] {
        let root: URL
        switch kind {
        case .chromium(let url), .gecko(let url): root = url.resolvingSymlinksInPath().standardizedFileURL
        case .safari: return []
        }
        return profiles.compactMap { profile in
            guard selected.contains(profile.folder) else { return nil }
            if profile.folder == "." { return root }
            let child = root.appending(path: profile.folder, directoryHint: .isDirectory).standardizedFileURL
            guard child.deletingLastPathComponent().path == root.path,
                child.resolvingSymlinksInPath().path == child.path
            else { return nil }
            return child
        }
    }
}

/// A value snapshot keeps preview, confirmation and merge on the same profiles and category choices.
struct MigrationPlan: Sendable {
    let source: ImportSource
    let profiles: [ImportSource.Profile]
    let selected: Set<String>
    let categories: Set<MigrationItem>
    var range = ImportOptions.HistoryRange.all
    var bookmarkMode = ImportOptions.Bookmarks.pinsAndFavourites
    var excludedSpaces = Set<String>()
    var appearance = true
    var splits = true

    var selectedFolders: [String?] {
        if source.isSafari { return [nil] }
        return profiles.filter { selected.contains($0.folder) }.map { $0.folder }
    }

    var arc: ArcSelection {
        // Full data for a subset is still a scoped Arc import. Arc's .full resets exclusions.
        let excluded = profiles.filter { !selected.contains($0.folder) }.map { ArcMigration.key($0.folder) }
        return ArcSelection(
            mode: .custom, excludedProfiles: Set(excluded), excludedSpaces: excludedSpaces,
            spaces: categories.contains(.spaces), appearance: appearance,
            pins: categories.contains(.pinned), tabs: categories.contains(.tabs), splits: splits,
            favourites: categories.contains(.favourites), bookmarks: categories.contains(.bookmarks),
            history: categories.contains(.history), range: range, archive: categories.contains(.archive))
    }

    func options(for folder: String?, preview: Bool) -> ImportOptions {
        ImportOptions(
            profile: folder, importBookmarks: categories.contains(.bookmarks),
            bookmarkMode: source.hasSpaceFavourites && !categories.contains(.favourites) ? .pinsOnly : bookmarkMode,
            history: categories.contains(.history), historyRange: range,
            arcSpaces: categories.contains(.spaces) && !(preview && source.id == "dia"),
            skippedSpaces: excludedSpaces)
    }

    func readProfile(_ folder: String?, preview: Bool) async throws -> ImportedData {
        let request = options(for: folder, preview: preview)
        var data = try await BrowserImport.read(source, options: request)
        // Keep additional profiles separate from the browser's default profile on repeat imports.
        if data.sourceProfileKey == nil, source.profiles.count > 1,
            let folder, folder != ".", folder != "Default", !source.hasSpaceFavourites
        {
            data.sourceProfileKey = folder
        }
        for i in data.spaces.indices {
            if data.spaces[i].profileKey == nil { data.spaces[i].profileKey = data.sourceProfileKey }
            if !categories.contains(.pinned) {
                data.spaces[i].pinned = []
                data.spaces[i].folders = []
            }
            if !categories.contains(.tabs) {
                data.spaces[i].open = []
                data.spaces[i].openGroups = [:]
                data.spaces[i].foldedOpenGroupIDs = []
            }
            if source.hasSpaceFavourites && !categories.contains(.favourites) { data.spaces[i].favorites = [] }
        }
        return data
    }
}

struct MigrationCounts {
    var totals: [MigrationItem: Int] = [:]
    var spaces: [(id: String, name: String)] = []
    var notices: [String] = []

    mutating func include(_ data: ImportedData, excluding: Set<String>) {
        totals[.bookmarks, default: 0] += data.bookmarks.count
        totals[.history, default: 0] += data.history.count
        for space in data.spaces {
            spaces.append((space.sourceID, space.name))
            guard !excluding.contains(space.sourceID) else { continue }
            totals[.spaces, default: 0] += 1
            totals[.pinned, default: 0] += space.pinned.count
            totals[.tabs, default: 0] += space.open.count
            totals[.favourites, default: 0] += space.favorites.count
        }
    }

    mutating func include(_ arc: ArcMigration, selection: ArcSelection) {
        for space in arc.spaces where selection.includes(space.profileKey ?? "") {
            spaces.append((space.id, space.name))
            guard selection.includes(space) else { continue }
            totals[.spaces, default: 0] += 1
            totals[.pinned, default: 0] += space.pins.count
            totals[.tabs, default: 0] += space.tabs.count
        }
        for (key, links) in arc.sidebar?.favoritesByProfile ?? [:] where selection.includes(key) {
            totals[.favourites, default: 0] += links.count
        }
        let ids = Set(arc.spaces.filter(selection.includes).map(\.id))
        totals[.archive] =
            arc.archive?.entries.filter {
                $0.spaceID.map(ids.contains) ?? selection.includesUnscopedArchive
            }.count ?? 0
        for data in arc.stores.values {
            totals[.bookmarks, default: 0] += data.bookmarks.count
            totals[.history, default: 0] += data.history.count
        }
        notices = arc.warnings
    }

    mutating func record(_ result: ImportResult) {
        totals[.spaces, default: 0] += result.importedSessionSpaces
        totals[.favourites, default: 0] += result.favourites
        totals[.pinned, default: 0] += result.pinned
        totals[.tabs, default: 0] += result.tabs - result.pinned
        totals[.history, default: 0] += result.history
        totals[.bookmarks, default: 0] += result.bookmarks
    }

    mutating func record(_ report: ArcSummary) {
        let kinds: [MigrationItem: ArcSummary.Kind] = [
            .spaces: .spaces, .favourites: .favourites, .pinned: .pins, .tabs: .tabs,
            .archive: .archive, .bookmarks: .bookmarks, .history: .history,
        ]
        for (item, kind) in kinds { totals[item] = report[kind].added + report[kind].updated }
        notices = report.notes
    }
}

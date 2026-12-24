import Foundation
import BrowserCore

struct ArcSelection: Equatable, Sendable {
    enum Mode: String, CaseIterable { case full = "Full", custom = "Custom" }
    var mode: Mode = .full
    var excludedProfiles: Set<String> = []
    var excludedSpaces: Set<String> = []
    var spaces = true
    var appearance = true
    var pins = true
    var tabs = true
    var splits = true
    var favourites = true
    var bookmarks = true
    var history = true
    var range: ImportOptions.HistoryRange = .all
    var archive = true

    // Excluding a profile must never turn an ambiguous match into a unique one.
    var includesUnscopedArchive: Bool { archive && excludedProfiles.isEmpty && excludedSpaces.isEmpty }

    var resolved: Self { mode == .full ? Self() : self }
    func includes(_ profile: String) -> Bool { !excludedProfiles.contains(profile) }
    func includes(_ space: ArcSidebarImport.ImportedSpace) -> Bool {
        includes(space.profileKey ?? "") && !excludedSpaces.contains(space.id)
    }

    static var sidebarOnly: Self {
        Self(mode: .custom, bookmarks: false, history: false, archive: false)
    }
}

struct ArcSummary: Equatable, Sendable {
    enum Kind: String, CaseIterable {
        case profiles = "Profiles", spaces = "Spaces", themes = "Themes", icons = "Space icons"
        case favourites = "Favourites", folders = "Folders", pins = "Pins", tabs = "Today tabs"
        case splits = "Split views", bookmarks = "Bookmarks", history = "History pages", archive = "Archive", shared = "Shared Spaces"
    }
    struct Counts: Equatable {
        var added = 0, updated = 0, existing = 0
        var skipReasons: [String: Int] = [:]
        var skipped: Int { skipReasons.values.reduce(0, +) }
        var total: Int { added + updated + existing + skipped }
    }
    var rows: [Kind: Counts] = [:]
    var notes: [String] = []
    var arcOnly: [String: Int] = [:]
    var layouts: [String: Int] = [:]
    var mergedHistory = 0
    var hiddenHistory = 0
    var skipped: Int { rows.values.reduce(0) { $0 + $1.skipped } }
    var changes: Int { rows.values.reduce(0) { $0 + $1.added + $1.updated } }
    var result: ImportResult {
        .init(bookmarks: self[.bookmarks].added, favourites: self[.favourites].added, history: self[.history].added,
              spaces: self[.spaces].added, tabs: self[.tabs].added + self[.pins].added)
    }
    subscript(_ kind: Kind) -> Counts {
        get { rows[kind] ?? Counts() }
        set { rows[kind] = newValue }
    }
    mutating func record(_ kind: Kind, new: Bool, changed: Bool = false) {
        if new { self[kind].added += 1 }
        else if changed { self[kind].updated += 1 }
        else { self[kind].existing += 1 }
    }

    mutating func skip(_ kind: Kind, _ reason: String, count: Int = 1) {
        guard count > 0 else { return }
        rows[kind, default: Counts()].skipReasons[reason, default: 0] += count
    }

    /// A missing pane already counts as a skipped link or an Arc-only object.
    /// Describe changes to the layout separately so totals don't count it twice.
    mutating func sidebar(_ omissions: ArcSidebarImport.Omissions?, kind: Kind, splits: Bool) {
        guard let omissions else { return }
        for (reason, count) in omissions.links {
            let message = switch reason {
            case .arcPage: "Internal pages only open in Arc."
            case .extensionPage: "These pages require the original browser extension."
            case .blank: "The tab was blank or had no address."
            case .unsupported: "The address wasn’t a supported web link."
            }
            skip(kind, message, count: count)
        }
        if omissions.documents > 0 { arcOnly["Arc document references don’t include the document content.", default: 0] += omissions.documents }
        if omissions.easels > 0 { arcOnly["Easel references don’t include the board content.", default: 0] += omissions.easels }
        if omissions.welcomeItems > 0 { arcOnly["Welcome pages belong to Arc’s setup.", default: 0] += omissions.welcomeItems }
        guard splits else { return }
        if omissions.adaptedSplits > 0 { layouts["Nested panes were rearranged to fit Ark’s grid.", default: 0] += omissions.adaptedSplits }
        if omissions.partialSplits > 0 { layouts["Only the supported panes were kept together.", default: 0] += omissions.partialSplits }
        if omissions.incompleteSplits > 0 { layouts["The original group couldn’t be restored. Supported tabs were kept.", default: 0] += omissions.incompleteSplits }
    }

    mutating func history(_ stats: HistoryStore.SnapshotMerge, sourceCount: Int) {
        self[.history].added += stats.added
        self[.history].updated += stats.updated
        self[.history].existing += stats.existing
        mergedHistory += sourceCount - stats.added - stats.updated - stats.existing - stats.skipped
        for (reason, count) in stats.skipReasons {
            let message = switch reason {
            case .extensionBlock: "An extension blocked the page before it opened."
            case .extensionPage: "These pages require the original browser extension."
            case .inlineImage: "Embedded images have no reusable page address."
            case .temporaryLink: "Temporary links expire with the original session."
            case .localFile: "The local file is missing or unavailable on this Mac."
            case .noVisits: "Arc recorded no visits to this page."
            case .unsupportedURL: "The address wasn’t a supported web link."
            }
            skip(.history, message, count: count)
        }
    }

    mutating func archive(_ reasons: [ArcArchiveImport.SkipReason: Int]) {
        for (reason, count) in reasons {
            let message = switch reason {
            case .blankPage: "The archived tab was a blank page."
            case .missingURL: "Arc didn’t save a page address."
            case .unsupportedURL: "The address wasn’t a supported web link."
            case .unsupportedObject: "The archived item couldn’t be read as a tab or shared Space."
            }
            skip(.archive, message, count: count)
        }
    }
}

/// One sidebar per installation, one Chromium store per profile. Profile keys
/// from the sidebar are identifiers only and never become filesystem paths.
struct ArcMigration: Sendable {
    typealias Profile = ImportSource.Profile
    let sidebar: ArcSidebarImport?
    let profiles: [Profile]
    var archive: ArcArchiveImport?
    var stores: [String: ImportedData] = [:]
    var warnings: [String] = []

    var spaces: [ArcSidebarImport.ImportedSpace] { sidebar?.spaces ?? [] }
    static func key(_ folder: String) -> String { folder == "Default" || folder == "." ? "" : folder }
    init(sidebar: ArcSidebarImport?, profiles: [Profile] = []) {
        self.sidebar = sidebar
        var found = Set<String>()
        var list = profiles.filter { found.insert(Self.key($0.folder)).inserted }
        let keys = (sidebar?.spaces.map { $0.profileKey ?? "" } ?? []) + (sidebar?.favoritesByProfile.keys.sorted() ?? [])
        for key in keys where found.insert(key).inserted {
            let name = key.isEmpty ? "Default" : key
            list.append(Profile(folder: name, name: name))
        }
        self.profiles = list
    }

    func canImport(_ options: ArcSelection) -> Bool {
        let o = options.resolved
        guard profiles.contains(where: { o.includes(Self.key($0.folder)) }) else { return false }
        return o.history || o.bookmarks || o.favourites || o.includesUnscopedArchive || ((o.spaces || o.archive) && spaces.contains(where: o.includes))
    }

    /// Preview reads only the organization. Re-read at confirmation so edits
    /// made while the sheet is open are picked up, including on re-import.
    static func read(_ source: ImportSource, selection: ArcSelection? = nil, forCounts: Bool = false) async throws -> Self {
        guard source.isArc, case .chromium(let dir) = source.kind else { throw ImportError.unreadable("Arc") }
        let options = selection?.resolved
        var snapshot = try await Task.detached(priority: .userInitiated) {
            func bytes(_ name: String, limit: Int) throws -> Data? {
                let url = dir.deletingLastPathComponent().appending(path: name)
                guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                let file = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
                guard file.isSymbolicLink != true, file.isRegularFile == true, let size = file.fileSize, size <= limit else {
                    throw ImportError.unreadable(name)
                }
                return try Data(contentsOf: url)
            }
            let sidebar = try bytes("StorableSidebar.json", limit: ArcSidebarImport.maximumBytes).map {
                try ArcSidebarImport(data: $0, allowEmpty: true)
            }
            var snapshot = Self(sidebar: sidebar, profiles: source.profiles)
            if sidebar == nil { snapshot.warnings.append("No Arc sidebar file was found. Only profile data is available.") }
            if options?.archive == true {
                do {
                    if let data = try bytes("StorableArchiveItems.json", limit: ArcArchiveImport.maximumBytes) {
                        var archive = try ArcArchiveImport(data: data, spaceIDs: Set(snapshot.spaces.map(\.id)))
                        if !forCounts && options?.includesUnscopedArchive == true {
                            let addresses = archive.addressesNeedingProfiles
                            do {
                                var evidence: [String: [String: [Date]]] = [:]
                                for profile in source.profiles where !addresses.isEmpty {
                                    evidence[Self.key(profile.folder)] = try BrowserImport.arcArchiveVisits(
                                        source, profile: profile.folder, addresses: addresses)
                                }
                                archive.matchProfiles(visits: evidence)
                            } catch {
                                snapshot.warnings.append("Some Arc visit records were unavailable. Archived pages without a known profile are under Unassigned.")
                            }
                        }
                        snapshot.archive = archive
                    }
                } catch { snapshot.warnings.append("Couldn’t read the Arc archive. Quit Arc and try again.") }
            }
            return snapshot
        }.value
        guard let options, options.history || options.bookmarks else { return snapshot }
        for profile in source.profiles {
            let key = Self.key(profile.folder)
            guard options.includes(key) else { continue }
            var request = ImportOptions(profile: profile.folder, importBookmarks: options.bookmarks, bookmarkMode: .pinsOnly,
                                        history: options.history, historyRange: options.range, arcSpaces: false)
            do {
                snapshot.stores[key] = try await BrowserImport.read(source, options: request)
            } catch {
                snapshot.warnings.append("Couldn’t read all data for \(profile.name). Quit Arc and try again.")
                // A locked history database shouldn't block this profile's bookmarks.
                if options.history && options.bookmarks {
                    request.history = false
                    snapshot.stores[key] = try? await BrowserImport.read(source, options: request)
                }
            }
        }
        return snapshot
    }
}

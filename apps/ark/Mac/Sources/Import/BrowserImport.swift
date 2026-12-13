import Foundation
import AppKit
import SQLite3
import Security
import BrowserCore
import Suggest

// Bringing someone's things over from the browser they're leaving: bookmarks, history, and from
// Arc its spaces with their pinned and open tabs. Everything is read straight from the other
// browser's files on this Mac, and only ever read. Passwords are never touched.

/// A browser on this Mac that can be imported from.
struct ImportSource: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        /// Chrome, Edge, Vivaldi, Brave and Arc keep Chromium's profile layout under this folder.
        case chromium(dataDir: URL)
        case gecko(profiles: URL)
        case safari
    }

    struct Profile: Identifiable, Hashable, Sendable {
        let folder: String
        let name: String
        var id: String { folder }
    }

    let id: String
    let name: String
    let kind: Kind
    let profiles: [Profile]
    /// Arc keeps its spaces, pinned tabs and open tabs in its own sidebar file.
    var isArc: Bool { id == "arc" }
    var supportsSpaces: Bool {
        if case .gecko = kind { return true }
        return isArc || id == "ardia" || id == "yab" || id == "dia"
    }
    var isSafari: Bool { kind == .safari }
}

/// How the import lands. The card imports with the defaults; Configure changes them.
struct ImportOptions: Hashable, Sendable {
    enum Bookmarks: String, CaseIterable, Hashable, Sendable {
        case pinsAndFavourites, pinsOnly, skip
        var label: String {
            switch self {
            case .pinsAndFavourites: "Pin bookmarks and add the top few to Favourites"
            case .pinsOnly: "Pin bookmarks only"
            case .skip: "Don't import bookmarks"
            }
        }
    }

    enum HistoryRange: String, CaseIterable, Hashable, Sendable {
        case threeMonths, year, all
        var label: String {
            switch self {
            case .threeMonths: "Last 3 months"
            case .year: "Last year"
            case .all: "Everything"
            }
        }
        var since: Date? {
            switch self {
            case .threeMonths: Calendar.current.date(byAdding: .month, value: -3, to: .now)
            case .year: Calendar.current.date(byAdding: .year, value: -1, to: .now)
            case .all: nil
            }
        }
    }

    var profile: String?
    var importBookmarks = true
    var bookmarkMode: Bookmarks = .pinsAndFavourites
    var bookmarks: Bookmarks { importBookmarks ? bookmarkMode : .skip }
    var favouriteCount = 8
    var history = true
    var historyRange: HistoryRange = .threeMonths
    /// Arc only: its spaces become Ark spaces, with their pinned and open tabs.
    var arcSpaces = true
    /// Arc only: the spaces left out, by Arc's id. Empty brings them all.
    var skippedSpaces: Set<String> = []

    func includes(_ spaceID: String) -> Bool { !skippedSpaces.contains(spaceID) }

    mutating func set(_ spaceID: String, included: Bool, all: [String]) {
        if included { skippedSpaces.remove(spaceID) } else { skippedSpaces.insert(spaceID) }
        // Leaving every space out is the same as turning Spaces off.
        if Set(all).isSubset(of: skippedSpaces) { arcSpaces = false; skippedSpaces = [] }
    }
}

/// What came over, for the card's counts.
struct ImportResult: Equatable, Sendable {
    var bookmarks = 0
    var favourites = 0
    var history = 0
    var spaces = 0
    var tabs = 0
}

/// What was read, before it lands in Ark.
struct ImportedData: Sendable {
    struct Space: Sendable {
        struct Folder: Sendable {
            let sourceID: String
            let name: String
            let parentID: String?
            let isExpanded: Bool?
            var icon: String? = nil
        }

        struct Pin: Sendable {
            let title: String
            let url: URL
            let folderID: String?
        }

        /// The other browser's own id for the space, so importing again doesn't duplicate it.
        var sourceID: String
        var name: String
        var pinned: [Pin]
        var folders: [Folder]
        var open: [(title: String, url: URL)]
        var favorites: [(title: String, url: URL)] = []
        /// Group membership by open-tab position; absent for ungrouped imports.
        var pinSplits: [ArcSidebarImport.Split] = []
        var tabSplits: [ArcSidebarImport.Split] = []
        var openGroups: [Int: TodayTabGroup] = [:]
        var foldedOpenGroupIDs: Set<UUID> = []
        var gradient: SpaceGradient?
        var themeHue: Double?
        var symbol: String?
        /// Arc custom-profile identity; nil means the default profile.
        var profileKey: String?

        /// Imported open tabs belong to the importing window when there is one.  Without that
        /// ownership, a newly-created Space can look empty until Ark is restarted because the
        /// window deliberately only lists its own Today tabs.
        @MainActor func populate(_ space: BrowserCore.Space, windowKey: UUID? = nil) {
            space.gradient = gradient
            if let themeHue { space.themeHue = themeHue }
            if let symbol { space.symbol = symbol }
            var destinations: [String: UUID] = [:]
            // Ark allows three levels. Deeper Arc pins stay in the nearest created ancestor.
            for folder in folders {
                let parent = folder.parentID.flatMap { destinations[$0] }
                if let created = space.addPinFolder(named: folder.name, inside: parent) {
                    destinations[folder.sourceID] = created.id
                    if let icon = folder.icon { space.setPinFolderIcon(created.id, to: icon) }
                    if folder.isExpanded == false { space.togglePinFolder(created.id) }
                } else {
                    destinations[folder.sourceID] = parent
                }
            }
            space.pinned = pinned.map {
                let tab = BrowserTab(url: $0.url, title: $0.title, isPinned: true)
                tab.pinnedHomeURL = $0.url
                return tab
            }
            for (pin, tab) in zip(pinned, space.pinned) {
                space.setPinFolder(pin.folderID.flatMap { destinations[$0] }, for: tab)
            }
            space.today = open.enumerated().map { index, entry in
                let tab = BrowserTab(url: entry.url, title: entry.title)
                tab.windowKey = windowKey
                tab.todayGroup = openGroups[index]
                return tab
            }
        }
    }

    var bookmarks: [(title: String, url: URL)] = []
    var bookmarkTree: [ArkBookmark] = []
    /// The bookmarks bar, or Arc's top apps: the best candidates for Favourites.
    var bar: [(title: String, url: URL)] = []
    var history: [HistoryStore.ImportedVisit] = []
    var spaces: [Space] = []
    var arcFavoritesByProfile: [String: [(title: String, url: URL)]] = [:]
    var sourceProfileKey: String?
}

enum ImportError: LocalizedError {
    case needsFullDiskAccess
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .needsFullDiskAccess: "Ark needs Full Disk Access to read Safari's bookmarks and history."
        case .unreadable(let what): "Couldn't read \(what)."
        }
    }
}

enum BrowserImport {
    private static var support: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support") }
    static var safariFolder: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Safari") }

    private static func validProfileFolder(_ name: String, in dir: URL) -> Bool {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\"),
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return false }
        let root = dir.resolvingSymlinksInPath().standardizedFileURL
        let folder = dir.appending(path: name).resolvingSymlinksInPath().standardizedFileURL
        return folder.deletingLastPathComponent() == root
    }

    // MARK: Finding browsers

    /// The browsers on this Mac with something to import, Arc and Chrome first.
    static func detect(supportRoot: URL? = nil) -> [ImportSource] {
        let fm = FileManager.default
        let chromium: [(id: String, name: String, path: String)] = [
            ("arc", "Arc", "Arc/User Data"),
            ("dia", "Dia", "Dia/User Data"),
            ("chrome", "Chrome", "Google/Chrome"),
            ("edge", "Edge", "Microsoft Edge"),
            ("brave", "Brave", "BraveSoftware/Brave-Browser"),
            ("vivaldi", "Vivaldi", "Vivaldi"),
            ("ego-lite", "ego lite", "Citro Labs/ego lite"),
            ("chromium", "Chromium", "Chromium"),
            ("chrome-beta", "Chrome Beta", "Google/Chrome Beta"),
            ("chrome-dev", "Chrome Dev", "Google/Chrome Dev"),
            ("chrome-canary", "Chrome Canary", "Google/Chrome Canary"),
            ("opera", "Opera", "com.operasoftware.Opera"),
            ("opera-gx", "Opera GX", "com.operasoftware.OperaGX"),
            ("helium", "Helium", "net.imput.helium"),
            ("comet", "Comet", "Comet"),
            ("thorium", "Thorium", "Thorium"),
            ("naver-whale", "Naver Whale", "Naver/Whale"),
            ("island", "Island", "Island"),
            ("sidekick", "Sidekick", "Sidekick"),
            ("yandex", "Yandex", "Yandex/YandexBrowser"),
            ("chatgpt-atlas", "ChatGPT Atlas", "com.openai.atlas/browser-data/host"),
            ("ardia", "Ardia", "com.ardia.browser/Chromium"),
            ("yab", "Yab", "Yab/Chromium"),
        ]
        var found: [ImportSource] = chromium.compactMap { b in
            let dir = (supportRoot ?? support).appending(path: b.path, directoryHint: .isDirectory)
            // Ardia and Yab may keep their sidebar session even when their Chromium profile
            // has neither a bookmarks nor a history database yet.  Keep that profile visible
            // so a Spaces-only import is possible.
            let sessionRoot = dir.deletingLastPathComponent()
            let hasSeparateSession = b.id == "ardia"
                ? fm.fileExists(atPath: sessionRoot.appending(path: "session.json").path)
                : b.id == "yab" && (fm.fileExists(atPath: sessionRoot.appending(path: "spaces.json").path)
                    || fm.fileExists(atPath: sessionRoot.appending(path: "session.json").path))
            let profiles = chromiumProfiles(in: dir, includeSessionOnlyProfiles: hasSeparateSession,
                                            includeDiaSidebar: b.id == "dia")
            guard !profiles.isEmpty else { return nil }
            return ImportSource(id: b.id, name: b.name, kind: .chromium(dataDir: dir), profiles: profiles)
        }
        let gecko = [
            ("firefox", "Firefox", ["Firefox/Profiles", "Firefox"]),
            ("zen", "Zen", ["zen/Profiles", "Zen/Profiles", "zen", "Zen"]),
            ("floorp", "Floorp", ["Floorp/Profiles", "Floorp"]),
            ("librewolf", "LibreWolf", ["librewolf/Profiles", "LibreWolf/Profiles", "librewolf", "LibreWolf"]),
            ("waterfox", "Waterfox", ["Waterfox/Profiles", "Waterfox"]),
            ("mullvad", "Mullvad Browser", ["MullvadBrowser/Profiles", "MullvadBrowser"])
        ]
        for (id, name, paths) in gecko {
            for path in paths {
                let root = (supportRoot ?? support).appending(path: path, directoryHint: .isDirectory)
                let profiles = ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).sorted().filter { folder in
                    guard validProfileFolder(folder, in: root) else { return false }
                    let profile = root.appending(path: folder)
                    return fm.fileExists(atPath: profile.appending(path: "places.sqlite").path)
                        || GeckoSessionImport.hasSession(in: profile, zen: id == "zen")
                }.map { ImportSource.Profile(folder: $0, name: $0) }
                if !profiles.isEmpty {
                    found.append(ImportSource(id: id, name: name, kind: .gecko(profiles: root), profiles: profiles))
                    break
                }
            }
        }
        if FileManager.default.fileExists(atPath: "/Applications/Safari.app") || FileManager.default.fileExists(atPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app") {
            found.append(ImportSource(id: "safari", name: "Safari", kind: .safari, profiles: []))
        }
        return found
    }

    /// Profile names from Local State, plus actual profile folders that contain importable data.
    private static func chromiumProfiles(in dir: URL, includeSessionOnlyProfiles: Bool = false,
                                         includeDiaSidebar: Bool = false) -> [ImportSource.Profile] {
        let fm = FileManager.default
        var profiles: [ImportSource.Profile] = []
        if let data = try? Data(contentsOf: dir.appending(path: "Local State")),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let cache = (json["profile"] as? [String: Any])?["info_cache"] as? [String: Any] {
            profiles = cache.compactMap { folder, value in
                let name = (value as? [String: Any])?["name"] as? String ?? folder
                return ImportSource.Profile(folder: folder, name: name)
            }
        }
        // Local State can be absent or stale; Search also discovers profiles from their files.
        // A folder alone is not enough: Chromium roots contain many unrelated directories.
        let files = includeDiaSidebar ? ["Bookmarks", "History", "tabs.db"] : ["Bookmarks", "History"]
        let known = Set(profiles.map(\.folder))
        if let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for entry in entries where !known.contains(entry.lastPathComponent) && validProfileFolder(entry.lastPathComponent, in: dir) {
                if files.contains(where: { fm.fileExists(atPath: entry.appending(path: $0).path) }) {
                    profiles.append(.init(folder: entry.lastPathComponent, name: entry.lastPathComponent))
                }
            }
        }
        if profiles.isEmpty, (fm.fileExists(atPath: dir.appending(path: "Default").path) || includeSessionOnlyProfiles) {
            profiles = [.init(folder: "Default", name: "Default")]
        }
        let flat = files.contains { fm.fileExists(atPath: dir.appending(path: $0).path) }
        let nested = profiles
            .filter { p in
                // Profile names come from another application's files and must remain
                // a single folder beneath its data directory.
                guard validProfileFolder(p.folder, in: dir) else { return false }
                return includeSessionOnlyProfiles || files.contains {
                    fm.fileExists(atPath: dir.appending(path: p.folder).appending(path: $0).path)
                }
            }
            .sorted { $0.folder == "Default" ? true : $1.folder == "Default" ? false : $0.name < $1.name }
        return flat ? [.init(folder: ".", name: "Main profile")] + nested : nested
    }

    /// Whether Ark can read Safari's files yet; false until Full Disk Access is granted.
    static var canReadSafari: Bool {
        FileManager.default.isReadableFile(atPath: safariFolder.appending(path: "Bookmarks.plist").path)
            && (try? Data(contentsOf: safariFolder.appending(path: "Bookmarks.plist"), options: .mappedIfSafe)) != nil
    }

    /// System Settings, at Privacy & Security › Full Disk Access.
    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Reading

    /// Reads everything the options ask for. Off the main thread: history can be large.
    static func read(_ source: ImportSource, options: ImportOptions) async throws -> ImportedData {
        try await Task.detached(priority: .userInitiated) {
            var out = ImportedData()
            switch source.kind {
            case .chromium(let dir):
                let folder = options.profile ?? source.profiles.first?.folder ?? "Default"
                guard (folder == "." || validProfileFolder(folder, in: dir)), source.profiles.contains(where: { $0.folder == folder }) else {
                    throw ImportError.unreadable("browser profile")
                }
                if ["arc", "ardia", "dia"].contains(source.id) {
                    out.sourceProfileKey = folder == "Default" || folder == "." ? nil : folder
                } else if source.id == "yab" {
                    let shared = yabSharedFolder(in: dir.deletingLastPathComponent())
                    out.sourceProfileKey = folder == "Default" || folder == "." || folder.caseInsensitiveCompare(shared) == .orderedSame ? nil : folder
                }
                let profile = folder == "." ? dir : dir.appending(path: folder, directoryHint: .isDirectory)
                func checkedFile(_ name: String) throws -> URL {
                    let file = profile.appending(path: name)
                    if FileManager.default.fileExists(atPath: file.path) {
                        let resolved = file.resolvingSymlinksInPath().standardizedFileURL
                        let root = profile.resolvingSymlinksInPath().standardizedFileURL
                        guard resolved.deletingLastPathComponent() == root,
                              (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
                            throw ImportError.unreadable(name)
                        }
                    }
                    return file
                }
                if options.bookmarks != .skip {
                    (out.bookmarks, out.bar, out.bookmarkTree) = chromiumBookmarks(try checkedFile("Bookmarks"))
                }
                if options.history {
                    let historyFile = try checkedFile("History")
                    if FileManager.default.fileExists(atPath: historyFile.path) {
                        _ = try checkedFile("History-wal")
                        _ = try checkedFile("History-shm")
                        out.history = try chromiumHistory(historyFile, since: options.historyRange.since)
                    }
                }
                if source.isArc, options.arcSpaces || options.bookmarks != .skip {
                    let arc = try arcSidebar(profile: folder)
                    if options.arcSpaces {
                        out.spaces = arc.spaces
                        out.arcFavoritesByProfile = arc.favoritesByProfile
                    } else if options.bookmarks != .skip {
                        // Only synthesize saved links for a bookmarks-only import.
                        // Importing Spaces already restores those pins and favourites.
                        let pinned = arc.spaces.flatMap(\.pinned).map { (title: $0.title, url: $0.url) }
                        out.bookmarks += arc.topApps + pinned
                        if out.bar.isEmpty { out.bar = arc.topApps }
                    }
                } else if source.id == "ardia", options.arcSpaces {
                    let file = dir.deletingLastPathComponent().appending(path: "session.json")
                    if let handle = try? FileHandle(forReadingFrom: file) {
                        defer { try? handle.close() }
                        let data = (try? handle.read(upToCount: 10 * 1024 * 1024 + 1)) ?? Data()
                        if data.count <= 10 * 1024 * 1024 {
                            out.spaces = ardiaSpaces(data, profile: folder)
                        }
                    }
                } else if source.id == "yab", options.arcSpaces {
                    out.spaces = yabSpaces(in: dir.deletingLastPathComponent(), profile: folder)
                } else if source.id == "dia", options.arcSpaces {
                    out.spaces = try diaSpaces(in: profile, folder: folder)
                }
            case .gecko(let root):
                guard let folder = options.profile ?? source.profiles.first?.folder,
                      source.profiles.contains(where: { $0.folder == folder }), validProfileFolder(folder, in: root) else {
                    throw ImportError.unreadable("browser profile")
                }
                let profile = root.appending(path: folder)
                let places = profile.appending(path: "places.sqlite")
                for name in ["places.sqlite", "places.sqlite-wal", "places.sqlite-shm"] {
                    let file = profile.appending(path: name)
                    if (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                        throw ImportError.unreadable(name)
                    }
                }
                if options.bookmarks != .skip {
                    let marks: [(String, URL, Bool)] = try query(places, sql: """
                        SELECT COALESCE(b.title,p.title,''), p.url, parent.guid='toolbar_____'
                        FROM moz_bookmarks b JOIN moz_places p ON p.id=b.fk
                        LEFT JOIN moz_bookmarks parent ON parent.id=b.parent
                        WHERE b.type=1 ORDER BY b.parent,b.position
                        """) { row in
                        guard let url = importableWebURL(row.text(1)) else { return nil }
                        return (row.text(0), url, row.int(2) != 0)
                    }
                    out.bookmarks = marks.map { ($0.0, $0.1) }
                    out.bar = marks.filter { $0.2 }.map { ($0.0, $0.1) }
                    out.bookmarkTree = try geckoBookmarkTree(places)
                }
                if options.history {
                    let since = Int64((options.historyRange.since?.timeIntervalSince1970 ?? 0) * 1_000_000)
                    out.history = try query(places, sql: """
                        SELECT url, title, visit_count, last_visit_date FROM moz_places
                        WHERE visit_count > 0 AND last_visit_date > \(since)
                        ORDER BY visit_count DESC LIMIT 25000
                        """) { row in
                        guard let url = importableWebURL(row.text(0)) else { return nil }
                        return .init(url: url, title: row.text(1), visitCount: Int(row.int(2)),
                                     lastVisit: Date(timeIntervalSince1970: row.double(3) / 1_000_000), isBookmark: false)
                    }
                }
                if options.arcSpaces, GeckoSessionImport.hasSession(in: profile, zen: source.id == "zen") {
                    if source.id == "zen" { out.spaces = (try? GeckoSessionImport.read(profile, source: source)) ?? [] }
                    else { out.spaces = try GeckoSessionImport.read(profile, source: source) }
                }
                if options.arcSpaces, source.id == "zen", !GeckoSessionImport.hasModernZenSession(in: profile),
                   let legacy = try? zenDatabaseSpaces(places, source: source, profile: folder), !legacy.isEmpty {
                    let sessionSpaces = out.spaces
                    let sessions = Dictionary(sessionSpaces.map { ($0.sourceID, $0) }, uniquingKeysWith: { first, _ in first })
                    out.spaces = legacy.map { space in
                        var space = space
                        if let session = sessions[space.sourceID] {
                            space.open = session.open
                            space.openGroups = session.openGroups
                            space.foldedOpenGroupIDs = session.foldedOpenGroupIDs
                        }
                        return space
                    }
                    // Older session stores may omit workspace metadata, or refer to a workspace
                    // that no longer exists in the database. Keep those tabs in the first Space.
                    let known = Set(legacy.map(\.sourceID))
                    for session in sessionSpaces where !known.contains(session.sourceID) {
                        let offset = out.spaces[0].open.count
                        out.spaces[0].open.append(contentsOf: session.open)
                        for (index, group) in session.openGroups { out.spaces[0].openGroups[offset + index] = group }
                        out.spaces[0].foldedOpenGroupIDs.formUnion(session.foldedOpenGroupIDs)
                    }
                }
            case .safari:
                guard canReadSafari else { throw ImportError.needsFullDiskAccess }
                if options.bookmarks != .skip {
                    (out.bookmarks, out.bar, out.bookmarkTree) = safariBookmarks(safariFolder.appending(path: "Bookmarks.plist"))
                }
                if options.history {
                    out.history = try safariHistory(safariFolder.appending(path: "History.db"), since: options.historyRange.since)
                }
            }
            return out
        }.value
    }

    /// Only called for a confirmed import: preview must never prompt for Dia's key.
    private static func diaSpaces(in profile: URL, folder: String) throws -> [ImportedData.Space] {
        let file = profile.appending(path: "tabs.db")
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        func bounded(_ url: URL) throws -> Data {
            let root = profile.resolvingSymlinksInPath().path + "/"
            guard url.resolvingSymlinksInPath().path.hasPrefix(root),
                  let handle = try? FileHandle(forReadingFrom: url) else { throw ImportError.unreadable(url.lastPathComponent) }
            defer { try? handle.close() }
            guard let data = try handle.read(upToCount: (256 << 20) + 1), data.count <= 256 << 20 else {
                throw ImportError.unreadable(url.lastPathComponent)
            }
            return data
        }
        let main = try bounded(file)
        let walURL = profile.appending(path: "tabs.db-wal")
        let wal = FileManager.default.fileExists(atPath: walURL.path) ? try bounded(walURL) : nil
        var item: CFTypeRef?
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Dia Safe Storage", kSecAttrAccount as String: "Dia",
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let password = String(data: data, encoding: .utf8),
              let root = DiaSidebarDatabase.stretchedKey(passphrase: password),
              let plain = DiaSidebarDatabase.decrypt(main: main, wal: wal, key: DiaSidebarDatabase.key(root: root, profile: folder)),
              let spaces = DiaSidebarDatabase.spaces(from: plain, profile: folder) else {
            throw ImportError.unreadable("Dia Spaces; check Keychain access and try again")
        }
        return spaces
    }

    /// Search groups named colours from Dia, Ardia and Yab into these families.
    static func namedThemeHue(_ name: String?) -> Double? {
        switch name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "blue", "sky", "cyan", "teal": 208
        case "green", "sage", "mint": 135
        case "orange", "yellow", "peach", "amber": 24
        case "red", "pink", "coral", "rose", "plum": 340
        case "purple", "violet", "lavender", "indigo": 276
        default: nil
        }
    }

    /// Ardia and Yab store either an SF Symbol or an emoji for a Space.
    static func importedSpaceSymbol(_ icon: String?) -> String? {
        guard var icon = icon?.trimmingCharacters(in: .whitespacesAndNewlines), !icon.isEmpty else { return nil }
        if icon.hasPrefix("symbol:") { icon = String(icon.dropFirst("symbol:".count)) }
        let searchSymbols = ["briefcase", "building.2", "desktopcomputer", "laptopcomputer",
            "chevron.left.forwardslash.chevron.right", "terminal", "sparkles", "brain.head.profile", "lightbulb",
            "gamecontroller", "beach.umbrella", "cup.and.saucer", "music.note", "film", "paintpalette", "camera",
            "house", "book", "graduationcap", "cart", "airplane", "dumbbell", "leaf", "heart"]
        if searchSymbols.contains(icon) || SpacePalette.symbols.contains(icon) { return icon }
        return GeckoSessionImport.zenSymbol(icon)
    }

    /// The first Yab Space's physical Chromium profile is the shared sign-in.
    static func yabSharedFolder(in root: URL) -> String {
        let first = "00000000-0000-0000-0000-000000000001"
        let receipt = root.appending(path: "ChromiumProfiles/\(first)-shared.json")
        guard let handle = try? FileHandle(forReadingFrom: receipt) else { return "space-" + first }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 1024 * 1024 + 1), data.count <= 1024 * 1024,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let value = object["physical"] as? String, let id = UUID(uuidString: value) else { return "space-" + first }
        return "space-" + id.uuidString
    }

    /// Yab stores a space list and a separate JSON session per space.
    static func yabSpaces(in root: URL, profile wanted: String, sharedOverride: Bool? = nil) -> [ImportedData.Space] {
        let first = "00000000-0000-0000-0000-000000000001"
        func read(_ name: String) -> Any? {
            let file = root.appending(path: name)
            guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: 10 * 1024 * 1024 + 1), data.count <= 10 * 1024 * 1024 else { return nil }
            return try? JSONSerialization.jsonObject(with: data)
        }
        let listed = read("spaces.json") as? [[String: Any]]
        guard listed != nil || FileManager.default.fileExists(atPath: root.appending(path: "session.json").path) else { return [] }
        let spaces = listed?.isEmpty == false ? (listed ?? []) : [["id": first, "name": "Personal"]]
        let sharedFolder = yabSharedFolder(in: root)
        let sharedEnabled = sharedOverride ?? (UserDefaults(suiteName: "dev.serafim.fast")?.bool(forKey: "pins.everySpace") == true)
        let sharedRows = ((read("session-00000000-0000-0000-0000-000000000A11.json") as? [String: Any])?["tabs"] as? [[String: Any]] ?? [])
        var seenSpaceIDs = Set<String>()
        return spaces.prefix(200).compactMap { item in
            guard let rawID = item["id"] as? String, let id = UUID(uuidString: rawID)?.uuidString,
                  seenSpaceIDs.insert(id).inserted else { return nil }
            let own = item["ownSignIns"] as? Bool == true
            let signsIn = (item["signInWith"] as? String).flatMap(UUID.init(uuidString:))?.uuidString ?? id
            let receipt = read("ChromiumProfiles/\(signsIn)-named.json") as? [String: Any]
            let physical = (receipt?["physical"] as? String).flatMap(UUID.init(uuidString:))?.uuidString ?? signsIn
            let folder = own ? "space-" + physical : sharedFolder
            guard wanted.caseInsensitiveCompare(folder) == .orderedSame || (!own && wanted == "Default") else { return nil }
            let filename = id == first ? "session.json" : "session-\(id).json"
            let entries = ((read(filename) as? [String: Any])?["tabs"] as? [[String: Any]] ?? [])
            var pins: [ImportedData.Space.Pin] = [], folders: [ImportedData.Space.Folder] = []
            var seenFolders = Set<String>(), open: [(title: String, url: URL)] = []
            var favorites: [(title: String, url: URL)] = []
            let rows = entries.map { ($0, false) } + (sharedEnabled && !own ? sharedRows.map { ($0, true) } : [])
            for (entry, shared) in rows.prefix(5000) {
                let isTile = !(entry["pin"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if shared && !isTile { continue }
                if sharedEnabled && !own && isTile && !shared { continue }
                let kept = entry["kept"] as? Bool == true
                let candidates = isTile || kept
                    ? [entry["home"] as? String, entry["url"] as? String]
                    : [entry["url"] as? String]
                guard let url = candidates.compactMap({ $0.flatMap(URL.init(string:)) }).first(where: {
                    ["http", "https"].contains($0.scheme?.lowercased() ?? "") && $0.host()?.isEmpty == false && $0.user == nil && $0.password == nil
                }) else { continue }
                let title = entry["name"] as? String ?? entry["homeTitle"] as? String ?? entry["title"] as? String ?? url.host() ?? ""
                if isTile {
                    if !favorites.contains(where: { $0.url == url }) { favorites.append((title, url)) }
                    continue
                }
                guard kept else { open.append((title, url)); continue }
                var parent: String?
                let path = (entry["folderPath"] as? [[String: Any]] ?? []).prefix(64)
                for step in path {
                    guard let folderID = step["id"] as? String, !folderID.isEmpty else { continue }
                    if seenFolders.insert(folderID).inserted { folders.append(.init(sourceID: folderID, name: step["name"] as? String ?? "Folder", parentID: parent, isExpanded: nil)) }
                    parent = folderID
                }
                if let folderID = entry["folder"] as? String, !folderID.isEmpty {
                    if seenFolders.insert(folderID).inserted { folders.append(.init(sourceID: folderID, name: entry["folderName"] as? String ?? "Folder", parentID: parent, isExpanded: nil)) }
                    parent = folderID
                }
                pins.append(.init(title: title, url: url, folderID: parent))
            }
            let paint = item["paint"] as? [String: Any]
            return ImportedData.Space(sourceID: id, name: item["name"] as? String ?? "Space", pinned: pins, folders: folders, open: open, favorites: favorites, themeHue: namedThemeHue(paint?["swatch"] as? String), symbol: importedSpaceSymbol(item["icon"] as? String), profileKey: folder.caseInsensitiveCompare(sharedFolder) == .orderedSame ? nil : folder)
        }
    }

    /// Ardia's session lists profiles as Spaces and pins by tab/group ID.
    static func ardiaSpaces(_ data: Data, profile wanted: String) -> [ImportedData.Space] {
        guard data.count <= 10 * 1024 * 1024,
              let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let profiles = top["profiles"] as? [String: [String: Any]] else { return [] }
        func indexed(_ key: String) -> [String: [String: Any]] {
            var result: [String: [String: Any]] = [:]
            for item in (top[key] as? [[String: Any]] ?? []).prefix(10_000) {
                if let id = item["id"] as? String, result[id] == nil { result[id] = item }
            }
            return result
        }
        let tabs = indexed("tabs"), windows = indexed("windows"), groups = indexed("groups")
        // Ardia lists a subfolder's tabs in each ancestor too. Build the
        // deepest-folder lookup once instead of scanning every group per tab.
        func depth(_ id: String) -> Int {
            var current: String? = id, seen = Set<String>()
            while let value = current, seen.count < 64, seen.insert(value).inserted {
                current = groups[value]?["parentId"] as? String
            }
            return seen.count
        }
        var folderOf: [String: String] = [:], folderDepth: [String: Int] = [:]
        for (id, group) in groups.sorted(by: { $0.key < $1.key }) where group["pinned"] as? Bool != false {
            let level = depth(id)
            folderDepth[id] = level
            for tabID in group["tabIds"] as? [String] ?? [] {
                if let previous = folderOf[tabID], (folderDepth[previous] ?? 0) >= level { continue }
                folderOf[tabID] = id
            }
        }
        var profileIDs = Set<String>()
        let order = (top["profileOrder"] as? [String] ?? []).filter { profiles[$0] != nil && profileIDs.insert($0).inserted }
        let ids = order + profiles.keys.filter { !order.contains($0) }.sorted()
        var seenWindows = Set<String>()
        var windowIDs = (top["windowOrder"] as? [String] ?? []).filter { windows[$0] != nil && seenWindows.insert($0).inserted }
        windowIDs += windows.keys.filter { !windowIDs.contains($0) }.sorted()
        if let focused = top["focusedWindowId"] as? String, windows[focused] != nil {
            windowIDs.removeAll { $0 == focused }; windowIDs.insert(focused, at: 0)
        }
        return ids.prefix(200).compactMap { id in
            guard let profile = profiles[id] else { return nil }
            let dataID = profile["dataId"] as? String ?? id
            let profileKey = dataID.lowercased() == "default" ? "Default" : "Profile \(dataID)"
            guard profileKey == wanted else { return nil }
            var pins: [ImportedData.Space.Pin] = [], folders: [ImportedData.Space.Folder] = []
            var open: [(title: String, url: URL)] = []
            var favorites: [(title: String, url: URL)] = []
            var seenPins = Set<String>(), seenFolders = Set<String>(), seenOpen = Set<String>()
            func take(_ tab: [String: Any], groupMap: [String: [String: Any]], folderID: String?) {
                guard pins.count + favorites.count < 5000, tab["pin"] != nil || folderID != nil else { return }
                let key = tab["pinKey"] as? String ?? tab["id"] as? String ?? UUID().uuidString
                guard seenPins.insert(key).inserted else { return }
                let candidates = [tab["pinnedUrl"] as? String, tab["url"] as? String]
                guard let url = candidates.compactMap({ $0.flatMap(URL.init(string:)) }).first(where: {
                    ["http", "https"].contains($0.scheme?.lowercased() ?? "") && $0.host()?.isEmpty == false && $0.user == nil && $0.password == nil
                }) else { return }
                let title = tab["customTitle"] as? String ?? tab["title"] as? String ?? url.host() ?? ""
                if (tab["pin"] as? [String: Any])?["as"] as? String == "tile" {
                    if !favorites.contains(where: { $0.url == url }) { favorites.append((title, url)) }
                    return
                }
                var chain: [(String, [String: Any])] = [], cursor = folderID, seen = Set<String>()
                while let current = cursor, chain.count < 64, seen.insert(current).inserted, let group = groupMap[current] {
                    chain.insert((current, group), at: 0); cursor = group["parentId"] as? String
                }
                var parent: String?
                for (folder, item) in chain {
                    if seenFolders.insert(folder).inserted {
                        folders.append(.init(sourceID: folder, name: item["name"] as? String ?? "Folder", parentID: parent, isExpanded: nil))
                    }
                    parent = folder
                }
                pins.append(.init(title: title, url: url, folderID: parent))
            }
            for window in windowIDs {
                for tabID in (windows[window]?["tabIds"] as? [String] ?? []) {
                    guard let tab = tabs[tabID], tab["profileId"] as? String == id else { continue }
                    let folder = folderOf[tabID]
                    if tab["pin"] != nil || folder != nil {
                        take(tab, groupMap: groups, folderID: folder)
                    } else if open.count < 5000, seenOpen.insert(tabID).inserted,
                              let raw = tab["url"] as? String, let url = URL(string: raw),
                              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                              url.host()?.isEmpty == false, url.user == nil, url.password == nil {
                        open.append((tab["customTitle"] as? String ?? tab["title"] as? String ?? url.host() ?? "", url))
                    }
                }
            }
            if pins.isEmpty && favorites.isEmpty, let parked = (top["parkedPins"] as? [String: [String: Any]])?[id] {
                var parkedGroups: [String: [String: Any]] = [:]
                for group in parked["groups"] as? [[String: Any]] ?? [] {
                    if let key = group["id"] as? String { parkedGroups[key] = group }
                }
                for tab in parked["tabs"] as? [[String: Any]] ?? [] { take(tab, groupMap: parkedGroups, folderID: tab["groupId"] as? String) }
            }
            return ImportedData.Space(sourceID: id, name: profile["name"] as? String ?? "Space", pinned: pins, folders: folders, open: open, favorites: favorites, themeHue: namedThemeHue(profile["color"] as? String), symbol: importedSpaceSymbol(profile["icon"] as? String), profileKey: profileKey == "Default" ? nil : profileKey)
        }
    }

    // MARK: Chromium

    private static func chromiumBookmarks(_ file: URL) -> ([(title: String, url: URL)], [(title: String, url: URL)], [ArkBookmark]) {
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let roots = json["roots"] as? [String: Any] else { return ([], [], []) }
        func tree(_ node: [String: Any]) -> ArkBookmark? {
            let title = node["name"] as? String ?? ""
            if node["type"] as? String == "url", let raw = node["url"] as? String, let url = URL(string: raw) {
                return ArkBookmark(title: title, url: url)
            }
            guard node["type"] as? String == "folder" else { return nil }
            return ArkBookmark(title: title, children: (node["children"] as? [[String: Any]] ?? []).compactMap(tree))
        }
        func walk(_ node: [String: Any], into list: inout [(title: String, url: URL)]) {
            if node["type"] as? String == "url", let s = node["url"] as? String, let url = URL(string: s) {
                list.append((node["name"] as? String ?? "", url))
            }
            for child in node["children"] as? [[String: Any]] ?? [] { walk(child, into: &list) }
        }
        var all: [(title: String, url: URL)] = []
        var bar: [(title: String, url: URL)] = []
        if let b = roots["bookmark_bar"] as? [String: Any] {
            // The bar's own top-level links, in order, are the Favourites candidates.
            bar = (b["children"] as? [[String: Any]] ?? []).compactMap { c in
                guard c["type"] as? String == "url", let s = c["url"] as? String, let url = URL(string: s) else { return nil }
                return (c["name"] as? String ?? "", url)
            }
        }
        for key in ["bookmark_bar", "other", "synced"] {
            if let node = roots[key] as? [String: Any] { walk(node, into: &all) }
        }
        let folders = ["bookmark_bar", "other", "synced"].compactMap { roots[$0] as? [String: Any] }.compactMap(tree)
        return (all, bar, folders)
    }

    /// Chromium keeps visit times in microseconds since 1601.
    private static func chromiumDate(_ micros: Int64) -> Date {
        Date(timeIntervalSince1970: Double(micros) / 1_000_000 - 11_644_473_600)
    }

    private static func chromiumHistory(_ file: URL, since: Date?) throws -> [HistoryStore.ImportedVisit] {
        let sinceMicros = since.map { Int64(($0.timeIntervalSince1970 + 11_644_473_600) * 1_000_000) } ?? 0
        return try query(file, sql: """
            SELECT url, title, visit_count, last_visit_time FROM urls
            WHERE hidden = 0 AND last_visit_time > \(sinceMicros)
            ORDER BY visit_count DESC LIMIT 25000
            """) { row in
            guard let url = URL(string: row.text(0)) else { return nil }
            return .init(url: url, title: row.text(1), visitCount: Int(row.int(2)), lastVisit: chromiumDate(row.int(3)), isBookmark: false)
        }
    }

    // MARK: Arc

    /// Arc's spaces with their pinned and unpinned tabs, and its top apps, from StorableSidebar.json.
    static func arcSidebar(profile: String? = nil) throws -> (spaces: [ImportedData.Space], topApps: [(title: String, url: URL)], favoritesByProfile: [String: [(title: String, url: URL)]]) {
        try arcSidebar(file: support.appending(path: "Arc/StorableSidebar.json"), profile: profile)
    }

    static func arcSidebar(file: URL, profile: String? = nil) throws -> (spaces: [ImportedData.Space], topApps: [(title: String, url: URL)], favoritesByProfile: [String: [(title: String, url: URL)]]) {
        guard FileManager.default.fileExists(atPath: file.path) else { return ([], [], [:]) }
        guard let bytes = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw ImportError.unreadable("Arc sidebar") }
        guard bytes <= ArcSidebarImport.maximumBytes else { throw ArcSidebarImport.ImportError.tooLarge }
        let data = try Data(contentsOf: file)
        return arcSidebar(try ArcSidebarImport(data: data, allowEmpty: true), profile: profile)
    }

    static func arcSidebar(_ data: Data, profile: String? = nil) -> (spaces: [ImportedData.Space], topApps: [(title: String, url: URL)], favoritesByProfile: [String: [(title: String, url: URL)]]) {
        guard let sidebar = try? ArcSidebarImport(data: data) else { return ([], [], [:]) }
        return arcSidebar(sidebar, profile: profile)
    }

    static func arcSidebar(_ sidebar: ArcSidebarImport, profile: String?) -> (spaces: [ImportedData.Space], topApps: [(title: String, url: URL)], favoritesByProfile: [String: [(title: String, url: URL)]]) {
        let selectedKey = profile.map { $0 == "Default" || $0 == "." ? "" : $0 }
        let spaces = sidebar.spaces.filter { selectedKey == nil || ($0.profileKey ?? "") == selectedKey }.map { source in
            var space = ImportedData.Space(sourceID: source.id, name: source.name,
                               pinned: source.pins.map { .init(title: $0.title, url: $0.url, folderID: $0.folderID) },
                               folders: source.folders.map { .init(sourceID: $0.id, name: $0.name, parentID: $0.parentID, isExpanded: $0.isExpanded, icon: $0.icon) },
                               open: source.tabs.map { (title: $0.title, url: $0.url) })
            space.pinSplits = source.pinSplits
            space.tabSplits = source.tabSplits
            space.profileKey = source.profileKey
            space.symbol = source.symbol
            space.favorites = (sidebar.favoritesByProfile[source.profileKey ?? ""] ?? []).map { (title: $0.title, url: $0.url) }
            return space
        }
        let favorites = sidebar.favoritesByProfile.filter { selectedKey == nil || $0.key == selectedKey }
            .mapValues { $0.map { (title: $0.title, url: $0.url) } }
        let topApps = selectedKey.map { favorites[$0] ?? [] } ?? sidebar.favorites.map { (title: $0.title, url: $0.url) }
        return (spaces, topApps, favorites)
    }

    // MARK: Safari

    private static func safariBookmarks(_ file: URL) -> ([(title: String, url: URL)], [(title: String, url: URL)], [ArkBookmark]) {
        guard let data = try? Data(contentsOf: file),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return ([], [], []) }
        func link(_ node: [String: Any]) -> (String, URL)? {
            guard node["WebBookmarkType"] as? String == "WebBookmarkTypeLeaf",
                  let s = node["URLString"] as? String, let url = URL(string: s) else { return nil }
            return ((node["URIDictionary"] as? [String: Any])?["title"] as? String ?? "", url)
        }
        func walk(_ node: [String: Any], into list: inout [(title: String, url: URL)]) {
            if node["Title"] as? String == "com.apple.ReadingList" { return }
            if let l = link(node) { list.append(l) }
            for child in node["Children"] as? [[String: Any]] ?? [] { walk(child, into: &list) }
        }
        var all: [(title: String, url: URL)] = []
        walk(root, into: &all)
        let barNode = (root["Children"] as? [[String: Any]] ?? []).first { $0["Title"] as? String == "BookmarksBar" }
        let bar = (barNode?["Children"] as? [[String: Any]] ?? []).compactMap(link)
        func tree(_ node: [String: Any]) -> ArkBookmark? {
            if node["Title"] as? String == "com.apple.ReadingList" { return nil }
            if let (title, url) = link(node) { return ArkBookmark(title: title, url: url) }
            guard let children = node["Children"] as? [[String: Any]] else { return nil }
            return ArkBookmark(title: node["Title"] as? String ?? "Bookmarks", children: children.compactMap(tree))
        }
        return (all, bar, (root["Children"] as? [[String: Any]] ?? []).compactMap(tree))
    }

    private static func safariHistory(_ file: URL, since: Date?) throws -> [HistoryStore.ImportedVisit] {
        // Safari counts seconds since 2001.
        let sinceRef = since?.timeIntervalSinceReferenceDate ?? 0
        return try query(file, sql: """
            SELECT i.url, v.title, i.visit_count, MAX(v.visit_time) AS last FROM history_items i
            JOIN history_visits v ON v.history_item = i.id
            GROUP BY i.id HAVING last > \(sinceRef)
            ORDER BY i.visit_count DESC LIMIT 25000
            """) { row in
            guard let url = URL(string: row.text(0)) else { return nil }
            return .init(url: url, title: row.text(1), visitCount: Int(row.int(2)),
                         lastVisit: Date(timeIntervalSinceReferenceDate: row.double(3)), isBookmark: false)
        }
    }

    private static func importableWebURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw), ["http", "https"].contains(url.scheme?.lowercased()),
              url.host != nil, url.user == nil, url.password == nil else { return nil }
        return url
    }

    /// Gecko keeps folders and links as rows in places.sqlite. Rebuild the user-visible roots,
    /// excluding the internal tags tree and guarding against cycles in damaged databases.
    private static func geckoBookmarkTree(_ file: URL) throws -> [ArkBookmark] {
        struct Item {
            let id: Int64
            let parent: Int64
            let kind: Int64
            let title: String
            let url: String
            let guid: String
        }
        let rows: [Item] = try query(file, sql: """
            SELECT b.id,b.parent,b.type,COALESCE(b.title,p.title,''),COALESCE(p.url,''),COALESCE(b.guid,'')
            FROM moz_bookmarks b LEFT JOIN moz_places p ON p.id=b.fk
            WHERE b.type IN (1,2) ORDER BY b.parent,b.position
            """) { row in
                Item(id: row.int(0), parent: row.int(1), kind: row.int(2), title: row.text(3), url: row.text(4), guid: row.text(5))
            }
        let byParent = Dictionary(grouping: rows, by: \.parent)
        let byGuid = Dictionary(rows.filter { !$0.guid.isEmpty }.map { ($0.guid, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<Int64>()
        func children(_ parent: Int64, depth: Int) -> [ArkBookmark] {
            guard depth < 64 else { return [] }
            return (byParent[parent] ?? []).compactMap { item in
                if item.kind == 1 {
                    return importableWebURL(item.url).map { ArkBookmark(title: item.title, url: $0) }
                }
                guard item.guid != "tags________", seen.insert(item.id).inserted else { return nil }
                return ArkBookmark(title: item.title.isEmpty ? "Folder" : item.title,
                                   children: children(item.id, depth: depth + 1))
            }
        }
        var result: [ArkBookmark] = []
        for (guid, name) in [("toolbar_____", "Bookmarks Toolbar"), ("menu________", "Bookmarks Menu"),
                             ("unfiled_____", "Other Bookmarks"), ("mobile______", "Mobile Bookmarks")] {
            guard let root = byGuid[guid] else { continue }
            let nodes = children(root.id, depth: 0)
            if !nodes.isEmpty { result.append(ArkBookmark(title: name, children: nodes)) }
        }
        return result
    }

    // MARK: SQLite

    struct Row {
        let stmt: OpaquePointer
        func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
        func double(_ i: Int32) -> Double { sqlite3_column_double(stmt, i) }
        var fields: [String: String] {
            var result: [String: String] = [:]
            for index in 0..<sqlite3_column_count(stmt) {
                let type = sqlite3_column_type(stmt, index)
                guard type == SQLITE_TEXT || type == SQLITE_INTEGER || type == SQLITE_FLOAT else { continue }
                guard let name = sqlite3_column_name(stmt, index), let value = sqlite3_column_text(stmt, index) else { continue }
                result[String(cString: name)] = String(cString: value)
            }
            return result
        }
    }

    /// Zen versions before window sync kept their sidebar in places.sqlite.
    static func zenDatabaseSpaces(_ file: URL, source: ImportSource, profile: String) throws -> [ImportedData.Space] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let (workspaceRows, pinRows) = try withDatabaseCopy(file) { db in
            let workspaces = try query(db, sql: "SELECT * FROM zen_workspaces ORDER BY position, created_at LIMIT 200") { $0.fields }
            let pins = try query(db, sql: "SELECT * FROM zen_pins ORDER BY position LIMIT 10000") { $0.fields }
            return (workspaces, pins)
        }
        var spaces: [ImportedData.Space] = []
        var indices: [String: Int] = [:]
        for row in workspaceRows {
            guard let id = row["uuid"], !id.isEmpty, indices[id] == nil else { continue }
            indices[id] = spaces.count
            spaces.append(.init(sourceID: "\(source.id)/\(profile)/\(id)", name: row["name"].flatMap { $0.isEmpty ? nil : $0 } ?? "Space", pinned: [], folders: [], open: []))
            if let value = row["theme_colors"]?.data(using: .utf8),
               let colours = try? JSONSerialization.jsonObject(with: value) as? [[String: Any]] {
                let theme: [String: Any] = ["gradientColors": colours,
                    "rotation": Double(row["theme_rotation"] ?? "") ?? 135,
                    "texture": Double(row["theme_texture"] ?? "") ?? 0]
                spaces[spaces.count - 1].gradient = GeckoSessionImport.zenGradient(theme)
                spaces[spaces.count - 1].themeHue = GeckoSessionImport.zenHue(theme)
            }
            spaces[spaces.count - 1].symbol = GeckoSessionImport.zenSymbol(row["icon"])
        }
        guard !spaces.isEmpty else { return [] }
        var folderRows: [String: [String: String]] = [:]
        for row in pinRows where (Int(row["is_group"] ?? "0") ?? 0) != 0 {
            if let id = row["uuid"], !id.isEmpty { folderRows[id] = row }
        }
        var placed: [Int: Set<String>] = [:]
        var imported = 0
        for row in pinRows where (Int(row["is_group"] ?? "0") ?? 0) == 0 {
            guard imported < 5000, let url = importableWebURL(row["url"] ?? "") else { continue }
            let title = row["title"].flatMap { $0.isEmpty ? nil : $0 } ?? url.host() ?? url.absoluteString
            if (Int(row["is_essential"] ?? "0") ?? 0) != 0 {
                if !spaces[0].favorites.contains(where: { $0.url == url }) { spaces[0].favorites.append((title, url)); imported += 1 }
                continue
            }
            let index = row["workspace_uuid"].flatMap { indices[$0] } ?? 0
            var chain: [String] = [], seen = Set<String>()
            var cursor = row["folder_parent_uuid"]
            while let id = cursor, let folder = folderRows[id], seen.count < 64, seen.insert(id).inserted {
                chain.append(id)
                cursor = folder["folder_parent_uuid"]
            }
            var parent: String?
            for id in chain.reversed() {
                if placed[index, default: []].insert(id).inserted {
                    spaces[index].folders.append(.init(sourceID: id, name: folderRows[id]?["title"] ?? "Folder", parentID: parent, isExpanded: nil))
                }
                parent = id
            }
            spaces[index].pinned.append(.init(title: title, url: url, folderID: parent))
            imported += 1
        }
        return spaces
    }

    /// Runs a query on a copy of a browser's database: the browser may be running and holding a lock.
    private static func query<T>(_ file: URL, sql: String, map: (Row) -> T?) throws -> [T] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try withDatabaseCopy(file) { try query($0, sql: sql, map: map) }
    }

    private static func withDatabaseCopy<T>(_ file: URL, body: (OpaquePointer) throws -> T) throws -> T {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appending(path: "ark-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let copy = tmp.appending(path: file.lastPathComponent)
        do {
            try fm.copyItem(at: file, to: copy)
            for suffix in ["-wal", "-shm"] where fm.fileExists(atPath: file.path + suffix) {
                try fm.copyItem(atPath: file.path + suffix, toPath: copy.path + suffix)
            }
        } catch {
            throw file.path.hasPrefix(safariFolder.path) ? ImportError.needsFullDiskAccess : ImportError.unreadable(file.lastPathComponent)
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw ImportError.unreadable(file.lastPathComponent)
        }
        defer { sqlite3_close(db) }
        return try body(db)
    }

    private static func query<T>(_ db: OpaquePointer, sql: String, map: (Row) -> T?) throws -> [T] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw ImportError.unreadable("browser database") }
        defer { sqlite3_finalize(stmt) }
        var out: [T] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let v = map(Row(stmt: stmt)) { out.append(v) }
        }
        return out
    }
}

// MARK: - Landing it in Ark

extension Library {
    /// Import bookmarks as unloaded pins, keeping visits and Favourites separate.
    @discardableResult
    func land(_ data: ImportedData, from source: ImportSource, options: ImportOptions) async -> ImportResult {
        var result = ImportResult()
        let profileMapKey = "ark.importedProfileIDs"
        var profileMap = UserDefaults.standard.dictionary(forKey: profileMapKey) as? [String: String] ?? [:]
        func destinationProfile(_ key: String?) -> UUID? {
            guard let key, !key.isEmpty else { return nil }
            let mapKey = "\(source.id):\(key)"
            if let savedID = profileMap[mapKey].flatMap(UUID.init(uuidString:)),
               settings.websiteProfiles.contains(where: { $0.id == savedID }) { return savedID }
            guard let profile = WebsiteProfile(name: "\(source.name) \(key)") else { return nil }
            settings.websiteProfiles.append(profile)
            profileMap[mapKey] = profile.id.uuidString
            return profile.id
        }
        let importedProfile = (options.bookmarks != .skip || options.history) ? destinationProfile(data.sourceProfileKey) : nil
        if options.history {
            await profileHistory.store(for: importedProfile).importVisits(data.history)
            result.history = data.history.count
        }
        let importedKey = "importedSpaces"
        var already = Set(UserDefaults.standard.stringArray(forKey: importedKey) ?? [])
        for imported in data.spaces where options.includes(imported.sourceID) && !already.contains("\(source.id):\(imported.sourceID)") {
            already.insert("\(source.id):\(imported.sourceID)")
            let taken = Set(spaces.map(\.name))
            let name = taken.contains(imported.name) ? "\(imported.name) (\(source.name))" : imported.name
            let space = addSpace()
            space.name = name
            space.websiteProfileID = destinationProfile(imported.profileKey)
            let window = activeWindow
            imported.populate(space, windowKey: window?.windowKey)
            if let window {
                let splits = imported.pinSplits.compactMap { TabSplit(importing: $0, from: space.pinned) }
                    + imported.tabSplits.compactMap { TabSplit(importing: $0, from: space.today) }
                window.setSplits(splits, in: space)
            }
            window?.foldedTodayGroupIDs.formUnion(imported.foldedOpenGroupIDs)
            for favorite in imported.favorites where !isFavorite(favorite.url, profileID: space.websiteProfileID) {
                addFavorite(url: favorite.url, title: favorite.title, profileID: space.websiteProfileID)
                result.favourites += 1
            }
            result.spaces += 1
            result.tabs += imported.pinned.count + imported.open.count
        }
        if options.arcSpaces {
            for (key, favorites) in data.arcFavoritesByProfile where !favorites.isEmpty {
                let profile = destinationProfile(key.isEmpty ? nil : key)
                for favorite in favorites where !isFavorite(favorite.url, profileID: profile) {
                    addFavorite(url: favorite.url, title: favorite.title, profileID: profile)
                    result.favourites += 1
                }
            }
        }
        // Import Spaces first so a browser profile can use its own newly imported Space.
        if options.bookmarks != .skip {
            var known = Set(data.bookmarkTree.flatMap(\.descendants).compactMap(\.url))
            let extras = data.bookmarks.compactMap { entry -> ArkBookmark? in
                guard ArkBookmark.supports(entry.url), known.insert(entry.url).inserted else { return nil }
                return ArkBookmark(title: entry.title, url: entry.url)
            }
            let tree = data.bookmarkTree + extras
            if !tree.isEmpty {
                let candidates = bookmarkSpaces(for: importedProfile)
                let destination: Space
                if let space = candidates.first(where: { $0 === activeWindow?.currentSpace }) ?? candidates.first {
                    destination = space
                } else {
                    destination = addSpace()
                    destination.websiteProfileID = importedProfile
                    destination.name = settings.websiteProfiles.first { $0.id == importedProfile }?.name ?? source.name
                    result.spaces += 1
                }
                result.bookmarks = importBookmarkPins(tree, into: destination)
            }
            if options.bookmarks == .pinsAndFavourites {
                let room = max(0, options.favouriteCount - favorites(for: importedProfile).count)
                for b in data.bar.filter({ ArkBookmark.supports($0.url) }).prefix(room) where !isFavorite(b.url, profileID: importedProfile) {
                    addFavorite(url: b.url, title: b.title, profileID: importedProfile)
                    result.favourites += 1
                }
            }
        }
        UserDefaults.standard.set(Array(already), forKey: importedKey)
        UserDefaults.standard.set(profileMap, forKey: profileMapKey)
        scheduleSave()
        return result
    }
}

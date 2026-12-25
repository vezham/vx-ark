import BrowserCore
import Foundation
import Suggest

/// An older Arc import could create a second sidebar after a restore or sync.
/// Only fold a complete, receipt-backed copy into a matching local original.
/// Never open, move or remove a website data store.
struct ArcDuplicateRepair {
    static let profilesKey = "ark.importedProfileIDs"
    static let receiptKey = "ark.arcMigration.receipt"
    static let sessionKey = "ark.window.firstSplitSession"
    static let baselineKey = "ark.arcMigration.repairedSpaces"

    enum Conflict: Error, LocalizedError {
        case ambiguous, websiteData, history, edits, layouts, sync, changed, clearing

        var errorDescription: String? {
            switch self {
            case .ambiguous: "Ark couldn’t identify a complete duplicate Arc import."
            case .websiteData: "The imported copy has its own website data. Keep both profiles to preserve their sign-ins."
            case .history: "The imported profile has separate browsing history. Keep both profiles."
            case .edits: "The copies contain different tabs, folders or favourites. Keep both copies to preserve your changes."
            case .layouts: "The copies have conflicting split views. Keep both copies."
            case .sync: "Turn off browser sync on this Mac before repairing. Reconnecting to an unchanged sync folder can bring back duplicates."
            case .changed: "The library changed. Review the duplicate import again."
            case .clearing: "Turn off clearing website data on quit and starting with a fresh window before repairing. This protects your sign-ins and Today tabs."
            }
        }
    }

    struct Plan {
        let state: Data
        let preferences: [String: Any]
        let profiles: [UUID: UUID]
        let spaces: [UUID: UUID]
        let archiveCount: Int

        // Bind consent to the exact source and destination, even across a relaunch.
        var identities: [String] {
            (profiles.map { "\($0.key):\($0.value)" } + spaces.map { "\($0.key):\($0.value)" }).sorted()
        }
    }

    private struct Page: Decodable { let visitCount: Int }
    private struct ArchivedOwner: Decodable { let profileID: UUID? }
    private struct Session: Codable {
        var splits: [UUID: SpaceSplitGroups]
        var space: UUID
    }

    private var aliases: [UUID: UUID] = [:]
    private var profiles: [UUID: UUID] = [:]
    private var spaces: [UUID: UUID] = [:]
    private let imported: Set<UUID>

    private func target(_ id: UUID) -> UUID { aliases[id] ?? id }

    private mutating func bind(_ old: UUID, to new: UUID) throws {
        guard old != new, aliases[old] == nil, aliases[new] == nil else { throw Conflict.ambiguous }
        aliases[old] = new
    }

    static func plan(in directory: URL, preferences: [String: Any], stores: Set<UUID>) throws -> Plan? {
        guard let ids = preferences[profilesKey] as? [String: String],
              let receipt = preferences[receiptKey] as? [String: String], !receipt.isEmpty else { return nil }
        var snapshot = try JSONDecoder().decode(BrowserSnapshot.self, from: Data(contentsOf: directory.appending(path: "state.json")))
        guard let settings = snapshot.settings else { return nil }
        let names = Dictionary(grouping: settings.websiteProfiles, by: \.name)
        let mapped = Set(ids.values.compactMap(UUID.init(uuidString:)))
        var repair = Self(imported: Set(receipt.values.compactMap(UUID.init(uuidString:))))
        let owners = Set(snapshot.spaces.compactMap(\.websiteProfileID))
        for (key, value) in ids where key.hasPrefix("arc:") {
            guard let id = UUID(uuidString: value),
                  let profile = settings.websiteProfiles.first(where: { $0.id == id }),
                  let pair = names[profile.name], pair.count > 1 else { continue }
            guard pair.count == 2, let original = pair.first(where: { !mapped.contains($0.id) }),
                  ids.values.filter({ $0 == value }).count == 1 else { throw Conflict.ambiguous }
            guard !stores.contains(id) else { throw Conflict.websiteData }
            guard profile.newDocumentProvider == nil,
                  snapshot.profileNewTabTiles?[value]?.isEmpty != false else { throw Conflict.edits }
            let keep = original.id
            try repair.bind(id, to: keep)
            repair.profiles[id] = keep
            let copies = snapshot.profileFavorites?[value] ?? []
            let existing = snapshot.profileFavorites?[keep.uuidString] ?? []
            guard copies.count == existing.count else { throw Conflict.edits }
            for (copy, local) in zip(copies, existing) {
                var comparison = copy
                comparison.id = local.id
                guard comparison == local else { throw Conflict.edits }
                try repair.bind(copy.id, to: local.id)
            }
            snapshot.profileFavorites?.removeValue(forKey: value)
            snapshot.profileNewTabTiles?.removeValue(forKey: value)

            // No history writes. Profiles without a Space must still have
            // corroborating data, and the original must cover every page.
            func history(_ profile: UUID) throws -> [String: Page] {
                let url = directory.appending(path: "Profiles/\(profile)/history.json")
                guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
                return try JSONDecoder().decode([String: Page].self, from: Data(contentsOf: url))
            }
            let source = try history(id)
            let local = try history(keep)
            guard source.allSatisfy({ (local[$0.key]?.visitCount ?? -1) >= $0.value.visitCount }) else { throw Conflict.history }
            guard owners.contains(id) || !source.isEmpty || !copies.isEmpty else { throw Conflict.ambiguous }
        }
        guard !repair.profiles.isEmpty else { return nil }
        // Archived shared Spaces live in a different file. Refuse the repair
        // if one would be orphaned by the change of ownership.
        let shared = directory.appending(path: "archived-spaces.json")
        if FileManager.default.fileExists(atPath: shared.path) {
            let archived = try JSONDecoder().decode([ArchivedOwner].self, from: Data(contentsOf: shared))
            guard archived.allSatisfy({ $0.profileID.flatMap { repair.profiles[$0] } == nil }) else { throw Conflict.edits }
        }
        try repair.matchSpaces(&snapshot)
        guard !repair.spaces.isEmpty else { throw Conflict.ambiguous }
        snapshot.settings?.websiteProfiles.removeAll { repair.profiles[$0.id] != nil }
        snapshot.selectedSpaceID = snapshot.selectedSpaceID.map(repair.target)
        let before = snapshot.archive.count
        try repair.matchArchive(&snapshot)
        func mappedValue(_ value: String) -> String {
            UUID(uuidString: value).flatMap { repair.aliases[$0]?.uuidString } ?? value
        }
        var defaults: [String: Any] = [
            profilesKey: ids.mapValues(mappedValue), receiptKey: receipt.mapValues(mappedValue),
            baselineKey: Array(Set((preferences[baselineKey] as? [String] ?? []) + repair.spaces.values.map(\.uuidString)))
        ]
        if let data = preferences[sessionKey] as? Data, !data.isEmpty {
            var session = try JSONDecoder().decode(Session.self, from: data)
            session.splits = try repair.remap(session.splits)
            session.space = repair.target(session.space)
            defaults[sessionKey] = try JSONEncoder().encode(session)
        }
        let state = try JSONEncoder().encode(snapshot)
        _ = try JSONDecoder().decode(BrowserSnapshot.self, from: state)
        return Plan(state: state, preferences: defaults, profiles: repair.profiles,
                    spaces: repair.spaces, archiveCount: before - snapshot.archive.count)
    }

    private mutating func matchSpaces(_ snapshot: inout BrowserSnapshot) throws {
        let copies = snapshot.spaces.filter { $0.websiteProfileID.flatMap { profiles[$0] } != nil }
        for copy in copies {
            guard imported.contains(copy.id), copy.name.hasSuffix(" (Arc)"),
                  let owner = copy.websiteProfileID.flatMap({ profiles[$0] }) else { throw Conflict.ambiguous }
            let name = String(copy.name.dropLast(" (Arc)".count))
            let matches = snapshot.spaces.indices.filter {
                snapshot.spaces[$0].websiteProfileID == owner && snapshot.spaces[$0].name == name
            }
            guard matches.count == 1, let index = matches.first else { throw Conflict.ambiguous }
            var local = snapshot.spaces[index]
            guard !imported.contains(local.id), !spaces.values.contains(local.id),
                  copy.splitPair == nil, copy.pinned.count == local.pinned.count,
                  (copy.pinFolders ?? []).count == (local.pinFolders ?? []).count else { throw Conflict.edits }
            try bind(copy.id, to: local.id)
            spaces[copy.id] = local.id
            for (folder, original) in zip(copy.pinFolders ?? [], local.pinFolders ?? []) {
                guard imported.contains(folder.id), folder.feed == nil, original.feed == nil,
                      folder.name == original.name else { throw Conflict.edits }
                try bind(folder.id, to: original.id)
            }
            for (folder, original) in zip(copy.pinFolders ?? [], local.pinFolders ?? []) {
                guard folder.parentID.map(target) == original.parentID else { throw Conflict.edits }
            }
            for (pin, original) in zip(copy.pinned, local.pinned) {
                guard imported.contains(pin.id), pin.resolvedPinnedHomeURL != nil, pin.url == pin.resolvedPinnedHomeURL,
                      pin.resolvedPinnedHomeURL == original.resolvedPinnedHomeURL,
                      pin.pinFolderID.map(target) == original.pinFolderID, pin.interactionState == nil,
                      pin.favoriteID == nil, pin.websiteSessionProfileID == nil,
                      pin.customTitle == original.customTitle, pin.customIcon == original.customIcon else { throw Conflict.edits }
                try bind(pin.id, to: original.id)
            }
            // An open favourite is not another copy of a Today tab. Consume
            // each original at most once, even if a URL occurs several times.
            var remaining = local.today.filter { $0.favoriteID == nil }
            for tab in copy.today {
                guard imported.contains(tab.id), tab.url != nil, tab.interactionState == nil, tab.favoriteID == nil,
                      tab.websiteSessionProfileID == nil, tab.todayGroup == nil else { throw Conflict.edits }
                if let match = remaining.firstIndex(where: { $0.url == tab.url }) {
                    try bind(tab.id, to: remaining.remove(at: match).id)
                } else {
                    local.today.append(tab)
                }
            }
            snapshot.spaces[index] = local
        }
        snapshot.spaces.removeAll { spaces[$0.id] != nil }
        for space in snapshot.spaces {
            for tab in space.today + space.pinned {
                guard tab.websiteSessionProfileID.flatMap({ profiles[$0] }) == nil else { throw Conflict.edits }
            }
        }
    }

    private struct Closure: Hashable {
        let url: URL
        let profile: UUID?
        let info: TabArchiveInfo
        let title: String
        let customTitle: String?
        let customIcon: String?
    }

    private mutating func matchArchive(_ snapshot: inout BrowserSnapshot) throws {
        var originals: [Closure: [UUID]] = [:]
        func key(_ tab: TabRecord) -> Closure? {
            guard let info = tab.archiveInfo, let url = tab.url else { return nil }
            return Closure(url: url, profile: tab.websiteSessionProfileID, info: info, title: tab.title,
                           customTitle: tab.customTitle, customIcon: tab.customIcon)
        }
        for i in snapshot.archive.indices {
            var tab = snapshot.archive[i]
            tab.websiteSessionProfileID = tab.websiteSessionProfileID.map(target)
            if let info = tab.archiveInfo, let id = info.spaceID, let local = spaces[id] {
                tab.archiveInfo = TabArchiveInfo(date: info.date, automatic: info.automatic, spaceID: local,
                                                 origin: info.origin, needsProfile: info.needsProfile)
            }
            snapshot.archive[i] = tab
            if !imported.contains(tab.id), let k = key(tab) { originals[k, default: []].append(tab.id) }
        }
        var removed = Set<UUID>()
        for tab in snapshot.archive where imported.contains(tab.id) {
            guard let k = key(tab), let id = originals[k]?.popLast() else { continue }
            guard tab.interactionState == nil else { throw Conflict.edits }
            try bind(tab.id, to: id)
            removed.insert(tab.id)
        }
        snapshot.archive.removeAll { removed.contains($0.id) }
    }

    private func remap(_ splits: [UUID: SpaceSplitGroups]) throws -> [UUID: SpaceSplitGroups] {
        func rewrite(_ layout: SiteSplitLayout) -> SiteSplitLayout {
            switch layout {
            case .pane(let id): .pane(target(id))
            case let .divided(axis, ratio, first, second): .divided(axis, ratio, rewrite(first), rewrite(second))
            }
        }
        var result = splits.filter { spaces[$0.key] == nil }
        for (id, groups) in splits where spaces[id] != nil {
            var kept = result[target(id)]?.groups ?? []
            for var group in groups.groups {
                group.layout = rewrite(group.layout)
                group.focused = target(group.focused)
                group.favoriteID = group.favoriteID.map(target)
                if kept.contains(group) { continue }
                let members = Set(group.tabs)
                guard members.count == group.tabs.count, members.contains(group.focused),
                      kept.allSatisfy({ members.isDisjoint(with: $0.tabs) }) else { throw Conflict.layouts }
                kept.append(group)
            }
            result[target(id)] = SpaceSplitGroups(kept)
        }
        return result
    }
}

import BrowserCore
import CryptoKit
import Foundation
import Suggest

/// A local receipt. Keep identifiers and fingerprints only, never a second copy
/// of browsing data. An unchanged source leaves local edits alone.
private struct ArcReceipt {
    private static let key = "ark.arcMigration.receipt"
    private var values = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    var rebuildingSidebar = false

    private func digest(_ text: String) -> String {
        Data(SHA256.hash(data: Data(text.utf8))).base64EncodedString()
    }

    subscript(_ source: String) -> UUID? {
        get { values[digest(source)].flatMap(UUID.init(uuidString:)) }
        set { values[digest(source)] = newValue?.uuidString }
    }

    mutating func changed(_ key: String, _ parts: String...) -> Bool {
        let field = digest("value:" + key)
        let stamp = fingerprint(parts)
        defer { values[field] = stamp }
        // With no baseline, record the source without overwriting local
        // folder state, titles, ordering or an existing split.
        if rebuildingSidebar && values[field] == nil { return false }
        return values[field] != stamp
    }

    private func fingerprint(_ parts: [String]) -> String {
        digest(parts.map { "\($0.utf8.count):" + $0 }.joined())
    }

    func matchesSplit(_ key: String, _ split: TabSplit) -> Bool {
        values[digest("value:" + key)] == fingerprint([String(describing: split.layout), split.focused.uuidString])
    }

    mutating func forget(_ key: String) { values.removeValue(forKey: digest("value:" + key)) }

    func save() { UserDefaults.standard.set(values, forKey: Self.key) }
}

@MainActor
final class ArcMigrationMerge {
    private let library: Library
    private let options: ArcSelection
    private var receipt = ArcReceipt()
    private var summary = ArcSummary()
    private var profileIDs: [String: UUID] = [:]
    private(set) var reviewProfiles = Set<String>()
    private var recoveredSpaces: [String: UUID] = [:]
    // Read-only aliases for closures from an earlier, complete import batch.
    // Never use these to move tabs or switch profiles.
    private var archiveProfiles: [UUID: UUID] = [:]
    private var archiveSpaces: [UUID: UUID] = [:]
    private var destinations: [String: Space] = [:]
    private var claimedSpaces = Set<UUID>()
    private var tabsByID: [UUID: BrowserTab] = [:]
    private var localMoves = 0
    private var profileConflicts = Set<String>()
    private let legacy = Set(UserDefaults.standard.stringArray(forKey: "importedSpaces") ?? [])
    private let repaired = Set(UserDefaults.standard.stringArray(forKey: ArcDuplicateRepair.baselineKey) ?? [])
    private var window: Browser? { library.windows.first { !$0.isPrivateWindow } }

    init(into library: Library, options: ArcSelection) {
        self.library = library
        self.options = options.resolved
    }

    func apply(_ input: ArcMigration) async -> ArcSummary {
        summary.notes = input.warnings
        let profiles = input.profiles.filter { options.includes(ArcMigration.key($0.folder)) }
        mapProfiles(profiles, snapshot: input)
        tabsByID = Dictionary(library.allTabs.filter { !$0.isPrivate && $0.favoriteID == nil }.map { ($0.id, $0) },
                              uniquingKeysWith: { first, _ in first })
        let spaces = input.spaces.filter(options.includes)
        if options.spaces {
            for source in spaces { importSpace(source) }
        } else if options.archive, input.archive != nil {
            // An archive-only import also uses Space receipts to route closed tabs.
            let local = Dictionary(library.regularSpaces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for source in spaces {
                guard let id = receipt["space:" + source.id] ?? recoveredSpaces[source.id],
                      let space = local[id] else { continue }
                if space.websiteProfileID != profileIDs[source.profileKey ?? ""] {
                    profileConflicts.insert(source.id)
                }
            }
        }
        for profile in profiles {
            let key = ArcMigration.key(profile.folder)
            let id = profileIDs[key]
            if options.favourites, let sidebar = input.sidebar {
                for omissions in sidebar.favoriteOmissions[key] ?? [] {
                    summary.sidebar(omissions, kind: .favourites, splits: false)
                }
                for link in sidebar.favoritesByProfile[key] ?? [] { favorite(link, profile: id) }
            }
            if options.bookmarks, let data = input.stores[key], !data.bookmarks.isEmpty {
                let target = spaces.first { ($0.profileKey ?? "") == key }.flatMap { destinations[$0.id] }
                bookmarks(data, profile: id, in: target, key: key)
            }
        }
        if options.archive, let archive = input.archive { importArchive(archive, spaces: spaces) }
        if !profileConflicts.isEmpty {
            let names = spaces.filter { profileConflicts.contains($0.id) }.map(\.name)
            let affected = names.count == 1 ? "“\(names[0])” uses a different profile" : "\(names.count) Spaces use different profiles"
            summary.notes.append("\(affected) in Ark. To switch a Space, choose Set Profile in Ark, then import again.")
        }
        if localMoves > 0 { summary.notes.append("Kept locally moved tabs and Spaces in their current locations and profiles.") }
        // Bind identities before the first actor hop, so another import cannot
        // see new Spaces without the corresponding receipt.
        receipt.save()
        if !library.saveNow() { summary.notes.append("Ark couldn’t save the changes to disk. Check available storage and retry.") }
        if options.history {
            for profile in profiles {
                let key = ArcMigration.key(profile.folder)
                guard let data = input.stores[key] else { continue }
                summary.hiddenHistory += data.hiddenHistory
                summary.skip(.history, "Arc saved an invalid address.", count: data.invalidHistory)
                guard !data.history.isEmpty else { continue }
                let store = library.profileHistory.store(for: profileIDs[key])
                let stats = await store.mergeHistorySnapshotWithReasons(data.history, allowLocalFiles: true)
                summary.history(stats, sourceCount: data.history.count)
                await store.saveNow()
            }
        }
        return summary
    }

    // Sync and restores can bring back the sidebar without this Mac's local
    // import receipt. Never merge on a Space or profile name alone.
    private func recoverBindings(_ snapshot: ArcMigration, ids: inout [String: String]) {
        guard !snapshot.spaces.isEmpty else { return }
        let profiles = library.settings.websiteProfiles
        let local = library.regularSpaces.filter { $0.id != Preferences.agentSpaceID }
        let bound = snapshot.spaces.compactMap { source in
            receipt["space:" + source.id].map { (source.id, $0) }
        }
        let reserved = Set(bound.map(\.1))
        let mapped = Set(ids.values.compactMap(UUID.init(uuidString:)))
        let profileKeys = snapshot.profiles.map { ArcMigration.key($0.folder) }.filter { !$0.isEmpty }
        let hasBindings = reserved.count == snapshot.spaces.count && profileKeys.allSatisfy { key in
            guard let id = ids["arc:" + key].flatMap(UUID.init(uuidString:)) else { return false }
            return profiles.contains { $0.id == id }
        }
        // An older release could import a second complete copy before hitting
        // the archive cap. Only look for this when some closures lack receipts.
        if hasBindings {
            guard options.archive, local.count >= 2 * reserved.count,
                  profiles.count >= 2 * profileKeys.count,
                  snapshot.archive?.entries.contains(where: { receipt["archive:" + $0.id] == nil }) == true
            else { return }
        }
        let names = Dictionary(grouping: snapshot.profiles, by: { $0.name })
        var candidates: [String: UUID] = [:]
        for profile in snapshot.profiles {
            let key = ArcMigration.key(profile.folder)
            guard !key.isEmpty else { continue }
            if !hasBindings, let id = ids["arc:" + key].flatMap(UUID.init(uuidString:)), profiles.contains(where: { $0.id == id }) {
                candidates[key] = id
            } else if !profile.name.isEmpty, names[profile.name]?.count == 1 {
                let matches = profiles.filter { $0.name == profile.name && !mapped.contains($0.id) }
                if matches.count == 1 { candidates[key] = matches[0].id }
            }
        }
        var matches: [String: UUID] = [:]
        var evidence = Set<String>()
        for source in snapshot.spaces {
            let owner = source.profileKey ?? ""
            let profile = candidates[owner]
            guard owner.isEmpty || profile != nil else { continue }
            if !hasBindings, let known = receipt["space:" + source.id] {
                if local.contains(where: { $0.id == known && $0.websiteProfileID == profile }) {
                    matches[source.id] = known
                    evidence.insert(source.id)
                }
                continue
            }
            // Compare multisets. Split layout and folder sorting can change order,
            // and a URL may legitimately be pinned more than once.
            let pins = source.pins.map { $0.url.absoluteString }.sorted()
            let tabs = source.tabs.map { $0.url.absoluteString }.sorted()
            let found = local.filter { space in
                guard !reserved.contains(space.id), space.websiteProfileID == profile,
                      space.name == source.name || space.name == source.name + " (Arc)",
                      space.pinned.count == pins.count, space.pinFolders.count == source.folders.count else { return false }
                if !pins.isEmpty {
                    return space.pinned.compactMap { ($0.pinnedHomeURL ?? $0.url)?.absoluteString }.sorted() == pins
                }
                return space.listedToday.compactMap { $0.url?.absoluteString }.sorted() == tabs
                    && space.pinFolders.map(\.name).sorted() == source.folders.map(\.name).sorted()
            }
            guard found.count == 1 else { continue }
            matches[source.id] = found[0].id
            if !pins.isEmpty || !tabs.isEmpty { evidence.insert(source.id) }
        }
        let uses = Dictionary(matches.values.map { ($0, 1) }, uniquingKeysWith: +)
        let confirmed = Set(snapshot.spaces.compactMap { source -> String? in
            guard evidence.contains(source.id), let id = matches[source.id], uses[id] == 1 else { return nil }
            return source.profileKey ?? ""
        })
        // Empty Spaces need corroboration from a populated sibling or a
        // complete, one-to-one restoration across multiple profiles.
        let restored = confirmed.count >= 2 && uses.count == snapshot.spaces.count
            && candidates.count == profileKeys.count && Set(candidates.values).count == profileKeys.count
        if hasBindings {
            guard restored else { return }
            for (key, old) in candidates {
                archiveProfiles[old] = ids["arc:" + key].flatMap(UUID.init(uuidString:))
            }
            for (key, id) in bound {
                if let old = matches[key] { archiveSpaces[old] = id }
            }
            return
        }
        for (key, id) in candidates where options.includes(key) && (restored || confirmed.contains(key)) {
            ids["arc:" + key] = id.uuidString
        }
        for source in snapshot.spaces where options.includes(source) {
            guard let id = matches[source.id], uses[id] == 1,
                  restored || confirmed.contains(source.profileKey ?? "") else { continue }
            recoveredSpaces[source.id] = id
        }
    }

    private func mapProfiles(_ profiles: [ImportSource.Profile], snapshot: ArcMigration) {
        let map = "ark.importedProfileIDs"
        var ids = UserDefaults.standard.dictionary(forKey: map) as? [String: String] ?? [:]
        recoverBindings(snapshot, ids: &ids)
        for profile in profiles {
            let key = ArcMigration.key(profile.folder)
            guard !key.isEmpty else {
                reviewProfiles.insert(FavoriteProfileKey.key(for: nil))
                summary[.profiles].existing += 1
                continue
            }
            let name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = String((name.isEmpty ? "Arc profile" : name).prefix(80))
            // A sidebar file carries directory identifiers only. It must never
            // replace a profile's display name with a folder name.
            let named = !name.isEmpty && name != key
            let changed = named && receipt.changed("profile:" + key, label)
            if let id = ids["arc:" + key].flatMap(UUID.init(uuidString:)),
               let old = library.settings.websiteProfiles.first(where: { $0.id == id }) {
                let rename = changed && old.name != label
                if rename { library.renameWebsiteProfile(id, to: label) }
                summary.record(.profiles, new: false, changed: rename)
                profileIDs[key] = id
            } else if let created = WebsiteProfile(name: label) {
                library.settings.websiteProfiles.append(created)
                ids["arc:" + key] = created.id.uuidString
                profileIDs[key] = created.id
                summary[.profiles].added += 1
            }
            if let id = profileIDs[key] { reviewProfiles.insert(FavoriteProfileKey.key(for: id)) }
        }
        UserDefaults.standard.set(ids, forKey: map)
    }

    private func importSpace(_ source: ArcSidebarImport.ImportedSpace, restoring archived: ArchivedArcSpace? = nil) {
        let key = "space:" + source.id
        let profile = archived?.profileID ?? profileIDs[source.profileKey ?? ""]
        let candidates = library.regularSpaces.filter {
            !claimedSpaces.contains($0.id) && $0.id != Preferences.agentSpaceID
        }
        let boundID = receipt[key] ?? recoveredSpaces[source.id]
        var existing = candidates.first { $0.id == boundID }
        // Older Ark versions retained only a set of imported Arc Space IDs.
        // Prefer the explicitly disambiguated name over a local namesake.
        if existing == nil, receipt[key] == nil, legacy.contains("arc:" + source.id) {
            let same = candidates.filter { $0.websiteProfileID == profile }
            existing = same.first { $0.name == source.name + " (Arc)" } ?? same.first { $0.name == source.name }
        }
        let space = existing ?? library.addSpace()
        let fresh = existing == nil
        let recovered = receipt[key] == nil && recoveredSpaces[source.id] == space.id
        claimedSpaces.insert(space.id)
        // Switching profiles resets every live page in the Space. A change in
        // either browser requires an explicit Set Profile decision in Ark.
        if !fresh && space.websiteProfileID != profile {
            profileConflicts.insert(source.id)
            summary.skip(.spaces, "The Space uses a different profile in Ark.")
            return
        }
        destinations[source.id] = space
        receipt[key] = space.id
        let base = archived == nil ? source.name : source.name + " (Shared)"
        let name = candidates.contains { $0 !== space && $0.name == base } ? base + " (Arc)" : base
        let rename = receipt.changed(key, source.name) && !recovered && space.name != name
        if fresh || rename { space.name = name }
        if fresh { library.assignWebsiteProfile(profile, to: space) }
        summary.record(.spaces, new: fresh, changed: rename)
        if options.appearance {
            let changeIcon = receipt.changed("icon:" + key, source.symbol) && space.symbol != source.symbol
            if fresh || changeIcon { space.symbol = source.symbol }
            summary.record(.icons, new: fresh, changed: changeIcon)
            let themeKey = "theme:" + key
            if let theme = source.theme {
                let diff = space.gradient != theme.gradient || space.themeHue != theme.hue ||
                    space.themeShade != theme.shade || space.appearance != theme.appearance
                let apply = receipt.changed(themeKey, String(describing: theme)) && !recovered && diff
                if fresh || apply {
                    space.gradient = theme.gradient
                    space.themeHue = theme.hue
                    space.themeShade = theme.shade
                    space.appearance = theme.appearance
                }
                receipt[themeKey] = space.id
                summary.record(.themes, new: fresh, changed: apply)
            } else if receipt[themeKey] == space.id {
                space.gradient = nil
                space.themeHue = nil
                space.themeShade = nil
                space.appearance = nil
                receipt[themeKey] = nil
                receipt.forget(themeKey)
                summary[.themes].updated += 1
            }
        }
        // Folder and split fingerprints include local IDs. Seed new keys
        // after a repair without overwriting the original's local edits.
        receipt.rebuildingSidebar = recovered || repaired.contains(space.id.uuidString)
        defer { receipt.rebuildingSidebar = false }
        if options.pins {
            summary.sidebar(source.pinOmissions, kind: .pins, splits: options.splits)
            let folders = importFolders(source.folders, in: space)
            mergeTabs(source.pins, pinned: true, folders: folders, splits: source.pinSplits, in: space)
        }
        if options.tabs {
            summary.sidebar(source.tabOmissions, kind: .tabs, splits: options.splits)
            mergeTabs(source.tabs, pinned: false, folders: [:], splits: source.tabSplits, in: space)
        }
    }

    private func importFolders(_ folders: [ArcSidebarImport.Folder], in space: Space) -> [String: UUID] {
        var mapped: [String: UUID] = [:]
        for folder in folders {
            let key = "folder:\(space.id):\(folder.id)"
            let parent = folder.parentID.flatMap { mapped[$0] }
            let name = String(folder.name.prefix(100))
            let existing = space.pinFolders.first { $0.id == receipt[key] && $0.feed == nil }
                ?? space.pinFolders.first { $0.parentID == parent && $0.name == name && $0.feed == nil && !mapped.values.contains($0.id) }
            guard let target = existing ?? space.addPinFolder(named: name, inside: parent) else {
                mapped[folder.id] = parent
                summary.skip(.folders, "Ark supports \(PinFolder.maxDepth) folder levels. Deeper pins stayed with their nearest parent.")
                continue
            }
            mapped[folder.id] = target.id
            receipt[key] = target.id
            let collapsed = folder.isExpanded == false
            let changed = receipt.changed(key, name, folder.icon ?? "", parent?.uuidString ?? "", String(collapsed))
            let diff = target.name != name || target.parentID != parent || target.icon != folder.icon || target.isCollapsed != collapsed
            if (existing == nil || changed) && diff {
                if target.name != name { space.renamePinFolder(target.id, to: name) }
                if target.parentID != parent { _ = space.movePinFolder(target.id, into: parent) }
                if target.icon != folder.icon { space.setPinFolderIcon(target.id, to: folder.icon ?? "") }
                if target.isCollapsed != collapsed { space.togglePinFolder(target.id) }
            }
            summary.record(.folders, new: existing == nil, changed: changed && diff)
        }
        return mapped
    }

    private func mergeTabs(_ links: [ArcSidebarImport.Link], pinned: Bool, folders: [String: UUID],
                           splits: [ArcSidebarImport.Split], in space: Space) {
        let kind: ArcSummary.Kind = pinned ? .pins : .tabs
        let original = pinned ? space.pinned : space.listedToday
        var ordered: [BrowserTab] = []
        var claimed = Set<UUID>()
        let keys = links.enumerated().map { index, link in
            link.sourceID.map { "tab:" + $0 } ?? "markdown:\(space.id):\(index):\(link.url)"
        }
        let reserved = Set(keys.compactMap { receipt[$0] })
        let existingIDs = Set(original.map(\.id))
        for (link, key) in zip(links, keys) {
            let folder = link.folderID.flatMap { folders[$0] }
            let known = receipt[key].flatMap { tabsByID[$0] }
            let old = known ?? original.first {
                !claimed.contains($0.id) && !reserved.contains($0.id) && $0.pinFolderID == folder && ($0.pinnedHomeURL ?? $0.url) == link.url
            }
            let tab = old ?? BrowserTab(url: link.url, title: link.title, isPinned: pinned)
            let moved = receipt.changed("location:" + key, space.id.uuidString, folder?.uuidString ?? "", String(pinned))
            if let known, !existingIDs.contains(known.id),
               !moved || library.space(containing: known)?.websiteProfileID != space.websiteProfileID {
                // Keep the source offset for later splits, but never place a
                // locally moved tab in this Space's order or split groups.
                ordered.append(known)
                summary[kind].existing += 1
                localMoves += 1
                continue
            }
            guard claimed.insert(tab.id).inserted else { summary.skip(kind, "Arc listed this tab more than once."); continue }
            receipt[key] = tab.id
            var updated = false
            if old == nil {
                if pinned { space.pinned.append(tab); tab.pinnedHomeURL = link.url }
                else { space.today.append(tab); tab.windowKey = window?.windowKey }
            } else if !existingIDs.contains(tab.id) {
                library.moveSingle(tab, before: nil, pinned: pinned, fallback: space, folderID: folder)
                updated = true
            }
            if pinned && (moved || old == nil) && tab.pinFolderID != folder {
                space.setPinFolder(folder, for: tab)
                updated = true
            }
            let changed = receipt.changed(key, link.url.absoluteString, link.title, link.customTitle ?? "", link.icon ?? "")
            ordered.append(tab)
            if old == nil || changed {
                if (tab.pinnedHomeURL ?? tab.url) != link.url {
                    if tab.hasLiveMacPage && !pinned {
                        summary.skip(kind, "The open tab kept its current address. Unload it and re-import to update it.")
                        receipt.forget(key)
                        continue
                    }
                    if !tab.hasLiveMacPage { tab.url = link.url; tab.interactionState = nil }
                    if pinned { tab.pinnedHomeURL = link.url }
                    updated = true
                }
                if tab.title != link.title || tab.customTitle != link.customTitle || tab.customIcon != link.icon {
                    tab.title = link.title
                    tab.customTitle = link.customTitle
                    tab.customIcon = link.icon
                    updated = true
                }
            }
            summary.record(kind, new: old == nil, changed: updated)
        }
        // Keep unrelated Ark tabs in their original slots, even when the order
        // changes in Arc. Split offsets refer to the source array, never URLs.
        let order = ordered.map { $0.id.uuidString }.joined()
        if receipt.changed("order:\(space.id):\(pinned)", order) {
            var iterator = ordered.filter { claimed.contains($0.id) }.makeIterator()
            let current = pinned ? space.pinned : space.today
            let sorted = current.map { claimed.contains($0.id) ? iterator.next() ?? $0 : $0 }
            if pinned { space.pinned = sorted } else { space.today = sorted }
        }
        guard options.splits, ordered.count == links.count else { return }
        guard let window else { summary.skip(.splits, "Open a regular window to restore split views.", count: splits.count); return }
        var groups = window.splits(in: space)
        func splitKey(_ split: TabSplit) -> String {
            "split:" + split.tabs.map(\.uuidString).sorted().joined()
        }
        for item in splits {
            guard var split = TabSplit(importing: item, from: ordered) else {
                summary.skip(.splits, "The layout didn’t fit Ark’s grid. Supported tabs were kept.")
                continue
            }
            let members = Set(split.tabs)
            guard members.isSubset(of: claimed) else { summary.skip(.splits, "Some panes moved to another Space or profile."); continue }
            let overlaps = groups.filter { !members.isDisjoint(with: $0.tabs) }
            let previous = overlaps.first
            split.isOpen = overlaps.contains(where: \.isOpen)
            let fingerprint = splitKey(split)
            // A previous import may have restored only the inner group. Expand it
            // in place, but don't absorb a group the user built or edited in Ark.
            if overlaps.contains(where: { group in
                if group.favoriteID != nil || !Set(group.tabs).isSubset(of: claimed) { return true }
                guard item.nestedDividers != nil, Set(group.tabs) != members else { return false }
                return !Set(group.tabs).isSubset(of: members) || !receipt.matchesSplit(splitKey(group), group)
            }) {
                summary.skip(.splits, "An existing local split or favourite uses these panes.")
                continue
            }
            let changed = receipt.changed(fingerprint, String(describing: split.layout), split.focused.uuidString)
            if previous == nil || (changed && previous != split) {
                groups.removeAll { !members.isDisjoint(with: $0.tabs) }
                groups.append(split)
            }
            summary.record(.splits, new: previous == nil, changed: changed && previous != split)
        }
        window.setSplits(groups, in: space)
    }

    private func favorite(_ link: ArcSidebarImport.Link, profile: UUID?) {
        let key = "favorite:\(FavoriteProfileKey.key(for: profile)):\(link.sourceID ?? link.url.absoluteString)"
        let items = library.favorites(for: profile)
        let old = items.first { $0.id == receipt[key] && $0.split == nil }
        let address = URLNormalizer.key(for: link.url)
        let match = items.first { $0.split == nil && URLNormalizer.key(for: $0.url) == address }
        if old == nil, match != nil {
            // A pre-existing local favourite must not become the target of a
            // later address edit from another Arc tile sharing its URL.
            summary[.favourites].existing += 1
            return
        }
        if old == nil { library.addFavorite(url: link.url, title: link.title, profileID: profile) }
        guard let id = old?.id ?? library.favorites(for: profile).last?.id else { summary.skip(.favourites, "Ark couldn’t save this favourite."); return }
        receipt[key] = id
        let changed = receipt.changed(key, link.url.absoluteString, link.title, link.icon ?? "")
        if changed || old == nil {
            if let old, old.url != link.url, !library.updateFavoriteAddress(id, address: link.url.absoluteString, profileID: profile) {
                receipt.forget(key)
                summary.skip(.favourites, "Ark couldn’t update the favourite’s address.")
                return
            }
            if let index = library.favorites(for: profile).firstIndex(where: { $0.id == id }) {
                let profileKey = FavoriteProfileKey.key(for: profile)
                library.favoritesByProfile[profileKey]?[index].title = link.title
                library.favoritesByProfile[profileKey]?[index].customName = link.customTitle
                library.favoritesByProfile[profileKey]?[index].customIcon = link.icon
            }
        }
        summary.record(.favourites, new: old == nil, changed: changed)
    }

    private func bookmarks(_ data: ImportedData, profile: UUID?, in preferred: Space?, key: String) {
        let token = "bookmarks:" + key
        let choices = library.bookmarkSpaces(for: profile)
        let space: Space
        if let target = choices.first(where: { $0.id == receipt[token] })
            ?? choices.first(where: { $0 === preferred }) ?? choices.first {
            space = target
        } else {
            space = library.addSpace()
            library.assignWebsiteProfile(profile, to: space)
            space.name = "Arc Bookmarks"
            summary[.spaces].added += 1
        }
        receipt[token] = space.id
        let added = library.importBookmarkPins(data.bookmarkTree, into: space)
        let supported = data.bookmarks.filter { ArkBookmark.supports($0.url) }.count
        summary[.bookmarks].added += added
        summary[.bookmarks].existing += max(0, supported - added)
        summary.skip(.bookmarks, "This address can’t be pinned.", count: data.bookmarks.count - supported)
    }

    private func importArchive(_ archive: ArcArchiveImport, spaces: [ArcSidebarImport.ImportedSpace]) {
        let owners = Dictionary(spaces.map { ($0.id, $0.profileKey ?? "") }, uniquingKeysWith: { first, _ in first })
        // A receipt is authoritative, including after a restore or deletion.
        // Otherwise consume each existing event at most once. Two closures of
        // the same page must remain separate, even at the same timestamp.
        struct Event: Hashable {
            let url: URL
            let profile: UUID?
            let info: TabArchiveInfo
        }
        let reserved = Set(archive.entries.compactMap { receipt["archive:" + $0.id] })
        var existing: [Event: [UUID]] = [:]
        for tab in library.archive where !reserved.contains(tab.id) {
            guard let url = tab.url, let info = tab.archiveInfo else { continue }
            let owner = tab.websiteSessionProfileID.map { archiveProfiles[$0] ?? $0 }
            let space = info.spaceID.map { archiveSpaces[$0] ?? $0 }
            let event = Event(url: url, profile: owner, info: TabArchiveInfo(date: info.date,
                automatic: info.automatic, spaceID: space, origin: info.origin, needsProfile: info.needsProfile))
            existing[event, default: []].append(tab.id)
        }
        var remaining = max(0, TabArchiveInfo.limit - library.archive.count)
        var overflow = 0, timed = 0, address = 0, unmatched = 0, omitted = 0
        for entry in archive.entries {
            if let id = entry.spaceID {
                guard owners[id] != nil else { continue }
                if profileConflicts.contains(id) {
                    summary.skip(.archive, "The Space uses a different profile in Ark.")
                    continue
                }
            } else if !options.includesUnscopedArchive {
                omitted += 1
                continue
            }
            let key = "archive:" + entry.id
            // Archive events are immutable. A restored or cleared event stays cleared.
            if receipt[key] != nil { summary[.archive].existing += 1; continue }
            let profile = entry.owner.profile(in: owners)
            let spaceID = entry.spaceID.flatMap { destinations[$0]?.id ?? receipt["space:" + $0] ?? recoveredSpaces[$0] }
            let profileID = profile.flatMap { profileIDs[$0] }
            let unassigned = profile == nil || (profile != "" && profileID == nil)
            let info = TabArchiveInfo(date: entry.date, automatic: entry.automatic, spaceID: spaceID,
                                      origin: entry.origin, needsProfile: unassigned)
            let event = Event(url: entry.url, profile: profileID, info: info)
            if let id = existing[event]?.popLast() {
                receipt[key] = id
                summary[.archive].existing += 1
                continue
            }
            guard remaining > 0 else { overflow += 1; continue }
            let tab = BrowserTab(url: entry.url, title: entry.title, lastActive: entry.date)
            tab.websiteSessionProfileID = profileID
            tab.archiveInfo = info
            if unassigned { unmatched += 1 }
            else if case .visit = entry.owner { timed += 1 }
            else if case .address = entry.owner { address += 1 }
            library.archive.append(tab)
            receipt[key] = tab.id
            summary[.archive].added += 1
            remaining -= 1
        }
        if summary[.archive].added > 0 {
            library.archive.sort { ($0.archiveInfo?.date ?? $0.lastActive) > ($1.archiveInfo?.date ?? $1.lastActive) }
        }
        summary.archive(archive.skipReasons(spaceIDs: Set(owners.keys), includeUnscoped: options.includesUnscopedArchive))
        summary.skip(.archive, "Ark’s archive limit of \(TabArchiveInfo.limit.formatted()) tabs was reached.", count: overflow)
        if timed + address > 0 {
            summary.notes.append("Ark inferred profiles for \(timed) closures by visit time and \(address) by a unique address match.")
        }
        if unmatched > 0 { summary.notes.append("\(unmatched) archived pages without a profile are local to this Mac under Unassigned.") }
        if omitted > 0 { summary.notes.append("Select all profiles and Spaces to include \(omitted) archived tabs without a Space.") }

        var saved = library.archivedSpaces
        var added: [ArchivedArcSpace] = []
        for item in archive.sharedSpaces {
            guard let profile = owners[item.spaceID] else { continue }
            if profileConflicts.contains(item.spaceID) {
                summary.skip(.shared, "The Space uses a different profile in Ark.")
                continue
            }
            let key = "shared:" + item.contents.id
            if receipt[key] != nil || saved.contains(where: { $0.id == item.contents.id }) {
                summary[.shared].existing += 1
                continue
            }
            guard profile.isEmpty || profileIDs[profile] != nil else { summary.skip(.shared, "Ark couldn’t match the original profile."); continue }
            added.append(ArchivedArcSpace(profileID: profileIDs[profile], date: item.date, contents: item.contents))
        }
        guard !added.isEmpty else { return }
        saved.append(contentsOf: added)
        if library.setArchivedSpaces(saved.sorted { $0.date > $1.date }) {
            for item in added { receipt["shared:" + item.id] = UUID() }
            summary[.shared].added = added.count
            summary.notes.append("Find shared Spaces in Storage → Archive under their original profile. Restore one to create a separate Space.")
        } else {
            summary.skip(.shared, "Ark couldn’t save shared Spaces. Check available storage and retry.", count: added.count)
        }
    }

    func restoreSharedSpace(_ item: ArchivedArcSpace, in browser: Browser) -> Space? {
        guard !browser.showingPrivateContent, browser.currentSpace.websiteProfileID == item.profileID,
              library.archivedSpaces.contains(where: { $0.id == item.id }),
              (item.contents.pins + item.contents.tabs).allSatisfy({ SpaceLinkArchive.Link.isSafeWebURL($0.url) }) else { return nil }
        importSpace(item.contents, restoring: item)
        guard let restored = destinations[item.id], library.saveNow() else { return nil }
        receipt.save()
        guard library.setArchivedSpaces(library.archivedSpaces.filter { $0.id != item.id }) else { return nil }
        return restored
    }
}

struct ArchivedArcSpace: Identifiable, Codable {
    var id: String { contents.id }
    let profileID: UUID?
    let date: Date
    let contents: ArcSidebarImport.ImportedSpace
}

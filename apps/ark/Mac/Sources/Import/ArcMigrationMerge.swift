import BrowserCore
import CryptoKit
import Foundation
import Suggest

/// A local receipt. Keep identifiers and fingerprints only, never a second copy
/// of browsing data. An unchanged source leaves local edits alone.
private struct ArcReceipt {
    private static let key = "ark.arcMigration.receipt"
    private var values = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]

    private func digest(_ text: String) -> String {
        Data(SHA256.hash(data: Data(text.utf8))).base64EncodedString()
    }

    subscript(_ source: String) -> UUID? {
        get { values[digest(source)].flatMap(UUID.init(uuidString:)) }
        set { values[digest(source)] = newValue?.uuidString }
    }

    mutating func changed(_ key: String, _ parts: String...) -> Bool {
        let field = digest("value:" + key)
        let stamp = digest(parts.map { "\($0.utf8.count):" + $0 }.joined())
        defer { values[field] = stamp }
        return values[field] != stamp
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
    private var destinations: [String: Space] = [:]
    private var claimedSpaces = Set<UUID>()
    private var tabsByID: [UUID: BrowserTab] = [:]
    private var liveTabConflicts = 0
    private var localMoves = 0
    private let legacy = Set(UserDefaults.standard.stringArray(forKey: "importedSpaces") ?? [])
    private var window: Browser? { library.windows.first { !$0.isPrivateWindow } }

    init(into library: Library, options: ArcSelection) {
        self.library = library
        self.options = options.resolved
    }

    func apply(_ input: ArcMigration) async -> ArcSummary {
        summary.notes = input.warnings
        let profiles = input.profiles.filter { options.includes(ArcMigration.key($0.folder)) }
        mapProfiles(profiles)
        tabsByID = Dictionary(library.allTabs.filter { !$0.isPrivate && $0.favoriteID == nil }.map { ($0.id, $0) },
                              uniquingKeysWith: { first, _ in first })
        let spaces = input.spaces.filter(options.includes)
        if options.spaces {
            for source in spaces { importSpace(source) }
        }
        for profile in profiles {
            let key = ArcMigration.key(profile.folder)
            let id = profileIDs[key]
            if options.favourites, let sidebar = input.sidebar {
                summary[.favourites].skipped += sidebar.skippedFavorites[key] ?? 0
                for link in sidebar.favoritesByProfile[key] ?? [] { favorite(link, profile: id) }
            }
            if options.bookmarks, let data = input.stores[key], !data.bookmarks.isEmpty {
                let target = spaces.first { ($0.profileKey ?? "") == key }.flatMap { destinations[$0.id] }
                bookmarks(data, profile: id, in: target, key: key)
            }
        }
        if options.archive, let archive = input.archive { importArchive(archive, spaces: spaces) }
        if liveTabConflicts > 0 {
            summary.notes.append("Kept \(liveTabConflicts) open pages at their current addresses. Unload them and re-import to use the updated Arc addresses.")
        }
        if localMoves > 0 { summary.notes.append("Kept locally moved tabs and Spaces in their current locations and profiles.") }
        if summary[.folders].skipped > 0 { summary.notes.append("Ark supports three folder levels. Deeper pins were kept with their nearest parent.") }
        if summary[.splits].skipped > 0 { summary.notes.append("Unsupported split layouts were kept as individual tabs.") }
        // Bind identities before the first actor hop, so another import cannot
        // see new Spaces without the corresponding receipt.
        receipt.save()
        if !library.saveNow() { summary.notes.append("Ark couldn’t save the changes to disk. Check available storage and retry.") }
        if options.history {
            for profile in profiles {
                let key = ArcMigration.key(profile.folder)
                guard let pages = input.stores[key]?.history, !pages.isEmpty else { continue }
                let store = library.profileHistory.store(for: profileIDs[key])
                let stats = await store.mergeHistorySnapshot(pages, allowLocalFiles: true)
                summary[.history].added += stats.added
                summary[.history].updated += stats.updated
                summary[.history].existing += stats.existing
                summary[.history].skipped += stats.skipped
                await store.saveNow()
            }
        }
        if summary[.history].skipped > 0 { summary.notes.append("History excludes unavailable files, unsupported addresses and pages without visits.") }
        return summary
    }

    private func mapProfiles(_ profiles: [ImportSource.Profile]) {
        let map = "ark.importedProfileIDs"
        var ids = UserDefaults.standard.dictionary(forKey: map) as? [String: String] ?? [:]
        for profile in profiles {
            let key = ArcMigration.key(profile.folder)
            guard !key.isEmpty else { summary[.profiles].existing += 1; continue }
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
        }
        UserDefaults.standard.set(ids, forKey: map)
    }

    private func importSpace(_ source: ArcSidebarImport.ImportedSpace, restoring archived: ArchivedArcSpace? = nil) {
        let key = "space:" + source.id
        let profile = archived?.profileID ?? profileIDs[source.profileKey ?? ""]
        let candidates = library.regularSpaces.filter {
            !claimedSpaces.contains($0.id) && $0.id != Preferences.agentSpaceID
        }
        var existing = candidates.first { $0.id == receipt[key] }
        // Older Ark versions retained only a set of imported Arc Space IDs.
        // Prefer the explicitly disambiguated name over a local namesake.
        if existing == nil, receipt[key] == nil, legacy.contains("arc:" + source.id) {
            let same = candidates.filter { $0.websiteProfileID == profile }
            existing = same.first { $0.name == source.name + " (Arc)" } ?? same.first { $0.name == source.name }
        }
        let space = existing ?? library.addSpace()
        let fresh = existing == nil
        claimedSpaces.insert(space.id)
        let reassign = receipt.changed("owner:" + key, source.profileKey ?? "") && space.websiteProfileID != profile
        // A local profile change breaks the original import boundary. Leave
        // this Space and its live sessions alone, even if Arc added new tabs.
        if !fresh && !reassign && space.websiteProfileID != profile {
            summary[.spaces].skipped += 1
            localMoves += 1
            return
        }
        destinations[source.id] = space
        receipt[key] = space.id
        let base = archived == nil ? source.name : source.name + " (Shared)"
        let name = candidates.contains { $0 !== space && $0.name == base } ? base + " (Arc)" : base
        let rename = receipt.changed(key, source.name) && space.name != name
        if fresh || rename { space.name = name }
        if fresh || reassign { library.assignWebsiteProfile(profile, to: space) }
        summary.record(.spaces, new: fresh, changed: rename || reassign)
        if options.appearance {
            let changeIcon = receipt.changed("icon:" + key, source.symbol) && space.symbol != source.symbol
            if fresh || changeIcon { space.symbol = source.symbol }
            summary.record(.icons, new: fresh, changed: changeIcon)
            let themeKey = "theme:" + key
            if let theme = source.theme {
                let diff = space.gradient != theme.gradient || space.themeHue != theme.hue ||
                    space.themeShade != theme.shade || space.appearance != theme.appearance
                let apply = receipt.changed(themeKey, String(describing: theme)) && diff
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
        if options.pins {
            summary[.pins].skipped += source.skippedPins
            let folders = importFolders(source.folders, in: space)
            mergeTabs(source.pins, pinned: true, folders: folders, splits: source.pinSplits, in: space)
        }
        if options.tabs {
            summary[.tabs].skipped += source.skippedTabs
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
                summary[.folders].skipped += 1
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
            guard claimed.insert(tab.id).inserted else { summary[kind].skipped += 1; continue }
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
                        liveTabConflicts += 1
                        summary[kind].skipped += 1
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
        guard let window else { summary[.splits].skipped += splits.count; return }
        var groups = window.splits(in: space)
        for item in splits {
            guard var split = TabSplit(importing: item, from: ordered) else { summary[.splits].skipped += 1; continue }
            let members = Set(split.tabs)
            guard members.isSubset(of: claimed) else { summary[.splits].skipped += 1; continue }
            let previous = groups.first { !members.isDisjoint(with: $0.tabs) }
            split.isOpen = previous?.isOpen ?? false
            let fingerprint = "split:" + members.map(\.uuidString).sorted().joined()
            let changed = receipt.changed(fingerprint, String(describing: split.layout), split.focused.uuidString)
            if groups.contains(where: { !members.isDisjoint(with: $0.tabs) && ($0.favoriteID != nil || !Set($0.tabs).isSubset(of: claimed)) }) {
                receipt.forget(fingerprint)
                summary[.splits].skipped += 1
                continue
            }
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
        guard let id = old?.id ?? library.favorites(for: profile).last?.id else { summary[.favourites].skipped += 1; return }
        receipt[key] = id
        let changed = receipt.changed(key, link.url.absoluteString, link.title, link.icon ?? "")
        if changed || old == nil {
            if let old, old.url != link.url, !library.updateFavoriteAddress(id, address: link.url.absoluteString, profileID: profile) {
                receipt.forget(key)
                summary[.favourites].skipped += 1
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
        summary[.bookmarks].skipped += data.bookmarks.count - supported
    }

    private func importArchive(_ archive: ArcArchiveImport, spaces: [ArcSidebarImport.ImportedSpace]) {
        let owners = Dictionary(spaces.map { ($0.id, $0.profileKey ?? "") }, uniquingKeysWith: { first, _ in first })
        var remaining = max(0, TabArchiveInfo.limit - library.archive.count)
        var overflow = 0, timed = 0, address = 0, unmatched = 0, omitted = 0
        for entry in archive.entries {
            if let id = entry.spaceID {
                guard owners[id] != nil else { continue }
            } else if !options.includesUnscopedArchive {
                omitted += 1
                continue
            }
            let key = "archive:" + entry.id
            // Archive events are immutable. A restored or cleared event stays cleared.
            if receipt[key] != nil { summary[.archive].existing += 1; continue }
            guard remaining > 0 else { overflow += 1; continue }
            let profile = entry.owner.profile(in: owners)
            let spaceID = entry.spaceID.flatMap { destinations[$0]?.id ?? receipt["space:" + $0] }
            let tab = BrowserTab(url: entry.url, title: entry.title, lastActive: entry.date)
            tab.websiteSessionProfileID = profile.flatMap { profileIDs[$0] }
            let unassigned = profile == nil || (profile != "" && tab.websiteSessionProfileID == nil)
            tab.archiveInfo = TabArchiveInfo(date: entry.date, automatic: entry.automatic, spaceID: spaceID,
                                             origin: entry.origin, needsProfile: unassigned)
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
        summary[.archive].skipped += archive.unsupported + overflow
        if timed + address > 0 {
            summary.notes.append("Ark inferred profiles for \(timed) closures by visit time and \(address) by a unique address match.")
        }
        if unmatched > 0 { summary.notes.append("\(unmatched) archived pages without a profile are local to this Mac under Unassigned.") }
        if omitted > 0 { summary.notes.append("Select all profiles and Spaces to include \(omitted) archived tabs without a Space.") }
        if archive.unsupported > 0 { summary.notes.append("\(archive.unsupported) archive entries had no supported web link.") }
        if overflow > 0 { summary.notes.append("Ark keeps \(TabArchiveInfo.limit) archived tabs. \(overflow) older entries were left in Arc to keep your existing archive.") }

        var saved = library.archivedSpaces
        var added: [ArchivedArcSpace] = []
        for item in archive.sharedSpaces {
            guard let profile = owners[item.spaceID] else { continue }
            let key = "shared:" + item.contents.id
            if receipt[key] != nil || saved.contains(where: { $0.id == item.contents.id }) {
                summary[.shared].existing += 1
                continue
            }
            guard profile.isEmpty || profileIDs[profile] != nil else { summary[.shared].skipped += 1; continue }
            added.append(ArchivedArcSpace(profileID: profileIDs[profile], date: item.date, contents: item.contents))
        }
        guard !added.isEmpty else { return }
        saved.append(contentsOf: added)
        if library.setArchivedSpaces(saved.sorted { $0.date > $1.date }) {
            for item in added { receipt["shared:" + item.id] = UUID() }
            summary[.shared].added = added.count
            summary.notes.append("Find shared Spaces in Storage → Archive under their original profile. Restore one to create a separate Space.")
        } else {
            summary[.shared].skipped += added.count
            summary.notes.append("Ark couldn’t save shared Spaces. Check available storage and retry.")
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

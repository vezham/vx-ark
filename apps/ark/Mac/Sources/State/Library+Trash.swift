import BrowserCore
import Foundation
import Observation
import Suggest

/// Deleted sidebar items are local to this Mac. Never include them in a sync snapshot.
struct TrashEntry: Codable, Identifiable {
    struct Positioned<Value: Codable>: Codable {
        let index: Int
        let value: Value
    }

    enum Contents: Codable {
        case space(Positioned<SpaceRecord>, [TabSplit])
        case bookmarks(UUID, [Positioned<PinFolder>], [Positioned<TabRecord>], [TabSplit])
        case favorite(Favorite)
    }

    let id: UUID
    let deleted: Date
    let profileID: UUID?
    let title: String
    let contents: Contents
    var expires: Date { deleted.addingTimeInterval(30 * 86400) }

    var kind: (name: String, icon: String) {
        switch contents {
        case .space: ("Space", "square.stack")
        case .favorite: ("Favourite", "star")
        case .bookmarks(_, let folders, _, _):
            folders.isEmpty ? ("Bookmark", "bookmark") : ("Folder", "folder")
        }
    }
}

@MainActor @Observable
final class LocalTrash {
    private(set) var entries: [TrashEntry] = []
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private var expiry: Task<Void, Never>?

    init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([TrashEntry].self, from: data) {
            entries = saved
            purgeExpired()
        }
    }

    func items(for profile: UUID?, now: Date = .now) -> [TrashEntry] {
        entries.filter { $0.profileID == profile && $0.expires > now }
    }

    func insert(_ contents: TrashEntry.Contents, title: String, profile: UUID?) -> Bool {
        let entry = TrashEntry(id: UUID(), deleted: .now, profileID: profile, title: title, contents: contents)
        return save([entry] + entries)
    }

    @discardableResult
    func remove(_ ids: Set<UUID>, profile: UUID?) -> Bool {
        save(entries.filter { $0.profileID != profile || !ids.contains($0.id) })
    }

    func purgeExpired(now: Date = .now) {
        if !entries.contains(where: { $0.expires <= now }) { scheduleExpiry(); return }
        _ = save(entries.filter { $0.expires > now })
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        guard let date = entries.map(\.expires).min() else { return }
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(1, date.timeIntervalSinceNow))) } catch { return }
            self?.purgeExpired()
        }
    }

    private func save(_ next: [TrashEntry]) -> Bool {
        if let file {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(next).write(to: file, options: .atomic)
            } catch { return false }
        }
        entries = next
        scheduleExpiry()
        return true
    }
}

extension Library {
    private func trashSplits(in space: Space, members: Set<UUID>) -> [TabSplit] {
        var used = Set<UUID>()
        return windowsByAge.flatMap { $0.splits(in: space) }.filter { split in
            guard split.tabs.allSatisfy(members.contains), used.isDisjoint(with: split.tabs) else { return false }
            used.formUnion(split.tabs)
            return true
        }
    }

    func saveDeletedSpace(_ space: Space, index: Int) -> Bool {
        guard !space.isPrivate else { return false }
        var record = space.record
        // Restore the addresses and layout, never a page's session, forms or private tabs.
        record.pinned = space.pinned.filter { !$0.isPrivate }.map(\.trashRecord)
        record.today = space.listedToday.filter { !$0.isPrivate }.map(\.trashRecord)
        let ids = Set((record.pinned + record.today).map(\.id))
        if let selected = record.selectedTabID, !ids.contains(selected) { record.selectedTabID = nil }
        let contents = TrashEntry.Contents.space(.init(index: index, value: record), trashSplits(in: space, members: ids))
        return trash.insert(contents, title: space.name, profile: space.websiteProfileID)
    }

    func saveDeletedBookmarks(_ pins: [BrowserTab], in space: Space, folderID: UUID? = nil) -> Bool {
        guard !space.isPrivate, !pins.contains(where: \.isPrivate) else { return false }
        let ids = Set(pins.map(\.id))
        let folderIDs = folderID.map(space.pinFolderTreeIDs) ?? []
        let folders = space.pinFolders.enumerated().filter { folderIDs.contains($0.element.id) }
            .map { TrashEntry.Positioned(index: $0.offset, value: $0.element) }
        let bookmarks = space.pinned.enumerated().filter { ids.contains($0.element.id) }
            .map { TrashEntry.Positioned(index: $0.offset, value: $0.element.trashRecord) }
        let title = folders.first { $0.value.id == folderID }?.value.name
            ?? pins.map(\.displayTitle).joined(separator: " · ")
        guard !folders.isEmpty || !bookmarks.isEmpty else { return false }
        return trash.insert(.bookmarks(space.id, folders, bookmarks, trashSplits(in: space, members: ids)),
                            title: title, profile: space.websiteProfileID)
    }

    /// Refuse identity collisions (for example, another Mac already restored this item).
    /// A deleted parent falls back to the root of the same profile's current Space.
    @discardableResult
    func restoreTrash(_ id: UUID, in browser: Browser) -> Bool {
        let current = browser.currentSpace
        let profile = current.websiteProfileID
        guard !browser.isPrivateWindow, !current.isPrivate, !browser.isStandaloneWindow,
              let entry = trash.items(for: profile).first(where: { $0.id == id }) else { return false }

        func available(_ records: [TabRecord], folders: [PinFolder]) -> Bool {
            let ids = Set(records.map(\.id))
            let bookmarks = Set(records.compactMap(\.syncPinID))
            let folderIDs = Set(folders.map(\.id))
            return ids.count == records.count && allTabs.allSatisfy { !ids.contains($0.id) && !bookmarks.contains($0.bookmarkID) }
                && !regularSpaces.flatMap(\.pinFolders).contains { folderIDs.contains($0.id) }
                && !archive.contains { ids.contains($0.id) } && !recentlyClosed.contains { ids.contains($0.id) }
        }
        func restoreSplits(_ splits: [TabSplit], in space: Space, opening: Bool) {
            for var split in splits where browser.canShowSplit(split, in: space) {
                if !opening { split.isOpen = false }
                browser.storeSplit(split, in: space)
            }
        }
        switch entry.contents {
        case let .favorite(fav):
            var items = sortedFavorites(for: profile)
            guard !items.contains(where: { $0.id == fav.id }), fav.split != nil || !isFavorite(fav.url, profileID: profile) else { return false }
            items.insert(fav, at: min(max(0, fav.order), items.count))
            for index in items.indices { items[index].order = index }
            favoritesByProfile[FavoriteProfileKey.key(for: profile)] = items
            if fav.split == nil {
                Task { await profileHistory.store(for: profile).setBookmarked(fav.url, true) }
            }
        case let .space(saved, splits):
            let record = saved.value
            guard record.websiteProfileID == profile, !spaces.contains(where: { $0.id == record.id }),
                  available(record.pinned + record.today, folders: record.pinFolders ?? []) else { return false }
            let space = Space(record)
            for tab in space.today {
                tab.windowKey = browser.windowKey
                tab.lastActive = .now
                tab.archiveTimerStartedAt = .now
            }
            spaces.insert(space, at: min(max(0, saved.index), regularSpaces.count))
            restoreSplits(splits, in: space, opening: true)
        case let .bookmarks(spaceID, folders, pins, splits):
            guard available(pins.map(\.value), folders: folders.map(\.value)) else { return false }
            let space = regularSpaces.first { $0.id == spaceID && $0.websiteProfileID == profile } ?? current
            var allFolders = space.pinFolders
            for folder in folders { allFolders.insert(folder.value, at: min(max(0, folder.index), allFolders.count)) }
            for pin in pins { space.pinned.insert(BrowserTab(pin.value), at: min(max(0, pin.index), space.pinned.count)) }
            space.restorePinFolders(allFolders)
            restoreSplits(splits, in: space, opening: false)
        }
        // Persist the recovered items before dropping their only durable copy.
        guard saveNow(sync: false) else {
            scheduleSave()
            browser.showToast("Couldn’t save changes. The backup is still in Trash.")
            return true
        }
        scheduleSave()
        if !trash.remove([id], profile: profile) {
            browser.showToast("Restored, but the copy in Trash couldn’t be removed.")
        }
        return true
    }
}

private extension BrowserTab {
    var trashRecord: TabRecord {
        var value = record
        value.interactionState = nil
        value.windowKey = nil
        if let home = value.pinnedHomeURL { value.url = home }
        return value
    }
}

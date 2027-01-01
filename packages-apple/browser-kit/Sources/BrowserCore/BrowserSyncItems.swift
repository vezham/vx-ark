import Foundation
import Suggest

/// Base Space, pin, favorite and preference projection. Session and history
/// policies are applied separately. WebKit state and site grants stay local.
public enum BrowserSyncItems {
    private struct DeviceTab: Codable, Sendable {
        var id: UUID
        var title: String
        var url: URL
    }

    private struct DeviceSpace: Codable, Sendable {
        var id: UUID
        var name: String
        var tabs: [DeviceTab]
    }

    private struct DeviceTabs: Codable, Sendable {
        var deviceID: UUID
        var deviceName: String
        var sharing: Bool
        var updatedAt: Date
        var spaces: [DeviceSpace]
    }

    private struct SyncedSpace: Codable, Sendable {
        var id: UUID
        var name: String
        var symbol: String
        var colorIndex: Int
        var gradient: SpaceGradient?
        var themeHue: Double?
        var themeShade: Double?
        var appearance: String?
        var websiteProfileID: UUID?
    }

    private struct SyncedPin: Codable, Sendable {
        var id: UUID
        var url: URL?
        var homeURL: URL?
        var title: String
        var customTitle: String?
        var customIcon: String?
        var favoriteID: UUID?
        var folderID: UUID?
        var pinAsRow: Bool?
        var websiteProfileID: UUID?
    }

    private struct SyncedFavorite: Codable, Sendable {
        var id: UUID
        var url: URL
        var title: String
        var customName: String?
        var customIcon: String?
        var split: FavoriteSplit?
    }

    private struct SyncedFolder: Codable, Sendable {
        var id: UUID
        var name: String
        var parentID: UUID?
        var icon: String?
        var feedSource: URL?
        var feedTitle: String?
    }

    private struct SyncedProfile: Codable, Sendable {
        var id: UUID
        var name: String
    }

    /// Creates keyed values suitable for `BrowserSyncMerge`. The stable IDs
    /// allow separate edits to different Spaces, pins, folders, and favorites
    /// to merge without replacing an entire snapshot.
    public static func values(from snapshot: BrowserSnapshot) -> [String: String] {
        var values: [String: String] = [:]
        let spaces = snapshot.spaces.filter { !$0.isSyncLocalOnly }
        let localOnlyProfileIDs = Set(snapshot.spaces.filter(\.isSyncLocalOnly).compactMap(\.websiteProfileID))
        values["spaces:order"] = BrowserSyncMerge.text(spaces.map { $0.id.uuidString })

        for space in spaces {
            let id = space.id.uuidString
            let metadata = SyncedSpace(id: space.id, name: space.name, symbol: space.symbol,
                                       colorIndex: space.colorIndex, gradient: space.gradient, themeHue: space.themeHue,
                                       themeShade: space.themeShade, appearance: space.appearance,
                                       websiteProfileID: space.websiteProfileID)
            values["space:\(id)"] = BrowserSyncMerge.text(metadata)

            let pins = space.pinned.filter { isShareable($0.url) }
            values["pins:order:\(id)"] = BrowserSyncMerge.text(pins.map { ($0.syncPinID ?? $0.id).uuidString })
            for pin in pins {
                let sharedID = pin.syncPinID ?? pin.id
                let item = SyncedPin(id: sharedID, url: pin.url, homeURL: pin.pinnedHomeURL.flatMap(safeWebURL), title: pin.title,
                                     customTitle: pin.customTitle, customIcon: pin.customIcon, favoriteID: pin.favoriteID,
                                     folderID: pin.pinFolderID, pinAsRow: pin.pinAsRow, websiteProfileID: pin.websiteSessionProfileID)
                values["pin:\(id):\(sharedID.uuidString)"] = BrowserSyncMerge.text(item)
            }

            let folders = space.pinFolders ?? []
            values["folders:order:\(id)"] = BrowserSyncMerge.text(folders.map { $0.id.uuidString })
            for folder in folders {
                let source = folder.feed.flatMap { safeWebURL($0.source) }
                let item = SyncedFolder(id: folder.id, name: folder.name, parentID: folder.parentID,
                                        icon: folder.icon,
                                        feedSource: source, feedTitle: source == nil ? nil : folder.feed?.title)
                values["folder:\(id):\(folder.id.uuidString)"] = BrowserSyncMerge.text(item)
            }
        }

        let profileFavorites = snapshot.profileFavorites ?? [FavoriteProfileKey.default: snapshot.favorites]
        for (profile, favorites) in profileFavorites where !localOnlyProfileIDs.contains(where: {
            $0.uuidString.caseInsensitiveCompare(profile) == .orderedSame
        }) {
            let safe = favorites.filter { isShareable($0.url) && $0.split?.layout.urls.allSatisfy(isShareable) != false }
            values["favorites:order:\(profile)"] = BrowserSyncMerge.text(safe.map { $0.id.uuidString })
            for favorite in safe {
                let item = SyncedFavorite(id: favorite.id, url: favorite.url, title: favorite.title,
                                          customName: favorite.customName, customIcon: favorite.customIcon, split: favorite.split)
                values["favorite:\(profile):\(favorite.id.uuidString)"] = BrowserSyncMerge.text(item)
            }
        }

        for (profile, tiles) in snapshot.profileNewTabTiles ?? [:] where !localOnlyProfileIDs.contains(where: {
            $0.uuidString.caseInsensitiveCompare(profile) == .orderedSame
        }) && isValidProfileKey(profile) {
            let safe = tiles.filter { isShareable($0.url) }
            values["newTabTiles:order:\(profile)"] = BrowserSyncMerge.text(safe.map { $0.id.uuidString })
            for tile in safe { values["newTabTile:\(profile):\(tile.id.uuidString)"] = BrowserSyncMerge.text(tile) }
        }

        // Older Saved entries have unknown privacy provenance and never leave this device.
        let saved = (snapshot.saved ?? []).filter { $0.isSyncable == true && isShareable($0.url) }
        values["savedSites:order"] = BrowserSyncMerge.text(saved.map { $0.id.uuidString })
        for site in saved { values["savedSite:\(site.id.uuidString)"] = BrowserSyncMerge.text(site) }

        if let settings = snapshot.settings {
            encode(settings.searchEngine, key: "setting:searchEngine", into: &values)
            encode(settings.remoteSuggestions, key: "setting:remoteSuggestions", into: &values)
            encode(settings.suggestionsFromSelectedEngineOnly, key: "setting:suggestionsFromSelectedEngineOnly", into: &values)
            encode(settings.archiveAfterHours, key: "setting:archiveAfterHours", into: &values)
            encode(settings.blockContent, key: "setting:blockContent", into: &values)
            encode(settings.externalLinksSpaceID, key: "setting:externalLinksSpaceID", into: &values)
            encode(settings.linkRoutingEnabled, key: "setting:linkRoutingEnabled", into: &values)
            encode(settings.linkRoutingRules, key: "setting:linkRoutingRules", into: &values)
            encode(settings.desktopSitesWhenUnfolded, key: "setting:desktopSitesWhenUnfolded", into: &values)
            encode(settings.declineCookieBanners, key: "setting:declineCookieBanners", into: &values)
            encode(settings.cleanClickIDsOnly, key: "setting:cleanClickIDsOnly", into: &values)
            encode(settings.cleanLinks, key: "setting:cleanLinks", into: &values)
            encode(settings.siteDesktopOverrides, key: "setting:siteDesktopOverrides", into: &values)
            encode(settings.filterGroups.map(\.rawValue).sorted(), key: "setting:filterGroups", into: &values)
            encode(settings.blockingDisabledHosts.sorted(), key: "setting:blockingDisabledHosts", into: &values)
            encode(settings.automaticPiPDisabledHosts.sorted(), key: "setting:automaticPiPDisabledHosts", into: &values)

            let profiles = settings.websiteProfiles.filter { !localOnlyProfileIDs.contains($0.id) }
            encode(settings.defaultNewDocumentProvider, key: "setting:newDocumentProvider:default", into: &values)
            values["websiteProfiles:order"] = BrowserSyncMerge.text(profiles.map { $0.id.uuidString })
            for profile in profiles {
                let item = SyncedProfile(id: profile.id, name: profile.name)
                values["websiteProfile:\(profile.id.uuidString)"] = BrowserSyncMerge.text(item)
                encode(profile.newDocumentProvider, key: "setting:newDocumentProvider:\(profile.id.uuidString)", into: &values)
            }
        }

        return values.compactMapValues { $0 }
    }

    /// A per-device index of open web pages. This never enters the shared snapshot
    /// projection, so consumers can inspect it without replacing local Today tabs.
    public static func deviceTabsValue(from snapshot: BrowserSnapshot, deviceID: UUID,
                                       deviceName: String, sharing: Bool, updatedAt: Date) -> String? {
        let spaces = sharing ? snapshot.spaces.filter { !$0.isSyncLocalOnly }.compactMap { space -> DeviceSpace? in
            let tabs = space.today.filter { !$0.isPinned && $0.favoriteID == nil && isShareable($0.url) }.prefix(500).compactMap { tab -> DeviceTab? in
                guard let url = tab.url.flatMap(safeWebURL), url.absoluteString.utf8.count <= 8192 else { return nil }
                let title = String((tab.customTitle ?? tab.title).prefix(512))
                return DeviceTab(id: tab.id, title: title.isEmpty ? (url.host ?? url.absoluteString) : title, url: url)
            }
            guard !tabs.isEmpty else { return nil }
            return DeviceSpace(id: space.id, name: String(space.name.prefix(128)), tabs: tabs)
        } : []
        return BrowserSyncMerge.text(DeviceTabs(deviceID: deviceID, deviceName: String(deviceName.prefix(128)),
                                                sharing: sharing, updatedAt: updatedAt, spaces: spaces))
    }

    public static func otherDevices(in values: [String: String], excluding deviceID: UUID,
                                    now: Date = .now) -> [BrowserSyncRemoteDevice] {
        let freshnessLimit: TimeInterval = 30 * 24 * 60 * 60
        return values.compactMap { key, value -> BrowserSyncRemoteDevice? in
            guard key.hasPrefix("deviceTabs:"), let record = BrowserSyncMerge.value(DeviceTabs.self, from: value),
                  record.deviceID != deviceID, record.sharing,
                  now.timeIntervalSince(record.updatedAt) <= freshnessLimit,
                  record.updatedAt <= now.addingTimeInterval(5 * 60) else { return nil }
            let spaces = record.spaces.compactMap { space -> BrowserSyncRemoteSpace? in
                let tabs = space.tabs.compactMap { tab -> BrowserSyncRemoteTab? in
                    guard let url = safeWebURL(tab.url) else { return nil }
                    return BrowserSyncRemoteTab(id: tab.id, title: tab.title, url: url)
                }
                return tabs.isEmpty ? nil : BrowserSyncRemoteSpace(id: space.id, name: space.name, tabs: tabs)
            }
            guard !spaces.isEmpty else { return nil }
            return BrowserSyncRemoteDevice(id: record.deviceID, name: record.deviceName,
                                           updatedAt: record.updatedAt, spaces: spaces)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Applies merged values while preserving local-only state such as Today
    /// tabs, selected tabs, split layouts, sidebar posture, history, and
    /// permission grants. A completely empty/corrupt sync view never clears
    /// the local browser state.
    /// Applies changes made during a sync on top of its result. Local edits win
    /// for keys changed since the request; unrelated remote keys are retained.
    public static func reconciling(_ merged: BrowserSnapshot, started: BrowserSnapshot,
                                   current: BrowserSnapshot) -> BrowserSnapshot {
        let before = values(from: started)
        let now = values(from: current)
        var result = values(from: merged)
        for key in Set(before.keys).union(now.keys) where before[key] != now[key] {
            result[key] = now[key]
        }
        return applying(result, to: current)
    }

    public static func applying(_ values: [String: String], to snapshot: BrowserSnapshot) -> BrowserSnapshot {
        let syncedSpaces = decodeItems(SyncedSpace.self, values: values, prefix: "space:")
        guard !syncedSpaces.isEmpty else { return snapshot }

        let localSpaces = Dictionary(uniqueKeysWithValues: snapshot.spaces.map { ($0.id, $0) })
        // vx-bot/NOTE: A pin can change Spaces while keeping a device-specific live tab ID.
        // Keep that ID so the host can reset its WebView when the destination profile changes.
        var localPins: [UUID: [(space: UUID, tab: TabRecord, profile: UUID?)]] = [:]
        var usedIDs = Set(snapshot.spaces.flatMap { $0.today.map(\.id) })
        for space in snapshot.spaces {
            for pin in space.pinned {
                guard isShareable(pin.url) else { usedIDs.insert(pin.id); continue }
                localPins[pin.syncPinID ?? pin.id, default: []].append((space.id, pin, space.websiteProfileID))
            }
        }
        let order = (decodeStrings(values["spaces:order"]) ?? []).compactMap(UUID.init(uuidString:))
        let orderedSpaceIDs = ordered(Set(syncedSpaces.keys), by: order, fallback: snapshot.spaces.map(\.id))
        var spaces = orderedSpaceIDs.compactMap { id -> SpaceRecord? in
            guard let metadata = syncedSpaces[id] else { return nil }
            let local = localSpaces[id]
            let pinPrefix = "pin:\(id.uuidString):"
            let pinsByID = decodeItems(SyncedPin.self, values: values, prefix: pinPrefix)
            let pinOrder = (decodeStrings(values["pins:order:\(id.uuidString)"]) ?? []).compactMap(UUID.init(uuidString:))
            let localOnlyPins = (local?.pinned ?? []).filter { !isShareable($0.url) }
            let sharedPins = ordered(Set(pinsByID.keys), by: pinOrder, fallback: local?.pinned.map { $0.syncPinID ?? $0.id } ?? [])
                .compactMap { pinID -> TabRecord? in
                    guard let pin = pinsByID[pinID], pin.id == pinID, isShareable(pin.url) else { return nil }
                    // Concurrent moves can leave two records with the same shared ID. Match
                    // the original Space first and never borrow a live page from a surviving pin.
                    let candidates = localPins[pinID] ?? []
                    let source = candidates.first { $0.space == id } ?? candidates.first { candidate in
                        candidates.count == 1 && !usedIDs.contains(candidate.tab.id)
                            && values["pin:\(candidate.space.uuidString):\(pinID.uuidString)"] == nil
                    }
                    let previous = source?.tab
                    let samePage = previous?.url == pin.url && source?.profile == metadata.websiteProfileID
                    var localID = previous?.id ?? (candidates.isEmpty ? pin.id : UUID())
                    if !usedIDs.insert(localID).inserted {
                        localID = UUID()
                        usedIDs.insert(localID)
                    }
                    return TabRecord(id: localID, url: pin.url, title: pin.title, isPinned: true,
                                     lastActive: previous?.lastActive ?? .distantPast,
                                     interactionState: samePage ? previous?.interactionState : nil,
                                     archiveTimerStartedAt: previous?.archiveTimerStartedAt, favoriteID: pin.favoriteID,
                                     pinnedHomeURL: pin.homeURL.flatMap(safeWebURL) ?? previous?.pinnedHomeURL,
                                     pinAsRow: pin.pinAsRow, windowKey: nil, customTitle: pin.customTitle, customIcon: pin.customIcon, pinFolderID: pin.folderID,
                                     websiteSessionProfileID: pin.websiteProfileID == metadata.websiteProfileID ? pin.websiteProfileID : nil,
                                     syncPinID: localID == pin.id ? nil : pin.id)
                }
            let pins = sharedPins + localOnlyPins

            let folderPrefix = "folder:\(id.uuidString):"
            let foldersByID = decodeItems(SyncedFolder.self, values: values, prefix: folderPrefix)
            let folderOrder = (decodeStrings(values["folders:order:\(id.uuidString)"]) ?? []).compactMap(UUID.init(uuidString:))
            let folders = ordered(Set(foldersByID.keys), by: folderOrder, fallback: local?.pinFolders?.map(\.id) ?? [])
                .compactMap { folderID -> PinFolder? in
                    guard let folder = foldersByID[folderID] else { return nil }
                    let previous = local?.pinFolders?.first { $0.id == folderID }
                    var restored = PinFolder(id: folder.id, name: folder.name, parentID: folder.parentID,
                                             isCollapsed: previous?.isCollapsed ?? false)
                    restored.icon = folder.icon.flatMap(Space.normalizedPinFolderIcon)
                    if let source = folder.feedSource.flatMap(safeWebURL) {
                        let title = folder.feedTitle ?? folder.name
                        let sameSource = previous?.feed?.source == source
                        let isGitHub = previous?.feed?.isGitHubPullRequests == true
                        let sameProfile = local?.websiteProfileID == metadata.websiteProfileID
                        let keepLocal = sameSource && (!isGitHub || sameProfile)
                        restored.feed = LiveFolderFeed(source: source, title: title,
                                                       articles: keepLocal ? (previous?.feed?.articles ?? []) : [])
                        restored.feedNeedsActivation = !keepLocal || previous?.feedNeedsActivation == true
                        if keepLocal && isGitHub {
                            restored.knownGitHubOwners = previous?.knownGitHubOwners
                            restored.hiddenGitHubOwners = previous?.hiddenGitHubOwners
                            restored.hiddenGitHubRepositories = previous?.hiddenGitHubRepositories
                        }
                    }
                    return restored
                }

            let localToday = local?.today ?? []
            let localSelected = local?.selectedTabID
            let selected = localSelected.flatMap { selectedID in
                pins.contains(where: { $0.id == selectedID }) || localToday.contains(where: { $0.id == selectedID })
                    ? selectedID : nil
            }
            return SpaceRecord(id: id, name: metadata.name, symbol: metadata.symbol, colorIndex: metadata.colorIndex,
                               pinned: pins, today: localToday, selectedTabID: selected,
                               isSidebarOpen: local?.isSidebarOpen ?? true, themeHue: metadata.themeHue,
                               themeShade: metadata.themeShade, gradient: metadata.gradient, appearance: metadata.appearance,
                               pinFolders: folders.isEmpty ? nil : folders, splitPair: local?.splitPair,
                               websiteProfileID: metadata.websiteProfileID, pinsCollapsed: local?.pinsCollapsed ?? false)
        }
        let sharedSpaceIDs = Set(syncedSpaces.keys)
        let localOnlySpaces = snapshot.spaces.filter { space in
            !space.today.isEmpty && !sharedSpaceIDs.contains(space.id)
        }.map { source -> SpaceRecord in
            var local = source
            local.isSyncLocalOnly = true
            local.pinned = []
            local.pinFolders = nil
            local.today = local.today.map { tab in
                var tab = tab
                tab.isPinned = false
                tab.pinnedHomeURL = nil
                tab.favoriteID = nil
                tab.pinFolderID = nil
                tab.pinAsRow = nil
                tab.syncPinID = nil
                return tab
            }
            let todayIDs = Set(local.today.map(\.id))
            if let selected = local.selectedTabID, !todayIDs.contains(selected) {
                local.selectedTabID = local.today.first?.id
            }
            if let split = local.splitPair, split.tabs.contains(where: { !todayIDs.contains($0) }) {
                local.splitPair = nil
            }
            return local
        }
        spaces.append(contentsOf: localOnlySpaces)
        guard !spaces.isEmpty else { return snapshot }

        var favorites = snapshot.profileFavorites ?? [FavoriteProfileKey.default: snapshot.favorites]
        let favoriteOrders = values.keys.filter { $0.hasPrefix("favorites:order:") }
        for orderKey in favoriteOrders {
            let profile = String(orderKey.dropFirst("favorites:order:".count))
            guard isValidProfileKey(profile) else { continue }
            let prefix = "favorite:\(profile):"
            let byID = decodeItems(SyncedFavorite.self, values: values, prefix: prefix)
                .filter { safeWebURL($0.value.url) != nil && $0.value.split?.layout.urls.allSatisfy(isShareable) != false }
            let order = (decodeStrings(values[orderKey]) ?? []).compactMap(UUID.init(uuidString:))
            let shared = ordered(Set(byID.keys), by: order, fallback: favorites[profile, default: []].map(\.id))
                .compactMap { id -> Favorite? in
                    guard let item = byID[id] else { return nil }
                    var favorite = Favorite(id: item.id, url: item.url, title: item.title,
                                    customName: item.customName, customIcon: item.customIcon, order: 0)
                    favorite.split = item.split
                    return favorite
                }
            let localOnly = favorites[profile, default: []].filter { !isShareable($0.url) || $0.split?.layout.urls.allSatisfy(isShareable) == false }
            favorites[profile] = (shared + localOnly).enumerated().map { index, favorite in
                var favorite = favorite
                favorite.order = index
                return favorite
            }
        }
        for key in values.keys where key.hasPrefix("favorite:") {
            let remainder = key.dropFirst("favorite:".count)
            guard let separator = remainder.firstIndex(of: ":") else { continue }
            let profile = String(remainder[..<separator])
            if favorites[profile] == nil, isValidProfileKey(profile) { favorites[profile] = [] }
        }

        var newTabTiles = snapshot.profileNewTabTiles ?? [:]
        let localTileProfiles = Set(snapshot.spaces.filter(\.isSyncLocalOnly).compactMap(\.websiteProfileID)
                                    + localOnlySpaces.compactMap(\.websiteProfileID))
        for orderKey in values.keys where orderKey.hasPrefix("newTabTiles:order:") {
            let profile = String(orderKey.dropFirst("newTabTiles:order:".count))
            guard isValidProfileKey(profile), !localTileProfiles.contains(where: { $0.uuidString.caseInsensitiveCompare(profile) == .orderedSame }) else { continue }
            let byID = decodeItems(NewTabTile.self, values: values, prefix: "newTabTile:\(profile):")
                .filter { $0.key == $0.value.id && isShareable($0.value.url) }
            let order = (decodeStrings(values[orderKey]) ?? []).compactMap(UUID.init(uuidString:))
            newTabTiles[profile] = ordered(Set(byID.keys), by: order, fallback: newTabTiles[profile, default: []].map(\.id))
                .compactMap { id in
                    guard var tile = byID[id] else { return nil }
                    tile.title = NewTabTile.cleanTitle(tile.title, url: tile.url)
                    return tile
                }
        }

        let retainedProfiles = Set(localOnlySpaces.compactMap(\.websiteProfileID))
        let settings = applyingSettings(values, to: snapshot.settings, retainingProfiles: retainedProfiles)
        var saved = snapshot.saved
        if let rawOrder = values["savedSites:order"], let orderStrings = decodeStrings(rawOrder) {
            let byID = decodeItems(SavedSite.self, values: values, prefix: "savedSite:")
                .filter { $0.key == $0.value.id && $0.value.isSyncable == true && isShareable($0.value.url) }
            let order = orderStrings.compactMap(UUID.init(uuidString:))
            let localOnly = (snapshot.saved ?? []).filter { $0.isSyncable != true || !isShareable($0.url) }
            let localOnlyIDs = Set(localOnly.map(\.id))
            let shared = ordered(Set(byID.keys).subtracting(localOnlyIDs), by: order,
                                 fallback: (snapshot.saved ?? []).map(\.id)).compactMap { byID[$0] }
            saved = (shared + localOnly).sorted {
                $0.savedAt == $1.savedAt ? $0.id.uuidString < $1.id.uuidString : $0.savedAt > $1.savedAt
            }
        }
        let selectedSpace = snapshot.selectedSpaceID.flatMap { id in spaces.contains(where: { $0.id == id }) ? id : nil }
        let legacyFavorites = favorites[FavoriteProfileKey.default] ?? []
        return BrowserSnapshot(spaces: spaces, selectedSpaceID: selectedSpace, favorites: legacyFavorites,
                               archive: snapshot.archive, settings: settings, saved: saved,
                               profileFavorites: favorites, profileNewTabTiles: newTabTiles)
    }

    /// True only for known keys with a decodable payload. Merge code uses this
    /// to retain unknown or newer-client fields rather than mistaking them for
    /// local deletions.
    public static func understands(key: String, value: String) -> Bool {
        if key.hasPrefix("setting:newDocumentProvider:") {
            let profile = String(key.dropFirst("setting:newDocumentProvider:".count))
            guard profile == "default" || UUID(uuidString: profile) != nil else { return false }
            return value == "null" || BrowserSyncMerge.value(NewDocumentProvider.self, from: value) != nil
        }
        if key == "spaces:order" || key.hasPrefix("pins:order:") || key.hasPrefix("folders:order:")
            || key.hasPrefix("favorites:order:") || key.hasPrefix("newTabTiles:order:") || key == "websiteProfiles:order" || key == "savedSites:order" {
            return decodeStrings(value) != nil
        }
        if key.hasPrefix("space:") { return BrowserSyncMerge.value(SyncedSpace.self, from: value) != nil }
        if key.hasPrefix("newTabTile:") {
            guard let tile = BrowserSyncMerge.value(NewTabTile.self, from: value) else { return false }
            return isShareable(tile.url)
        }
        if key.hasPrefix("savedSite:") {
            guard let site = BrowserSyncMerge.value(SavedSite.self, from: value),
                  key == "savedSite:\(site.id.uuidString)", site.isSyncable == true else { return false }
            return isShareable(site.url)
        }
        if key.hasPrefix("pin:") {
            guard let pin = BrowserSyncMerge.value(SyncedPin.self, from: value) else { return false }
            return isShareable(pin.url)
        }
        if key.hasPrefix("folder:") { return BrowserSyncMerge.value(SyncedFolder.self, from: value) != nil }
        if key.hasPrefix("favorite:") {
            guard let favorite = BrowserSyncMerge.value(SyncedFavorite.self, from: value) else { return false }
            return isShareable(favorite.url) && favorite.split?.layout.urls.allSatisfy(isShareable) != false
        }
        if key.hasPrefix("websiteProfile:") { return BrowserSyncMerge.value(SyncedProfile.self, from: value) != nil }
        if key.hasPrefix("deviceTabs:") {
            guard let record = BrowserSyncMerge.value(DeviceTabs.self, from: value),
                  key == "deviceTabs:\(record.deviceID.uuidString.lowercased())" else { return false }
            return record.spaces.allSatisfy { space in space.tabs.allSatisfy { isShareable($0.url) } }
        }
        switch key {
        case "setting:searchEngine": return BrowserSyncMerge.value(SearchEngine.self, from: value) != nil
        case "setting:remoteSuggestions", "setting:suggestionsFromSelectedEngineOnly", "setting:blockContent", "setting:linkRoutingEnabled",
             "setting:desktopSitesWhenUnfolded", "setting:declineCookieBanners", "setting:cleanLinks", "setting:cleanClickIDsOnly":
            return BrowserSyncMerge.value(Bool.self, from: value) != nil
        case "setting:archiveAfterHours": return BrowserSyncMerge.value(Double.self, from: value) != nil
        case "setting:externalLinksSpaceID": return value == "null" || BrowserSyncMerge.value(UUID.self, from: value) != nil
        case "setting:linkRoutingRules": return BrowserSyncMerge.value([RouteRule].self, from: value) != nil
        case "setting:siteDesktopOverrides": return BrowserSyncMerge.value([String: Bool].self, from: value) != nil
        case "setting:filterGroups": return BrowserSyncMerge.value([String].self, from: value) != nil
        case "setting:blockingDisabledHosts": return BrowserSyncMerge.value([String].self, from: value) != nil
        case "setting:automaticPiPDisabledHosts": return BrowserSyncMerge.value([String].self, from: value) != nil
        default: return false
        }
    }

    private static func applyingSettings(_ values: [String: String], to existing: BrowserSettings?,
                                         retainingProfiles: Set<UUID>) -> BrowserSettings? {
        let knownSettingKeys = values.keys.filter { $0.hasPrefix("setting:") || $0.hasPrefix("websiteProfile:") || $0 == "websiteProfiles:order" }
        guard !knownSettingKeys.isEmpty else { return existing }
        var settings = existing ?? BrowserSettings()
        apply(NewDocumentProvider?.self, key: "setting:newDocumentProvider:default", values: values) { settings.defaultNewDocumentProvider = $0 }
        apply(SearchEngine.self, key: "setting:searchEngine", values: values) { settings.searchEngine = $0 }
        apply(Bool.self, key: "setting:remoteSuggestions", values: values) { settings.remoteSuggestions = $0 }
        apply(Bool.self, key: "setting:suggestionsFromSelectedEngineOnly", values: values) { settings.suggestionsFromSelectedEngineOnly = $0 }
        apply(Double.self, key: "setting:archiveAfterHours", values: values) { settings.archiveAfterHours = $0 }
        apply(Bool.self, key: "setting:blockContent", values: values) { settings.blockContent = $0 }
        apply(UUID?.self, key: "setting:externalLinksSpaceID", values: values) { settings.externalLinksSpaceID = $0 }
        apply(Bool.self, key: "setting:linkRoutingEnabled", values: values) { settings.linkRoutingEnabled = $0 }
        apply([RouteRule].self, key: "setting:linkRoutingRules", values: values) { settings.linkRoutingRules = $0 }
        apply(Bool.self, key: "setting:desktopSitesWhenUnfolded", values: values) { settings.desktopSitesWhenUnfolded = $0 }
        apply(Bool.self, key: "setting:declineCookieBanners", values: values) { settings.declineCookieBanners = $0 }
        apply(Bool.self, key: "setting:cleanClickIDsOnly", values: values) { settings.cleanClickIDsOnly = $0 }
        apply(Bool.self, key: "setting:cleanLinks", values: values) { settings.cleanLinks = $0 }
        apply([String: Bool].self, key: "setting:siteDesktopOverrides", values: values) { settings.siteDesktopOverrides = $0 }
        apply([String].self, key: "setting:filterGroups", values: values) { raw in
            settings.filterGroups = Set(raw.compactMap(FilterGroup.init(rawValue:)))
        }
        apply([String].self, key: "setting:blockingDisabledHosts", values: values) { settings.blockingDisabledHosts = Set($0) }
        apply([String].self, key: "setting:automaticPiPDisabledHosts", values: values) { settings.automaticPiPDisabledHosts = Set($0) }

        let profilesByID = decodeItems(SyncedProfile.self, values: values, prefix: "websiteProfile:")
        if values["websiteProfiles:order"] != nil {
            let order = (decodeStrings(values["websiteProfiles:order"]) ?? []).compactMap(UUID.init(uuidString:))
            let profiles: [WebsiteProfile] = ordered(Set(profilesByID.keys), by: order,
                                                     fallback: settings.websiteProfiles.map(\.id))
                .compactMap { id -> WebsiteProfile? in
                    guard let value = profilesByID[id] else { return nil }
                    guard var profile = WebsiteProfile(id: value.id, name: value.name) else { return nil }
                    profile.newDocumentProvider = existing?.websiteProfiles.first(where: { $0.id == id })?.newDocumentProvider
                    apply(NewDocumentProvider?.self, key: "setting:newDocumentProvider:\(id.uuidString)", values: values) { profile.newDocumentProvider = $0 }
                    return profile
                }
            let retained = existing?.websiteProfiles.filter { retainingProfiles.contains($0.id) } ?? []
            let currentIDs = Set(profiles.map(\.id))
            settings.websiteProfiles = profiles + retained.filter { !currentIDs.contains($0.id) }
        } else {
            // A partial update can carry a provider without a profile-order record.
            // Only touch existing profiles; local-only profiles stay local.
            for index in settings.websiteProfiles.indices {
                let id = settings.websiteProfiles[index].id
                guard !retainingProfiles.contains(id) else { continue }
                apply(NewDocumentProvider?.self, key: "setting:newDocumentProvider:\(id.uuidString)", values: values) {
                    settings.websiteProfiles[index].newDocumentProvider = $0
                }
            }
        }
        return settings
    }

    private static func apply<T: Decodable>(_ type: T.Type, key: String, values: [String: String],
                                            update: (T) -> Void) {
        guard let text = values[key], let value = BrowserSyncMerge.value(type, from: text) else { return }
        update(value)
    }

    private static func encode<T: Encodable>(_ value: T, key: String, into values: inout [String: String]) {
        values[key] = BrowserSyncMerge.text(value)
    }

    private static func decodeItems<T: Decodable>(_ type: T.Type, values: [String: String],
                                                  prefix: String) -> [UUID: T] {
        var result: [UUID: T] = [:]
        for (key, value) in values where key.hasPrefix(prefix) {
            let suffix = key.dropFirst(prefix.count)
            guard let idText = suffix.split(separator: ":").last,
                  let id = UUID(uuidString: String(idText)), let item = BrowserSyncMerge.value(type, from: value) else { continue }
            result[id] = item
        }
        return result
    }

    private static func decodeStrings(_ text: String?) -> [String]? {
        guard let text else { return nil }
        return BrowserSyncMerge.value([String].self, from: text)
    }

    static func ordered(_ ids: Set<UUID>, by order: [UUID], fallback: [UUID]) -> [UUID] {
        var result: [UUID] = []
        var seen: Set<UUID> = []
        for id in order + fallback where ids.contains(id) && seen.insert(id).inserted { result.append(id) }
        return result + ids.subtracting(seen).sorted { $0.uuidString < $1.uuidString }
    }

    private static func isValidProfileKey(_ key: String) -> Bool {
        key == FavoriteProfileKey.default || UUID(uuidString: key) != nil
    }

    static func isShareable(_ url: URL?) -> Bool {
        guard let url else { return false }
        return safeWebURL(url) != nil
    }

    static func safeWebURL(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }
}

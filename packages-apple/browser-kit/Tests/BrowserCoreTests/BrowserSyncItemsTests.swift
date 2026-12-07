import Foundation
import Suggest
import Testing
@testable import BrowserCore

@Test func newTabTilesSyncByProfileWithoutLeakingCredentials() throws {
    let spaceID = UUID(), profileID = UUID()
    let tile = NewTabTile(url: URL(string: "https://example.com/")!, title: "Example")
    let credentialed = NewTabTile(url: URL(string: "https://user:secret@example.com/")!, title: "Private")
    let source = BrowserSnapshot(spaces: [spaceRecord(id: spaceID, pinned: [], today: [])], selectedSpaceID: spaceID,
                                 favorites: [], archive: [], settings: BrowserSettings(), saved: nil,
                                 profileNewTabTiles: [profileID.uuidString: [tile, credentialed]])
    let projected = BrowserSyncItems.values(from: source)
    #expect(!projected.values.contains { $0.contains("user:secret") })
    let local = BrowserSnapshot(spaces: source.spaces, selectedSpaceID: spaceID, favorites: [], archive: [],
                                settings: BrowserSettings(), saved: nil)
    let restored = BrowserSyncItems.applying(projected, to: local)
    #expect(restored.profileNewTabTiles?[profileID.uuidString] == [tile])
    let encoded = try JSONEncoder().encode(restored)
    #expect(try JSONDecoder().decode(BrowserSnapshot.self, from: encoded).profileNewTabTiles?[profileID.uuidString] == [tile])
    var untrusted = projected
    let tileKey = "newTabTile:\(profileID.uuidString):\(tile.id.uuidString)"
    var altered = tile
    altered.title = "Safe\u{202E}name\n"
    untrusted[tileKey] = String(decoding: try JSONEncoder().encode(altered), as: UTF8.self)
    #expect(BrowserSyncItems.applying(untrusted, to: local).profileNewTabTiles?[profileID.uuidString]?.first?.title == "Safename")
    altered.id = UUID()
    untrusted[tileKey] = String(decoding: try JSONEncoder().encode(altered), as: UTF8.self)
    #expect(BrowserSyncItems.applying(untrusted, to: local).profileNewTabTiles?[profileID.uuidString]?.isEmpty == true)
}

@Test func newTabTileSyncRetainsLocalOnlyProfileCollection() {
    let sharedID = UUID(), privateSpaceID = UUID(), profileID = UUID()
    let key = profileID.uuidString
    var localOnlySpace = spaceRecord(id: privateSpaceID, pinned: [], today: [])
    localOnlySpace.isSyncLocalOnly = true
    localOnlySpace.websiteProfileID = profileID
    let localTile = NewTabTile(url: URL(string: "https://local.example/")!, title: "Local")
    let remoteTile = NewTabTile(url: URL(string: "https://remote.example/")!, title: "Remote")
    let shared = spaceRecord(id: sharedID, pinned: [], today: [])
    let local = BrowserSnapshot(spaces: [shared, localOnlySpace], selectedSpaceID: sharedID,
                                favorites: [], archive: [], settings: BrowserSettings(), saved: nil,
                                profileNewTabTiles: [key: [localTile]])
    let remote = BrowserSnapshot(spaces: [shared], selectedSpaceID: sharedID,
                                 favorites: [], archive: [], settings: BrowserSettings(), saved: nil,
                                 profileNewTabTiles: [key: [remoteTile]])
    let localProjection = BrowserSyncItems.values(from: local)
    #expect(!localProjection.keys.contains { $0.contains(key) && $0.hasPrefix("newTabTile") })
    let restored = BrowserSyncItems.applying(BrowserSyncItems.values(from: remote), to: local)
    #expect(restored.profileNewTabTiles?[key] == [localTile])
    var newlyRemoved = localOnlySpace
    newlyRemoved.isSyncLocalOnly = false
    newlyRemoved.today = [tab(id: UUID(), url: URL(string: "https://local.example/"), title: "Local", isPinned: false)]
    var withRemovedSpace = local
    withRemovedSpace.spaces = [shared, newlyRemoved]
    let afterRemoval = BrowserSyncItems.applying(BrowserSyncItems.values(from: remote), to: withRemovedSpace)
    #expect(afterRemoval.profileNewTabTiles?[key] == [localTile])
}

@Test func documentProviderSyncKeepsLocalOnlyProfilePrivate() throws {
    let sharedID = UUID(), profileID = UUID()
    let localTab = tab(id: UUID(), url: URL(string: "https://local.example/")!, title: "Local", isPinned: false)
    var localSpace = spaceRecord(id: UUID(), today: [localTab])
    localSpace.isSyncLocalOnly = true
    localSpace.websiteProfileID = profileID
    var profile = try #require(WebsiteProfile(id: profileID, name: "Local"))
    profile.newDocumentProvider = .notion
    var settings = BrowserSettings()
    settings.websiteProfiles = [profile]
    let shared = spaceRecord(id: sharedID)
    let local = BrowserSnapshot(spaces: [shared, localSpace], selectedSpaceID: sharedID,
                                favorites: [], archive: [], settings: settings, saved: nil)
    let remote = BrowserSnapshot(spaces: [shared], selectedSpaceID: sharedID,
                                 favorites: [], archive: [], settings: BrowserSettings(), saved: nil)
    let key = "setting:newDocumentProvider:\(profileID.uuidString)"
    #expect(BrowserSyncItems.values(from: local)[key] == nil)
    var values = BrowserSyncItems.values(from: remote)
    values.removeValue(forKey: "websiteProfiles:order")
    values[key] = try syncText(NewDocumentProvider.word)
    let restored = BrowserSyncItems.applying(values, to: local)
    #expect(restored.settings?.websiteProfiles.first?.newDocumentProvider == .notion)
}

@Test func syncProjectionSharesPinnedStateButLeavesTransientAndSensitiveStateLocal() {
    let spaceID = UUID()
    let pinID = UUID()
    let privateURL = URL(string: "https://user:secret@example.com/private")!
    let safeURL = URL(string: "https://example.com/pinned")!
    var pinned = tab(id: pinID, url: safeURL, title: "Pinned", isPinned: true,
                     interactionState: Data("local webkit state".utf8))
    pinned.pinnedHomeURL = privateURL
    let today = tab(id: UUID(), url: URL(string: "https://example.com/today"), title: "Today",
                    isPinned: false, interactionState: Data("today state".utf8))
    let space = spaceRecord(id: spaceID, pinned: [pinned], today: [today])
    let favorite = Favorite(url: privateURL, title: "Credentialed", order: 0)
    var settings = BrowserSettings()
    settings.sitePermissions = ["camera.example": ["camera": true]]
    let snapshot = BrowserSnapshot(spaces: [space], selectedSpaceID: spaceID, favorites: [favorite],
                                   archive: [], settings: settings, saved: nil)

    let values = BrowserSyncItems.values(from: snapshot)

    #expect(values["pin:\(spaceID.uuidString):\(pinID.uuidString)"] != nil)
    #expect(!values.values.contains { $0.contains("user:secret") })
    #expect(!values.keys.contains { $0.hasPrefix("tab:") })
    #expect(!values.keys.contains { $0.hasPrefix("favorite:") })
    #expect(!values.keys.contains { $0.contains("interactionState") })
    #expect(!values.keys.contains { $0.contains("sitePermissions") })
}

@Test func syncApplicationPreservesLocalTodayTabsAndPinInteractionState() throws {
    let spaceID = UUID()
    let pinID = UUID()
    let todayID = UUID()
    let url = URL(string: "https://example.com/pinned")!
    let localPin = tab(id: pinID, url: url, title: "Old title", isPinned: true,
                       interactionState: Data("local webkit state".utf8))
    let credentialedPinID = UUID()
    let credentialedPin = tab(id: credentialedPinID,
                              url: URL(string: "https://user:secret@example.com/local-only")!,
                              title: "Local-only pin", isPinned: true)
    let localToday = tab(id: todayID, url: URL(string: "https://local.example/"), title: "Local Today",
                         isPinned: false, interactionState: Data("today state".utf8))
    let local = BrowserSnapshot(spaces: [spaceRecord(id: spaceID, name: "Old", pinned: [localPin, credentialedPin],
                                                       today: [localToday], selectedTabID: todayID,
                                                       isSidebarOpen: false)],
                                selectedSpaceID: spaceID, favorites: [], archive: [], settings: BrowserSettings(), saved: nil)
    var remoteSettings = BrowserSettings()
    remoteSettings.automaticPiPDisabledHosts = ["video.example.com"]
    let remote = BrowserSnapshot(spaces: [spaceRecord(id: spaceID, name: "Renamed", symbol: "briefcase.fill",
                                                        pinned: [tab(id: pinID, url: url, title: "Updated title", isPinned: true)],
                                                        today: [])],
                                 selectedSpaceID: nil, favorites: [], archive: [], settings: remoteSettings, saved: nil)

    let projected = BrowserSyncItems.values(from: remote)
    let restored = BrowserSyncItems.applying(projected, to: local)
    let result = try #require(restored.spaces.first)
    let pin = try #require(result.pinned.first)
    let today = try #require(result.today.first)
    let preservedCredentialedPin = try #require(result.pinned.first { $0.id == credentialedPinID })

    #expect(result.name == "Renamed")
    #expect(restored.settings?.automaticPiPDisabledHosts == ["video.example.com"])
    #expect(result.symbol == "briefcase.fill")
    #expect(result.isSidebarOpen == false)
    #expect(result.selectedTabID == todayID)
    #expect(pin.title == "Updated title")
    #expect(pin.interactionState == Data("local webkit state".utf8))
    #expect(preservedCredentialedPin.url == credentialedPin.url)
    #expect(today.id == todayID)
    #expect(today.interactionState == Data("today state".utf8))

    let key = "pin:\(spaceID.uuidString):\(pinID.uuidString)"
    let encoded = try #require(projected[key]?.data(using: .utf8))
    var entry = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    entry["homeURL"] = "https://user:secret@example.com/private"
    var untrusted = projected
    untrusted[key] = String(decoding: try JSONSerialization.data(withJSONObject: entry), as: UTF8.self)
    let safeResult = BrowserSyncItems.applying(untrusted, to: local)
    #expect(safeResult.spaces.first?.pinned.first { $0.id == pinID }?.pinnedHomeURL == nil)
}

@Test func syncProfilesAndFavoritesKeepTheirStableIDsAndScopes() throws {
    let profileID = UUID()
    let favoriteID = UUID()
    var websiteProfile = try #require(WebsiteProfile(id: profileID, name: "Work"))
    websiteProfile.newDocumentProvider = .notion
    let favorite = Favorite(id: favoriteID, url: URL(string: "https://example.com")!, title: "Example", order: 2)
    var settings = BrowserSettings()
    settings.defaultNewDocumentProvider = .googleDocs
    settings.websiteProfiles = [websiteProfile]
    let source = BrowserSnapshot(spaces: [spaceRecord(id: UUID())], selectedSpaceID: nil, favorites: [], archive: [],
                                 settings: settings, saved: nil,
                                 profileFavorites: [FavoriteProfileKey.default: [], profileID.uuidString: [favorite]])

    var emptyPreferences = source
    emptyPreferences.settings?.defaultNewDocumentProvider = nil
    emptyPreferences.settings?.websiteProfiles[0].newDocumentProvider = nil
    let restored = BrowserSyncItems.applying(BrowserSyncItems.values(from: source), to: emptyPreferences)
    let restoredProfile = try #require(restored.settings?.websiteProfiles.first)
    let restoredFavorite = try #require(restored.profileFavorites?[profileID.uuidString]?.first)

    #expect(restoredProfile.id == profileID)
    #expect(restoredProfile.name == "Work")
    #expect(restoredProfile.newDocumentProvider == .notion)
    #expect(restored.settings?.defaultNewDocumentProvider == .googleDocs)
    #expect(restoredFavorite.id == favoriteID)
    #expect(restoredFavorite.order == 0)

    var legacy = BrowserSyncItems.values(from: source)
    legacy.removeValue(forKey: "setting:newDocumentProvider:default")
    legacy.removeValue(forKey: "setting:newDocumentProvider:\(profileID.uuidString)")
    let legacyRestored = BrowserSyncItems.applying(legacy, to: source)
    #expect(legacyRestored.settings?.defaultNewDocumentProvider == .googleDocs)
    #expect(legacyRestored.settings?.websiteProfiles.first?.newDocumentProvider == .notion)
    var cleared = source
    cleared.settings?.defaultNewDocumentProvider = nil
    cleared.settings?.websiteProfiles[0].newDocumentProvider = nil
    let clearedRestored = BrowserSyncItems.applying(BrowserSyncItems.values(from: cleared), to: source)
    #expect(clearedRestored.settings?.defaultNewDocumentProvider == nil)
    #expect(clearedRestored.settings?.websiteProfiles.first?.newDocumentProvider == nil)

    let providerKey = "setting:newDocumentProvider:\(profileID.uuidString)"
    var partial = BrowserSyncItems.values(from: source)
    partial.removeValue(forKey: "websiteProfiles:order")
    partial[providerKey] = try #require(BrowserSyncMerge.text(NewDocumentProvider.word))
    let partialRestored = BrowserSyncItems.applying(partial, to: source)
    #expect(partialRestored.settings?.websiteProfiles.first?.newDocumentProvider == .word)
    #expect(partialRestored.settings?.websiteProfiles.first?.name == "Work")
}

@Test func syncApplicationRejectsInvalidSpacePayloadWithoutClearingLocalSnapshot() {
    let original = BrowserSnapshot(spaces: [spaceRecord(id: UUID())], selectedSpaceID: nil, favorites: [],
                                   archive: [], settings: nil, saved: nil)
    let result = BrowserSyncItems.applying(["space:not-a-uuid": "bad"], to: original)
    #expect(result.spaces.count == 1)
    #expect(result.spaces[0].id == original.spaces[0].id)
}

@Test func syncGitHubFolderKeepsAccountDataOnlyForSameProfile() throws {
    let spaceID = UUID()
    let profileID = UUID()
    var folder = PinFolder(name: "Pull Requests")
    folder.feed = LiveFolderFeed(source: try #require(URL(string: "https://github.com/_ark/live-pull-requests")),
                                 title: folder.name, articles: [
        .init(title: "Private review", url: try #require(URL(string: "https://github.com/acme/app/pull/1")))
    ])
    folder.knownGitHubOwners = ["acme"]
    folder.hiddenGitHubOwners = ["acme"]
    var space = spaceRecord(id: spaceID)
    space.websiteProfileID = profileID
    space.pinFolders = [folder]
    let local = BrowserSnapshot(spaces: [space], selectedSpaceID: spaceID, favorites: [], archive: [],
                                settings: nil, saved: nil)
    let values = BrowserSyncItems.values(from: local)
    #expect(!values.values.contains { $0.contains("Private review") || $0.contains("acme") })

    let same = BrowserSyncItems.applying(values, to: local)
    let retained = try #require(same.spaces.first?.pinFolders?.first)
    #expect(retained.feed?.articles.count == 1)
    #expect(retained.hiddenGitHubOwners == ["acme"])
    #expect(retained.feedNeedsActivation != true)

    space.websiteProfileID = UUID()
    let remote = BrowserSnapshot(spaces: [space], selectedSpaceID: spaceID, favorites: [], archive: [],
                                 settings: nil, saved: nil)
    let changed = BrowserSyncItems.applying(BrowserSyncItems.values(from: remote), to: local)
    let cleared = try #require(changed.spaces.first?.pinFolders?.first)
    #expect(cleared.feed?.articles.isEmpty == true)
    #expect(cleared.knownGitHubOwners == nil)
    #expect(cleared.hiddenGitHubOwners == nil)
    #expect(cleared.feedNeedsActivation == true)
}

@Test func syncApplicationRejectsCredentialedFavoriteFromSharedFolder() throws {
    let spaceID = UUID()
    let favorite = Favorite(url: URL(string: "https://user:secret@example.com/private")!, title: "Private URL", order: 0)
    let original = BrowserSnapshot(spaces: [spaceRecord(id: spaceID)], selectedSpaceID: spaceID, favorites: [],
                                   archive: [], settings: nil, saved: nil)
    var values = BrowserSyncItems.values(from: original)
    values["favorites:order:\(FavoriteProfileKey.default)"] = try syncText([favorite.id.uuidString])
    values["favorite:\(FavoriteProfileKey.default):\(favorite.id.uuidString)"] = try syncText(favorite)

    let restored = BrowserSyncItems.applying(values, to: original)

    #expect(restored.favorites.isEmpty)
}

@Test func deletedSharedSpaceRetainsItsTodayTabsAsDeviceLocal() throws {
    let removedSpaceID = UUID()
    let survivingSpaceID = UUID()
    let profileID = UUID()
    let today = tab(id: UUID(), url: URL(string: "https://local.example/"), title: "Keep me", isPinned: false)
    var removedSpace = spaceRecord(id: removedSpaceID, name: "Research", today: [today], selectedTabID: today.id)
    removedSpace.websiteProfileID = profileID
    var localSettings = BrowserSettings()
    localSettings.websiteProfiles = [try #require(WebsiteProfile(id: profileID, name: "Research"))]
    let local = BrowserSnapshot(spaces: [removedSpace, spaceRecord(id: survivingSpaceID)],
                                selectedSpaceID: removedSpaceID, favorites: [], archive: [],
                                settings: localSettings, saved: nil)
    let remote = BrowserSnapshot(spaces: [spaceRecord(id: survivingSpaceID)], selectedSpaceID: survivingSpaceID,
                                 favorites: [], archive: [], settings: BrowserSettings(), saved: nil)

    let restored = BrowserSyncItems.applying(BrowserSyncItems.values(from: remote), to: local)
    let localOnly = try #require(restored.spaces.first { $0.id == removedSpaceID })
    let restoredTab = try #require(localOnly.today.first)

    #expect(localOnly.isSyncLocalOnly)
    #expect(localOnly.pinned.isEmpty)
    #expect(restoredTab.id == today.id)
    #expect(restoredTab.url == today.url)
    #expect(restored.settings?.websiteProfiles.contains { $0.id == profileID } == true)
    #expect(BrowserSyncItems.values(from: restored)["space:\(removedSpaceID.uuidString)"] == nil)
}

@Test func olderSpaceRecordDefaultsSyncLocalOnlyToFalse() throws {
    let id = UUID()
    let older = """
    {"id":"\(id.uuidString)","name":"Personal","symbol":"house.fill","colorIndex":0,"pinned":[],"today":[],"isSidebarOpen":true}
    """
    let decoded = try JSONDecoder().decode(SpaceRecord.self, from: Data(older.utf8))
    #expect(!decoded.isSyncLocalOnly)
    let roundTrip = try JSONDecoder().decode(SpaceRecord.self, from: JSONEncoder().encode(decoded))
    #expect(!roundTrip.isSyncLocalOnly)
}

private func tab(id: UUID, url: URL?, title: String, isPinned: Bool,
                 interactionState: Data? = nil) -> TabRecord {
    TabRecord(id: id, url: url, title: title, isPinned: isPinned, lastActive: .distantPast,
              interactionState: interactionState)
}

private func spaceRecord(id: UUID, name: String = "Personal", symbol: String = "house.fill", colorIndex: Int = 0,
                         pinned: [TabRecord] = [], today: [TabRecord] = [], selectedTabID: UUID? = nil,
                         isSidebarOpen: Bool = true) -> SpaceRecord {
    SpaceRecord(id: id, name: name, symbol: symbol, colorIndex: colorIndex, pinned: pinned, today: today,
                selectedTabID: selectedTabID, isSidebarOpen: isSidebarOpen)
}

private func syncText<T: Encodable>(_ value: T) throws -> String {
    guard let text = BrowserSyncMerge.text(value) else { throw SyncTestError.encodingFailed }
    return text
}

private enum SyncTestError: Error { case encodingFailed }


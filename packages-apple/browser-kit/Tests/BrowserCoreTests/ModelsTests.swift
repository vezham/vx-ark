import Foundation
import Testing
@testable import BrowserCore
import Suggest

@Test @MainActor func resetPinIgnoresOnlyAnUnchangedAddressOrRootSlash() {
    let home = URL(string: "https://example.com")!
    let pin = BrowserTab(url: home, isPinned: true)
    pin.pinnedHomeURL = home
    #expect(!pin.canReturnToPinnedPage)
    pin.url = URL(string: "https://example.com/")
    #expect(!pin.canReturnToPinnedPage)
    pin.url = URL(string: "https://example.com/?page=2")
    #expect(pin.canReturnToPinnedPage)
    pin.url = URL(string: "https://example.com/docs")
    #expect(pin.canReturnToPinnedPage)
    pin.isPinned = false
    #expect(!pin.canReturnToPinnedPage)
}

@Test func recentHistoryCanLimitResultsToAnExactHost() async {
    let history = HistoryStore(fileURL: nil)
    let root = URL(string: "https://example.com/home")!
    let subdomain = URL(string: "https://work.example.com/doc")!
    let www = URL(string: "https://www.example.com/home")!
    let port = URL(string: "https://example.com:8443/home")!
    await history.recordVisit(url: root, title: "Home", source: .typed)
    await history.recordVisit(url: subdomain, title: "Work", source: .typed)
    await history.recordVisit(url: www, title: "Web", source: .typed)
    await history.recordVisit(url: port, title: "Port", source: .typed)
    let exact = await history.recentVisits(forHost: "example.com", includingSubdomains: false)
    let all = await history.recentVisits(forHost: "example.com", includingSubdomains: true)
    #expect(Set(exact.map(\.url)) == Set([root, port]))
    #expect(Set(all.map(\.url)) == Set([root, subdomain, www, port]))
}

@Test func legacyHistoryRekeysSavedRecordsWithoutLosingVisits() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "ark-history-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let old = URL(string: "https://www.example.com/home")!
    let record = HistoryStore.Record(url: old, title: "Old visit", frecency: 3, lastUpdate: .now,
                                     visitCount: 1, isBookmark: false)
    try JSONEncoder().encode(["example.com/home": record]).write(to: file)
    let history = HistoryStore(fileURL: file)
    let other = URL(string: "https://example.com/home")!
    await history.recordVisit(url: other, title: "New visit", source: .typed)
    let exactOld = await history.recentVisits(forHost: "www.example.com", includingSubdomains: false)
    let exactNew = await history.recentVisits(forHost: "example.com", includingSubdomains: false)
    #expect(exactOld.map(\.url) == [old])
    #expect(exactNew.map(\.url) == [other])
    await history.saveNow()
    let reopened = HistoryStore(fileURL: file)
    let restored = await reopened.recentVisits(forHost: "example.com", includingSubdomains: true)
    #expect(Set(restored.map(\.url)) == Set([old, other]))
}

@Test @MainActor func tabLookupTracksPinReorderReplacementMoveAndRemoval() {
    let first = BrowserTab(url: nil, isPinned: true)
    let second = BrowserTab(url: nil, isPinned: true)
    let space = Space(name: "Work", pinned: [first, second], selectedTabID: first.id)
    #expect(space.selectedTab === first)
    space.pinned.swapAt(0, 1)
    #expect(space.tab(id: first.id) === first)
    let replacement = BrowserTab(id: first.id, url: nil, isPinned: true)
    space.pinned[1] = replacement
    #expect(space.selectedTab === replacement)
    space.pinned.removeLast()
    #expect(space.selectedTab == nil)
    replacement.isPinned = false
    space.today.append(replacement)
    #expect(space.selectedTab === replacement)
    space.today.removeAll()
    space.pinned = [first]
    #expect(space.selectedTab === first)
    #expect(space.tab(id: second.id) == nil)
}

@Test @MainActor func recentTabsPreferTheSelectionAndLimitResults() {
    let pinned = BrowserTab(url: nil, title: "Pinned", isPinned: true, lastActive: Date(timeIntervalSince1970: 30))
    let selected = BrowserTab(url: nil, title: "Selected", lastActive: Date(timeIntervalSince1970: 10))
    let newest = BrowserTab(url: nil, title: "Newest", lastActive: Date(timeIntervalSince1970: 40))
    let space = Space(name: "Work", pinned: [pinned], today: [selected, newest], selectedTabID: selected.id)
    #expect(space.recentTabs(limit: 2).map(\.title) == ["Selected", "Newest"])
    #expect(space.recentTabs(limit: 0).isEmpty)
    space.selectedTabID = nil
    #expect(space.recentTabs(limit: 3).map(\.title) == ["Newest", "Pinned", "Selected"])
}

@Test @MainActor func splitPairFollowsSelectionAndSurvivesASnapshot() throws {
    let first = BrowserTab(url: URL(string: "https://example.com/first"))
    let second = BrowserTab(url: URL(string: "https://example.com/second"), isPinned: true)
    let favorite = BrowserTab(url: URL(string: "https://example.com/favorite"))
    favorite.favoriteID = UUID()
    let other = BrowserTab(url: URL(string: "https://example.com/other"))
    let space = Space(name: "Work", pinned: [second], today: [first, favorite, other], selectedTabID: first.id)

    #expect(!space.splitWith(favorite))
    #expect(space.splitWith(second))
    space.resizeSplit(to: 2)
    #expect(space.splitPair?.fraction == 0.75)
    space.resizeSplit(to: .infinity)
    #expect(space.splitPair?.fraction == 0.75)
    space.selectedTabID = other.id
    #expect(space.activeSplitTabs == nil)
    space.selectedTabID = second.id
    #expect(space.activeSplitTabs?.0 === first)

    let snapshot = try JSONEncoder().encode(space.record)
    let restored = Space(try JSONDecoder().decode(SpaceRecord.self, from: snapshot))
    #expect(restored.splitPair == space.splitPair)
    #expect(restored.activeSplitTabs?.1.id == second.id)
    #expect(restored.selectedTabID == second.id)
    var incomplete = restored.record
    incomplete.pinned.removeAll { $0.id == second.id }
    #expect(Space(incomplete).splitPair == nil)
    restored.separateTabs()
    #expect(restored.activeSplitTabs == nil)
    #expect(restored.selectedTabID == second.id)
}

@Suite struct LoadErrorTests {
    func err(_ code: Int, _ domain: String = NSURLErrorDomain) -> NSError { NSError(domain: domain, code: code) }

    @Test func classifiesCommonFailures() {
        #expect(LoadError(url: nil, error: err(NSURLErrorNotConnectedToInternet)).kind == .offline)
        #expect(LoadError(url: nil, error: err(NSURLErrorCannotFindHost)).kind == .notFound)
        #expect(LoadError(url: nil, error: err(NSURLErrorTimedOut)).kind == .timedOut)
        let cert = LoadError(url: nil, error: err(NSURLErrorServerCertificateUntrusted))
        #expect(cert.kind == .insecure)
        #expect(!cert.canRetry)
    }

    @Test func cancellationsAndDownloadsAreNotErrors() {
        #expect(LoadError.isIgnorable(err(NSURLErrorCancelled)))
        #expect(LoadError.isIgnorable(err(102, "WebKitErrorDomain")))
        #expect(!LoadError.isIgnorable(err(NSURLErrorTimedOut)))
    }
}

@Suite struct SettingsCodingTests {
    @Test func olderSettingsStillLoad() throws {
        let old = #"{"searchEngine":{"duckDuckGo":{}},"remoteSuggestions":false,"archiveAfterHours":24,"blockContent":true}"#
        let s = try JSONDecoder().decode(BrowserSettings.self, from: Data(old.utf8))
        #expect(s.searchEngine == .duckDuckGo)
        #expect(s.remoteSuggestions == false)
        #expect(s.desktopSitesWhenUnfolded)
        #expect(s.sitePermissions.isEmpty)
        #expect(s.websiteProfiles.isEmpty)
        #expect(s.unloadIdlePagesAfterMinutes == 30)
        #expect(s.automaticPiPDisabledHosts.isEmpty)
    }

    @Test func roundTrips() throws {
        var s = BrowserSettings()
        s.siteDesktopOverrides["example.com"] = false
        s.sitePermissions["meet.google.com"] = ["camera": true]
        s.unloadIdlePagesAfterMinutes = 10
        s.automaticPiPDisabledHosts = ["video.example.com"]
        let back = try JSONDecoder().decode(BrowserSettings.self, from: JSONEncoder().encode(s))
        #expect(back == s)
        #expect(back.automaticPiPDisabledHosts.contains("video.example.com"))
        #expect(!back.automaticPiPDisabledHosts.contains("example.com"))
    }

    @Test @MainActor func websiteProfileMetadataSurvivesSnapshot() throws {
        let profile = try #require(WebsiteProfile(name: "  Research  "))
        #expect(profile.name == "Research")
        #expect(WebsiteProfile(name: "  ") == nil)
        var settings = BrowserSettings()
        settings.websiteProfiles = [profile]
        let tab = BrowserTab(url: nil)
        tab.websiteSessionProfileID = profile.id
        let space = Space(name: "Work", today: [tab])
        space.websiteProfileID = profile.id
        let snapshot = BrowserSnapshot(spaces: [space.record], selectedSpaceID: space.id,
                                       favorites: [], archive: [], settings: settings, saved: [])
        let restored = try JSONDecoder().decode(BrowserSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(restored.settings?.websiteProfiles == [profile])
        let record = try #require(restored.spaces.first)
        #expect(Space(record).websiteProfileID == profile.id)
        #expect(Space(record).today.first?.websiteSessionProfileID == profile.id)
    }

    @Test func websiteProfileNamesCanBeChangedWithoutChangingIdentity() throws {
        var profile = try #require(WebsiteProfile(name: "Research"))
        let id = profile.id
        let renamed = profile.rename(to: "  Personal  ")
        #expect(renamed)
        #expect(profile.id == id)
        #expect(profile.name == "Personal")
        let rejected = profile.rename(to: "   ")
        #expect(!rejected)
        #expect(profile.name == "Personal")
    }

    @Test func unknownDocumentProvidersDoNotPreventSettingsFromLoading() throws {
        let id = UUID()
        let json = """
        {"defaultNewDocumentProvider":"future-service","websiteProfiles":[{"id":"\(id.uuidString)","name":"Work","newDocumentProvider":"future-service"}]}
        """
        let settings = try JSONDecoder().decode(BrowserSettings.self, from: Data(json.utf8))
        #expect(settings.defaultNewDocumentProvider == nil)
        #expect(settings.websiteProfiles.first?.id == id)
        #expect(settings.websiteProfiles.first?.newDocumentProvider == nil)
    }

    @Test func newDocumentProvidersUseTheirCreationEndpoints() {
        #expect(NewDocumentProvider.confluence.creationURL.absoluteString == "https://confluence.new")
        #expect(NewDocumentProvider.googleDocs.creationURL.absoluteString == "https://docs.google.com/create")
        #expect(NewDocumentProvider.notion.creationURL.absoluteString == "https://www.notion.so/new")
        #expect(NewDocumentProvider.word.creationURL.absoluteString == "https://word.new")
    }

    @Test func documentProviderChoiceIsScopedToItsWebsiteProfile() throws {
        let first = try #require(WebsiteProfile(name: "Work"))
        let second = try #require(WebsiteProfile(name: "Personal"))
        var settings = BrowserSettings()
        settings.websiteProfiles = [first, second]
        let setDefault = settings.setNewDocumentProvider(.word, for: nil)
        let setFirst = settings.setNewDocumentProvider(.googleDocs, for: first.id)
        #expect(setDefault && setFirst)
        #expect(settings.newDocumentProvider(for: nil) == .word)
        #expect(settings.newDocumentProvider(for: first.id) == .googleDocs)
        #expect(settings.newDocumentProvider(for: second.id) == nil)
        let setUnknown = settings.setNewDocumentProvider(.notion, for: UUID())
        #expect(!setUnknown)
        #expect(settings.newDocumentProvider(for: nil) == .word)
        let cleared = settings.setNewDocumentProvider(nil, for: first.id)
        #expect(cleared)
        #expect(settings.newDocumentProvider(for: first.id) == nil)
    }

    @Test @MainActor func deletingAWebsiteProfileRemovesItsHistoryDirectory() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let profileID = UUID()
        let history = HistoryStore(fileURL: directory.appending(path: "history.json"))
        let profiles = ProfileHistoryStores(defaultStore: history)
        let profileHistory = profiles.store(for: profileID)
        let url = try #require(URL(string: "https://example.com/profile"))
        await profileHistory.recordVisit(url: url, title: "Profile", source: .typed)
        await profileHistory.saveNow()
        let profileDirectory = directory.appending(path: "Profiles").appending(path: profileID.uuidString)
        #expect(FileManager.default.fileExists(atPath: profileDirectory.path))

        await profiles.deleteProfile(profileID)
        #expect(!FileManager.default.fileExists(atPath: profileDirectory.path))
    }
}

@Suite struct ThumbnailStoreTests {
    @Test func keepsWantedPicturesAndDeletesTheRest() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ThumbnailStore(directory: dir)
        let kept = UUID(), gone = UUID(), removed = UUID()
        store.save(Data([1]), for: kept)
        store.save(Data([2]), for: gone)
        store.save(Data([3]), for: removed)
        store.remove(removed)

        #expect(store.loadAll(keeping: [kept, removed]) == [kept: Data([1])])
        #expect(store.loadAll(keeping: [kept, gone]) == [kept: Data([1])])
    }
}

@Suite struct SnapshotCodingTests {
    @Test func stateFromBeforeSavedSitesStillLoads() throws {
        let old = #"{"spaces":[],"favorites":[],"archive":[]}"#
        let snap = try JSONDecoder().decode(BrowserSnapshot.self, from: Data(old.utf8))
        #expect(snap.saved == nil)
        #expect(snap.profileFavorites == nil)
    }

    @Test func savedSitesRoundTrip() throws {
        let site = SavedSite(url: URL(string: "https://example.com/a")!, title: "A", savedAt: Date(timeIntervalSince1970: 1_000))
        let snap = BrowserSnapshot(spaces: [], selectedSpaceID: nil, favorites: [], archive: [], settings: nil, saved: [site])
        let back = try JSONDecoder().decode(BrowserSnapshot.self, from: JSONEncoder().encode(snap))
        #expect(back.saved == [site])
    }
    @Test func profileFavoritesRoundTripWithoutChangingLegacyDefaultField() throws {
        let defaultFavorite = Favorite(url: URL(string: "https://default.example")!, title: "Default", order: 0)
        let workID = UUID(uuidString: "A1111111-2222-4333-8444-555555555555")!
        let workFavorite = Favorite(url: URL(string: "https://work.example")!, title: "Work", order: 0)
        let profileFavorites = [FavoriteProfileKey.default: [defaultFavorite], workID.uuidString: [workFavorite]]
        let snap = BrowserSnapshot(spaces: [], selectedSpaceID: nil, favorites: [defaultFavorite], archive: [],
                                   settings: nil, saved: nil, profileFavorites: profileFavorites)
        let back = try JSONDecoder().decode(BrowserSnapshot.self, from: JSONEncoder().encode(snap))
        #expect(back.favorites == [defaultFavorite])
        #expect(back.profileFavorites == profileFavorites)
        #expect(FavoriteProfileKey.key(for: workID) == workID.uuidString)
    }
    @Test func tabsFromBeforeWindowKeysStillLoad() throws {
        let old = #"{"id":"6F1C2D4E-0000-4000-8000-000000000001","title":"A","isPinned":false,"lastActive":0}"#
        let record = try JSONDecoder().decode(TabRecord.self, from: Data(old.utf8))
        #expect(record.windowKey == nil)
    }

    @MainActor @Test func todayTabsKeepTheirWindowAndSharedTabsDont() throws {
        let window = UUID()
        let today = BrowserTab(url: URL(string: "https://example.com")!)
        today.windowKey = window
        let pinned = BrowserTab(url: URL(string: "https://example.org")!, isPinned: true)
        pinned.windowKey = window
        let decode = { (t: BrowserTab) in try JSONDecoder().decode(TabRecord.self, from: JSONEncoder().encode(t.record)) }
        #expect(BrowserTab(try decode(today)).windowKey == window)
        #expect(try decode(pinned).windowKey == nil)
    }
}

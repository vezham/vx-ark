import Foundation
import Testing
@testable import BrowserCore

private func page(_ path: String) -> TabRecord {
    TabRecord(id: UUID(), url: URL(string: "https://example.org/\(path)"), title: path, isPinned: false,
              lastActive: .now, interactionState: Data("never-send".utf8))
}

private func sample(_ id: UUID, tabs: [TabRecord] = []) -> BrowserSnapshot {
    let space = SpaceRecord(id: id, name: "Work", symbol: "circle", colorIndex: 2, pinned: [], today: tabs,
                            selectedTabID: tabs.first?.id, isSidebarOpen: true)
    return BrowserSnapshot(spaces: [space], selectedSpaceID: id, favorites: [], archive: [], settings: BrowserSettings(), saved: [])
}

@MainActor private struct Pair {
    let root = FileManager.default.temporaryDirectory.appending(path: "ark-sync-\(UUID())")
    let a: BrowserSyncCoordinator
    let b: BrowserSyncCoordinator
    let space = UUID()
    var folder: URL { root.appending(path: "shared") }

    init(_ options: BrowserSyncOptions = BrowserSyncOptions()) throws {
        a = BrowserSyncCoordinator(configurationURL: root.appending(path: "a.json"))
        b = BrowserSyncCoordinator(configurationURL: root.appending(path: "b.json"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for client in [a, b] {
            try client.selectFolder(folder)
            #expect(!client.sharesOpenTabs)
            client.setOptions(options)
        }
    }

    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

@Test func emptyFirstSyncDoesNotOverridePeerOrderOrPreventLaterClears() throws {
    let space = UUID()
    // A lost order would fall back to sorting by ID. Start with the opposite.
    let tabs = [page("first"), page("second")].sorted { $0.id.uuidString > $1.id.uuidString }
    let full = sample(space, tabs: tabs)
    let empty = sample(space)
    let options = BrowserSyncOptions()
    let order = "openOrder:\(space)"
    let initial = BrowserSyncItems.projection(full, options: options)
    let blank = BrowserSyncItems.projection(empty, options: options)
    let receiver = BrowserSyncMerge.stamp(current: blank, base: [:], deviceID: "Z", now: 101)
    #expect(receiver[order]?.value == "[]")
    for joining in [false, true] {
        let sender = BrowserSyncMerge.stamp(current: initial, base: [:], deviceID: "A", now: 100, joining: joining)
        let agreed = BrowserSyncMerge.merge([sender, receiver])
        #expect(agreed == BrowserSyncMerge.merge([receiver, sender]))
        let received = BrowserSyncItems.applyingSession(BrowserSyncMerge.live(agreed), to: empty, options: options)
        #expect(received.spaces[0].today.map(\.id) == tabs.map(\.id))

        let cleared = BrowserSyncMerge.pass(current: blank, base: agreed, peers: [sender], deviceID: "Z", now: 102)
        #expect(cleared[order]?.value == "[]")
        let updated = BrowserSyncItems.applyingSession(BrowserSyncMerge.live(cleared), to: full, options: options)
        #expect(updated.spaces[0].today.isEmpty)
    }
}

@Test @MainActor func mirrorRoundTripRestoresOrderSplitActivityAndDeletion() async throws {
    let pair = try Pair()
    defer { pair.cleanup() }
    let first = page("first"), second = page("second"), third = page("third")
    var a = sample(pair.space, tabs: [first, second, third])
    let split = BrowserSyncSplit(tabs: [third.id, first.id, second.id],
        dividers: [.init(leftCount: 1, stacked: true, fraction: 0.6), .init(leftCount: 1, stacked: false, fraction: 0.3)])
    a.syncLayouts = [pair.space: [split]]
    _ = await pair.a.synchronize(a, activeTabs: [first.id])
    var b = try #require(await pair.b.synchronize(sample(pair.space)))
    #expect(b.spaces[0].today.map(\.id) == [first.id, second.id, third.id])
    #expect(b.spaces[0].today.allSatisfy { $0.interactionState == nil && $0.windowKey == nil })
    #expect(pair.b.protectsFromArchive(first.id, now: .now))
    #expect(!pair.b.protectsFromArchive(second.id, now: .now))
    #expect(b.syncLayouts?[pair.space] == [split])
    #expect(b.spaces[0].splitPair?.tabs == split.tabs)
    b.spaces[0].today.reverse()
    b.spaces[0].today[0].title = "Return"
    _ = await pair.b.synchronize(b)
    let relaunched = BrowserSyncCoordinator(configurationURL: pair.root.appending(path: "a.json"))
    #expect(relaunched.options.today == .mirror)
    a = try #require(await relaunched.synchronize(a))
    #expect(a.spaces[0].today.map(\.title) == ["Return", "second", "first"])
    #expect(a.spaces[0].today[0].interactionState == third.interactionState)
    a.spaces[0].today.removeLast()
    _ = await relaunched.synchronize(a)
    b = try #require(await pair.b.synchronize(b))
    #expect(b.spaces[0].today.map(\.id) == [third.id, second.id])
    #expect(b.spaces[0].splitPair == nil)
    a = try #require(await relaunched.synchronize(a))
    #expect(a.spaces[0].today.count == 2)
}

@Test @MainActor func tabListOptOutAndDestinationChangesDoNotMirrorOrRepublish() async throws {
    let pair = try Pair(.init(today: .otherDevices))
    defer { pair.cleanup() }
    var secret = page("blocked")
    secret.url = URL(string: "https://user:pw@example.org/")
    let a = sample(pair.space, tabs: [page("visible"), secret])
    let b = sample(pair.space, tabs: [page("independent")])
    _ = await pair.a.synchronize(a)
    let local = try #require(await pair.b.synchronize(b))
    #expect(local.spaces[0].today.map(\.id) == b.spaces[0].today.map(\.id))
    #expect(pair.b.otherDevices.first?.spaces.first?.tabs.map(\.title) == ["visible"])
    pair.a.setOptions(.init(today: .local))
    _ = await pair.a.synchronize(a)
    _ = await pair.b.synchronize(local)
    #expect(pair.b.otherDevices.isEmpty)
    let newFolder = pair.root.appending(path: "different")
    try FileManager.default.createDirectory(at: newFolder, withIntermediateDirectories: true)
    var options = BrowserSyncOptions()
    options.history = true
    pair.a.setOptions(options)
    try pair.a.selectFolder(newFolder)
    #expect(!pair.a.options.history && pair.a.options.today == .local)
    let isolated = try #require(await pair.a.synchronize(a))
    #expect(isolated.spaces[0].today.count == 2)
}

@Test @MainActor func profileVisitsArchiveRestoreAndClearPropagateOnlyWithConsent() async throws {
    let pair = try Pair()
    defer { pair.cleanup() }
    let profile = UUID()
    let ah = ProfileHistoryStores(defaultStore: HistoryStore(fileURL: nil))
    let bh = ProfileHistoryStores(defaultStore: HistoryStore(fileURL: nil))
    var tab = page("archive")
    tab.archiveInfo = TabArchiveInfo(date: .now, automatic: false, spaceID: pair.space)
    tab.websiteSessionProfileID = profile
    let url = try #require(tab.url)
    let credentialed = URL(string: "https://who:secret@example.org/")!
    _ = await ah.store(for: profile).importVisits([url, credentialed].map {
        .init(url: $0, title: "visit", visitCount: 4, lastVisit: .now, isBookmark: false)
    })
    var a = sample(pair.space)
    a.spaces[0].websiteProfileID = profile
    a.archive = [tab]
    var b = a
    b.archive = []
    _ = await pair.a.synchronize(a, history: ah)
    b = try #require(await pair.b.synchronize(b, history: bh))
    #expect(b.archive.isEmpty)
    #expect(await bh.store(for: profile).extensionHistoryEntry(for: url) == nil)
    var options = BrowserSyncOptions()
    options.history = true
    pair.a.setOptions(options)
    pair.b.setOptions(options)
    a = try #require(await pair.a.synchronize(a, history: ah))
    b = try #require(await pair.b.synchronize(b, history: bh))
    #expect(b.archive.map(\.id) == [tab.id])
    #expect(await bh.store(for: profile).extensionHistoryEntry(for: url)?.visitCount == 4)
    #expect(await bh.store(for: nil).extensionHistoryEntry(for: url) == nil)
    #expect(await bh.store(for: profile).extensionHistoryEntry(for: credentialed) == nil)
    let removed = b.archive.popLast()
    var reopened = try #require(removed)
    reopened.archiveInfo = nil
    b.spaces[0].today = [reopened]
    _ = await bh.store(for: profile).removeVisits(at: [url])
    _ = await pair.b.synchronize(b, history: bh)
    a = try #require(await pair.a.synchronize(a, history: ah))
    #expect(a.archive.isEmpty && a.spaces[0].today.first?.id == tab.id)
    #expect(await ah.store(for: profile).extensionHistoryEntry(for: url) == nil)
    #expect(await ah.store(for: profile).extensionHistoryEntry(for: credentialed) != nil)
    let unseen = URL(string: "https://unseen.example/")!
    _ = await ah.store(for: profile).importVisits([.init(url: unseen, title: "", visitCount: 1, lastVisit: .now, isBookmark: false)])
    pair.b.historyWasCleared()
    _ = await pair.b.synchronize(b, history: bh)
    _ = await pair.a.synchronize(a, history: ah)
    #expect(await ah.store(for: profile).extensionHistoryEntry(for: unseen) == nil)
}

@Test @MainActor func offlineEditsAndInFlightChangesConverge() async throws {
    let pair = try Pair()
    defer { pair.cleanup() }
    var a = sample(pair.space, tabs: [page("a"), page("b")])
    _ = await pair.a.synchronize(a)
    var b = try #require(await pair.b.synchronize(sample(pair.space)))
    let offline = pair.root.appending(path: "offline")
    try FileManager.default.moveItem(at: pair.folder, to: offline)
    a.spaces[0].today[0].title = "Mac A"
    b.spaces[0].today[1].title = "Mac B"
    try FileManager.default.moveItem(at: offline, to: pair.folder)
    _ = await pair.a.synchronize(a)
    _ = await pair.b.synchronize(b)
    let result = try #require(await pair.a.synchronize(a))
    #expect(result.spaces[0].today.map(\.title) == ["Mac A", "Mac B"])
    var current = a
    current.spaces[0].today.removeFirst()
    let change = BrowserSyncItems.reconcileSession(result, started: a, current: current, options: .init())
    #expect(change.retry)
    #expect(change.snapshot?.spaces.first?.today.map(\.title) == ["Mac B"])
}

@Test func sessionProjectionBoundsAndPreservesLocalData() throws {
    let space = UUID()
    var local = sample(space, tabs: [page("visible")])
    var localOnly = sample(UUID(), tabs: [page("private")]).spaces[0]
    localOnly.isSyncLocalOnly = true
    local.spaces.append(localOnly)
    var secret = page("secret")
    secret.url = URL(string: "file:///Users/me/private.html")
    local.spaces[0].today.append(secret)
    var options = BrowserSyncOptions()
    options.preferences = false
    options.favorites = false
    let data = BrowserSyncItems.projection(local, options: options)
    #expect(!data.keys.contains { $0.hasPrefix("setting:") || $0.hasPrefix("favorites:") })
    #expect(!data.values.contains { $0.contains("private") || $0.contains("secret") || $0.contains("interactionState") })
    let result = BrowserSyncItems.applyingSession(data, to: local, options: options)
    #expect(result.spaces.flatMap(\.today).map(\.id) == local.spaces.flatMap(\.today).map(\.id))
    let duplicate = BrowserSyncSplit(tabs: [space, space], dividers: [.init(leftCount: 1, stacked: false, fraction: 0.5)])
    #expect(!duplicate.valid)
    let oversized = BrowserSyncSplit(tabs: (0..<7).map { _ in UUID() }, dividers: [])
    #expect(!oversized.valid)
}

@Test func concurrentCloseBeatsStaleTitleButExplicitRestoreWinsAfterRelaunch() throws {
    let a = UUID(), b = UUID()
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let folders = ["A", "B"].map { dir.appending(path: $0) }
    let fm = FileManager.default
    defer { try? fm.removeItem(at: dir) }
    for folder in folders { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
    let key = "openTab:" + UUID().uuidString
    let visit = "visit:default:example"
    func pass(_ i: Int, _ values: [String: String], _ seconds: Double) throws -> [String: String] {
        try BrowserSyncFolderTransport.synchronize(in: folders[i], scope: "browser", deviceID: i == 0 ? a : b,
                                                  current: values, now: Date(timeIntervalSince1970: seconds))
    }
    func relay(_ i: Int) throws {
        let file = BrowserSyncFolderTransport.fileURL(in: folders[i], scope: "browser", deviceID: i == 0 ? a : b)
        try Data(contentsOf: file).write(to: folders[1-i].appending(path: file.lastPathComponent))
    }
    let original = [key: "First", visit: "Old visit"]
    _ = try pass(0, original, 10)
    try relay(0)
    let joined = try pass(1, [:], 11)
    #expect(joined == original)
    // No communication between the folders. B has a faster wall clock.
    _ = try pass(0, ["space:A": "edit A"], 12)
    var later = try pass(1, [key: "stale title", visit: "stale count", "space:B": "edit B"], 100)
    try relay(1)
    let agreed = try pass(0, ["space:A": "edit A"], 13)
    try relay(0)
    later = try pass(1, later, 101)
    #expect(agreed == ["space:A": "edit A", "space:B": "edit B"])
    #expect(agreed == later)
    later[key] = "Reopened"
    _ = try pass(1, later, 102)
    try relay(1)
    #expect(try pass(0, agreed, 14) == later)
}

@Test @MainActor func legacyDeviceKeepsConsentAndCorruptInputCannotClearToday() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let fm = FileManager.default
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let file = dir.appending(path: "config.json")
    for enabled in [false, true] {
        let data = try JSONSerialization.data(withJSONObject: ["deviceID": UUID().uuidString, "shareOpenTabs": enabled])
        try data.write(to: file)
        let coordinator = BrowserSyncCoordinator(configurationURL: file)
        #expect(coordinator.options.today == (enabled ? .otherDevices : .local))
        #expect(!coordinator.options.history)
    }
    let tab = page("existing")
    let space = UUID()
    let local = sample(space, tabs: [tab])
    var invalid = BrowserSyncItems.values(from: local)
    invalid["openOrder:\(space)"] = "invalid"
    for input in [invalid, [:]] {
        let result = BrowserSyncItems.applyingSession(input, to: local, options: .init())
        #expect(result.spaces[0].today.first?.id == tab.id)
    }
}

@Test @MainActor func disabledCategoriesAndMissingHistoryStoreKeepVisitsOnDisk() async throws {
    var options = BrowserSyncOptions()
    options.history = true
    let pair = try Pair(options)
    defer { pair.cleanup() }
    let stored = pair.root.appending(path: "visits.json")
    let a = ProfileHistoryStores(defaultStore: HistoryStore(fileURL: nil))
    let b = ProfileHistoryStores(defaultStore: HistoryStore(fileURL: stored))
    let url = URL(string: "https://example.org/one")!
    _ = await a.store(for: nil).importVisits([.init(url: url, title: "One", visitCount: 2, lastVisit: .now, isBookmark: false)])
    let snap = sample(pair.space)
    _ = await pair.a.synchronize(snap, history: a)
    _ = await pair.b.synchronize(snap, history: b)
    #expect(await HistoryStore(fileURL: stored).extensionHistoryEntry(for: url)?.visitCount == 2)
    _ = await pair.b.synchronize(snap)
    _ = await pair.a.synchronize(snap, history: a)
    #expect(await a.store(for: nil).extensionHistoryEntry(for: url) != nil)
    options.history = false
    options.spaces = false
    pair.b.setOptions(options)
    #expect(pair.b.options.today == .local)
    pair.a.historyWasCleared()
    await a.clearAll(profileIDs: [])
    _ = await pair.a.synchronize(snap, history: a)
    _ = await pair.b.synchronize(snap, history: b)
    #expect(await b.store(for: nil).extensionHistoryEntry(for: url) != nil)
    #expect(pair.b.otherDevices.isEmpty)
}

@Test func oversizedSyncFileFailsWithoutOverwritingReplica() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let fm = FileManager.default
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    let device = UUID()
    let url = BrowserSyncFolderTransport.fileURL(in: folder, scope: "browser", deviceID: device)
    try Data().write(to: url)
    let length = BrowserSyncFolderTransport.maximumFileSize + 1
    let handle = try FileHandle(forWritingTo: url)
    try handle.truncate(atOffset: UInt64(length))
    try handle.close()
    #expect(throws: BrowserSyncFolderTransport.TransportError.deviceFileTooLarge) {
        try BrowserSyncFolderTransport.synchronize(in: folder, scope: "browser", deviceID: device, current: [:])
    }
    #expect(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == length)
}

@Test @MainActor func syncNowWaitsForTheQueuedSnapshotBeforeReturning() async throws {
    let pair = try Pair()
    defer { pair.cleanup() }
    let a = sample(pair.space, tabs: [page("first"), page("second")])
    let b = sample(pair.space, tabs: Array(a.spaces[0].today.reversed()))
    let history = ProfileHistoryStores(defaultStore: HistoryStore(fileURL: nil))
    // Start a request while the first pass is suspended reading its history.
    var current = a
    var second: Task<BrowserSnapshot?, Never>?
    await pair.a.syncSession(history: history, snapshot: { current }, activeTabs: {
        if second == nil {
            second = Task { @MainActor in
                current = b
                await pair.a.syncSession(history: history, snapshot: { current }, activeTabs: { [] }, apply: { _ in })
                return await pair.b.synchronize(sample(pair.space))
            }
        }
        return []
    }, apply: { _ in })
    let received = await second?.value
    #expect(received?.spaces.first?.today.map(\.title) == ["second", "first"])
}

@Test func splitSurvivesMovingAPaneBetweenTodayAndPins() throws {
    let space = UUID()
    let first = page("pin"), second = page("today")
    var remote = sample(space, tabs: [second])
    var pin = first
    pin.isPinned = true
    remote.spaces[0].pinned = [pin]
    let layout = BrowserSyncSplit(tabs: [first.id, second.id],
                                  dividers: [.init(leftCount: 1, stacked: false, fraction: 0.45)])
    remote.syncLayouts = [space: [layout]]
    let original = sample(space, tabs: [first, second])
    let options = BrowserSyncOptions()
    let incoming = BrowserSyncItems.projection(remote, options: options)
    let here = BrowserSyncItems.applyingSession(incoming, to: original, options: options)
    let newPin = try #require(here.spaces[0].pinned.first)
    #expect(here.spaces[0].today.map(\.id) == [second.id])
    #expect(here.syncLayouts?[space]?.first?.tabs == [newPin.id, second.id])
    let projected = BrowserSyncItems.projection(here, options: options)
    #expect(projected.filter { $0.key.hasPrefix("layout:") } == incoming.filter { $0.key.hasPrefix("layout:") })
    var back = original
    back.syncLayouts = [space: [layout]]
    let moved = BrowserSyncItems.applyingSession(BrowserSyncItems.projection(back, options: options), to: here, options: options)
    #expect(moved.spaces[0].pinned.isEmpty)
    #expect(moved.spaces[0].today.map(\.id) == [first.id, second.id])
    #expect(moved.syncLayouts?[space] == [layout])
}

@Test func mobilePreservesLargerMacSplitAndAdditionalGroupsAcrossSave() throws {
    let space = UUID()
    let tabs = (0..<8).map { page("tab-\($0)") }
    let row = [BrowserSyncSplit.Divider(leftCount: 1, stacked: false, fraction: 0.33),
               BrowserSyncSplit.Divider(leftCount: 1, stacked: false, fraction: 0.5)]
    let grid = BrowserSyncSplit(tabs: tabs.prefix(6).map(\.id),
                                dividers: [.init(leftCount: 3, stacked: true, fraction: 0.5)] + row + row)
    let pair = BrowserSyncSplit(tabs: tabs.suffix(2).map(\.id),
                                dividers: [.init(leftCount: 1, stacked: true, fraction: 0.4)])
    #expect(grid.valid)
    #expect(grid.mobilePair == nil)
    var mac = sample(space, tabs: tabs)
    mac.syncLayouts = [space: [grid, pair]]
    let values = BrowserSyncItems.projection(mac, options: .init())
    var mobile = BrowserSyncItems.applyingSession(values, to: sample(space), options: .init())
    let visible = try #require(mobile.spaces.first?.splitPair)
    #expect(visible.tabs == pair.tabs)
    let stored = mobile.syncLayouts ?? [:]
    mobile.captureMobileLayouts(stored, displayed: [space: visible])
    let reloaded = try JSONDecoder().decode(BrowserSnapshot.self, from: JSONEncoder().encode(mobile))
    let result = BrowserSyncItems.projection(reloaded, options: .init())
    #expect(result.filter { $0.key.hasPrefix("layout:") } == values.filter { $0.key.hasPrefix("layout:") })
}

@Test @MainActor func largeArchivePreservesOriginAndKeepsUnassignedLocal() async throws {
    let pair = try Pair()
    defer { pair.cleanup() }
    var options = BrowserSyncOptions()
    options.history = true
    pair.a.setOptions(options)
    pair.b.setOptions(options)
    var a = sample(pair.space)
    let b = a
    let count = 691
    for index in 0..<count {
        var tab = page("archived-\(index)")
        tab.archiveInfo = TabArchiveInfo(date: .now, automatic: false, spaceID: nil,
                                         origin: .littleArk, needsProfile: index < 3)
        a.archive.append(tab)
    }
    let first = try #require(await pair.a.synchronize(a))
    let second = try #require(await pair.b.synchronize(b))
    #expect(first.archive.count == count)
    #expect(second.archive.count == count - 3)
    #expect(second.archive.allSatisfy { $0.archiveInfo?.origin == .littleArk && $0.archiveInfo?.needsProfile == false })
}

@Test @MainActor func remoteTabsSurviveRepeatedReadsRelaunchAndWithdrawal() async throws {
    let pair = try Pair(.init(today: .otherDevices))
    defer { pair.cleanup() }
    let a = sample(pair.space, tabs: [page("a")])
    let b = sample(pair.space, tabs: [page("b")])
    _ = try #require(await pair.a.synchronize(a))
    _ = try #require(await pair.b.synchronize(b))
    let reader = BrowserSyncCoordinator(configurationURL: pair.root.appending(path: "b.json"))
    for client in [pair.b, reader] {
        let local = try #require(await client.synchronize(b))
        #expect(client.otherDevices.flatMap(\.spaces).flatMap(\.tabs).map(\.title) == ["a"])
        #expect(local.spaces.first?.today.map(\.title) == ["b"])
    }
    let writer = BrowserSyncCoordinator(configurationURL: pair.root.appending(path: "a.json"))
    _ = try #require(await writer.synchronize(a))
    #expect(writer.otherDevices.flatMap(\.spaces).flatMap(\.tabs).map(\.title) == ["b"])
    writer.setSharingOpenTabs(false)
    _ = try #require(await writer.synchronize(a))
    _ = try #require(await reader.synchronize(b))
    #expect(reader.otherDevices.isEmpty)
}

@Test @MainActor func movedPinKeepsLocalIdentityAndDropsOldProfileState() async throws {
    let pair = try Pair(.init(today: .otherDevices))
    defer { pair.cleanup() }
    let profile = try #require(WebsiteProfile(name: "Fixture"))
    var a = sample(pair.space)
    a.settings?.websiteProfiles = [profile]
    a.spaces[0].websiteProfileID = profile.id
    a.spaces.append(sample(UUID()).spaces[0])
    var pin = page("pin")
    pin.isPinned = true
    pin.syncPinID = UUID()
    pin.interactionState = Data([1, 2, 3])
    pin.websiteSessionProfileID = profile.id
    a.spaces[0].pinned = [pin]
    _ = try #require(await pair.a.synchronize(a))
    var b = try #require(await pair.b.synchronize(sample(pair.space)))
    let original = try #require(b.spaces.firstIndex { $0.id == pair.space })
    let destination = try #require(b.spaces.firstIndex { $0.id == a.spaces[1].id })
    var moved = try #require(b.spaces[original].pinned.first)
    b.spaces[original].pinned = []
    moved.websiteSessionProfileID = nil
    b.spaces[destination].pinned = [moved]
    _ = try #require(await pair.b.synchronize(b))
    let relaunched = BrowserSyncCoordinator(configurationURL: pair.root.appending(path: "a.json"))
    for client in [pair.a, relaunched] {
        a = try #require(await client.synchronize(a))
        #expect(a.spaces.flatMap(\.pinned).count == 1)
        let restored = try #require(a.spaces.first { $0.id == b.spaces[destination].id }?.pinned.first)
        #expect(restored.id == pin.id)
        #expect(restored.syncPinID == pin.syncPinID)
        #expect(restored.interactionState == nil)
        #expect(restored.websiteSessionProfileID == nil)
    }
}

@Test func conflictingPinMovesKeepSeparateLocalIdentities() throws {
    var local = sample(UUID())
    local.spaces.append(sample(UUID()).spaces[0])
    let shared = UUID()
    for index in local.spaces.indices {
        var pin = page("site")
        pin.isPinned = true
        pin.syncPinID = shared
        pin.interactionState = Data([UInt8(index)])
        local.spaces[index].pinned = [pin]
    }
    let values = BrowserSyncItems.values(from: local)
    let restored = BrowserSyncItems.applying(values, to: local)
    let again = BrowserSyncItems.applying(values, to: restored)
    for snapshot in [restored, again] {
        let pins = snapshot.spaces.flatMap(\.pinned)
        #expect(pins.map(\.id) == local.spaces.flatMap(\.pinned).map(\.id))
        #expect(pins.map(\.interactionState) == [Data([0]), Data([1])])
    }
}

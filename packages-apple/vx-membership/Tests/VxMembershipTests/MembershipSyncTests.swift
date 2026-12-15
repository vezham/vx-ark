import CloudKit
import Foundation
import Testing
@testable import VxMembership

@MainActor
private final class TestCloud: MembershipCloud {
    var owner: String? = "A"
    var unavailable = false
    var offline = false
    var saved: [CKRecord.ID: Membership] = [:]
    var afterRead: (() -> Void)?
    var beforeWrite: (() throws -> Void)?
    var writes = 0

    func account() async throws -> String? {
        if unavailable { throw CKError(.accountTemporarilyUnavailable) }
        return owner
    }

    func fetch(_ id: CKRecord.ID) async throws -> CKRecord? {
        guard !offline else { throw CKError(.networkUnavailable) }
        defer { afterRead?() }
        guard let card = saved[id] else { return nil }
        let record = CKRecord(recordType: Membership.recordType, recordID: id)
        try card.write(to: record)
        return record
    }

    func save(_ record: CKRecord) async throws {
        try beforeWrite?()
        #expect(record["card"] == nil)
        saved[record.recordID] = try Membership.read(record)
        writes += 1
    }
}

@MainActor
private struct Device {
    let suite = UUID().uuidString
    let cloud: TestCloud
    var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    func cleanUp() { defaults.removePersistentDomain(forName: suite) }
    func open(_ key: String = "app") -> VxMembershipStore {
        VxMembershipStore(storageKey: key, directory: nil, cloud: cloud, defaults: defaults)
    }
}

@MainActor
@Test func devicesMergeEarliestDateAndSeparateEditsWhileOffline() async throws {
    let cloud = TestCloud()
    let mac = Device(cloud: cloud), phone = Device(cloud: cloud), pad = Device(cloud: cloud)
    defer { mac.cleanUp(); phone.cleanUp(); pad.cleanUp() }
    let start = Date(timeIntervalSince1970: 1_600_000_000)
    mac.defaults.set(start, forKey: "app.issued")
    mac.defaults.set(2, forKey: "app.design")
    let first = mac.open(), second = phone.open(), third = pad.open()
    await second.syncNow()
    await first.syncNow()
    first.rename("  Sam  ")
    await first.syncNow()
    await second.syncNow()
    #expect(second.card?.name == "Sam")
    #expect(second.card?.design == 2)
    #expect(second.card?.issuedDay == Membership(issued: start).issuedDay)

    cloud.offline = true
    first.rename("Taylor")
    second.setDesign(3)
    await first.syncNow()
    await second.syncNow()
    #expect(first.status == .waiting)
    let reopened = mac.open()
    #expect(reopened.card == nil)
    await reopened.syncNow()
    #expect(reopened.card?.name == "Taylor")
    cloud.offline = false
    await second.syncNow()
    await reopened.syncNow()
    await third.syncNow()
    #expect(third.card?.name == "Taylor")
    #expect(third.card?.design == 3)
    #expect(third.card?.issuedDay == Membership(issued: start).issuedDay)
    let writes = cloud.writes
    await second.syncNow()
    #expect(second.card == third.card)
    #expect(cloud.writes == writes)
}

@MainActor
@Test func signOutAndAccountSwitchCannotCarryThePreviousCard() async throws {
    let cloud = TestCloud()
    let device = Device(cloud: cloud)
    defer { device.cleanUp() }
    device.defaults.set(Date(timeIntervalSince1970: 1_600_000_000), forKey: "app.issued")
    let store = device.open()
    await store.syncNow()
    store.rename("Alice")
    store.setDesign(2)
    await store.syncNow()
    let first = try #require(store.card)
    let firstSession = store.session
    cloud.owner = nil
    store.accountChanged()
    #expect(store.card == nil)
    await store.syncNow()
    #expect(store.status == .local)
    #expect(store.session != firstSession)
    #expect(store.card?.name == nil)
    store.rename("Guest")
    await store.syncNow()
    cloud.owner = "B"
    await store.syncNow()
    #expect(store.card?.issuedDay != first.issuedDay)
    #expect(store.card?.design == 0)
    #expect(store.card?.name == nil)
    store.rename("Bob")
    await store.syncNow()
    cloud.unavailable = true
    await store.syncNow()
    #expect(store.card == nil)
    #expect(store.status == .waiting)
    cloud.unavailable = false
    cloud.owner = "A"
    await store.syncNow()
    #expect(store.card == first)
    cloud.owner = "B"
    let relaunched = device.open()
    await relaunched.syncNow()
    #expect(relaunched.card?.name == "Bob")
    #expect(cloud.saved.count == 2)
}

@MainActor
@Test func accountChangeCancelsInFlightWorkAndKeepsPendingEditsScoped() async {
    let cloud = TestCloud()
    let device = Device(cloud: cloud)
    defer { device.cleanUp() }
    let store = device.open()
    await store.syncNow()
    cloud.afterRead = {
        cloud.afterRead = nil
        cloud.owner = "B"
        store.accountChanged()
    }
    store.rename("Private to A")
    await store.syncNow()
    #expect(store.status == .synced)
    #expect(store.card?.name == nil)
    #expect(cloud.saved.values.allSatisfy { $0.name == nil })
    cloud.owner = "A"
    await store.syncNow()
    #expect(store.card?.name == "Private to A")
}

@MainActor
@Test func editDuringUploadAndSameFieldConflictConverge() async throws {
    let cloud = TestCloud()
    let device = Device(cloud: cloud)
    defer { device.cleanUp() }
    let store = device.open()
    await store.syncNow()
    cloud.beforeWrite = {
        cloud.beforeWrite = nil
        store.setDesign(3)
    }
    store.rename("Local")
    await store.syncNow()
    let id = try #require(cloud.saved.keys.first)
    #expect(cloud.saved[id]?.name == "Local")
    #expect(cloud.saved[id]?.design == 3)
    cloud.saved[id]?.name = "Later edit"
    cloud.saved[id]?.nameChanged = Date.now.addingTimeInterval(1)
    await store.syncNow()
    #expect(store.card?.name == "Later edit")
    #expect(store.card?.design == 3)
}

@MainActor
@Test func ownerChangesDuringReadDoNotWriteToTheNewAccount() async {
    let cloud = TestCloud()
    let device = Device(cloud: cloud)
    defer { device.cleanUp() }
    let store = device.open()
    await store.syncNow()
    cloud.afterRead = {
        cloud.afterRead = nil
        cloud.owner = "B"
    }
    store.rename("Alice")
    await store.syncNow()
    #expect(store.card?.name == nil)
    #expect(cloud.saved.values.allSatisfy { $0.name == nil })
    cloud.owner = "A"
    await store.syncNow()
    #expect(store.card?.name == "Alice")
}

@MainActor
@Test func conflictRetriesFetchNewerDesignAndRetainLocalName() async throws {
    let cloud = TestCloud()
    let device = Device(cloud: cloud)
    defer { device.cleanUp() }
    let store = device.open()
    await store.syncNow()
    let id = try #require(cloud.saved.keys.first)
    cloud.beforeWrite = {
        cloud.beforeWrite = nil
        cloud.saved[id]?.design = 3
        cloud.saved[id]?.designChanged = .now
        throw CKError(.serverRecordChanged)
    }
    store.rename("Alex")
    await store.syncNow()
    #expect(store.status == .synced)
    #expect(cloud.saved[id]?.design == 3)
    #expect(cloud.saved[id]?.name == "Alex")
    #expect(cloud.saved[id] == store.card)
    let anotherApp = device.open("another-app")
    await anotherApp.syncNow()
    #expect(anotherApp.card?.name == nil)
    #expect(cloud.saved.count == 2)
}

@Test func localIssueDateIsIndependentOfTimeZone() {
    let date = Date(timeIntervalSince1970: 1_600_000_000)
    let west = Membership(issued: date, timeZone: TimeZone(secondsFromGMT: -7 * 3600)!)
    let east = Membership(issued: date.addingTimeInterval(-15 * 3600), timeZone: TimeZone(secondsFromGMT: 8 * 3600)!)
    #expect(east.issuedDay == west.issuedDay)
}

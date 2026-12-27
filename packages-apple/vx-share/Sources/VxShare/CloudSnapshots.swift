import CloudKit
import Foundation

/// Only the compact ID goes into the owner's private receipt. The key is stored in Keychain.
public struct CloudSnapshots: Sendable {
    private let container: CKContainer
    private let product: String

    public init(container: String, product: String) {
        self.container = CKContainer(identifier: container)
        self.product = product
    }

    private func fetch(_ database: CKDatabase, _ id: String) async throws -> CKRecord? {
        do { return try await database.record(for: CKRecord.ID(recordName: id)) }
        catch let error as CKError where error.code == .unknownItem { return nil }
    }

    private struct Owner {
        let receipt: CKRecord
        let keys: OwnerKeychain
        let reference: SnapshotID?
    }

    static func requireAccount(_ status: CKAccountStatus) throws {
        switch status {
        case .available: return
        case .noAccount: throw ShareError.account
        case .restricted: throw ShareError.accountRestricted
        case .couldNotDetermine, .temporarilyUnavailable: throw ShareError.accountUnavailable
        @unknown default: throw ShareError.accountUnavailable
        }
    }

    private func owner(_ object: UUID) async throws -> Owner {
        guard let scope = container.containerIdentifier else { throw ShareError.unavailable }
        let user: CKRecord.ID
        do {
            try Self.requireAccount(await container.accountStatus())
            user = try await container.userRecordID()
        } catch let error as CKError where error.code == .accountTemporarilyUnavailable {
            throw ShareError.accountUnavailable
        }
        let name = "share-\(product)-\(object.uuidString)"
        let receipt = try await fetch(container.privateCloudDatabase, name)
            ?? CKRecord(recordType: "VxShareReceipt", recordID: .init(recordName: name))
        guard receipt.recordType == "VxShareReceipt" else { throw ShareError.conflict }
        let keys = OwnerKeychain(container: scope, user: user.recordName, receipt: name)
        let value = (receipt["link"] as? String) ?? ""
        let reference = value.isEmpty ? nil : try SnapshotID(product: product, compact: value)
        return Owner(receipt: receipt, keys: keys, reference: reference)
    }

    private func save(_ record: CKRecord, in db: CKDatabase) async throws {
        let result = try await db.modifyRecords(saving: [record], deleting: [],
                                                savePolicy: .ifServerRecordUnchanged, atomically: false)
        guard let saved = result.saveResults[record.recordID] else { throw ShareError.conflict }
        _ = try saved.get()
    }

    private func snapshot(_ id: SnapshotID) async throws -> CKRecord? {
        guard let record = try await fetch(container.publicCloudDatabase, id.name) else { return nil }
        guard record.recordType == "VxSnapshot", record["payload"] is Data else { throw ShareError.invalid }
        return record
    }

    public func read(_ url: String) async throws -> Data {
        let link = try SnapshotLink(url, product: product)
        guard let bytes = try await snapshot(link.reference)?["payload"] as? Data,
              !bytes.isEmpty else { throw ShareError.unavailable }
        return try link.open(bytes)
    }

    public func find(_ object: UUID) async throws -> URL? {
        let owner = try await owner(object)
        guard let id = owner.reference,
              let bytes = try await snapshot(id)?["payload"] as? Data, !bytes.isEmpty else { return nil }
        let link = try owner.keys.load(id)
        _ = try link.open(bytes)
        return link.url
    }

    public func publish(_ data: Data, object: UUID, replacing expected: URL?) async throws -> URL {
        let owner = try await owner(object)
        let existing: CKRecord?
        if let id = owner.reference { existing = try await snapshot(id) }
        else { existing = nil }
        let payload = existing?["payload"] as? Data
        let live = payload?.isEmpty == false
        let link: SnapshotLink
        if let id = owner.reference, live || existing == nil {
            // A missing record can be a reserved first publication. Never replace its key on retry.
            link = try owner.keys.load(id)
            guard (live ? link.url : nil) == expected else { throw ShareError.conflict }
            if let payload { _ = try link.open(payload) }
        } else {
            guard expected == nil else { throw ShareError.conflict }
            link = try SnapshotLink(product: product)
        }
        let bytes = try link.seal(data)
        if owner.reference != link.reference {
            if let retired = owner.reference { try owner.keys.remove(retired) }
            try owner.keys.insert(link)
            owner.receipt["link"] = link.reference.compact
            do {
                try await save(owner.receipt, in: container.privateCloudDatabase)
            } catch let error as CKError where error.code == .serverRecordChanged {
                // Only a definite conflict proves the reservation lost. A timeout might have committed.
                try owner.keys.remove(link.reference)
                throw ShareError.conflict
            }
        }
        let record = (live ? existing : nil) ?? CKRecord(recordType: "VxSnapshot", recordID: .init(recordName: link.id))
        record["payload"] = bytes
        try await save(record, in: container.publicCloudDatabase)
        return link.url
    }

    public func revoke(_ object: UUID, expected: URL) async throws {
        let link = try SnapshotLink(expected.absoluteString, product: product)
        try await revoke(object, expectedID: link.reference.compact)
    }

    /// An owner who has lost the key can still revoke the exact snapshot identified by the receipt.
    public func revoke(_ object: UUID, expectedID: String) async throws {
        let owner = try await owner(object)
        guard let id = owner.reference, id.compact == expectedID else { throw ShareError.conflict }
        let record = try await snapshot(id)
            ?? CKRecord(recordType: "VxSnapshot", recordID: .init(recordName: id.name))
        // A tombstone prevents a stale publisher recreating a revoked record.
        record["payload"] = Data()
        try await save(record, in: container.publicCloudDatabase)
        try owner.keys.remove(id)
        owner.receipt["link"] = ""
        try await save(owner.receipt, in: container.privateCloudDatabase)
    }
}

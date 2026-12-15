import CloudKit
import Foundation

/// The user's active iCloud account, independent of any application sign-in.
@MainActor
protocol MembershipCloud {
    func account() async throws -> String?
    func fetch(_ id: CKRecord.ID) async throws -> CKRecord?
    func save(_ record: CKRecord) async throws
}

@MainActor
struct PrivateMembershipCloud: MembershipCloud {
    let container: CKContainer

    func account() async throws -> String? {
        switch try await container.accountStatus() {
        case .noAccount: return nil
        case .available: return try await container.userRecordID().recordName
        default: throw CKError(.accountTemporarilyUnavailable)
        }
    }

    func fetch(_ id: CKRecord.ID) async throws -> CKRecord? {
        do { return try await container.privateCloudDatabase.record(for: id) }
        catch let error as CKError where error.code == .unknownItem { return nil }
    }

    func save(_ record: CKRecord) async throws {
        // Saving the fetched record preserves its change tag for concurrent edits.
        _ = try await container.privateCloudDatabase.save(record)
    }
}

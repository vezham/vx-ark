import CloudKit
import CryptoKit
import Foundation

/// Exchanges timestamped folder entries through the current user's private CloudKit database.
public enum BrowserCloudBridge {
    public static var containerIdentifier: String? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "ArkCloudContainer") as? String,
              id.hasPrefix("iCloud.") else { return nil }
        return id
    }

    private static let peer = UUID(uuidString: "AB8DAC84-2B9B-4540-BE26-7BA7B8A71F15")!

    static func account(in container: String) async throws -> String {
        try await CKContainer(identifier: container).userRecordID().recordName
    }

    static func localFolder(beside configurationURL: URL, container: String, account: String) -> URL {
        let key = SHA256.hash(data: Data((container + "/" + account).utf8)).map { String(format: "%02x", $0) }.joined()
        return configurationURL.deletingLastPathComponent().appending(path: "CloudKit/" + key, directoryHint: .isDirectory)
    }

    /// Seed a new replica before the folder transport timestamps its first local values.
    static func prepareNewReplica(folder: URL, deviceID: UUID, container: String, account: String) async throws {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let ownURL = BrowserSyncFolderTransport.fileURL(in: folder, scope: "browser", deviceID: deviceID)
        guard !FileManager.default.fileExists(atPath: ownURL.path) else { return }
        guard try await self.account(in: container) == account else { throw BrowserSyncCoordinatorError.cloudAccountChanged }
        let db = CKContainer(identifier: container).privateCloudDatabase
        let records = try await fetchRecords(in: db)
        guard !records.isEmpty else { return }
        let entries = try BrowserSyncMerge.merge(records.values.map(remoteEntries)).filter(cloudEligible)
        let peerURL = BrowserSyncFolderTransport.fileURL(in: folder, scope: "browser", deviceID: peer)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try BrowserSyncFolderTransport.coordinatedWrite(try encoded(entries), to: peerURL)
    }

    private static func remoteEntries(_ record: CKRecord) throws -> [String: BrowserSyncEntry] {
        guard let asset = record["snapshot"] as? CKAsset, let url = asset.fileURL else {
            throw BrowserSyncFolderTransport.TransportError.invalidDeviceFile
        }
        return try decode(Data(contentsOf: url, options: .mappedIfSafe), owner: peer)
    }

    private static func cloudEligible(_ entry: (key: String, value: BrowserSyncEntry)) -> Bool {
        !entry.key.hasPrefix("deviceTabs:") && entry.key != "setting:searchEngine"
    }

    private static func encoded(_ entries: [String: BrowserSyncEntry]) throws -> Data {
        let file = BrowserSyncFile(deviceID: peer.uuidString.lowercased(), deviceName: "iCloud",
                                   scope: "browser", writtenAt: Date().timeIntervalSince1970, entries: entries)
        guard let data = BrowserSyncMerge.encode(file), data.count <= BrowserSyncFolderTransport.maximumFileSize else {
            throw BrowserSyncFolderTransport.TransportError.deviceFileTooLarge
        }
        return data
    }

    static func exchange(folder: URL, deviceID: UUID, container: String, account: String) async throws {
        guard try await self.account(in: container) == account else {
            throw BrowserSyncCoordinatorError.cloudAccountChanged
        }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let ownURL = BrowserSyncFolderTransport.fileURL(in: folder, scope: "browser", deviceID: deviceID)
        let local = try decode(BrowserSyncFolderTransport.coordinatedRead(ownURL), owner: deviceID)
        let database = CKContainer(identifier: container).privateCloudDatabase
        var records = try await fetchRecords(in: database)
        // The original snapshot remains readable, including changes from a 1.0.6 peer.
        var candidates = local
        if let legacy = records.removeValue(forKey: legacyID) {
            candidates = try BrowserSyncMerge.merge([local, remoteEntries(legacy)])
        }
        let buckets = Dictionary(grouping: candidates.filter(cloudEligible), by: { shardID(for: $0.key) })
        var combined: [String: BrowserSyncEntry] = [:]
        for id in shardIDs where buckets[id] != nil || records[id] != nil {
            let localPart = Dictionary(uniqueKeysWithValues: (buckets[id] ?? []).map { ($0.key, $0.value) })
            do {
                let merged = try await saveShard(id, record: records[id], local: localPart, database: database)
                combined.merge(merged) { old, new in BrowserSyncMerge.wins(new, over: old) ? new : old }
            } catch { throw RecordFailure(id: id, reason: error.localizedDescription) }
        }
        let peerURL = BrowserSyncFolderTransport.fileURL(in: folder, scope: "browser", deviceID: peer)
        try BrowserSyncFolderTransport.coordinatedWrite(try encoded(combined), to: peerURL)
    }

    private static let legacyID = CKRecord.ID(recordName: "ark-browser-v1")
    private static let shardIDs = (0..<16).map { CKRecord.ID(recordName: "ark-browser-v2-" + String($0, radix: 16)) }

    private static func shardID(for key: String) -> CKRecord.ID {
        let bucket = SHA256.hash(data: Data(key.utf8)).withUnsafeBytes { Int($0[0] >> 4) }
        return shardIDs[bucket]
    }

    private struct RecordFailure: LocalizedError {
        let id: CKRecord.ID
        let reason: String
        var errorDescription: String? { "iCloud record " + id.recordName + ": " + reason }
    }

    private static func fetchRecords(in db: CKDatabase) async throws -> [CKRecord.ID: CKRecord] {
        let results = try await db.records(for: [legacyID] + shardIDs)
        var found: [CKRecord.ID: CKRecord] = [:]
        for id in [legacyID] + shardIDs {
            guard let result = results[id] else { throw RecordFailure(id: id, reason: "Missing server response") }
            do { found[id] = try result.get() }
            catch let error as CKError where error.code == .unknownItem { continue }
            catch { throw RecordFailure(id: id, reason: error.localizedDescription) }
        }
        return found
    }

    private static func saveShard(_ id: CKRecord.ID, record initial: CKRecord?, local: [String: BrowserSyncEntry],
                                  database: CKDatabase) async throws -> [String: BrowserSyncEntry] {
        var record = initial ?? CKRecord(recordType: "ArkBrowserSnapshot", recordID: id)
        for attempt in 0..<3 {
            let remote = record.recordChangeTag == nil ? [:] : try remoteEntries(record)
            let merged = BrowserSyncMerge.merge([local, remote]).filter(cloudEligible)
            if merged == remote { return merged }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try encoded(merged).write(to: file, options: .atomic)
            defer { try? FileManager.default.removeItem(at: file) }
            record["snapshot"] = CKAsset(fileURL: file)
            do {
                let saved = try await database.modifyRecords(saving: [record], deleting: [],
                                                             savePolicy: .ifServerRecordUnchanged)
                guard let result = saved.saveResults[id] else { throw URLError(.badServerResponse) }
                _ = try result.get()
                return merged
            } catch let error as CKError where error.code == .serverRecordChanged && attempt < 2 {
                record = try await database.record(for: id)
            }
        }
        throw URLError(.cannotWriteToFile)
    }

    private static func decode(_ data: Data, owner: UUID) throws -> [String: BrowserSyncEntry] {
        guard data.count <= BrowserSyncFolderTransport.maximumFileSize,
              let file = BrowserSyncMerge.decode(data, scope: "browser"), UUID(uuidString: file.deviceID) == owner else {
            throw BrowserSyncFolderTransport.TransportError.invalidDeviceFile
        }
        return file.entries
    }
}

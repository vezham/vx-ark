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
        let record: CKRecord
        do { record = try await db.record(for: CKRecord.ID(recordName: "ark-browser-v1")) }
        catch let error as CKError where error.code == .unknownItem { return }
        let entries = try remoteEntries(record).filter(cloudEligible)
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
        let id = CKRecord.ID(recordName: "ark-browser-v1")

        for attempt in 0..<3 {
            let record: CKRecord
            do {
                record = try await database.record(for: id)
            } catch let error as CKError where error.code == .unknownItem {
                record = CKRecord(recordType: "ArkBrowserSnapshot", recordID: id)
            }
            let remote = record.recordChangeTag == nil ? [:] : try remoteEntries(record)
            // Today tabs have separate folder-scoped sharing consent. Search engine settings may contain an API key.
            let entries = BrowserSyncMerge.merge([local, remote]).filter(cloudEligible)
            let data = try encoded(entries)
            if entries != remote || record.recordChangeTag == nil {
                let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try data.write(to: temp, options: .atomic)
                defer { try? FileManager.default.removeItem(at: temp) }
                record["snapshot"] = CKAsset(fileURL: temp)
                do {
                    let saved = try await database.modifyRecords(saving: [record], deleting: [],
                                                                 savePolicy: .ifServerRecordUnchanged)
                    guard let result = saved.saveResults[id] else { throw URLError(.badServerResponse) }
                    _ = try result.get()
                } catch let error as CKError where error.code == .serverRecordChanged && attempt < 2 {
                    continue
                }
            }
            let peerURL = BrowserSyncFolderTransport.fileURL(in: folder, scope: "browser", deviceID: peer)
            try BrowserSyncFolderTransport.coordinatedWrite(data, to: peerURL)
            return
        }
    }

    private static func decode(_ data: Data, owner: UUID) throws -> [String: BrowserSyncEntry] {
        guard data.count <= BrowserSyncFolderTransport.maximumFileSize,
              let file = BrowserSyncMerge.decode(data, scope: "browser"), UUID(uuidString: file.deviceID) == owner else {
            throw BrowserSyncFolderTransport.TransportError.invalidDeviceFile
        }
        return file.entries
    }
}

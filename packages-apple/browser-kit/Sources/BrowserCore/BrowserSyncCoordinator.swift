import Foundation
import Observation

/// Local device configuration and shared-folder sync status for Ark.
@MainActor @Observable
public final class BrowserSyncCoordinator {
    private struct Configuration: Codable {
        var deviceID: UUID
        var cloudGeneration: String?
        var pendingEraseGeneration: String?
        var cloudAccount: String?
        var folderBookmark: Data?
        var folderName: String?
        var lastSyncedAt: Date?
        var shareOpenTabs: Bool?
        var deviceTabsPublishedAt: Date?
        var withdrawDeviceTabs: Bool?
    }

    public enum State: Equatable {
        case off
        case ready
        case syncing
        case synced(Date)
        case failed(String)
    }

    public private(set) var state: State
    public private(set) var folderName: String?
    public private(set) var lastSyncedAt: Date?
    public private(set) var otherDevices: [BrowserSyncRemoteDevice] = []

    @ObservationIgnored private let configurationURL: URL?
    @ObservationIgnored private var configuration: Configuration
    @ObservationIgnored private let worker = BrowserSyncFolderWorker()
    @ObservationIgnored private var lastDeviceTabsContent: String?
    @ObservationIgnored private var configurationGeneration = 0

    public private(set) var usesCloud: Bool
    public private(set) var connectingCloud = false
    public var isConfigured: Bool { configuration.folderBookmark != nil || usesCloud }
    public var sharesOpenTabs: Bool { configuration.shareOpenTabs ?? false }

    public init(configurationURL: URL?) {
        self.configurationURL = configurationURL
        if let configurationURL, let data = try? Data(contentsOf: configurationURL),
           let saved = try? JSONDecoder().decode(Configuration.self, from: data) {
            configuration = saved
        } else {
            configuration = Configuration(deviceID: UUID(), folderBookmark: nil, folderName: nil,
                                          lastSyncedAt: nil, shareOpenTabs: false, deviceTabsPublishedAt: nil,
                                          withdrawDeviceTabs: false)
        }
        folderName = configuration.folderName
        lastSyncedAt = configuration.lastSyncedAt
        let cloudConfigured = configuration.cloudAccount != nil
        usesCloud = cloudConfigured
        state = configuration.pendingEraseGeneration != nil ? .failed("Retry deleting Ark’s iCloud data to finish erasure.")
            : (configuration.folderBookmark == nil && !cloudConfigured ? .off : .ready)
    }

    /// Remembers access to the folder the user selected in Ark's file picker.
    public func selectFolder(_ url: URL) throws {
        guard url.isFileURL,
              try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw BrowserSyncCoordinatorError.notAFolder
        }
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try Self.makeBookmark(for: url)
        configurationGeneration &+= 1
        configuration.cloudAccount = nil
        configuration.pendingEraseGeneration = nil
        configuration.cloudGeneration = nil
        usesCloud = false
        configuration.folderBookmark = bookmark
        configuration.folderName = url.lastPathComponent
        configuration.lastSyncedAt = nil
        // Tab sharing consent is scoped to the selected sync folder. Selecting
        // a destination must never carry open-page sharing into a new folder.
        configuration.shareOpenTabs = false
        configuration.deviceTabsPublishedAt = nil
        configuration.withdrawDeviceTabs = false
        lastDeviceTabsContent = nil
        folderName = configuration.folderName
        lastSyncedAt = nil
        otherDevices = []
        state = .ready
        try persistConfiguration()
    }

    public func disconnect() {
        configurationGeneration &+= 1
        configuration.cloudAccount = nil
        configuration.cloudGeneration = nil
        configuration.pendingEraseGeneration = nil
        configuration.shareOpenTabs = false
        configuration.deviceTabsPublishedAt = nil
        configuration.withdrawDeviceTabs = false
        lastDeviceTabsContent = nil
        usesCloud = false
        configuration.folderBookmark = nil
        configuration.folderName = nil
        configuration.lastSyncedAt = nil
        folderName = nil
        lastSyncedAt = nil
        state = .off
        otherDevices = []
        try? persistConfiguration()
    }

    /// Open-page URLs and titles are private by default and only shared after an explicit opt-in.
    public func setSharingOpenTabs(_ enabled: Bool) {
        guard sharesOpenTabs != enabled else { return }
        configurationGeneration &+= 1
        // An in-flight sync may publish after consent changes. Queue a
        // withdrawal even if its result is intentionally discarded below.
        let hasPublishedTabs = configuration.deviceTabsPublishedAt != nil || lastDeviceTabsContent != nil
            || (state == .syncing && sharesOpenTabs)
        configuration.shareOpenTabs = enabled
        configuration.deviceTabsPublishedAt = nil
        configuration.withdrawDeviceTabs = !enabled && hasPublishedTabs
        lastDeviceTabsContent = nil
        if state == .syncing { state = .ready }
        try? persistConfiguration()
    }

    /// Merges this snapshot with the selected folder without blocking the UI
    /// actor. The caller decides how to apply the returned snapshot to live tabs.
    public func synchronize(_ snapshot: BrowserSnapshot) async -> BrowserSnapshot? {
        guard isConfigured, !connectingCloud, configuration.pendingEraseGeneration == nil else { return nil }
        let bookmark = configuration.folderBookmark
        let cloudGeneration = configuration.cloudGeneration
        let account = configuration.cloudAccount
        let container = BrowserCloudBridge.containerIdentifier
        let localFolder: URL?
        if bookmark == nil {
            guard let account, let container, let configurationURL else {
                state = .failed("This build has no configured iCloud container.")
                return nil
            }
            localFolder = BrowserCloudBridge.localFolder(beside: configurationURL, container: container, account: account, generation: cloudGeneration)
        } else { localFolder = nil }
        let generation = configurationGeneration
        state = .syncing
        let deviceID = configuration.deviceID
        let deviceName = ProcessInfo.processInfo.hostName
        let shouldPublishDeviceTabs = sharesOpenTabs || configuration.withdrawDeviceTabs == true
        let content: String?
        if shouldPublishDeviceTabs {
            guard let value = BrowserSyncItems.deviceTabsValue(
                from: snapshot, deviceID: deviceID, deviceName: deviceName,
                sharing: sharesOpenTabs, updatedAt: .distantPast
            ) else {
                state = .failed("Couldn’t prepare this device’s tab list.")
                return nil
            }
            content = value
        } else {
            content = nil
        }
        let now = Date()
        let heartbeatDue = configuration.deviceTabsPublishedAt.map { now.timeIntervalSince($0) >= 15 * 60 } ?? true
        let refreshDeviceTabs = shouldPublishDeviceTabs && (content != lastDeviceTabsContent || heartbeatDue)
        let publishedAt = refreshDeviceTabs ? now : (configuration.deviceTabsPublishedAt ?? now)
        let deviceTabsValue: String?
        if shouldPublishDeviceTabs {
            guard let value = BrowserSyncItems.deviceTabsValue(
                from: snapshot, deviceID: deviceID, deviceName: deviceName,
                sharing: sharesOpenTabs, updatedAt: publishedAt
            ) else {
                state = .failed("Couldn’t prepare this device’s tab list.")
                return nil
            }
            deviceTabsValue = value
        } else {
            deviceTabsValue = nil
        }
        do {
            let cloudFolder = account == nil ? nil : try bookmark.map { try Self.resolveBookmark($0).url } ?? localFolder
            if let account, let container, let cloudFolder {
                try await BrowserCloudBridge.prepareNewReplica(folder: cloudFolder, deviceID: deviceID, container: container, account: account, generation: cloudGeneration)
                guard generation == configurationGeneration else { return nil }
            }
            var result = try await worker.synchronize(snapshot, bookmark: bookmark, localFolder: localFolder, deviceID: deviceID,
                                                      deviceName: deviceName, deviceTabsValue: deviceTabsValue)
            // A folder or privacy change made while I/O was in flight wins over
            // the old result, including its bookmark and remote snapshot.
            guard generation == configurationGeneration else { return nil }
            var cloudFailure: String?
            if let account, let container, let cloudFolder {
                do {
                    try await BrowserCloudBridge.exchange(folder: cloudFolder, deviceID: deviceID, container: container, account: account, generation: cloudGeneration)
                    guard generation == configurationGeneration else { return nil }
                    result = try await worker.synchronize(result.snapshot, bookmark: bookmark, localFolder: localFolder,
                                                          deviceID: deviceID, deviceName: deviceName, deviceTabsValue: deviceTabsValue)
                } catch BrowserSyncCoordinatorError.cloudErased {
                    throw BrowserSyncCoordinatorError.cloudErased
                } catch {
                    cloudFailure = error.localizedDescription
                }
                guard generation == configurationGeneration else { return nil }
            } else if account != nil {
                cloudFailure = "This build has no configured iCloud container."
            }
            if let renewed = result.renewedBookmark { configuration.folderBookmark = renewed }
            if sharesOpenTabs {
                if refreshDeviceTabs { configuration.deviceTabsPublishedAt = now }
                lastDeviceTabsContent = content
            } else if configuration.withdrawDeviceTabs == true {
                configuration.deviceTabsPublishedAt = nil
                configuration.withdrawDeviceTabs = false
                lastDeviceTabsContent = nil
            }
            if cloudFailure == nil { configuration.lastSyncedAt = .now }
            otherDevices = result.otherDevices
            lastSyncedAt = configuration.lastSyncedAt
            state = cloudFailure.map(State.failed) ?? .synced(configuration.lastSyncedAt ?? .now)
            try persistConfiguration()
            return result.snapshot
        } catch {
            guard generation == configurationGeneration else { return nil }
            if case BrowserSyncCoordinatorError.cloudErased = error { await setCloudEnabled(false) }
            state = .failed(error.localizedDescription)
            return nil
        }
    }

    /// Consent belongs to the selected folder and Apple account. Changing the folder clears it.
    public func setCloudEnabled(_ enabled: Bool) async {
        guard !connectingCloud else { return }
        if !enabled {
            if configuration.folderBookmark == nil { disconnect(); return }
            configurationGeneration &+= 1
            configuration.cloudAccount = nil
            configuration.cloudGeneration = nil
            configuration.pendingEraseGeneration = nil
            usesCloud = false
            state = .ready
            do { try persistConfiguration() } catch { state = .failed(error.localizedDescription) }
            return
        }
        guard let container = BrowserCloudBridge.containerIdentifier, configurationURL != nil else { return }
        let generation = configurationGeneration
        connectingCloud = true
        defer { connectingCloud = false }
        do {
            let account = try await BrowserCloudBridge.account(in: container)
            let remote = try await BrowserCloudBridge.connectionState(container: container, account: account)
            guard generation == configurationGeneration else { return }
            configuration.cloudGeneration = remote.generation
            configuration.pendingEraseGeneration = remote.pendingErase
            configuration.cloudAccount = account
            configurationGeneration &+= 1
            do { try persistConfiguration() } catch { configuration.cloudAccount = nil; throw error }
            usesCloud = true
            state = remote.pendingErase == nil ? .ready : .failed("Retry deleting Ark’s iCloud data to finish erasure.")
        } catch { if generation == configurationGeneration || !usesCloud { state = .failed(error.localizedDescription) } }
    }

    /// Keep the operation ID across failures or relaunches so partially erased shards can be retried.
    public func eraseCloudData() async {
        guard !connectingCloud, let account = configuration.cloudAccount,
              let container = BrowserCloudBridge.containerIdentifier else { return }
        let marker = configuration.pendingEraseGeneration ?? BrowserCloudBridge.nextGeneration(after: configuration.cloudGeneration)
        configuration.pendingEraseGeneration = marker
        configurationGeneration &+= 1
        let generation = configurationGeneration
        connectingCloud = true
        defer { connectingCloud = false }
        do {
            try persistConfiguration()
            try await BrowserCloudBridge.erase(container: container, account: account,
                                               from: configuration.cloudGeneration, to: marker)
            guard generation == configurationGeneration else { return }
            let retryConfiguration = configuration
            configuration.cloudGeneration = nil
            configuration.pendingEraseGeneration = nil
            configuration.cloudAccount = nil
            if configuration.folderBookmark == nil { configuration.lastSyncedAt = nil }
            do { try persistConfiguration() } catch { configuration = retryConfiguration; throw error }
            lastSyncedAt = configuration.lastSyncedAt
            usesCloud = false
            state = configuration.folderBookmark == nil ? .off : .ready
        } catch {
            if generation == configurationGeneration { state = .failed(error.localizedDescription) }
        }
    }

    private func persistConfiguration() throws {
        guard let configurationURL else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(configuration)
        try FileManager.default.createDirectory(
            at: configurationURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try data.write(to: configurationURL, options: .atomic)
    }

    nonisolated fileprivate static func makeBookmark(for url: URL) throws -> Data {
        #if os(macOS)
        try url.bookmarkData(options: .withSecurityScope)
        #else
        try url.bookmarkData(options: .minimalBookmark)
        #endif
    }

    nonisolated static func resolveBookmark(_ data: Data) throws -> (url: URL, isStale: Bool) {
        var isStale = false
        #if os(macOS)
        let url = try URL(resolvingBookmarkData: data, options: .withSecurityScope,
                          relativeTo: nil, bookmarkDataIsStale: &isStale)
        #else
        let url = try URL(resolvingBookmarkData: data, options: [],
                          relativeTo: nil, bookmarkDataIsStale: &isStale)
        #endif
        return (url, isStale)
    }
}

public struct BrowserSyncRemoteTab: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let url: URL
}

public struct BrowserSyncRemoteSpace: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let tabs: [BrowserSyncRemoteTab]
}

public struct BrowserSyncRemoteDevice: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let updatedAt: Date
    public let spaces: [BrowserSyncRemoteSpace]
}

public enum BrowserSyncCoordinatorError: Error {
    case notAFolder, cloudAccountChanged, cloudErased
}

extension BrowserSyncCoordinatorError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notAFolder: "Choose a shared folder."
        case .cloudErased: "Ark’s iCloud data was erased or an erase is in progress. Reconnect after erasure finishes to share local data again."
        case .cloudAccountChanged: "The iCloud account has changed. Disconnect iCloud sync before connecting a different account."
        }
    }
}

private actor BrowserSyncFolderWorker {
    struct Result: Sendable {
        let snapshot: BrowserSnapshot
        let renewedBookmark: Data?
        let otherDevices: [BrowserSyncRemoteDevice]
    }

    func synchronize(_ snapshot: BrowserSnapshot, bookmark: Data?, localFolder: URL?, deviceID: UUID,
                     deviceName: String, deviceTabsValue: String?) throws -> Result {
        let resolved = try bookmark.map(BrowserSyncCoordinator.resolveBookmark)
        guard let folder = resolved?.url ?? localFolder else { throw BrowserSyncCoordinatorError.notAFolder }
        if resolved == nil { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let started = folder.startAccessingSecurityScopedResource()
        defer { if started { folder.stopAccessingSecurityScopedResource() } }

        var localValues = BrowserSyncItems.values(from: snapshot)
        if let deviceTabsValue {
            localValues["deviceTabs:\(deviceID.uuidString.lowercased())"] = deviceTabsValue
        }
        let ownDeviceTabsKey = "deviceTabs:\(deviceID.uuidString.lowercased())"
        let merged = try BrowserSyncFolderTransport.synchronize(
            in: folder,
            scope: "browser",
            deviceID: deviceID,
            deviceName: deviceName,
            current: localValues,
            protectedPrefixes: ["space:", "deviceTabs:"],
            understands: { key, value in
                // Each device owns one tab-index key; missing peer keys are not local deletions.
                if key.hasPrefix("deviceTabs:"), key != ownDeviceTabsKey { return false }
                return BrowserSyncItems.understands(key: key, value: value)
            }
        )
        let renewed = resolved?.isStale == true ? try BrowserSyncCoordinator.makeBookmark(for: folder) : nil
        return Result(snapshot: BrowserSyncItems.applying(merged, to: snapshot), renewedBookmark: renewed,
                      otherDevices: BrowserSyncItems.otherDevices(in: merged, excluding: deviceID))
    }
}

import CloudKit
import Combine
import CryptoKit
import Foundation

/// Share one store between the windows of an app. Pass nil for a local-only build.
@MainActor
public final class VxMembershipStore: ObservableObject {
    enum Status { case checking, local, syncing, synced, waiting }
    @Published private(set) var card: Membership?
    @Published private(set) var status: Status = .checking
    @Published private(set) var session = UUID()
    private let defaults: UserDefaults
    private let key: String
    private let directory: URL?
    private let cloud: (any MembershipCloud)?
    private var cacheKey: String?
    private var observation: AnyCancellable?
    private var worker: Task<Void, Never>?
    private var requested = false

    public convenience init(storageKey: String, installationDirectory: URL? = nil,
                            cloudContainer: String? = nil) {
        let cloud = cloudContainer.map { PrivateMembershipCloud(container: CKContainer(identifier: $0)) }
        self.init(storageKey: storageKey, directory: installationDirectory, cloud: cloud, defaults: .standard)
    }

    init(storageKey: String, directory: URL?, cloud: (any MembershipCloud)?, defaults: UserDefaults) {
        self.key = storageKey
        self.directory = directory
        self.defaults = defaults
        self.cloud = cloud
        if cloud == nil {
            select(nil)
        } else {
            observation = NotificationCenter.default.publisher(for: .CKAccountChanged)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.accountChanged() }
        }
    }

    /// Trigger on activation, even if the host app has its own, disabled sync service.
    public func refresh() {
        guard cloud != nil else { return }
        requested = true
        guard worker == nil else { return }
        worker = Task {
            while requested && !Task.isCancelled {
                requested = false
                await synchronize()
            }
            if !Task.isCancelled { worker = nil }
        }
    }

    func syncNow() async {
        refresh()
        while let worker { await worker.value }
    }

    func accountChanged() {
        // Never render or edit a cached card until its owner has been identified.
        worker?.cancel()
        worker = nil
        cacheKey = nil
        card = nil
        session = UUID()
        status = .checking
        refresh()
    }

    func rename(_ value: String) {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var updated = card, !name.isEmpty, name != updated.name else { return }
        updated.name = String(name.prefix(64))
        updated.nameChanged = .now
        persist(updated)
        refresh()
    }

    func setDesign(_ value: Int) {
        guard var updated = card, value != updated.design else { return }
        updated.design = value
        updated.designChanged = .now
        persist(updated)
        refresh()
    }

    private func persist(_ value: Membership) {
        guard let cacheKey else { return }
        defaults.set(try? JSONEncoder().encode(value), forKey: cacheKey)
        card = value
    }

    private func select(_ id: CKRecord.ID?) {
        let next = key + "." + (id?.recordName ?? "local")
        if id == nil { status = .local }
        guard next != cacheKey else { return }
        session = UUID()
        cacheKey = next
        if let data = defaults.data(forKey: next), let saved = try? JSONDecoder().decode(Membership.self, from: data) {
            card = saved
            return
        }
        // Only the first account on this installation may inherit the old local
        // design and date. Never transfer a signed-out display name to an account.
        let first = !defaults.bool(forKey: key + ".bound")
        var value = Membership(issued: .now)
        if first {
            let created = try? directory?.resourceValues(forKeys: [.creationDateKey]).creationDate
            let issued = defaults.object(forKey: key + ".issued") as? Date ?? created ?? .now
            value = Membership(issued: min(issued, .now), design: defaults.integer(forKey: key + ".design"))
            if value.design != 0 { value.designChanged = value.issuedDay }
        }
        if id != nil { defaults.set(true, forKey: key + ".bound") }
        persist(value)
    }

    private func synchronize() async {
        guard let cloud else { return }
        do {
            let account = try await cloud.account()
            try Task.checkCancellation()
            guard let account else { select(nil); return }
            let digest = SHA256.hash(data: Data("\(key)/\(account)".utf8))
            let id = CKRecord.ID(recordName: "membership-v1-" + digest.map { String(format: "%02x", $0) }.joined())
            select(id)
            status = .syncing
            for attempt in 0..<3 {
                let record = try await cloud.fetch(id)
                guard try await stillCurrent(account, cloud) else { return }
                guard let local = card else { return }
                let remote = try record.map(Membership.read)
                let merged = remote.map { local.merged(with: $0) } ?? local
                if merged != local { persist(merged) }
                if remote != merged {
                    let target = record ?? CKRecord(recordType: Membership.recordType, recordID: id)
                    try merged.write(to: target)
                    do { try await cloud.save(target) }
                    catch let error as CKError where error.code == .serverRecordChanged && attempt < 2 {
                        try Task.checkCancellation()
                        continue
                    }
                    guard try await stillCurrent(account, cloud) else { return }
                }
                if !requested { status = .synced }
                return
            }
        } catch {
            guard !Task.isCancelled else { return }
            if let error = error as? CKError,
               error.code == .notAuthenticated || error.code == .accountTemporarilyUnavailable {
                cacheKey = nil
                card = nil
                session = UUID()
            }
            status = .waiting
        }
    }

    private func stillCurrent(_ expected: String, _ cloud: any MembershipCloud) async throws -> Bool {
        try Task.checkCancellation()
        let current = try await cloud.account()
        try Task.checkCancellation()
        guard current == expected else { accountChanged(); return false }
        return true
    }
}

import VxCommands
import CryptoKit
import Foundation
import Suggest

/// Visit history with incremental frecency. Persists to a JSON file in Application Support.
///
/// v0 keeps everything in memory, which is fine up to tens of thousands of URLs. When that stops
/// being true, swap the storage for GRDB + FTS5 behind the same `HistoryIndex` API (see the plan).
public actor HistoryStore: HistoryIndex {
    struct Record: Codable {
        var url: URL
        var title: String
        var frecency: Double
        var lastUpdate: Date
        var visitCount: Int
        var isBookmark: Bool
    }

    private var records: [String: Record] = [:]
    fileprivate nonisolated let fileURL: URL?
    private let frecency = Frecency()
    private var saveTask: Task<Void, Never>?
    private var needsSave = false

    /// - Parameter fileURL: nil keeps history in memory only (private mode, previews).
    public init(fileURL: URL?) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: Record].self, from: data) {
            // Older history keys intentionally merged hosts and ports. Re-key the surviving
            // records by their saved URLs so future visits remain distinct.
            for record in decoded.values {
                let key = Self.historyKey(for: record.url)
                if let existing = records[key], existing.lastUpdate >= record.lastUpdate { continue }
                records[key] = record
            }
        }
    }

    public static func defaultFileURL() -> URL {
        let dir = AppFolders.support.appending(path: "Browser", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "history.json")
    }

    // MARK: Writing

    fileprivate nonisolated static func historyKey(for url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        parts.fragment = nil
        return parts.string ?? url.absoluteString
    }

    // Imported counters can already be at Int.max. Keep updating recency and
    // titles even when no more visits can be counted.
    private static func combinedVisitCount(_ first: Int, _ second: Int) -> Int {
        let count = max(0, first)
        return count + min(Int.max - count, max(0, second))
    }

    public func recordVisit(url: URL, title: String, source: Frecency.VisitSource, at now: Date = .now) {
        guard let scheme = url.scheme, scheme == "http" || scheme == "https" else { return }
        let key = Self.historyKey(for: url)
        var r = records[key] ?? Record(url: url, title: title, frecency: 0, lastUpdate: now,
                                       visitCount: 0, isBookmark: false)
        r.frecency = frecency.adding(source, to: r.frecency, lastUpdate: r.lastUpdate, now: now)
        r.lastUpdate = now
        r.visitCount = Self.combinedVisitCount(r.visitCount, 1)
        r.url = url
        if !title.isEmpty { r.title = title }
        records[key] = r
        scheduleSave()
    }

    public func updateTitle(url: URL, title: String) {
        let key = Self.historyKey(for: url)
        guard !title.isEmpty, records[key] != nil else { return }
        records[key]?.title = title
        scheduleSave()
    }

    public func setBookmarked(_ url: URL, _ value: Bool) {
        let key = Self.historyKey(for: url)
        if records[key] == nil {
            records[key] = Record(url: url, title: "", frecency: 0, lastUpdate: .now, visitCount: 0, isBookmark: value)
        } else {
            records[key]?.isBookmark = value
        }
        scheduleSave()
    }

    /// A page from another browser's history or bookmarks, for `importVisits`.
    public struct ImportedVisit: Sendable {
        public var url: URL
        public var title: String
        public var visitCount: Int
        public var lastVisit: Date
        public var isBookmark: Bool
        public init(url: URL, title: String, visitCount: Int, lastVisit: Date, isBookmark: Bool) {
            self.url = url
            self.title = title
            self.visitCount = visitCount
            self.lastVisit = lastVisit
            self.isBookmark = isBookmark
        }
    }

    /// Brings in another browser's history and bookmarks. An imported page starts with a damped
    /// score from its visit count, dated to its last visit, so it suggests well without crowding
    /// out what's visited here. Returns how many pages were new.
    @discardableResult
    public func importVisits(_ items: [ImportedVisit]) -> Int {
        var added = 0
        for item in items {
            guard let scheme = item.url.scheme, scheme == "http" || scheme == "https" else { continue }
            let key = Self.historyKey(for: item.url)
            let count = max(0, item.visitCount)
            let score = (item.isBookmark ? 1.6 : 0) + min(Double(count), 30) * 0.6
            if var r = records[key] {
                r.frecency += frecency.decayed(score, from: item.lastVisit, to: r.lastUpdate)
                r.visitCount = Self.combinedVisitCount(r.visitCount, count)
                r.isBookmark = r.isBookmark || item.isBookmark
                if r.title.isEmpty { r.title = item.title }
                records[key] = r
            } else {
                records[key] = Record(url: item.url, title: item.title, frecency: score, lastUpdate: item.lastVisit,
                                      visitCount: count, isBookmark: item.isBookmark)
                added += 1
            }
        }
        scheduleSave()
        return added
    }

    /// A file history entry is a local Finder reference. Recheck on reveal
    /// because the file may have moved or become a symlink since import.
    public nonisolated static func localHistoryFile(_ url: URL) -> URL? {
        guard url.isFileURL, url.baseURL == nil, (url.host() ?? "").isEmpty,
              url.user == nil, url.password == nil, url.port == nil, url.query() == nil else { return nil }
        let path = url.path(percentEncoded: false)
        guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.utf8.contains(0) else { return nil }
        let file = URL(fileURLWithPath: path, isDirectory: false)
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isReadableKey, .volumeIsLocalKey]),
              info.isRegularFile == true, info.isSymbolicLink != true,
              info.isReadable == true, info.volumeIsLocal == true else { return nil }
        return file
    }

    public enum SkipReason: CaseIterable, Hashable, Sendable {
        case extensionBlock, extensionPage, inlineImage, temporaryLink, localFile, noVisits, unsupportedURL

        fileprivate init(rejectedURL url: URL) {
            switch url.scheme?.lowercased() {
            case "chrome-extension":
                self = url.path() == "/strictblock.html" ? .extensionBlock : .extensionPage
            case "data" where url.absoluteString.range(of: "data:image/", options: [.anchored, .caseInsensitive]) != nil:
                self = .inlineImage
            case "blob": self = .temporaryLink
            case "file": self = .localFile
            default: self = .unsupportedURL
            }
        }
    }

    public struct SnapshotMerge: Sendable {
        public let added: Int
        public let updated: Int
        public let existing: Int
        public let skipReasons: [SkipReason: Int]
        public var skipped: Int { skipReasons.values.reduce(0, +) }
    }

    public func mergeHistorySnapshot(_ items: [ImportedVisit], allowLocalFiles: Bool = false)
        -> (added: Int, updated: Int, existing: Int, skipped: Int) {
        let result = mergeHistorySnapshotWithReasons(items, allowLocalFiles: allowLocalFiles)
        return (result.added, result.updated, result.existing, result.skipped)
    }

    /// Chromium's urls table contains cumulative counts. Replaying the same
    /// snapshot must not increase visit counts, recency or suggestion scores.
    /// Only counts leave the store for rejected entries, never their addresses.
    public func mergeHistorySnapshotWithReasons(_ items: [ImportedVisit], allowLocalFiles: Bool = false) -> SnapshotMerge {
        var pages: [String: ImportedVisit] = [:]
        var added = 0, updated = 0, existing = 0
        var reasons: [SkipReason: Int] = [:]
        for var item in items {
            guard item.visitCount > 0 else { reasons[.noVisits, default: 0] += 1; continue }
            if !SpaceLinkArchive.Link.isSafeWebURL(item.url) {
                guard allowLocalFiles, let file = Self.localHistoryFile(item.url) else {
                    reasons[SkipReason(rejectedURL: item.url), default: 0] += 1
                    continue
                }
                item.url = file
                item.title = file.lastPathComponent
            }
            let key = Self.historyKey(for: item.url)
            if let other = pages[key] {
                var latest = item.lastVisit > other.lastVisit ? item : other
                latest.visitCount = Self.combinedVisitCount(other.visitCount, item.visitCount)
                pages[key] = latest
            } else { pages[key] = item }
        }
        for (key, item) in pages {
            let score = min(Double(item.visitCount), 30) * 0.6
            guard var record = records[key] else {
                records[key] = Record(url: item.url, title: item.title, frecency: score, lastUpdate: item.lastVisit,
                                      visitCount: item.visitCount, isBookmark: false)
                added += 1
                continue
            }
            let firstVisit = record.visitCount == 0
            let newer = firstVisit || item.lastVisit > record.lastUpdate
            let fillTitle = record.title.isEmpty && !item.title.isEmpty
            guard newer || item.visitCount > record.visitCount || fillTitle else { existing += 1; continue }
            if newer {
                record.lastUpdate = item.lastVisit
                record.url = item.url
            }
            if (newer || fillTitle) && !item.title.isEmpty { record.title = item.title }
            record.visitCount = max(record.visitCount, item.visitCount)
            record.frecency = max(record.frecency, score)
            records[key] = record
            if firstVisit { added += 1 } else { updated += 1 }
        }
        if added + updated > 0 { scheduleSave() }
        return SnapshotMerge(added: added, updated: updated, existing: existing, skipReasons: reasons)
    }

    public func clearAll() {
        records.removeAll()
        scheduleSave()
    }

    /// Aggregated, visited URLs for extension history queries; bookmark-only records are excluded.
    public func extensionHistory(matching text: String, start: Date, end: Date, limit: Int, host: String? = nil) -> [ImportedVisit] {
        visits(matching: text, start: start, end: end, limit: limit, host: host, includeLocalFiles: false)
    }

    /// The local Archive view is the only surface that includes file references.
    public func archiveHistory(matching text: String, limit: Int, host: String? = nil) -> [ImportedVisit] {
        visits(matching: text, start: .distantPast, end: .distantFuture, limit: limit, host: host, includeLocalFiles: true)
    }

    private func visits(matching text: String, start: Date, end: Date, limit: Int, host: String?,
                        includeLocalFiles: Bool) -> [ImportedVisit] {
        guard limit > 0 else { return [] }
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return records.values.filter { record in
            (includeLocalFiles || !record.url.isFileURL) && (host == nil || record.url.host()?.lowercased() == host)
                && record.visitCount > 0 && record.lastUpdate >= start && record.lastUpdate <= end
                && (needle.isEmpty || record.url.absoluteString.localizedCaseInsensitiveContains(needle)
                    || record.title.localizedCaseInsensitiveContains(needle))
        }
        .sorted { $0.lastUpdate > $1.lastUpdate }
        .prefix(limit)
        .map { ImportedVisit(url: $0.url, title: $0.title, visitCount: $0.visitCount, lastVisit: $0.lastUpdate, isBookmark: $0.isBookmark) }
    }

    public func extensionHistoryEntry(for url: URL) -> ImportedVisit? {
        guard let record = records[Self.historyKey(for: url)], !record.url.isFileURL, record.visitCount > 0 else { return nil }
        return ImportedVisit(url: record.url, title: record.title, visitCount: record.visitCount,
                             lastVisit: record.lastUpdate, isBookmark: record.isBookmark)
    }

    /// This store has one aggregate per URL, so a range matches the aggregate's last visit.
    @discardableResult public func removeExtensionVisits(url: URL? = nil, start: Date = .distantPast, end: Date = .distantFuture) -> [URL] {
        removeVisits(matching: url.map { [Self.historyKey(for: $0)] }, start: start, end: end, includeLocalFiles: false)
    }

    public func removeVisits(at urls: Set<URL>) -> [URL] {
        removeVisits(matching: Set(urls.map(Self.historyKey)), start: .distantPast, end: .distantFuture, includeLocalFiles: true)
    }

    private func removeVisits(matching keysToRemove: Set<String>?, start: Date, end: Date, includeLocalFiles: Bool) -> [URL] {
        let keys = records.compactMap { key, record -> String? in
            guard includeLocalFiles || !record.url.isFileURL, record.visitCount > 0, keysToRemove?.contains(key) != false,
                  record.lastUpdate >= start, record.lastUpdate <= end else { return nil }
            return key
        }
        let removed = keys.compactMap { records[$0]?.url }
        for key in keys {
            guard var record = records[key] else { continue }
            if record.isBookmark {
                record.visitCount = 0
                record.frecency = 0
                records[key] = record
            } else { records.removeValue(forKey: key) }
        }
        if !keys.isEmpty {
            scheduleSave()
            saveNow()
        }
        return removed
    }

    // MARK: HistoryIndex

    public func candidates(matching query: String, limit: Int) async -> [HistoryEntry] {
        let now = Date.now
        let f = frecency
        return records.values
            .filter { !$0.url.isFileURL && Matcher.quality(query: query, url: $0.url, title: $0.title) != .none }
            .map { HistoryEntry(url: $0.url, title: $0.title,
                                frecency: f.decayed($0.frecency, from: $0.lastUpdate, to: now),
                                isBookmark: $0.isBookmark) }
            .sorted { $0.frecency > $1.frecency }
            .prefix(limit).map { $0 }
    }

    public func topSites(limit: Int) async -> [HistoryEntry] {
        let now = Date.now
        // Top sites are per host: collapse github.com/a and github.com/b into github.com.
        var byHost: [String: HistoryEntry] = [:]
        for r in records.values {
            guard !r.url.isFileURL, let host = r.url.host() else { continue }
            let score = frecency.decayed(r.frecency, from: r.lastUpdate, to: now)
            let hostKey = URLNormalizer.displayHost(r.url)
            let existing = byHost[hostKey]?.frecency ?? 0
            var root = URLComponents()
            root.scheme = r.url.scheme
            root.host = host
            byHost[hostKey] = HistoryEntry(url: root.url ?? r.url,
                                           title: existing > 0 ? (byHost[hostKey]?.title ?? "") : r.title,
                                           frecency: existing + score)
        }
        return byHost.values.sorted { $0.frecency > $1.frecency }.prefix(limit).map { $0 }
    }

    /// Most recently visited pages, excluding pages already open in the requesting window.
    public func recentPages(excluding openURLs: [URL], limit: Int = 3) -> [HistoryEntry] {
        guard limit > 0 else { return [] }
        func identity(_ url: URL) -> String {
            guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
            parts.scheme = parts.scheme?.lowercased()
            parts.host = parts.host?.lowercased()
            parts.user = nil
            parts.password = nil
            parts.fragment = nil
            if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
            return parts.string ?? url.absoluteString
        }
        let open = Set(openURLs.map(identity))
        var newest: [Record] = []
        for record in records.values where !record.url.isFileURL && record.visitCount > 0 && !open.contains(identity(record.url)) {
            let index = newest.firstIndex {
                record.lastUpdate > $0.lastUpdate ||
                    (record.lastUpdate == $0.lastUpdate && record.url.absoluteString < $0.url.absoluteString)
            } ?? newest.endIndex
            guard index < limit else { continue }
            newest.insert(record, at: index)
            if newest.count > limit { newest.removeLast() }
        }
        return newest.map { HistoryEntry(url: $0.url, title: $0.title, frecency: $0.frecency, isBookmark: $0.isBookmark) }
    }

    /// Recently visited pages on a host, for local app previews. Private stores remain in-memory
    /// and callers should avoid requesting these previews while in a private Space.
    /// An optional path prefix selects that path and its descendants before applying the limit.
    public func recentVisits(forHost host: String, limit: Int = 5, includingSubdomains: Bool = true,
                             pathPrefix: String? = nil) -> [HistoryEntry] {
        let normalizedHost = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !normalizedHost.isEmpty, limit > 0 else { return [] }
        let descendantPrefix = pathPrefix.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        func matches(_ record: Record) -> Bool {
            guard !record.url.isFileURL, record.visitCount > 0, let recordHost = record.url.host()?.lowercased(),
                  recordHost == normalizedHost || (includingSubdomains && recordHost.hasSuffix(".\(normalizedHost)")) else { return false }
            guard let pathPrefix, let descendantPrefix else { return true }
            let path = record.url.path(percentEncoded: true)
            return path == pathPrefix || path.hasPrefix(descendantPrefix)
        }
        func newer(_ left: Record, than right: Record) -> Bool {
            if left.lastUpdate != right.lastUpdate { return left.lastUpdate > right.lastUpdate }
            return left.url.absoluteString < right.url.absoluteString
        }

        // The sidebar asks for five pages on hover. Sorting every visit for that
        // small result occupies the history actor unnecessarily; keep only the newest few
        // while scanning. Larger callers retain the full-sort path to avoid
        // quadratic insertion work when they request a substantial result set.
        if limit <= 32 {
            var newest: [Record] = []
            newest.reserveCapacity(min(limit, records.count))
            for record in records.values where matches(record) {
                let insertion = newest.firstIndex { newer(record, than: $0) } ?? newest.endIndex
                guard insertion < limit else { continue }
                newest.insert(record, at: insertion)
                if newest.count > limit { newest.removeLast() }
            }
            return newest.map { HistoryEntry(url: $0.url, title: $0.title, frecency: $0.frecency, isBookmark: $0.isBookmark) }
        }

        return records.values.filter(matches)
            .sorted { newer($0, than: $1) }
            .prefix(limit)
            .map { HistoryEntry(url: $0.url, title: $0.title, frecency: $0.frecency, isBookmark: $0.isBookmark) }
    }

    // MARK: Persistence

    public nonisolated static let didChange = Notification.Name("ArkHistoryStoreDidChange")

    private func scheduleSave() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
        guard fileURL != nil else { return }
        needsSave = true
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self.saveNow()
        }
    }

    public func saveNow() {
        guard needsSave, let fileURL, let data = try? JSONEncoder().encode(records) else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            needsSave = false
        } catch {
            // Keep the in-memory history available and retry at the next save.
        }
    }
}

/// Spaces with the same named profile share a history file. The default profile keeps the existing file.
@MainActor
public final class ProfileHistoryStores {
    private let standard: HistoryStore
    private var named: [UUID: HistoryStore] = [:]

    public init(defaultStore: HistoryStore) { standard = defaultStore }

    public func store(for id: UUID?) -> HistoryStore {
        guard let id else { return standard }
        if let store = named[id] { return store }
        let url = standard.fileURL?.deletingLastPathComponent()
            .appending(path: "Profiles", directoryHint: .isDirectory)
            .appending(path: id.uuidString, directoryHint: .isDirectory)
            .appending(path: "history.json")
        let store = HistoryStore(fileURL: url)
        named[id] = store
        return store
    }

    public func saveNow() async {
        for store in [standard] + Array(named.values) { await store.saveNow() }
    }

    public func clearAll(profileIDs: Set<UUID>) async {
        for store in [standard] + profileIDs.union(named.keys).map({ self.store(for: $0) }) {
            await store.clearAll()
            await store.saveNow()
        }
    }

    /// Deletes a named profile's history file and releases its in-memory index.
    public func deleteProfile(_ id: UUID) async {
        let store = named.removeValue(forKey: id) ?? self.store(for: id)
        await store.clearAll()
        await store.saveNow()
        if let file = store.fileURL {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        }
    }
}

/// A visit key identifies a URL in one profile. Deletions retain only a digest, never the URL.
struct SyncedVisit: Codable, Sendable {
    let url: URL
    let title: String
    let date: Date
    let count: Int
    let profile: UUID?

    var key: String {
        let digest = SHA256.hash(data: Data(HistoryStore.historyKey(for: url).utf8))
        return "visit:\(FavoriteProfileKey.key(for: profile)):" + Data(digest).base64EncodedString()
    }

    static func decode(_ text: String, key: String) -> Self? {
        guard let visit = BrowserSyncMerge.value(Self.self, from: text), visit.key == key,
              BrowserSyncItems.isShareable(visit.url), visit.count > 0, visit.count <= 1_000_000,
              visit.url.absoluteString.utf8.count <= 8192, visit.title.count <= 512 else { return nil }
        return visit
    }
}

extension HistoryStore {
    func syncVisits(profile: UUID?) -> [String: String] {
        var values: [String: String] = [:]
        for record in records.values where record.visitCount > 0 && BrowserSyncItems.isShareable(record.url)
            && record.url.absoluteString.utf8.count <= 8192 {
            let visit = SyncedVisit(url: record.url, title: String(record.title.prefix(512)), date: record.lastUpdate,
                                    count: min(record.visitCount, 1_000_000), profile: profile)
            values[visit.key] = BrowserSyncMerge.text(visit)
        }
        return values
    }

    /// A visit or deletion made while the transport was running wins locally.
    func mergeVisits(profile: UUID?, before: [String: String], incoming: [String: String], cleared: Date?) {
        if before == incoming && cleared == nil { return }
        let current = syncVisits(profile: profile)
        var removed = Set<URL>()
        var changed = false
        for key in Set(before.keys).union(incoming.keys) where before[key] == current[key] {
            let old = before[key].flatMap { SyncedVisit.decode($0, key: key) }
            if let raw = incoming[key] {
                guard let visit = SyncedVisit.decode(raw, key: key), visit.profile == profile else { continue }
                if visit.date <= (cleared ?? .distantPast) {
                    if let old, old.date <= (cleared ?? .distantPast) { removed.insert(old.url) }
                    continue
                }
                guard raw != before[key], old.map({ $0.date <= visit.date }) ?? true else { continue }
                let urlKey = Self.historyKey(for: visit.url)
                records[urlKey] = Record(url: visit.url, title: visit.title, frecency: Double(visit.count).squareRoot(),
                                         lastUpdate: visit.date, visitCount: visit.count, isBookmark: records[urlKey]?.isBookmark ?? false)
                changed = true
            } else if let old { removed.insert(old.url) }
        }
        if !removed.isEmpty { _ = removeVisits(at: removed) }
        if changed { scheduleSave() }
        if changed || !removed.isEmpty { saveNow() }
    }
}

extension ProfileHistoryStores {
    func syncValues(in snapshot: BrowserSnapshot) async -> [String: String] {
        var result: [String: String] = [:]
        for profile in BrowserSyncItems.allowedProfiles(snapshot) {
            let values = await store(for: profile).syncVisits(profile: profile)
            result.merge(values) { first, _ in first }
        }
        return result
    }

    func applySync(_ values: [String: String], before: [String: String], in snapshot: BrowserSnapshot, cleared: Date?) async {
        for profile in BrowserSyncItems.allowedProfiles(snapshot) {
            let prefix = "visit:\(FavoriteProfileKey.key(for: profile)):"
            await store(for: profile).mergeVisits(profile: profile, before: before.filter { $0.key.hasPrefix(prefix) },
                incoming: values.filter { $0.key.hasPrefix(prefix) }, cleared: cleared)
        }
    }
}

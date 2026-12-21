import Foundation

/// An event ID identifies a closure. The same address can legitimately occur
/// in several profiles, or be closed more than once in a single profile.
public struct ArcArchiveImport: Sendable {
    public enum Owner: Equatable, Sendable {
        case space(String)
        case visit(String)
        case address(String)
        case unassigned

        public func profile(in spaces: [String: String]) -> String? {
            switch self {
            case .space(let id): spaces[id]
            case .visit(let key), .address(let key): key
            case .unassigned: nil
            }
        }
    }

    public struct Entry: Sendable {
        public let id: String
        public let origin: TabArchiveInfo.Origin
        public fileprivate(set) var owner: Owner
        public let url: URL
        public let title: String
        public let date: Date
        public let automatic: Bool
        fileprivate let created: Date?
        fileprivate let address: String

        public var spaceID: String? {
            if case .space(let id) = owner { return id }
            return nil
        }
    }

    public struct SharedSpace: Sendable {
        public let spaceID: String
        public let date: Date
        public let contents: ArcSidebarImport.ImportedSpace
    }

    public enum SkipReason: CaseIterable, Hashable, Sendable {
        case blankPage, missingURL, unsupportedURL, unsupportedObject
    }

    public private(set) var entries: [Entry] = []
    public private(set) var sharedSpaces: [SharedSpace] = []
    private var skipsBySpace: [String?: [SkipReason: Int]] = [:]
    public var unsupported: Int { skipReasons.values.reduce(0, +) }
    public var skipReasons: [SkipReason: Int] {
        skipsBySpace.values.reduce(into: [:]) { $0.merge($1, uniquingKeysWith: +) }
    }
    public static let maximumBytes = 64 * 1_024 * 1_024

    /// Excluded Spaces must not contribute skipped records to a custom import.
    /// Little Arc and missing Spaces follow the same rule as unassigned entries.
    public func skipReasons(spaceIDs: Set<String>, includeUnscoped: Bool) -> [SkipReason: Int] {
        var result: [SkipReason: Int] = [:]
        for (space, counts) in skipsBySpace where space.map(spaceIDs.contains) ?? includeUnscoped {
            result.merge(counts, uniquingKeysWith: +)
        }
        return result
    }

    public var addressesNeedingProfiles: Set<String> {
        Set(entries.lazy.filter { $0.owner == .unassigned }.map(\.address))
    }

    /// Use exact addresses across *all* profiles. Prefer a visit during the
    /// lifetime of the tab. Never guess between profiles or invent a Space.
    public mutating func matchProfiles(visits: [String: [String: [Date]]]) {
        for index in entries.indices where entries[index].owner == .unassigned {
            let entry = entries[index]
            var candidates = [String](), timed = [String]()
            for (profile, pages) in visits {
                guard let dates = pages[entry.address], !dates.isEmpty else { continue }
                candidates.append(profile)
                if let start = entry.created, dates.contains(where: { $0 >= start && $0 <= entry.date }) {
                    timed.append(profile)
                }
            }
            if timed.count == 1 { entries[index].owner = .visit(timed[0]) }
            else if candidates.count == 1 { entries[index].owner = .address(candidates[0]) }
        }
    }

    public init(data: Data, spaceIDs: Set<String>) throws {
        typealias Object = [String: Any]
        guard data.count <= Self.maximumBytes else { throw ArcSidebarImport.ImportError.tooLarge }
        guard let root = try JSONSerialization.jsonObject(with: data) as? Object,
              let items = root["items"] as? [Any] else { throw CocoaError(.fileReadCorruptFile) }
        var seen = Set<String>()
        for (index, raw) in items.enumerated() {
            if raw is String { continue } // Alternating event IDs and records.
            let item = raw as? Object
            let source = item?["source"] as? Object
            let spaceID = ((source?["space"] as? Object)?["_0"] as? String).flatMap { spaceIDs.contains($0) ? $0 : nil }
            guard let item, let node = item["sidebarItem"] as? Object,
                  let payload = node["data"] as? Object,
                  let seconds = item["archivedAt"] as? Double, seconds.isFinite else {
                skipsBySpace[spaceID, default: [:]][.unsupportedObject, default: 0] += 1
                continue
            }
            let date = Date(timeIntervalSinceReferenceDate: seconds)
            let key = index > 0 ? items[index - 1] as? String : nil
            if let shared = payload["sharedObject"] as? Object {
                guard let spaceID, let sharedID = (shared["id"] as? Object)?["value"] as? String ?? key,
                      let sidebar = shared["sidebarData"] as? Object,
                      let contents = (sidebar["space"] as? Object)?["_0"] as? Object,
                      let parsed = try? ArcSidebarImport.archivedSpace(contents, id: "arc-shared:" + sharedID) else {
                    skipsBySpace[spaceID, default: [:]][.unsupportedObject, default: 0] += 1
                    continue
                }
                if seen.insert(parsed.id).inserted {
                    sharedSpaces.append(SharedSpace(spaceID: spaceID, date: date, contents: parsed))
                }
                continue
            }
            guard let tab = payload["tab"] as? Object else {
                skipsBySpace[spaceID, default: [:]][.unsupportedObject, default: 0] += 1
                continue
            }
            guard let address = tab["savedURL"] as? String,
                  !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                skipsBySpace[spaceID, default: [:]][.missingURL, default: 0] += 1
                continue
            }
            guard let url = URL(string: address), SpaceLinkArchive.Link.isSafeWebURL(url) else {
                let reason: SkipReason = address.caseInsensitiveCompare("about:blank") == .orderedSame ? .blankPage : .unsupportedURL
                skipsBySpace[spaceID, default: [:]][reason, default: 0] += 1
                continue
            }
            let id = key ?? "\(node["id"] as? String ?? address)-\(seconds)"
            guard seen.insert(id).inserted else { continue }
            let created = (node["createdAt"] as? Double).flatMap { $0.isFinite ? Date(timeIntervalSinceReferenceDate: $0) : nil }
            let origin: TabArchiveInfo.Origin = source?["littleArc"] != nil ? .littleArk : (source?["space"] != nil ? .space : .unknown)
            entries.append(Entry(id: id, origin: origin, owner: spaceID.map(Owner.space) ?? .unassigned,
                                 url: url, title: node["title"] as? String ?? tab["savedTitle"] as? String ?? "",
                                 date: date, automatic: item["reason"] as? String == "auto", created: created, address: address))
        }
        entries.sort { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }
}

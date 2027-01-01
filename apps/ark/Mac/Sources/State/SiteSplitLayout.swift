import VxWorkspace
import BrowserCore
import CoreGraphics
import Foundation

typealias SiteSplitLayout = WorkspaceSplit

struct TabSplit: Codable, Equatable {
    typealias Axis = WorkspaceSplit.Axis

    static let maxColumns = WorkspaceSplit.maxColumns
    static let maxRows = WorkspaceSplit.maxRows
    static let maxPanes = maxColumns * maxRows

    var layout: SiteSplitLayout
    var focused: UUID
    var favoriteID: UUID?
    var isOpen = true
    var tabs: [UUID] { layout.tabs }
    var first: UUID { tabs[0] }
    var axis: Axis {
        if case let .divided(axis, _, _, _) = layout { return axis }
        return .sideBySide
    }

    func contains(_ id: UUID) -> Bool { layout.contains(id) }

    init(first: UUID, second: UUID, axis: Axis = .sideBySide, focused: UUID) {
        layout = .divided(axis, 0.5, .pane(first), .pane(second))
        self.focused = focused
    }

    @MainActor init?(importing split: ArcSidebarImport.Split, from tabs: [BrowserTab]) {
        guard split.members.lowerBound >= 0, split.members.upperBound <= tabs.count,
              (2...Self.maxPanes).contains(split.members.count),
              split.weights.count == split.members.count, split.weights.indices.contains(split.focusedOffset) else { return nil }
        let ids = tabs[split.members].map(\.id)
        if let dividers = split.nestedDividers {
            let saved = BrowserSyncSplit(tabs: ids, dividers: dividers)
            guard let nested = Self(synced: saved, existing: nil, selected: ids[split.focusedOffset]) else { return nil }
            self = nested
            isOpen = false
            return
        }
        let axis: Axis = split.stacked ? .stacked : .sideBySide
        let limit = split.stacked ? Self.maxRows : Self.maxColumns
        func strip(_ indices: Range<Int>) -> SiteSplitLayout {
            let index = indices.lowerBound
            let pane = SiteSplitLayout.pane(ids[index])
            guard indices.count > 1 else { return pane }
            let total = split.weights[indices].reduce(0, +)
            let fraction = min(0.85, max(0.15, split.weights[index] / total))
            return .divided(axis, fraction, pane, strip(index + 1..<indices.upperBound))
        }
        func bands(from start: Int) -> SiteSplitLayout {
            let end = min(start + limit, ids.count)
            let band = strip(start..<end)
            guard end < ids.count else { return band }
            let count = (ids.count - start + limit - 1) / limit
            return .divided(split.stacked ? .sideBySide : .stacked, 1 / Double(count), band, bands(from: end))
        }
        layout = bands(from: 0)
        focused = ids[split.focusedOffset]
        isOpen = false
    }

    // Older Mac builds persisted a flat strip of two to four tabs.
    private struct Legacy: Decodable {
        let first, second: UUID
        let additional: [UUID]?
        let fraction: Double?
        let customShares: [Double]?
        let axis: Axis?
    }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        favoriteID = try data.decodeIfPresent(UUID.self, forKey: .favoriteID)
        focused = try data.decode(UUID.self, forKey: .focused)
        isOpen = try data.decodeIfPresent(Bool.self, forKey: .isOpen) ?? true
        if let saved = try data.decodeIfPresent(SiteSplitLayout.self, forKey: .layout) {
            layout = saved
        } else {
            let old = try Legacy(from: decoder)
            let ids = [old.first, old.second] + (old.additional ?? [])
            let fraction = min(0.8, max(0.2, old.fraction ?? 0.5))
            var shares = ids.count == 2 ? [fraction, 1 - fraction] : old.customShares ?? []
            if shares.count != ids.count || !shares.allSatisfy({ $0.isFinite && $0 > 0 }) {
                shares = Array(repeating: 1, count: ids.count)
            }
            var tree = SiteSplitLayout.pane(ids[ids.count - 1])
            var weight = shares[ids.count - 1]
            for index in (0..<(ids.count - 1)).reversed() {
                weight += shares[index]
                tree = .divided(old.axis ?? .sideBySide, shares[index] / weight, .pane(ids[index]), tree)
            }
            layout = tree
        }
    }
}

/// The first window's quit/restore fallback. Keep the same JSON object used
/// by scene recovery and Arc duplicate repair. Only the selected UUID changes
/// on a Space switch, so reuse the scene's already encoded split dictionary.
struct WindowSplitSession: Decodable {
    let splits: [UUID: SpaceSplitGroups]
    let space: UUID

    static func fallback(space: UUID, encodedSplits: Data) -> Data {
        guard !encodedSplits.isEmpty else { return Data() }
        // Both fields come from Foundation encoders. No user text is interpolated.
        var result = Data(#"{"space":"\#(space.uuidString)","splits":"#.utf8)
        result.append(encodedSplits)
        result.append(0x7D) // }
        return result
    }
}

/// A window's independent split groups in one Space. Older sessions stored one TabSplit here.
struct SpaceSplitGroups: Codable, Equatable {
    let groups: [TabSplit]
    private let groupIndex: [UUID: Int]

    init(_ groups: [TabSplit]) {
        self.groups = groups
        var index: [UUID: Int] = [:]
        for (offset, group) in groups.enumerated() {
            for id in group.tabs where index[id] == nil { index[id] = offset }
        }
        groupIndex = index
    }

    func group(containing id: UUID) -> TabSplit? {
        groupIndex[id].map { groups[$0] }
    }

    func groups(intersecting ids: Set<UUID>) -> [TabSplit] {
        let matches = Set(ids.compactMap { groupIndex[$0] })
        return matches.sorted().map { groups[$0] }
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.groups == rhs.groups }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let groups = try? value.decode([TabSplit].self) {
            self.init(groups)
        } else {
            self.init([try value.decode(TabSplit.self)])
        }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(groups)
    }
}

extension TabSplit {
    var syncLayout: BrowserSyncSplit {
        var divisions: [BrowserSyncSplit.Divider] = []
        func encode(_ node: SiteSplitLayout) {
            if case let .divided(axis, fraction, left, right) = node {
                divisions.append(.init(leftCount: left.tabs.count, stacked: axis == .stacked, fraction: fraction))
                encode(left)
                encode(right)
            }
        }
        encode(layout)
        return BrowserSyncSplit(tabs: tabs, dividers: divisions)
    }

    init?(synced saved: BrowserSyncSplit, existing: TabSplit?, selected: UUID?) {
        guard saved.valid else { return nil }
        var index = 0
        func decode(_ ids: ArraySlice<UUID>) -> SiteSplitLayout {
            if ids.count == 1 { return .pane(ids[ids.startIndex]) }
            let divider = saved.dividers[index]
            index += 1
            return .divided(divider.stacked ? .stacked : .sideBySide, divider.fraction,
                            decode(ids.prefix(divider.leftCount)), decode(ids.dropFirst(divider.leftCount)))
        }
        let focus = [selected, existing?.focused].compactMap { $0 }.first(where: saved.tabs.contains) ?? saved.tabs[0]
        self.init(first: saved.tabs[0], second: saved.tabs[1], focused: focus)
        layout = decode(saved.tabs[...])
        isOpen = existing?.isOpen ?? true
    }
}

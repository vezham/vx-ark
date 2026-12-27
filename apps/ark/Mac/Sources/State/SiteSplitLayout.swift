import BrowserCore
import CoreGraphics
import Foundation

/// The two children of a divider occupy only their parent's rectangle.
indirect enum SiteSplitLayout: Codable, Equatable {
    case pane(UUID)
    case divided(TabSplit.Axis, Double, SiteSplitLayout, SiteSplitLayout)

    var tabs: [UUID] {
        switch self {
        case .pane(let id): [id]
        case let .divided(_, _, a, b): a.tabs + b.tabs
        }
    }

    func contains(_ id: UUID) -> Bool {
        switch self {
        case .pane(let member): return member == id
        case let .divided(_, _, first, second): return first.contains(id) || second.contains(id)
        }
    }

    var dimensions: (columns: Int, rows: Int) {
        guard case let .divided(axis, _, a, b) = self else { return (1, 1) }
        let left = a.dimensions, right = b.dimensions
        return axis == .sideBySide
            ? (left.columns + right.columns, max(left.rows, right.rows))
            : (max(left.columns, right.columns), left.rows + right.rows)
    }

    func replacing(_ id: UUID, with replacement: Self?) -> Self? {
        switch self {
        case .pane(let existing): return existing == id ? replacement : self
        case let .divided(axis, ratio, a, b):
            let left = a.replacing(id, with: replacement)
            let right = b.replacing(id, with: replacement)
            if let left, let right { return .divided(axis, ratio, left, right) }
            return left ?? right
        }
    }

    func splitting(_ id: UUID, with newID: UUID, on axis: TabSplit.Axis, before: Bool = false) -> Self? {
        guard tabs.contains(id),
              let next = replacing(id, with: .divided(axis, 0.5, .pane(before ? newID : id), .pane(before ? id : newID))) else { return nil }
        let size = next.dimensions
        return size.columns <= TabSplit.maxColumns && size.rows <= TabSplit.maxRows ? next : nil
    }

    /// A node's boundary index is the last leaf in its first child, in display order.
    func resized(at boundary: Int, by delta: Double) -> Self {
        guard case let .divided(axis, ratio, a, b) = self, delta.isFinite else { return self }
        let count = a.tabs.count
        if boundary == count - 1 {
            return .divided(axis, min(0.85, max(0.15, ratio + delta)), a, b)
        }
        if boundary < count - 1 { return .divided(axis, ratio, a.resized(at: boundary, by: delta), b) }
        return .divided(axis, ratio, a, b.resized(at: boundary - count, by: delta))
    }

    func equalised() -> Self {
        guard case let .divided(axis, _, a, b) = self else { return self }
        let left = a.dimensions, right = b.dimensions
        let count = axis == .sideBySide ? left.columns : left.rows
        let total = count + (axis == .sideBySide ? right.columns : right.rows)
        return .divided(axis, Double(count) / Double(total), a.equalised(), b.equalised())
    }

    func reversed() -> Self {
        guard case let .divided(axis, ratio, a, b) = self else { return self }
        return .divided(axis, 1 - ratio, b.reversed(), a.reversed())
    }

    func swapping(_ first: UUID, _ second: UUID) -> Self {
        switch self {
        case .pane(let id): return .pane(id == first ? second : id == second ? first : id)
        case let .divided(axis, ratio, a, b):
            // When these two tabs share a divider, their sizes travel with them.
            if case .pane = a, case .pane = b, Set(tabs) == [first, second] { return reversed() }
            return .divided(axis, ratio, a.swapping(first, second), b.swapping(first, second))
        }
    }

    struct DividerPlacement: Identifiable {
        let id: Int
        let rect: CGRect
        let horizontal: Bool
        let length: CGFloat
        let ratio: Double
    }

    struct Placement {
        var panes: [UUID: CGRect] = [:]
        var dividers: [DividerPlacement] = []
    }

    func placement(in rect: CGRect, gutter: CGFloat) -> Placement {
        var result = Placement()
        func place(_ node: Self, in bounds: CGRect, start: Int) {
            switch node {
            case .pane(let id): result.panes[id] = bounds
            case let .divided(axis, ratio, a, b):
                let horizontal = axis == .sideBySide
                let edge: CGRectEdge = horizontal ? .minXEdge : .minYEdge
                let extent = horizontal ? bounds.width : bounds.height
                let gap = min(extent, gutter)
                let length = extent - gap
                let (first, rest) = bounds.divided(atDistance: length * ratio, from: edge)
                let (divider, second) = rest.divided(atDistance: gap, from: edge)
                let next = start + a.tabs.count
                result.dividers.append(.init(id: next - 1, rect: divider, horizontal: horizontal,
                                             length: max(1, length), ratio: ratio))
                place(a, in: first, start: start)
                place(b, in: second, start: next)
            }
        }
        place(self, in: rect, start: 0)
        return result
    }
}

struct TabSplit: Codable, Equatable {
    enum Axis: String, Codable { case sideBySide, stacked }

    static let maxColumns = 3
    static let maxRows = 2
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

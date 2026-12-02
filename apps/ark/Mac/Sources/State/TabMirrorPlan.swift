import Foundation
import BrowserCore

/// The shared description is separate from every window's own tab and live page.
struct MirroredTabDefinition: Equatable {
    let id: UUID
    let url: URL
    let title: String
    let customTitle: String?
    let group: TodayTabGroup?
    var customIcon: String? = nil
}

/// In-memory rows are scoped to a Space and never leave the current Mac.
/// A newly joined window contributes unknown tabs without interpreting an empty row as a close.
@MainActor
final class TabMirrorCoordinator {
    struct Row {
        let tabs: [MirroredTabDefinition]
        let known: Set<UUID>
    }

    private struct SpaceState {
        var tabs: [MirroredTabDefinition] = []
        var known: Set<UUID> = []
        var joined: Set<UUID> = []
    }

    private var spaces: [UUID: SpaceState] = [:]

    func join(window: UUID, space: UUID, tabs: [MirroredTabDefinition]) -> Row? {
        guard Self.valid(tabs) else { return nil }
        var state = spaces[space] ?? SpaceState()
        guard !state.joined.contains(window) else { return Row(tabs: state.tabs, known: state.known) }
        let newTabs = tabs.filter { !state.known.contains($0.id) }
        state.tabs.append(contentsOf: newTabs)
        state.known.formUnion(newTabs.map(\.id))
        state.joined.insert(window)
        spaces[space] = state
        return Row(tabs: state.tabs, known: state.known)
    }

    /// Only an already joined window may publish: an empty new window must not close other tabs.
    func publish(window: UUID, space: UUID, tabs: [MirroredTabDefinition]) -> Row? {
        guard Self.valid(tabs), var state = spaces[space], state.joined.contains(window) else { return nil }
        state.tabs = tabs
        state.known.formUnion(tabs.map(\.id))
        spaces[space] = state
        return Row(tabs: state.tabs, known: state.known)
    }

    func row(in space: UUID) -> Row? {
        guard let state = spaces[space] else { return nil }
        return Row(tabs: state.tabs, known: state.known)
    }

    func hasJoined(window: UUID, space: UUID) -> Bool {
        spaces[space]?.joined.contains(window) == true
    }

    /// Closing a window must not publish an empty row or close the remaining windows' tabs.
    func leave(window: UUID) {
        for space in Array(spaces.keys) { spaces[space]?.joined.remove(window) }
    }

    func reset() { spaces.removeAll() }

    private static func valid(_ tabs: [MirroredTabDefinition]) -> Bool {
        Set(tabs.map(\.id)).count == tabs.count && tabs.allSatisfy {
            ["http", "https"].contains($0.url.scheme?.lowercased() ?? "")
        }
    }
}

/// Reconciles a window's row with the shared row without moving its local-only tabs away.
/// Each mirrored tab must have a separate local tab and WebKit view in each window.
enum TabMirrorPlan {
    enum Position: Equatable {
        case existing(Int)
        case create(Int)
    }

    struct Result: Equatable {
        let order: [Position]
        let removed: [Int]
    }

    /// `known` contains identities previously published during this mirroring session.
    /// An unknown identity belongs to an unjoined row and must not be mistaken for a closure.
    static func reconcile(local: [UUID?], shared: [UUID], known: Set<UUID>) -> Result {
        // A corrupt shared row must not delete or duplicate local tabs.
        guard Set(shared).count == shared.count else {
            return Result(order: local.indices.map(Position.existing), removed: [])
        }
        var sharedIndex: [UUID: Int] = [:]
        for (index, id) in shared.enumerated() where sharedIndex[id] == nil {
            sharedIndex[id] = index
        }
        var existing: [Int: Int] = [:]
        var localAfter: [Int: [Int]] = [:]
        var removed: [Int] = []
        var previous = -1
        for (index, id) in local.enumerated() {
            if let id, let target = sharedIndex[id] {
                guard existing[target] == nil else {
                    removed.append(index)
                    continue
                }
                existing[target] = index
                previous = target
            } else if let id, known.contains(id) {
                removed.append(index)
            } else {
                localAfter[previous, default: []].append(index)
            }
        }
        var order = (localAfter[-1] ?? []).map(Position.existing)
        for index in shared.indices {
            order.append(existing[index].map(Position.existing) ?? .create(index))
            order.append(contentsOf: (localAfter[index] ?? []).map(Position.existing))
        }
        return Result(order: order, removed: removed)
    }
}

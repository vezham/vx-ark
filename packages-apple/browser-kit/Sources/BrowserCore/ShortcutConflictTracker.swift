import Foundation

/// Tracks one website shortcut observation at a time for one browser window. The bridge that
/// receives the WebKit report must prove which press it belongs to before supplying its ticket.
/// Ambiguous overlapping presses are discarded rather than triggering an action in the wrong tab.
public struct ShortcutConflictTracker {
    public struct Context: Equatable, Sendable {
        public let window: UUID
        public let page: UUID
        public let navigation: UInt

        public init(window: UUID, page: UUID, navigation: UInt) {
            self.window = window
            self.page = page
            self.navigation = navigation
        }
    }

    public struct Ticket: Equatable, Sendable {
        /// Unique identifier passed to the isolated page observer and returned with its report.
        public let id: UUID
        fileprivate let context: Context
        fileprivate let started: TimeInterval
        fileprivate let deadline: TimeInterval
    }

    private var pending: Ticket?

    public init() {}

    /// Starts an observation. If another press overlaps, neither observation may trigger Ark.
    public mutating func begin(context: Context, now: TimeInterval, timeout: TimeInterval) -> Ticket? {
        guard timeout > 0, now.isFinite, timeout.isFinite else { pending = nil; return nil }
        // A missing report must not make a later, unrelated press look like an overlap forever.
        if let pending, now > pending.deadline { self.pending = nil }
        guard pending == nil else { pending = nil; return nil }
        let ticket = Ticket(id: UUID(), context: context, started: now, deadline: now + timeout)
        guard ticket.deadline.isFinite else { return nil }
        pending = ticket
        return ticket
    }

    /// A result is accepted only once, before its deadline and in its original page context.
    public mutating func accept(_ ticket: Ticket, context: Context, now: TimeInterval) -> Bool {
        guard pending == ticket else { return false }
        pending = nil
        return now.isFinite && now >= ticket.started && now <= ticket.deadline && context == ticket.context
    }

    /// Accept a report by its observer identifier without exposing or reconstructing a ticket.
    public mutating func accept(reportID: UUID, context: Context, now: TimeInterval) -> Bool {
        guard let ticket = pending, ticket.id == reportID else { return false }
        return accept(ticket, context: context, now: now)
    }

    public mutating func cancel() { pending = nil }
}

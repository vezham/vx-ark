import Foundation
import Testing
@testable import BrowserCore

@Suite struct ShortcutConflictTrackerTests {
    @Test func acceptsOnlyTheOriginalLivePageOnce() throws {
        let window = UUID(), page = UUID()
        let original = ShortcutConflictTracker.Context(window: window, page: page, navigation: 1)
        let navigated = ShortcutConflictTracker.Context(window: window, page: page, navigation: 2)
        var tracker = ShortcutConflictTracker()
        let staleCandidate = tracker.begin(context: original, now: 10, timeout: 1)
        let stale = try #require(staleCandidate)
        let wrongPage = tracker.accept(stale, context: navigated, now: 10.1)
        let staleReplay = tracker.accept(stale, context: original, now: 10.2)
        #expect(!wrongPage && !staleReplay)
        let validCandidate = tracker.begin(context: original, now: 11, timeout: 1)
        let valid = try #require(validCandidate)
        let accepted = tracker.accept(valid, context: original, now: 11.2)
        let replayed = tracker.accept(valid, context: original, now: 11.3)
        #expect(accepted && !replayed)
    }

    @Test func overlappingOrLateResultsNeverTriggerAnAction() throws {
        let context = ShortcutConflictTracker.Context(window: UUID(), page: UUID(), navigation: 1)
        var tracker = ShortcutConflictTracker()
        let firstCandidate = tracker.begin(context: context, now: 1, timeout: 1)
        let first = try #require(firstCandidate)
        let overlap = tracker.begin(context: context, now: 1.1, timeout: 1)
        let firstAccepted = tracker.accept(first, context: context, now: 1.2)
        #expect(overlap == nil && !firstAccepted)
        let lateCandidate = tracker.begin(context: context, now: 3, timeout: 1)
        let late = try #require(lateCandidate)
        let lateAccepted = tracker.accept(late, context: context, now: 4.1)
        #expect(!lateAccepted)
        let cancelledCandidate = tracker.begin(context: context, now: 5, timeout: 1)
        let cancelled = try #require(cancelledCandidate)
        tracker.cancel()
        let cancelledAccepted = tracker.accept(cancelled, context: context, now: 5.1)
        #expect(!cancelledAccepted)
    }

    @Test func missingReportDoesNotBlockTheNextPressAfterTimeout() throws {
        let context = ShortcutConflictTracker.Context(window: UUID(), page: UUID(), navigation: 1)
        var tracker = ShortcutConflictTracker()
        let abandonedCandidate = tracker.begin(context: context, now: 1, timeout: 1)
        let abandoned = try #require(abandonedCandidate)
        let nextCandidate = tracker.begin(context: context, now: 3, timeout: 1)
        let next = try #require(nextCandidate)
        let oldAccepted = tracker.accept(abandoned, context: context, now: 3.1)
        let nextAccepted = tracker.accept(next, context: context, now: 3.2)
        #expect(!oldAccepted && nextAccepted)
    }

    @Test func reportIdentifierMustMatchThePendingPress() throws {
        let context = ShortcutConflictTracker.Context(window: UUID(), page: UUID(), navigation: 1)
        var tracker = ShortcutConflictTracker()
        let candidate = tracker.begin(context: context, now: 1, timeout: 1)
        let ticket = try #require(candidate)
        let unrelated = tracker.accept(reportID: UUID(), context: context, now: 1.1)
        let matching = tracker.accept(reportID: ticket.id, context: context, now: 1.2)
        let replay = tracker.accept(reportID: ticket.id, context: context, now: 1.3)
        #expect(!unrelated && matching && !replay)
    }
}

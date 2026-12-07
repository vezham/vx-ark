import Testing
@testable import BrowserCore

@Suite struct ShortcutConflictPolicyTests {
    @Test func browserPriorityAlwaysUsesBrowser() {
        for observation in [ShortcutConflictPolicy.Observation.claimed, .unclaimed, .unavailable] {
            #expect(ShortcutConflictPolicy.decide(priority: .browser, observation: observation) == .browser)
        }
    }

    @Test func websitePriorityFallsBackOnlyForAnUnclaimedEvent() {
        #expect(ShortcutConflictPolicy.decide(priority: .website, observation: .claimed) == .website)
        #expect(ShortcutConflictPolicy.decide(priority: .website, observation: .unclaimed) == .browser)
        #expect(ShortcutConflictPolicy.decide(priority: .website, observation: .unavailable) == .website)
    }

    @Test func bothRequiresASecondClaimedPressForBrowserAction() {
        #expect(ShortcutConflictPolicy.decide(priority: .both, observation: .claimed) == .awaitSecondPress)
        #expect(ShortcutConflictPolicy.decide(priority: .both, observation: .claimed, secondPress: true) == .browser)
        #expect(ShortcutConflictPolicy.decide(priority: .both, observation: .unclaimed) == .website)
        #expect(ShortcutConflictPolicy.decide(priority: .both, observation: .unclaimed, secondPress: true) == .website)
        #expect(ShortcutConflictPolicy.decide(priority: .both, observation: .unavailable, secondPress: true) == .website)
    }
}

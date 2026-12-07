/// Resolves an observed website key event. The caller must associate the observation with the
/// originating window, page, navigation and key press before applying this decision.
public enum ShortcutConflictPolicy {
    public enum Priority: String, Codable, CaseIterable, Sendable { case browser, website, both }
    public enum Observation: Equatable, Sendable { case claimed, unclaimed, unavailable }
    public enum Decision: Equatable, Sendable { case browser, website, awaitSecondPress }

    /// `secondPress` is valid only for a previously claimed first press of the same shortcut
    /// in the same page context. Missing website reports never trigger a delayed browser action.
    public static func decide(priority: Priority, observation: Observation,
                              secondPress: Bool = false) -> Decision {
        switch priority {
        case .browser:
            return .browser
        case .website:
            return observation == .unclaimed ? .browser : .website
        case .both:
            switch observation {
            case .claimed: return secondPress ? .browser : .awaitSecondPress
            case .unclaimed: return .browser
            case .unavailable: return .website
            }
        }
    }
}

import Foundation

/// When the hidden sidebar slides over the page, and when it goes away again.
///
/// Both answers come from where the pointer really is, checked on a clock, not from hover enter and
/// leave events. Those events come in pairs only when the pointer goes into a view and out again, and
/// the sidebar used to wait for its own "left" event before hiding. A pointer that brushed the window's
/// edge and moved on never went into the sidebar, so that event never came and the sidebar stayed open.
public enum SidebarPeek {
    /// How long the pointer has to rest at the window's edge before the sidebar slides out, so
    /// crossing the edge on the way somewhere else doesn't open it.
    public static let revealDwell: TimeInterval = 0.08
    /// How long the pointer has to be away before the sidebar slides back, so a brief exit (a
    /// tooltip, the full-screen menu bar dropping over it) doesn't snap it away and back.
    public static let hideDelay: TimeInterval = 0.25
    /// How often the pointer's position is checked while the sidebar is showing.
    public static let checkEvery: TimeInterval = 0.05

    /// What is keeping the sidebar open at one check.
    public struct Holds: Equatable, Sendable {
        /// The pointer is over the sidebar or its margin.
        public var pointerInside: Bool
        /// One of the sidebar's popovers is open; hiding the sidebar would pull away its anchor.
        public var popoverOpen: Bool
        /// A menu is open or a drag is under way, either of which may have started in the sidebar.
        public var tracking: Bool
        /// Browsa opened the sidebar itself, to show something in it, and will close it.
        public var heldOpen: Bool

        public init(pointerInside: Bool, popoverOpen: Bool = false, tracking: Bool = false, heldOpen: Bool = false) {
            self.pointerInside = pointerInside
            self.popoverOpen = popoverOpen
            self.tracking = tracking
            self.heldOpen = heldOpen
        }

        public var any: Bool { pointerInside || popoverOpen || tracking || heldOpen }
    }

    /// How long the sidebar has gone with nothing holding it open, after one more check `step`
    /// seconds on from the last. Anything holding it starts the count again.
    public static func away(after holds: Holds, previous: TimeInterval, step: TimeInterval) -> TimeInterval {
        holds.any ? 0 : previous + step
    }

    /// Whether to hide the sidebar, given how long nothing has held it open.
    public static func shouldHide(away: TimeInterval) -> Bool { away >= hideDelay }
}

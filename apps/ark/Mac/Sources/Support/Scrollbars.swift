import AppKit
import ObjectiveC

/// Optional overlay scrollbars for Ark, adapted from Search. When off, AppKit's
/// original system preference remains in effect.
@MainActor
enum Scrollbars {
    static let preference = "ark.scrollbars.fade"
    private static var installed = false
    private static let state = LockedState()

    private final class LockedState: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func get() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
        func set(_ next: Bool) { lock.lock(); value = next; lock.unlock() }
    }

    static func apply(_ enabled: Bool) {
        guard enabled != state.get() else { return }
        if enabled, !install() { return }
        state.set(enabled)
        NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
    }

    private static func install() -> Bool {
        if installed { return true }
        let selector = #selector(getter: NSScroller.preferredScrollerStyle)
        guard let method = class_getClassMethod(NSScroller.self, selector) else { return false }
        typealias Getter = @convention(c) (AnyClass, Selector) -> Int
        let original = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        let sharedState = state
        let replacement: @convention(block) (AnyClass) -> Int = { cls in
            sharedState.get() ? NSScroller.Style.overlay.rawValue : original(cls, selector)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
        installed = true
        return true
    }
}

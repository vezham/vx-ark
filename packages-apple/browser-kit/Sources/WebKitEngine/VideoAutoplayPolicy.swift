#if os(macOS)
import Foundation
import WebKit

/// Adapted from Search's Autoplay policy (MIT); see THIRD-PARTY-NOTICES.md.
/// The public configuration governs new views. WebKit's optional per-navigation selector
/// lets an existing view follow a changed setting on its next navigation.
enum VideoAutoplayPolicy {
    static func apply(to preferences: WKWebpagePreferences, waits: Bool, made: WKAudiovisualMediaTypes) {
        let policy: Int
        if waits && !made.contains(.video) { policy = 3 }
        else if !waits && made.contains(.video) { policy = 2 }
        else { return }
        let selector = NSSelectorFromString("_setAutoplayPolicy:")
        guard preferences.responds(to: selector) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Int) -> Void
        unsafeBitCast(preferences.method(for: selector), to: Setter.self)(preferences, selector, policy)
    }
}
#endif

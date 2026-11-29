import WebKit

public enum GlobalPrivacyControl {
    public static let preference = "globalPrivacyControl"
    public static var enabled: Bool { UserDefaults.standard.object(forKey: preference) as? Bool ?? true }
    @MainActor public static var available: Bool {
        WKWebpagePreferences.instancesRespond(to: setter)
    }
    private static let setter = NSSelectorFromString("setGlobalPrivacyControlEnabled:")

    /// Use WebKit's native GPC request header and Navigator property when the platform provides it.
    @MainActor public static func apply(_ enabled: Bool, in preferences: WKWebpagePreferences) {
        guard preferences.responds(to: setter) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(preferences.method(for: setter), to: Setter.self)(preferences, setter, enabled)
    }
}

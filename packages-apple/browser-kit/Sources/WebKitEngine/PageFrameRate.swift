#if os(macOS)
import AppKit
import IOKit.ps
import WebKit

/// Optional WebKit high-refresh rendering, adapted from Search's FrameRate.
@MainActor
enum PageFrameRate {
    static let preference = "ark.pages.frameRate"
    private static let pages = NSHashTable<WKWebView>.weakObjects()
    private static let changed = NSHashTable<WKPreferences>.weakObjects()
    private static var watching = false
    private static var fast = false

    static func prepare(_ preferences: WKPreferences) {
        update()
        if fast { enable(preferences) }
    }

    static func register(_ page: WKWebView) { pages.add(page) }

    static func update() {
        updatePowerWatch()
        let next = isFast
        guard next != fast else { return }
        fast = next
        if next {
            for page in pages.allObjects { enable(page.configuration.preferences) }
        } else {
            for preferences in changed.allObjects { set(true, in: preferences) }
            changed.removeAllObjects()
        }
        // WebKit reevaluates this flag on visibility changes; restore the page's focus afterward.
        let shown = pages.allObjects.filter { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor }
        let focus = shown.compactMap { page -> (NSWindow, NSView)? in
            guard let window = page.window, let held = window.firstResponder as? NSView,
                  held === page || held.isDescendant(of: page) else { return nil }
            return (window, held)
        }
        for page in shown { page.isHidden = true }
        DispatchQueue.main.async {
            for page in shown where page.isHidden { page.isHidden = false }
            for (window, held) in focus where held.window === window && window.firstResponder !== held {
                window.makeFirstResponder(held)
            }
        }
    }

    private static var isFast: Bool {
        switch UserDefaults.standard.string(forKey: preference) {
        case "always": true
        case "onPower": onPower
        default: false
        }
    }

    private static var onPower: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (source as String) != kIOPSBatteryPowerValue
    }

    private static func updatePowerWatch() {
        guard !watching, UserDefaults.standard.string(forKey: preference) == "onPower",
              let source = IOPSNotificationCreateRunLoopSource({ _ in
                  Task { @MainActor in PageFrameRate.update() }
              }, nil)?.takeRetainedValue() else { return }
        watching = true
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private static let feature: NSObject? = {
        let list = NSSelectorFromString("_features")
        let type: AnyObject = WKPreferences.self
        guard type.responds(to: list), let all = type.perform(list)?.takeUnretainedValue() as? [NSObject] else { return nil }
        return all.first { $0.value(forKey: "key") as? String == "PreferPageRenderingUpdatesNear60FPSEnabled" }
    }()

    private static func enable(_ preferences: WKPreferences) {
        let get = NSSelectorFromString("_isEnabledForFeature:")
        guard let feature, preferences.responds(to: get) else { return }
        typealias Getter = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
        guard unsafeBitCast(preferences.method(for: get), to: Getter.self)(preferences, get, feature) else { return }
        set(false, in: preferences)
        changed.add(preferences)
    }

    private static func set(_ enabled: Bool, in preferences: WKPreferences) {
        let selector = NSSelectorFromString("_setEnabled:forFeature:")
        guard let feature, preferences.responds(to: selector) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool, AnyObject) -> Void
        unsafeBitCast(preferences.method(for: selector), to: Setter.self)(preferences, selector, enabled, feature)
    }
}
#endif

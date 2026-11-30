import AppKit
import BrowserCore

// Read-only AppleScript interface adapted from Search (MIT; see THIRD-PARTY-NOTICES.md).
// Private tabs and private Spaces never appear in the scriptable collection.
@MainActor
@objc(ArkScriptTab)
final class ArkScriptTab: NSObject {
    private let tab: BrowserTab
    private let index: Int
    private weak var window: NSWindow?

    init(_ tab: BrowserTab, index: Int, window: NSWindow) {
        self.tab = tab
        self.index = index
        self.window = window
    }

    private var visible: Bool {
        guard let window else { return false }
        return ArkScripting.tabs(in: window).contains { $0 === tab }
    }

    @objc var url: String {
        guard visible, let url = tab.url,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "" }
        components.user = nil
        components.password = nil
        return components.url?.absoluteString ?? ""
    }

    @objc var name: String { visible ? tab.title : "" }

    override var objectSpecifier: NSScriptObjectSpecifier? {
        guard visible, let window, let container = window.objectSpecifier,
              let description = container.keyClassDescription else { return nil }
        return NSIndexSpecifier(containerClassDescription: description, containerSpecifier: container,
                                key: "arkScriptTabs", index: index)
    }
}

@MainActor
private enum ArkScripting {
    static func browser(in window: NSWindow) -> Browser? {
        (NSApp.delegate as? AppDelegate)?.library.window(for: window)
    }

    static func tabs(in window: NSWindow) -> [BrowserTab] {
        guard let browser = browser(in: window), !browser.currentSpace.isPrivate else { return [] }
        return browser.currentSpace.allTabs.filter { !$0.isPrivate && browser.lists($0) }
    }

    static func front(in window: NSWindow) -> (Browser, BrowserTab, Int)? {
        guard let browser = browser(in: window), !browser.currentSpace.isPrivate,
              let tab = browser.currentTab, !tab.isPrivate,
              let index = tabs(in: window).firstIndex(where: { $0 === tab }) else { return nil }
        return (browser, tab, index)
    }
}

extension NSWindow {
    @MainActor @objc var arkScriptTabs: [ArkScriptTab] {
        ArkScripting.tabs(in: self).enumerated().map { ArkScriptTab($0.element, index: $0.offset, window: self) }
    }

    @MainActor @objc var arkScriptCurrentTab: ArkScriptTab? {
        ArkScripting.front(in: self).map { ArkScriptTab($0.1, index: $0.2, window: self) }
    }

    @MainActor @objc var arkScriptSpace: String? {
        ArkScripting.front(in: self).map { $0.0.currentSpace.name }
    }

    @MainActor @objc var arkScriptProfile: String? {
        guard let browser = ArkScripting.front(in: self)?.0 else { return nil }
        guard let id = browser.currentSpace.websiteProfileID else { return "Default" }
        return browser.library.settings.websiteProfiles.first { $0.id == id }?.name
    }
}

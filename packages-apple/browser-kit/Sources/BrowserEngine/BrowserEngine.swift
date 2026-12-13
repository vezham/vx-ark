import Foundation
import CoreGraphics
import Observation
#if canImport(AppKit)
import AppKit
/// The view an engine draws its page into.
public typealias PlatformView = NSView
#elseif canImport(UIKit)
import UIKit
public typealias PlatformView = UIView
#endif

// MARK: - Engine

/// A web engine the browser can run on.
///
/// The app never talks to WKWebView (or any other engine) directly. It asks the engine for pages,
/// shows each page's `view`, and answers the page's questions through `EnginePageDelegate`. That
/// keeps tabs, spaces, suggestions and every bit of UI engine-neutral, so another engine can be
/// added beside WebKit without touching them. See Apple Docs under /docs/ark/engines.
@MainActor
public protocol BrowserEngine: AnyObject {
    /// Name, version and what this engine can do. The UI hides features an engine doesn't offer.
    var info: EngineInfo { get }

    /// Makes a page. With `options.sessionState`, the page comes back with its back/forward list;
    /// otherwise it loads `options.url`, if there is one.
    func makePage(options: PageOptions, delegate: any EnginePageDelegate) -> any EnginePage

    /// Applies ad, tracker and cookie-banner blocking to every page, now and later.
    func applyBlocking(_ configuration: BlockingConfiguration) async

    /// Fetches newer blocking rules if they're due (or `force`). Returns when the rules last changed.
    func updateBlockingRules(force: Bool) async throws -> Date?

    /// Forgets cookies and site storage for a profile.
    func clearWebsiteData(for profile: BrowsingProfile) async
    func clearCache(for profile: BrowsingProfile) async

    /// Clears a named profile's persistent store and releases its cached configuration after its pages close.
    func deleteWebsiteDataStore(for profile: BrowsingProfile) async

    /// Cookies that a request to `url` would carry from this browsing profile. Consumers must keep
    /// them in memory and send them only back to the same origin; this exists for signed-in site
    /// integrations such as a Space's GitHub Live Folder, never for persistence or analytics.
    func cookies(for profile: BrowsingProfile, url: URL) async -> [HTTPCookie]

    /// The Mac click modifier that opens a link in a temporary preview.
    var linkPreviewModifier: LinkPreviewModifier { get set }

    /// Throws away everything the ephemeral (private) profile stored. Its pages must be closed first.
    func resetEphemeralProfile()

    /// Where downloads are saved.
    var downloadsDirectory: URL { get set }

    /// Developer tools on every page (with `.developerTools`): Inspect Element in the context menu.
    var developerToolsEnabled: Bool { get set }

    // Extensions (with `.webExtensions`). Engines without them keep the defaults below.

    /// The extensions running now, in toolbar order.
    var extensions: [EngineExtension] { get }
    /// The app's windows and tabs, as extensions see them. Set before loading extensions.
    var extensionHost: (any EngineExtensionHost)? { get set }
    /// Finds and starts the extensions installed on this machine. Returns what couldn't load, for logs.
    func loadInstalledExtensions() async -> [String]
    /// Unpacked extensions in `folders` (Ark's store installs, folders the user picked), and with
    /// `includeApps` the Safari extensions inside installed apps.
    func loadInstalledExtensions(folders: [ExtensionFolder], includeApps: Bool) async -> [String]
    /// Stops every extension.
    func unloadExtensions()
    /// Whether an extension may inspect private tabs. Engines default to no private access.
    func extensionAllowedInPrivate(id: String) -> Bool
    @discardableResult func setExtension(id: String, allowedInPrivate: Bool) -> String?
    /// Forgets permissions retained for an extension that is removed.
    func forgetExtension(id: String)
    /// The extension's toolbar button was clicked. Its popup, if it has one, appears at `anchor`.
    func performAction(extensionID: String, for page: (any EnginePage)?, anchor: PlatformView?)
    /// An extension's toolbar action as it stands for `page`: its label, badge and icon there.
    func extensionActionState(extensionID: String, for page: (any EnginePage)?) -> EngineActionState?
    /// A tab came to the front of its window, or its window came to the front.
    func pageDidBecomeActive(_ page: any EnginePage)
    /// A tab's pinned state changed through the browser or an extension.
    func pagePinDidChange(_ page: any EnginePage)
}

public extension BrowserEngine {
    func deleteWebsiteDataStore(for profile: BrowsingProfile) async {}
    func cookies(for profile: BrowsingProfile, url: URL) async -> [HTTPCookie] { [] }
    var linkPreviewModifier: LinkPreviewModifier { get { .defaultValue } set {} }
    var extensions: [EngineExtension] { [] }
    var extensionHost: (any EngineExtensionHost)? { get { nil } set {} }
    func loadInstalledExtensions() async -> [String] { [] }
    func loadInstalledExtensions(folders: [ExtensionFolder], includeApps: Bool) async -> [String] {
        guard includeApps else { return [] }
        return await loadInstalledExtensions()
    }
    func unloadExtensions() {}
    func extensionAllowedInPrivate(id: String) -> Bool { false }
    @discardableResult func setExtension(id: String, allowedInPrivate: Bool) -> String? { nil }
    func forgetExtension(id: String) {}
    func performAction(extensionID: String, for page: (any EnginePage)?, anchor: PlatformView?) {}
    func extensionActionState(extensionID: String, for page: (any EnginePage)?) -> EngineActionState? { nil }
    func pageDidBecomeActive(_ page: any EnginePage) {}
    func pagePinDidChange(_ page: any EnginePage) {}
}

public enum LinkPreviewModifier: String, CaseIterable, Identifiable, Sendable {
    case option
    case shift
    case optionShift
    case optionCommand
    case disabled

    public static let defaultValue: Self = .shift

    public var id: Self { self }
    public var title: String {
        switch self {
        case .option: "Option-click"
        case .shift: "Shift-click"
        case .optionShift: "Option-Shift-click"
        case .optionCommand: "Option-Command-click"
        case .disabled: "Off"
        }
    }
}

// MARK: - Extensions

/// A browser extension, for the toolbar and Settings.
public struct EngineExtension: Identifiable {
    /// Stable across launches, e.g. the extension's bundle identifier.
    public let id: String
    public let name: String
    public let version: String
    public let icon: CGImage?
    /// It has a toolbar button (a browser action).
    public let hasAction: Bool
    /// A page for Ark's right panel (Chrome's side panel, Firefox's sidebar), if it has one.
    public let panelURL: URL?
    /// Its settings page (`options_ui` or `options_page`), if it has one.
    public let optionsURL: URL?
    /// A new-tab replacement advertised by the extension, if any.
    public let newTabURL: URL?

    public init(id: String, name: String, version: String, icon: CGImage?, hasAction: Bool, panelURL: URL? = nil,
                optionsURL: URL? = nil, newTabURL: URL? = nil) {
        self.optionsURL = optionsURL
        self.newTabURL = newTabURL
        self.id = id
        self.name = name
        self.version = version
        self.icon = icon
        self.hasAction = hasAction
        self.panelURL = panelURL
    }
}

/// An unpacked extension for the engine to load: a folder with a manifest.json.
public struct ExtensionFolder: Sendable, Hashable {
    /// Stable id, e.g. "chrome:<extension id>". The engine uses it as the extension's unique identifier.
    public let id: String
    public let url: URL
    /// A verified store publisher or a path-derived unpacked extension ID.
    public let nativeMessagingID: String?

    public init(id: String, url: URL, nativeMessagingID: String? = nil) {
        self.id = id
        self.url = url
        self.nativeMessagingID = nativeMessagingID
    }
}

/// One window as extensions see it: its tabs' pages in order and the one in front.
public struct EngineWindowInfo {
    public let id: UUID
    public let pages: [any EnginePage]
    public let activePage: (any EnginePage)?
    public let isFocused: Bool
    public let isPrivate: Bool
    /// In screen coordinates.
    public let frame: CGRect

    public init(id: UUID, pages: [any EnginePage], activePage: (any EnginePage)?, isFocused: Bool, isPrivate: Bool, frame: CGRect) {
        self.id = id
        self.pages = pages
        self.activePage = activePage
        self.isFocused = isFocused
        self.isPrivate = isPrivate
        self.frame = frame
    }
}

public struct EngineClosedSession: Sendable {
    public let id: UUID
    public let url: URL
    public let title: String
    public let index: Int
    public let closedAt: Date

    public init(id: UUID, url: URL, title: String, index: Int, closedAt: Date) {
        self.id = id; self.url = url; self.title = title; self.index = index; self.closedAt = closedAt
    }
}

public struct EngineHistoryEntry: Sendable {
    public let url: URL
    public let title: String
    public let visitCount: Int
    public let lastVisit: Date
    public init(url: URL, title: String, visitCount: Int, lastVisit: Date) {
        self.url = url; self.title = title; self.visitCount = visitCount; self.lastVisit = lastVisit
    }
}

public enum EngineHistoryMutation: Sendable {
    case add(URL)
    case removeURL(URL)
    case removeRange(Date, Date)
    case removeAll
}

/// The app's side of extensions: its windows and tabs, and what extensions may do with them.
@MainActor
public protocol EngineExtensionHost: AnyObject {
    /// Open windows, the focused one first.
    var extensionWindows: [EngineWindowInfo] { get }
    /// Installed extension details used by chrome.management. Includes disabled catalog entries.
    var extensionManagementEntries: [EngineExtensionManagementEntry] { get }
    /// Downloads visible to extensions; private-tab downloads are excluded by the host.
    var extensionDownloadItems: [EngineDownload] { get }
    /// Search using the browser's selected engine, from an eligible ordinary window.
    func searchFromExtension(_ text: String, disposition: String) -> Bool
    func extensionSearchURL(_ text: String) -> URL?
    var extensionClosedSessions: [EngineClosedSession] { get }
    func restoreExtensionSession(_ id: UUID?) -> EngineClosedSession?
    func extensionTopSites() async -> [(url: URL, title: String)]
    func extensionHistory(text: String, start: Date, end: Date, limit: Int) async -> [EngineHistoryEntry]
    func mutateExtensionHistory(_ mutation: EngineHistoryMutation) async -> Bool
    /// Read the current ordinary profile's bookmark tree for an authorized extension.
    func extensionBookmarks(action: String, query: [String: Any]) -> Any?
    func extensionReadingList(action: String, query: [String: Any]) -> Any?
    /// Clear supported data from the active ordinary profile only.
    func removeExtensionBrowsingData(types: Set<String>, since: Date) async -> Bool
    func focusExtensionWindow(_ id: UUID)
    /// A new tab, in `windowID` or the focused window. Returns its page.
    func openExtensionTab(url: URL?, windowID: UUID?, active: Bool) -> (any EnginePage)?
    func openExtensionTab(url: URL?, windowID: UUID?, active: Bool, pinned: Bool) -> (any EnginePage)?
    func isExtensionTabPinned(_ page: any EnginePage) -> Bool
    func setExtensionTabPinned(_ page: any EnginePage, pinned: Bool) -> Bool
    func activateExtensionTab(_ page: any EnginePage)
    func closeExtensionTab(_ page: any EnginePage)
    /// An extension changed its toolbar action (badge, icon, label) for some page.
    func extensionActionsDidChange()
    /// `chrome.sidePanel.open`, or a toolbar click with `openPanelOnActionClick`: show the extension's
    /// side panel page. False if it has none.
    func showExtensionPanel(extensionID: String, pageURL: URL?) -> Bool
    func openExtensionPanels(extensionID: String) -> [URL]
}

public extension EngineExtensionHost {
    func openExtensionTab(url: URL?, windowID: UUID?, active: Bool, pinned: Bool) -> (any EnginePage)? {
        guard !pinned else { return nil }
        return openExtensionTab(url: url, windowID: windowID, active: active)
    }
    func isExtensionTabPinned(_ page: any EnginePage) -> Bool { false }
    func setExtensionTabPinned(_ page: any EnginePage, pinned: Bool) -> Bool { false }
    var extensionManagementEntries: [EngineExtensionManagementEntry] { [] }
    var extensionDownloadItems: [EngineDownload] { [] }
    func searchFromExtension(_ text: String, disposition: String) -> Bool { false }
    func extensionSearchURL(_ text: String) -> URL? { nil }
    var extensionClosedSessions: [EngineClosedSession] { [] }
    func restoreExtensionSession(_ id: UUID?) -> EngineClosedSession? { nil }
    func extensionTopSites() async -> [(url: URL, title: String)] { [] }
    func extensionHistory(text: String, start: Date, end: Date, limit: Int) async -> [EngineHistoryEntry] { [] }
    func mutateExtensionHistory(_ mutation: EngineHistoryMutation) async -> Bool { false }
    func extensionBookmarks(action: String, query: [String: Any]) -> Any? { nil }
    func extensionReadingList(action: String, query: [String: Any]) -> Any? { nil }
    func removeExtensionBrowsingData(types: Set<String>, since: Date) async -> Bool { false }
    func extensionActionsDidChange() {}
    func showExtensionPanel(extensionID: String, pageURL: URL? = nil) -> Bool { false }
    func openExtensionPanels(extensionID: String) -> [URL] { [] }
}

/// Manifest-derived details needed by Chrome's `management` API. The WebKit engine overlays live
/// context metadata for enabled extensions and merges these records so disabled installs remain
/// discoverable to an extension that requested the `management` permission.
public struct EngineExtensionManagementEntry: Sendable {
    public let id: String
    public let name: String
    public let shortName: String
    public let version: String
    public let versionName: String?
    public let description: String
    public let enabled: Bool
    public let installType: String
    public let permissions: [String]
    public let hostPermissions: [String]
    public let homepageURL: String?
    public let optionsURL: String?
    public let offlineEnabled: Bool
    public let iconDataURL: String?

    public init(id: String, name: String, shortName: String? = nil, version: String, versionName: String? = nil,
                description: String = "", enabled: Bool = true,
                installType: String = "normal", permissions: [String] = [], hostPermissions: [String] = [],
                homepageURL: String? = nil, optionsURL: String? = nil, offlineEnabled: Bool = false,
                iconDataURL: String? = nil) {
        self.id = id
        self.name = name
        self.shortName = shortName ?? name
        self.version = version
        self.versionName = versionName
        self.description = description
        self.enabled = enabled
        self.installType = installType
        self.permissions = permissions
        self.hostPermissions = hostPermissions
        self.homepageURL = homepageURL
        self.optionsURL = optionsURL
        self.offlineEnabled = offlineEnabled
        self.iconDataURL = iconDataURL
    }
}

/// An extension's toolbar action for one page.
public struct EngineActionState: Equatable {
    public var label: String
    /// Chrome's badge, e.g. a blocked count.
    public var badgeText: String
    /// The badge changed and the user hasn't opened the popup since.
    public var hasUnreadBadge: Bool
    public var isEnabled: Bool
    public var icon: CGImage?

    public init(label: String, badgeText: String, hasUnreadBadge: Bool, isEnabled: Bool, icon: CGImage?) {
        self.label = label
        self.badgeText = badgeText
        self.hasUnreadBadge = hasUnreadBadge
        self.isEnabled = isEnabled
        self.icon = icon
    }

    /// The extension has something for this page: a badge, or one the user hasn't seen.
    public var hasSomethingForPage: Bool { hasUnreadBadge || !badgeText.isEmpty }
}

public struct EngineInfo: Sendable, Equatable {
    /// Stable identifier, e.g. "webkit". Saved with session state so a page is only ever
    /// restored by the engine that made it.
    public let id: String
    /// Shown in Settings, e.g. "WebKit".
    public let name: String
    public let version: String
    public let capabilities: EngineCapabilities

    public init(id: String, name: String, version: String, capabilities: EngineCapabilities) {
        self.id = id
        self.name = name
        self.version = version
        self.capabilities = capabilities
    }
}

/// What an engine supports. Features the app offers are gated on these, never on the engine's id.
public struct EngineCapabilities: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Declarative ad/tracker blocking (WebKit content rule lists, Chromium's declarativeNetRequest).
    public static let contentBlocking = Self(rawValue: 1 << 0)
    /// Scripts injected into pages in an isolated world (cookie banners, Reader).
    public static let isolatedScripts = Self(rawValue: 1 << 1)
    /// Back/forward list and scroll positions can be saved and restored.
    public static let sessionRestore = Self(rawValue: 1 << 2)
    public static let pageZoom = Self(rawValue: 1 << 3)
    public static let findInPage = Self(rawValue: 1 << 4)
    /// The page can be inspected with developer tools.
    public static let developerTools = Self(rawValue: 1 << 5)
    /// Passkeys and security keys (WebAuthn). WebKit needs Apple's browser entitlement for this.
    public static let passkeys = Self(rawValue: 1 << 6)
    /// Chrome Web Store extensions. No engine offers this yet; a Chromium engine could.
    public static let chromeExtensions = Self(rawValue: 1 << 7)
    /// Safari Web Extensions.
    public static let webExtensions = Self(rawValue: 1 << 8)
}

/// Which cookie jar and storage a page uses.
public enum BrowsingProfile: Hashable, Sendable {
    /// Saved between launches.
    case standard
    /// Persistent website data shared by pages assigned the same identifier.
    case named(UUID)
    /// In memory, shared by every private page, gone once they all close.
    case ephemeral
}

public struct PageOptions: Sendable {
    public var profile: BrowsingProfile
    public var url: URL?
    /// What `EnginePage.sessionState()` returned for this tab earlier.
    public var sessionState: Data?
    /// Off for pages the app renders itself, like Reader, so nothing on them can run.
    public var suppressAutomaticFocus: Bool = false
    public var allowsJavaScript: Bool

    public init(profile: BrowsingProfile = .standard, url: URL? = nil, sessionState: Data? = nil,
                allowsJavaScript: Bool = true) {
        self.profile = profile
        self.url = url
        self.sessionState = sessionState
        self.allowsJavaScript = allowsJavaScript
    }
}

/// Blocking settings, in engine-neutral terms. Rule groups are named by the app ("ads", "privacy"…);
/// each engine maps them to its own rule format.
public struct BlockingConfiguration: Sendable, Equatable {
    public var isEnabled: Bool
    public var ruleGroups: Set<String>
    /// Hosts where nothing is blocked.
    public var allowlist: Set<String>
    public var declineCookieBanners: Bool
    /// Tell sites not to sell or share data (Global Privacy Control, `navigator.globalPrivacyControl`).
    public var globalPrivacyControl: Bool

    public init(isEnabled: Bool, ruleGroups: Set<String>, allowlist: Set<String>, declineCookieBanners: Bool,
                globalPrivacyControl: Bool = false) {
        self.isEnabled = isEnabled
        self.ruleGroups = ruleGroups
        self.allowlist = allowlist
        self.declineCookieBanners = declineCookieBanners
        self.globalPrivacyControl = globalPrivacyControl
    }
}

// MARK: - Page

/// One web page: what a tab shows. Made by `BrowserEngine.makePage`.
@MainActor
public protocol EnginePage: AnyObject {
    var id: UUID { get }
    /// Live state for the UI to observe.
    var state: PageState { get }
    /// The view to put on screen. A page has one view; moving it between windows is fine.
    var view: PlatformView { get }
    var delegate: (any EnginePageDelegate)? { get set }

    func load(_ url: URL)
    /// Shows HTML the app made (Reader). Relative links resolve against `baseURL`.
    func loadHTML(_ html: String, baseURL: URL?)
    func reload()
    /// Reloads without the cache, and asks the navigation policy again.
    func reloadFromOrigin()
    func stopLoading()
    func goBack()
    func goForward()

    /// Whether the engine can pause and resume all media in a background page.
    var supportsBackgroundPlaybackControl: Bool { get }
    func setBackgroundPlaybackPaused(_ paused: Bool)
    /// Relinquishes the sidebar's pause while leaving current media paused.
    func handoffBackgroundPlayback()

    /// Page zoom, 1 = 100%.
    var zoom: Double { get set }
    /// Nil uses the engine's own user agent.
    var customUserAgent: String? { get set }

    /// Highlights the next match. Returns false when there isn't one.
    func find(_ text: String, backwards: Bool) async -> Bool
    /// Which match the last `find` landed on, out of how many. Nil when the engine can't tell.
    func findMatches(_ text: String) async -> FindMatches?
    func clearFind()

    /// Back/forward list and scroll position, for `PageOptions.sessionState`.
    func sessionState() -> Data?

    /// Runs a script body (it may `return` and `await`) in an isolated world, out of the page's reach.
    /// The world named "page" is the page's own, for developer tools on your own sites.
    func evaluate(_ body: String, inWorld world: String) async throws -> Any?

    /// A picture of the visible page.
    func snapshot() async -> CGImage?

    /// Stops everything and lets go of the engine's resources.
    func close()
}

/// What the browser chrome shows about a page. Engines update it on the main actor.
@MainActor @Observable
public final class PageState {
    public var url: URL?
    public var title = ""
    public var progress: Double = 0
    public var isLoading = false
    public var canGoBack = false
    public var canGoForward = false
    /// Every resource arrived over an encrypted connection.
    public var isSecure = false
    /// Site preference for Dark Pages: nil follows automatic detection.
    public var darkPageChoice: Bool?
    /// The colour the page wants around it (`<meta name="theme-color">`), if any.
    public var themeColor: CGColor?
    /// The page has the camera or microphone on right now (a call): closing it, or quitting, ends that.
    public var isCapturingMedia = false
    /// The camera or microphone is on (muted counts: the call is still going).
    public var isCapturing = false
    /// The camera alone, and the microphone alone, for the call badge.
    public var camera: CaptureState = .off
    public var microphone: CaptureState = .off
    /// At least one frame is playing media, including muted playback.
    public var isPlayingMedia = false
    /// Audio or video is playing with sound.
    public var isPlayingAudio = false
    public var isBackgroundPlaybackPaused = false
    /// Someone typed into a field on the page and it still holds text.
    public var hasUnsavedInput = false
    /// A text-editable element currently has focus in this page or one of its frames.
    public var isEditingText = false

    /// Unloading the page now would cut off a call, the music or a draft.
    public var isBusy: Bool { isCapturing || isPlayingAudio || isBackgroundPlaybackPaused || hasUnsavedInput }

    public init() {}
}

/// A camera or microphone, as the page has it.
public enum CaptureState: Sendable {
    case off, on, muted
}

// MARK: - Delegate

/// The app's side of a page: decisions, dialogs and events. Every method has a sensible default,
/// so a minimal host only implements what it needs.
@MainActor
public protocol EnginePageDelegate: AnyObject {
    /// Restrict display capture from this presentation to a user-selected window.
    var limitsCaptureToWindow: Bool { get }
    /// Every navigation asks first. Main-frame and sub-frame alike.
    func page(_ page: any EnginePage, decide request: NavigationRequest) async -> NavigationDecision
    /// A new main-frame provisional navigation has started; server redirects retain that navigation.
    func pageDidStartNavigation(_ page: any EnginePage)
    func page(_ page: any EnginePage, didCommit url: URL?)
    func page(_ page: any EnginePage, didFinish url: URL, title: String)
    /// The page never arrived. Cancellations are filtered out already.
    func page(_ page: any EnginePage, didFailWith error: NSError)
    /// The page's process crashed or was killed.
    func pageContentProcessDidTerminate(_ page: any EnginePage)

    /// The page opened a window (target=_blank, window.open). Return a delegate to keep the new
    /// page, which keeps `window.opener` working, or nil to block it. The host must hold on to `popup`.
    func page(_ page: any EnginePage, openedPopup popup: any EnginePage, url: URL?) -> (any EnginePageDelegate)?
    /// Popup metadata is provided to hosts that need a specialized window. The default keeps
    /// existing popup delegates working unchanged.
    func page(_ page: any EnginePage, openedPopup popup: any EnginePage, request: PopupRequest) -> (any EnginePageDelegate)?
    /// Request a popup without Ark's injected scripts or extension integration.
    func page(_ page: any EnginePage, isolatePopup request: PopupRequest) -> Bool
    /// The page called window.close().
    /// The containing app supplies the window actions available to a visible page.
    func linkWindowHandler(for page: any EnginePage, kind: LinkWindowKind) -> ((URL) -> Void)?
    func pageDidRequestClose(_ page: any EnginePage)
    /// The system PiP close control is returning this page to inline playback.
    func pageWillReturnFromPictureInPicture(_ page: any EnginePage)

    func page(_ page: any EnginePage, show dialog: EngineDialog) async -> EngineDialogResponse
    func page(_ page: any EnginePage, requestPermission permission: EnginePermission, host: String) async -> Bool
    /// A certificate the system rejected. True only for an explicit, exact-certificate exception.
    func page(_ page: any EnginePage, trusts certificate: ServerCertificate) -> Bool
    /// `<input type=file>`. Nil cancels.
    func page(_ page: any EnginePage, chooseFiles request: FileChooserRequest) async -> [URL]?
    func page(_ page: any EnginePage, didStartDownload download: EngineDownload)
    /// The cookie-banner script declined a banner on this page.
    func pageDidDeclineCookieBanner(_ page: any EnginePage)
    /// Deliver a notification from a page that has been granted permission.
    func page(_ page: any EnginePage, showNotification notification: WebNotification) async -> Bool
    /// Remove a notification previously delivered by the page.
    func page(_ page: any EnginePage, closeNotification id: String, tag: String?)
    /// A sign-in field in the main frame or a same-origin subframe; rect uses main viewport CSS pixels.
    func page(_ page: any EnginePage, didFocusSignInField rect: CGRect, frameID: String?, usernameOnly: Bool)
    /// A contact field in the main frame, in viewport CSS pixels.
    func page(_ page: any EnginePage, didFocusContactField rect: CGRect)
    /// Whether an active page may lock the pointer after a trusted interaction.
    func pageRequestsPointerLock(_ page: any EnginePage, recentInteraction: Bool) -> Bool
    func pageDidLosePointerLock(_ page: any EnginePage)
    /// A main-frame sign-in submitted by the person, held only for a possible save prompt.
    func page(_ page: any EnginePage, didSubmitPassword username: String, password: String, origin: URL)
    /// The username step of a multi-page sign-in, held briefly in memory.
    func page(_ page: any EnginePage, didSubmitUsername username: String, origin: URL)
    func pagePasswordFormSettled(_ page: any EnginePage)
}

/// A notification from a web page. The host is derived from the page's security origin.
public struct WebNotification: Sendable, Equatable {
    public let id: String
    public let title: String
    public let body: String
    public let host: String
    public let tag: String?
    public let silent: Bool

    public init(id: String, title: String, body: String, host: String, tag: String?, silent: Bool) {
        self.id = id
        self.title = title
        self.body = body
        self.host = host
        self.tag = tag
        self.silent = silent
    }
}

/// Optional engine support for site-notification permission state and click events.
@MainActor public protocol WebNotificationsConfigurable: AnyObject {
    var notificationPermissions: [String: Bool] { get set }
    func notificationClicked(_ id: String, on page: any EnginePage)
}

/// Find on page progress: the current match (1-based, 0 if unknown) and how many there are.
public struct FindMatches: Sendable, Equatable {
    public var current: Int
    public var total: Int
    /// Counting stopped at `total`; there may be more.
    public var capped: Bool

    public init(current: Int, total: Int, capped: Bool) {
        self.current = current
        self.total = total
        self.capped = capped
    }
}

public extension EnginePage {
    func findMatches(_ text: String) async -> FindMatches? { nil }
    var supportsBackgroundPlaybackControl: Bool { false }
    func setBackgroundPlaybackPaused(_ paused: Bool) {}
    func handoffBackgroundPlayback() {}
}

public extension EnginePageDelegate {
    func page(_ page: any EnginePage, decide request: NavigationRequest) async -> NavigationDecision { .allow }
    func pageDidStartNavigation(_ page: any EnginePage) {}
    func page(_ page: any EnginePage, didCommit url: URL?) {}
    func page(_ page: any EnginePage, didFinish url: URL, title: String) {}
    func page(_ page: any EnginePage, didFailWith error: NSError) {}
    func pageContentProcessDidTerminate(_ page: any EnginePage) { page.reload() }
    func page(_ page: any EnginePage, openedPopup popup: any EnginePage, url: URL?) -> (any EnginePageDelegate)? { nil }
    func page(_ page: any EnginePage, openedPopup popup: any EnginePage, request: PopupRequest) -> (any EnginePageDelegate)? {
        self.page(page, openedPopup: popup, url: request.url)
    }
    func page(_ page: any EnginePage, isolatePopup request: PopupRequest) -> Bool { false }
    func linkWindowHandler(for page: any EnginePage, kind: LinkWindowKind) -> ((URL) -> Void)? { nil }
    func pageDidRequestClose(_ page: any EnginePage) {}
    func pageWillReturnFromPictureInPicture(_ page: any EnginePage) {}
    func page(_ page: any EnginePage, show dialog: EngineDialog) async -> EngineDialogResponse { .cancel }
    var limitsCaptureToWindow: Bool { false }
    func page(_ page: any EnginePage, requestPermission permission: EnginePermission, host: String) async -> Bool { false }
    func page(_ page: any EnginePage, trusts certificate: ServerCertificate) -> Bool { false }
    func page(_ page: any EnginePage, chooseFiles request: FileChooserRequest) async -> [URL]? { nil }
    func page(_ page: any EnginePage, didStartDownload download: EngineDownload) {}
    func pageDidDeclineCookieBanner(_ page: any EnginePage) {}
    func page(_ page: any EnginePage, showNotification notification: WebNotification) async -> Bool { false }
    func page(_ page: any EnginePage, closeNotification id: String, tag: String?) {}
    func page(_ page: any EnginePage, didFocusSignInField rect: CGRect, frameID: String?, usernameOnly: Bool) {}
    func page(_ page: any EnginePage, didFocusContactField rect: CGRect) {}
    func pageRequestsPointerLock(_ page: any EnginePage, recentInteraction: Bool) -> Bool { false }
    func pageDidLosePointerLock(_ page: any EnginePage) {}
    func page(_ page: any EnginePage, didSubmitPassword username: String, password: String, origin: URL) {}
    func page(_ page: any EnginePage, didSubmitUsername username: String, origin: URL) {}
    func pagePasswordFormSettled(_ page: any EnginePage) {}
}

public enum LinkWindowKind: Sendable { case browser, compact }

public struct PopupRequest: Sendable {
    public let url: URL?
    public let sourceIsMainFrame: Bool
    /// The initiating frame's serialized security origin, if WebKit provides one.
    public let sourceOrigin: String?
    /// A recent trusted main-frame interaction from the same origin, consumed once.
    public let hasRecentMainFrameInteraction: Bool
    /// The user selected the page menu's Open Link in Split View action.
    public let wantsSplit: Bool
    /// The user selected the link menu's background-tab action.
    public let wantsBackground: Bool
    public let width: Double?
    public let height: Double?

    public init(url: URL?, sourceIsMainFrame: Bool, width: Double?, height: Double?,
                sourceOrigin: String? = nil, hasRecentMainFrameInteraction: Bool = false, wantsSplit: Bool = false,
                wantsBackground: Bool = false) {
        self.url = url
        self.sourceIsMainFrame = sourceIsMainFrame
        self.sourceOrigin = sourceOrigin
        self.hasRecentMainFrameInteraction = hasRecentMainFrameInteraction
        self.wantsSplit = wantsSplit
        self.wantsBackground = wantsBackground
        self.width = width
        self.height = height
    }
}

public struct NavigationRequest: Sendable {
    public enum Kind: Sendable { case link, formSubmit, backForward, reload, other }

    public let url: URL
    public let kind: Kind
    public let isMainFrame: Bool
    /// "GET", "POST"…
    public let method: String
    /// A GET can still carry a body and must not be replayed automatically.
    public let hasBody: Bool
    /// A recent trusted interaction permits this frame to request an app handoff.
    public let permitsFrameHandoff: Bool
    public let sourceIsMainFrame: Bool
    public let formSourceURL: URL?
    /// Cmd-click or a middle click on a link: the user wants it in a new tab.
    public let wantsNewTab: Bool
    /// Shift was held too, so the new tab should come to the front.
    public let wantsForeground: Bool
    /// Any standard mouse modifier was held, including Shift/Option-only link actions.
    public let hasModifiers: Bool
    /// The configured modified click on a link: the user wants a quick look (Glance) without leaving the page.
    public let wantsGlance: Bool
    /// An opted-in Option-click should open a link beside its source.
    public let wantsSplit: Bool
    /// The user selected Open Link in Private Tab.
    public let wantsPrivate: Bool

    public init(url: URL, kind: Kind, isMainFrame: Bool, method: String, hasBody: Bool = false, permitsFrameHandoff: Bool = false,
                sourceIsMainFrame: Bool = true, formSourceURL: URL? = nil,
                wantsNewTab: Bool = false, wantsForeground: Bool = false,
                wantsGlance: Bool = false, wantsSplit: Bool = false, wantsPrivate: Bool = false, hasModifiers: Bool = false) {
        self.url = url
        self.kind = kind
        self.isMainFrame = isMainFrame
        self.method = method
        self.hasBody = hasBody
        self.permitsFrameHandoff = permitsFrameHandoff
        self.sourceIsMainFrame = sourceIsMainFrame
        self.formSourceURL = formSourceURL
        self.wantsNewTab = wantsNewTab
        self.wantsForeground = wantsForeground
        self.wantsGlance = wantsGlance
        self.wantsSplit = wantsSplit
        self.wantsPrivate = wantsPrivate
        self.hasModifiers = hasModifiers
    }
}

public enum NavigationDecision: Sendable, Equatable {
    case allow
    case cancel
    /// Load this URL instead (e.g. with tracking parameters removed).
    case redirect(URL)
    /// Save the response as a file.
    case download
    /// Allow, asking for the site's desktop or mobile layout and this user agent (nil = default).
    case allowWith(desktopMode: Bool, userAgent: String?)
}

public enum EngineDialog: Sendable, Equatable {
    case alert(host: String, message: String)
    case confirm(host: String, message: String)
    case prompt(host: String, message: String, defaultText: String)
    /// HTTP Basic/Digest sign-in.
    case credentials(host: String, realm: String?)
}

public enum EngineDialogResponse: Sendable, Equatable {
    case ok
    case cancel
    case text(String)
    case credentials(user: String, password: String)
}

public enum EnginePermission: String, Sendable, Codable, CaseIterable {
    case camera, microphone, cameraAndMicrophone, location, notifications
    /// Sharing the screen (getDisplayMedia). Asked every time, never remembered.
    case screen

    public var phrase: String {
        switch self {
        case .screen: "share your entire screen"
        case .camera: "use your camera"
        case .microphone: "use your microphone"
        case .cameraAndMicrophone: "use your camera and microphone"
        case .location: "know your location"
        case .notifications: "send notifications"
        }
    }
}

public struct FileChooserRequest: Sendable {
    public let allowsMultiple: Bool
    public let allowsDirectories: Bool
    public init(allowsMultiple: Bool, allowsDirectories: Bool) {
        self.allowsMultiple = allowsMultiple
        self.allowsDirectories = allowsDirectories
    }
}

// MARK: - Downloads

/// A file being saved. Engines create and update it; the app lists it.
@MainActor @Observable
public final class EngineDownload: Identifiable {
    public enum Status: Equatable, Sendable { case running, stopping, stopped, finished, failed(String), cancelled }

    public let id = UUID()
    public var filename: String
    public var sourceURL: URL?
    public var finalURL: URL?
    public var mimeType: String?
    public var fileURL: URL?
    public var progress: Double = 0
    public var bytesReceived: Int64 = 0
    /// A negative value means the server hasn't supplied a length.
    public var totalBytes: Int64 = -1
    public var fileSize: Int64 = -1
    public var isPrivate = false
    public var status: Status = .running {
        didSet { if status != oldValue { statusChanged?(oldValue, status) } }
    }
    public let startedAt: Date
    @ObservationIgnored public var cancelHandler: (() -> Void)?
    public var profileID: UUID?
    public var stopHandler: (() -> Void)?
    public var resumeHandler: ((EngineDownload) -> Void)?
    @ObservationIgnored public var retryHandler: ((EngineDownload) -> Void)?
    @ObservationIgnored public var statusChanged: ((Status, Status) -> Void)?

    public init(filename: String, sourceURL: URL?, startedAt: Date = Date()) {
        self.filename = filename
        self.sourceURL = sourceURL
        self.startedAt = startedAt
    }

    public var isActive: Bool { status == .running || status == .stopping }
    public var canStop: Bool { status == .running && stopHandler != nil }
    public var canResume: Bool { !isActive && status != .finished && resumeHandler != nil }

    public func stop() {
        guard canStop, let stopHandler else { return }
        self.stopHandler = nil
        status = .stopping
        stopHandler()
    }

    public func resume() {
        guard canResume, let resumeHandler else { return }
        self.resumeHandler = nil
        status = .running
        resumeHandler(self)
    }

    public func cancel() {
        guard isActive || canResume else { return }
        let cancel = cancelHandler
        cancelHandler = nil
        stopHandler = nil
        resumeHandler = nil
        status = .cancelled
        cancel?()
    }

    public var canRetry: Bool {
        !isActive && !canResume && status != .finished && sourceURL != nil && retryHandler != nil
    }

    /// An explicit restart, never an automatic replay of a request.
    public func retry() {
        guard canRetry, let retryHandler else { return }
        fileURL = nil
        finalURL = nil
        mimeType = nil
        fileSize = -1
        bytesReceived = 0
        totalBytes = -1
        progress = 0
        status = .running
        retryHandler(self)
    }
}

// MARK: - Call audio

/// How Ark processes the microphone on calls (Meet, Zoom, Teams and the like). Settings › Audio.
public struct CallAudioTuning: Codable, Equatable, Sendable {
    public enum Processing: String, Codable, Sendable { case ark, system }
    /// Which inputs of an audio interface make up the mic. Some interfaces put a mic on input 2 only.
    public enum Inputs: String, Codable, Sendable { case mix, first, second }

    /// Ark's own processing (WebRTC's, as in Chrome), or the system's voice processing.
    // Apple's processing unless chosen: calls get Ark's processing from Ark's own WebKit where it runs; the
    // in-page script is the opt-in for Apple's WebKit (older macOS, Intel).
    public var processing: Processing = .system
    public var inputs: Inputs = .mix
    /// -1 off, 0 low, 1 moderate, 2 high, 3 very high.
    public var noiseSuppression: Int = 2
    /// Speaker-to-mic delay hint for the echo canceller, in ms. 0 lets it find the delay itself.
    public var echoDelayMs: Int = 0
    /// Mic level before any processing, in dB.
    public var micLevelDb: Double = 0
    /// Auto gain: how fast it may turn the mic up or down, in dB per second.
    public var gainSpeed: Double = 3
    /// Auto gain: it never lifts background noise above this, in dBFS.
    public var noiseCeilingDb: Double = -50
    public var rumbleFilter = true
    public var typingRemover = false
    /// Automatic mic volume, for sites that ask for it (Meet, Zoom and Teams do).
    public var autoGain = true

    public init() {}

    // Settings saved by older versions lack newer keys: those take their defaults instead of the whole
    // setting being thrown away.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CallAudioTuning()
        processing = try c.decodeIfPresent(Processing.self, forKey: .processing) ?? d.processing
        inputs = try c.decodeIfPresent(Inputs.self, forKey: .inputs) ?? d.inputs
        noiseSuppression = try c.decodeIfPresent(Int.self, forKey: .noiseSuppression) ?? d.noiseSuppression
        echoDelayMs = try c.decodeIfPresent(Int.self, forKey: .echoDelayMs) ?? d.echoDelayMs
        micLevelDb = try c.decodeIfPresent(Double.self, forKey: .micLevelDb) ?? d.micLevelDb
        gainSpeed = try c.decodeIfPresent(Double.self, forKey: .gainSpeed) ?? d.gainSpeed
        noiseCeilingDb = try c.decodeIfPresent(Double.self, forKey: .noiseCeilingDb) ?? d.noiseCeilingDb
        rumbleFilter = try c.decodeIfPresent(Bool.self, forKey: .rumbleFilter) ?? d.rumbleFilter
        typingRemover = try c.decodeIfPresent(Bool.self, forKey: .typingRemover) ?? d.typingRemover
        autoGain = try c.decodeIfPresent(Bool.self, forKey: .autoGain) ?? d.autoGain
    }

    /// What the call audio script reads. Settings › Audio offers the processing, the input, the noise level
    /// (low to high) and auto gain; the rest are fixed at their defaults, whatever an older version saved.
    public var scriptValue: [String: Any] {
        let d = CallAudioTuning()
        return ["inputs": inputs.rawValue, "noise": max(0, min(noiseSuppression, 2)), "autoGain": autoGain,
                "delayMs": d.echoDelayMs, "micLevelDb": d.micLevelDb, "gainSpeed": d.gainSpeed,
                "noiseCeilingDb": d.noiseCeilingDb, "rumble": d.rumbleFilter, "typing": d.typingRemover]
    }
}

/// The latest numbers from a page using call audio, about once a second.
public struct CallAudioStats: Sendable, Equatable {
    public var micDb: Double
    public var gainDb: Double?
    /// How much echo the echo canceller removes, in dB.
    public var echoRemovedDb: Double?
    /// The speaker-to-mic delay the echo canceller measured, in ms.
    public var delayMs: Double?
    /// 0...1: how likely it is that echo still gets through.
    public var echoLeakLikelihood: Double?
    public var engine: String
    public var hasReference: Bool
    public var at: Date

    public init(micDb: Double, gainDb: Double?, echoRemovedDb: Double?, delayMs: Double?, echoLeakLikelihood: Double?,
                engine: String, hasReference: Bool, at: Date = Date()) {
        self.micDb = micDb; self.gainDb = gainDb; self.echoRemovedDb = echoRemovedDb; self.delayMs = delayMs
        self.echoLeakLikelihood = echoLeakLikelihood; self.engine = engine; self.hasReference = hasReference; self.at = at
    }
}

/// Engines that can run Ark's call audio.
@MainActor
public protocol CallAudioConfigurable: AnyObject {
    var callAudio: CallAudioTuning { get set }
    var onCallAudioStats: ((CallAudioStats) -> Void)? { get set }
}

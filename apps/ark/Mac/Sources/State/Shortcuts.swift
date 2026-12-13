import AppKit
import SwiftUI
import BrowserCore

// MARK: - Numbered Space and tab shortcuts

@MainActor
enum NumberedShortcuts {
    /// SwiftUI Commands does not always rebuild its existing NSMenu when AppStorage changes.
    static func refreshMenus() {
        guard let menu = NSApp?.mainMenu else { return }
        for item in menu.item(withTitle: "Tabs")?.submenu?.items ?? [] {
            let number = item.title == "Last Tab" ? 9 : Int(item.title.dropFirst(4))
            guard item.title == "Last Tab" || item.title.hasPrefix("Tab "),
                  let number, (1...9).contains(number) else { continue }
            item.title = number == 9 && !UserDefaults.standard.bool(forKey: Preferences.ninthTabKey) ? "Last Tab" : "Tab \(number)"
            Shortcuts.shared.applyKey(for: ShortcutAction.sidebarItems[number - 1], to: item)
        }
    }
}

// MARK: - Keys

/// One shortcut: a key and its modifiers, as saved and as shown ("⌥⌘↓").
struct KeyCombo: Codable, Hashable, Sendable {
    struct Modifiers: OptionSet, Codable, Hashable, Sendable {
        let rawValue: Int
        static let command = Modifiers(rawValue: 1)
        static let shift = Modifiers(rawValue: 2)
        static let option = Modifiers(rawValue: 4)
        static let control = Modifiers(rawValue: 8)
    }

    /// A character ("t", "[", ".") or a named key ("tab", "left", "down", "return", "delete", "space").
    var key: String
    var modifiers: Modifiers

    init(_ key: String, _ modifiers: Modifiers = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    /// The key pressed, read the same way whatever the keyboard layout's shift does to it, so
    /// ⇧⌘] is "]" with shift rather than "}".
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var m: Modifiers = []
        if flags.contains(.command) { m.insert(.command) }
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.control) { m.insert(.control) }
        let shortcutCharacters = KeyLayout.shortcut(
            event.keyCode, flags: flags,
            typed: event.characters(byApplyingModifiers: [])
        ).lowercased()
        if let named = Self.namedKeyCodes[event.keyCode] {
            key = named
        } else if let ch = shortcutCharacters.first,
                  shortcutCharacters.count == 1, !ch.isWhitespace, !ch.isNewline,
                  ch.unicodeScalars.first.map({ $0.value < 0xF700 }) == true {
            key = String(ch)
        } else {
            return nil
        }
        modifiers = m
    }

    private static let namedKeyCodes: [UInt16: String] = [
        48: "tab", 123: "left", 124: "right", 125: "down", 126: "up",
        36: "return", 76: "return", 51: "delete", 49: "space", 53: "escape", 111: "f12",
    ]

    var display: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        let glyphs = ["tab": "⇥", "left": "←", "right": "→", "up": "↑", "down": "↓",
                      "return": "↩", "delete": "⌫", "space": "Space", "escape": "⎋", "f12": "F12"]
        return s + (glyphs[key] ?? key.uppercased())
    }

    var keyboardShortcut: KeyboardShortcut {
        let named: [String: KeyEquivalent] = [
            "tab": .tab, "left": .leftArrow, "right": .rightArrow, "up": .upArrow, "down": .downArrow,
            "return": .return, "delete": .delete, "space": .space, "escape": .escape,
            "f12": KeyEquivalent(Character(UnicodeScalar(NSF12FunctionKey)!)),
        ]
        var m: EventModifiers = []
        if modifiers.contains(.command) { m.insert(.command) }
        if modifiers.contains(.shift) { m.insert(.shift) }
        if modifiers.contains(.option) { m.insert(.option) }
        if modifiers.contains(.control) { m.insert(.control) }
        return KeyboardShortcut(named[key] ?? KeyEquivalent(Character(key)), modifiers: m)
    }

    /// Kept for macOS and editing everywhere, or fixed in Ark: never offered to an action.
    static var reserved: [KeyCombo: String] {
        var r: [KeyCombo: String] = [:]
        for (k, name) in [("c", "Copy"),
                          ("v", "Paste"), ("x", "Cut"), ("z", "Undo"), ("a", "Select All"), ("`", "Cycle Windows"),
                          ("tab", "Switch Apps")] {
            r[KeyCombo(k)] = name
        }
        r[KeyCombo("z", [.command, .shift])] = "Redo"
        return r
    }
}

// MARK: - Actions

/// A preset is a whole set of keys: Arc's (Ark's own), Chrome's or Safari's.
enum ShortcutPreset: String, CaseIterable, Identifiable, Sendable {
    case ark, chrome, safari
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ark: "Ark"
        case .chrome: "Chrome"
        case .safari: "Safari"
        }
    }
    var summary: String {
        switch self {
        case .ark: "Arc's keys: ⌘D pins a tab, ⌘S shows the sidebar, ⌥⌘↓ moves down your tabs."
        case .chrome: "Chrome's keys: ⌘D adds a favourite, ⌥⌘→ moves between tabs, ⇧⌘R reloads without the cache."
        case .safari: "Safari's keys: ⌘D adds a favourite, ⇧⌘L shows the sidebar, ⌥⌘L opens Downloads."
        }
    }
}

/// Everything in the menus that can have its keys changed. The raw values are the command ids
/// ⌘K uses too, so its rows can show the same keys.
enum ShortcutAction: String, CaseIterable, Identifiable, Sendable {
    // Tabs and windows
    case exitContext = "exit-context"
    case minimizeWindow = "minimize-window", windowFullscreen = "window-fullscreen"
    case preferences = "settings", hideArk = "hide-ark", hideOthers = "hide-others", quit = "quit"
    case sidebarItem1 = "sidebar-item-1"
    case sidebarItem2 = "sidebar-item-2"
    case sidebarItem3 = "sidebar-item-3"
    case sidebarItem4 = "sidebar-item-4"
    case sidebarItem5 = "sidebar-item-5"
    case sidebarItem6 = "sidebar-item-6"
    case sidebarItem7 = "sidebar-item-7"
    case sidebarItem8 = "sidebar-item-8"
    case sidebarItem9 = "sidebar-item-9"
    case chatGPTMessage = "chatgpt-message"
    case newTab = "new-tab", openLocation = "open-location", commands = "commands"
    case newWindow = "new-window", blankWindow = "blank-window", privateTab = "private", littleArk = "little-ark"
    case close, closeWindow = "close-window", reopen, closeOthers = "close-others", clearToday = "clear-today"
    case nextTab = "next-tab", previousTab = "previous-tab", lastUsedTab = "last-used-tab"
    case tabSwitcherForward = "tab-switcher-forward", tabSwitcherBackward = "tab-switcher-backward"
    case revealTabInSidebar = "reveal-tab-in-sidebar"
    case nextTabAlternate = "next-tab-alternate", previousTabAlternate = "previous-tab-alternate"
    case backAlternate = "back-alternate", forwardAlternate = "forward-alternate", inspectorAlternate = "inspector-alternate"
    case recentTabs = "recent-tabs"
    case addSplitPane = "add-split-pane", closeSplitPane = "close-split-pane", separateSplitPane = "separate-split-pane"
    case newEasel = "new-easel", newNote = "new-note", newNoteInSplit = "new-note-in-split"
    case focusPreviousSplitPane = "focus-previous-split-pane", focusNextSplitPane = "focus-next-split-pane"
    case focusSplitPane1 = "focus-split-pane-1", focusSplitPane2 = "focus-split-pane-2"
    case focusSplitPane3 = "focus-split-pane-3", focusSplitPane4 = "focus-split-pane-4"
    case focusOtherSplitPane = "focus-other-split-pane", reverseSplitPanes = "reverse-split-panes"
    case pin, favourite, archive, history, library, resetPinnedTab = "reset-pinned-tab"
    case keepPreview = "keep-preview", previewDestination = "preview-destination"
    case jumpToSelection = "jump-to-selection", findAndReplace = "find-and-replace"
    case renameCurrentTab = "rename-current-tab", findSelection = "find-selection"
    case resetSpacePins = "reset-space-pins"
    case newFolder = "new-folder", newSpace = "new-space"
    case duplicateTab = "duplicate-tab", clearArchive = "clear-archive"
    case collapseFolders = "collapse-folders", expandFolders = "expand-folders", manageSpaces = "manage-spaces"
    case networkInspector = "network-inspector", sharePage = "share-page"
    // Spaces and window
    case changeSpace = "change-space", nextSpace = "next-space", previousSpace = "previous-space"
    case nextProfile = "next-profile", previousProfile = "previous-profile"
    case sidebar, toolbar, panel, notes, downloads, revealCurrentTab = "reveal-current-tab"
    // Page
    case clearCookiesAndRefresh = "clear-cookies-and-refresh"
    case zoomIn = "zoom-in", zoomOut = "zoom-out", zoomReset = "zoom-reset"
    case back, forward, reload, hardReload = "hard-reload", stop
    case find, findNext = "find-next", findPrevious = "find-previous"
    case pasteURLAsNewTab = "paste-url-as-new-tab", pasteMatchStyle = "paste-match-style"
    case copyLink = "copy-link", copyMarkdown = "copy-markdown", copyQuote = "copy-quote"
    case reader, extensionsMenu = "extensions-menu", inspector, viewSource = "view-source", developerMode = "developer-mode", console, inspectElement = "inspect-element"
    case capture, capturePortrait = "capture-portrait", captureFullPage = "capture-full-page", savePage = "save-page", printPage = "print-page", pictureInPicture = "picture-in-picture"

    var id: String { rawValue }

    static let sidebarItems: [Self] = [.sidebarItem1, .sidebarItem2, .sidebarItem3, .sidebarItem4, .sidebarItem5, .sidebarItem6, .sidebarItem7, .sidebarItem8, .sidebarItem9]

    var sidebarItemNumber: Int? { Self.sidebarItems.firstIndex(of: self).map { $0 + 1 } }

    var primaryAction: ShortcutAction {
        switch self {
        case .nextTabAlternate: .nextTab
        case .previousTabAlternate: .previousTab
        case .backAlternate: .back
        case .forwardAlternate: .forward
        case .inspectorAlternate: .inspector
        default: self
        }
    }

    var tabSwitcherDirection: Int? {
        switch self {
        case .tabSwitcherForward: 1
        case .tabSwitcherBackward: -1
        default: nil
        }
    }

    enum Group: String, CaseIterable, Identifiable {
        case tabs = "Tabs", spaces = "Spaces and Window", profiles = "Profiles", page = "Page"
        var id: String { rawValue }
    }

    var group: Group {
        switch self {
        case .sidebarItem1, .sidebarItem2, .sidebarItem3, .sidebarItem4, .sidebarItem5, .sidebarItem6, .sidebarItem7, .sidebarItem8, .sidebarItem9: .tabs
        case .chatGPTMessage, .newTab, .openLocation, .commands, .newWindow, .blankWindow, .privateTab, .littleArk, .close, .closeWindow, .reopen, .closeOthers,
             .clearToday, .nextTab, .previousTab, .nextTabAlternate, .previousTabAlternate, .lastUsedTab, .recentTabs, .tabSwitcherForward, .tabSwitcherBackward, .addSplitPane, .closeSplitPane, .separateSplitPane, .newEasel, .newNote, .newNoteInSplit,
             .focusPreviousSplitPane, .focusNextSplitPane, .focusSplitPane1, .focusSplitPane2,
             .focusSplitPane3, .focusSplitPane4, .focusOtherSplitPane, .reverseSplitPanes,
             .pin, .favourite, .archive, .history, .library, .resetPinnedTab, .keepPreview, .previewDestination, .renameCurrentTab, .duplicateTab, .clearArchive: .tabs
        case .exitContext, .minimizeWindow, .windowFullscreen, .preferences, .hideArk, .hideOthers, .quit, .changeSpace, .nextSpace, .previousSpace, .sidebar, .toolbar, .panel, .notes, .downloads, .revealCurrentTab, .revealTabInSidebar, .manageSpaces, .newFolder, .newSpace, .resetSpacePins, .collapseFolders, .expandFolders: .spaces
        case .nextProfile, .previousProfile: .profiles
        default: .page
        }
    }

    var title: String {
        switch self {
        case .sidebarItem1, .sidebarItem2, .sidebarItem3, .sidebarItem4, .sidebarItem5, .sidebarItem6, .sidebarItem7, .sidebarItem8, .sidebarItem9:
            if self == .sidebarItem9, !UserDefaults.standard.bool(forKey: Preferences.ninthTabKey) {
                "Go to Last Sidebar Item"
            } else {
                "Go to Sidebar Item \(sidebarItemNumber!)"
            }
        case .exitContext: "Exit Current Context"
        case .minimizeWindow: "Minimize Window"
        case .windowFullscreen: "Enter/Exit Full Screen"
        case .preferences: "Settings…"
        case .hideArk: "Hide Ark"
        case .hideOthers: "Hide Other Applications"
        case .quit: "Quit Ark"
        case .chatGPTMessage: "New ChatGPT Message…"
        case .newTab: "New Tab"
        case .openLocation: "Open Location"
        case .duplicateTab: "Duplicate Tab"
        case .clearArchive: "Clear Closed Tabs…"
        case .collapseFolders: "Collapse All Folders"
        case .expandFolders: "Expand All Folders"
        case .keepPreview: "Open Little Ark or Peek in Space"
        case .previewDestination: "Show Little Ark Open In Menu"
        case .jumpToSelection: "Jump to Selection"
        case .findAndReplace: "Find and Replace"
        case .findSelection: "Use Selection to Find"
        case .renameCurrentTab: "Rename Current Item"
        case .resetSpacePins: "Reset All Tabs in This Space"
        case .newFolder: "New Folder…"
        case .newSpace: "New Space…"
        case .manageSpaces: "Manage Spaces…"
        case .changeSpace: "Change Space"
        case .networkInspector: "Network Inspector"
        case .sharePage: "Share…"
        case .commands: "Commands and Tools"
        case .newWindow: "New Window"
        case .blankWindow: "Blank Window"
        case .littleArk: "New Little Ark Window"
        case .privateTab: "New Private Window"
        case .close: "Close Tab"
        case .closeWindow: "Close Window"
        case .reopen: "Reopen Closed Tab"
        case .closeOthers: "Close Other Tabs"
        case .clearToday: "Clear Today's Tabs"
        case .tabSwitcherForward: "Tab Switcher (Forward)"
        case .tabSwitcherBackward: "Tab Switcher (Backward)"
        case .nextTabAlternate, .previousTabAlternate, .backAlternate, .forwardAlternate, .inspectorAlternate: "\(primaryAction.title) (Alternate)"
        case .nextTab: "Next Tab"
        case .previousTab: "Previous Tab"
        case .lastUsedTab: "Switch to Last Used Tab"
        case .recentTabs: "Recent Tabs…"
        case .addSplitPane: "Add Blank Page to Split View"
        case .closeSplitPane: "Close Split Pane"
        case .separateSplitPane: "Separate Page from Split View"
        case .newEasel: "New Easel"
        case .newNote: "New Note"
        case .newNoteInSplit: "New Note in Split"
        case .focusPreviousSplitPane: "Focus Previous Split Pane"
        case .focusNextSplitPane: "Focus Next Split Pane"
        case .focusSplitPane1: "Focus Split Pane 1"
        case .focusSplitPane2: "Focus Split Pane 2"
        case .focusSplitPane3: "Focus Split Pane 3"
        case .focusSplitPane4: "Focus Split Pane 4"
        case .focusOtherSplitPane: "Focus Other Split Pane"
        case .reverseSplitPanes: "Reverse Split Panes"
        case .pin: "Pin Tab"
        case .resetPinnedTab: "Reset Tab to Original URL"
        case .favourite: "Add to Favourites"
        case .archive: "Storage"
        case .history: "View History"
        case .library: "View Library"
        case .nextSpace: "Next Space"
        case .previousSpace: "Previous Space"
        case .nextProfile: "Next Profile"
        case .previousProfile: "Previous Profile"
        case .sidebar: "Show or Hide Sidebar"
        case .toolbar: "Show or Hide Toolbar"
        case .revealCurrentTab: "Reveal Current Tab"
        case .revealTabInSidebar: "Reveal Tab in Sidebar"
        case .panel: "Show or Hide Panel"
        case .notes: "Notes"
        case .downloads: "Downloads"
        case .back: "Back"
        case .forward: "Forward"
        case .reload: "Reload Page"
        case .hardReload: "Reload Without Cache"
        case .clearCookiesAndRefresh: "Clear Cookies and Refresh"
        case .stop: "Stop"
        case .find: "Find"
        case .findNext: "Find Next"
        case .findPrevious: "Find Previous"
        case .pasteURLAsNewTab: "Paste URL as New Tab"
        case .pasteMatchStyle: "Paste and Match Style"
        case .copyLink: "Copy Link"
        case .copyMarkdown: "Copy Link as Markdown"
        case .copyQuote: "Copy URL as Quote"
        case .reader: "Show or Hide Reader"
        case .extensionsMenu: "Open Extensions"
        case .inspector: "Web Inspector"
        case .viewSource: "View Page Source"
        case .developerMode: "Toggle Developer Mode"
        case .console: "JavaScript Console"
        case .inspectElement: "Inspect Element"
        case .capture: "Capture Page Area"
        case .captureFullPage: "Capture Full Page"
        case .capturePortrait: "Capture in Portrait Mode"
        case .zoomIn: "Zoom In"
        case .zoomOut: "Zoom Out"
        case .zoomReset: "Zoom to Actual Size"
        case .savePage: "Save Page As"
        case .printPage: "Print Page"
        case .pictureInPicture: "Picture in Picture"
        }
    }

    /// The keys a preset gives this action. The first is the one the menu shows; any others work too.
    func keys(in preset: ShortcutPreset) -> [KeyCombo] {
        let cmd: KeyCombo.Modifiers = .command
        let shiftCmd: KeyCombo.Modifiers = [.shift, .command]
        let optCmd: KeyCombo.Modifiers = [.option, .command]
        let ctrlCmd: KeyCombo.Modifiers = [.control, .command]
        func k(_ key: String, _ m: KeyCombo.Modifiers = cmd) -> KeyCombo { KeyCombo(key, m) }
        switch (self, preset) {
        case (.findSelection, _), (.renameCurrentTab, _), (.clearCookiesAndRefresh, _), (.duplicateTab, _), (.clearArchive, _), (.collapseFolders, _), (.expandFolders, _),
             (.resetSpacePins, _), (.newFolder, _), (.newSpace, _), (.manageSpaces, _), (.networkInspector, _), (.sharePage, _): return []
        case (.chatGPTMessage, .ark): return [k("g", optCmd)]
        case (.chatGPTMessage, _): return []
        case (.sidebarItem1, _), (.sidebarItem2, _), (.sidebarItem3, _), (.sidebarItem4, _), (.sidebarItem5, _), (.sidebarItem6, _), (.sidebarItem7, _), (.sidebarItem8, _), (.sidebarItem9, _):
            return [k(String(sidebarItemNumber!), UserDefaults.standard.bool(forKey: Preferences.spacesOnCommandKey) ? .control : .command)]
        case (.exitContext, _): return [k("escape", [])]
        case (.minimizeWindow, _): return [k("m")]
        case (.windowFullscreen, _): return [k("f", ctrlCmd)]
        case (.preferences, _): return [k(",")]
        case (.hideArk, _): return [k("h")]
        case (.hideOthers, _): return [k("h", optCmd)]
        case (.quit, _): return [k("q")]
        case (.newTab, _): return [k("t")]
        case (.openLocation, _): return [k("l")]
        case (.commands, _): return [k("k")]
        case (.changeSpace, _): return [k("k", ctrlCmd)]
        case (.newWindow, _): return [k("n")]
        case (.blankWindow, .ark): return [k("n", [.control, .command])]
        case (.blankWindow, _): return []
        case (.privateTab, _): return [k("n", shiftCmd)]
        case (.littleArk, .ark): return [k("n", optCmd)]
        case (.littleArk, _): return []
        case (.addSplitPane, .ark): return [k("=", [.control, .shift])]
        case (.addSplitPane, _): return []
        case (.closeSplitPane, .ark): return [k("-", [.control, .shift])]
        case (.separateSplitPane, _): return []
        case (.newEasel, .ark): return [k("e", [.control, .shift])]
        case (.newNote, .ark): return [k("n", [.control, .shift])]
        case (.newNoteInSplit, .ark): return [k("n", [.control, .option])]
        case (.newNote, _), (.newNoteInSplit, _): return []
        case (.closeSplitPane, _), (.newEasel, _): return []
        case (.focusPreviousSplitPane, .ark): return [k("[", [.control, .shift]), k("left", ctrlCmd)]
        case (.focusNextSplitPane, .ark): return [k("]", [.control, .shift]), k("right", ctrlCmd)]
        case (.focusPreviousSplitPane, _), (.focusNextSplitPane, _): return []
        case (.focusSplitPane1, .ark): return [k("1", [.control, .shift])]
        case (.focusSplitPane2, .ark): return [k("2", [.control, .shift])]
        case (.focusSplitPane3, .ark): return [k("3", [.control, .shift])]
        case (.focusSplitPane4, .ark): return [k("4", [.control, .shift])]
        case (.focusSplitPane1, _), (.focusSplitPane2, _), (.focusSplitPane3, _), (.focusSplitPane4, _): return []
        case (.focusOtherSplitPane, _), (.reverseSplitPanes, _): return []
        case (.close, _): return [k("w")]
        case (.closeWindow, _): return [k("w", shiftCmd)]
        case (.reopen, _): return [k("t", shiftCmd)]
        case (.closeOthers, _): return [k("w", optCmd)]
        case (.clearToday, _): return [k("k", shiftCmd)]
        case (.nextTabAlternate, .safari), (.previousTabAlternate, .safari): return []
        case (.nextTabAlternate, _): return [k("]", shiftCmd)]
        case (.previousTabAlternate, _): return [k("[", shiftCmd)]
        case (.nextTab, .ark): return [k("down", optCmd)]
        case (.nextTab, .chrome): return [k("right", optCmd)]
        case (.nextTab, .safari): return [k("]", shiftCmd)]
        case (.previousTab, .ark): return [k("up", optCmd)]
        case (.previousTab, .chrome): return [k("left", optCmd)]
        case (.previousTab, .safari): return [k("[", shiftCmd)]
        case (.tabSwitcherForward, _): return [k("tab", .control)]
        case (.tabSwitcherBackward, _): return [k("tab", [.control, .shift])]
        case (.lastUsedTab, _): return [k("`", .control)]
        case (.recentTabs, _): return [k("a", shiftCmd)]
        case (.pin, .ark): return [k("d")]
        case (.resetPinnedTab, _): return []
        case (.pin, _): return [k("d", shiftCmd)]
        case (.toolbar, .ark): return [k("d", shiftCmd)]
        case (.toolbar, _), (.favourite, .ark): return []
        case (.favourite, _): return [k("d")]
        case (.archive, .ark): return []
        case (.archive, _): return [k("y")]
        case (.history, .ark): return [k("y")]
        case (.history, _): return []
        case (.library, .ark): return [k("l", shiftCmd)]
        case (.library, _): return []
        case (.nextSpace, .chrome): return [k("right", ctrlCmd)]
        case (.nextSpace, _): return [k("right", optCmd)]
        case (.previousSpace, .chrome): return [k("left", ctrlCmd)]
        case (.previousSpace, _): return [k("left", optCmd)]
        case (.nextProfile, _), (.previousProfile, _): return []
        case (.sidebar, .safari): return [k("l", shiftCmd)]
        case (.sidebar, _): return [k("s")]
        case (.revealCurrentTab, .ark): return [k("space", .control)]
        case (.revealCurrentTab, _), (.revealTabInSidebar, _): return []
        case (.panel, _): return [k("s", optCmd)]
        case (.notes, _): return [k("m", shiftCmd)]
        case (.downloads, .safari): return [k("l", optCmd)]
        case (.downloads, _): return [k("j", shiftCmd)]
        // Keep bracket equivalents on the menu. Command-arrows are contextual
        // because native and web editors use them to reach a line boundary.
        case (.back, .ark): return [k("left")]
        case (.backAlternate, .ark): return [k("[")]
        case (.forward, .ark): return [k("right")]
        case (.forwardAlternate, .ark): return [k("]")]
        case (.backAlternate, _), (.forwardAlternate, _): return []
        case (.back, _): return [k("[")]
        case (.forward, _): return [k("]")]
        case (.reload, _): return [k("r")]
        case (.hardReload, .ark), (.hardReload, .chrome): return [k("r", shiftCmd)]
        case (.hardReload, _): return [k("r", optCmd)]
        case (.stop, _): return [k(".")]
        case (.keepPreview, _): return [k("o")]
        case (.previewDestination, .ark): return [k("o", shiftCmd)]
        case (.previewDestination, _): return []
        case (.jumpToSelection, .ark): return [k("j")]
        case (.findAndReplace, .ark): return [k("f", optCmd)]
        case (.jumpToSelection, _), (.findAndReplace, _): return []
        case (.find, _): return [k("f")]
        case (.findNext, _): return [k("g")]
        case (.findPrevious, _): return [k("g", shiftCmd)]
        case (.pasteURLAsNewTab, .ark): return [k("v", optCmd)]
        case (.pasteURLAsNewTab, _): return []
        case (.pasteMatchStyle, _): return [k("v", shiftCmd)]
        case (.copyLink, _): return [k("c", shiftCmd)]
        case (.copyMarkdown, _): return [k("c", [.option, .shift, .command])]
        case (.copyQuote, .ark): return [k("c", [.control, .shift, .command])]
        case (.copyQuote, _): return []
        case (.reader, .chrome): return [k("r", optCmd)]
        case (.reader, .ark): return []
        case (.reader, _): return [k("r", shiftCmd)]
        case (.extensionsMenu, .ark): return [k("e")]
        case (.extensionsMenu, _): return []
        case (.inspectorAlternate, .ark): return [k("f12", [])]
        case (.inspectorAlternate, _): return []
        case (.inspector, _): return [k("i", optCmd)]
        case (.viewSource, .ark): return [k("u", optCmd)]
        case (.viewSource, _): return []
        case (.developerMode, .ark): return [k("d", .control)]
        case (.console, .ark): return [k("j", optCmd)]
        case (.inspectElement, .ark): return [k("c", optCmd)]
        case (.capture, .ark): return [k("2", shiftCmd)]
        case (.captureFullPage, _), (.capturePortrait, _): return []
        case (.zoomIn, _): return [k("+"), k("=", shiftCmd), k("=")]
        case (.zoomOut, _): return [k("-")]
        case (.zoomReset, _): return [k("0")]
        case (.savePage, _): return [k("s", shiftCmd)]
        case (.printPage, _): return [k("p")]
        case (.developerMode, _), (.console, _), (.inspectElement, _), (.capture, _): return []
        case (.pictureInPicture, _): return [k("p", shiftCmd)]
        }
    }
}

/// Fixed commands and user-created Spaces share a single shortcut namespace.
enum ShortcutTarget: Hashable {
    case command(ShortcutAction)
    case space(UUID)

    var id: String {
        switch self {
        case .command(let action): action.rawValue
        case .space(let id): "space-" + id.uuidString
        }
    }

    @MainActor func title(in spaces: [Space]) -> String {
        switch self {
        case .command(let action): return action.title
        case .space(let id): return spaces.first { $0.id == id }.map { "Go to “\($0.name)”" } ?? "Go to Space"
        }
    }

    @MainActor func defaults(in spaces: [Space], preset: ShortcutPreset) -> [KeyCombo] {
        switch self {
        case .command(let action): return action.keys(in: preset)
        case .space(let id):
            guard let index = spaces.firstIndex(where: { $0.id == id }), index < 9 else { return [] }
            return [KeyCombo(String(index + 1), UserDefaults.standard.bool(forKey: Preferences.spacesOnCommandKey) ? .command : .control)]
        }
    }
}

// MARK: - Store

/// The keys in use: a preset, plus whatever you've changed in Settings › Shortcuts. The menus,
/// the key monitor, ⌘K rows and tooltips all read from here.
@MainActor @Observable
final class Shortcuts {
    static let shared = Shortcuts()

    private(set) var preset: ShortcutPreset
    /// Your changes, by action. An empty list means no shortcut.
    private(set) var overrides: [String: [KeyCombo]]
    /// Stored separately from key bindings so changing a conflict preference never remaps keys.
    private(set) var conflictPreferences: [String: String]
    /// Invalidates in-flight shortcuts when settings change and then change back.
    @ObservationIgnored private(set) var shortcutSettingsGeneration: UInt = 0

    private static let presetKey = "shortcutPreset"
    private static let overridesKey = "shortcutOverrides"
    private static let conflictsKey = "shortcutConflictPreferences"

    private init() {
        let d = UserDefaults.standard
        preset = d.string(forKey: Self.presetKey).flatMap(ShortcutPreset.init(rawValue:)) ?? .ark
        var loaded = d.data(forKey: Self.overridesKey).flatMap {
            try? JSONDecoder().decode([String: [KeyCombo]].self, from: $0)
        } ?? [:]
        var priorities = d.dictionary(forKey: Self.conflictsKey) as? [String: String] ?? [:]
        let migrationKey = "independentShortcutAlternates"
        if !d.bool(forKey: migrationKey) {
            // An explicit binding used to replace every key for its action, including its aliases.
            for alternate in ShortcutAction.allCases where alternate != alternate.primaryAction {
                let primary = alternate.primaryAction
                if loaded[primary.rawValue] != nil, loaded[alternate.rawValue] == nil { loaded[alternate.rawValue] = [] }
                if priorities[alternate.rawValue] == nil { priorities[alternate.rawValue] = priorities[primary.rawValue] }
            }
            if !loaded.isEmpty {
                d.set(try? JSONEncoder().encode(loaded), forKey: Self.overridesKey)
            }
            if !priorities.isEmpty { d.set(priorities, forKey: Self.conflictsKey) }
            d.set(true, forKey: migrationKey)
        }
        overrides = loaded
        conflictPreferences = priorities
    }

    func conflictPreference(for action: ShortcutAction) -> ShortcutConflictPolicy.Priority? {
        conflictPreference(for: .command(action))
    }

    func conflictPreference(for target: ShortcutTarget) -> ShortcutConflictPolicy.Priority? {
        conflictPreferences[target.id].flatMap(ShortcutConflictPolicy.Priority.init(rawValue:))
    }

    func pagePriority(for target: ShortcutTarget) -> ShortcutConflictPolicy.Priority? {
        switch target {
        case .command(let action): return pagePriority(for: action)
        case .space: return conflictPreference(for: target) ?? (preset == .ark ? .website : nil)
        }
    }

    func forgetSpace(_ id: UUID) {
        let key = ShortcutTarget.space(id).id
        guard overrides[key] != nil || conflictPreferences[key] != nil else { return }
        overrides[key] = nil
        setConflictPreference(nil, for: .space(id))
        save()
    }

    func pagePriority(for action: ShortcutAction) -> ShortcutConflictPolicy.Priority? {
        if let preference = conflictPreference(for: action) { return preference }
        guard preset == .ark else { return nil }
        switch action {
        case .sidebarItem1, .sidebarItem2, .sidebarItem3, .sidebarItem4, .sidebarItem5, .sidebarItem6, .sidebarItem7, .sidebarItem8, .sidebarItem9: return .website
        case .backAlternate, .forwardAlternate, .quit, .hideArk, .minimizeWindow: return .browser
        case .nextTabAlternate, .previousTabAlternate, .preferences, .hideOthers: return .website
        case .inspectorAlternate, .windowFullscreen, .exitContext: return .both
        case .newTab, .newWindow, .privateTab, .littleArk, .close, .closeWindow,
             .openLocation, .nextTab, .previousTab, .tabSwitcherForward, .tabSwitcherBackward, .reopen, .copyLink, .copyQuote, .copyMarkdown:
            return .browser
        case .sidebar, .newNote, .newNoteInSplit, .revealCurrentTab, .addSplitPane,
             .closeSplitPane, .pin, .inspector, .inspectElement, .viewSource, .printPage:
            return .both
        case .back, .forward, .chatGPTMessage, .jumpToSelection, .findAndReplace, .find, .findNext, .findPrevious, .blankWindow, .clearToday, .hardReload,
             .console, .newEasel, .nextSpace, .previousSpace, .extensionsMenu,
             .reload, .savePage, .stop, .focusSplitPane1, .focusSplitPane2,
             .focusSplitPane3, .focusSplitPane4, .focusNextSplitPane, .focusPreviousSplitPane,
             .library, .capture, .zoomIn, .zoomOut, .zoomReset:
            return .website
        default:
            return nil
        }
    }

    func setConflictPreference(_ preference: ShortcutConflictPolicy.Priority?, for action: ShortcutAction) {
        setConflictPreference(preference, for: .command(action))
    }

    func setConflictPreference(_ preference: ShortcutConflictPolicy.Priority?, for target: ShortcutTarget) {
        conflictPreferences[target.id] = preference?.rawValue
        shortcutSettingsGeneration &+= 1
        UserDefaults.standard.set(conflictPreferences, forKey: Self.conflictsKey)
    }

    func keys(for action: ShortcutAction) -> [KeyCombo] {
        keys(for: .command(action), in: [])
    }

    func keys(for target: ShortcutTarget, in spaces: [Space]) -> [KeyCombo] {
        if let custom = overrides[target.id] { return custom }
        return target.defaults(in: spaces, preset: preset).filter { key in
            !overrides.values.contains { $0.contains(key) }
        }
    }

    func target(for event: NSEvent, in spaces: [Space]) -> ShortcutTarget? {
        KeyCombo(event: event).flatMap { target(for: $0, in: spaces) }
    }

    func target(for combo: KeyCombo, in spaces: [Space]) -> ShortcutTarget? {
        if let action = action(for: combo) { return .command(action) }
        for space in spaces {
            let target = ShortcutTarget.space(space.id)
            if keys(for: target, in: spaces).contains(combo) { return target }
        }
        return nil
    }

    /// For the menu: the first key, if there is one.
    func shortcut(_ action: ShortcutAction) -> KeyboardShortcut? {
        keys(for: action).first?.keyboardShortcut
    }

    /// Leave Command-arrows to the first responder when editing. The window dispatcher
    /// handles them for the page, while the menu can advertise the independent alternate.
    func historyMenuShortcut(for action: ShortcutAction) -> KeyboardShortcut? {
        let arrow = KeyCombo(action == .back ? "left" : "right")
        if keys(for: action).first == arrow {
            let alternate: ShortcutAction = action == .back ? .backAlternate : .forwardAlternate
            return keys(for: alternate).first(where: { $0 != arrow })?.keyboardShortcut
        }
        return shortcut(action)
    }

    func display(_ action: ShortcutAction) -> String? {
        keys(for: action).first?.display
    }

    func isCustom(_ target: ShortcutTarget, in spaces: [Space]) -> Bool {
        guard let custom = overrides[target.id] else { return false }
        if case .space = target { return true }
        return custom != target.defaults(in: spaces, preset: preset)
    }

    var hasChanges: Bool { !overrides.isEmpty }

    func refreshWindowMenuKeys() {
        guard let menu = NSApp?.mainMenu else { return }
        for top in menu.items {
            for item in top.submenu?.items ?? [] { updateWindowMenuKey(item) }
        }
    }

    func updateWindowMenuKey(_ item: NSMenuItem) {
        let action: ShortcutAction
        switch item.action {
        case #selector(NSWindow.performMiniaturize(_:)): action = .minimizeWindow
        case #selector(NSWindow.toggleFullScreen(_:)): action = .windowFullscreen
        case _ where item.title == ShortcutAction.preferences.title && item.menu === NSApp.mainMenu?.items.first?.submenu:
            action = .preferences
        default: return
        }
        applyKey(for: action, to: item)
    }

    func applyKey(for action: ShortcutAction, to item: NSMenuItem) {
        applyKey(keys(for: action).first, to: item)
    }

    func applyKey(_ combo: KeyCombo?, to item: NSMenuItem) {
        let key = combo.map { String($0.keyboardShortcut.key.character) } ?? ""
        let flags = combo?.modifiers ?? []
        var modifiers: NSEvent.ModifierFlags = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if item.keyEquivalent != key { item.keyEquivalent = key }
        if item.keyEquivalentModifierMask != modifiers { item.keyEquivalentModifierMask = modifiers }
    }

    /// The action this key press belongs to.
    func action(for event: NSEvent) -> ShortcutAction? {
        KeyCombo(event: event).flatMap { action(for: $0) }
    }

    private func action(for combo: KeyCombo) -> ShortcutAction? {
        ShortcutAction.allCases.first { keys(for: $0).contains(combo) }
    }

    func matches(_ action: ShortcutAction, _ event: NSEvent) -> Bool {
        guard let combo = KeyCombo(event: event) else { return false }
        return keys(for: action).contains(combo)
    }

    /// Whether a context-specific key is free for its fallback action.
    func isAvailable(_ combo: KeyCombo) -> Bool {
        !overrides.values.contains { $0.contains(combo) } && !ShortcutAction.allCases.contains { keys(for: $0).contains(combo) }
    }

    /// True when the key press is one of the action's extra keys, which the menu doesn't show.
    func isAlternate(_ event: NSEvent) -> ShortcutAction? {
        guard let combo = KeyCombo(event: event) else { return nil }
        return ShortcutAction.allCases.first { keys(for: $0).dropFirst().contains(combo) }
    }

    func usePreset(_ p: ShortcutPreset) {
        preset = p
        overrides = [:]
        save()
    }

    /// Gives the action this key (or none). A key can only do one thing, so it's taken off any
    /// action that had it; that action is returned so Settings can say so.
    @discardableResult
    func set(_ action: ShortcutAction, to combo: KeyCombo?) -> ShortcutAction? {
        let taken = set(.command(action), to: combo, in: [])
        if case .command(let other) = taken { return other }
        return nil
    }

    @discardableResult
    func set(_ target: ShortcutTarget, to combo: KeyCombo?, in spaces: [Space]) -> ShortcutTarget? {
        var taken: ShortcutTarget?
        if let combo {
            let targets = ShortcutAction.allCases.map(ShortcutTarget.command) + spaces.map { .space($0.id) }
            let owners = targets.filter { $0 != target && keys(for: $0, in: spaces).contains(combo) }
            for owner in owners {
                overrides[owner.id] = keys(for: owner, in: spaces).filter { $0 != combo }
                taken = owner
            }
            // An explicit binding can also belong to a Space hidden in this window.
            for (id, keys) in overrides where id != target.id && keys.contains(combo) {
                overrides[id] = keys.filter { $0 != combo }
            }
        }
        let assigned = combo.map { [$0] } ?? []
        // Explicit Space assignments follow their UUID when their position changes.
        if case .command = target, assigned == target.defaults(in: spaces, preset: preset) {
            overrides[target.id] = nil
        } else {
            overrides[target.id] = assigned
        }
        save()
        return taken
    }

    func reset(_ action: ShortcutAction) { reset(.command(action), in: []) }

    func reset(_ target: ShortcutTarget, in spaces: [Space]) {
        let defaults = target.defaults(in: spaces, preset: preset)
        for (id, keys) in overrides where id != target.id && !Set(keys).isDisjoint(with: defaults) {
            overrides[id] = keys.filter { !defaults.contains($0) }
        }
        overrides[target.id] = nil
        save()
    }

    func resetAll() {
        overrides = [:]
        save()
    }

    private func save() {
        shortcutSettingsGeneration &+= 1
        let d = UserDefaults.standard
        d.set(preset.rawValue, forKey: Self.presetKey)
        d.set(try? JSONEncoder().encode(overrides), forKey: Self.overridesKey)
        refreshWindowMenuKeys()
        NumberedShortcuts.refreshMenus()
    }
}

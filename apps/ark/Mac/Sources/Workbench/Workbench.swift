import VxWorkspace
import SwiftUI
import Observation

/// Every tool in Ark, built in or from a plugin, plugs into the window the same way.
///
/// A tool can fill any of three places, and nothing else in the UI knows about tools one by one:
/// - **Panel**: the right-hand panel, beside the page (⌥⌘S switches it, the rail picks the tool).
/// - **Sidebar**: a small section under the tabs, for glanceable status.
/// - **Commands**: rows in the command bar (⌘K), which is also how you open a tool by name.
///
/// Built-in tools (Notes, Agents) register at launch. Plugins will register theirs from the
/// `ark` block of their manifest, through the same `register`. Tools still being designed show
/// with sample data and a Preview badge, so the UI can be tuned before the feature is wired.
struct Tool: Identifiable {
    enum Owner: Hashable {
        case ark
        /// A web extension or Ark plugin, by its catalog id.
        case plugin(String)
    }

    enum Stage: Hashable {
        /// Works for real.
        case live
        /// The UI with sample data: for designing, not for use.
        case preview
    }

    let id: String
    var title: String
    /// SF Symbol.
    var symbol: String
    /// One line, for the command bar and the Library.
    var summary: String
    var owner: Owner = .ark
    var stage: Stage = .live
    var panel: (@MainActor () -> AnyView)?
    var sidebar: (@MainActor () -> AnyView)?
    /// What the sidebar card shows while collapsed, beside the title: a glanceable status.
    var sidebarSummary: (@MainActor () -> AnyView)?
    /// True when there's nothing to show: the card hides until there is.
    var sidebarIsEmpty: (@MainActor () -> Bool)?
    var commands: [ToolCommand] = []
    /// Commands that change as the tool does (one per running server, say), asked for each time
    /// the command bar opens.
    var liveCommands: (@MainActor () -> [ToolCommand])?
}

/// Something a tool can do from the command bar.
struct ToolCommand: Identifiable {
    let id: String
    var title: String
    var subtitle: String?
    var symbol: String?
    var keywords: [String] = []
    let run: @MainActor (Browser) -> Void
}

@MainActor @Observable
final class Workbench {
    private var registry: WorkspaceToolRegistry<Tool>
    private var registeredTools: [Tool] { registry.items }
    var showsPinPanel = Preferences.usesHorizontalTabBar
    // The rail, tool picker and Command Palette all use the same layout filter.
    var tools: [Tool] {
        showsPinPanel ? registeredTools : registeredTools.filter { $0.id != "bookmarks" }
    }

    private(set) var extensionPanelPages: [String: URL] = [:]
    /// Tools whose sidebar section is showing, in order. Saved.
    var sidebarToolIDs: [String] { registry.sidebar }

    init() {
        let defaults = UserDefaults.standard
        registry = WorkspaceToolRegistry(
            sidebar: defaults.stringArray(forKey: "sidebarTools") ?? ["radar"],
            disabled: Set(defaults.stringArray(forKey: "disabledTools") ?? Self.offByDefault),
            hiddenCommands: Set(defaults.stringArray(forKey: "hiddenToolCommands") ?? []))
    }

    func register(_ tool: Tool) { registry.register(tool) }

    func unregister(owner: Tool.Owner) {
        registry.unregister { $0.owner == owner }
        if case .plugin(let id) = owner { extensionPanelPages.removeValue(forKey: id) }
    }

    func tool(_ id: String) -> Tool? { tools.first { $0.id == id } }

    func setExtensionPanelPage(_ url: URL?, for extensionID: String) {
        if let url { extensionPanelPages[extensionID] = url }
        else { extensionPanelPages.removeValue(forKey: extensionID) }
    }

    /// Tools turned off in the Library. They stay registered (so the Library can list them) but
    /// leave the panel rail, the sidebar and ⌘K. Saved.
    /// New installs start with the Agent Pack's plugins off: Ark is a calm browser until you add
    /// the pack (onboarding offers it; so does the Library).
    static let offByDefault = ["notes", "agents", "radar"]
    func isEnabled(_ id: String) -> Bool { !registry.disabled.contains(id) }

    /// Tools whose ⌘K rows are hidden (their own page in the Library has the switch). Saved.
    func showsCommands(_ id: String) -> Bool { !registry.hiddenCommands.contains(id) }

    func setShowsCommands(_ id: String, _ on: Bool) {
        registry.setShowsCommands(id, on)
        UserDefaults.standard.set(Array(registry.hiddenCommands), forKey: "hiddenToolCommands")
    }

    func setEnabled(_ id: String, _ on: Bool) {
        registry.setEnabled(id, on)
        UserDefaults.standard.set(Array(registry.disabled), forKey: "disabledTools")
        onEnabledChange?(id, on)
    }

    /// Told when a tool is switched on or off, for tools that run in the background (Radar's scan).
    @ObservationIgnored var onEnabledChange: (@MainActor (String, Bool) -> Void)?

    /// Registered and turned on.
    var activeTools: [Tool] { tools.filter { isEnabled($0.id) } }

    var panelTools: [Tool] { activeTools.filter { $0.panel != nil } }
    var sidebarTools: [Tool] { sidebarToolIDs.compactMap { tool($0) }.filter { $0.sidebar != nil && isEnabled($0.id) } }

    func toggleSidebar(_ id: String) {
        registry.toggleSidebar(id)
        UserDefaults.standard.set(sidebarToolIDs, forKey: "sidebarTools")
    }

    /// For the command bar. Each panel tool gets an "Open …" row for free.
    var commands: [(tool: Tool, command: ToolCommand)] {
        registry.commands(in: tools) { tool in
            var list = tool.commands + (tool.liveCommands?() ?? [])
            if tool.panel != nil {
                list.insert(ToolCommand(id: "open", title: "Open \(tool.title)", subtitle: tool.summary,
                                                             symbol: tool.symbol, keywords: ["panel", "tool"]) { browser in
                    browser.showPanel(tool.id)
                }, at: 0)
            }
            if tool.sidebar != nil {
                let shown = sidebarToolIDs.contains(tool.id)
                list.append(ToolCommand(id: "sidebar", title: shown ? "Remove \(tool.title) from Sidebar" : "Add \(tool.title) to Sidebar",
                                                             symbol: "sidebar.left", keywords: ["sidebar", "section"]) { [weak self] _ in
                    self?.toggleSidebar(tool.id)
                })
            }
            return list
        }
    }

    /// "tool:<tool>:<command>", the id the command bar hands back.
    static func commandID(_ tool: Tool, _ command: ToolCommand) -> String { "tool:\(tool.id):\(command.id)" }

    func run(commandID id: String, in browser: Browser) -> Bool {
        let parts = id.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3, parts[0] == "tool",
              let entry = commands.first(where: { $0.tool.id == parts[1] && $0.command.id == parts[2] }) else { return false }
        entry.command.run(browser)
        return true
    }
}

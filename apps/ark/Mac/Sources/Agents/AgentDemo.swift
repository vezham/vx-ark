import SwiftUI
import Extensibility

/// Watch a Demo: a scripted agent plans a dinner party on La Ratatouille through the
/// same MCP tools a real agent uses. No agent or account needed, and it always goes the same way.
@MainActor @Observable
final class AgentDemo {
    static let agentName = "Ark Demo"

    private(set) var isRunning = false
    @ObservationIgnored private var task: Task<Void, Never>?

    /// La Ratatouille is served from the app bundle by Ark's local demo endpoint.
    static var url: URL { URL(string: "http://127.0.0.1:\(AgentBridge.port)/demo")! }

    /// What to give your own agent, to see it do the same thing its own way.
    static var prompt: String {
        "Use Ark to plan a dinner for 6 at \(url.absoluteString). One guest is vegetarian, and keep it under $80. "
            + "Fill the basket, choose Saturday evening delivery, and leave me a note on the page with the plan. Don't place the order."
    }

    private struct Step {
        let tool: String
        let args: [String: Any]
        var pause: Double = 1.4
        var pointAt: String? = nil
    }

    /// Only the in-process walkthrough supplies a move. Connected agents keep
    /// the ordinary cursor, even if they open /demo or use the same name.
    struct CursorMove: Sendable {
        let tabID: String
        let selector: String
        let press: Bool
    }
    @TaskLocal static var cursorMove: CursorMove?

    static let cursorScript: String? = {
        guard let url = Bundle.main.url(forResource: "agent-demo-cursor", withExtension: "js") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }()

    private var steps: [Step] {
        let page = Self.url.absoluteString
        return [
            Step(tool: "page_read", args: [:], pause: 1.8, pointAt: "#heading"),
            Step(tool: "page_type", args: ["selector": "#guests", "text": "6"]),
            Step(tool: "page_click", args: ["selector": "#add-risotto"]),
            Step(tool: "page_click", args: ["selector": "#add-chicken"]),
            Step(tool: "page_click", args: ["selector": "#add-burrata"]),
            Step(tool: "page_click", args: ["selector": "#swap-parmesan"], pause: 1.8),
            Step(tool: "page_click", args: ["selector": "#slot-sat-evening"]),
            Step(tool: "page_screenshot", args: [:], pointAt: "#total"),
            Step(tool: "notes_add", args: ["url": page, "quote": "Your menu", "body":
                "Dinner for 6, $79.20 all in: Charred Leek & Lemon Risotto (vegetarian), Herb-Roast Chicken Thighs, and Blistered Tomato & Burrata. Delivery Saturday 5–7 pm. Press Place order when you're happy."], pointAt: "#receipt"),
            Step(tool: "notes_add", args: ["url": page, "selector": "#ingredient-parmesan", "body":
                "Swapped the Parmesan for a vegetarian hard cheese: traditional Parmesan is made with animal rennet."], pause: 0.6),
        ]
    }

    /// Runs the demo in `window`: opens La Ratatouille in the Agent space and follows along.
    func start(bridge: AgentBridge, in window: Browser, onFinish: (() -> Void)? = nil) {
        guard !isRunning else { return }
        if !bridge.isEnabled { bridge.isEnabled = true }
        if bridge.isPaused { bridge.resume() }
        isRunning = true
        // Remove the previous demo's notes and tab before starting again.
        let home = Self.url
        let key = MarginStore.pageKey(home)
        for note in bridge.margin.notes(on: home) where note.author == .agent(Self.agentName) { bridge.margin.delete(note.id) }
        for tab in bridge.allTabs where tab.url.map(MarginStore.pageKey) == key { window.close(tab) }

        task = Task { [weak self] in
            defer { self?.isRunning = false }
            let session = "ark-demo"
            _ = await Self.call(bridge, session: session, method: "initialize",
                                params: ["protocolVersion": AgentToolbox.protocolVersion, "capabilities": [:] as [String: Any],
                                         "clientInfo": ["name": Self.agentName, "version": "1"]])
            // Keep the pointer and all tools on the tab this walkthrough opened.
            guard let reply = await Self.call(bridge, session: session, method: "tools/call",
                                             params: ["name": "tab_open", "arguments": ["url": home.absoluteString, "show": false]]),
                  let text = (try? JSONValue(data: reply))?["result"]?["content"]?.array?.first?["text"]?.string,
                  let tabID = (try? JSONValue(data: Data(text.utf8)))?["tab"]?.string else { return }
            bridge.watch(in: window)
            try? await Task.sleep(for: .seconds(1.2))
            for step in self?.steps ?? [] {
                guard !Task.isCancelled, !bridge.isPaused, bridge.tab(tabID)?.url == home,
                      let selector = step.pointAt ?? (step.args["selector"] as? String) else { return }
                var args = step.args
                if step.tool.hasPrefix("page_") { args["tab"] = tabID }
                let move = CursorMove(tabID: tabID, selector: selector, press: step.pointAt == nil || step.tool == "notes_add")
                let result = await Self.$cursorMove.withValue(move) {
                    await Self.call(bridge, session: session, method: "tools/call", params: ["name": step.tool, "arguments": args])
                }
                guard let result, (try? JSONValue(data: result))?["result"]?["isError"]?.bool == false else { return }
                try? await Task.sleep(for: .seconds(step.pause))
            }
            // The reveal: its notes, pinned to the page, scrolled to the menu where both are pinned.
            guard !Task.isCancelled, !bridge.isPaused, let tab = bridge.tab(tabID), tab.url == home,
                  let page = bridge.controller(for: tab).page else { return }
            _ = try? await page.evaluate("""
                document.getElementById('ark-demo-pointer')?.remove();
                const m = document.querySelector('#menu');
                const behavior = matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth';
                if (getComputedStyle(m).position === 'sticky') scrollTo({ top: 0, behavior });
                else m.scrollIntoView({ behavior, block: 'start' });
                return true;
                """, inWorld: "ark.agent")
            guard !Task.isCancelled else { return }
            withAnimation(Motion.dock) { window.showPanel("notes") }
            onFinish?()
        }
    }

    func cancel() { task?.cancel() }

    private static func call(_ bridge: AgentBridge, session: String, method: String, params: [String: Any]) async -> Data? {
        let message: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
        guard let body = try? JSONSerialization.data(withJSONObject: message) else { return nil }
        return await bridge.toolbox.handle(body, session: session)
    }
}

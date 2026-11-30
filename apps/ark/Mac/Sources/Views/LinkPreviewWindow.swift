import AppKit
import BrowserCore
import BrowserEngine
import SwiftUI

@MainActor
final class LinkPreviewWindow: NSWindowController, NSWindowDelegate {
    let controller: TabController
    var tab: BrowserTab { controller.tab }
    private weak var library: Library?
    private let destination: UUID
    let profile: BrowsingProfile
    private let openedAt = ContinuousClock.now
    private weak var cycleBrowser: Browser?
    private var kept = false
    private var keyMonitor: Any?

    static func supports(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host() != nil
    }

    init(url: URL?, library: Library, popup: (any EnginePage)? = nil, parent: LinkPreviewWindow? = nil,
         target: Space, requestedSize: NSSize? = nil) {
        self.library = library
        destination = parent?.destination ?? target.id
        let profile = parent?.profile ?? library.browsingProfile(in: target)
        self.profile = profile
        let tab = BrowserTab(url: popup == nil ? nil : url, isPrivate: parent?.tab.isPrivate ?? target.isPrivate)
        controller = TabController(tab: tab, library: library) { delegate in
            popup ?? library.engine.makePage(options: PageOptions(profile: profile), delegate: delegate)
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 540),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Link Preview"
        window.tabbingMode = .disallowed
        window.minSize = requestedSize == nil ? NSSize(width: 360, height: 300) : NSSize(width: 200, height: 150)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        if let requestedSize, let bounds = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame {
            let width = min(max(requestedSize.width, 200), bounds.width)
            let height = min(max(requestedSize.height, 150), bounds.height)
            window.setFrame(NSRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                                   width: width, height: height), display: false)
        } else if parent == nil, let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let bounds = screen.visibleFrame
            let inset: CGFloat = 24
            let width = min(window.frame.width, max(1, bounds.width - 2 * inset))
            let height = min(window.frame.height, max(1, bounds.height - 2 * inset))
            window.setFrame(NSRect(x: bounds.maxX - inset - width,
                                   y: bounds.minY + ((bounds.height - height) * 2 / 3).rounded(.down),
                                   width: width, height: height), display: false)
            window.setFrameAutosaveName("ArkLinkPreview")
        } else {
            window.center()
        }
        window.contentView = NSHostingView(rootView: LinkPreviewContent(tab: tab, page: controller.page, cycle: { [weak self, weak library] in
            guard let cycle = library?.activeWindow?.recentTabCycle, cycle.originPreviewID == self?.tab.id else { return nil }
            return cycle
        }) { [weak self] in
            self?.keep()
        })
        controller.linkPreview = self
        if popup == nil, let url { controller.load(url, source: .link) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.handleKey(event) ?? false }
            return consumed ? nil : event
        }
    }

    required init?(coder: NSCoder) { nil }

    func keep() {
        guard !kept, let library else { return }
        kept = true
        controller.linkPreview = nil
        close()
        library.keepLinkPreview(controller, destination: destination, profile: profile)
    }

    func windowDidBecomeKey(_ notification: Notification) { tab.lastActive = .now }

    func windowDidResignKey(_ notification: Notification) { cancelCycle() }

    private func cancelCycle() {
        if cycleBrowser?.recentTabCycle?.originPreviewID == tab.id { cycleBrowser?.cancelRecentTabCycle() }
        cycleBrowser = nil
    }

    func windowWillClose(_ notification: Notification) {
        cancelCycle()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if !kept { controller.page.close() }
        library?.linkWindows[tab.id] = nil
    }

    private func step(by offset: Int) {
        guard let library else { return }
        let previews = library.linkWindows.values.sorted { $0.openedAt < $1.openedAt }
        guard previews.count > 1, let index = previews.firstIndex(where: { $0 === self }) else { return }
        previews[(index + offset + previews.count) % previews.count].window?.makeKeyAndOrderFront(nil)
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, window.attachedSheet == nil else { return false }
        let flags = event.modifierFlags.intersection([.control, .shift, .option, .command])
        if event.keyCode == 48, flags == .control || flags == [.control, .shift] {
            if !event.isARepeat {
                if Preferences.controlTabRecentOrder, let browser = library?.activeWindow {
                    cycleBrowser = browser
                    browser.controlTab(flags.contains(.shift) ? -1 : 1, from: self)
                } else {
                    step(by: flags.contains(.shift) ? -1 : 1)
                }
            }
            return true
        }
        if event.keyCode == 53, cycleBrowser?.recentTabCycle?.originPreviewID == tab.id {
            cancelCycle()
            return true
        }
        switch Shortcuts.shared.action(for: event) {
        case .nextTab: step(by: 1); return true
        case .previousTab: step(by: -1); return true
        default: break
        }
        if event.keyCode == 53 { close(); return true }
        if event.keyCode == 36, event.modifierFlags.contains(.command) { keep(); return true }
        return false
    }
}

private struct LinkPreviewContent: View {
    let tab: BrowserTab
    let page: any EnginePage
    let cycle: () -> Browser.RecentTabCycle?
    let keep: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TabIcon(tab: tab)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tab.displayTitle).font(.callout.weight(.medium))
                    if let host = tab.url?.host() {
                        Text(host).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Spacer()
                Button("Open as Tab", systemImage: "arrow.up.right", action: keep)
                    .help("Open as Tab (⌘Return)")
            }
            .padding(12)
            .background(PanelFill())
            PageHost(view: page.view, focusesPage: true)
                .overlay(alignment: .top) {
                    ProgressLine(isLoading: tab.isLoading, progress: tab.estimatedProgress)
                }
                .overlay {
                    if let error = tab.loadError {
                        ErrorPage(error: error, retry: { page.reload() }, goBack: { page.goBack() })
                    }
                }
                .padding(6)
        }
        .overlay { if let cycle = cycle() { RecentTabCycleOverlay(cycle: cycle) } }
    }
}

import VxShortcuts
import AppKit
import BrowserCore
import BrowserEngine
import SwiftUI
import VxWorkspace
import WebKitEngine
import Suggest

@MainActor
final class LinkPreviewWindow: NSWindowController, NSWindowDelegate {
    let controller: TabController
    var tab: BrowserTab { controller.tab }
    private weak var library: Library?
    private let destination: UUID
    let profile: BrowsingProfile
    var destinationSpace: Space? { library?.linkPreviewDestination(destination, isPrivate: tab.isPrivate) }
    private var eligibleSpaces: [Space] {
        guard !isPopup, !tab.isPrivate, destination != Preferences.agentSpaceID else { return [] }
        return library?.externalLinkChooser.eligibleSpaces ?? []
    }
    private let openedAt = ContinuousClock.now
    private weak var cycleBrowser: Browser?
    private let address: PreviewAddress
    let isPopup: Bool
    private var kept = false
    private var keyMonitor: Any?

    static func supports(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host() != nil
    }

    init(url: URL?, library: Library, popup: (any EnginePage)? = nil, parent: LinkPreviewWindow? = nil,
         target: Space, requestedSize: NSSize? = nil) {
        self.library = library
        isPopup = popup != nil
        address = PreviewAddress(editing: url == nil && popup == nil)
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
        window.title = popup == nil ? "Little Ark" : "Link Preview"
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
            if library.linkWindows.isEmpty {
                window.setFrameAutosaveName("ArkLinkPreview")
            } else if let previous = NSApp.orderedWindows.first(where: { candidate in
                library.linkWindows.values.contains { $0.window === candidate } && candidate.screen === screen
            }) {
                let frame = previous.frame
                window.setFrameOrigin(NSPoint(x: min(max(frame.minX + inset, bounds.minX), bounds.maxX - width),
                                              y: max(min(frame.maxY - height - inset, bounds.maxY - height), bounds.minY)))
            }
        } else {
            window.center()
        }
        window.contentView = NSHostingView(rootView: LinkPreviewContent(tab: tab, page: controller.page,
            address: address, isPopup: isPopup, destination: { [weak self] in self?.destinationSpace }, spaces: { [weak self] in
                self?.eligibleSpaces ?? []
            }, navigate: { [weak self] text in self?.navigate(text) }, cycle: { [weak self, weak library] in
            guard let cycle = library?.activeWindow?.recentTabCycle, cycle.originPreviewID == self?.tab.id else { return nil }
            return cycle
        }) { [weak self] space in
            self?.keep(in: space)
        })
        controller.linkPreview = self
        if popup == nil, let url { controller.load(url, source: .link) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.handleKey(event) ?? false }
            return consumed ? nil : event
        }
    }

    required init?(coder: NSCoder) { nil }

    private func navigate(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let library else { return }
        let url: URL
        if let candidate = URLNormalizer.urlIfNavigable(text) {
            guard Self.supports(candidate) else { NSSound.beep(); return }
            url = candidate
        } else {
            url = library.settings.searchEngine.searchURL(for: text)
        }
        address.editing = false
        window?.makeFirstResponder(controller.page.view)
        controller.load(url, source: .typed)
    }

    func keep(in space: Space? = nil) {
        guard !kept, isPopup || tab.url != nil, let library else { return }
        if let space {
            guard !isPopup, !tab.isPrivate, destination != Preferences.agentSpaceID,
                  library.externalLinkChooser.eligibleSpaces.contains(where: { $0.id == space.id }) else { return }
        }
        kept = true
        controller.linkPreview = nil
        close()
        library.keepLinkPreview(controller, destination: space?.id ?? destination, profile: profile)
    }

    func windowDidBecomeKey(_ notification: Notification) { tab.lastActive = .now }

    func windowDidResignKey(_ notification: Notification) { cancelCycle() }

    private func cancelCycle() {
        if cycleBrowser?.recentTabCycle?.originPreviewID == tab.id { cycleBrowser?.cancelRecentTabCycle() }
        cycleBrowser = nil
    }

    func windowWillClose(_ notification: Notification) {
        WebShortcutDelivery.shared.forgetWindow(tab.id)
        cancelCycle()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if !kept {
            if !isPopup { library?.archiveLittleArk(tab, profile: profile) }
            controller.page.close()
        }
        library?.linkWindows[tab.id] = nil
    }

    private func step(by offset: Int) {
        guard let library else { return }
        let previews = library.linkWindows.values.filter { $0.profile == profile }.sorted { $0.openedAt < $1.openedAt }
        guard previews.count > 1, let index = previews.firstIndex(where: { $0 === self }) else { return }
        previews[(index + offset + previews.count) % previews.count].window?.makeKeyAndOrderFront(nil)
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, window.attachedSheet == nil else { return false }
        if WebShortcutDelivery.shared.isReplay(event) { return true }
        let action = Shortcuts.shared.action(for: event)
        if let direction = action?.tabSwitcherDirection {
            if !event.isARepeat {
                if Preferences.controlTabRecentOrder, let browser = library?.activeWindow {
                    cycleBrowser = browser
                    browser.controlTab(direction, from: self, modifiers: event.modifierFlags)
                } else {
                    step(by: direction)
                }
            }
            return true
        }
        if event.keyCode == 53, cycleBrowser?.recentTabCycle?.originPreviewID == tab.id {
            cancelCycle()
            return true
        }
        if (action?.primaryAction == .back || action?.primaryAction == .forward),
           event.keyCode == 123 || event.keyCode == 124,
           event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           address.editing || controller.page.state.isEditingText { return false }
        if let action, let priority = Shortcuts.shared.pagePriority(for: action),
           !address.choosingSpace, !address.editing, let page = controller.page as? WebKitPage,
           handlesInPage(action) {
            let generation = controller.navigationGeneration
            if WebShortcutDelivery.shared.route(event, action: .command(action), priority: priority, page: page,
                window: window, windowID: tab.id, generation: generation, selectionGeneration: 0,
                isCurrent: { [weak self, weak page] in
                    guard let self, let page else { return false }
                    return self.controller.page === page && self.controller.navigationGeneration == generation &&
                        !self.address.choosingSpace && !self.address.editing && self.library?.linkWindows[self.tab.id] === self &&
                        Shortcuts.shared.matches(action, event)
                }, perform: { [weak self] in _ = self?.performKey(action, event: event, window: window) }) { return true }
        }
        return performKey(action, event: event, window: window)
    }

    private func handlesInPage(_ action: ShortcutAction) -> Bool {
        switch action.primaryAction {
        case .exitContext, .close, .back, .forward, .reload, .nextTab, .previousTab: true
        case .keepPreview, .openLocation: !isPopup
        case .previewDestination: !eligibleSpaces.isEmpty && tab.url != nil
        default: false
        }
    }

    private func performKey(_ action: ShortcutAction?, event: NSEvent, window: NSWindow) -> Bool {
        switch action?.primaryAction {
        case .exitContext:
            if address.choosingSpace { address.choosingSpace = false }
            else if address.editing, tab.url != nil { address.editing = false }
            else if !event.isARepeat { close() }
            return true
        case .keepPreview where !isPopup:
            if !event.isARepeat { keep() }
            return true
        case .previewDestination where !eligibleSpaces.isEmpty && tab.url != nil:
            if !event.isARepeat { address.choosingSpace.toggle() }
            return true
        case .close: close(); return true
        case .openLocation where !isPopup:
            address.editing = true
            if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor { editor.selectAll(nil) }
            return true
        case .back: controller.page.goBack(); return true
        case .forward: controller.page.goForward(); return true
        case .reload: controller.page.reload(); return true
        case .nextTab: step(by: 1); return true
        case .previousTab: step(by: -1); return true
        case .some: return false
        case .none: break
        }
        if event.keyCode == 53, address.editing, tab.url != nil {
            address.editing = false
            return true
        }
        if let combo = KeyCombo(event: event), combo == KeyCombo("return"), Shortcuts.shared.isAvailable(combo) { keep(); return true }
        return false
    }
}

@Observable private final class PreviewAddress {
    var editing: Bool
    var choosingSpace = false
    init(editing: Bool) { self.editing = editing }
}

private struct LinkPreviewContent: View {
    let tab: BrowserTab
    let page: any EnginePage
    let address: PreviewAddress
    let isPopup: Bool
    let destination: () -> Space?
    let spaces: () -> [Space]
    let navigate: (String) -> Void
    let cycle: () -> Browser.RecentTabCycle?
    let keep: (Space?) -> Void

    private var pageTitle: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tab.displayTitle).font(.callout.weight(.medium))
            if let host = tab.url?.host() { Text(host).font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .lineLimit(1)
    }

    var body: some View {
        @Bindable var address = address
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TabIcon(tab: tab)
                if address.editing {
                    WorkspaceCommandField(initialText: tab.url?.absoluteString ?? "", placeholder: AddressPrompt.placeholder,
                                 inline: nil, onChange: { _, _ in }, onMove: { _ in false }, onSubmit: navigate,
                                 pasteAction: .pasteAndGo { navigate($0.absoluteString) },
                                 onPreview: { _ in false }, onCancel: { address.editing = false })
                } else if isPopup {
                    pageTitle
                } else {
                    Button { address.editing = true } label: { pageTitle }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Edit address")
                }
                Spacer(minLength: 0)
                if isPopup {
                    Button("Open as Tab", systemImage: "arrow.up.right") { keep(nil) }
                    .chromeHint("Open as Tab", shortcut: Shortcuts.shared.isAvailable(KeyCombo("return")) ? "⌘Return" : nil)
                } else {
                    HStack(spacing: 2) {
                        Button { keep(nil) } label: {
                            Text("Open in \(destination()?.name ?? "Space")").lineLimit(1)
                        }
                        .chromeHint("Open in Space", shortcut: Shortcuts.shared.display(.keepPreview))
                        if !spaces().isEmpty {
                            Button { address.choosingSpace.toggle() } label: {
                                Image(systemName: "chevron.down")
                            }
                            .accessibilityLabel("Choose destination Space")
                            .popover(isPresented: $address.choosingSpace, arrowEdge: .bottom) {
                                PreviewSpacePicker(spaces: spaces()) { space in
                                    address.choosingSpace = false
                                    keep(space)
                                }
                            }
                        }
                    }
                    .disabled(tab.url == nil)
                }
            }
            .padding(12)
            .background(PanelFill())
            PageHost(view: page.view, focusesPage: !address.editing)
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
        .overlay { if let cycle = cycle() { RecentTabCycleOverlay(cycle: cycle, space: destination()) } }
    }
}

private struct PreviewSpacePicker: View {
    let spaces: [Space]
    let choose: (Space) -> Void
    @State private var query = ""
    @FocusState private var searching: Bool

    private var matches: [Space] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? spaces : spaces.filter { $0.name.localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search Spaces…", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searching)
                .onSubmit { if let first = matches.first { choose(first) } }
            if matches.isEmpty {
                Text("No results").foregroundStyle(.secondary).padding(6)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(matches) { space in
                            Button { choose(space) } label: {
                                HStack {
                                    SpaceSymbolView(space.symbol).frame(width: 20)
                                    Text(space.name).lineLimit(1)
                                    Spacer()
                                }
                                .padding(5)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: min(CGFloat(matches.count) * 30, 240))
            }
        }
        .padding(10)
        .frame(width: 230)
        .onAppear { searching = true }
    }
}

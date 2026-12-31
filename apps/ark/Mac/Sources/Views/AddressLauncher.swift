import VxShortcuts
import AppKit
import Carbon.HIToolbox
import Suggest

/// A nonactivating address field that sends accepted links through Ark's ordinary external-link router.
@MainActor
final class AddressLauncher: NSObject, NSSearchFieldDelegate, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let preferenceKey = "ark.globalAddressLauncher"
    static let previewKey = "ark.globalAddressLauncher.preview"
    static let shared = AddressLauncher()
    weak var library: Library?

    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var panel: NSPanel?
    private let field = NSSearchField()
    private let resultsView = NSTableView()
    private let resultsScroll = NSScrollView()
    private var results: [Suggestion] = []
    private var selectedResult: Int?
    private weak var resultsBrowser: Browser?
    private var resultsSpaceID: UUID?
    private static let signature: OSType = 0x41726B4C // ArkL

    var recording = false { didSet { refreshRegistration() } }
    private var enabled = false
    private var completionTask: Task<Void, Never>?
    private var completion: InlineCompletion?
    private var lastInput = ""
    private struct Binding: Codable {
        let code: UInt16
        let combo: KeyCombo
    }
    private static let bindingKey = "ark.globalAddressLauncher.binding"
    private var binding = UserDefaults.standard.data(forKey: bindingKey)
        .flatMap { try? JSONDecoder().decode(Binding.self, from: $0) }
        ?? Binding(code: UInt16(kVK_Space), combo: KeyCombo("space", [.command, .shift]))
    var shortcutLabel: String { binding.combo.display }

    func start(library: Library) {
        self.library = library
        if UserDefaults.standard.object(forKey: Self.previewKey) == nil {
            UserDefaults.standard.set(Preferences.externalLinksInPreview, forKey: Self.previewKey)
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                     NSWindow.didBecomeKeyNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowChanged), name: name, object: nil)
        }
        _ = setEnabled(UserDefaults.standard.bool(forKey: Self.preferenceKey))
    }

    @objc private func windowChanged() {
        DispatchQueue.main.async { self.refreshRegistration() }
    }

    func refreshRegistration() {
        let browserInFront = NSApp.isActive && library?.windows.contains {
            $0.nsWindow?.isVisible == true && $0.nsWindow?.isMiniaturized == false
        } == true
        if enabled && !recording && (panel?.isVisible == true || UserDefaults.standard.bool(forKey: Self.previewKey) || !browserInFront) {
            _ = register()
        } else {
            unregister()
        }
    }

    private func unregister() {
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
    }

    func changeShortcut(code: UInt16, combo: KeyCombo) -> Bool {
        let previous = binding
        unregister()
        binding = Binding(code: code, combo: combo)
        guard register() else {
            binding = previous
            refreshRegistration()
            return false
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(binding), forKey: Self.bindingKey)
        refreshRegistration()
        return true
    }

    func setEnabled(_ enabled: Bool) -> Bool {
        self.enabled = enabled
        if enabled, !register() { self.enabled = false; return false }
        if !enabled { panel?.orderOut(nil) }
        refreshRegistration()
        return true
    }

    private func register() -> Bool {
        if registration != nil { return true }
        if handler == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                               nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard status == noErr, id.signature == 0x41726B4C, id.id == 1 else { return OSStatus(eventNotHandledErr) }
                DispatchQueue.main.async { AddressLauncher.shared.togglePanel() }
                return noErr
            }, 1, &type, nil, &handler)
            guard result == noErr else { return false }
        }
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        var flags: UInt32 = 0
        if binding.combo.modifiers.contains(.command) { flags |= UInt32(cmdKey) }
        if binding.combo.modifiers.contains(.shift) { flags |= UInt32(shiftKey) }
        if binding.combo.modifiers.contains(.option) { flags |= UInt32(optionKey) }
        if binding.combo.modifiers.contains(.control) { flags |= UInt32(controlKey) }
        return RegisterEventHotKey(UInt32(binding.code), flags, id,
                                   GetApplicationEventTarget(), 0, &registration) == noErr
    }

    private func togglePanel() {
        if let panel, panel.isVisible { panel.orderOut(nil); return }
        if panel == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 60),
                                styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
                                backing: .buffered, defer: false)
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.level = .floating
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            field.frame = NSRect(x: 12, y: 14, width: 456, height: 32)
            field.controlSize = .large
            field.placeholderString = AddressPrompt.placeholder
            field.delegate = self
            field.target = self
            field.action = #selector(submit)
            field.sendsWholeSearchString = true
            panel.contentView?.addSubview(field)
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("suggestion"))
            resultsView.addTableColumn(column)
            resultsView.headerView = nil
            resultsView.rowHeight = 36
            resultsView.intercellSpacing = .zero
            resultsView.delegate = self
            resultsView.dataSource = self
            resultsView.target = self
            resultsView.action = #selector(chooseResult)
            resultsScroll.documentView = resultsView
            resultsScroll.hasVerticalScroller = true
            resultsScroll.autohidesScrollers = true
            panel.contentView?.addSubview(resultsScroll)
            self.panel = panel
        }
        guard let panel else { return }
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let bounds = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: bounds.midX - panel.frame.width / 2, y: bounds.midY + bounds.height / 5))
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        field.selectText(nil)
    }

    func controlTextDidChange(_ notification: Notification) {
        completionTask?.cancel()
        completion = nil
        selectedResult = nil
        setResults([])
        let text = field.stringValue
        let inserted = text.count > lastInput.count
        lastInput = text
        guard !text.isEmpty, let window = library?.activeWindow,
              !window.currentSpace.isPrivate, window.currentSpace.id != Preferences.agentSpaceID,
              let editor = field.currentEditor() as? NSTextView, !editor.hasMarkedText(),
              editor.selectedRange() == NSRange(location: text.utf16.count, length: 0) else { return }
        let space = window.currentSpace.id
        completionTask = Task { [weak self, weak window, weak editor] in
            guard let window else { return }
            let matches = await window.suggest.localResults(for: text, lastEditWasInsertion: inserted, includeRemote: false)
            guard !Task.isCancelled, let self, let editor,
                  panel?.isKeyWindow == true, library?.activeWindow === window, window.currentSpace.id == space,
                  editor.string == text, !editor.hasMarkedText(),
                  editor.selectedRange() == NSRange(location: text.utf16.count, length: 0) else { return }
            self.setResults(matches.local.filter { row in
                switch row.action { case .open, .openFavorite, .switchToTab, .search: true; case .command: false }
            })
            self.resultsBrowser = window
            self.resultsSpaceID = space
            guard let inline = matches.inline else { return }
            editor.string = inline.fullText
            editor.setSelectedRange(NSRange(location: text.utf16.count, length: inline.completion.utf16.count))
            completion = inline
        }
    }

    @objc private func submit() {
        guard let library else { return }
        if let selectedResult, results.indices.contains(selectedResult) {
            take(results[selectedResult]); return
        }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let accepted = completion.flatMap { $0.fullText == text ? $0.url : nil }
        let url = accepted ?? library.settings.searchShortcuts.lazy.compactMap { $0.resolve(text) }.first
            ?? Bangs.resolve(text)?.url ?? URLNormalizer.urlIfNavigable(text) ?? library.settings.searchEngine.searchURL(for: text)
        panel?.orderOut(nil)
        field.stringValue = ""
        lastInput = ""
        library.openExternal(url, inLinkWindow: UserDefaults.standard.bool(forKey: Self.previewKey))
    }

    private func setResults(_ matches: [Suggestion]) {
        results = matches
        if matches.isEmpty { resultsBrowser = nil; resultsSpaceID = nil }
        resultsView.reloadData()
        guard let panel else { return }
        let height = CGFloat(min(matches.count, 5)) * 36
        let top = panel.frame.maxY
        panel.setContentSize(NSSize(width: 480, height: 60 + height))
        panel.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX, y: top))
        field.frame = NSRect(x: 12, y: height + 14, width: 456, height: 32)
        resultsScroll.frame = NSRect(x: 12, y: 8, width: 456, height: height)
        resultsScroll.isHidden = matches.isEmpty
    }

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard results.indices.contains(row) else { return nil }
        let item = results[row]
        let text = NSTextField(labelWithString: item.subtitle.map { "\(item.title)  ·  \($0)" } ?? item.title)
        text.lineBreakMode = .byTruncatingTail
        text.font = .systemFont(ofSize: 13)
        return text
    }

    @objc private func chooseResult() {
        let index = resultsView.clickedRow
        guard results.indices.contains(index) else { return }
        take(results[index])
    }

    private func take(_ suggestion: Suggestion) {
        guard let library, let browser = resultsBrowser, let space = resultsSpaceID,
              library.windows.contains(where: { $0 === browser }), browser.currentSpace.id == space,
              !browser.currentSpace.isPrivate, space != Preferences.agentSpaceID else { return }
        completionTask?.cancel()
        panel?.orderOut(nil)
        field.stringValue = ""; lastInput = ""; selectedResult = nil
        setResults([])
        let preview = UserDefaults.standard.bool(forKey: Self.previewKey)
        switch suggestion.action {
        case .switchToTab, .openFavorite:
            NSApp.activate()
            browser.perform(suggestion.action, mode: .newTab)
            browser.nsWindow?.makeKeyAndOrderFront(nil)
        case .open(let url): library.openExternal(url, inLinkWindow: preview)
        case .search(let query):
            let url = library.settings.searchShortcuts.lazy.compactMap { $0.resolve(query) }.first
                ?? Bangs.resolve(query)?.url ?? library.settings.searchEngine.searchURL(for: query)
            library.openExternal(url, inLinkWindow: preview)
        case .command: break
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { panel?.orderOut(nil); return true }
        if commandSelector == #selector(NSResponder.moveDown(_:)) || commandSelector == #selector(NSResponder.moveUp(_:)) {
            guard !results.isEmpty else { return false }
            let step = commandSelector == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            let next = selectedResult.map { $0 + step } ?? (step > 0 ? 0 : results.count - 1)
            selectedResult = results.indices.contains(next) ? next : nil
            if let selectedResult { resultsView.selectRowIndexes(IndexSet(integer: selectedResult), byExtendingSelection: false) }
            else { resultsView.deselectAll(nil) }
            return true
        }
        return false
    }

    func windowDidResignKey(_ notification: Notification) {
        completionTask?.cancel()
        completion = nil
        selectedResult = nil
        setResults([])
        panel?.orderOut(nil)
        refreshRegistration()
    }
}

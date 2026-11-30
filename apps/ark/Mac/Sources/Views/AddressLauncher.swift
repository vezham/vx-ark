import AppKit
import Carbon.HIToolbox
import Suggest

/// A nonactivating address field that sends accepted links through Ark's ordinary external-link router.
@MainActor
final class AddressLauncher: NSObject, NSSearchFieldDelegate, NSWindowDelegate {
    static let preferenceKey = "ark.globalAddressLauncher"
    static let previewKey = "ark.globalAddressLauncher.preview"
    static let shared = AddressLauncher()
    weak var library: Library?

    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var panel: NSPanel?
    private let field = NSSearchField()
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
            field.placeholderString = "Search or enter an address"
            field.delegate = self
            field.target = self
            field.action = #selector(submit)
            field.sendsWholeSearchString = true
            panel.contentView?.addSubview(field)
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
        let text = field.stringValue
        let inserted = text.count > lastInput.count
        lastInput = text
        guard inserted, !text.isEmpty, let window = library?.activeWindow,
              !window.currentSpace.isPrivate, window.currentSpace.id != Preferences.agentSpaceID,
              let editor = field.currentEditor() as? NSTextView, !editor.hasMarkedText(),
              editor.selectedRange() == NSRange(location: text.utf16.count, length: 0) else { return }
        let space = window.currentSpace.id
        completionTask = Task { [weak self, weak window, weak editor] in
            guard let window else { return }
            let results = await window.suggest.localResults(for: text, lastEditWasInsertion: true, includeRemote: false)
            guard !Task.isCancelled, let self, let editor, let inline = results.inline,
                  panel?.isKeyWindow == true, library?.activeWindow === window, window.currentSpace.id == space,
                  editor.string == text, !editor.hasMarkedText(),
                  editor.selectedRange() == NSRange(location: text.utf16.count, length: 0) else { return }
            editor.string = inline.fullText
            editor.setSelectedRange(NSRange(location: text.utf16.count, length: inline.completion.utf16.count))
            completion = inline
        }
    }

    @objc private func submit() {
        guard let library else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let accepted = completion.flatMap { $0.fullText == text ? $0.url : nil }
        let url = accepted ?? library.settings.searchShortcuts.lazy.compactMap { $0.resolve(text) }.first
            ?? URLNormalizer.urlIfNavigable(text) ?? library.settings.searchEngine.searchURL(for: text)
        panel?.orderOut(nil)
        field.stringValue = ""
        lastInput = ""
        library.openExternal(url, inLinkWindow: UserDefaults.standard.bool(forKey: Self.previewKey))
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { panel?.orderOut(nil); return true }
        return false
    }

    func windowDidResignKey(_ notification: Notification) {
        completionTask?.cancel()
        completion = nil
        panel?.orderOut(nil)
        refreshRegistration()
    }
}

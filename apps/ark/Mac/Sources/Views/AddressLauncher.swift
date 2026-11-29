import AppKit
import Carbon.HIToolbox
import Suggest

/// A nonactivating address field that sends accepted links through Ark's ordinary external-link router.
@MainActor
final class AddressLauncher: NSObject, NSSearchFieldDelegate, NSWindowDelegate {
    static let preferenceKey = "ark.globalAddressLauncher"
    static let shared = AddressLauncher()
    weak var library: Library?

    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var panel: NSPanel?
    private let field = NSSearchField()
    private static let signature: OSType = 0x41726B4C // ArkL

    func setEnabled(_ enabled: Bool) -> Bool {
        guard enabled else {
            if let registration { UnregisterEventHotKey(registration) }
            registration = nil
            panel?.orderOut(nil)
            return true
        }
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
        return RegisterEventHotKey(UInt32(kVK_Space), UInt32(cmdKey | shiftKey), id,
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

    @objc private func submit() {
        guard let library else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let url = library.settings.searchShortcuts.lazy.compactMap { $0.resolve(text) }.first
            ?? URLNormalizer.urlIfNavigable(text) ?? library.settings.searchEngine.searchURL(for: text)
        panel?.orderOut(nil)
        field.stringValue = ""
        library.openExternal(url)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { panel?.orderOut(nil); return true }
        return false
    }

    func windowDidResignKey(_ notification: Notification) { panel?.orderOut(nil) }
}

import AppKit
import BrowserCore
import WebKit
import WebKitEngine

/// Delivers a shortcut once to the focused web page before applying the browser action.
@MainActor
final class WebShortcutDelivery {
    static let shared = WebShortcutDelivery()

    // WebKit can return an unhandled event through AppKit even after a slow page
    // has timed out. Physical key timestamps increase; a replay keeps its timestamp.
    private let deliveredShortcutTimes = NSMapTable<NSWindow, NSMutableDictionary>.weakToStrongObjects()
    private var shortcutQueues: [UUID: (id: UUID, task: Task<Void, Never>)] = [:]
    private var shortcutConflictSequence: [UUID: (page: UUID, navigation: UInt, selection: UInt, settings: UInt, action: ShortcutTarget)] = [:]

    func forgetWindow(_ id: UUID) {
        shortcutQueues.removeValue(forKey: id)?.task.cancel()
        shortcutConflictSequence[id] = nil
    }

    func isReplay(_ event: NSEvent) -> Bool {
        guard let window = event.window,
              let time = deliveredShortcutTimes.object(forKey: window)?[NSNumber(value: event.keyCode)] as? NSNumber else { return false }
        return event.timestamp <= time.doubleValue
    }

    func route(_ event: NSEvent, action: ShortcutTarget, priority: ShortcutConflictPolicy.Priority,
               page: WebKitPage, window: NSWindow, windowID: UUID, generation: UInt, selectionGeneration: UInt,
               isCurrent: @escaping @MainActor () -> Bool, perform: @escaping @MainActor () -> Void) -> Bool {
        guard let web = page.view as? WKWebView, let responder = window.firstResponder as? NSView,
              responder === web || responder.isDescendant(of: web) else { return false }
        if event.isARepeat { return true }
        if priority == .browser { perform(); return true }
        guard let code = WebKitPage.shortcutDOMCode(for: event.keyCode) else { return false }
        let id = UUID()
        let settingsGeneration = Shortcuts.shared.shortcutSettingsGeneration
        let flags = event.modifierFlags
        let modifiers = (flags.contains(.command) ? 1 : 0) | (flags.contains(.shift) ? 2 : 0) |
                        (flags.contains(.option) ? 4 : 0) | (flags.contains(.control) ? 8 : 0)
        let previous = shortcutQueues[windowID]?.task
        let task = Task { @MainActor [weak self, weak window, weak page, weak web] in
            await previous?.value
            guard let self else { return }
            defer {
                if self.shortcutQueues[windowID]?.id == id { self.shortcutQueues[windowID] = nil }
            }
            guard let window, let page, let web else { return }
            @MainActor func valid() -> Bool {
                guard !Task.isCancelled, window.isKeyWindow, NSApp.isActive, isCurrent(),
                      window.attachedSheet == nil, web.window === window, !web.isHiddenOrHasHiddenAncestor,
                      Shortcuts.shared.shortcutSettingsGeneration == settingsGeneration,
                      let current = window.firstResponder as? NSView else { return false }
                return current === web || current.isDescendant(of: web)
            }
            @MainActor func invalidateSequence() {
                let prior = self.shortcutConflictSequence[windowID]
                if prior?.page == page.id && prior?.navigation == generation && prior?.selection == selectionGeneration &&
                    prior?.settings == settingsGeneration {
                    self.shortcutConflictSequence[windowID] = nil
                }
            }
            guard valid() else { invalidateSequence(); return }
            var result: Bool?
            await page.armShortcutObservation(id: id, code: code, modifiers: modifiers) { claimed in result = claimed }
            guard valid() else { page.cancelShortcutObservation(); invalidateSequence(); return }
            let times = self.deliveredShortcutTimes.object(forKey: window) ?? NSMutableDictionary()
            times[NSNumber(value: event.keyCode)] = NSNumber(value: event.timestamp)
            self.deliveredShortcutTimes.setObject(times, forKey: window)
            if !web.performKeyEquivalent(with: event) { web.keyDown(with: event) }
            // Do not arm the next event until this one has reported or expired: both the
            // native and isolated-world observers currently support one outstanding arm.
            for _ in 0..<50 where result == nil && valid() {
                try? await Task.sleep(for: .milliseconds(10))
            }
            guard valid(), let claimed = result else { page.cancelShortcutObservation(); invalidateSequence(); return }
            let prior = self.shortcutConflictSequence[windowID]
            let second = prior?.page == page.id && prior?.navigation == generation &&
                         prior?.selection == selectionGeneration && prior?.settings == settingsGeneration && prior?.action == action
            switch ShortcutConflictPolicy.decide(priority: priority, observation: claimed ? .claimed : .unclaimed,
                                                secondPress: second) {
            case .browser:
                // Arc counts successive claimed presses. An unclaimed press runs
                // the browser shortcut without using up the pending claimed press.
                if claimed { self.shortcutConflictSequence[windowID] = nil }
                perform()
            case .awaitSecondPress:
                self.shortcutConflictSequence[windowID] = (page.id, generation, selectionGeneration, settingsGeneration, action)
            case .website:
                self.shortcutConflictSequence[windowID] = nil
            }
        }
        shortcutQueues[windowID] = (id, task)
        return true
    }
}

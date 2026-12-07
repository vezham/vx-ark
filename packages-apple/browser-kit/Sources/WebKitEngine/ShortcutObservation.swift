#if os(macOS)
import Foundation
import WebKit

/// A one-shot observer in an isolated world. It is inert until explicitly armed and never
/// reads the event target, text, selection, or any page content.
enum ShortcutObservation {
    static let name = "arkShortcutObservation"
    @MainActor static let world = WKContentWorld.world(name: "ark.shortcut-observation")

    @MainActor static var script: WKUserScript {
        WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
    }

    struct Report: Sendable {
        let id: UUID
        let claimed: Bool
    }

    /// DOM `KeyboardEvent.code` values for macOS virtual key codes. These represent the
    /// physical key, independent of the current keyboard layout or produced character.
    static func domCode(for keyCode: UInt16) -> String? {
        let codes: [UInt16: String] = [
            0: "KeyA", 1: "KeyS", 2: "KeyD", 3: "KeyF", 4: "KeyH", 5: "KeyG", 6: "KeyZ", 7: "KeyX",
            8: "KeyC", 9: "KeyV", 11: "KeyB", 12: "KeyQ", 13: "KeyW", 14: "KeyE", 15: "KeyR",
            16: "KeyY", 17: "KeyT", 18: "Digit1", 19: "Digit2", 20: "Digit3", 21: "Digit4", 22: "Digit6",
            23: "Digit5", 24: "Equal", 25: "Digit9", 26: "Digit7", 27: "Minus", 28: "Digit8", 29: "Digit0",
            30: "BracketRight", 31: "KeyO", 32: "KeyU", 33: "BracketLeft", 34: "KeyI", 35: "KeyP",
            36: "Enter", 37: "KeyL", 38: "KeyJ", 39: "Quote", 40: "KeyK", 41: "Semicolon", 42: "Backslash",
            43: "Comma", 44: "Slash", 45: "KeyN", 46: "KeyM", 47: "Period", 48: "Tab", 49: "Space",
            50: "Backquote", 51: "Backspace", 53: "Escape", 76: "NumpadEnter", 111: "F12",
            123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp"
        ]
        return codes[keyCode]
    }

    final class Handler: NSObject, WKScriptMessageHandler {
        let onReport: @MainActor (WKWebView, WKFrameInfo, Report) -> Void

        init(onReport: @escaping @MainActor (WKWebView, WKFrameInfo, Report) -> Void) {
            self.onReport = onReport
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let rawID = body["id"] as? String, let id = UUID(uuidString: rawID),
                  let claimed = body["claimed"] as? Bool, let webView = message.webView else { return }
            let frame = message.frameInfo
            MainActor.assumeIsolated { onReport(webView, frame, Report(id: id, claimed: claimed)) }
        }
    }

    // Arming is performed by native code in this isolated world, with a unique ID and the
    // expected physical key and modifier mask. The arm is consumed synchronously before the
    // asynchronous report, so repeated matching events cannot reuse the same ID.
    static let source = """
    (() => {
      if (window.__arkShortcutObserver) return;
      let armed = null;
      let generation = 0;
      window.__arkShortcutObserver = {
        arm(id, code, modifiers, timeoutMs = 500) {
          generation++;
          armed = { id, code, modifiers, deadline: performance.now() + timeoutMs };
        },
        cancel() { generation++; armed = null; }
      };
      // A document can enter the back-forward cache without destroying its isolated world.
      // Never let a pending request survive a navigation away and later restoration.
      addEventListener('pagehide', () => { generation++; armed = null; }, true);
      addEventListener('keydown', event => {
        if (!armed || !event.isTrusted || event.repeat) return;
        if (performance.now() > armed.deadline) { armed = null; return; }
        const modifiers = (event.metaKey ? 1 : 0) | (event.shiftKey ? 2 : 0) |
                          (event.altKey ? 4 : 0) | (event.ctrlKey ? 8 : 0);
        if (event.code !== armed.code || modifiers !== armed.modifiers) return;
        const id = armed.id;
        const capturedGeneration = generation;
        armed = null;
        setTimeout(() => {
          if (generation !== capturedGeneration) return;
          try { webkit.messageHandlers.arkShortcutObservation.postMessage({ id, claimed: event.defaultPrevented }); } catch (_) {}
        }, 0);
      }, true);
    })();
    """
}
#endif

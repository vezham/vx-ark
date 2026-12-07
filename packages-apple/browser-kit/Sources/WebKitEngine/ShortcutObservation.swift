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

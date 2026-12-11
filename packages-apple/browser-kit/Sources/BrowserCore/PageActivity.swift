#if canImport(WebKit)
import WebKit

/// Tells the app when a page is playing sound or holds text someone typed, so a busy tab isn't
/// unloaded to save memory. One small script per frame, in its own world, out of the page's reach.
/// Each frame reports only when its answer changes.
package enum PageActivity {
    @MainActor package static let world = WKContentWorld.world(name: "ark.activity")
    package static let messageName = "arkActivity"

    /// One frame's state. `frame` is a token the frame's script made up, unique per document.
    package struct Report: Sendable {
        package let frame: String
        package let playing: Bool
        package let audible: Bool
        package let typed: Bool
        package let registered: Bool
        package let unregistered: Bool
        package let interaction: Bool
        /// A focus transition, separate from media and draft reports.
        package let editing: Bool?
    }

    @MainActor package static var script: WKUserScript {
        WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
    }

    package final class Handler: NSObject, WKScriptMessageHandler {
        private let onReport: @MainActor (WKWebView, WKFrameInfo, Report) -> Void

        package init(onReport: @escaping @MainActor (WKWebView, WKFrameInfo, Report) -> Void) {
            self.onReport = onReport
        }

        package func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let frame = body["frame"] as? String,
                  frame.count <= 32, let webView = message.webView else { return }
            let report = Report(frame: frame, playing: body["playing"] as? Bool ?? false,
                                audible: body["audible"] as? Bool ?? false,
                                typed: body["typed"] as? Bool ?? false, registered: body["registered"] as? Bool ?? false,
                                unregistered: body["unregistered"] as? Bool ?? false,
                                interaction: body["interaction"] as? Bool ?? false,
                                editing: body["editing"] as? Bool)
            let frameInfo = message.frameInfo
            MainActor.assumeIsolated { onReport(webView, frameInfo, report) }
        }
    }

    /// Sound: any audio or video element playing, not muted, with volume up. Typing: a text field,
    /// text area or editable area the person typed into (not a script) that still holds text. A
    /// submitted form's fields stop counting. Fields emptied by a script (a chat sending a message)
    /// are noticed by a slow re-check that only runs while something is typed.
    #if os(macOS)
    private static let reportInteractions = true
    #else
    private static let reportInteractions = false
    #endif
    private static let source = """
    (function () {
      if (window.__arkActivity) return;
      window.__arkActivity = true;
      var frame = Math.random().toString(36).slice(2, 14);
      window.__arkActivityFrame = frame;
      var media = new Set(), fields = new Set(), last = '', recheck = 0;

      function playback() {
        document.querySelectorAll('audio, video').forEach(function (m) { media.add(m); });
        var result = { playing: false, audible: false };
        media.forEach(function (m) {
          if (!m.isConnected && m.paused) { media.delete(m); return; }
          if (!m.paused && !m.ended) {
            result.playing = true;
            if (!m.muted && m.volume > 0) result.audible = true;
          }
        });
        return result;
      }
      function text(f) { return f.isContentEditable ? f.textContent : f.value; }
      function typed() {
        fields.forEach(function (f) { var v = text(f); if (!f.isConnected || !v || !v.trim() || (!f.isContentEditable && v === f.defaultValue)) fields.delete(f); });
        return fields.size > 0;
      }
      function post(playing, audible, t) {
        try { webkit.messageHandlers.\(messageName).postMessage({ frame: frame, playing: playing, audible: audible, typed: t, registered: false, unregistered: false }); } catch (e) {}
      }
      function registerFrame() {
        try { webkit.messageHandlers.\(messageName).postMessage({ frame: frame, audible: false, typed: false, registered: true, unregistered: false }); } catch (e) {}
      }
      function unregisterFrame() {
        try { webkit.messageHandlers.\(messageName).postMessage({ frame: frame, audible: false, typed: false, registered: false, unregistered: true }); } catch (e) {}
      }
      function recordInteraction(event) {
        if (!event.isTrusted) return;
        try { webkit.messageHandlers.\(messageName).postMessage({ frame: frame, interaction: true }); } catch (e) {}
      }
      if (\(reportInteractions)) {
        addEventListener('pointerdown', recordInteraction, true);
        addEventListener('keydown', recordInteraction, true);
      }
      function report() {
        var mediaState = playback(), t = typed();
        var now = (mediaState.playing ? 'p' : '') + (mediaState.audible ? 'a' : '') + (t ? 't' : '');
        if (t && !recheck) recheck = setInterval(report, 10000);
        if (!t && recheck) { clearInterval(recheck); recheck = 0; }
        if (now === last) return;
        last = now;
        post(mediaState.playing, mediaState.audible, t);
      }
      function editable(el) {
        if (!el) return false;
        if (el.isContentEditable) return true;
        if (el instanceof HTMLTextAreaElement) return true;
        if (el instanceof HTMLInputElement)
          return !/^(search|checkbox|radio|range|color|file|submit|button|reset|image|hidden)$/i.test(el.type);
        return false;
      }

      // Report only focus, never field contents. Each frame reports its own transitions.
      function editing(el) {
        if (!el) return false;
        if (el.isContentEditable || document.designMode === 'on') return true;
        if (el.disabled || el.readOnly) return false;
        if (el instanceof HTMLTextAreaElement) return true;
        if (el instanceof HTMLInputElement)
          return !/^(checkbox|radio|range|color|file|submit|button|reset|image|hidden)$/i.test(el.type);
        // Focus events from a closed shadow root expose only its host. WebKit
        // can still identify the active editing selection without reading text.
        return el !== document.body && el !== document.documentElement &&
          el === document.activeElement && document.queryCommandEnabled('insertText');
      }
      var lastEditing, focusCheck = 0;
      function reportEditing(value) {
        if (lastEditing === value) return;
        lastEditing = value;
        try { webkit.messageHandlers.\(messageName).postMessage({ frame: frame, editing: value }); } catch (e) {}
      }
      function focusedElement() {
        var el = document.activeElement;
        while (el && el.shadowRoot && el.shadowRoot.activeElement) el = el.shadowRoot.activeElement;
        return el;
      }
      function checkFocus() {
        reportEditing((window === window.top || document.hasFocus()) && editing(focusedElement()));
      }
      function focusEntered() {
        checkFocus();
        // Closed shadow hosts can receive focus before WebKit updates the editing selection.
        clearTimeout(focusCheck);
        focusCheck = setTimeout(checkFocus, 0);
      }
      function focusLeft() {
        clearTimeout(focusCheck);
        reportEditing(false);
      }
      document.addEventListener('focusin', focusEntered, true);
      document.addEventListener('focusout', focusLeft, true);
      window.addEventListener('focus', focusEntered);
      window.addEventListener('blur', function () {
        focusLeft();
        // A detached tab can keep its DOM editor even while its window is inactive.
        // Recheck after WebKit finishes the focus transition.
        focusCheck = setTimeout(checkFocus, 0);
      });
      window.__arkRefreshEditing = focusEntered;
      if (\(reportInteractions)) {
        // WebKit can move the viewport back to an editor when its live tab regains
        // keyboard focus. Keep the viewport with this document, without blurring the field.
        var editorViewport;
        window.__arkRememberEditorViewport = function () {
          var field = focusedElement();
          editorViewport = editing(field) || field instanceof HTMLIFrameElement ?
            { field: field, x: scrollX, y: scrollY } : null;
        };
        window.__arkRestoreEditorViewport = function () {
          var saved = editorViewport;
          editorViewport = null;
          if (saved && saved.field === focusedElement() && (saved.x !== scrollX || saved.y !== scrollY))
            window.scrollTo({ left: saved.x, top: saved.y, behavior: 'instant' });
        };
        function discardViewport(event) { if (event.isTrusted) editorViewport = null; }
        addEventListener('wheel', discardViewport, { capture: true, passive: true });
        addEventListener('pointerdown', discardViewport, true);
        addEventListener('keydown', discardViewport, true);
        addEventListener('pagehide', function () { editorViewport = null; });
      }
      document.addEventListener('selectionchange', function () {
        // Open-root and ordinary fields are already identified by their focus events.
        var el = document.activeElement;
        if (el && el !== document.body && el !== document.documentElement && !el.shadowRoot &&
            !(el instanceof HTMLInputElement) && !(el instanceof HTMLTextAreaElement)) checkFocus();
      });

      // Coalesce repeated media events so a feed is scanned once per burst.
      var pending = 0;
      function soon() {
        if (pending) return;
        pending = setTimeout(function () { pending = 0; report(); }, 200);
      }

      ['play', 'playing', 'pause', 'ended', 'volumechange', 'emptied'].forEach(function (type) {
        document.addEventListener(type, function (e) {
          if (e.target instanceof HTMLMediaElement) media.add(e.target);
          soon();
        }, true);
      });
      document.addEventListener('input', function (e) {
        if (!e.isTrusted) return;
        var el = e.target && e.target.isContentEditable ? e.target.closest('[contenteditable]') || e.target : e.target;
        if (!editable(el)) return;
        fields.add(el);
        report();
      }, true);
      document.addEventListener('submit', function (e) {
        setTimeout(function () {
          if (!e.defaultPrevented) fields.forEach(function (f) { if (e.target.contains(f)) fields.delete(f); });
          report();
        }, 0);
      }, true);
      window.addEventListener('pagehide', function () {
        if (pending) { clearTimeout(pending); pending = 0; }
        clearTimeout(focusCheck);
        last = ''; post(false, false, false); unregisterFrame();
      });
      window.addEventListener('pageshow', function (e) {
        if (e.persisted) {
          registerFrame(); last = '-'; report();
          lastEditing = undefined; focusEntered();
        }
      });
      registerFrame();
    })();
    """
}
#endif

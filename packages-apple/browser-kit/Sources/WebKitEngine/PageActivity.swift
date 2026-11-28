#if os(macOS)
import WebKit

/// Tells the app when a page is playing sound or holds text someone typed, so a busy tab isn't
/// unloaded to save memory. One small script per frame, in its own world, out of the page's reach.
/// Each frame reports only when its answer changes.
enum PageActivity {
    @MainActor static let world = WKContentWorld.world(name: "ark.activity")
    static let messageName = "arkActivity"

    /// Search's hidden-frame zoom workaround; runs in the isolated activity world.
    @MainActor static var hiddenFrameZoom: WKUserScript {
        WKUserScript(source: #"""
        (() => {
          if (window === top || (innerWidth && innerHeight)) return;
          function check() {
            const root = document.documentElement;
            const laidOut = root && root.offsetWidth;
            if (!innerWidth || !innerHeight || !laidOut) return;
            removeEventListener('resize', check);
            if (Math.abs(root.getBoundingClientRect().width / laidOut - 1) <= 0.004) return;
            try {
              const sheets = Array.from(document.adoptedStyleSheets);
              document.adoptedStyleSheets = [...sheets, new CSSStyleSheet()];
              document.adoptedStyleSheets = sheets;
            } catch (_) {}
          }
          addEventListener('resize', check);
        })();
        """#, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
    }

    /// Meet-only page-world API. The native route still requires a trusted interaction.
    @MainActor static var documentPiPPage: WKUserScript {
        WKUserScript(source: #"""
        (() => {
          if (location.protocol !== 'https:' || location.hostname !== 'meet.google.com' || window.top !== window || 'documentPictureInPicture' in window) return;
          let current = null, disabled = false;
          function watchClose(child) {
            let pageHidden = false;
            child.addEventListener('pagehide', () => {
              pageHidden = true;
              if (current === child) current = null;
            }, {once: true});
            const closeWatch = setInterval(() => {
              if (!child.closed) return;
              clearInterval(closeWatch);
              if (current === child) current = null;
              if (!pageHidden) {
                pageHidden = true;
                try { child.dispatchEvent(new PageTransitionEvent('pagehide', {persisted: false})); } catch (_) {}
              }
            }, 250);
          }
          class ArkDocumentPiPEvent extends Event {
            constructor(type, init = {}) {
              super(type, init);
              Object.defineProperty(this, 'window', { value: init.window || null, enumerable: true });
            }
          }
          class ArkDocumentPiP extends EventTarget {
            get window() { return current && !current.closed ? current : null; }
            async requestWindow(options = {}) {
              if (disabled) throw new DOMException('Document picture-in-picture is disabled', 'NotAllowedError');
              const hasWidth = options.width !== undefined && options.width !== 0;
              const hasHeight = options.height !== undefined && options.height !== 0;
              if (hasWidth !== hasHeight) throw new RangeError('width and height must be supplied together');
              const width = Math.round(Number(options.width) || 400), height = Math.round(Number(options.height) || 300);
              if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0 || width > 10000 || height > 10000) throw new RangeError('invalid size');
              if (current && !current.closed) current.close();
              const child = window.open('about:blank#ark-document-pip', '_blank', `popup,width=${width},height=${height}`);
              if (!child) throw new DOMException('User activation required', 'NotAllowedError');
              current = child;
              watchClose(child);
              this.dispatchEvent(new ArkDocumentPiPEvent('enter', {window: child}));
              return child;
            }
          }
          const pip = new ArkDocumentPiP();
          let onenter = null;
          Object.defineProperty(pip, 'onenter', { get: () => onenter, set(value) {
            if (onenter) pip.removeEventListener('enter', onenter);
            onenter = typeof value === 'function' ? value : null;
            if (onenter) pip.addEventListener('enter', onenter);
          }});
          Object.defineProperty(window, 'documentPictureInPicture', { value: pip, configurable: true });
          const priorPiPClass = Object.getOwnPropertyDescriptor(window, 'DocumentPictureInPicture');
          const priorPiPEvent = Object.getOwnPropertyDescriptor(window, 'DocumentPictureInPictureEvent');
          try {
            Object.defineProperty(window, 'DocumentPictureInPicture', { value: ArkDocumentPiP, configurable: true, writable: true });
            Object.defineProperty(window, 'DocumentPictureInPictureEvent', { value: ArkDocumentPiPEvent, configurable: true, writable: true });
          } catch (_) {}
          let enterHandler = null;
          const media = window.MediaSession && MediaSession.prototype;
          const originalSetActionHandler = media && media.setActionHandler;
          let wrappedSetActionHandler = null;
          const captureMethods = [];
          // Meet uses these as status reports. WebKit treats them as capture controls,
          // which can mute the call when Meet updates its own camera or mic buttons.
          if (media) for (const name of ['setCameraActive', 'setMicrophoneActive']) {
            const descriptor = Object.getOwnPropertyDescriptor(media, name);
            if (!descriptor || typeof descriptor.value !== 'function' || !descriptor.configurable) continue;
            const replacement = function() { return Promise.resolve(); };
            try {
              Object.defineProperty(media, name, {...descriptor, value: replacement});
              captureMethods.push({name, descriptor, replacement});
            } catch (_) {}
          }
          if (originalSetActionHandler) {
            wrappedSetActionHandler = function(action, handler) {
              if (action === 'enterpictureinpicture') {
                enterHandler = typeof handler === 'function' ? handler : null;
                return;
              }
              return originalSetActionHandler.call(this, action, handler);
            };
            try { media.setActionHandler = wrappedSetActionHandler; } catch (_) {}
          }
          window.addEventListener('__arkDocumentPiPEnter', () => {
            if (disabled || !enterHandler || (current && !current.closed)) return;
            try { Promise.resolve(enterHandler({action: 'enterpictureinpicture', enterPictureInPictureReason: 'useraction'})).catch(() => {}); } catch (_) {}
          });
          window.addEventListener('__arkDocumentPiPDisable', () => {
            disabled = true;
            enterHandler = null;
            if (media && media.setActionHandler === wrappedSetActionHandler) media.setActionHandler = originalSetActionHandler;
            for (const item of captureMethods) {
              const current = Object.getOwnPropertyDescriptor(media, item.name);
              if (current && current.value === item.replacement) Object.defineProperty(media, item.name, item.descriptor);
            }
            if (current && !current.closed) current.close();
            if (window.documentPictureInPicture === pip) delete window.documentPictureInPicture;
            for (const [name, installed, previous] of [
              ['DocumentPictureInPicture', ArkDocumentPiP, priorPiPClass],
              ['DocumentPictureInPictureEvent', ArkDocumentPiPEvent, priorPiPEvent]
            ]) {
              if (window[name] !== installed) continue;
              if (previous) Object.defineProperty(window, name, previous);
              else delete window[name];
            }
          }, { once: true });
          window.addEventListener('pagehide', () => { if (current && !current.closed) current.close(); });
        })();
        """#, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page)
    }

    /// One frame's state. `frame` is a token the frame's script made up, unique per document.
    struct Report: Sendable {
        let frame: String
        let audible: Bool
        let typed: Bool
        let registered: Bool
        let unregistered: Bool
        let interaction: Bool
    }

    @MainActor static var script: WKUserScript {
        WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
    }

    final class Handler: NSObject, WKScriptMessageHandler {
        private let onReport: @MainActor (WKWebView, WKFrameInfo, Report) -> Void

        init(onReport: @escaping @MainActor (WKWebView, WKFrameInfo, Report) -> Void) {
            self.onReport = onReport
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let frame = body["frame"] as? String,
                  frame.count <= 32, let webView = message.webView else { return }
            let report = Report(frame: frame, audible: body["audible"] as? Bool ?? false,
                                typed: body["typed"] as? Bool ?? false, registered: body["registered"] as? Bool ?? false,
                                unregistered: body["unregistered"] as? Bool ?? false,
                                interaction: body["interaction"] as? Bool ?? false)
            let frameInfo = message.frameInfo
            MainActor.assumeIsolated { onReport(webView, frameInfo, report) }
        }
    }

    /// Sound: any audio or video element playing, not muted, with volume up. Typing: a text field,
    /// text area or editable area the person typed into (not a script) that still holds text. A
    /// submitted form's fields stop counting. Fields emptied by a script (a chat sending a message)
    /// are noticed by a slow re-check that only runs while something is typed.
    private static let source = """
    (function () {
      if (window.__arkActivity) return;
      window.__arkActivity = true;
      var frame = Math.random().toString(36).slice(2, 14);
      window.__arkActivityFrame = frame;
      var media = new Set(), fields = new Set(), last = '', recheck = 0;

      function audible() {
        document.querySelectorAll('audio, video').forEach(function (m) { media.add(m); });
        var on = false;
        media.forEach(function (m) {
          if (!m.isConnected && m.paused) { media.delete(m); return; }
          if (!m.paused && !m.ended && !m.muted && m.volume > 0) on = true;
        });
        return on;
      }
      function text(f) { return f.isContentEditable ? f.textContent : f.value; }
      function typed() {
        fields.forEach(function (f) { var v = text(f); if (!f.isConnected || !v || !v.trim()) fields.delete(f); });
        return fields.size > 0;
      }
      function post(a, t) {
        try { webkit.messageHandlers.\(messageName).postMessage({ frame: frame, audible: a, typed: t, registered: false, unregistered: false }); } catch (e) {}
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
      addEventListener('pointerdown', recordInteraction, true);
      addEventListener('keydown', recordInteraction, true);
      function report() {
        var a = audible(), t = typed(), now = (a ? 'a' : '') + (t ? 't' : '');
        if (t && !recheck) recheck = setInterval(report, 10000);
        if (!t && recheck) { clearInterval(recheck); recheck = 0; }
        if (now === last) return;
        last = now;
        post(a, t);
      }
      function editable(el) {
        if (!el) return false;
        if (el.isContentEditable) return true;
        if (el instanceof HTMLTextAreaElement) return true;
        if (el instanceof HTMLInputElement)
          return !/^(search|checkbox|radio|range|color|file|submit|button|reset|image|hidden)$/i.test(el.type);
        return false;
      }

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
        fields.forEach(function (f) { if (e.target.contains(f)) fields.delete(f); });
        report();
      }, true);
      window.addEventListener('pagehide', function () {
        if (pending) { clearTimeout(pending); pending = 0; }
        last = ''; post(false, false); unregisterFrame();
      });
      window.addEventListener('pageshow', function (e) { if (e.persisted) { registerFrame(); last = '-'; report(); } });
      registerFrame();
    })();
    """
}
#endif

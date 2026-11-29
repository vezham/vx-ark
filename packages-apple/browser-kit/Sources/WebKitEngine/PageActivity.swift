#if os(macOS)
import BrowserCore
import WebKit

extension PageActivity {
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
}
#endif

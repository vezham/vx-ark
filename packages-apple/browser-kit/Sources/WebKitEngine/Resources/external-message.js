// Adapted from Search (Office Commun), MIT; see apps/ark/THIRD-PARTY-NOTICES.md.
// Experimental and not installed: page-world relay replies can be forged by page scripts.
// The native check therefore cannot serve as an authorization boundary for this wrapper.
(function (listings) {
  const runtime = globalThis.browser && globalThis.browser.runtime;
  if (typeof globalThis.chrome !== 'undefined' || !runtime || typeof runtime.sendMessage !== 'function') return;
  const matches = pattern => {
    if (pattern === '<all_urls>') return location.protocol === 'http:' || location.protocol === 'https:';
    const parts = /^(\*|https?):\/\/([^/]+)(\/.*)$/.exec(pattern);
    if (!parts) return false;
    const scheme = location.protocol.slice(0, -1);
    if (parts[1] === '*' ? scheme !== 'http' && scheme !== 'https' : parts[1] !== scheme) return false;
    let host = parts[2].toLowerCase(), port = '';
    const colon = host.lastIndexOf(':');
    if (colon > 0 && host.indexOf(']') < colon) { port = host.slice(colon + 1); host = host.slice(0, colon); }
    if (port && port !== '*' && port !== location.port) return false;
    const here = location.hostname.toLowerCase();
    if (host === '*') {
      if (!here) return false;
    } else if (host.startsWith('*.')) {
      const base = host.slice(2);
      if (!base.includes('.') || (here !== base && !here.endsWith('.' + base))) return false;
    } else if (host !== here) return false;
    const path = parts[3].replace(/[.+?^${}()|[\]\\]/g, '\\$&').replace(/\*/g, '.*');
    try { return new RegExp('^' + path + '$').test(location.pathname + location.search); } catch (_) { return false; }
  };
  if (!Object.values(listings).some(patterns => Array.isArray(patterns) && patterns.some(matches))) return;
  const authorize = __arkBridge('arkExternalAuthorization');
  const chromeRuntime = {
    sendMessage(id, message, options, callback) {
      if (typeof options === 'function') { callback = options; options = undefined; }
      const sent = authorize.postMessage({ id }).then(allowed => {
        if (allowed !== true) throw new Error('Could not establish connection. Receiving end does not exist.');
        return options === undefined ? runtime.sendMessage(id, message) : runtime.sendMessage(id, message, options);
      });
      if (typeof callback !== 'function') return sent;
      sent.then(reply => callback(reply), error => {
        chromeRuntime.lastError = { message: String(error && error.message || error) };
        try { callback(); } finally { delete chromeRuntime.lastError; }
      });
    }
  };
  if (typeof runtime.connect === 'function') {
    chromeRuntime.connect = function (id, info) {
      let real = null, closed = false, notified = false, sends = Promise.resolve(), receives = Promise.resolve();
      const queue = [], messages = new Set(), disconnects = new Set();
      const event = listeners => ({
        addListener(fn) { if (typeof fn === 'function') listeners.add(fn); },
        removeListener(fn) { listeners.delete(fn); },
        hasListener(fn) { return listeners.has(fn); }
      });
      const port = {
        name: info && typeof info.name === 'string' ? info.name : '',
        onMessage: event(messages), onDisconnect: event(disconnects),
        postMessage(message) {
          if (closed) throw new Error('Attempting to use a disconnected port');
          if (!real) { queue.push(message); return; }
          sends = sends.then(() => authorize.postMessage({ id })).then(ok => {
            if (!ok || closed) return finish();
            try { real.postMessage(message); } catch (_) { finish(); }
          }, finish);
        },
        disconnect() { if (closed) return; closed = true; queue.length = 0; if (real) real.disconnect(); }
      };
      function finish() {
        if (closed || notified) return;
        closed = true; notified = true; queue.length = 0;
        if (real) { try { real.disconnect(); } catch (_) {} }
        disconnects.forEach(fn => { try { fn(port); } catch (_) {} });
      }
      authorize.postMessage({ id }).then(ok => {
        if (!ok || closed) return finish();
        try {
          real = info === undefined ? runtime.connect(id) : runtime.connect(id, info);
          real.onDisconnect.addListener(finish);
          real.onMessage.addListener(message => { receives = receives.then(() => authorize.postMessage({ id })).then(allowed => {
            if (!allowed || closed) return finish();
            messages.forEach(fn => { try { fn(message, port); } catch (_) {} });
          }, finish); });
          queue.splice(0).forEach(message => port.postMessage(message));
        } catch (_) { finish(); }
      }, finish);
      return port;
    };
  }
  Object.defineProperty(globalThis, 'chrome', { value: { runtime: chromeRuntime }, configurable: true, writable: true });
})(__ARK_EXTERNAL_LISTINGS__);

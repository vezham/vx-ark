// Adapted from Search (Office Commun), MIT; see apps/ark/THIRD-PARTY-NOTICES.md.
// WebKit validates destinations and private access; this wrapper only supplies Chrome-compatible names.
(function (listings) {
  const runtime = globalThis.browser && globalThis.browser.runtime;
  if (!runtime || typeof runtime.sendMessage !== 'function') return;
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
  // WebKit, not this page script, is the security boundary for destination and private access.
  const updateKey = Symbol.for('app.vezham.ark.external-runtime-update');
  let reached = Object.keys(listings).filter(id => Array.isArray(listings[id]) && listings[id].some(matches));
  if (typeof globalThis.chrome !== 'undefined') {
    const update = globalThis.chrome && globalThis.chrome.runtime && globalThis.chrome.runtime[updateKey];
    if (typeof update === 'function') update(reached);
    return;
  }
  if (!reached.length) return;
  const chromeRuntime = {
    sendMessage(id, message, options, callback) {
      if (typeof options === 'function') { callback = options; options = undefined; }
      let sent;
      try {
        sent = reached.includes(id)
          ? (options === undefined ? runtime.sendMessage(id, message) : runtime.sendMessage(id, message, options))
          : Promise.reject(new Error('Could not establish connection. Receiving end does not exist.'));
      } catch (error) { sent = Promise.reject(error); }
      if (typeof callback !== 'function') return sent;
      Promise.resolve(sent).then(reply => callback(reply), error => {
        chromeRuntime.lastError = { message: String(error && error.message || error) };
        try { callback(); } finally { delete chromeRuntime.lastError; }
      });
    }
  };
  // This is only a compatibility hint; WebKit independently checks every destination.
  Object.defineProperty(chromeRuntime, updateKey, { value(ids) { reached = ids; } });
  if (typeof runtime.connect === 'function') {
    chromeRuntime.connect = function (id, info) {
      // WebKit checks the live origin and destination, including private access.
      return info === undefined ? runtime.connect(id) : runtime.connect(id, info);
    };
  }
  try { Object.defineProperty(globalThis, 'chrome', { value: { runtime: chromeRuntime }, configurable: true, writable: true }); } catch (_) {}
})(__ARK_EXTERNAL_LISTINGS__);

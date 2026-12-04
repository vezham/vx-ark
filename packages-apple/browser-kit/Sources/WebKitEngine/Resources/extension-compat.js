// Ark: runs in an extension's background before the extension's own code. It fills in what
// WebKit's extension runtime lacks for extensions built for Chrome, and works around two WebKit
// problems in service workers. Plain objects only: wrapping WebKit's API objects in a Proxy breaks
// message delivery.
(() => {
  if (globalThis.__arkCompat) return;
  globalThis.__arkCompat = true;
  const isWorker = typeof window === 'undefined';
  // Extension sandboxes may remove globals after this script starts. Keep the
  // platform functions and constructors used by callbacks for their lifetime.
  const encodeBase64 = globalThis.btoa?.bind(globalThis);
  const decodeBase64 = globalThis.atob?.bind(globalThis);
  const CompatURL = globalThis.URL, CompatBlob = globalThis.Blob, CompatDOMException = globalThis.DOMException;
  // Our callbacks must keep using WebKit's original API even if extension
  // code later replaces or removes its global binding.
  const chrome = globalThis.chrome;
  // WebKit can deadlock when an extension service worker stores a CryptoKey:
  // IndexedDB asks the same web-process thread to serialize the key while that
  // thread is blocked waiting for IndexedDB. Fail with DataCloneError so
  // libraries can take their normal unsupported-storage fallback.
  if (isWorker && globalThis.IDBObjectStore && typeof globalThis.CryptoKey === 'function') {
    // Some extension sandboxes remove globals after startup; retain the constructors used below.
    const CryptoKeyClass = globalThis.CryptoKey, BlobClass = globalThis.Blob, CloneError = globalThis.DOMException;
    const holdsCryptoKey = (value) => {
      const seen = new Set(), pending = [value];
      let visited = 0;
      while (pending.length && visited++ < 20000) {
        const item = pending.pop();
        if (!item || typeof item !== 'object' || seen.has(item)) continue;
        if (item instanceof CryptoKeyClass) return true;
        seen.add(item);
        if (ArrayBuffer.isView(item) || item instanceof ArrayBuffer
            || (BlobClass && item instanceof BlobClass)) continue;
        if (item instanceof Map) { for (const [key, entry] of item) pending.push(key, entry); continue; }
        if (item instanceof Set) { for (const entry of item) pending.push(entry); continue; }
        for (const key of Object.keys(item)) pending.push(item[key]);
      }
      return false;
    };
    const cloneError = () => new CloneError(
      "A CryptoKey can't be stored from an extension service worker in this browser.", 'DataCloneError');
    const guardStoreMethod = (prototype, name) => {
      const original = prototype && prototype[name];
      if (typeof original !== 'function') return;
      Object.defineProperty(prototype, name, {
        configurable: true,
        writable: true,
        value: function (value, ...rest) {
          if (holdsCryptoKey(value)) throw cloneError();
          return original.call(this, value, ...rest);
        },
      });
    };
    guardStoreMethod(globalThis.IDBObjectStore.prototype, 'put');
    guardStoreMethod(globalThis.IDBObjectStore.prototype, 'add');
    if (globalThis.IDBCursor) guardStoreMethod(globalThis.IDBCursor.prototype, 'update');
  }
  const roots = [globalThis.chrome, globalThis.browser].filter((r, i, all) => r && all.indexOf(r) === i);
  // WebKit may drop a namespace's JS wrapper (and anything added to it) and hand out a fresh one, so
  // keep a reference to every object patched here.
  const kept = [];
  const keep = (o) => { kept.push(o); return o; };
  globalThis.__arkCompatKept = kept;

  // WebKit can echo a worker's first native-port messages before the browser
  // receives the connection. Wait for the browser before sending them, and
  // answer its heartbeat so WebKit does not retire a worker holding a port.
  if (isWorker && typeof chrome?.runtime?.connectNative === 'function') {
    try {
      const workerSession = `${Date.now()}-${Math.random().toString(36).slice(2)}`;
      const probe = chrome.runtime.connectNative('ark.websocket');
      const portProto = Object.getPrototypeOf(probe);
      const eventProto = Object.getPrototypeOf(probe.onMessage);
      probe.disconnect();
      const post = portProto.postMessage, add = eventProto.addListener;
      const remove = eventProto.removeListener, has = eventProto.hasListener;
      if (typeof post === 'function' && typeof add === 'function' && typeof remove === 'function' && typeof has === 'function') {
        const toPages = new WeakSet(), nativeEvents = new WeakSet(), ports = new WeakMap();
        for (const [space, name] of [[chrome.runtime, 'connect'], [chrome.tabs, 'connect']]) {
          const original = space && space[name];
          if (typeof original !== 'function') continue;
          try { Object.defineProperty(space, name, { configurable: true, writable: true, value: function (...args) {
            const port = original.apply(space, args); toPages.add(port); return port;
          } }); } catch (_) {}
        }
        const wrapped = new WeakMap();
        const wrapper = (event, listener, create) => {
          let listeners = wrapped.get(event);
          if (!listeners && create) { listeners = new Map(); wrapped.set(event, listeners); }
          let result = listeners?.get(listener);
          if (!result && create) {
            result = function (message, ...rest) {
              if (nativeEvents.has(event) && message && typeof message === 'object'
                  && Object.keys(message).length === 1 && ['here', 'alive'].includes(message.__arkNative)) return;
              return listener.call(this, message, ...rest);
            };
            listeners.set(listener, result);
          }
          return result;
        };
        Object.defineProperty(eventProto, 'addListener', { configurable: true, writable: true, value: function (fn) {
          return add.call(this, typeof fn === 'function' ? wrapper(this, fn, true) : fn);
        } });
        Object.defineProperty(eventProto, 'removeListener', { configurable: true, writable: true, value: function (fn) {
          const w = typeof fn === 'function' && wrapper(this, fn, false);
          if (w) wrapped.get(this).delete(fn);
          return remove.call(this, w || fn);
        } });
        Object.defineProperty(eventProto, 'hasListener', { configurable: true, writable: true, value: function (fn) {
          return has.call(this, (typeof fn === 'function' && wrapper(this, fn, false)) || fn);
        } });
        Object.defineProperty(portProto, 'postMessage', { configurable: true, writable: true, value: function (message) {
          let state = ports.get(this);
          if (!state) {
            const native = !toPages.has(this) && this.sender == null && typeof this.name === 'string' && !/^ark(\.|$)/.test(this.name);
            state = { held: native ? [] : null };
            ports.set(this, state);
            if (native) {
              const port = this;
              nativeEvents.add(port.onMessage);
              const flush = () => { const list = state.held; state.held = null; for (const m of list || []) post.call(port, m); };
              let tries = 0;
              const again = () => {
                if (!state.held) return;
                if (tries++ >= 20) { flush(); return; }
                try { post.call(port, { __arkNative: 'here?', session: workerSession }); } catch (_) {}
                setTimeout(again, 100 * Math.min(tries, 5));
              };
              add.call(port.onMessage, (m) => {
                if (m?.__arkNative === 'here' && state.held) flush();
                if (m?.__arkNative === 'alive') { try { post.call(port, { __arkNative: 'beat' }); } catch (_) {} }
              });
              add.call(port.onDisconnect, () => { state.held = null; });
              again();
            }
          }
          if (state.held) {
            if (state.held.length >= 128) throw new Error('Native messaging connection is not ready');
            state.held.push(message); return;
          }
          return post.call(this, message);
        } });
      }
    } catch (_) { /* Leave WebKit's native port behavior unchanged if its API cannot be patched. */ }
  }

  // Chrome exposes these well-known symbols to extension bundles (Bitwarden uses them as
  // disposal keys); WebKit may not. Keep the fallbacks stable across extension contexts.
  for (const name of ['dispose', 'asyncDispose']) {
    if (Symbol[name] === undefined) {
      try { Object.defineProperty(Symbol, name, { value: Symbol.for(`Symbol.${name}`) }); } catch (e) {}
    }
  }
  // WebKit removed requestIdleCallback; some password-manager extensions require it at startup.
  if (typeof globalThis.requestIdleCallback !== 'function') {
    const idle = new Map();
    let idleId = 0;
    globalThis.requestIdleCallback = (callback) => {
      const id = ++idleId;
      idle.set(id, setTimeout(() => {
        if (!idle.delete(id)) return;
        const start = Date.now();
        callback({ didTimeout: false, timeRemaining: () => Math.max(0, 50 - (Date.now() - start)) });
      }, 1));
      return id;
    };
    globalThis.cancelIdleCallback = (id) => {
      const timer = idle.get(id);
      if (timer !== undefined) { idle.delete(id); clearTimeout(timer); }
    };
  }

  const event = () => {
    const listeners = new Set();
    return {
      addListener(fn) { listeners.add(fn); },
      removeListener(fn) { listeners.delete(fn); },
      hasListener(fn) { return listeners.has(fn); },
      hasListeners() { return listeners.size > 0; },
      dispatch(...args) { for (const fn of [...listeners]) { try { fn(...args); } catch (error) { setTimeout(() => { throw error; }); } } },
    };
  };
  const notificationClicked = (() => {
    const listeners = new Set();
    return {
      addListener(fn) { if (typeof fn === 'function') listeners.add(fn); },
      removeListener(fn) { listeners.delete(fn); },
      hasListener(fn) { return listeners.has(fn); },
      hasListeners() { return listeners.size > 0; },
      dispatch(id) { for (const fn of [...listeners]) { try { fn(id); } catch (error) { setTimeout(() => { throw error; }); } } },
    };
  })();
  const downloadCreated = event(), downloadChanged = event(), displayChanged = event(), passwordSavingChanged = event(), sessionsChanged = event();
  const historyVisited = event(), historyRemoved = event();
  const bookmarkCreated = event(), bookmarkChanged = event(), bookmarkMoved = event(), bookmarkRemoved = event();
  const storageAttached = event(), storageDetached = event();
  const readingAdded = event(), readingRemoved = event(), readingUpdated = event();
  function passwordSavingSetting(root) {
    const call = (action, details, cb) => {
      if (typeof details === 'function') { cb = details; details = {}; }
      details = details || {};
      const message = { action };
      if (action === 'set') message.value = details.value;
      const p = details.incognito || (details.scope && details.scope !== 'regular')
        ? Promise.reject(new Error('Private setting scope is not supported'))
        : Promise.resolve(root.runtime.sendNativeMessage('ark.privacy', message));
      return completeCallback(p.then(value => action === 'get' ? value : undefined), cb, action !== 'get');
    };
    return { get: (details, cb) => call('get', details, cb), set: (details, cb) => call('set', details, cb),
      clear: (details, cb) => call('clear', details, cb), onChange: passwordSavingChanged };
  }
  const unsupported = (name) => (...args) => completeCallback(Promise.reject(new Error(`${name} isn't supported in Ark`)), args[args.length - 1], true);
  const resolves = (value) => (...args) => completeCallback(Promise.resolve(value), args[args.length - 1]);

  // Chrome exposes callback failures only while that callback is running.
  const callbackFailure = (error, callback, empty = false) => {
    const runtime = chrome?.runtime;
    let previous, installed = false;
    try {
      previous = Object.getOwnPropertyDescriptor(runtime, 'lastError');
      Object.defineProperty(runtime, 'lastError', { configurable: true, value: { message: String(error?.message || error) } });
      installed = true;
    } catch (_) {
      try {
        const value = { message: String(error?.message || error) };
        runtime.lastError = value;
        installed = runtime.lastError === value;
      } catch (_) {}
    }
    try { if (empty) callback(); else callback(undefined); }
    finally {
      if (installed) {
        try { if (previous) Object.defineProperty(runtime, 'lastError', previous); else delete runtime.lastError; } catch (_) {}
      }
    }
  };
  const completeCallback = (promise, callback, empty = false) => {
    if (typeof callback !== 'function') return promise;
    promise.then(value => { if (empty) callback(); else callback(value); }, error => callbackFailure(error, callback, empty));
  };

  // Namespaces WebKit doesn't have. Events never fire; calls either answer the way a browser with
  // nothing to report would, or reject.
  const namespaces = {
    // Real macOS notifications, through Ark (ExtensionBridges.swift). Clicks are relayed to the
    // extension's background while it is loaded; close and button events aren't bridged yet.
    notifications: () => ({
      create: (...args) => {
        const cb = typeof args[args.length - 1] === 'function' ? args.pop() : null;
        const id = typeof args[0] === 'string' ? args[0] : `ark-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
        const o = (typeof args[0] === 'string' ? args[1] : args[0]) || {};
        const body = { action: 'create', id, title: o.title || '', message: o.message || o.contextMessage || '' };
        if (cb) {
          chrome.runtime.sendNativeMessage('ark.notifications', body, () => cb(chrome.runtime.lastError ? undefined : id));
          return;
        }
        return bridge('ark.notifications', body).then(() => id);
      },
      update: (id, options = {}, cb) => {
        options = options || {};
        const body = { action: 'update', id };
        if (typeof options.title === 'string') body.title = options.title;
        if (typeof options.message === 'string') body.message = options.message;
        const p = bridge('ark.notifications', body).then(Boolean);
        return completeCallback(p, cb);
      },
      clear: (id, cb) => completeCallback(bridge('ark.notifications', { action: 'clear', id }).then(Boolean), cb),
      getAll: (cb) => {
        const p = bridge('ark.notifications', { action: 'getAll' });
        return completeCallback(p, cb);
      },
      getPermissionLevel: (cb) => {
        if (typeof cb === 'function') { chrome.runtime.sendNativeMessage('ark.notifications', { action: 'permission' }, cb); return; }
        return bridge('ark.notifications', { action: 'permission' });
      },
      onClicked: notificationClicked, onClosed: event(), onButtonClicked: event(), onShowSettings: event(), onPermissionLevelChanged: event(),
    }),
    idle: () => {
      let threshold = 60, timer = null, last, generation = 0;
      const listeners = new Set();
      const query = (seconds) => bridge('ark.idle', { seconds });
      const poll = async () => {
        const current = generation;
        try {
          const state = await query(threshold);
          if (current !== generation || !listeners.size) return;
          if (last !== undefined && state !== last) for (const fn of [...listeners]) {
            try { fn(state); } catch (error) { setTimeout(() => { throw error; }); }
          }
          last = state;
        } catch (_) {}
      };
      const onStateChanged = {
        addListener(fn) {
          if (typeof fn !== 'function') return;
          listeners.add(fn);
          if (!timer) { generation++; last = undefined; poll(); timer = setInterval(poll, 15000); }
        },
        removeListener(fn) {
          listeners.delete(fn);
          if (!listeners.size && timer) { clearInterval(timer); timer = null; generation++; last = undefined; }
        },
        hasListener(fn) { return listeners.has(fn); },
        hasListeners() { return listeners.size > 0; },
      };
      return {
        queryState: (seconds, cb) => {
          const p = query(seconds);
          return completeCallback(p, cb);
        },
        setDetectionInterval(seconds) {
          if (Number.isFinite(seconds) && seconds >= 15) { threshold = seconds; generation++; last = undefined; if (listeners.size) poll(); }
        },
        getAutoLockDelay: resolves(0), onStateChanged,
      };
    },
    power: () => ({
      requestKeepAwake: (level) => { bridge('ark.power', { action: 'request', level }).catch(() => {}); },
      releaseKeepAwake: () => { bridge('ark.power', { action: 'release' }).catch(() => {}); },
      reportActivity: () => { bridge('ark.power', { action: 'activity' }).catch(() => {}); },
    }),
    fontSettings: () => {
      const read = (action) => (details, cb) => {
        if (typeof details === 'function') cb = details;
        const p = bridge('ark.fontSettings', { action });
        return completeCallback(p, cb);
      };
      return {
        getFontList: read('list'), getFont: read('font'), getDefaultFontSize: read('defaultSize'),
        getDefaultFixedFontSize: read('fixedSize'), getMinimumFontSize: read('minimumSize'),
        setFont: unsupported('fontSettings.setFont'), clearFont: unsupported('fontSettings.clearFont'),
        setDefaultFontSize: unsupported('fontSettings.setDefaultFontSize'), clearDefaultFontSize: unsupported('fontSettings.clearDefaultFontSize'),
        setDefaultFixedFontSize: unsupported('fontSettings.setDefaultFixedFontSize'), clearDefaultFixedFontSize: unsupported('fontSettings.clearDefaultFixedFontSize'),
        setMinimumFontSize: unsupported('fontSettings.setMinimumFontSize'), clearMinimumFontSize: unsupported('fontSettings.clearMinimumFontSize'),
        onFontChanged: event(), onDefaultFontSizeChanged: event(), onDefaultFixedFontSizeChanged: event(), onMinimumFontSizeChanged: event(),
      };
    },
    system: () => {
      const read = (name) => (cb) => {
        const p = bridge(`ark.system.${name}`, {});
        return completeCallback(p, cb);
      };
      const display = read('display');
      const storageCall = (request, cb) => {
        const p = bridge('ark.system.storage', request);
        return completeCallback(p, cb);
      };
      return { cpu: { getInfo: read('cpu') }, memory: { getInfo: read('memory') },
        display: { getInfo: (options, cb) => display(typeof options === 'function' ? options : cb), onDisplayChanged: displayChanged },
        storage: { getInfo: (cb) => storageCall({ action: 'info' }, cb),
          getAvailableCapacity: (id, cb) => storageCall({ action: 'available', id }, cb),
          ejectDevice: unsupported('system.storage.ejectDevice'), onAttached: storageAttached, onDetached: storageDetached } };
    },
    search: () => ({
      query: (details = {}, cb) => {
        const p = (async () => {
          if (details.tabId !== undefined) {
            if (!Number.isInteger(details.tabId) || details.disposition !== undefined) throw new Error('Invalid search destination');
            const tab = await chrome.tabs.get(details.tabId);
            if (!tab || tab.incognito !== false) throw new Error('Search requires an ordinary tab');
            const url = await bridge('ark.search', { action: 'url', text: details.text });
            await chrome.tabs.update(details.tabId, { url });
          } else {
            await bridge('ark.search', details);
          }
        })();
        return completeCallback(p, cb, true);
      },
    }),
    sessions: () => {
      const call = (body, cb) => {
        const p = bridge('ark.sessions', body);
        return completeCallback(p, cb);
      };
      return {
        MAX_SESSION_RESULTS: 25,
        getRecentlyClosed: (filter, cb) => call({ action: 'recent', ...(typeof filter?.maxResults === 'number' ? { maxResults: filter.maxResults } : {}) }, typeof filter === 'function' ? filter : cb),
        getDevices: (filter, cb) => call({ action: 'devices' }, typeof filter === 'function' ? filter : cb),
        restore: (id, cb) => {
          if (id !== undefined && typeof id !== 'function' && typeof id !== 'string') {
            const p = Promise.reject(new Error('Invalid session ID'));
            return completeCallback(p, cb);
          }
          return call({ action: 'restore', ...(typeof id === 'string' ? { id } : {}) }, typeof id === 'function' ? id : cb);
        },
        onChanged: sessionsChanged,
      };
    },
    topSites: () => ({
      get: (cb) => {
        const p = bridge('ark.topSites', {});
        return completeCallback(p, cb);
      },
    }),
    bookmarks: () => {
      const call = (action, query, cb) => {
        const p = bridge('ark.bookmarks', { action, query });
        return completeCallback(p, cb);
      };
      return {
        onCreated: bookmarkCreated, onChanged: bookmarkChanged, onMoved: bookmarkMoved, onRemoved: bookmarkRemoved,
        getTree: (cb) => call('getTree', {}, cb),
        getSubTree: (id, cb) => call('getSubTree', { id }, cb),
        getChildren: (id, cb) => call('getChildren', { id }, cb),
        get: (id, cb) => call('get', Array.isArray(id) ? { ids: id } : { id }, cb),
        getRecent: (count, cb) => call('getRecent', { count }, cb),
        search: (query, cb) => call('search', typeof query === 'string' ? { text: query } : (query || {}), cb),
        create: (details, cb) => call('create', details || {}, cb),
        update: (id, changes, cb) => call('update', { ...(changes || {}), id }, cb),
        move: (id, destination, cb) => call('move', { ...(destination || {}), id }, cb),
        remove: (id, cb) => {
          const p = call('remove', { id }).then(() => undefined);
          return completeCallback(p, cb, true);
        },
        removeTree: (id, cb) => {
          const p = call('removeTree', { id }).then(() => undefined);
          return completeCallback(p, cb, true);
        },
      };
    },
    browsingData: () => {
      const call = (action, options, data, cb) => {
        const p = bridge('ark.browsingData', { action, options, data });
        return completeCallback(p, cb);
      };
      const api = {
        settings: (cb) => call('settings', {}, {}, cb),
        remove: (options, data, cb) => {
          const p = call('remove', options || {}, data || {}).then(() => undefined);
          return completeCallback(p, cb, true);
        },
      };
      for (const [method, type] of Object.entries({ removeCache: 'cache', removeCacheStorage: 'cacheStorage',
        removeAppcache: 'appcache', removeCookies: 'cookies', removeLocalStorage: 'localStorage',
        removeIndexedDB: 'indexedDB', removeServiceWorkers: 'serviceWorkers', removeWebSQL: 'webSQL',
        removeFileSystems: 'fileSystems', removeHistory: 'history' })) {
        api[method] = (options, cb) => api.remove(options, { [type]: true }, cb);
      }
      return api;
    },
    readingList: () => {
      const call = (action, query, cb, returnsValue = false) => {
        const p = bridge('ark.readingList', { action, query: query || {} }).then((value) => returnsValue ? value : undefined);
        return completeCallback(p, cb, !returnsValue);
      };
      return {
        query: (query, cb) => call('query', query, cb, true),
        addEntry: (entry, cb) => call('add', entry, cb),
        updateEntry: (entry, cb) => call('update', entry, cb),
        removeEntry: (entry, cb) => call('remove', entry, cb),
        onEntryAdded: readingAdded, onEntryRemoved: readingRemoved, onEntryUpdated: readingUpdated,
      };
    },
    history: () => {
      const read = (action) => (query, cb) => {
        const p = bridge('ark.history', { action, query: query || {} });
        return completeCallback(p, cb);
      };
      const write = (action) => (query, cb) => {
        if (typeof query === 'function') { cb = query; query = {}; }
        const p = bridge('ark.history', { action, query: query || {} }).then(() => undefined);
        return completeCallback(p, cb, true);
      };
      return { search: read('search'), getVisits: read('visits'),
        addUrl: write('add'), deleteUrl: write('deleteURL'),
        deleteRange: write('deleteRange'), deleteAll: write('deleteAll'),
        onVisited: historyVisited, onVisitRemoved: historyRemoved };
    },
    management: (previous = {}, root = globalThis.chrome || globalThis.browser) => managementAPI(root, previous),
    privacy: () => {
      const setting = () => ({ get: resolves({ value: false, levelOfControl: 'not_controllable' }), set: resolves(undefined), clear: resolves(undefined), onChange: event() });
      return { services: { passwordSavingEnabled: passwordSavingSetting(chrome), autofillAddressEnabled: setting(), autofillCreditCardEnabled: setting(), autofillEnabled: setting() }, network: {}, websites: {} };
    },
    // Saved to the Downloads folder by Ark and listed in its Downloads panel. blob: URLs are read
    // here first, since only this extension can read them.
    downloads: () => ({
      download: (o = {}, cb) => {
        const p = (async () => {
          let url = o.url || '';
          if (url.startsWith('blob:')) {
            const buf = await (await fetch(url)).arrayBuffer();
            if (buf.byteLength > 50 * 1024 * 1024) throw new Error('downloads.download: blobs over 50 MB aren\'t supported in Ark yet');
            let bin = '';
            const bytes = new Uint8Array(buf);
            for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
            url = 'data:application/octet-stream;base64,' + encodeBase64(bin);
          }
          return bridge('ark.downloads', { action: 'download', url, filename: o.filename || '' });
        })();
        return completeCallback(p, cb);
      },
      search: (query = {}, cb) => {
        const p = bridge('ark.downloads', { action: 'search', query });
        return completeCallback(p, cb);
      },
      cancel: (id, cb) => {
        const p = bridge('ark.downloads', { action: 'cancel', id }).then(() => undefined);
        return completeCallback(p, cb, true);
      },
      show: (id, cb) => {
        const p = bridge('ark.downloads', { action: 'show', id }).then(() => undefined);
        return completeCallback(p, cb, true);
      },
      open: unsupported('downloads.open'),
      onCreated: downloadCreated, onChanged: downloadChanged, onErased: event(), onDeterminingFilename: event(),
    }),
    // A hidden extension page Ark keeps for the extension (ExtensionOffscreen.swift).
    offscreen: () => ({
      createDocument: (p) => offscreenCall('create', p && p.url).then(() => undefined),
      closeDocument: () => offscreenCall('close').then(() => undefined),
      hasDocument: () => offscreenCall('has').then((url) => !!url),
      Reason: offscreenReasons,
    }),
    // The side panel is Ark's right panel. open() shows it; openPanelOnActionClick makes the toolbar
    // button open it, as in Chrome.
    sidePanel: () => {
      const call = (body, callback, returnsValue = false) => {
        if (typeof callback === 'function') {
          chrome.runtime.sendNativeMessage('ark.sidepanel', body, value => callback(returnsValue ? value : undefined));
          return;
        }
        return bridge('ark.sidepanel', body).then(value => returnsValue ? value : undefined);
      };
      return {
        setOptions: (o = {}, cb) => call({
          action: 'options', path: typeof o.path === 'string' ? o.path : null,
          ...(typeof o.enabled === 'boolean' ? { enabled: o.enabled } : {}),
        }, cb),
        getOptions: (o = {}, cb) => call({ action: 'getOptions' }, typeof o === 'function' ? o : cb, true),
        setPanelBehavior: (b = {}, cb) => call({ action: 'behavior', openPanelOnActionClick: !!b.openPanelOnActionClick }, cb),
        getPanelBehavior: (cb) => call({ action: 'getBehavior' }, cb, true),
        open: (o = {}, cb) => call({ action: 'open' }, typeof o === 'function' ? o : cb),
      };
    },
    // Ark pin folders are not extension tab groups. Report no groups and reject mutating APIs.
    tabGroups: () => ({
      TAB_GROUP_ID_NONE: -1,
      Color: Object.fromEntries(['GREY', 'BLUE', 'RED', 'YELLOW', 'GREEN', 'PINK', 'PURPLE', 'CYAN', 'ORANGE'].map(c => [c, c.toLowerCase()])),
      query: resolves([]), get: unsupported('tabGroups.get'), update: unsupported('tabGroups.update'), move: unsupported('tabGroups.move'),
      onCreated: event(), onUpdated: event(), onMoved: event(), onRemoved: event(),
    }),
    // Ark does not expose Chrome's DevTools protocol to extensions. Explicit rejections let
    // extensions disable debugger-dependent features instead of failing on a missing namespace.
    debugger: () => ({
      attach: unsupported('debugger.attach'), detach: unsupported('debugger.detach'),
      sendCommand: unsupported('debugger.sendCommand'), getTargets: resolves([]),
      onEvent: event(), onDetach: event(),
    }),
    identity: () => ({ launchWebAuthFlow: (details = {}, cb) => {
      const p = bridge('ark.identity', { url: String(details.url || ''), interactive: !!details.interactive,
        timeout: details.timeoutMsForNonInteractive || 5000 });
      return completeCallback(p, cb);
    }, getRedirectURL: (p = '') => `https://${chrome.runtime.id}.chromiumapp.org/${p}`, onSignInChanged: event() }),
    contentSettings: () => ({}),
  };
  // Events missing from namespaces WebKit does have.
  const events = {
    runtime: ['onStartup', 'onInstalled', 'onSuspend', 'onSuspendCanceled', 'onUpdateAvailable', 'onConnectExternal', 'onMessageExternal', 'onRestartRequired'],
    tabs: ['onCreated', 'onRemoved', 'onUpdated', 'onActivated', 'onReplaced', 'onHighlighted', 'onMoved', 'onAttached', 'onDetached', 'onZoomChange'],
    windows: ['onCreated', 'onRemoved', 'onFocusChanged', 'onBoundsChanged'],
    webNavigation: ['onCreatedNavigationTarget', 'onBeforeNavigate', 'onCommitted', 'onCompleted', 'onDOMContentLoaded', 'onErrorOccurred', 'onHistoryStateUpdated', 'onReferenceFragmentUpdated', 'onTabReplaced'],
    webRequest: ['onAuthRequired', 'onBeforeRedirect', 'onBeforeRequest', 'onBeforeSendHeaders', 'onSendHeaders', 'onHeadersReceived', 'onResponseStarted', 'onCompleted', 'onErrorOccurred'],
    action: ['onClicked', 'onUserSettingsChanged'],
    contextMenus: ['onClicked'],
    alarms: ['onAlarm'],
    permissions: ['onAdded', 'onRemoved'],
    commands: ['onCommand'],
  };
  const offscreenCall = (action, url) => chrome.runtime.sendNativeMessage('ark.offscreen', { action, url });
  const bridge = (name, body) => chrome.runtime.sendNativeMessage(name, body);
  function userScriptsAPI(root) {
    const scripting = root.scripting, tag = 'ark-us-';
    let token = '';
    const native = (body) => root.runtime.sendNativeMessage('ark.userScripts', body);
    const call = (action, data = {}) => native({ action, token, ...data });
    const locked = async (work) => {
      const deadline = Date.now() + 10000;
      while (!token) {
        token = await native({ action: 'acquire' });
        if (token) break;
        if (Date.now() >= deadline) throw new Error('Another user-script operation is still running');
        await new Promise(resolve => setTimeout(resolve, 100));
      }
      try { return await work(); }
      finally { const held = token; token = ''; await native({ action: 'release', token: held }).catch(() => {}); }
    };
    const list = () => call('list');
    const save = (scripts) => call('save', { scripts });
    const validate = (script) => {
      if (!script || typeof script.id !== 'string' || !script.id || !Array.isArray(script.matches) || !script.matches.length
          || !Array.isArray(script.js) || !script.js.length) throw new Error('Invalid user script');
      // WebKit has no equivalent of Chrome's restricted USER_SCRIPT world. Do not silently give it
      // an extension content-script world with broader privileges.
      if (script.world !== 'MAIN' || script.worldId !== undefined) throw new Error('Only the MAIN user-script world is supported');
    };
    const content = async (script) => {
      validate(script);
      return { id: tag + script.id, matches: script.matches, excludeMatches: script.excludeMatches || [],
        js: [await call('file', { script })], runAt: script.runAt || 'document_idle',
        allFrames: !!script.allFrames, world: 'MAIN', persistAcrossSessions: false };
    };
    const registered = async () => (await scripting.getRegisteredContentScripts()).filter(s => s.id.startsWith(tag));
    const select = (filter, scripts) => filter && Array.isArray(filter.ids) ? scripts.filter(s => filter.ids.includes(s.id)) : scripts;
    const sync = async () => {
      const [saved, current] = await Promise.all([list(), registered()]);
      const existing = new Set(current.map(s => s.id));
      const missing = saved.filter(s => !existing.has(tag + s.id));
      for (const script of missing) {
        try { await scripting.registerContentScripts([await content(script)]); }
        catch (error) {
          if (!(await registered()).some(s => s.id === tag + script.id)) throw error;
        }
      }
    };
    const api = {
      register: async (scripts) => {
        if (!Array.isArray(scripts) || !scripts.length) throw new Error('No scripts supplied');
        const saved = await list(), ids = new Set(saved.map(s => s.id));
        for (const script of scripts) { validate(script); if (ids.has(script.id)) throw new Error('Duplicate script id'); ids.add(script.id); }
        await scripting.registerContentScripts(await Promise.all(scripts.map(content)));
        try { await save([...saved, ...scripts]); }
        catch (error) { await scripting.unregisterContentScripts({ ids: scripts.map(s => tag + s.id) }).catch(() => {}); throw error; }
      },
      update: async (scripts) => {
        if (!Array.isArray(scripts) || !scripts.length) throw new Error('No scripts supplied');
        const saved = await list();
        const merged = scripts.map(script => {
          const old = saved.find(s => s.id === script.id);
          if (!old) throw new Error('Unknown script id');
          const next = { ...old, ...script }; validate(next); return next;
        });
        if (new Set(merged.map(s => s.id)).size !== merged.length) throw new Error('Duplicate script id');
        const ids = merged.map(s => tag + s.id), old = saved.filter(s => ids.includes(tag + s.id));
        const nextContent = await Promise.all(merged.map(content));
        await scripting.unregisterContentScripts({ ids });
        try {
          await scripting.registerContentScripts(nextContent);
          await save(saved.map(s => merged.find(m => m.id === s.id) || s));
        } catch (error) {
          await scripting.unregisterContentScripts({ ids }).catch(() => {});
          await scripting.registerContentScripts(await Promise.all(old.map(content))).catch(() => {});
          throw error;
        }
      },
      unregister: async (filter) => {
        const saved = await list(), gone = select(filter, saved);
        if (gone.length) await scripting.unregisterContentScripts({ ids: gone.map(s => tag + s.id) });
        try { await save(saved.filter(s => !gone.includes(s))); }
        catch (error) {
          if (gone.length) await scripting.registerContentScripts(await Promise.all(gone.map(content))).catch(() => {});
          throw error;
        }
      },
      getScripts: async (filter) => select(filter, await list()),
      execute: async (injection) => {
        if (!injection || injection.world !== 'MAIN' || injection.worldId !== undefined) throw new Error('Only the MAIN user-script world is supported');
        const file = await call('file', { script: { js: injection.js } });
        return scripting.executeScript({ target: injection.target, files: [file], world: 'MAIN', injectImmediately: !!injection.injectImmediately });
      },
    };
    let restoreError;
    let queue = locked(sync).catch(error => { restoreError = error; });
    const wrapped = Object.fromEntries(Object.entries(api).map(([name, fn]) => [name, (...args) => {
      const callback = typeof args[args.length - 1] === 'function' ? args.pop() : null;
      const result = queue.then(() => {
        if (restoreError) { const error = restoreError; restoreError = undefined; throw error; }
        return locked(() => fn(...args));
      });
      queue = result.catch(() => {});
      if (callback) { result.then(value => callback(value), () => callback(undefined)); return; }
      return result;
    }]));
    return { ...wrapped, ExecutionWorld: { MAIN: 'MAIN', USER_SCRIPT: 'USER_SCRIPT' } };
  }
  function managementAPI(root, previous = {}) {
    const call = (action, id, callback) => {
      const message = { action };
      if (id !== undefined) message.id = String(id);
      if (typeof callback === 'function') {
        root.runtime.sendNativeMessage('ark.management', message, callback);
        return;
      }
      return root.runtime.sendNativeMessage('ark.management', message);
    };
    return {
      getSelf: (callback) => call('getSelf', undefined, callback),
      getAll: (callback) => call('getAll', undefined, callback),
      get: (id, callback) => call('get', id, callback),
      onInstalled: previous.onInstalled || event(), onUninstalled: previous.onUninstalled || event(),
      onEnabled: previous.onEnabled || event(), onDisabled: previous.onDisabled || event(),
    };
  }
  const offscreenReasons = Object.fromEntries(['TESTING', 'AUDIO_PLAYBACK', 'IFRAME_SCRIPTING', 'DOM_SCRAPING', 'BLOBS', 'DOM_PARSER',
    'USER_MEDIA', 'DISPLAY_MEDIA', 'WEB_RTC', 'CLIPBOARD', 'LOCAL_STORAGE', 'WORKERS', 'BATTERY_STATUS', 'MATCH_MEDIA', 'GEOLOCATION'].map(r => [r, r]));
  // Constants and small helpers Chrome has on namespaces WebKit does provide. Extensions read some of
  // them at startup (chrome.offscreen.Reason.CLIPBOARD, chrome.scripting.ExecutionWorld.MAIN).
  const extras = {
    // Offscreen documents and side panels are tracked; other contexts aren't.
    runtime: { getContexts: (filter = {}) => {
      const types = filter.contextTypes;
      const wants = (type) => !types || types.includes(type);
      const context = (type, url, id) => ({ contextType: type, documentUrl: url, documentOrigin: new CompatURL(url).origin,
        contextId: id, tabId: -1, windowId: -1, frameId: -1, incognito: false });
      const offscreen = wants('OFFSCREEN_DOCUMENT') ? offscreenCall('has').then((url) => url ? [context('OFFSCREEN_DOCUMENT', url, 'ark-offscreen')] : [], () => []) : Promise.resolve([]);
      const panels = wants('SIDE_PANEL') ? bridge('ark.sidepanel', { action: 'contexts' }).then((urls) => (urls || []).map((url, i) => context('SIDE_PANEL', url, `ark-panel-${i}`)), () => []) : Promise.resolve([]);
      return Promise.all([offscreen, panels]).then(([a, b]) => {
        let all = a.concat(b);
        if (filter.documentUrls) all = all.filter((item) => filter.documentUrls.includes(item.documentUrl));
        return all;
      });
    } },
    scripting: { ExecutionWorld: { ISOLATED: 'ISOLATED', MAIN: 'MAIN' } },
    identity: { AccountStatus: Object.freeze({ SYNC: 'SYNC', ANY: 'ANY' }) },
    tabs: { TAB_ID_NONE: -1, TAB_INDEX_NONE: -1 },
    windows: { WINDOW_ID_NONE: -1, WINDOW_ID_CURRENT: -2 },
    offscreen: { Reason: offscreenReasons },
  };
  const missing = [];
  const notificationRuntimes = new WeakSet();
  for (const root of roots) {
    if (!root.userScripts && root.scripting && typeof root.scripting.registerContentScripts === 'function') {
      let declared = [];
      try { const m = root.runtime.getManifest(); declared = [...(m.permissions || []), ...(m.optional_permissions || [])]; } catch (_) {}
      if (declared.includes('userScripts')) {
        try { root.userScripts = keep(userScriptsAPI(root)); } catch (_) {}
      }
    }
    // Dynamic files run in an isolated content world without the manifest prelude.
    const scripting = root.scripting;
    if (scripting && typeof scripting.executeScript === 'function' && !scripting.__arkStorageGuardWrapped) {
      const original = scripting.executeScript.bind(scripting);
      const strip = (results) => {
        if (!Array.isArray(results)) return results;
        // WebKit can return one result per file and frame. The guard is the first
        // file, so discard at most its first marker per frame: a later extension
        // file may legitimately return the same string.
        const removed = new Set();
        return results.filter((entry) => {
          if (!entry || entry.result !== '__ark-storage-guard__') return true;
          const frame = `${entry.documentId ?? ''}:${entry.frameId ?? ''}`;
          if (removed.has(frame)) return true;
          removed.add(frame);
          return false;
        });
      };
      const wrapped = (details, callback) => {
        if (!details || !Array.isArray(details.files) || !details.files.length
            || String(details.world || 'ISOLATED').toUpperCase() === 'MAIN'
            || details.files.some((file) => String(file).replace(/^\/+/, '') === '_ark_storage_guard.js')) {
          return callback ? original(details, callback) : original(details);
        }
        const guarded = { ...details, files: ['_ark_storage_guard.js', ...details.files] };
        return callback ? original(guarded, (results) => callback(strip(results)))
          : Promise.resolve(original(guarded)).then(strip);
      };
      try {
        Object.defineProperty(scripting, 'executeScript', { value: wrapped, configurable: true, writable: true });
        Object.defineProperty(scripting, '__arkStorageGuardWrapped', { value: true });
      } catch (_) {}
    }
    for (const [name, make] of Object.entries(namespaces)) {
      // Extensions use the absence of the optional font API to choose built-in fonts.
      if (name === 'fontSettings' && root[name] === undefined) {
        const manifest = root.runtime?.getManifest?.();
        if (![...(manifest?.permissions || []), ...(manifest?.optional_permissions || [])].includes(name)) continue;
      }
      if (name === 'management') {
        const previous = root[name] || {};
        const ours = keep(make(previous, root));
        try { Object.defineProperty(root, name, { value: ours, configurable: true, writable: true }); }
        catch (e) { try { Object.assign(previous, ours); } catch (e2) {} }
        missing.push('management (bridged)');
      } else if (root[name] === undefined) {
        try { root[name] = keep(make()); missing.push(name); } catch (e) {}
      } else if (name === 'system') {
        const ours = make();
        for (const key of ['cpu', 'memory', 'display', 'storage']) {
          if (root.system[key] === undefined) {
            try { root.system[key] = ours[key]; missing.push(`system.${key}`); } catch (_) {}
          }
        }
      } else if (name === 'sidePanel' || name === 'bookmarks' || name === 'browsingData' || name === 'readingList') {
        // Route these APIs to Ark's panel and profile-scoped data stores.
        const ours = keep(make());
        try { Object.defineProperty(root, name, { value: ours, configurable: true, writable: true }); }
        catch (e) { try { Object.assign(root[name], ours); } catch (e2) {} }
        missing.push(`${name} (replaced)`);
      }
    }
    if (root.privacy?.services) {
      const setting = passwordSavingSetting(root);
      try { Object.defineProperty(root.privacy.services, 'passwordSavingEnabled', { value: setting, configurable: true, writable: true }); }
      catch (_) { try { root.privacy.services.passwordSavingEnabled = setting; } catch (_) {} }
    }
    for (const [ns, names] of Object.entries(events)) {
      const target = root[ns];
      if (!target) continue;
      keep(target);
      for (const name of names) {
        if (target[name] === undefined) {
          try { target[name] = event(); missing.push(`${ns}.${name}`); } catch (e) {}
        }
      }
    }
    if ((root.notifications?.onClicked === notificationClicked || root.downloads?.onChanged === downloadChanged
         || root.system?.display?.onDisplayChanged === displayChanged || root.privacy?.services?.passwordSavingEnabled?.onChange === passwordSavingChanged
         || root.sessions?.onChanged === sessionsChanged || root.history?.onVisited === historyVisited
         || root.bookmarks?.onCreated === bookmarkCreated || root.system?.storage?.onAttached === storageAttached
         || root.readingList?.onEntryAdded === readingAdded)
        && root.runtime?.onMessage && !notificationRuntimes.has(root.runtime)) {
      notificationRuntimes.add(root.runtime);
      root.runtime.onMessage.addListener((message, sender) => {
        if (message?.what === 'ark-notification-event' && typeof message.__arkNotificationClicked === 'string'
            && (!sender?.id || sender.id === root.runtime.id)) notificationClicked.dispatch(message.__arkNotificationClicked);
        if (message?.what === 'ark-download-event' && message.detail && (!sender?.id || sender.id === root.runtime.id)) {
          if (message.kind === 'created') downloadCreated.dispatch(message.detail);
          else if (message.kind === 'changed') downloadChanged.dispatch(message.detail);
        }
        if (message?.what === 'ark-display-changed' && (!sender?.id || sender.id === root.runtime.id)) displayChanged.dispatch();
        if (message?.what === 'ark-storage-event' && message.detail && (!sender?.id || sender.id === root.runtime.id)) {
          if (message.kind === 'attached') storageAttached.dispatch(message.detail);
          else if (message.kind === 'detached' && typeof message.detail.id === 'string') storageDetached.dispatch(message.detail.id);
        }
        if (message?.what === 'ark-reading-list-event' && message.detail && (!sender?.id || sender.id === root.runtime.id)) {
          if (message.kind === 'added') readingAdded.dispatch(message.detail);
          else if (message.kind === 'removed') readingRemoved.dispatch(message.detail);
          else if (message.kind === 'updated') readingUpdated.dispatch(message.detail);
        }
        if (message?.what === 'ark-password-setting-changed' && message.detail && (!sender?.id || sender.id === root.runtime.id)) passwordSavingChanged.dispatch(message.detail);
        if (message?.what === 'ark-sessions-changed' && (!sender?.id || sender.id === root.runtime.id)) sessionsChanged.dispatch();
        if (message?.what === 'ark-history-event' && message.detail && (!sender?.id || sender.id === root.runtime.id)) {
          if (message.kind === 'visited') historyVisited.dispatch(message.detail);
          else if (message.kind === 'removed') historyRemoved.dispatch(message.detail);
        }
        if (message?.what === 'ark-bookmark-event' && typeof message.id === 'string' && message.detail
            && (!sender?.id || sender.id === root.runtime.id)) {
          if (message.kind === 'created') bookmarkCreated.dispatch(message.id, message.detail);
          else if (message.kind === 'changed') bookmarkChanged.dispatch(message.id, message.detail);
          else if (message.kind === 'moved') bookmarkMoved.dispatch(message.id, message.detail);
          else if (message.kind === 'removed') bookmarkRemoved.dispatch(message.id, message.detail);
        }
      });
    }
    // WebKit can return just the reason phrase; Chrome extensions expect a complete status line.
    // Wrap all three listener operations together so removal and membership use the same callback.
    if (root.webRequest) for (const name of events.webRequest) {
      const target = root.webRequest[name];
      if (!target || typeof target.addListener !== 'function' || typeof target.removeListener !== 'function'
          || typeof target.hasListener !== 'function') continue;
      const add = target.addListener.bind(target), remove = target.removeListener.bind(target), has = target.hasListener.bind(target);
      const listeners = new WeakMap();
      const methods = {
        addListener(listener, ...args) {
          if (typeof listener !== 'function') return add(listener, ...args);
          if (!listeners.has(listener)) listeners.set(listener, function (details, ...rest) {
            if (details && typeof details.statusLine === 'string' && details.statusCode
                && !/^HTTP\//i.test(details.statusLine)) {
              details = { ...details, statusLine: `HTTP/1.1 ${details.statusCode} ${details.statusLine}`.trim() };
            }
            return listener.call(this, details, ...rest);
          });
          return add(listeners.get(listener), ...args);
        },
        removeListener(listener) { return remove(typeof listener === 'function' ? (listeners.get(listener) || listener) : listener); },
        hasListener(listener) { return has(typeof listener === 'function' ? (listeners.get(listener) || listener) : listener); },
      };
      const originals = Object.fromEntries(Object.keys(methods).map(key => [key, Object.getOwnPropertyDescriptor(target, key)]));
      try {
        for (const [key, value] of Object.entries(methods)) Object.defineProperty(target, key, { value, configurable: true, writable: true });
        keep(target);
      } catch (e) {
        for (const key of Object.keys(methods)) {
          try { if (originals[key]) Object.defineProperty(target, key, originals[key]); else delete target[key]; } catch (_) {}
        }
      }
    }
    for (const [ns, values] of Object.entries(extras)) {
      const target = root[ns];
      if (!target) continue;
      keep(target);
      for (const [name, value] of Object.entries(values)) {
        if (target[name] === undefined) {
          try { target[name] = value; missing.push(`${ns}.${name}`); } catch (e) {}
        }
      }
    }
    // Chrome returns an empty string for getMessage(""); WebKit throws. uBlock Origin asks for
    // every bare aria-label this way while loading its popup, so one empty lookup can stop all its UI.
    const i18n = root.i18n;
    if (i18n && typeof i18n.getMessage === 'function') {
      const original = i18n.getMessage.bind(i18n);
      const getMessage = (name, ...args) => name === '' ? '' : original(name, ...args);
      try { Object.defineProperty(i18n, 'getMessage', { value: getMessage, configurable: true, writable: true }); }
      catch (e) { try { i18n.getMessage = getMessage; } catch (e2) {} }
      keep(i18n);
    }
    if (root.storage && root.storage.managed === undefined) {
      try {
        // Chrome's callback form too: Grammarly passes a callback and waits for it (timing out otherwise).
        const answer = (value) => (...args) => { const cb = args.find(a => typeof a === 'function'); if (cb) setTimeout(() => cb(value)); return Promise.resolve(value); };
        keep(root.storage).managed = { get: answer({}), getBytesInUse: answer(0), onChanged: event() };
        missing.push('storage.managed');
      } catch (e) {}
    }
    // Chrome exposes change events on each storage area as well as on storage itself.
    if (root.storage?.onChanged && typeof root.storage.onChanged.addListener === 'function') {
      for (const area of ['local', 'sync', 'session']) {
        const target = root.storage[area];
        if (!target || target.onChanged !== undefined) continue;
        const listeners = new Set();
        try {
          keep(target).onChanged = {
            addListener(fn) { if (typeof fn === 'function') listeners.add(fn); },
            removeListener(fn) { listeners.delete(fn); },
            hasListener(fn) { return listeners.has(fn); },
            hasListeners() { return listeners.size > 0; },
          };
          root.storage.onChanged.addListener((changes, areaName) => {
            if (areaName !== area) return;
            for (const fn of [...listeners]) { try { fn(changes); } catch (e) { setTimeout(() => { throw e; }); } }
          });
          missing.push(`storage.${area}.onChanged`);
        } catch (e) {}
      }
    }
  }
  // Permissions Ark provides itself (above) aren't ones WebKit knows: asking about them throws
  // ("'downloads' is not a valid permission"), which stopped FireShot saving. Answer yes for them,
  // and pass the rest to WebKit.
  const bridged = ['downloads', 'notifications', 'sidePanel', 'power', 'search', 'idle', 'fontSettings', 'system.cpu', 'system.memory', 'system.display', 'system.storage', 'privacy', 'userScripts', 'sessions', 'topSites', 'history', 'bookmarks', 'browsingData', 'readingList'];
  for (const root of roots) {
    const perms = root.permissions;
    if (!perms) continue;
    for (const fn of ['contains', 'request']) {
      const original = typeof perms[fn] === 'function' ? perms[fn].bind(perms) : null;
      if (!original) continue;
      const wrapped = (p = {}, cb) => {
        const asked = Array.isArray(p.permissions) ? p.permissions : [];
        let declared = [];
        try {
          const manifest = root.runtime.getManifest();
          declared = [...(manifest.permissions || []), ...(manifest.optional_permissions || [])];
        } catch (_) {}
        if (asked.some((permission) => bridged.includes(permission) && !declared.includes(permission))) {
          if (cb) { Promise.resolve().then(() => cb(false)); return undefined; }
          return Promise.resolve(false);
        }
        const rest = asked.filter((x) => !bridged.includes(x));
        const origins = Array.isArray(p.origins) ? p.origins : [];
        let result;
        if (!rest.length && !origins.length) result = Promise.resolve(true);
        else {
          try { result = Promise.resolve(original({ ...p, permissions: rest })); } catch (e) { result = Promise.reject(e); }
        }
        if (cb) { result.then((v) => cb(!!v), () => cb(false)); return undefined; }
        return result;
      };
      try { Object.defineProperty(perms, fn, { value: wrapped, configurable: true, writable: true }); }
      catch (e) { try { perms[fn] = wrapped; } catch (e2) {} }
    }
    try { keep(perms); } catch (e) {}
  }
  globalThis.__arkCompatMissing = missing;

  // These are Chrome builds of the extensions, and some decide what they're running in from the user
  // agent (Bitwarden's device type is null without " Chrome/", and its background throws). Inside the
  // extension only, the user agent says Chrome; websites still see Ark's own.
  const ua = globalThis.navigator && navigator.userAgent;
  if (ua && !ua.includes(' Chrome/')) {
    const chromeUA = ua.replace(/ Version\/[\d.]+/, '').replace(/ Safari\/[\d.]+/, '') + ' Chrome/156.0.0.0 Safari/537.36';
    try { Object.defineProperty(Object.getPrototypeOf(navigator), 'userAgent', { get: () => chromeUA, configurable: true }); } catch (e) {}
    // Worker code can assign navigator.vendor; a read-only page shim breaks strict module workers.
    if (!isWorker) {
      try { Object.defineProperty(Object.getPrototypeOf(navigator), 'vendor', { get: () => 'Google Inc.', configurable: true }); } catch (e) {}
    }
  }

  // Copying from an extension page without a click (Chrome allows it with the clipboardWrite
  // permission, e.g. Paper Snapshot's offscreen page). WebKit refuses document.execCommand('copy')
  // there, so when it does, the page's own copy handler runs on a stand-in clipboard and Ark
  // writes what it set (ExtensionOffscreen.swift, "ark.clipboard").
  if (!isWorker && globalThis.document && typeof document.execCommand === 'function') {
    const execCommand = document.execCommand;
    document.execCommand = function (command, ...rest) {
      const done = execCommand.call(this, command, ...rest);
      if (done || String(command).toLowerCase() !== 'copy' || typeof DataTransfer !== 'function') return done;
      try {
        const data = new DataTransfer();
        const copy = new ClipboardEvent('copy', { clipboardData: data, bubbles: true, cancelable: true });
        (document.activeElement || document).dispatchEvent(copy);
        const items = {};
        for (const type of data.types) items[type] = data.getData(type);
        if (!Object.keys(items).length) return false;
        const sent = chrome.runtime.sendNativeMessage('ark.clipboard', { items });
        if (sent && sent.catch) sent.catch(() => {});
        return true;
      } catch (e) { return false; }
    };
  }

  if (!isWorker) return;

  // navigator.locks, inside the worker. WebKit's own goes over IPC to a lock registry that can reject
  // a service worker's requests ("Received an invalid message") and leave them pending for ever.
  // Locks only need to coordinate this extension's own code, so a local implementation is enough.
  const lockQueues = new Map();   // name -> [{ mode, grant, signal, held }]
  const held = new Map();         // name -> [{ mode, clientId }]
  const tryGrant = (name) => {
    const queue = lockQueues.get(name) || [];
    let current = held.get(name) || [];
    while (queue.length) {
      const next = queue[0];
      const compatible = current.length === 0 || (next.mode === 'shared' && current.every(h => h.mode === 'shared'));
      if (!compatible) break;
      queue.shift();
      const entry = { mode: next.mode };
      current = [...current, entry];
      held.set(name, current);
      next.grant(entry);
      if (next.mode === 'exclusive') break;
    }
    if (!queue.length) lockQueues.delete(name);
  };
  const release = (name, entry) => {
    const list = (held.get(name) || []).filter(h => h !== entry);
    if (list.length) held.set(name, list); else held.delete(name);
    tryGrant(name);
  };
  const lockManager = {
    async request(name, options, callback) {
      if (typeof options === 'function') { callback = options; options = {}; }
      name = String(name);
      const mode = options.mode === 'shared' ? 'shared' : 'exclusive';
      const signal = options.signal;
      if (signal && signal.aborted) throw signal.reason ?? new CompatDOMException('The request was aborted.', 'AbortError');
      if (options.steal) {
        held.delete(name);
      }
      const current = held.get(name) || [];
      const free = current.length === 0 || (mode === 'shared' && current.every(h => h.mode === 'shared'));
      const queued = (lockQueues.get(name) || []).length > 0;
      if (options.ifAvailable && (!free || queued) && !options.steal) return callback(null);
      const entry = await new Promise((resolve, reject) => {
        const request = { mode, grant: resolve };
        if (!lockQueues.has(name)) lockQueues.set(name, []);
        lockQueues.get(name).push(request);
        if (signal) {
          signal.addEventListener('abort', () => {
            const queue = lockQueues.get(name) || [];
            const i = queue.indexOf(request);
            if (i >= 0) { queue.splice(i, 1); reject(signal.reason ?? new CompatDOMException('The request was aborted.', 'AbortError')); }
          }, { once: true });
        }
        tryGrant(name);
      });
      try {
        return await callback({ name, mode });
      } finally {
        release(name, entry);
      }
    },
    async query() {
      const out = { held: [], pending: [] };
      for (const [name, list] of held) for (const h of list) out.held.push({ name, mode: h.mode, clientId: 'ark' });
      for (const [name, queue] of lockQueues) for (const q of queue) out.pending.push({ name, mode: q.mode, clientId: 'ark' });
      return out;
    },
  };
  try { Object.defineProperty(globalThis.navigator, 'locks', { value: lockManager, configurable: true }); } catch (e) {}

  // WebSocket, inside the worker. WebKit runs an extension's service worker on its process's main
  // thread, and opening a WebSocket there waits on that same thread: the worker freezes for good.
  // This stand-in asks Ark to open the socket and passes frames over a native-messaging port.
  const NativeWebSocket = globalThis.WebSocket;
  const toBase64 = (buffer) => {
    const bytes = new Uint8Array(buffer);
    let s = '';
    for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    return encodeBase64(s);
  };
  const fromBase64 = (text) => Uint8Array.from(decodeBase64(text), c => c.charCodeAt(0)).buffer;

  class ArkWebSocket extends EventTarget {
    static CONNECTING = 0; static OPEN = 1; static CLOSING = 2; static CLOSED = 3;
    CONNECTING = 0; OPEN = 1; CLOSING = 2; CLOSED = 3;

    constructor(url, protocols) {
      super();
      const parsed = new CompatURL(url, location.href);
      if (parsed.protocol !== 'ws:' && parsed.protocol !== 'wss:') throw new CompatDOMException(`The URL's scheme must be either 'ws' or 'wss'.`, 'SyntaxError');
      this.url = parsed.href;
      this.readyState = 0;
      this.protocol = '';
      this.extensions = '';
      this.bufferedAmount = 0;
      this.binaryType = 'blob';
      this.onopen = this.onmessage = this.onerror = this.onclose = null;
      const list = protocols === undefined ? [] : Array.isArray(protocols) ? protocols : [protocols];
      try {
        this._port = chrome.runtime.connectNative('ark.websocket');
      } catch (e) {
        queueMicrotask(() => this._fail(1006, ''));
        return;
      }
      this._port.onMessage.addListener((m) => this._received(m));
      this._port.onDisconnect.addListener(() => { if (this.readyState !== 3) this._fail(1006, ''); });
      this._port.postMessage({ type: 'open', url: this.url, protocols: list.map(String) });
    }

    _emit(type, init) {
      const e = type === 'message' ? new MessageEvent('message', init) : type === 'close' ? new CloseEvent('close', init) : new Event(type);
      const handler = this['on' + type];
      if (typeof handler === 'function') { try { handler.call(this, e); } catch (err) { setTimeout(() => { throw err; }); } }
      this.dispatchEvent(e);
    }

    _received(m) {
      if (!m || typeof m !== 'object') return;
      if (m.type === 'open' && this.readyState === 0) {
        this.readyState = 1;
        this.protocol = m.protocol || '';
        this._emit('open');
      } else if (m.type === 'message' && this.readyState === 1) {
        let data;
        if (typeof m.text === 'string') data = m.text;
        else {
          const buffer = fromBase64(m.binary || '');
          data = this.binaryType === 'arraybuffer' ? buffer : new CompatBlob([buffer]);
        }
        this._emit('message', { data, origin: new CompatURL(this.url).origin });
      } else if (m.type === 'sent') {
        this.bufferedAmount = Math.max(0, this.bufferedAmount - (m.bytes || 0));
      } else if (m.type === 'error') {
        this._fail(m.code || 1006, m.reason || '');
      } else if (m.type === 'close') {
        this._closed(m.code || 1005, m.reason || '', !!m.wasClean);
      }
    }

    _fail(code, reason) {
      if (this.readyState === 3) return;
      this._emit('error');
      this._closed(code, reason, false);
    }

    _closed(code, reason, wasClean) {
      if (this.readyState === 3) return;
      this.readyState = 3;
      this.bufferedAmount = 0;
      try { this._port && this._port.disconnect(); } catch (e) {}
      this._emit('close', { code, reason, wasClean });
    }

    send(data) {
      if (this.readyState === 0) throw new CompatDOMException('Still in CONNECTING state.', 'InvalidStateError');
      if (this.readyState !== 1) return;
      const post = (message, bytes) => { this.bufferedAmount += bytes; this._port.postMessage(message); };
      if (typeof data === 'string') post({ type: 'send', text: data }, new TextEncoder().encode(data).length);
      else if (data instanceof ArrayBuffer) post({ type: 'send', binary: toBase64(data) }, data.byteLength);
      else if (ArrayBuffer.isView(data)) post({ type: 'send', binary: toBase64(data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength)) }, data.byteLength);
      else if (data instanceof CompatBlob) {
        this.bufferedAmount += data.size;
        data.arrayBuffer().then(b => { this.bufferedAmount -= data.size; if (this.readyState === 1) post({ type: 'send', binary: toBase64(b) }, b.byteLength); });
      } else post({ type: 'send', text: String(data) }, String(data).length);
    }

    close(code, reason) {
      if (code !== undefined && code !== 1000 && (code < 3000 || code > 4999)) throw new CompatDOMException('Invalid close code.', 'InvalidAccessError');
      if (this.readyState >= 2) return;
      this.readyState = 2;
      try { this._port.postMessage({ type: 'close', code: code ?? 1000, reason: reason ?? '' }); } catch (e) { this._closed(1006, '', false); }
    }
  }
  globalThis.__arkNativeWebSocket = NativeWebSocket;
  globalThis.WebSocket = ArkWebSocket;
})();

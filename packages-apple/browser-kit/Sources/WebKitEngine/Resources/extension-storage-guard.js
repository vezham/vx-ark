// Prevent WebKit's Storage defineProperty crash in extension content worlds.
(() => {
  if (globalThis.__arkStorageGuard || typeof Storage !== 'function') return;
  const define = Object.defineProperty, defineAll = Object.defineProperties, reflect = Reflect.defineProperty;
  try { define(globalThis, '__arkStorageGuard', { value: true }); } catch (_) { return; }
  const own = Object.prototype.hasOwnProperty;
  const repair = (target, key, descriptor) => {
    if (typeof key === 'symbol' || !descriptor || typeof descriptor !== 'object' || !(target instanceof Storage)) return undefined;
    if (own.call(descriptor, 'get') || own.call(descriptor, 'set')) return false;
    if (own.call(descriptor, 'value')) return undefined;
    if (!own.call(descriptor, 'writable')) return false;
    return { ...descriptor, value: undefined };
  };
  const error = (key) => new TypeError('Cannot define property ' + String(key) + ' on Storage');
  define(Object, 'defineProperty', { configurable: true, writable: true, value(target, key, descriptor) {
    const fixed = repair(target, key, descriptor);
    if (fixed === false) throw error(key);
    return define(target, key, fixed || descriptor);
  }});
  define(Reflect, 'defineProperty', { configurable: true, writable: true, value(target, key, descriptor) {
    const fixed = repair(target, key, descriptor);
    return fixed === false ? false : reflect(target, key, fixed || descriptor);
  }});
  define(Object, 'defineProperties', { configurable: true, writable: true, value(target, descriptors) {
    if (!(target instanceof Storage) || !descriptors || typeof descriptors !== 'object') return defineAll(target, descriptors);
    for (const key of Reflect.ownKeys(descriptors)) {
      if (!Object.prototype.propertyIsEnumerable.call(descriptors, key)) continue;
      const fixed = repair(target, key, descriptors[key]);
      if (fixed === false) throw error(key);
      define(target, key, fixed || descriptors[key]);
    }
    return target;
  }});
})();
'__ark-storage-guard__';

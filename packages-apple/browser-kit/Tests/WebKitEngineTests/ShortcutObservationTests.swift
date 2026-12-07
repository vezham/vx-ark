#if os(macOS)
import JavaScriptCore
import Testing
@testable import WebKitEngine

@Suite struct ShortcutObservationTests {
    @Test func physicalKeyCodesMatchDOMCodes() {
        #expect(ShortcutObservation.domCode(for: 1) == "KeyS")
        #expect(ShortcutObservation.domCode(for: 30) == "BracketRight")
        #expect(ShortcutObservation.domCode(for: 49) == "Space")
        #expect(ShortcutObservation.domCode(for: 76) == "NumpadEnter")
        #expect(ShortcutObservation.domCode(for: 65535) == nil)
    }
    @Test func onlyArmedTrustedMatchingEventReportsOnceAfterDispatch() throws {
        let js = try #require(JSContext())
        js.evaluateScript("""
        var window = this, listener, pagehide, reports = [], queued = [], clock = 0;
        var performance = { now: () => clock };
        function addEventListener(name, fn) { if (name === 'keydown') listener = fn; else if (name === 'pagehide') pagehide = fn; }
        function setTimeout(fn) { queued.push(fn); }
        var webkit = { messageHandlers: { arkShortcutObservation: { postMessage: value => reports.push(value) } } };
        function key(code, trusted, repeated) {
          return { code, isTrusted: trusted, repeat: repeated, metaKey: true, shiftKey: false,
                   altKey: false, ctrlKey: false, defaultPrevented: false };
        }
        """)
        js.evaluateScript(ShortcutObservation.source)
        js.evaluateScript("""
        __arkShortcutObserver.arm('one', 'KeyS', 1);
        listener(key('KeyS', false, false));
        listener(key('KeyS', true, true));
        listener(key('KeyF', true, false));
        var event = key('KeyS', true, false);
        listener(event);
        event.defaultPrevented = true;
        listener(key('KeyS', true, false));
        queued.forEach(fn => fn()); queued = [];
        __arkShortcutObserver.arm('two', 'KeyS', 1);
        __arkShortcutObserver.cancel();
        listener(key('KeyS', true, false));
        queued.forEach(fn => fn());
        __arkShortcutObserver.arm('hidden', 'KeyS', 1);
        listener(key('KeyS', true, false));
        pagehide();
        queued.forEach(fn => fn());
        __arkShortcutObserver.arm('expired', 'KeyS', 1, 100);
        clock = 101;
        listener(key('KeyS', true, false));
        queued.forEach(fn => fn());
        """)
        #expect(js.exception == nil)
        #expect(js.evaluateScript("reports.length").toInt32() == 1)
        #expect(js.evaluateScript("reports[0].id").toString() == "one")
        #expect(js.evaluateScript("reports[0].claimed").toBool())
    }
}
#endif

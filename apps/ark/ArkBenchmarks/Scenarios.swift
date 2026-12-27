#if ARK_LAYOUT_BENCHMARK
import AppKit
import BrowserEngine
import VxBenchmark
import WebKit

extension LayoutBenchmark {
    func runScenario(_ name: String) async -> Bool {
        switch name {
        case "media": return await media()
        case "Speedometer3.1":
            return await web(name, start: ".start-tests-button", result: "#summary.valid #result-number")
        case "JetStream3.0":
            return await web(name, start: "#status a.button", result: "#result-summary.done .score")
        case "MotionMark1.3.2":
            return await web(name, start: "#start-button", result: "#results .score")
        default: return false
        }
    }

    private func evaluate(_ body: String) async -> String? {
        try? await browser.currentController?.page.evaluate(body, inWorld: "page") as? String
    }

    // Only drive these versioned public suites. Use default options and the visible final score.
    private func web(_ name: String, start: String, result: String) async -> Bool {
        guard let url = URL(string: "https://browserbench.org/\(name)/") else { return false }
        let tab = browser.newTab(url: url)
        var started = false
        // JetStream fetches its complete JS and Wasm corpus before it
        // exposes Start. This time is separate from the scored workload.
        let polls = name == "JetStream3.0" ? 480 : 90
        for attempt in 1...polls {
            await wait(500)
            guard browser.currentTab === tab, window.occlusionState.contains(.visible) else {
                log("browser benchmark window hidden"); return false
            }
            let state = await evaluate("""
                if (location.origin !== 'https://browserbench.org' || document.readyState !== 'complete') return '';
                const button = document.querySelector('\(start)');
                if (!button || button.disabled || !button.getClientRects().length) {
                    if (document.querySelector('#status.error')) return 'load-error';
                    const progress = document.querySelector('#status-text')?.textContent.match(/[0-9]+ of [0-9]+/);
                    return progress ? 'loading ' + progress[0] : '';
                }
                button.click();
                return innerWidth + 'x' + innerHeight;
                """)
            if state == "load-error" {
                log("\(name) refused to start with incomplete resources")
                break
            }
            guard let state, !state.isEmpty else { continue }
            if state.hasPrefix("loading ") {
                if attempt.isMultiple(of: 30) { log("\(name) \(state)") }
                continue
            }
            log("started \(name) viewport \(state)")
            started = true
            break
        }
        guard started else { log("could not start \(name)"); return false }
        for _ in 0..<450 {
            await wait(2000)
            guard browser.currentTab === tab, window.occlusionState.contains(.visible) else { return false }
            let text = await evaluate("""
                if (location.origin !== 'https://browserbench.org' || document.querySelector('#summary.invalid')) return 'invalid';
                const score = document.querySelector('\(result)');
                return score?.getClientRects().length ? score.textContent.trim() : '';
                """)
            guard let text, !text.isEmpty else { continue }
            // MotionMark renders "<score> @ <refresh rate>fps". Store the
            // display rate separately so it can never inflate the score.
            let parts = text.components(separatedBy: " @ ")
            if name == "MotionMark1.3.2" {
                guard parts.count == 2, parts[1].hasSuffix("fps"),
                      let fps = Double(parts[1].dropLast(3)), fps.isFinite, fps > 0 else {
                    log("invalid MotionMark refresh rate"); return false
                }
                report.record("fps", fps)
            } else if parts.count != 1 { return false }
            guard let score = Double(parts[0].replacingOccurrences(of: ",", with: "")), score.isFinite, score > 0 else {
                log("invalid score for \(name)"); return false
            }
            report.record("score", score)
            log("PASS \(name) \(score)")
            return true
        }
        log("timed out waiting for \(name)")
        return false
    }

    private func media() async -> Bool {
        let tab = browser.newTab(url: page("media"))
        for _ in 0..<150 {
            if await evaluate("return String(document.querySelector('video')?.currentTime > 0)") == "true" { break }
            await wait(100)
        }
        guard let view = browser.currentController?.page.view as? WKWebView,
              await evaluate("return String(document.querySelector('video')?.currentTime > 0)") == "true" else {
            log("video did not play"); return false
        }
        guard view.window === window, window.isKeyWindow,
              await evaluate("return document.elementFromPoint(innerWidth / 2, innerHeight / 2)?.tagName") == "BUTTON" else {
            log("player button not ready"); return false
        }
        // Send the fixture's click through the benchmark window. Calling the
        // Fullscreen API from an injected script can lack transient activation.
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let enter = Stopwatch()
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) else {
                log("could not create player click"); return false
            }
            window.sendEvent(event)
        }
        for _ in 0..<80 where view.fullscreenState != .inFullscreen { await wait(100) }
        guard view.fullscreenState == .inFullscreen else {
            let status = await evaluate("return [document.title, document.fullscreenEnabled, document.fullscreenElement?.id].join(' ')")
            log("fullscreen unavailable: \(status ?? "no document"), WebKit state \(view.fullscreenState.rawValue)")
            return false
        }
        report.record("fullscreen", enter.milliseconds())
        let leave = Stopwatch()
        _ = await evaluate("await document.exitFullscreen(); return 'ok'")
        for _ in 0..<80 where view.fullscreenState != .notInFullscreen { await wait(100) }
        guard view.fullscreenState == .notInFullscreen else { log("fullscreen did not exit"); return false }
        report.record("fullscreen_exit", leave.milliseconds())
        await wait(500)
        let pip = browser.library.videoPictureInPicture
        let begin = Stopwatch()
        pip.toggle(for: tab, in: browser)
        for _ in 0..<80 where !pip.isFloating(tab.id) { await wait(100) }
        guard pip.isFloating(tab.id) else { log("PiP unavailable"); return false }
        report.record("pip", begin.milliseconds())
        await wait(800)
        let end = Stopwatch()
        pip.stop()
        for _ in 0..<80 {
            if await evaluate("return document.querySelector('video').webkitPresentationMode") == "inline" {
                guard !pip.isFloating(tab.id), browser.currentTab === tab else { return false }
                report.record("pip_exit", end.milliseconds())
                log("PASS media")
                return true
            }
            await wait(100)
        }
        log("PiP did not exit")
        return false
    }
}
#endif

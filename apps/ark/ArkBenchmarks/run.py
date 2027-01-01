"""Exercise a dedicated Ark benchmark build. Runs one window at a time."""
import argparse
import datetime
import json
import os
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from benchmark_tools import tools

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(tools()))
from vxbenchmark import collect, compare, paired_measurement, summarize

APP = ROOT / "dist/ark-benchmark/Build/Products/Release/Ark.app"
LAYOUTS = [f"{edge}-{mode}" for mode in ("hover", "docked") for edge in ("left", "right", "top", "bottom")]
WEB = ("Speedometer3.1", "JetStream3.0", "MotionMark1.3.2")
METRICS = {"switch": "lower", "today": "lower", "tour": "lower", "visit": "lower",
           "pin-open": "lower", "pin-close": "lower",
           "split": "lower", "split-close": "lower", "score": "higher", "peak_rss_mib": "lower"}


class Page(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        if self.path == "/movie":
            # WKWebView requests byte ranges for video playback.
            movie = self.server.movie
            start, end = 0, movie.stat().st_size - 1
            byte_range = self.headers.get("Range")
            if byte_range:
                match = re.fullmatch(r"bytes=(\d+)-(\d*)", byte_range)
                if not match:
                    return self.send_error(416)
                start = int(match[1])
                end = min(end, int(match[2] or end))
                if start > end:
                    return self.send_error(416)
                self.send_response(206)
                self.send_header("Content-Range", f"bytes {start}-{end}/{movie.stat().st_size}")
            else:
                self.send_response(200)
            self.send_header("Content-Type", "video/mp4")
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Length", str(end - start + 1))
            self.end_headers()
            with movie.open("rb") as file:
                file.seek(start)
                try:
                    self.wfile.write(file.read(end - start + 1))
                except (BrokenPipeError, ConnectionResetError):
                    pass
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        if self.path == "/media":
            # Exercise an HTML player's element fullscreen, not AVKit's native
            # video presentation. The benchmark clicks the button in WebKit.
            self.wfile.write(b"""<!doctype html>
                <style>
                  body { margin: 0 }
                  #player { position: fixed; inset: 0; display: grid; place-items: center }
                  video, button { grid-area: 1 / 1 }
                  video { max-width: 100%; max-height: 100vh }
                  button { z-index: 1; padding: 12px }
                  #player:fullscreen button { display: none }
                </style>
                <div id="player">
                  <video width="640" controls muted playsinline autoplay loop src="/movie"></video>
                  <button>Enter fullscreen</button>
                </div>
                <script>
                  document.title = 'ready';
                  document.querySelector('button').onclick = async () => {
                    document.title = 'clicked';
                    try {
                      await document.querySelector('#player').requestFullscreen();
                      document.title = 'entered';
                    } catch (error) { document.title = error.name + ': ' + error.message; }
                  };
                </script>""")
        else:
            self.wfile.write(b"<title>Local performance page</title>Local performance page")


def plan(suite):
    if suite == "offline":
        yield from plan("core")
        yield from plan("browsing")
        return
    if suite == "smoke":
        for layout in LAYOUTS:
            yield "small-" + layout, layout, 4, 10, False, None
    if suite in ("core", "full", "layouts"):
        for folders, tabs in ((500, 50), (1000, 100)):
            for layout in LAYOUTS:
                yield f"{folders * 200}-{layout}", layout, folders, tabs, False, None
        yield "tour", "bottom-hover", 1000, 100, True, None
    if suite in ("browsing", "full"):
        for tabs in (10, 50, 100, 200):
            yield f"browse-{tabs}", "left-docked", 4, tabs, True, None
    if suite in ("core", "full", "media"):
        yield "media", "left-hover", 4, 10, False, "media"
    if suite in ("web", "full"):
        for site in WEB:
            yield site, "left-hover", 4, 10, False, site


def validate(report, layout, cycles, visit, scenario, tabs, row_cycles=3):
    if report["name"] != layout:
        raise ValueError("Unexpected layout")
    samples = report["samples"]
    expected = {"launch_ms": 1, "peak_rss_mib": 1, "cpu_s": 1}
    if scenario in WEB:
        expected["score"] = 1
        if scenario == "MotionMark1.3.2":
            expected["fps"] = 1
    elif scenario == "media":
        expected.update(fullscreen=1, fullscreen_exit=1, pip=1, pip_exit=1)
    else:
        expected.update(same=2*cycles, cross=2*cycles, today=2*row_cycles, split=row_cycles, drag=1, favorite=1,
                        root_visible=2, nested_visible=2)
        expected.update({"pin-open": row_cycles, "pin-close": row_cycles, "split-close": row_cycles})
        if layout.endswith("hover"):
            expected["reveal"] = 1
        if layout.startswith(("top", "bottom")):
            expected["bookmarks"] = 1
        if visit:
            expected.update(tour=20, visit=tabs, load_with_settle=tabs, live_pages=1)
    for name, n in expected.items():
        if len(samples.get(name, [])) != n:
            raise ValueError(f"Expected {n} samples of {name}")
    if not any(event.startswith("[layout] PASS ") for event in report.get("events", [])):
        raise ValueError("App did not confirm scenario completion")
    if not scenario:
        samples["switch"] = samples["same"] + samples["cross"]
    elif scenario in WEB and samples["score"][0] <= 0:
        raise ValueError("Invalid web score")
    elif scenario == "MotionMark1.3.2" and samples["fps"][0] <= 0:
        raise ValueError("Invalid refresh rate")
    report["summary"] = {key: summarize(values) for key, values in samples.items()}


def run(app, port, layout, folders, tabs, visit, scenario, cycles, row_cycles=3):
    edge, mode = layout.split("-")
    with tempfile.TemporaryDirectory(prefix="ArkBenchmark-") as home:
        env = {k: v for k, v in os.environ.items() if not k.startswith("ARK_")}
        env.update(HOME=home, CFFIXED_USER_HOME=home, ARK_COLUMNS_CHECK=home, ARK_LAYOUT_BENCHMARK=mode,
                   ARK_BENCH_FOLDERS=str(folders), ARK_BENCH_TABS=str(tabs), ARK_BENCH_PORT=str(port),
                   ARK_BENCH_VISIT_ALL=str(int(visit)), ARK_BENCH_CYCLES=str(cycles),
                   ARK_BENCH_ROW_CYCLES=str(row_cycles))
        if scenario:
            env["ARK_BENCH_SCENARIO"] = scenario
        command = [app / "Contents/MacOS/Ark", "-ark.sidebar.position", edge, "-ApplePersistenceIgnoreState", "YES",
                   "-hasSeenWelcome", "YES", "-ark.startFresh", "NO", "-SUEnableAutomaticChecks", "NO"]
        report = collect(command, env, home, "[layout] window-ready",
                         1200 if scenario in WEB else 240 + 4 * cycles, prefix="[layout] ")
        validate(report, layout, cycles, visit, scenario, tabs, row_cycles)
        return report


def budgets(case, report):
    # The small profile also measures normal tab selection. Don't apply UI
    # limits to the page tour, WebKit benchmarks or media animations.
    limits = {"small": {"switch": 150, "today": 100}, "100000": {"switch": 250},
              "200000": {"switch": 400}}.get(case.partition("-")[0], {})
    return {metric: limit for metric, limit in limits.items() if report["summary"][metric]["median"] > limit}


def check_case(case, execute, enforce):
    try:
        report = execute()
    except RuntimeError as error:
        # Only retry a failed precondition. A missing sidebar in an active
        # window, a failed assertion during an action or a bad score is fatal.
        events = str(error).splitlines()
        no_start = case in WEB and f"[layout] could not start {case}" in events
        lost_focus = (case not in WEB and "[layout] missing sidebar" in events
                      and any(line.startswith("[layout] pointer target ") and " key false active false " in line
                              for line in events))
        if not (no_start or lost_focus):
            raise
        reason = "inactive window during reveal" if lost_focus else "web workload unavailable"
        print(f"Retrying {case} startup once ({reason})", flush=True)
        report = execute()
        report["startup_retry"] = reason
    missed = budgets(case, report)
    if missed:
        report["over_budget_ms"] = missed
        if enforce:
            confirmation = execute()
            report["confirmation"] = confirmation
            repeated = missed.keys() & budgets(case, confirmation).keys()
            if repeated:
                report["repeated"] = sorted(repeated)
    return report


def machine():
    def sysctl(key):
        return subprocess.check_output(["sysctl", "-n", key], text=True).strip()
    return dict(os=platform.mac_ver()[0], cpu=sysctl("machdep.cpu.brand_string"), memory=int(sysctl("hw.memsize")))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", default=APP, type=Path)
    parser.add_argument("--suite", choices=("smoke", "layouts", "browsing", "media", "core", "offline", "web", "full"), default="smoke")
    parser.add_argument("--case", action="append", help="Only run this named case from the suite. Repeat to select several.")
    parser.add_argument("--cycles", type=int, default=3, help="Four Space switches per cycle")
    parser.add_argument("--output", type=Path, default=ROOT / "dist/ark-benchmark/report.json")
    parser.add_argument("--expected-version", help="Fail before launch if the built version differs")
    sources = parser.add_mutually_exclusive_group()
    sources.add_argument("--baseline", type=Path)
    sources.add_argument("--baseline-app", type=Path)
    parser.add_argument("--baseline-version")
    parser.add_argument("--baseline-sha")
    parser.add_argument("--enforce-budgets", action="store_true",
                        help="Repeat over-budget cases and fail for a repeated breach on calibrated hardware")
    parser.add_argument("--tolerance", type=float, default=.10)
    args = parser.parse_args()
    if not 1 <= args.cycles <= 250 or not 0 <= args.tolerance < 1:
        parser.error("Use 1–250 cycles and a tolerance between 0 and 1")
    cases = list(plan(args.suite))
    if args.case:
        unknown = set(args.case) - {case[0] for case in cases}
        if unknown:
            parser.error("Unknown case for this suite: " + ", ".join(sorted(unknown)))
        cases = [case for case in cases if case[0] in args.case]
    def verify(app, expected):
        with (app / "Contents/Info.plist").open("rb") as file:
            info = plistlib.load(file)
        if info.get("CFBundleIdentifier") != "app.vezham.ark.layoutbench":
            parser.error("Use the dedicated benchmark bundle")
        if expected and info["CFBundleShortVersionString"] != expected:
            parser.error("Benchmark version differs from the release request")
        subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
        return info["CFBundleShortVersionString"]

    app = args.app.resolve()
    version = verify(app, args.expected_version)
    if args.baseline_app:
        previous = args.baseline_app.resolve()
        if previous == app or not args.baseline_version or args.baseline_version == version:
            parser.error("Provide a separate app with a distinct baseline version")
        verify(previous, args.baseline_version)
    baseline = None
    if args.baseline:
        if args.output.resolve() == args.baseline.resolve():
            parser.error("Choose an output separate from your baseline")
        baseline = json.loads(args.baseline.read_text())
    args.output.parent.mkdir(parents=True, exist_ok=True)
    suite = args.suite if not args.case else args.suite + " (selected cases)"
    results = dict(schema=1, machine=machine(), version=version,
                   started=datetime.datetime.now(datetime.timezone.utc).isoformat(), suite=suite,
                   cycles=args.cycles, row_cycles=9 if args.baseline_app else 3, cases={}, failures={}, complete=False)
    if args.baseline_app:
        results.update(baseline_version=args.baseline_version, baseline_sha=args.baseline_sha,
                       candidate_sha=os.environ.get("GITHUB_SHA"), comparisons={}, regressions=[])

    def save():
        with tempfile.NamedTemporaryFile("w", dir=args.output.parent, delete=False) as temp:
            json.dump(results, temp, sort_keys=True, indent=2, allow_nan=False)
            temp.write("\n")
        Path(temp.name).replace(args.output)

    save()
    with tempfile.TemporaryDirectory(prefix="ArkPair-") as stage, ThreadingHTTPServer(("127.0.0.1", 0), Page) as server:
        if args.baseline_app:
            # Launching one app from the checkout and one from a cache can skew peak RSS.
            # Stage both once, outside the timed launches. Keep framework symlinks.
            previous = shutil.copytree(previous, Path(stage) / "a" / "Ark.app", symlinks=True)
            app = shutil.copytree(app, Path(stage) / "b" / "Ark.app", symlinks=True)
            verify(previous, args.baseline_version)
            verify(app, version)
        server.movie = app / "Contents/Resources/ark-film.mp4"
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            for index, (case, *params) in enumerate(cases):
                print("Running", case, flush=True)
                try:
                    def measure(bundle, enforce=False):
                        return check_case(case, lambda: run(bundle, server.server_port, *params, args.cycles, results["row_cycles"]), enforce)

                    if args.baseline_app:
                        comparison = paired_measurement(
                            lambda: measure(previous), lambda: measure(app, args.enforce_budgets),
                            METRICS, args.tolerance, candidate_first=bool(index % 2))
                        first, *more = comparison["pairs"]
                        report = first.pop("candidate")  # stored in cases for existing report readers
                        results["comparisons"][case] = comparison
                        print("Paired", case, first["loss_percent"], "confirmations", len(more), flush=True)
                        for metric in comparison["confirmed"]:
                            results["regressions"].append(f"{case} {metric}: over tolerance in all four pairs")
                        for pair in more:
                            if pair["candidate"].get("repeated"):
                                raise ValueError("Repeated absolute budget breach during confirmation")
                    else:
                        report = measure(app, args.enforce_budgets)
                    results["cases"][case] = report
                    if report.get("over_budget_ms"):
                        print("Over budget (ms)", case, report["over_budget_ms"], flush=True)
                    if report.get("repeated"):
                        raise ValueError("Repeated budget breach: " + ", ".join(report["repeated"]))
                    metric = "score" if case in WEB else "pip" if case == "media" else "tour" if params[3] else "switch"
                    status = "REGRESSION" if args.baseline_app and comparison["confirmed"] else "PASS"
                    print(status, case, metric, report["summary"][metric]["median"], flush=True)
                except (OSError, subprocess.SubprocessError, ValueError, KeyError, RuntimeError) as error:
                    results["failures"][case] = str(error)
                    print("FAIL", case, error, flush=True)
                save()
        finally:
            server.shutdown()
    results["complete"] = not results["failures"]
    if baseline and results["complete"]:
        if not baseline["complete"] or baseline.get("regressions"):
            parser.error("Baseline must be a successful run")
        results["regressions"] = compare(results, baseline, METRICS, args.tolerance)
    save()
    regressed = {k for k, v in results.get("comparisons", {}).items() if v["confirmed"]}
    passed = len(results["cases"].keys() - results["failures"].keys() - regressed)
    print(f'{passed} passed, {len(results["failures"])} failed, {len(regressed)} regressed. Report: {args.output}')
    if results["failures"] or results.get("regressions"):
        raise SystemExit("\n".join(results.get("regressions", [])) or "Benchmark failed")


if __name__ == "__main__":
    main()

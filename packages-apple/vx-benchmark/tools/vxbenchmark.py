"""Collect VxBenchmark reports from isolated app runs. Python standard library only."""
import json
import math
import statistics
import subprocess
import threading
import time
from pathlib import Path


def summarize(values):
    if not values or not all(type(v) in (int, float) and math.isfinite(v) and v >= 0 for v in values):
        raise ValueError("Expected finite nonnegative samples")
    summary = dict(n=len(values), median=round(statistics.median(values), 3), maximum=round(max(values), 3))
    if len(values) >= 100:
        summary["p95"] = round(sorted(values)[math.ceil(len(values) * .95) - 1], 3)
    return summary


def collect(command, env, directory, ready, timeout, prefix=""):
    """Measure spawn to the app's readiness marker independently of the app clock."""
    start = time.monotonic()
    lines, startup = [], []
    with subprocess.Popen(command, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, errors="replace") as process:
        def drain():
            for line in process.stdout:
                if line.strip() == ready:
                    startup.append((time.monotonic() - start) * 1000)
                if line.startswith(prefix):
                    lines.append(line.rstrip())

        reader = threading.Thread(target=drain, daemon=True)
        reader.start()
        try:
            process.wait(timeout=timeout)
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            reader.join(timeout=3)
    if process.returncode or len(startup) != 1:
        raise RuntimeError(f"app exit {process.returncode}, {len(startup)} readiness markers\n" +
                           "\n".join(lines[-12:])[-1800:])
    report = json.loads((Path(directory) / "benchmark.json").read_text())
    report["events"] = lines
    report["samples"]["launch_ms"] = startup
    report["samples"]["wall_ms"] = [(time.monotonic() - start) * 1000]
    end = report["resources"]["end"]
    report["samples"]["peak_rss_mib"] = [end["peakRSSBytes"] / 1048576]
    report["samples"]["cpu_s"] = [end["cpuSeconds"]]
    return report


def compare(current, baseline, metrics, tolerance):
    """Return regressions for equivalent runs. Direction is 'lower' or 'higher'."""
    for field in ("schema", "suite", "machine", "cycles"):
        if baseline[field] != current[field]:
            raise ValueError("Incompatible baseline: " + field)
    if baseline.get("failures") or current.get("failures") or baseline["cases"].keys() != current["cases"].keys():
        raise ValueError("Expected matching, complete runs")
    failures = []
    for case, run in current["cases"].items():
        old = baseline["cases"][case]["summary"]
        new = run["summary"]
        for name, direction in metrics.items():
            if name not in old and name not in new:
                continue
            if name not in new or name not in old or new[name]["n"] != old[name]["n"]:
                raise ValueError(f"Incompatible samples for {case} {name}")
            before, after = old[name]["median"], new[name]["median"]
            delta = (after - before) * (1 if direction == "lower" else -1)
            if delta > tolerance * before:
                failures.append(f"{case} {name}: {before} -> {after}")
    return failures

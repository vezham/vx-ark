"""Compare Ark launches in fresh iPhone and iPad simulators on one dedicated CI Mac."""
import datetime
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

from run import machine
import vxbenchmark
from vxbenchmark import paired_measurement, simulator_runtime

DEVICES = {"iOS": "iPhone-17", "iPadOS": "iPad-A16"}
DRIVER = Path(__file__).resolve().parent
TEST = "ArkUITests/MobileLaunch/testRestoredTabs"


def samples(output):
    return vxbenchmark.launch_samples(output, marker="ARK_READY_MS=")


def run(command, timeout=900, cwd=None):
    result = subprocess.run(command, cwd=cwd, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=timeout)
    if result.returncode:
        print(result.stdout[-4000:], flush=True)
        result.check_returncode()
    return result.stdout.strip()


def build(source, version, derived):
    root = source / "apps/ark"
    print(f"Building simulator tests {version}", flush=True)
    # Only mutate the two disposable checkouts, never a developer's Xcode project.
    shutil.copyfile(DRIVER / "MobileLaunch.swift.fixture", root / "App/UITests/MobileLaunch.swift")
    run(["xcodegen", "generate"], cwd=root)

    def settings(sdk):
        flags = "$(inherited) DEBUG" + (" NO_DUO_SDK" if sdk < (27, 1) else "")
        return ["ARK_CLOUD_CONTAINER=", "SWIFT_ACTIVE_COMPILATION_CONDITIONS=" + flags]

    return vxbenchmark.simulator_measurement(
        run, root=root, project="Ark.xcodeproj", scheme="Ark", product="Ark", test=TEST,
        derived=derived, version=version, samples=samples, build_settings=settings)


def main():
    env = os.environ
    if env.get("CI") != "true" or "Apple" not in machine()["cpu"]:
        sys.exit("Run on an isolated Apple silicon CI machine")
    scratch = Path(env["RUNNER_TEMP"])
    runtime = simulator_runtime(json.loads(run(["xcrun", "simctl", "list", "runtimes", "-j"]))["runtimes"])
    report = dict(suite="mobile", version=env["VX_VERSION"], candidate_sha=env["GITHUB_SHA"],
                  baseline_version=env["VX_PREVIOUS"], baseline_sha=env["VX_BASE_SHA"],
                  machine=machine(), runtime=runtime["version"], configuration="Debug UI test",
                  started=datetime.datetime.now(datetime.timezone.utc).isoformat(),
                  comparisons={}, cases={}, regressions=[], failures={}, complete=False)
    source = Path(env["VX_SOURCE"])
    run(["bash", str(DRIVER.parent / "tools/export-legacy-packages.sh"), str(source), "HEAD", str(source)])
    previous = build(source, report["baseline_version"], scratch / "mobile-base")
    candidate = build(DRIVER.parents[2], report["version"], scratch / "mobile-current")
    for platform, model in DEVICES.items():
        print(f"Testing {platform} on {model} {runtime['version']}", flush=True)
        udid = run(["xcrun", "simctl", "create", "Ark-" + platform,
                    "com.apple.CoreSimulator.SimDeviceType." + model, runtime["identifier"]])
        try:
            run(["xcrun", "simctl", "bootstatus", udid, "-b"], timeout=900)
            comparison = paired_measurement(lambda: previous(udid), lambda: candidate(udid),
                                            {"launch_ms": "lower"}, candidate_first=platform == "iPadOS")
            report["comparisons"][platform] = comparison
            report["cases"][platform] = comparison["pairs"][0].pop("candidate")
            if comparison["confirmed"]:
                report["regressions"].append(platform)
            print(platform, report["cases"][platform]["summary"], flush=True)
        finally:
            subprocess.run(["xcrun", "simctl", "shutdown", udid], timeout=60)
            run(["xcrun", "simctl", "delete", udid], timeout=60)
    report["complete"] = True
    Path(env["VX_REPORT"]).write_text(json.dumps(report, indent=2, allow_nan=False))
    if report["regressions"]:
        sys.exit("Confirmed mobile launch regression")


if __name__ == "__main__":
    main()

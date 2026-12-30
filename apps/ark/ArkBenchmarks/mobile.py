"""Compare Ark launches in fresh iPhone and iPad simulators on one dedicated CI Mac."""
import datetime
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys

from run import machine
from vxbenchmark import paired_measurement, summarize

DEVICES = {"iOS": "iPhone-17", "iPadOS": "iPad-A16"}
DRIVER = Path(__file__).resolve().parent
TEST = "ArkUITests/MobileLaunch/testRestoredTabs"


def simulator_runtime(runtimes):
    choices = [r for r in runtimes if r["isAvailable"] and ".iOS-" in r["identifier"]
               and int(r["version"].split(".")[0]) >= 26]
    return max(choices, key=lambda r: tuple(map(int, r["version"].split("."))))


def samples(output):
    values = [float(v) for v in re.findall(r"ARK_READY_MS=([\d.]+)", output)]
    if len(values) != 3 or min(values) <= 0:
        raise ValueError("Expected three successful web content launches after warm-up")
    return dict(samples=values, summary={"launch_ms": summarize(values)})


def run(command, timeout=900, cwd=None):
    result = subprocess.run(command, cwd=cwd, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=timeout)
    if result.returncode:
        print(result.stdout[-4000:], flush=True)
        result.check_returncode()
    return result.stdout.strip()


def build(source, version, derived):
    if (source / ".gitmodules").is_file():
        run(["git", "submodule", "update", "--init", "--", "vendor/vx-apple-pkgs"], cwd=source)
    root = source / "apps/ark"
    print(f"Building simulator tests {version}", flush=True)
    # Only mutate the two disposable checkouts, never a developer's Xcode project.
    shutil.copyfile(DRIVER / "MobileLaunch.swift.fixture", root / "App/UITests/MobileLaunch.swift")
    run(["xcodegen", "generate"], cwd=root)
    command = ["xcodebuild", "-project", "Ark.xcodeproj", "-scheme", "Ark",
               "-configuration", "Debug", "-derivedDataPath", str(derived),
               "-only-testing:" + TEST, "-parallel-testing-enabled", "NO"]
    sdk = run(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"])
    flags = "$(inherited) DEBUG"
    if tuple(map(int, sdk.split("."))) < (27, 1):
        flags += " NO_DUO_SDK"
    run(command + ["-quiet", "-destination", "generic/platform=iOS Simulator", "ARCHS=arm64",
                   "CODE_SIGNING_ALLOWED=NO", "ARK_CLOUD_CONTAINER=",
                   "SWIFT_ACTIVE_COMPILATION_CONDITIONS=" + flags, "build-for-testing"], cwd=root)
    info = derived / "Build/Products/Debug-iphonesimulator/Ark.app/Info.plist"
    if plistlib.loads(info.read_bytes())["CFBundleShortVersionString"] != version:
        raise ValueError("Unexpected simulator build version")

    # The generated manifest pins the exact products we just verified. Supplying
    # the project again would resolve all Swift packages on every single launch.
    manifest, = (derived / "Build/Products").glob("*.xctestrun")

    def measure(device):
        output = run(["xcodebuild", "-xctestrun", str(manifest),
                      "-destination", "platform=iOS Simulator,id=" + device,
                      "-only-testing:" + TEST, "-parallel-testing-enabled", "NO",
                      "test-without-building"], timeout=600, cwd=derived)
        return samples(output)
    return measure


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
    previous = build(Path(env["VX_SOURCE"]), report["baseline_version"], scratch / "mobile-base")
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

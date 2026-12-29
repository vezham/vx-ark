"""Cache identity and validation for disposable Apple benchmark apps only."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess


def output(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT).strip()


def key(commit, version, identifier, sdk, arch, inputs, toolchain):
    if not re.fullmatch("[0-9a-f]{40}", commit) or not inputs:
        raise ValueError("Missing baseline commit or build inputs")
    if sdk not in ("macosx", "iphonesimulator") or arch not in ("arm64", "x86_64"):
        raise ValueError("Expected a Mac or iOS simulator benchmark")
    values = [commit, version, identifier, sdk, arch, inputs, toolchain, "Release"]
    return "vx-apple-bench-v1-" + sdk + "-" + arch + "-" + hashlib.sha256(
        json.dumps(values, sort_keys=True).encode()).hexdigest()


def verify(app, version, identifier, sdk, arch):
    root = app / "Contents" if sdk == "macosx" else app
    info = plistlib.loads((root / "Info.plist").read_bytes())
    for field, expected in (("CFBundleIdentifier", identifier),
                            ("CFBundleShortVersionString", version), ("DTPlatformName", sdk)):
        if info.get(field) != expected:
            raise ValueError("Unexpected " + field)
    executable = info["CFBundleExecutable"]
    if not executable or Path(executable).name != executable:
        raise ValueError("Invalid executable name")
    binary = (root / "MacOS" if sdk == "macosx" else root) / executable
    slices = subprocess.check_output(["xcrun", "lipo", "-archs", str(binary)], text=True).split()
    if arch not in slices:
        raise ValueError(f"Expected {arch} in {binary}, found {slices}")
    output("codesign", "--verify", "--deep", "--strict", str(app))
    if "Signature=adhoc" not in output("codesign", "-dv", str(app)).splitlines():
        raise ValueError("Only ad hoc benchmark bundles can be cached")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("operation", choices=("key", "verify"))
    args = parser.parse_args()
    env = os.environ
    spec = (env["VX_VERSION"], env["VX_IDENTIFIER"], env["VX_SDK"], output("uname", "-m"))
    if args.operation == "verify":
        verify(Path(env["VX_APP"]), *spec)
    else:
        tools = [output("xcodebuild", "-version"), output("xcrun", "--sdk", spec[2],
                 "--show-sdk-build-version"), output("sw_vers", "-buildVersion")]
        print(key(env["VX_SHA"], *spec, env["VX_INPUTS"], tools))


if __name__ == "__main__":
    main()

#!/bin/bash
# Runs inside the disposable, non-renewing reservation. The only remote
# capability used by Actions is exec. There are no GitHub credentials here.
set -euo pipefail
umask 077
export CI=true PYTHONUNBUFFERED=1 VX_DRIVER=apps/ark/ArkBenchmarks
export VX_TOOLS=packages-apple/vx-benchmark/tools
[[ "$(uname -s -m)" == "Darwin arm64" && "$(stat -f%Su /dev/console)" == "$(whoami)" ]] || exit 75
[[ "$GITHUB_SHA" =~ ^[0-9a-f]{40}$ ]]
echo "Reserved $(sysctl -n machdep.cpu.brand_string), $(sw_vers -productVersion), $VX_SUITE"
xcodebuild -version || exit 75
# A crashed simulator system app can leave a host crash dialog in front of
# every subsequent benchmark. Keep the .ips files on this disposable CI Mac.
if [[ "$VX_SUITE" == mobile || "$VX_SUITE" == full ]]; then
  defaults write com.apple.CrashReporter DialogType -string none
fi
# A named Daytona process serializes the VM. Use fresh working trees each run.
cache="$HOME/.ark-bench-cache"
mkdir -p "$cache"
RUNNER_TEMP=$(mktemp -d "$HOME/ark-ci.XXXXXXXX")
export RUNNER_TEMP
trap 'rm -rf -- "$RUNNER_TEMP"' EXIT
cd "$RUNNER_TEMP"

checkout() {
  local sha=$1 dest=$2
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]]
  git init -q "$dest"
  (
    cd "$dest"
    git remote add origin https://github.com/vezham/vx-ark.git
    git sparse-checkout init --cone
    git sparse-checkout set apps/ark apps/ark-spike packages-apple apps-docs/docs/content/docs/ark
    for delay in 0 3 8; do
      sleep "$delay"
      if git fetch -q --filter=blob:none --depth=1 origin "$sha" && git checkout -q --detach "$sha"; then
        [[ "$(git rev-parse HEAD)" == "$sha" ]]
        exit
      fi
    done
    exit 75
  )
}

logged() {
  echo "Running $1 $2"
  "$@" > "$RUNNER_TEMP/build.log" 2>&1 || { tail -35 "$RUNNER_TEMP/build.log"; exit 1; }
}

checkout "$GITHUB_SHA" candidate
cd candidate
if [[ "$VX_SUITE" == qa ]]; then
  # These Swift-only Nx targets need neither node_modules nor registry credentials.
  python3 - <<'PY'
from pathlib import Path
import json, subprocess
for project in sorted(Path("packages-apple").glob("*/project.json")):
    spec = json.loads(project.read_text())
    if "platform:macos" in spec.get("tags", []):
        for target in ("build", "test-swift"):
            if target in spec["targets"]:
                opts = spec["targets"][target]["options"]
                print(spec["name"], target)
                result = subprocess.run(["bash", "-ec", opts["command"]], cwd=opts["cwd"],
                                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
                if result.returncode:
                    print(result.stdout[-4000:])
                    result.check_returncode()
PY
  exit 0
fi

archive="$cache/xcodegen-2.48.0.zip"
verify_tool() { echo "620c9f0dc10849f94728ab5df52d225ebab8187439dd6fee1925e59e80dff892  $archive" | shasum -a 256 -c -; }
if [[ ! -f "$archive" ]] || ! verify_tool; then
  curl -fsSL --retry 2 --retry-connrefused --connect-timeout 15 --max-time 90 \
    https://github.com/yonaskolb/XcodeGen/releases/download/2.48.0/xcodegen.zip -o "$archive" || exit 75
  verify_tool
fi
ditto -x -k "$archive" "$RUNNER_TEMP/tools"
export PATH="$RUNNER_TEMP/tools/xcodegen/bin:$PATH"
xcrun -sdk macosx metal -v || exit 75
if [[ "$VX_SUITE" == mobile || "$VX_SUITE" == full ]]; then
  xcrun simctl list runtimes | grep 'iOS ' || exit 75
fi
if [[ "$VX_SUITE" == native ]]; then
  (cd packages-apple/browser-kit && logged swift test --jobs 2)
  (cd apps/ark && xcodegen generate
    logged xcodebuild -quiet -project Ark.xcodeproj -scheme ArkMac -configuration Debug \
      -derivedDataPath "$RUNNER_TEMP/mac" CODE_SIGN_IDENTITY=- build
    sdk=$(xcrun --sdk iphonesimulator --show-sdk-version)
    flags='$(inherited) DEBUG'
    if [[ "$sdk" == 26.* || "$sdk" == 27.0* ]]; then flags="$flags NO_DUO_SDK"; fi
    logged xcodebuild -quiet -project Ark.xcodeproj -scheme Ark -configuration Debug \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath "$RUNNER_TEMP/ios" \
      "SWIFT_ACTIVE_COMPILATION_CONDITIONS=$flags" CODE_SIGNING_ALLOWED=NO build)
  (cd apps/ark-spike && xcodegen generate
    logged xcodebuild -quiet -project SpikeArk.xcodeproj -scheme SpikeArk -configuration Debug \
      -derivedDataPath "$RUNNER_TEMP/spike" CODE_SIGN_IDENTITY=- build)
  exit 0
fi

export VX_SOURCE="$RUNNER_TEMP/previous"
checkout "$VX_BASE_SHA" "$VX_SOURCE"
requested=$VX_SUITE
if [[ "$requested" != mobile ]]; then
  # Treat a blocked desktop as unavailable before measurement. Never dismiss
  # arbitrary alerts or convert failed layout assertions to infrastructure skips.
  swift -e 'import AppKit
    if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.UserNotificationCenter" {
      print("A host notification is blocking the benchmark desktop")
      exit(75)
    }'
  python3 -B -m unittest discover -s "$VX_DRIVER"
  (cd packages-apple/vx-benchmark && logged swift test)
  (cd packages-apple/browser-kit && logged swift test --jobs 2)
  export VX_IDENTIFIER=app.vezham.ark.layoutbench VX_SDK=macosx
  inputs=$(git rev-parse "HEAD:$VX_DRIVER")
  key=$(VX_INPUTS="$inputs" VX_SHA="$VX_BASE_SHA" VX_VERSION="$VX_PREVIOUS" python3 -B "$VX_TOOLS/apple_baseline.py" key)
  export VX_BASE_APP="$cache/$key.app"
  verify_baseline() {
    VX_APP="$VX_BASE_APP" VX_VERSION="$VX_PREVIOUS" python3 -B "$VX_TOOLS/apple_baseline.py" verify
  }
  if [[ "$VX_COLD" != true && -d "$VX_BASE_APP" ]] && verify_baseline; then
    echo "Verified warm baseline"
  else
    rm -rf -- "$VX_BASE_APP"
    export VX_APP="$VX_BASE_APP"
    logged bash "$VX_DRIVER/build-baseline.sh"
    verify_baseline
    echo "Verified cold baseline"
  fi
  (cd apps/ark && xcodegen generate)
  logged bash "$VX_DRIVER/build.sh"
  VX_APP="$PWD/dist/ark-benchmark/Build/Products/Release/Ark.app" python3 -B "$VX_TOOLS/apple_baseline.py" verify
fi
suites=("$requested")
if [[ "$requested" == full ]]; then suites=(offline web mobile); fi
for suite in "${suites[@]}"; do
  export VX_SUITE="$suite" VX_REPORT="$RUNNER_TEMP/$suite.json"
  if [[ "$suite" == mobile ]]; then
    python3 -B "$VX_DRIVER/mobile.py"
  else
    bash "$VX_DRIVER/ci.sh" measure
  fi
  python3 -B - <<'PY'
import base64, gzip, os, pathlib
data = pathlib.Path(os.environ["VX_REPORT"]).read_bytes()
print("ARK_REPORT", os.environ["VX_SUITE"], base64.b64encode(gzip.compress(data)).decode())
PY
done

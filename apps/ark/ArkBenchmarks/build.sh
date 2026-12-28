#!/bin/bash
# Keep the synthetic driver out of distribution builds and use its own DerivedData.
set -euo pipefail
cd "${1:-$(dirname "$0")/..}"
derived="${ARK_BENCH_DERIVED:-../../dist/ark-benchmark}"
identity="${SIGNING_IDENTITY:--}"
# Ad hoc signatures have no Team ID for library validation against Sparkle.
# Limit this setting to the throwaway benchmark. Keep signed runs hardened.
runtime=YES
if [[ "$identity" == "-" ]]; then runtime=NO; fi
xcodebuild -quiet -project Ark.xcodeproj -scheme ArkMac -configuration Release \
  -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$derived" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_ENTITLEMENTS= CODE_SIGN_IDENTITY="$identity" ENABLE_HARDENED_RUNTIME="$runtime" \
  DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-}" OTHER_CODE_SIGN_FLAGS=--timestamp=none \
  ARK_CLOUD_CONTAINER= PRODUCT_BUNDLE_IDENTIFIER=app.vezham.ark.layoutbench \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) ARK_LAYOUT_BENCHMARK' \
  ONLY_ACTIVE_ARCH=YES SWIFT_COMPILATION_MODE=incremental build

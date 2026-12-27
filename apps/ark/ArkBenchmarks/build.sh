#!/bin/bash
# Keep the synthetic driver out of distribution builds and use its own DerivedData.
set -euo pipefail
cd "$(dirname "$0")/.."
derived="${ARK_BENCH_DERIVED:-../../dist/ark-benchmark}"
xcodebuild -quiet -project Ark.xcodeproj -scheme ArkMac -configuration Release \
  -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$derived" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_ENTITLEMENTS= CODE_SIGN_IDENTITY="${SIGNING_IDENTITY:--}" \
  DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-}" OTHER_CODE_SIGN_FLAGS=--timestamp=none \
  ARK_CLOUD_CONTAINER= PRODUCT_BUNDLE_IDENTIFIER=app.vezham.ark.layoutbench \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) ARK_LAYOUT_BENCHMARK' \
  ONLY_ACTIVE_ARCH=YES SWIFT_COMPILATION_MODE=incremental build

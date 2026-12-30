#!/bin/bash
# The action supplies the detached checkout and an empty destination.
set -euo pipefail
previous="$VX_SOURCE/apps/ark"
if [[ -f "$VX_SOURCE/.gitmodules" ]]; then
  git -C "$VX_SOURCE" submodule update --init -- vendor/vx-apple-pkgs
fi
cp apps/ark/ArkBenchmarks/LayoutBenchmark.swift "$previous/ArkBenchmarks/"
(cd "$previous" && xcodegen generate)
derived="$RUNNER_TEMP/previous-derived"
ARK_BENCH_DERIVED="$derived" bash apps/ark/ArkBenchmarks/build.sh "$previous"
ditto "$derived/Build/Products/Release/Ark.app" "$VX_APP"

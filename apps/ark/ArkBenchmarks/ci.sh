#!/bin/bash
# Apple CI adapter. All paths are relative to the checked-out candidate.
set -euo pipefail
case "$1" in
  test)
    git submodule update --init -- vendor/vx-apple-pkgs
    pnpm nx run ark:test-benchmark
    pnpm nx run browser-kit:test-swift
    swift test --package-path vendor/vx-apple-pkgs/packages-apple/vx-benchmark
    ;;
  build)
    pnpm nx run ark:build-benchmark
    ;;
  measure)
    # macOS Bash 3.2 treats an empty array as unset under nounset.
    args=(
      --suite "$VX_SUITE" --expected-version "$VX_VERSION"
      --baseline-app "$VX_BASE_APP" --baseline-version "$VX_PREVIOUS" --baseline-sha "$VX_BASE_SHA"
      --output "$VX_REPORT"
    )
    if [[ "${VX_ENFORCE_BUDGETS:-}" == true ]]; then args+=(--enforce-budgets); fi
    python3 -B "$VX_DRIVER/run.py" "${args[@]}"
    ;;
  summary)
    python3 -B "$VX_DRIVER/results.py" "$VX_REPORT"
    ;;
  *) exit 2 ;;
esac

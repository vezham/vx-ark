#!/bin/bash
# Apple CI adapter. All paths are relative to the checked-out candidate.
set -euo pipefail
case "$1" in
  test)
    pnpm nx run ark:test-benchmark
    pnpm nx run-many -p vx-benchmark-apple browser-kit -t test-swift --parallel=1
    ;;
  build)
    pnpm nx run ark:build-benchmark
    ;;
  measure)
    flags=()
    if [[ "${VX_ENFORCE_BUDGETS:-}" == true ]]; then flags+=(--enforce-budgets); fi
    python3 -B "$VX_DRIVER/run.py" "${flags[@]}" --suite "$VX_SUITE" --expected-version "$VX_VERSION" \
      --baseline-app "$VX_BASE_APP" --baseline-version "$VX_PREVIOUS" --baseline-sha "$VX_BASE_SHA" \
      --output "$VX_REPORT"
    ;;
  summary)
    python3 -B "$VX_DRIVER/results.py" "$VX_REPORT"
    ;;
  *) exit 2 ;;
esac

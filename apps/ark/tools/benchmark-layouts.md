# Mac layout benchmark

Run on a Mac with an unlocked graphical session. Each case activates a test window, moves the pointer to test edge tracking and restores its position when the case finishes. Leave the pointer alone during the run. The runner uses a fresh temporary home, an in-memory library and a loopback HTTP server. It requires no import, credentials or external websites.

## Quick check in Debug

From the workspace root, build once and run cases serially.

```sh
pnpm nx run ark:build-mac
python3 apps/ark/tools/benchmark-layouts.py
python3 apps/ark/tools/benchmark-layouts.py --folders 1000 --tabs 100
python3 apps/ark/tools/benchmark-layouts.py --case left-docked --visit-all
```

- The default covers left, right, top and bottom, each docked and hover-revealed. Top and bottom keep Bookmarks open. Repeat `--case` to select a subset. Use `--switches-only` to stop after 12 Space switches.
- Each of ten profiles has 12 favourites and two Spaces. Each Space starts with 500 folders up to four levels deep, 4,000 pins in folders, 1,000 root pins and 50 open Today tabs. Each folder has a saved two-pane split among its eight pins. Some branches start collapsed. Doubling both parameters gives 200,000 pins, 20,000 folders and 2,000 open tabs.
- Each run checks the active Space, tab and profile favourites, opens and closes pins and splits, reveals distant nested and root pins, drags the last root pin using measured row positions and checks the resulting order. Horizontal cases also reorder tabs, restore their order, and verify their frames when jumping between the first and last tab. It verifies the final counts, panel and docking state. A failed assertion or timeout yields a nonzero exit code.
- `--visit-all` additionally round-trips the saved split data with two selected Spaces, loads every Today tab of one Space in turn, checks the page title and visits all 20 Spaces. Ark retains control of page unloading. The live count measures Ark's page list.

## Signed Release benchmark

The standard Mac build target uses Debug. To measure optimized code, generate the same Xcode project and build a separate app with the synthetic driver. This local configuration uses a dedicated bundle ID, skips normal startup and sync, and requires a benchmark invocation. The driver is excluded from regular Release builds. Set `SIGNING_IDENTITY` and `DEVELOPMENT_TEAM` to your local Developer ID Application identity and team ID.

```sh
pnpm nx run ark:generate
bench="$(mktemp -d)"
xcodebuild -project apps/ark/Ark.xcodeproj -scheme ArkMac -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$bench" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_ENTITLEMENTS= CODE_SIGN_IDENTITY="$SIGNING_IDENTITY" \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" OTHER_CODE_SIGN_FLAGS=--timestamp=none \
  ARK_CLOUD_CONTAINER= PRODUCT_BUNDLE_IDENTIFIER=app.vezham.ark.layoutbench \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) ARK_LAYOUT_BENCHMARK' \
  SWIFT_COMPILATION_MODE=incremental build
app="$bench/Build/Products/Release/Ark.app"
python3 apps/ark/tools/benchmark-layouts.py --release-app "$app"
python3 apps/ark/tools/benchmark-layouts.py --release-app "$app" --folders 1000 --tabs 100
```

The runner verifies the bundle ID and signature before launch. Run the matrix on an idle Mac and keep window size and display settings constant. On a very narrow strip, widen the window to show at least two tabs for the drag check.

## Interpreting results

The log reports integer milliseconds. Each timed action includes the synchronous model operation, requested AppKit layout and display, and one main-loop turn. The model time is a subset. A separate settling delay, WebKit navigation and the time until pixels appear on the monitor are outside the action metric. Reveal timing ends when a measured row intersects its viewport, with a later stability check.

### Reading the [recorded results](benchmark-layouts.csv)

The [README table](../../../README.md#mac-performance) rounds the medians to the nearest millisecond. The CSV retains half milliseconds when the two middle samples differ. The measurements come from local builds based on 1.1.74 on an Apple M1 with 8 GB RAM, macOS 27.2 and Xcode 27.2. Both builds used Release optimization (`-O`), a local Developer ID signature, the same isolated library and synthetic pages. The benchmark driver bypasses ordinary profile startup and sync.

- `before_ms` is the median for the horizontal strip with Bookmarks open before deferring out-of-view tab controls, looking up splits by tab ID and removing the panel's extra sizing pass. Only the horizontal cases were timed for this baseline. Blank cells indicate no baseline measurement.
- `median_ms` and `max_ms` cover 12 Space switches per run. `same_ms` and `cross_ms` separate the two kinds of profile switch. The hover cases reveal the strip before timing. The switches cycle through four Spaces in two profiles. The other Spaces contribute to the library size.
- `today_ms` covers six jumps between the first and last tabs. Pin and split open and close timings are medians of three attempts each. Reveal, drag and favourite timings are single samples. Drag measures the change in drop target. The test checks the resulting order separately.
- `peak_sampled_app_rss_mib` is the largest sampled resident size of the Ark process, polled about twice a second. It excludes WebKit subprocesses and can miss short peaks.

A separate bottom-hover run used `--folders 1000 --tabs 100 --visit-all`. The initial 12 switches had a median of 329 ms. After visiting 100 loopback pages in one Space, Ark reported 24 live pages. The tour of all 20 Spaces took a median of 363.5 ms per selection and peaked at 521 ms. The split-session round trip and tab reorder both passed. This longer check is separate from the table so the table compares the same sequence in every layout.

Compare the same build configuration and workload on an idle machine. Report medians and maxima separately for repeated actions. Six switches stay within a profile and six cross profiles. They include first visits and repeats. A single reveal or drag is a correctness probe with a timing, not a percentile estimate. Re-run outliers.

[Chromium's desktop UI tests](https://chromium.googlesource.com/chromium/src/%2B/refs/heads/main/docs/speed/benchmark/harnesses/desktop_ui.md) vary tab counts and load state. A [Firefox performance report](https://bugzilla.mozilla.org/show_bug.cgi?id=1105634) also exercises a large session with unloaded tabs. Ark's open-tab and page-visit runs separate these costs. These are local UI measurements. They do not establish browser capacity, production frame rates, or performance on media-heavy websites.

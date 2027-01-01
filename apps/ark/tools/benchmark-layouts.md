# ArkBenchmarks for Mac

Run on a Mac with an unlocked graphical session. Each case activates a test window, moves the pointer to test edge tracking and restores its position when the case finishes. Leave the pointer alone during the run. Use a dedicated test Mac. The runner creates a new temporary home and an in-memory library per case. Local pages and the onboarding video come from a loopback server. Only the `web` and `full` suites visit the public BrowserBench website. The tests need no personal data, imported profiles or credentials.

## Shared tools

The [tools lock](../ArkBenchmarks/tools.lock.json) selects the Python helpers from a [Vezham Apple packages release](https://github.com/vezham/vx-apple-pkgs/releases). Copy the version and the published ZIP’s SHA-256 into the lock when upgrading. GitHub Actions uses the `vx-deployer` setup action. Local and Daytona runs use Python 3 and curl to verify the pinned installer and the same archive. Neither needs a checkout of the shared repository.

Run `python3 -B apps/ark/ArkBenchmarks/benchmark_tools.py` once with network access to prime the cache before working offline. It prints the resolved directory. Set `VX_BENCHMARK_CACHE` to choose a different cache, including an empty directory to verify a cold install. If verification fails, check the release and its checksum before retrying.

## Release suites

[ArkBenchmarks](../ArkBenchmarks/run.py) uses the [VxBenchmark](https://github.com/vezham/vx-apple-pkgs/blob/timeline/packages-apple/vx-benchmark/README.md) Swift package and Python standard library. From the workspace root, with Xcode 27, XcodeGen, Python 3 and the workspace dependencies installed, run the following commands.

```sh
pnpm nx run browser-kit:test-swift
pnpm nx run ark:test-benchmark
pnpm nx run ark:benchmark --suite=smoke
pnpm nx run ark:benchmark --suite=full --output=dist/ark-benchmark/full.json
```

| Suite | Scope |
| --- | --- |
| `smoke` | All eight edge and docking combinations, 20 Spaces with four folders, 40 pins and 10 tabs each |
| `layouts` | Eight cases at 100,000 pins and eight at 200,000, plus a split restoration check and a 100-page tour |
| `browsing` | Visit 10, 50, 100 and 200 loopback pages in separate runs. Check every page title, then visit all 20 Spaces |
| `media` | Play Ark’s bundled video, enter and leave WebKit fullscreen, then enter and leave PiP via Ark |
| `core` | Layouts and media, entirely local |
| `offline` | Core and browsing, including native fullscreen and PiP |
| `web` | [Speedometer 3.1](https://browserbench.org/Speedometer3.1/), [JetStream 3.0](https://browserbench.org/JetStream3.0/) and [MotionMark 1.3.2](https://browserbench.org/MotionMark1.3.2/) with their default options in separate Ark windows |
| `full` | Core, browsing and web |

Only the dedicated benchmark bundle can run the Release suite. It uses system WebKit and skips production startup, sync, CloudKit and update checks. The default build uses Release optimization and ad hoc signing. Sparkle is still linked, and ad hoc signatures have no Team ID for library validation. Only the ad hoc benchmark disables hardened runtime. For a hardened Developer ID benchmark, set `SIGNING_IDENTITY` and `DEVELOPMENT_TEAM` before building.

When running remotely, check the hover case’s `pointer target` event if the sidebar fails to appear. A nonzero `warp` with `key false active false` means the test window lacked focus. Bring the running benchmark window to the front on the unlocked test Mac and rerun the case before comparing timings.

To retest a previously built bundle without rebuilding, use the runner directly. Its default app is in `dist/ark-benchmark/Build/Products/Release`. Set `--app` for a copy at another path.

```sh
python3 -B apps/ark/ArkBenchmarks/run.py --suite core --output dist/ark-benchmark/baseline.json
python3 -B apps/ark/ArkBenchmarks/run.py --suite core --baseline dist/ark-benchmark/baseline.json --output dist/ark-benchmark/candidate.json
python3 -B apps/ark/ArkBenchmarks/results.py dist/ark-benchmark/candidate.json
```

The default output is `dist/ark-benchmark/report.json`. It keeps raw timings, window and end-of-process diagnostics, and per-action summaries. The runner retries setup once if the web start button never becomes available or a hover reveal fails with the app inactive and the window unfocused. It records the reason as `startup_retry`. An active window missing its sidebar fails immediately. Invalid scores fail immediately. Valid scores may be measured again in a paired comparison.

A failure, timeout or missing measurement makes the command fail. The report is updated after each case. To investigate one case, run `python3 -B apps/ark/ArkBenchmarks/run.py --suite full --case 200000-bottom-hover --output dist/ark-benchmark/recheck.json`. Selected cases produce a separate report and cannot serve as the full suite baseline. Use `results.py --csv` for a compact export. It rejects incomplete runs.

### Comparing published source with the candidate

When using `--baseline-app`, the runner stages both verified bundles in sibling directories under one temporary root and checks their signatures and versions again. Copying happens once before measurement. This keeps the launch location comparable even when one build comes from the cache and the other is still in the Xcode output tree. The runner removes the copies after the comparison and leaves both originals in place.

Each comparison runs both versions on the same Apple silicon VM. No lab host is required. The pinned vx-deployer resolver finds the highest published numeric vX.Y.Z tag below the candidate (including a published pre-release), and resolves its commit. Both providers verify the pinned XcodeGen archive. A missing baseline fails the job. Both versions use the candidate build script, separate Release build directories and the same Python driver. Ark caches only the previous ad hoc Mac app using the [VxBenchmark cache contract](https://github.com/vezham/vx-apple-pkgs/blob/timeline/packages-apple/vx-benchmark/README.md#reusing-an-apple-benchmark-baseline). The candidate always builds from source. For a cold measurement select **cold** on manual dispatch, then clear it for the warm measurement on the same commit. Check the verified hit in the job summary and compare the **Prepare verified baseline app** steps separately from overall job times. Review workload changes for compatibility before comparing.

The runner alternates which build goes first. For a median more than 10% worse, it runs the case in reverse order, continuing while the same metric misses. Four consecutive misses block the job, with each build going first twice. GitHub compiles the current LayoutBenchmark.swift driver into both benchmark apps. Paired runs exercise pins and splits nine times per case and jump between tabs 18 times. Standalone runs keep the original three repetitions. Failed assertions and invalid web scores are never averaged away. Reports include both commits, versions, raw samples, pair order and changes. The initial candidate sample is in `cases`, with the baseline and any confirmation pairs in `comparisons`. Use `--baseline-app PATH --baseline-version X.Y.Z --baseline-sha SHA` locally for the same check. Absolute budgets remain advisory by default.

On the GitHub fallback, offline and web jobs allow 180 minutes each, mobile allows 60 and standalone Mac subsets allow 120. A serial full run on Daytona allows 270 minutes. The dependency and XcodeGen downloads have bounded retries. [Infrastructure recovery](../../../.github/workflows/ark-benchmark-recovery.yml) retries a lost runner once at the current timeline tip for standalone benchmarks. If all unsuccessful jobs lost their runners, it retries them together. It ignores QA, assertion failures and publishing workflows. Release jobs require explicit intervention if their runner is lost.

### Ark’s reserved Mac

Only `vezham/vx-ark` on `timeline` can use [the reserved Mac workflow](../../../.github/workflows/ark-daytona.yml). It covers the Apple library job, manual Ark CI, nightly and on-demand benchmarks and the benchmark prerequisite of a versioned release. Signing, notarization and publication stay separate. Linux checks run independently.

- Use an already-running disposable Daytona Apple silicon sandbox on a reservation paid entirely from free credits, with automatic renewal and wake-on-request off. Prepare Xcode, Metal and an iOS 26.5 or newer simulator runtime. Never attach signing identities or user data.
- In this repository only, set `ARK_DAYTONA_TOOLBOX` to the sandbox’s HTTPS toolbox proxy URL including its sandbox ID, and `ARK_DAYTONA_UNTIL` to the earliest expiry of its execution token, sandbox or reservation in UTC (ISO 8601). Store a token limited to `toolbox:exec` with no preview ports as the Actions secret `ARK_DAYTONA_EXEC`. The coordinator keeps this token on Linux. Only public source at exact commits and non-secret test parameters go to the Mac.
- No workflow purchases, creates, starts or renews a Mac. If the slot is occupied, credentials are missing, time is short or the service is unreachable, GitHub takes over. BrowserKit QA requires more than 30 minutes left on Daytona and falls back to a GitHub macOS 26 Intel runner. Native builds and benchmarks keep their Apple silicon runners. Failed tests, regressions or invalid reports fail the run. Use **github-only** to test the fallback directly. Remove the secret and variables to stay on GitHub.
- A full run executes the 22 offline and three BrowserBench cases plus iPhone and iPad launch checks. Each mobile comparison uses a fresh simulator, one at a time. With the Debug UI fixture, one warm-up precedes three launches with ten local tabs. Timing ends when XCTest sees the last tab’s web heading. Simulator boot is excluded. These are simulator timings, separate from Mac Release measurements and physical device performance.

### QA and release decisions

- [QA](../../../.github/workflows/qa.yml) runs the Python runner tests and builds and tests Apple libraries. It never builds a benchmark baseline or waits for timed comparisons. Use **Ark benchmarks** for performance checks.
- The [benchmarks workflow](../../../.github/workflows/ark-benchmarks.yml) runs the full suite at 19:30 UTC nightly and defaults to full on manual runs on `timeline`. Choose an individual suite for diagnosis. All requested cases must pass. Choose **mobile** for both simulator families. Reports are retained for 30 days. Compare timings only on matching hardware and software. For one baseline on a single Mac, run `--suite full` locally.
- The release workflow’s **intel** option only selects the host for preflight and package verification. The signed Mac download remains universal.
- The [Mac release workflow](../../../.github/workflows/ark-release-mac.yml) requires a successful `full` run with the requested version on the same checkout before signed draft verification or publication. Blank-version preflight stays read-only. A public BrowserBench outage can block versioned releases. Run `gh workflow run ark-benchmarks.yml --ref timeline -f suite=full -f version=X.Y.Z` to exercise the same version checks without accessing a draft or publishing. The existing signing, notarization and update checks still apply.
- The small workload flags median Space switches over 150 ms or tab selection over 100 ms. The large tests flag median Space switches over 250 ms at 100,000 pins and 400 ms at 200,000. To make repeated breaches fail, pass `--enforce-budgets` or set the GitHub Actions variable `ARK_ENFORCE_PERFORMANCE_BUDGETS=true` after calibrating the runner. Only the same metric missing its target twice fails this check.
- For comparisons on the same machine, use `--baseline` with a successful JSON report. The default tolerance is 10% for median Space, tab, pin, split, page selection and post-visit tour timings, app RSS and web scores. Higher web scores are better. Different suite, OS version, CPU, memory, cycle count or case set invalidates the comparison. Keep power mode, window size and background activity constant.

`launch_ms` measures process launch to the test window becoming available. This excludes loading a real library. `peak_rss_mib` is the lifetime maximum for Ark alone. CPU seconds and thermal readings help diagnose outliers. They do not measure battery drain or WebKit subprocess memory. Each scenario starts in a new process. Open tabs are lazy, and Ark can unload pages during a tour. The tour’s `load_with_settle` includes the deliberate 120 ms settling delay and polling, so it is unsuitable for a network speed comparison. For 100 Space switches per case, pass `--cycles=25`. The report only calculates p95 for at least 100 samples.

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

## Interpreting results

The diagnostic log rounds down to whole milliseconds. The structured report keeps fractional milliseconds. Each timed action includes the synchronous model operation, requested AppKit layout and display, and one main-loop turn. The model time is a subset. A separate settling delay, WebKit navigation and the time until pixels appear on the monitor are outside the action metric. Reveal timing ends when a measured row intersects its viewport, with a later stability check.

### Ark 1.1.76 on the M2 Mac mini

On 28 December 2026, we reran the 11 large-library cases that exceeded their median Space switching targets in the [GitHub offline run](https://github.com/vezham/vx-ark/actions/runs/52175632371). The Mac mini had an Apple M2, 8 GB of memory and macOS 26.7.4. We used the 1.1.76 source at `47822d70` with the ad hoc benchmark signing fix and Release optimization. The test Mac brought each running benchmark window to the front before measurement. All six hover cases confirmed the pointer reached the target edge while the window was active.

All 11 medians passed with no startup retries or budget confirmations in the final run. The [timing summary](../ArkBenchmarks/mini-m2-1.1.76/timings.csv) retains the original virtual M1 readings for context. Hardware and OS differences prevent a direct comparison of build performance. The [individual samples](../ArkBenchmarks/mini-m2-1.1.76/switches.csv) alternate between six same-profile and six cross-profile switches per case. The README rounds each workload’s lowest and highest case medians and slowest individual switch to whole milliseconds.

To repeat this subset with a dedicated 1.1.76 benchmark build, run the following from the repository root.

```sh
python3 -B apps/ark/ArkBenchmarks/run.py --suite layouts --expected-version 1.1.76 \
  --cycles 3 --enforce-budgets --output dist/ark-benchmark/large-library-recheck.json \
  --case 100000-left-hover --case 100000-right-hover \
  --case 100000-top-hover --case 100000-bottom-hover \
  --case 100000-left-docked --case 100000-top-docked --case 100000-bottom-docked \
  --case 200000-left-hover --case 200000-top-hover \
  --case 200000-right-docked --case 200000-top-docked
```

### [Ark 1.1.75 on the M2 Mac mini](../ArkBenchmarks/mini-m2.csv)

On 27 December 2026, the Mac mini ran a Developer ID signed Ark 1.1.75 benchmark build using system WebKit on macOS 26.7.4. The eight smoke cases passed. The full run passed 24 of 25 cases. In `200000-bottom-hover`, the test window lost focus before the sidebar appeared. Its CSV row comes from a successful rerun of that case with the identical signed executable. The `started_utc` column identifies each run. All three BrowserBench scores are single runs with a 1908 × 948 CSS pixel viewport. The `fps` column holds MotionMark’s reported refresh rate.

The earlier layout table in the README uses the `switch_ms` medians for cases starting with `100000-` and `200000-`, rounded to whole milliseconds. The `small-` rows come from the smoke tests. Each run switches between four Spaces, with six selections within a profile and six across profiles. The columns `same_ms` and `cross_ms` separate them.

The `tour` case uses 200,000 pins, the bottom bar revealed and Bookmarks open. After visiting 100 local pages in one Space, it switches through the other 19 Spaces and returns to the first. The `browse-` cases use 800 pins and a docked left sidebar. In both sets, `live_pages` counts pages Ark retained immediately before the tour, `visit_ms` measures tab selection, and `tour_ms` measures the median Space switch after the visits.

To produce a new CSV, keep both reports from the same build and machine. Review the JSON for failures and budget warnings first.

```sh
pnpm nx run ark:build-benchmark
python3 -B apps/ark/ArkBenchmarks/run.py --suite smoke --output dist/ark-benchmark/smoke.json
python3 -B apps/ark/ArkBenchmarks/run.py --suite full --output dist/ark-benchmark/full.json
python3 -B apps/ark/ArkBenchmarks/results.py --csv dist/ark-benchmark/smoke.json dist/ark-benchmark/full.json > dist/ark-benchmark/results.csv
```

### Previous [M1 results](benchmark-layouts.csv)

The earlier CSV retains half milliseconds when the two middle samples differ. The measurements come from local builds based on 1.1.74 on an Apple M1 with 8 GB RAM, macOS 27.2 and Xcode 27.2. Both builds used Release optimization (`-O`), a local Developer ID signature, the same isolated library and synthetic pages. The benchmark driver bypasses ordinary profile startup and sync.

- `before_ms` is the median for the horizontal strip with Bookmarks open before deferring out-of-view tab controls, looking up splits by tab ID and removing the panel's extra sizing pass. Only the horizontal cases were timed for this baseline. Blank cells indicate no baseline measurement.
- `median_ms` and `max_ms` cover 12 Space switches per run. `same_ms` and `cross_ms` separate the two kinds of profile switch. The hover cases reveal the strip before timing. The switches cycle through four Spaces in two profiles. The other Spaces contribute to the library size.
- `today_ms` covers six jumps between the first and last tabs. Pin and split open and close timings are medians of three attempts each. Reveal, drag and favourite timings are single samples. Drag measures the change in drop target. The test checks the resulting order separately.
- `peak_sampled_app_rss_mib` is the largest sampled resident size of the Ark process, polled about twice a second. It excludes WebKit subprocesses and can miss short peaks.

A separate bottom-hover run used `--folders 1000 --tabs 100 --visit-all`. The initial 12 switches had a median of 329 ms. After visiting 100 loopback pages in one Space, Ark reported 24 live pages. The tour of all 20 Spaces took a median of 363.5 ms per selection and peaked at 521 ms. The split-session round trip and tab reorder both passed. This longer check is separate from the table so the table compares the same sequence in every layout.

Compare the same build configuration and workload on an idle machine. Report medians and maxima separately for repeated actions. Six switches stay within a profile and six cross profiles. They include first visits and repeats. A single reveal or drag is a correctness probe with a timing, not a percentile estimate. Re-run outliers.

[Chromium's desktop UI tests](https://chromium.googlesource.com/chromium/src/%2B/refs/heads/main/docs/speed/benchmark/harnesses/desktop_ui.md) vary tab counts and load state. A [Firefox performance report](https://bugzilla.mozilla.org/show_bug.cgi?id=1105634) also exercises a large session with unloaded tabs. Ark's open-tab and page-visit runs separate these costs. These are local UI measurements. They do not establish browser capacity, production frame rates, or performance on media-heavy websites.

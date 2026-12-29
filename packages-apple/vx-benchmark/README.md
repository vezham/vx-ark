# VxBenchmark

A Swift 6 library for macOS and iOS app benchmarks. Use a dedicated test build with an isolated data directory. The library has no browser, networking or signing dependencies.

```swift
import VxBenchmark

var report = BenchmarkReport(name: "editor")
try report.snapshot("start")
let timer = Stopwatch()
// Perform the action and wait for the milestone being measured.
report.record("open_ms", timer.milliseconds())
try report.snapshot("end")
try report.write(to: outputDirectory.appendingPathComponent("benchmark.json"))
```

Use a fresh directory per run. Write a report only after all correctness assertions pass. The report keeps every sample and each named process snapshot. The host app chooses the units and the milestones. Darwin reports maximum resident bytes and cumulative user plus system CPU seconds for this process. The thermal state is a system reading at the snapshot, not a power estimate.

The optional [Python helper](tools/vxbenchmark.py) launches a child, times its readiness marker, enforces a timeout and collects the report. It expects a snapshot named `end`. Pass a log prefix to limit captured diagnostics to synthetic events. `summarize` computes a median and maximum, adding nearest-rank p95 from 100 samples. `compare` checks matching workloads and supports both throughput and latency metrics. Keep hardware, OS, power, display and workload constant when comparing.

Run `pnpm nx run vx-benchmark-apple:test-swift` and see [ArkBenchmarks](../../apps/ark/ArkBenchmarks/run.py) for a complete adapter.

### Comparing releases on hosted runners

Use `paired_measurement(baseline, candidate, metrics, tolerance=.10, candidate_first=False)` with two callbacks returning a fresh validated case report with a `summary` keyed by metric. Both callbacks must run the same scenario, isolation, display and sample count on the same machine. Set each metric to `lower` for cost or `higher` for throughput. Alternate the first app across cases. Positive loss percentages indicate deterioration.

A miss triggers a reverse-order pair. Continue while a metric misses in every pair, up to four pairs so each build goes first twice before a regression is confirmed. Fail on a nonempty `confirmed` list and retain the raw pairs for diagnostics. An assertion error or incompatible sample count fails immediately. For historical reports on matching machines, continue to use `compare`.

The reusable `vezham/vx-deployer/.github/actions/apps-desktop/setup-benchmark-mac` action supplies a pinned toolchain utility and previous source checkout. See [Ark's workflow](../../.github/workflows/ark-benchmarks.yml) for an example with separate build directories. The confirmation procedure measures repeatability on one VM. It does not provide a statistical confidence interval.

### Reusing an Apple benchmark baseline

Use the pinned [vx-deployer action in Ark](../../.github/workflows/ark-benchmarks.yml) after selecting Xcode and checking out the previous release. Supply the detached source path, full SHA, marketing version, dedicated bundle ID, SDK, build script and a hash of all additional build inputs. Include injected drivers, generator pins, target settings and dependency locks outside the release tree. Lock external dependencies. The action hashes the build script and validator itself. Change the fingerprint to invalidate an immutable cache entry.

The Bash adapter reads `VX_SOURCE` and copies one ad hoc Release benchmark app to `VX_APP` with ditto. Use macosx for native Mac apps and iphonesimulator for iPhone and iPad. A universal iOS simulator app can serve both device families. Include the family or destination in the fingerprint if it changes compilation. Use separate measurement reports per device, runtime and workload. Each caller provides its own launch and measurement adapter.

Only use trusted source on trusted branches. Cache entries are readable by pull requests. Never include secrets, profiles, user data or distribution builds. Exact hits must pass bundle, version, architecture, platform and signature checks. Invalid hits rebuild locally. Delete the affected key or rotate the fingerprint to replace a broken entry. Only the default branch saves. Always build the candidate afresh and run both apps on the same host. Cache lookup, validation and any compilation are included in baseline step timings.

### Shared Apple workflow

Use [vx-deployer’s reusable workflow](https://github.com/vezham/vx-deployer/blob/f3df1fb6aac22281d64b2da9f533f4a9c0153b13/.github/workflows/apple-benchmarks.yml) from a separate scheduled and manually dispatched workflow. See [Ark’s caller](../../.github/workflows/ark-benchmarks.yml). Keep development QA limited to ordinary builds and correctness tests, including runner unit tests. A versioned release must require successful completion of the full workflow on its exact commit before any signing or publishing job. Give benchmark jobs read-only repository access.

1. Supply the app prefix, dedicated bundle identifier, SDK, driver path and optional release tag prefix. Choose a separate app prefix for each platform.
2. Define [benchmark.json](../../apps/ark/ArkBenchmarks/benchmark.json) with the path to an xcconfig containing one numeric marketing version, a list of required full suites and a runner, expected case count and optional timeout in minutes per suite. Use distinct iPhone and iPad suite names and choose the simulator in the app adapter. The job plan rejects partial scheduled or versioned runs.
3. Provide the baseline build script described above and [ci.sh](../../apps/ark/ArkBenchmarks/ci.sh) with test, build, measure and summary commands. Use VX_DRIVER, VX_SDK, VX_SUITE, VX_VERSION, VX_BASE_APP, VX_PREVIOUS, VX_BASE_SHA and VX_REPORT. Launch both builds serially on the allocated host. Keep app state isolated and tear down any simulator you create.
4. Emit a paired JSON report like [Ark’s runner](../../apps/ark/ArkBenchmarks/run.py). The shared checker requires matching candidate and baseline commits and versions, matching suite and case count, paired observations for every case, completion and no failures or confirmed regressions. The workflow saves partial reports for diagnosis.

Use the **cold** option on the benchmark workflow to measure baseline compilation. Changing the suite schedule alone does not invalidate the baseline. The shared cache includes the driver’s Swift and shell files and benchmark.json. Include additional build inputs via the extra-inputs glob.

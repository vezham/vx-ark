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

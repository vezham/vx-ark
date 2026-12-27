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

import Foundation
import Testing
@testable import VxBenchmark

@Test func elapsedIncludesFractionalMilliseconds() {
    let start = ContinuousClock.now
    #expect(Stopwatch(start: start).milliseconds(at: start + .microseconds(1_200_500)) == 1200.5)
}

@Test func reportKeepsSamplesAndCounters() throws {
    var report = BenchmarkReport(name: "example")
    report.record("render_ms", 2)
    report.record("render_ms", 1.5)
    try report.snapshot("end")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    try report.write(to: file)
    let read = try JSONDecoder().decode(BenchmarkReport.self, from: Data(contentsOf: file))
    #expect(read.samples["render_ms"] == [2, 1.5])
    let process = try #require(read.resources["end"])
    #expect(process.peakRSSBytes > 0)
    #expect(process.cpuSeconds >= 0)
    report.record("bad", .infinity)
    #expect(throws: EncodingError.self) { try report.write(to: file) }
}

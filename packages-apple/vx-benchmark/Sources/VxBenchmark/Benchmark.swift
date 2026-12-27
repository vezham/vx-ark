import Darwin
import Foundation

/// Monotonic, with an injectable clock for deterministic tests.
public struct Stopwatch: Sendable {
    private let start: ContinuousClock.Instant

    public init(start: ContinuousClock.Instant = .now) {
        self.start = start
    }

    public func milliseconds(at end: ContinuousClock.Instant = .now) -> Double {
        let duration = start.duration(to: end).components
        return Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1e15
    }
}

/// Process lifetime counters. RSS excludes other processes, such as WebKit helpers.
/// Thermal state and CPU time are diagnostics, not measurements of energy in joules.
public struct ProcessMetrics: Codable, Sendable {
    public let peakRSSBytes: Int
    public let cpuSeconds: Double
    public let thermalState: Int
    public let lowPower: Bool

    public static func current() throws -> Self {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
        let info = ProcessInfo.processInfo
        return Self(peakRSSBytes: usage.ru_maxrss, cpuSeconds: seconds(usage.ru_utime) + seconds(usage.ru_stime),
                    thermalState: info.thermalState.rawValue, lowPower: info.isLowPowerModeEnabled)
    }
}

/// Keep the raw samples so an aggregate can always be independently checked.
public struct BenchmarkReport: Codable, Sendable {
    public let name: String
    public private(set) var samples: [String: [Double]] = [:]
    public private(set) var resources: [String: ProcessMetrics] = [:]

    public init(name: String) { self.name = name }

    public mutating func record(_ metric: String, _ value: Double) {
        samples[metric, default: []].append(value)
    }

    public mutating func snapshot(_ phase: String) throws {
        resources[phase] = try ProcessMetrics.current()
    }

    public func write(to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: file, options: .atomic)
    }
}

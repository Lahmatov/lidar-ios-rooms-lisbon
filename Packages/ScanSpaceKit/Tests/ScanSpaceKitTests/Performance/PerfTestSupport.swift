import Foundation
import Synchronization
@testable import ScanSpaceKit

/// A hand-driven monotonic clock for `PerformanceMonitor`.
final class PerfTestClock: Sendable {
    private let now: Mutex<TimeInterval>

    init(start: TimeInterval = 1_000) {
        now = Mutex(start)
    }

    var uptime: @Sendable () -> TimeInterval {
        { [self] in now.withLock { $0 } }
    }

    func advance(_ seconds: TimeInterval) {
        now.withLock { $0 += seconds }
    }
}

/// Collects the samples a monitor's sink receives.
final class PerfSinkLog: Sendable {
    private let storage = Mutex<[PerformanceSample]>([])

    var samples: [PerformanceSample] { storage.withLock { $0 } }

    var sink: PerformanceMonitor.SampleSink {
        { [self] sample in storage.withLock { $0.append(sample) } }
    }
}

struct PerfTestError: Error, Equatable {}

func perfSample(_ name: PerformanceSpanName, seconds: Double, end: TimeInterval = 0, count: Int? = nil) -> PerformanceSample {
    PerformanceSample(name: name, durationSeconds: seconds, endUptime: end, count: count)
}

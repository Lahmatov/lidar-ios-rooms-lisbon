import Foundation
import Synchronization

/// The app's `PerformanceRecording`: keeps, per span name, the count, total, maximum and
/// the slowest few samples, plus a short list of the most recent samples, the hitches and
/// the frame rate. Memory is bounded (`maximumNames`, `slowestPerName`, `recentLimit`).
///
/// `PerformanceMonitor.shared` is the default of every `performance:` parameter in the
/// package and what `App/` code uses directly; tests pass their own instance with a fake clock.
public final class PerformanceMonitor: PerformanceRecording {
    public typealias SampleSink = @Sendable (PerformanceSample) -> Void

    public static let defaultSlowestPerName = 5
    public static let defaultRecentLimit = 40
    /// Samples of further names are kept only in `recent`.
    public static let maximumNames = 64

    /// The process-wide monitor.
    public static let shared = PerformanceMonitor()

    private struct Entry: Sendable {
        var count = 0
        var totalSeconds = 0.0
        var maxSeconds = 0.0
        var lastSeconds = 0.0
        /// Slowest first.
        var slowest: [PerformanceSample] = []
    }

    private struct State: Sendable {
        var entries: [PerformanceSpanName: Entry] = [:]
        var recent: [PerformanceSample] = []
        var hitchCount = 0
        var lastHitch: PerformanceHitch?
        var worstHitch: PerformanceHitch?
        var framesPerSecond: Double?
        var lowestFramesPerSecond: Double?
        var sink: SampleSink?
    }

    private let state = Mutex(State())
    private let uptime: @Sendable () -> TimeInterval
    private let slowestPerName: Int
    private let recentLimit: Int

    /// - Parameters:
    ///   - slowestPerName: how many of the slowest samples to keep per name (at least 1).
    ///   - recentLimit: how many of the latest samples to keep (at least 1).
    ///   - uptime: monotonic seconds; tests inject a fake clock.
    public init(
        slowestPerName: Int = PerformanceMonitor.defaultSlowestPerName,
        recentLimit: Int = PerformanceMonitor.defaultRecentLimit,
        uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.slowestPerName = Swift.max(1, slowestPerName)
        self.recentLimit = Swift.max(1, recentLimit)
        self.uptime = uptime
    }

    /// Called with every recorded sample, outside the lock (the app forwards them to
    /// `os_signpost`). `nil` removes the sink.
    public func setSampleSink(_ sink: SampleSink?) {
        state.withLock { $0.sink = sink }
    }

    /// The monitor's clock, for callers that measure a span themselves.
    public func currentUptime() -> TimeInterval {
        uptime()
    }

    // MARK: PerformanceRecording

    public func begin(_ name: PerformanceSpanName) -> PerformanceSpanToken {
        PerformanceSpanToken(name: name, startUptime: uptime())
    }

    public func end(_ token: PerformanceSpanToken, count: Int?) {
        let now = uptime()
        let duration = Swift.max(0, now - token.startUptime)
        record(PerformanceSample(name: token.name, durationSeconds: duration, endUptime: now, count: count))
    }

    public func record(_ sample: PerformanceSample) {
        guard sample.durationSeconds.isFinite, sample.durationSeconds >= 0 else { return }
        let slowestPerName = self.slowestPerName
        let recentLimit = self.recentLimit
        let sink = state.withLock { state -> SampleSink? in
            state.recent.append(sample)
            if state.recent.count > recentLimit {
                state.recent.removeFirst(state.recent.count - recentLimit)
            }
            if state.entries[sample.name] != nil || state.entries.count < Self.maximumNames {
                var entry = state.entries[sample.name] ?? Entry()
                entry.count += 1
                entry.totalSeconds += sample.durationSeconds
                entry.maxSeconds = Swift.max(entry.maxSeconds, sample.durationSeconds)
                entry.lastSeconds = sample.durationSeconds
                entry.slowest = Self.inserting(sample, into: entry.slowest, limit: slowestPerName)
                state.entries[sample.name] = entry
            }
            return state.sink
        }
        sink?(sample)
    }

    public func recordHitch(_ hitch: PerformanceHitch) {
        guard hitch.durationSeconds.isFinite, hitch.durationSeconds > 0 else { return }
        state.withLock { state -> Void in
            state.hitchCount += 1
            state.lastHitch = hitch
            if let worst = state.worstHitch, worst.durationSeconds >= hitch.durationSeconds {
                return
            }
            state.worstHitch = hitch
        }
    }

    public func recordFrameRate(_ framesPerSecond: Double) {
        guard framesPerSecond.isFinite, framesPerSecond > 0 else { return }
        state.withLock { state -> Void in
            state.framesPerSecond = framesPerSecond
            if let lowest = state.lowestFramesPerSecond, lowest <= framesPerSecond {
                return
            }
            state.lowestFramesPerSecond = framesPerSecond
        }
    }

    public func snapshot() -> PerformanceSnapshot {
        let now = uptime()
        return state.withLock { state -> PerformanceSnapshot in
            let stats = state.entries.map { name, entry in
                PerformanceSpanStats(
                    name: name,
                    count: entry.count,
                    totalSeconds: entry.totalSeconds,
                    maxSeconds: entry.maxSeconds,
                    lastSeconds: entry.lastSeconds,
                    slowest: entry.slowest
                )
            }
            let sorted = stats.sorted { lhs, rhs in
                if lhs.maxSeconds != rhs.maxSeconds { return lhs.maxSeconds > rhs.maxSeconds }
                return lhs.name < rhs.name
            }
            return PerformanceSnapshot(
                spans: sorted,
                recent: state.recent,
                hitchCount: state.hitchCount,
                lastHitch: state.lastHitch,
                worstHitch: state.worstHitch,
                framesPerSecond: state.framesPerSecond,
                lowestFramesPerSecond: state.lowestFramesPerSecond,
                uptime: now
            )
        }
    }

    public func reset() {
        state.withLock { state -> Void in
            let sink = state.sink
            state = State()
            state.sink = sink
        }
    }

    /// `samples` (slowest first) with `sample` added, cut to `limit`. A sample as slow as
    /// an existing one goes after it, so earlier samples win ties.
    static func inserting(
        _ sample: PerformanceSample, into samples: [PerformanceSample], limit: Int
    ) -> [PerformanceSample] {
        var result = samples
        let index = result.firstIndex { $0.durationSeconds < sample.durationSeconds } ?? result.count
        result.insert(sample, at: index)
        if result.count > limit {
            result.removeLast(result.count - limit)
        }
        return result
    }
}

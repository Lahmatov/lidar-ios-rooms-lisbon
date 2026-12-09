import Foundation

// Performance diagnostics (Phase 7, docs/adr/0003).
//
// The user cannot attach a profiler, so the app measures itself: named spans, main-thread
// hitches and the frame rate go to a `PerformanceRecording`, the Settings screen shows them
// in an overlay and copies them as a plain-text report (`PerformanceReport`).
//
// Privacy by construction: a sample holds a sanitised code-constant name, a duration and
// an optional count. There is no free-form text, so no file content, path, scan name or
// API key can reach the report.

/// A started span; pass it to `PerformanceRecording.end`. A plain value, so it can cross
/// actors and be ended from another thread.
public struct PerformanceSpanToken: Sendable {
    public let name: PerformanceSpanName
    /// Monotonic seconds (the recorder's clock) when the span started.
    public let startUptime: TimeInterval

    public init(name: PerformanceSpanName, startUptime: TimeInterval) {
        self.name = name
        self.startUptime = startUptime
    }
}

/// One finished span.
public struct PerformanceSample: Equatable, Sendable {
    public var name: PerformanceSpanName
    public var durationSeconds: Double
    /// Monotonic seconds when the span ended.
    public var endUptime: TimeInterval
    /// How much work the span covered (items listed, placements validated, bytes read).
    /// A number only: never put identifying data here.
    public var count: Int?

    public init(name: PerformanceSpanName, durationSeconds: Double, endUptime: TimeInterval, count: Int? = nil) {
        self.name = name
        self.durationSeconds = durationSeconds
        self.endUptime = endUptime
        self.count = count
    }

    public var milliseconds: Double { durationSeconds * 1_000 }
}

/// A stall of the main thread: it did not run for `durationSeconds` longer than it should have.
public struct PerformanceHitch: Equatable, Sendable {
    public var durationSeconds: Double
    /// Monotonic seconds when the main thread ran again.
    public var endUptime: TimeInterval

    public init(durationSeconds: Double, endUptime: TimeInterval) {
        self.durationSeconds = durationSeconds
        self.endUptime = endUptime
    }

    public var milliseconds: Double { durationSeconds * 1_000 }
}

/// Everything recorded under one span name.
public struct PerformanceSpanStats: Equatable, Sendable {
    public var name: PerformanceSpanName
    /// Number of finished spans.
    public var count: Int
    public var totalSeconds: Double
    public var maxSeconds: Double
    /// Duration of the most recent span.
    public var lastSeconds: Double
    /// The slowest spans, slowest first (at most the recorder's `slowestPerName`).
    public var slowest: [PerformanceSample]

    public init(
        name: PerformanceSpanName, count: Int, totalSeconds: Double, maxSeconds: Double,
        lastSeconds: Double, slowest: [PerformanceSample]
    ) {
        self.name = name
        self.count = count
        self.totalSeconds = totalSeconds
        self.maxSeconds = maxSeconds
        self.lastSeconds = lastSeconds
        self.slowest = slowest
    }

    public var averageSeconds: Double { count > 0 ? totalSeconds / Double(count) : 0 }
}

/// An immutable copy of a recorder's state, for the overlay and the report.
public struct PerformanceSnapshot: Equatable, Sendable {
    /// One entry per span name, slowest maximum first (ties by name).
    public var spans: [PerformanceSpanStats]
    /// The most recent spans, oldest first (bounded by the recorder).
    public var recent: [PerformanceSample]
    public var hitchCount: Int
    public var lastHitch: PerformanceHitch?
    public var worstHitch: PerformanceHitch?
    /// The latest frame rate, when one was reported.
    public var framesPerSecond: Double?
    public var lowestFramesPerSecond: Double?
    /// Monotonic seconds when the snapshot was taken.
    public var uptime: TimeInterval

    public init(
        spans: [PerformanceSpanStats] = [],
        recent: [PerformanceSample] = [],
        hitchCount: Int = 0,
        lastHitch: PerformanceHitch? = nil,
        worstHitch: PerformanceHitch? = nil,
        framesPerSecond: Double? = nil,
        lowestFramesPerSecond: Double? = nil,
        uptime: TimeInterval = 0
    ) {
        self.spans = spans
        self.recent = recent
        self.hitchCount = hitchCount
        self.lastHitch = lastHitch
        self.worstHitch = worstHitch
        self.framesPerSecond = framesPerSecond
        self.lowestFramesPerSecond = lowestFramesPerSecond
        self.uptime = uptime
    }

    public static let empty = PerformanceSnapshot()

    /// The slowest of the recent spans, slowest first.
    public func slowestRecent(limit: Int) -> [PerformanceSample] {
        let sorted = recent.sorted { lhs, rhs in
            if lhs.durationSeconds != rhs.durationSeconds { return lhs.durationSeconds > rhs.durationSeconds }
            return lhs.endUptime > rhs.endUptime
        }
        return Array(sorted.prefix(Swift.max(0, limit)))
    }
}

/// Where measurements go. Thread-safe: call from any actor or queue.
///
/// Record operations a user can feel (tens of milliseconds and more, a few per second at
/// most). Never record per-frame or per-gesture-tick work: the recorder takes a lock.
public protocol PerformanceRecording: Sendable {
    /// Starts a span now. Cheap: no lock, no allocation.
    func begin(_ name: PerformanceSpanName) -> PerformanceSpanToken
    /// Ends a span now and records it.
    func end(_ token: PerformanceSpanToken, count: Int?)
    /// Records a span measured elsewhere. Non-finite or negative durations are dropped.
    func record(_ sample: PerformanceSample)
    func recordHitch(_ hitch: PerformanceHitch)
    /// The frame rate over the last sampling window; non-finite or non-positive values are dropped.
    func recordFrameRate(_ framesPerSecond: Double)
    func snapshot() -> PerformanceSnapshot
    /// Forgets everything recorded so far.
    func reset()
}

extension PerformanceRecording {
    public func end(_ token: PerformanceSpanToken) {
        end(token, count: nil)
    }

    /// Measures synchronous work (also when it throws).
    ///
    /// For `async` work use `begin` and `end` around the awaits:
    /// ```swift
    /// let span = performance.begin(.roomOpen)
    /// defer { performance.end(span) }
    /// ```
    @discardableResult
    public func measure<T>(_ name: PerformanceSpanName, count: Int? = nil, _ work: () throws -> T) rethrows -> T {
        let token = begin(name)
        defer { end(token, count: count) }
        return try work()
    }
}

/// Records nothing. For previews and for tests that do not look at measurements.
public struct NoopPerformanceRecorder: PerformanceRecording {
    public init() {}

    public func begin(_ name: PerformanceSpanName) -> PerformanceSpanToken {
        PerformanceSpanToken(name: name, startUptime: 0)
    }

    public func end(_ token: PerformanceSpanToken, count: Int?) {}
    public func record(_ sample: PerformanceSample) {}
    public func recordHitch(_ hitch: PerformanceHitch) {}
    public func recordFrameRate(_ framesPerSecond: Double) {}
    public func snapshot() -> PerformanceSnapshot { .empty }
    public func reset() {}
}

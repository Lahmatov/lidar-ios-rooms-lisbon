import Foundation

/// Finds main-thread stalls from a heartbeat: the app schedules a ping on the main actor
/// every `pingInterval` and reports when each one actually ran. A ping that runs late by
/// `threshold` or more means the main thread was busy for that long. Pure: the caller
/// owns the timer and the clock (`App/Platform/Performance`).
public struct MainThreadHitchDetector: Sendable {
    public static let defaultPingInterval: TimeInterval = 0.05
    /// About six dropped frames at 60 Hz: clearly visible.
    public static let defaultThreshold: TimeInterval = 0.1
    /// A longer gap is the app being suspended, not a hitch.
    public static let maximumPlausibleStall: TimeInterval = 30

    public let pingInterval: TimeInterval
    public let threshold: TimeInterval
    private var lastPing: TimeInterval?

    public init(
        pingInterval: TimeInterval = MainThreadHitchDetector.defaultPingInterval,
        threshold: TimeInterval = MainThreadHitchDetector.defaultThreshold
    ) {
        self.pingInterval = pingInterval.isFinite ? Swift.max(0.001, pingInterval) : Self.defaultPingInterval
        self.threshold = threshold.isFinite ? Swift.max(0.001, threshold) : Self.defaultThreshold
    }

    /// Call when a ping ran, with monotonic seconds. Returns the stall since the previous
    /// ping when it reached the threshold. The first ping, a clock that went backwards and
    /// gaps longer than `maximumPlausibleStall` return `nil`.
    public mutating func ping(at uptime: TimeInterval) -> PerformanceHitch? {
        defer { lastPing = uptime }
        guard let previous = lastPing else { return nil }
        let gap = uptime - previous
        guard gap.isFinite, gap >= 0, gap <= Self.maximumPlausibleStall else { return nil }
        let late = gap - pingInterval
        guard late >= threshold else { return nil }
        return PerformanceHitch(durationSeconds: late, endUptime: uptime)
    }

    /// Forgets the previous ping. Call when the app goes to the background or the
    /// watchdog is paused, so the pause is not reported as a hitch.
    public mutating func reset() {
        lastPing = nil
    }
}

/// Turns display-link frame timestamps into a frames-per-second value once per window.
public struct FrameRateWindow: Sendable {
    public static let defaultWindowSeconds: TimeInterval = 1

    public let windowSeconds: TimeInterval
    private var windowStart: TimeInterval?
    private var frameCount = 0

    public init(windowSeconds: TimeInterval = FrameRateWindow.defaultWindowSeconds) {
        self.windowSeconds = windowSeconds.isFinite ? Swift.max(0.1, windowSeconds) : Self.defaultWindowSeconds
    }

    /// Call once per displayed frame with its timestamp (seconds). Returns the average
    /// frame rate each time a window is complete, otherwise `nil`.
    public mutating func frame(at timestamp: TimeInterval) -> Double? {
        guard let start = windowStart, timestamp >= start else {
            windowStart = timestamp
            frameCount = 0
            return nil
        }
        frameCount += 1
        let elapsed = timestamp - start
        guard elapsed >= windowSeconds else { return nil }
        let framesPerSecond = Double(frameCount) / elapsed
        windowStart = timestamp
        frameCount = 0
        return framesPerSecond
    }

    /// Starts a new window with the next frame (after a pause).
    public mutating func reset() {
        windowStart = nil
        frameCount = 0
    }
}

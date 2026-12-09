import Foundation

/// What the report says about the build and the device. All values are generic facts
/// (version numbers, a hardware model code); nothing identifies the user or their scans.
public struct PerformanceReportContext: Equatable, Sendable {
    public var appVersion: String
    public var buildNumber: String
    /// `true` for a DEBUG build (several times slower than Release for SwiftUI and SceneKit).
    public var isDebugBuild: Bool
    /// Hardware model code, e.g. "iPhone18,1".
    public var deviceModel: String
    public var systemVersion: String
    public var graphicsQuality: GraphicsQuality
    public var generatedAt: Date

    public init(
        appVersion: String,
        buildNumber: String,
        isDebugBuild: Bool,
        deviceModel: String,
        systemVersion: String,
        graphicsQuality: GraphicsQuality,
        generatedAt: Date
    ) {
        self.appVersion = appVersion
        self.buildNumber = buildNumber
        self.isDebugBuild = isDebugBuild
        self.deviceModel = deviceModel
        self.systemVersion = systemVersion
        self.graphicsQuality = graphicsQuality
        self.generatedAt = generatedAt
    }
}

/// The plain-text report behind "Copy performance report". English, fixed number format,
/// so two reports can be compared line by line. It contains span names, counts and
/// durations only: no file contents, paths, scan names or keys.
public enum PerformanceReport {
    public static let title = "ScanSpace performance report"
    public static let debugBuildWarning =
        "NOTE: Debug build. Debug builds run several times slower; judge speed with the \"ScanSpace Release\" scheme."
    /// How many of the recent slow operations the report lists.
    public static let recentLimit = 10

    public static func text(snapshot: PerformanceSnapshot, context: PerformanceReportContext) -> String {
        var lines: [String] = [title]
        let configuration = context.isDebugBuild ? "Debug" : "Release"
        lines.append(
            "App \(context.appVersion) (\(context.buildNumber)), \(configuration) build, "
                + "graphics: \(context.graphicsQuality.displayName)"
        )
        lines.append("Device \(context.deviceModel), iOS \(context.systemVersion)")
        lines.append("Generated \(timestamp(context.generatedAt)), \(whole(snapshot.uptime)) s since boot")
        if context.isDebugBuild {
            lines.append(debugBuildWarning)
        }
        lines.append("")
        lines.append(frameRateLine(snapshot))
        lines.append(hitchLine(snapshot))
        lines.append("")
        lines.append(contentsOf: spanLines(snapshot))
        lines.append("")
        lines.append(contentsOf: recentLines(snapshot))
        return lines.joined(separator: "\n")
    }

    /// `12.3` (one decimal, `.` separator, no grouping).
    public static func milliseconds(_ seconds: Double) -> String {
        String(format: "%.1f", seconds * 1_000)
    }

    // MARK: Sections

    static func frameRateLine(_ snapshot: PerformanceSnapshot) -> String {
        guard let current = snapshot.framesPerSecond else {
            return "Frame rate: not measured (turn on the performance overlay)"
        }
        let lowest = snapshot.lowestFramesPerSecond ?? current
        return "Frame rate: \(whole(current)) fps, lowest \(whole(lowest)) fps"
    }

    static func hitchLine(_ snapshot: PerformanceSnapshot) -> String {
        guard snapshot.hitchCount > 0, let worst = snapshot.worstHitch, let last = snapshot.lastHitch else {
            return "Main-thread hitches: none"
        }
        let ago = Swift.max(0, snapshot.uptime - last.endUptime)
        return "Main-thread hitches: \(snapshot.hitchCount), worst \(milliseconds(worst.durationSeconds)) ms, "
            + "last \(milliseconds(last.durationSeconds)) ms (\(whole(ago)) s ago)"
    }

    static func spanLines(_ snapshot: PerformanceSnapshot) -> [String] {
        guard !snapshot.spans.isEmpty else { return ["Operations: none recorded"] }
        var lines = ["Operations, slowest first (name: count, average / max / last ms)"]
        for stats in snapshot.spans {
            let average = milliseconds(stats.averageSeconds)
            let maximum = milliseconds(stats.maxSeconds)
            let last = milliseconds(stats.lastSeconds)
            lines.append("  \(stats.name.rawValue): \(stats.count)x, \(average) / \(maximum) / \(last)")
        }
        return lines
    }

    static func recentLines(_ snapshot: PerformanceSnapshot) -> [String] {
        let slowest = snapshot.slowestRecent(limit: recentLimit)
        guard !slowest.isEmpty else { return ["Recent operations: none"] }
        var lines = ["Slowest recent operations (ms, seconds ago, count)"]
        for sample in slowest {
            let ago = Swift.max(0, snapshot.uptime - sample.endUptime)
            var line = "  \(sample.name.rawValue): \(milliseconds(sample.durationSeconds)) ms, \(whole(ago)) s ago"
            if let count = sample.count {
                line += ", n=\(count)"
            }
            lines.append(line)
        }
        return lines
    }

    // MARK: Formatting

    private static func whole(_ value: Double) -> String {
        guard value.isFinite else { return "?" }
        // Clamped so an absurd value cannot trap the conversion.
        return String(Int(Swift.min(Swift.max(value.rounded(), -1e15), 1e15)))
    }

    private static func timestamp(_ date: Date) -> String {
        date.formatted(.iso8601)
    }
}

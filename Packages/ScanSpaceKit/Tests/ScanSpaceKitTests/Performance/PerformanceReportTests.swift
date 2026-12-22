import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("PerformanceReport")
struct PerformanceReportTests {
    private func context(isDebug: Bool = false, quality: GraphicsQuality = .fast) -> PerformanceReportContext {
        PerformanceReportContext(
            appVersion: "1.2.3",
            buildNumber: "45",
            isDebugBuild: isDebug,
            deviceModel: "iPhone18,1",
            systemVersion: "18.1",
            graphicsQuality: quality,
            generatedAt: Date(timeIntervalSince1970: 0)
        )
    }

    private func fullSnapshot() -> PerformanceSnapshot {
        let slow = perfSample(.roomOpen, seconds: 0.25, end: 490, count: 7)
        return PerformanceSnapshot(
            spans: [
                PerformanceSpanStats(
                    name: .roomOpen, count: 2, totalSeconds: 0.3, maxSeconds: 0.25,
                    lastSeconds: 0.05, slowest: [slow]
                ),
            ],
            recent: [slow, perfSample(.catalogLoad, seconds: 0.125, end: 495)],
            hitchCount: 2,
            lastHitch: PerformanceHitch(durationSeconds: 0.125, endUptime: 495),
            worstHitch: PerformanceHitch(durationSeconds: 0.25, endUptime: 400),
            framesPerSecond: 58.4,
            lowestFramesPerSecond: 31.6,
            uptime: 500
        )
    }

    @Test func fullReportHasEverySection() {
        let text = PerformanceReport.text(snapshot: fullSnapshot(), context: context(quality: .nice))
        let lines = text.components(separatedBy: "\n")

        #expect(lines.first == PerformanceReport.title)
        #expect(lines.contains("App 1.2.3 (45), Release build, graphics: Nice"))
        #expect(lines.contains("Device iPhone18,1, iOS 18.1"))
        #expect(lines.contains { $0.hasPrefix("Generated 1970-01-01") && $0.hasSuffix("500 s since boot") })
        #expect(lines.contains("Frame rate: 58 fps, lowest 32 fps"))
        #expect(lines.contains("Main-thread hitches: 2, worst 250.0 ms, last 125.0 ms (5 s ago)"))
        #expect(lines.contains("Operations, slowest first (name: count, average / max / last ms)"))
        #expect(lines.contains("  room.open: 2x, 150.0 / 250.0 / 50.0"))
        #expect(lines.contains("Slowest recent operations (ms, seconds ago, count)"))
        #expect(lines.contains("  room.open: 250.0 ms, 10 s ago, n=7"))
        #expect(lines.contains("  catalog.load: 125.0 ms, 5 s ago"))
    }

    @Test func debugWarningOnlyForDebugBuilds() {
        let debug = PerformanceReport.text(snapshot: .empty, context: context(isDebug: true))
        let release = PerformanceReport.text(snapshot: .empty, context: context(isDebug: false))
        #expect(debug.contains(PerformanceReport.debugBuildWarning))
        #expect(debug.contains("Debug build,"))
        #expect(!release.contains(PerformanceReport.debugBuildWarning))
        #expect(!release.contains("Debug"))
        #expect(PerformanceReport.debugBuildWarning.contains("ScanSpace Release"))
    }

    @Test func emptySnapshotSaysNone() {
        let text = PerformanceReport.text(snapshot: .empty, context: context())
        #expect(text.contains("Frame rate: not measured (turn on the performance overlay)"))
        #expect(text.contains("Main-thread hitches: none"))
        #expect(text.contains("Operations: none recorded"))
        #expect(text.contains("Recent operations: none"))
    }

    @Test func frameRateWithoutLowestUsesCurrent() {
        let snapshot = PerformanceSnapshot(framesPerSecond: 60)
        #expect(PerformanceReport.frameRateLine(snapshot) == "Frame rate: 60 fps, lowest 60 fps")
    }

    @Test func millisecondsUseOneDecimalAndADot() {
        #expect(PerformanceReport.milliseconds(0.0123456) == "12.3")
        #expect(PerformanceReport.milliseconds(1.5) == "1500.0")
        #expect(PerformanceReport.milliseconds(0) == "0.0")
    }

    @Test func nonFiniteUptimeDoesNotTrap() {
        let snapshot = PerformanceSnapshot(
            recent: [perfSample(.roomOpen, seconds: 0.25, end: 1)], uptime: .infinity
        )
        let text = PerformanceReport.text(snapshot: snapshot, context: context())
        #expect(text.contains("? s since boot"))
        let huge = PerformanceSnapshot(uptime: 1e300)
        #expect(!PerformanceReport.text(snapshot: huge, context: context()).isEmpty)
    }

    @Test func listsAtMostRecentLimitSlowestOperations() {
        let recent = (0..<15).map { perfSample("op", seconds: Double($0) / 16, end: Double($0)) }
        let lines = PerformanceReport.recentLines(PerformanceSnapshot(recent: recent, uptime: 100))
        #expect(lines.count == 1 + PerformanceReport.recentLimit)
        #expect(lines[1].hasPrefix("  op: 875.0 ms"))
    }

    @Test func reportNeverContainsPathsOrKeysFromSpanNames() {
        let clock = PerfTestClock()
        let monitor = PerformanceMonitor(uptime: clock.uptime)
        let hostile: [String] = [
            "/Users/alice/Documents/Scans/Kitchen Remodel/model.usdz",
            "sk-ant-api03-SECRETSECRETSECRET",
            "My Living Room 2024",
            "C:\\Users\\bob\\key.txt",
        ]
        for raw in hostile {
            let token = monitor.begin(PerformanceSpanName(rawValue: raw))
            clock.advance(0.125)
            monitor.end(token, count: 1)
        }
        let text = PerformanceReport.text(snapshot: monitor.snapshot(), context: context())

        #expect(!text.contains("sk-ant"))
        #expect(!text.contains("SECRET"))
        #expect(!text.contains("\\"))
        #expect(!text.contains("/Users"))
        #expect(!text.contains("Scans/"))
        // Names sit right after two spaces of indentation and end at the colon.
        let nameLines = text.components(separatedBy: "\n").filter { $0.hasPrefix("  ") }
        #expect(!nameLines.isEmpty)
        for line in nameLines {
            let name = line.dropFirst(2).prefix { $0 != ":" }
            #expect(!name.contains(" "), "name with a space: \(name)")
            #expect(!name.contains("/"), "name with a slash: \(name)")
        }
    }
}

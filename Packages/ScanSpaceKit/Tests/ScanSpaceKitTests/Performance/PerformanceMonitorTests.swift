import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("PerformanceMonitor")
struct PerformanceMonitorTests {
    private func makeMonitor(
        slowestPerName: Int = 5, recentLimit: Int = 40
    ) -> (PerformanceMonitor, PerfTestClock) {
        let clock = PerfTestClock()
        let monitor = PerformanceMonitor(
            slowestPerName: slowestPerName, recentLimit: recentLimit, uptime: clock.uptime
        )
        return (monitor, clock)
    }

    @Test func beginEndRecordsDurationAndCount() {
        let (monitor, clock) = makeMonitor()
        let token = monitor.begin(.roomOpen)
        clock.advance(0.25)
        monitor.end(token, count: 3)

        let snapshot = monitor.snapshot()
        #expect(snapshot.spans.count == 1)
        let stats = snapshot.spans.first
        #expect(stats?.name == .roomOpen)
        #expect(stats?.count == 1)
        #expect(stats?.totalSeconds == 0.25)
        #expect(stats?.maxSeconds == 0.25)
        #expect(stats?.lastSeconds == 0.25)
        #expect(snapshot.recent.first?.count == 3)
        #expect(snapshot.recent.first?.milliseconds == 250)
        #expect(snapshot.recent.first?.endUptime == 1_000.25)
    }

    @Test func endWithoutCountUsesTheConvenienceOverload() {
        let (monitor, clock) = makeMonitor()
        let token = monitor.begin(.scanListLoad)
        clock.advance(0.5)
        monitor.end(token)
        #expect(monitor.snapshot().recent.first?.count == nil)
        #expect(monitor.snapshot().spans.first?.averageSeconds == 0.5)
    }

    @Test func tokenFromTheFutureGivesZeroDuration() {
        let (monitor, _) = makeMonitor()
        monitor.end(PerformanceSpanToken(name: .roomOpen, startUptime: 5_000), count: nil)
        #expect(monitor.snapshot().spans.first?.maxSeconds == 0)
    }

    @Test func measureReturnsTheResultAndRecordsTheSpan() {
        let (monitor, clock) = makeMonitor()
        let value = monitor.measure(.catalogFilter, count: 7) { () -> Int in
            clock.advance(0.125)
            return 42
        }
        #expect(value == 42)
        let sample = monitor.snapshot().recent.first
        #expect(sample?.name == .catalogFilter)
        #expect(sample?.durationSeconds == 0.125)
        #expect(sample?.count == 7)
    }

    @Test func measureRecordsAlsoWhenTheClosureThrows() {
        let (monitor, clock) = makeMonitor()
        #expect(throws: PerfTestError.self) {
            _ = try monitor.measure(.layoutSave) { () throws -> Int in
                clock.advance(0.5)
                throw PerfTestError()
            }
        }
        let stats = monitor.snapshot().spans.first
        #expect(stats?.name == .layoutSave)
        #expect(stats?.count == 1)
        #expect(stats?.lastSeconds == 0.5)
    }

    @Test func keepsTheSlowestSamplesPerNameSlowestFirst() {
        let (monitor, _) = makeMonitor(slowestPerName: 3)
        for (index, seconds) in [0.125, 0.5, 0.25, 0.375, 0.0625].enumerated() {
            monitor.record(perfSample(.modelLoad, seconds: seconds, end: Double(index)))
        }
        let stats = monitor.snapshot().spans.first
        #expect(stats?.slowest.map(\.durationSeconds) == [0.5, 0.375, 0.25])
        #expect(stats?.count == 5)
        #expect(stats?.maxSeconds == 0.5)
        #expect(stats?.lastSeconds == 0.0625)
    }

    @Test func earlierSampleWinsATieForTheLastSlot() {
        let (monitor, _) = makeMonitor(slowestPerName: 2)
        monitor.record(perfSample(.modelLoad, seconds: 0.5, end: 1))
        monitor.record(perfSample(.modelLoad, seconds: 0.25, end: 2))
        monitor.record(perfSample(.modelLoad, seconds: 0.25, end: 3))
        let slowest = monitor.snapshot().spans.first?.slowest
        #expect(slowest?.map(\.endUptime) == [1, 2])

        let equal = PerformanceMonitor.inserting(
            perfSample(.modelLoad, seconds: 0.5, end: 9),
            into: [perfSample(.modelLoad, seconds: 0.5, end: 1)],
            limit: 5
        )
        #expect(equal.map(\.endUptime) == [1, 9])
    }

    @Test func slowestPerNameAndRecentLimitAreAtLeastOne() {
        let (monitor, _) = makeMonitor(slowestPerName: 0, recentLimit: -4)
        monitor.record(perfSample(.modelLoad, seconds: 0.25, end: 1))
        monitor.record(perfSample(.modelLoad, seconds: 0.5, end: 2))
        let snapshot = monitor.snapshot()
        #expect(snapshot.recent.count == 1)
        #expect(snapshot.spans.first?.slowest.count == 1)
    }

    @Test func recentListIsTrimmedOldestFirst() {
        let (monitor, _) = makeMonitor(recentLimit: 3)
        for index in 0..<5 {
            monitor.record(perfSample(.scanListLoad, seconds: 0.25, end: Double(index), count: index))
        }
        let snapshot = monitor.snapshot()
        #expect(snapshot.recent.map(\.count) == [2, 3, 4])
        // The per-name totals are not trimmed.
        #expect(snapshot.spans.first?.count == 5)
    }

    @Test func capsTheNumberOfTrackedNames() {
        let (monitor, _) = makeMonitor()
        for index in 0..<PerformanceMonitor.maximumNames {
            monitor.record(perfSample(PerformanceSpanName(rawValue: "name\(index)"), seconds: 0.25))
        }
        let extra = PerformanceSpanName(rawValue: "extra")
        monitor.record(perfSample(extra, seconds: 0.25))
        monitor.record(perfSample(PerformanceSpanName(rawValue: "name0"), seconds: 0.5))

        let snapshot = monitor.snapshot()
        #expect(snapshot.spans.count == PerformanceMonitor.maximumNames)
        #expect(!snapshot.spans.contains { $0.name == extra })
        #expect(snapshot.recent.contains { $0.name == extra })
        let first = snapshot.spans.first { $0.name.rawValue == "name0" }
        #expect(first?.count == 2)
    }

    @Test func dropsNonFiniteAndNegativeSamples() {
        let (monitor, _) = makeMonitor()
        monitor.record(perfSample(.roomOpen, seconds: .nan))
        monitor.record(perfSample(.roomOpen, seconds: .infinity))
        monitor.record(perfSample(.roomOpen, seconds: -0.5))
        #expect(monitor.snapshot().spans.isEmpty)
        #expect(monitor.snapshot().recent.isEmpty)

        monitor.record(perfSample(.roomOpen, seconds: 0))
        #expect(monitor.snapshot().spans.first?.count == 1)
    }

    @Test func tracksHitchCountLastAndWorst() {
        let (monitor, _) = makeMonitor()
        monitor.recordHitch(PerformanceHitch(durationSeconds: 0.25, endUptime: 1))
        monitor.recordHitch(PerformanceHitch(durationSeconds: 0.5, endUptime: 2))
        monitor.recordHitch(PerformanceHitch(durationSeconds: 0.5, endUptime: 3))
        monitor.recordHitch(PerformanceHitch(durationSeconds: 0.125, endUptime: 4))
        monitor.recordHitch(PerformanceHitch(durationSeconds: .nan, endUptime: 5))
        monitor.recordHitch(PerformanceHitch(durationSeconds: 0, endUptime: 6))
        monitor.recordHitch(PerformanceHitch(durationSeconds: -1, endUptime: 7))

        let snapshot = monitor.snapshot()
        #expect(snapshot.hitchCount == 4)
        #expect(snapshot.lastHitch?.endUptime == 4)
        #expect(snapshot.worstHitch?.durationSeconds == 0.5)
        // An equal hitch does not replace the earlier worst one.
        #expect(snapshot.worstHitch?.endUptime == 2)
        #expect(snapshot.lastHitch?.milliseconds == 125)
    }

    @Test func tracksLatestAndLowestFrameRate() {
        let (monitor, _) = makeMonitor()
        #expect(monitor.snapshot().framesPerSecond == nil)
        monitor.recordFrameRate(60)
        monitor.recordFrameRate(30)
        monitor.recordFrameRate(45)
        monitor.recordFrameRate(.nan)
        monitor.recordFrameRate(0)
        monitor.recordFrameRate(-10)
        monitor.recordFrameRate(.infinity)

        let snapshot = monitor.snapshot()
        #expect(snapshot.framesPerSecond == 45)
        #expect(snapshot.lowestFramesPerSecond == 30)
    }

    @Test func snapshotOrdersByMaximumThenName() {
        let (monitor, clock) = makeMonitor()
        monitor.record(perfSample("alpha", seconds: 0.125))
        monitor.record(perfSample("gamma", seconds: 0.5))
        monitor.record(perfSample("beta", seconds: 0.5))
        clock.advance(10)

        let snapshot = monitor.snapshot()
        #expect(snapshot.spans.map(\.name.rawValue) == ["beta", "gamma", "alpha"])
        #expect(snapshot.uptime == 1_010)
    }

    @Test func sinkReceivesEverySampleOnceAndNotDroppedOnes() {
        let (monitor, _) = makeMonitor()
        let log = PerfSinkLog()
        monitor.setSampleSink(log.sink)
        monitor.record(perfSample(.roomOpen, seconds: 0.25, end: 1))
        monitor.record(perfSample(.roomOpen, seconds: .nan, end: 2))
        monitor.record(perfSample(.modelLoad, seconds: 0.5, end: 3))
        #expect(log.samples.map(\.endUptime) == [1, 3])

        monitor.setSampleSink(nil)
        monitor.record(perfSample(.roomOpen, seconds: 0.25, end: 4))
        #expect(log.samples.count == 2)
    }

    @Test func resetForgetsEverythingButKeepsTheSink() {
        let (monitor, _) = makeMonitor()
        let log = PerfSinkLog()
        monitor.setSampleSink(log.sink)
        monitor.record(perfSample(.roomOpen, seconds: 0.25))
        monitor.recordHitch(PerformanceHitch(durationSeconds: 0.5, endUptime: 1))
        monitor.recordFrameRate(30)

        monitor.reset()
        let cleared = monitor.snapshot()
        #expect(cleared.spans.isEmpty)
        #expect(cleared.recent.isEmpty)
        #expect(cleared.hitchCount == 0)
        #expect(cleared.lastHitch == nil)
        #expect(cleared.framesPerSecond == nil)
        #expect(cleared.lowestFramesPerSecond == nil)

        monitor.record(perfSample(.roomOpen, seconds: 0.25))
        #expect(log.samples.count == 2)
    }

    @Test func concurrentRecordsKeepEveryCount() async {
        let (monitor, _) = makeMonitor()
        let tasks = 40
        let perTask = 25
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<tasks {
                group.addTask {
                    for _ in 0..<perTask {
                        monitor.record(perfSample(.scene3DUpdate, seconds: 0.25))
                    }
                }
            }
        }
        let stats = monitor.snapshot().spans.first
        #expect(stats?.count == tasks * perTask)
        #expect(stats?.totalSeconds == Double(tasks * perTask) * 0.25)
        #expect(monitor.snapshot().recent.count == PerformanceMonitor.defaultRecentLimit)
    }

    @Test func currentUptimeUsesTheInjectedClock() {
        let (monitor, clock) = makeMonitor()
        clock.advance(2)
        #expect(monitor.currentUptime() == 1_002)
    }

    @Test func slowestRecentOrdersByDurationThenNewest() {
        let snapshot = PerformanceSnapshot(
            recent: [
                perfSample("a", seconds: 0.25, end: 1),
                perfSample("b", seconds: 0.5, end: 2),
                perfSample("c", seconds: 0.25, end: 3),
            ]
        )
        #expect(snapshot.slowestRecent(limit: 2).map(\.name.rawValue) == ["b", "c"])
        #expect(snapshot.slowestRecent(limit: 0).isEmpty)
        #expect(snapshot.slowestRecent(limit: -3).isEmpty)
        #expect(snapshot.slowestRecent(limit: 10).count == 3)
    }

    @Test func noopRecorderRecordsNothing() {
        let recorder = NoopPerformanceRecorder()
        let token = recorder.begin(.roomOpen)
        recorder.end(token)
        recorder.record(perfSample(.roomOpen, seconds: 1))
        recorder.recordHitch(PerformanceHitch(durationSeconds: 1, endUptime: 1))
        recorder.recordFrameRate(30)
        let result = recorder.measure(.roomOpen) { 5 }
        #expect(result == 5)
        #expect(recorder.snapshot() == .empty)
        recorder.reset()
    }
}

import Foundation
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// The app-side probe with its own monitor (never the shared one the host app writes to).
@MainActor
@Suite("PerformanceProbe")
struct PerformanceProbeTests {
    private func probeTestsMake(evictions: ProbeTestsEvictionCounter = ProbeTestsEvictionCounter())
        -> (PerformanceProbe, any PerformanceRecording) {
        let monitor = PerformanceMonitor()
        let probe = PerformanceProbe(monitor: monitor, evictCaches: { evictions.count += 1 })
        return (probe, monitor)
    }

    // MARK: Launch

    @Test("the first frame records one launch span, however often it is marked")
    func firstFrameOnce() {
        let (probe, recorder) = probeTestsMake()
        probe.markFirstFrame()
        probe.markFirstFrame()
        let launches = recorder.snapshot().spans.filter { $0.name == .appLaunch }
        #expect(launches.count == 1)
        #expect(launches.first?.count == 1)
    }

    @Test("the launch duration comes from the process start when it is plausible")
    func launchDurationFromProcessStart() {
        let now = Date(timeIntervalSince1970: 1_000)
        let duration = PerformanceProbe.launchDuration(
            processStart: now.addingTimeInterval(-1.5), now: now, fallbackSeconds: 0.2
        )
        #expect(abs(duration - 1.5) < 1e-9)
    }

    @Test("a prewarmed, missing or future process start falls back", arguments: [
        Optional<TimeInterval>.none, -3_600, 5,
    ])
    func launchDurationFallback(offset: TimeInterval?) {
        let now = Date(timeIntervalSince1970: 10_000)
        let start = offset.map { now.addingTimeInterval($0) }
        let duration = PerformanceProbe.launchDuration(processStart: start, now: now, fallbackSeconds: 0.3)
        #expect(duration == 0.3)
    }

    // MARK: Lifecycle

    @Test("start is idempotent and a memory warning empties the caches once")
    func memoryWarningEvicts() {
        let evictions = ProbeTestsEvictionCounter()
        let (probe, _) = probeTestsMake(evictions: evictions)
        probe.start()
        probe.start()
        NotificationCenter.default.post(name: PerformanceProbe.memoryWarningNotification, object: nil)
        #expect(evictions.count == 1)
        probe.stop()
        NotificationCenter.default.post(name: PerformanceProbe.memoryWarningNotification, object: nil)
        #expect(evictions.count == 1)
    }

    @Test("frame-rate sampling and the scene state can be toggled freely")
    func togglesAreSafe() {
        let (probe, _) = probeTestsMake()
        probe.isFrameRateSamplingEnabled = true
        #expect(probe.isDisplayLinkRunning)
        probe.setSceneActive(false)
        #expect(!probe.isDisplayLinkRunning, "No display link while in the background")
        probe.setSceneActive(true)
        #expect(probe.isDisplayLinkRunning)
        probe.isFrameRateSamplingEnabled = false
        #expect(!probe.isDisplayLinkRunning)
        probe.stop()
    }

    // MARK: Report context

    @Test("the report context names the build and the hardware model, nothing personal")
    func reportContext() {
        let (probe, _) = probeTestsMake()
        let context = probe.reportContext(graphicsQuality: .nice)
        #expect(context.graphicsQuality == .nice)
        #expect(!context.appVersion.isEmpty)
        #expect(!context.buildNumber.isEmpty)
        #expect(!context.deviceModel.isEmpty)
        #expect(!context.systemVersion.isEmpty)
        #if DEBUG
        #expect(context.isDebugBuild)
        #else
        #expect(!context.isDebugBuild)
        #endif
    }

    @Test("the hardware model code is a short machine identifier")
    func deviceModelCode() {
        let code = PerformanceProbe.deviceModelCode()
        #expect(!code.isEmpty)
        #expect(code.count <= 64)
        #expect(!code.contains("\0"))
    }
}

/// Counts cache evictions. Main actor only.
@MainActor
final class ProbeTestsEvictionCounter {
    var count = 0
}

import Darwin
import Foundation
import os
import QuartzCore
import UIKit
import ScanSpaceKit

/// The app-side sensors of the performance monitor (docs/adr/0003, decision 1):
///
/// - a main-actor heartbeat that feeds `MainThreadHitchDetector` and records hitches;
/// - a memory-warning observer that empties the thumbnail and SceneKit caches;
/// - an `os_signpost` event per recorded span (for Instruments, when a developer has the
///   device);
/// - a `CADisplayLink` feeding `FrameRateWindow`, only while `isFrameRateSamplingEnabled`
///   (the overlay is visible) and the scene is active;
/// - the launch duration (`.appLaunch`, once) and the device facts of the report.
///
/// Nothing here records per frame: the display link only counts frames and reports once
/// per window; the heartbeat records only actual hitches.
@MainActor
final class PerformanceProbe {
    static let shared = PerformanceProbe()

    static let memoryWarningNotification = UIApplication.didReceiveMemoryWarningNotification
    /// A process start further back than this is a prewarmed launch (iOS starts apps
    /// ahead of the user's tap): the time `shared` was first touched is used instead.
    nonisolated static let maximumPlausibleLaunchSeconds: TimeInterval = 30

    private let monitor: PerformanceMonitor
    private let evictCaches: @MainActor () -> Void
    /// The monitor's clock when this probe was created (for `shared`: early in launch).
    private let createdUptime: TimeInterval
    private var hitchDetector = MainThreadHitchDetector()
    private var frameWindow = FrameRateWindow()
    private var heartbeat: Task<Void, Never>?
    private var memoryObserver: (any NSObjectProtocol)?
    private var displayLink: CADisplayLink?
    private var isStarted = false
    private var isSceneActive = true
    private var hasMarkedFirstFrame = false

    /// Samples the frame rate while `true` (the performance overlay is on screen).
    var isFrameRateSamplingEnabled = false {
        didSet {
            guard isFrameRateSamplingEnabled != oldValue else { return }
            updateDisplayLink()
        }
    }

    /// `true` while the display link exists (tests).
    var isDisplayLinkRunning: Bool { displayLink != nil }

    /// - Parameters:
    ///   - monitor: where measurements go (tests pass their own).
    ///   - evictCaches: what a memory warning empties.
    init(
        monitor: PerformanceMonitor = .shared,
        evictCaches: @escaping @MainActor () -> Void = PerformanceProbe.evictSharedCaches
    ) {
        self.monitor = monitor
        self.evictCaches = evictCaches
        createdUptime = monitor.currentUptime()
    }

    // MARK: Lifecycle

    /// Starts the hitch watchdog, the memory-warning eviction and the signpost sink.
    /// Idempotent: later calls do nothing.
    func start() {
        guard !isStarted else { return }
        isStarted = true
        installSignpostSink()
        memoryObserver = NotificationCenter.default.addObserver(
            forName: Self.memoryWarningNotification, object: nil, queue: nil
        ) { [weak self] _ in
            // A strong constant: a nested concurrent closure must not read the weak
            // capture, which is a variable (an error in the Swift 6 language mode).
            guard let self else { return }
            // UIKit posts it on the main thread; hop there otherwise.
            if Thread.isMainThread {
                MainActor.assumeIsolated { self.handleMemoryWarning() }
            } else {
                Task { @MainActor in self.handleMemoryWarning() }
            }
        }
        updateHeartbeat()
    }

    /// Undoes `start()` and stops frame sampling (tests; the app never stops the probe).
    func stop() {
        isStarted = false
        if let memoryObserver { NotificationCenter.default.removeObserver(memoryObserver) }
        memoryObserver = nil
        monitor.setSampleSink(nil)
        isFrameRateSamplingEnabled = false
        updateHeartbeat()
    }

    /// Pauses the heartbeat and the display link in the background and forgets their
    /// state, so the pause is not reported as a hitch or a low frame rate.
    func setSceneActive(_ isActive: Bool) {
        guard isActive != isSceneActive else { return }
        isSceneActive = isActive
        hitchDetector.reset()
        frameWindow.reset()
        updateHeartbeat()
        updateDisplayLink()
    }

    /// Records `.appLaunch` once: from the process start (or, for a prewarmed launch,
    /// from when the probe was created) to now. Call when the first screen appeared.
    func markFirstFrame() {
        guard !hasMarkedFirstFrame else { return }
        hasMarkedFirstFrame = true
        let now = monitor.currentUptime()
        let duration = Self.launchDuration(
            processStart: Self.processStartDate(), now: Date(), fallbackSeconds: Swift.max(0, now - createdUptime)
        )
        monitor.record(PerformanceSample(name: .appLaunch, durationSeconds: duration, endUptime: now, count: 1))
    }

    /// Version, build, build kind, hardware model code and system version. No device
    /// name, no identifiers.
    ///
    /// - Parameter itemCounts: how much the app worked with (`itemCounts(snapshot:objectScans:roomScans:)`);
    ///   the default leaves the report's "Items" line out.
    func reportContext(
        graphicsQuality: GraphicsQuality, itemCounts: PerformanceItemCounts = .unknown
    ) -> PerformanceReportContext {
        let info = Bundle.main.infoDictionary ?? [:]
        #if DEBUG
        let isDebugBuild = true
        #else
        let isDebugBuild = false
        #endif
        return PerformanceReportContext(
            appVersion: (info["CFBundleShortVersionString"] as? String) ?? "unknown",
            buildNumber: (info["CFBundleVersion"] as? String) ?? "unknown",
            isDebugBuild: isDebugBuild,
            deviceModel: Self.deviceModelCode(),
            systemVersion: UIDevice.current.systemVersion,
            graphicsQuality: graphicsQuality,
            generatedAt: Date(),
            itemCounts: itemCounts
        )
    }

    /// The counts of the report, from memory only: the catalog size and the placed items of
    /// the largest layout come from the counts the measured operations recorded
    /// (`.catalogLoad`, `.layoutLoad`), the scan counts from the lists the app already holds
    /// (`nil` when a list was never loaded). Nothing is read from disk and nothing blocks.
    nonisolated static func itemCounts(
        snapshot: PerformanceSnapshot, objectScans: Int?, roomScans: Int?
    ) -> PerformanceItemCounts {
        PerformanceItemCounts(
            objectScans: objectScans,
            roomScans: roomScans,
            catalogItems: PerformanceItemCounts.largestCount(of: .catalogLoad, in: snapshot),
            placedItems: PerformanceItemCounts.largestCount(of: .layoutLoad, in: snapshot)
        )
    }

    // MARK: Pure helpers

    /// The launch duration: `now - processStart` when that is plausible (0 to
    /// `maximumPlausibleLaunchSeconds`), otherwise `fallbackSeconds`.
    nonisolated static func launchDuration(processStart: Date?, now: Date, fallbackSeconds: TimeInterval) -> TimeInterval {
        guard let processStart else { return fallbackSeconds }
        let seconds = now.timeIntervalSince(processStart)
        guard seconds.isFinite, seconds >= 0, seconds <= maximumPlausibleLaunchSeconds else { return fallbackSeconds }
        return seconds
    }

    /// The hardware model code, e.g. "iPhone18,1" (`utsname.machine`); in the Simulator
    /// the simulated model.
    nonisolated static func deviceModelCode() -> String {
        #if targetEnvironment(simulator)
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"], !simulated.isEmpty {
            return simulated + " (Simulator)"
        }
        #endif
        var system = utsname()
        guard uname(&system) == 0 else { return "unknown" }
        let machine = withUnsafeBytes(of: &system.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return machine.isEmpty ? "unknown" : machine
    }

    /// When the kernel started this process (`sysctl` `KERN_PROC_PID`), or `nil`.
    // NOTE: C's `p_starttime` is a macro for `p_un.__p_starttime`, which is how Swift
    // sees the field. It is readable for the own process on iOS as far as known; if a
    // future SDK hides it, the fallback (the time the probe was created) still gives a
    // lower bound of the launch time.
    nonisolated static func processStartDate() -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        let result = name.withUnsafeMutableBufferPointer { buffer in
            sysctl(buffer.baseAddress, u_int(buffer.count), &info, &size, nil, 0)
        }
        guard result == 0, size > 0 else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        guard start.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
    }

    /// Empties every cache that only saves work: thumbnails in memory, built procedural
    /// models, loaded catalog models and the shared SceneKit geometry and materials.
    static func evictSharedCaches() {
        ThumbnailPipeline.shared.removeAllFromMemory()
        ParametricNodeCache.shared.removeAll()
        FurnitureModelNodeCache.shared.removeAll()
        SceneKitResourceRegistry.shared.removeAll()
    }

    // MARK: Heartbeat

    private func updateHeartbeat() {
        let shouldRun = isStarted && isSceneActive
        if shouldRun, heartbeat == nil {
            hitchDetector.reset()
            heartbeat = Task { [weak self] in
                let interval = Duration.seconds(MainThreadHitchDetector.defaultPingInterval)
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(for: interval)
                    } catch {
                        return
                    }
                    guard let self else { return }
                    self.ping()
                }
            }
        } else if !shouldRun, let running = heartbeat {
            running.cancel()
            heartbeat = nil
        }
    }

    private func ping() {
        if let hitch = hitchDetector.ping(at: monitor.currentUptime()) {
            monitor.recordHitch(hitch)
        }
    }

    private func handleMemoryWarning() {
        evictCaches()
    }

    // MARK: Frame rate

    private func updateDisplayLink() {
        let shouldRun = isFrameRateSamplingEnabled && isSceneActive
        if shouldRun, displayLink == nil {
            frameWindow.reset()
            let target = FrameTickTarget { [weak self] timestamp in self?.frame(at: timestamp) }
            let link = CADisplayLink(target: target, selector: #selector(FrameTickTarget.tick(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        } else if !shouldRun, let link = displayLink {
            link.invalidate()
            displayLink = nil
            frameWindow.reset()
        }
    }

    private func frame(at timestamp: CFTimeInterval) {
        if let framesPerSecond = frameWindow.frame(at: timestamp) {
            monitor.recordFrameRate(framesPerSecond)
        }
    }

    // MARK: Signposts

    private func installSignpostSink() {
        let emitter = SignpostEmitter(subsystem: Bundle.main.bundleIdentifier ?? "ScanSpace")
        monitor.setSampleSink { sample in
            emitter.emit(sample)
        }
    }
}

/// The display link's target: `CADisplayLink` retains its target, and this one holds the
/// probe weakly through the closure, so nothing leaks after `invalidate()`.
private final class FrameTickTarget: NSObject {
    private let onFrame: @MainActor (CFTimeInterval) -> Void

    init(onFrame: @escaping @MainActor (CFTimeInterval) -> Void) {
        self.onFrame = onFrame
    }

    /// Called on the main run loop for every displayed frame.
    @MainActor @objc func tick(_ link: CADisplayLink) {
        onFrame(link.timestamp)
    }
}

/// Emits one signpost event per recorded span (name and milliseconds; the name is a
/// sanitised code constant, so it is logged as public).
// NOTE: `OSSignposter.emitEvent(_:id:_:)` with an interpolated message is the iOS 15+
// API as far as known; the sink runs on whatever thread recorded the span, and
// `OSSignposter` is documented as thread-safe (hence `@unchecked Sendable`). Verify the
// events in Instruments > os_signpost on device.
private struct SignpostEmitter: @unchecked Sendable {
    private let signposter: OSSignposter

    init(subsystem: String) {
        signposter = OSSignposter(subsystem: subsystem, category: "Performance")
    }

    func emit(_ sample: PerformanceSample) {
        let name = sample.name.rawValue
        let milliseconds = sample.milliseconds
        signposter.emitEvent("span", "\(name, privacy: .public) \(milliseconds, format: .fixed(precision: 1)) ms")
    }
}

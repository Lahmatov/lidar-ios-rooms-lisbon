import Foundation
import Synchronization
@testable import ScanSpaceKit

/// `FloorPlanStoring` whose first load blocks until `releaseFirstLoad()` is called, and
/// whose later loads return at once. Lets a test make an older load finish after a newer one.
///
/// `loadFloorPlan` is synchronous and runs on a GCD thread inside `BlockingWork.run`, so a
/// bounded semaphore wait there is fine. Test code on the cooperative pool must never wait
/// on it: use `waitUntilFirstLoadStarted()`, which only yields.
///
/// Nothing here fails silently: a test must check the result of
/// `waitUntilFirstLoadStarted()` and `firstLoadTimedOut`.
final class RoomGatedFloorPlanStore: FloorPlanStoring {
    private struct State {
        var loadCount = 0
        var firstLoadTimedOut = false
    }

    /// How long the first load waits for `releaseFirstLoad()` before it gives up.
    private static let gateTimeoutSeconds = 10
    /// How long `waitUntilFirstLoadStarted()` polls.
    private static let startTimeout: Duration = .seconds(10)
    private static let pollInterval: Duration = .milliseconds(2)

    private let state = Mutex(State())
    private let gate = DispatchSemaphore(value: 0)
    private let firstPlan: FloorPlan
    private let laterPlan: FloorPlan

    init(firstPlan: FloorPlan, laterPlan: FloorPlan) {
        self.firstPlan = firstPlan
        self.laterPlan = laterPlan
    }

    var loadCount: Int { state.withLock { $0.loadCount } }

    /// `true` when the first load gave up waiting, so it was not held back by the gate.
    var firstLoadTimedOut: Bool { state.withLock { $0.firstLoadTimedOut } }

    func releaseFirstLoad() {
        gate.signal()
    }

    /// Suspends (without blocking a thread) until the first load has been entered.
    /// - Returns: `false` when no load started in time.
    func waitUntilFirstLoadStarted() async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + Self.startTimeout
        while loadCount == 0 {
            guard clock.now < deadline else { return false }
            try? await Task.sleep(for: Self.pollInterval)
        }
        return true
    }

    func loadFloorPlan(inScanFolder folder: URL) throws -> FloorPlan {
        let index = state.withLock { state in
            let index = state.loadCount
            state.loadCount += 1
            return index
        }
        guard index == 0 else { return laterPlan }
        // The deadline is computed per call: a stored one would already have passed for a
        // load that starts later in the same test process.
        if gate.wait(timeout: .now() + .seconds(Self.gateTimeoutSeconds)) == .timedOut {
            state.withLock { $0.firstLoadTimedOut = true }
        }
        return firstPlan
    }

    func saveFloorPlan(_ plan: FloorPlan, inScanFolder folder: URL) throws {}
}

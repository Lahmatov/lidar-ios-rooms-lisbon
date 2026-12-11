import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// A sleep the test ends by hand: every sleeper waits until `release()`; sleeps that start
/// after it return at once. Same idea as `UndoSleepGate`, kept separate for the debouncer.
final class PerfSleepGate: Sendable {
    private struct State {
        var released = false
        var sleepers: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    var sleep: Debouncer.Sleep {
        { [self] _ in await self.wait() }
    }

    func release() {
        let waiting = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.released = true
            let sleepers = state.sleepers
            state.sleepers.removeAll()
            return sleepers
        }
        waiting.forEach { $0.resume() }
    }

    private func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumeNow = state.withLock { state -> Bool in
                if state.released { return true }
                state.sleepers.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }
}

/// Collects what scheduled actions did.
@MainActor
final class PerfCallLog {
    var calls: [Int] = []
}

@MainActor
@Suite("Debouncer")
struct DebouncerTests {
    @Test func onlyTheLastActionOfABurstRuns() async {
        let gate = PerfSleepGate()
        let debouncer = Debouncer(delay: .milliseconds(250), sleep: gate.sleep)
        let log = PerfCallLog()

        debouncer.schedule { log.calls.append(1) }
        debouncer.schedule { log.calls.append(2) }
        debouncer.schedule { log.calls.append(3) }
        #expect(log.calls.isEmpty)
        #expect(debouncer.hasPending)

        gate.release()
        await debouncer.waitForTimer()
        #expect(log.calls == [3])
        #expect(!debouncer.hasPending)
    }

    @Test func zeroDelayRunsAtOnce() {
        let gate = PerfSleepGate()
        let debouncer = Debouncer(delay: .zero, sleep: gate.sleep)
        let log = PerfCallLog()

        debouncer.schedule { log.calls.append(1) }
        debouncer.schedule { log.calls.append(2) }
        #expect(log.calls == [1, 2])
        #expect(!debouncer.hasPending)
    }

    @Test func negativeDelayCountsAsZero() {
        let debouncer = Debouncer(delay: .seconds(-1), sleep: PerfSleepGate().sleep)
        let log = PerfCallLog()
        debouncer.schedule { log.calls.append(1) }
        #expect(debouncer.delay == .zero)
        #expect(log.calls == [1])
    }

    @Test func flushRunsThePendingActionAtOnceAndTheTimerDoesNothing() async {
        let gate = PerfSleepGate()
        let debouncer = Debouncer(delay: .milliseconds(250), sleep: gate.sleep)
        let log = PerfCallLog()

        debouncer.schedule { log.calls.append(1) }
        debouncer.flush()
        #expect(log.calls == [1])
        #expect(!debouncer.hasPending)

        // The cancelled timer wakes up later and must not run anything again.
        gate.release()
        debouncer.schedule { log.calls.append(2) }
        await debouncer.waitForTimer()
        #expect(log.calls == [1, 2])
    }

    @Test func flushWithNothingPendingDoesNothing() {
        let debouncer = Debouncer(delay: .milliseconds(250), sleep: PerfSleepGate().sleep)
        debouncer.flush()
        #expect(!debouncer.hasPending)
    }

    @Test func cancelDropsThePendingAction() async {
        let gate = PerfSleepGate()
        let debouncer = Debouncer(delay: .milliseconds(250), sleep: gate.sleep)
        let log = PerfCallLog()

        debouncer.schedule { log.calls.append(1) }
        debouncer.cancel()
        #expect(!debouncer.hasPending)

        gate.release()
        debouncer.schedule { log.calls.append(2) }
        await debouncer.waitForTimer()
        #expect(log.calls == [2])
    }

    @Test func hasPendingIsTrueOnlyWhileAnActionWaits() async {
        let gate = PerfSleepGate()
        let debouncer = Debouncer(delay: .milliseconds(250), sleep: gate.sleep)
        #expect(!debouncer.hasPending)
        debouncer.schedule {}
        #expect(debouncer.hasPending)
        gate.release()
        await debouncer.waitForTimer()
        #expect(!debouncer.hasPending)
    }

    @Test func anActionCanScheduleTheNextOne() async {
        let gate = PerfSleepGate()
        let debouncer = Debouncer(delay: .milliseconds(10), sleep: gate.sleep)
        let log = PerfCallLog()
        debouncer.schedule {
            log.calls.append(1)
            debouncer.schedule { log.calls.append(2) }
        }
        gate.release()
        await debouncer.waitForTimer()
        // The first timer ended; wait for the one the action started.
        await debouncer.waitForTimer()
        #expect(log.calls == [1, 2])
    }

    @Test func worksWithTheRealClock() async {
        let debouncer = Debouncer(delay: .milliseconds(5))
        let log = PerfCallLog()
        debouncer.schedule { log.calls.append(1) }
        debouncer.schedule { log.calls.append(2) }
        await debouncer.waitForTimer()
        #expect(log.calls == [2])
    }
}

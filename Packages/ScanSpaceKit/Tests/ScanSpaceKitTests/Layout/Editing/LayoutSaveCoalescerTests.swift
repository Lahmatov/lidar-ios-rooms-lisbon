import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// A sleep the test ends by hand: every sleeper waits until `undoRelease()`; sleeps that
/// start after it return at once.
final class UndoSleepGate: Sendable {
    private struct State {
        var released = false
        var sleepers: [CheckedContinuation<Void, Never>] = []
        var sleepCount = 0
    }

    private let state = Mutex(State())

    var sleepCount: Int { state.withLock { $0.sleepCount } }

    var undoSleep: LayoutSaveCoalescer.Sleep {
        { [self] _ in await self.undoWait() }
    }

    func undoRelease() {
        let sleepers = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.released = true
            let waiting = state.sleepers
            state.sleepers.removeAll()
            return waiting
        }
        sleepers.forEach { $0.resume() }
    }

    private func undoWait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumeNow = state.withLock { state -> Bool in
                state.sleepCount += 1
                if state.released { return true }
                state.sleepers.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }
}

/// Collects what a `LayoutSaveCoalescer` writes.
@MainActor
final class UndoWriteRecorder {
    var written: [FurnitureLayout] = []

    var undoWrite: @MainActor (FurnitureLayout) -> Void {
        { [self] layout in self.written.append(layout) }
    }
}

@Suite("Layout save coalescing")
struct LayoutSaveCoalescerTests {
    private func undoLayout(_ x: Double) -> FurnitureLayout {
        FurnitureLayout(name: "A", placements: [
            FurniturePlacement(id: RoomTestIDs.id(1), itemID: RoomTestIDs.id(2), position: PlanPoint(x: x, z: 0)),
        ])
    }

    // MARK: Policy

    @Test("a zero window writes every value at once")
    func zeroWindow() {
        var policy = LayoutSaveCoalescingPolicy<Int>(window: .zero)
        #expect(policy.isImmediate)
        #expect(policy.submit(1) == .writeNow)
        #expect(policy.submit(2) == .writeNow)
        #expect(!policy.hasPending)
        #expect(LayoutSaveCoalescingPolicy<Int>(window: .milliseconds(-5)).isImmediate)
    }

    @Test("values within a window merge and the newest one is written when it ends")
    func mergesWithinAWindow() {
        var policy = LayoutSaveCoalescingPolicy<Int>(window: .milliseconds(400))
        #expect(policy.submit(1) == .schedule(generation: 1))
        #expect(policy.submit(2) == .merged)
        #expect(policy.submit(3) == .merged)
        #expect(policy.fire(generation: 1) == 3)
        #expect(policy.fire(generation: 1) == nil, "Written once")
        #expect(policy.submit(4) == .schedule(generation: 2), "The next press starts a new window")
    }

    @Test("a flush writes the pending value at once and the old timer does nothing")
    func flushInvalidatesTheTimer() {
        var policy = LayoutSaveCoalescingPolicy<Int>(window: .milliseconds(400))
        _ = policy.submit(1)
        #expect(policy.flush() == 1)
        #expect(policy.flush() == nil)
        #expect(policy.fire(generation: 1) == nil)
        #expect(policy.submit(2) == .schedule(generation: 3))
        #expect(policy.fire(generation: 1) == nil, "A stale timer never writes the new value")
        #expect(policy.fire(generation: 3) == 2)
    }

    // MARK: Scheduler

    @MainActor
    @Test("the scheduler writes the newest layout once when the window ends")
    func schedulerWritesOnce() async {
        let gate = UndoSleepGate()
        let coalescer = LayoutSaveCoalescer(window: .milliseconds(400), sleep: gate.undoSleep)
        let recorder = UndoWriteRecorder()
        let write = recorder.undoWrite

        coalescer.submit(undoLayout(1), write: write)
        coalescer.submit(undoLayout(2), write: write)
        #expect(recorder.written.isEmpty)
        #expect(coalescer.hasPending)

        gate.undoRelease()
        await coalescer.waitForTimer()
        #expect(recorder.written == [undoLayout(2)])
        #expect(!coalescer.hasPending)
        #expect(gate.sleepCount == 1)
    }

    @MainActor
    @Test("flush writes at once and the timer then does nothing")
    func schedulerFlush() async {
        let gate = UndoSleepGate()
        let coalescer = LayoutSaveCoalescer(window: .milliseconds(400), sleep: gate.undoSleep)
        let recorder = UndoWriteRecorder()
        let write = recorder.undoWrite

        coalescer.submit(undoLayout(1), write: write)
        coalescer.flush()
        #expect(recorder.written == [undoLayout(1)])

        gate.undoRelease()
        await coalescer.waitForTimer()
        #expect(recorder.written == [undoLayout(1)])
        coalescer.flush()
        #expect(recorder.written.count == 1)
    }

    @MainActor
    @Test("a zero window writes through without sleeping")
    func schedulerZeroWindow() async {
        let gate = UndoSleepGate()
        let coalescer = LayoutSaveCoalescer(window: .zero, sleep: gate.undoSleep)
        let recorder = UndoWriteRecorder()
        coalescer.submit(undoLayout(1), write: recorder.undoWrite)
        coalescer.submit(undoLayout(2), write: recorder.undoWrite)
        #expect(recorder.written == [undoLayout(1), undoLayout(2)])
        #expect(gate.sleepCount == 0)
        #expect(coalescer.isImmediate)
    }
}

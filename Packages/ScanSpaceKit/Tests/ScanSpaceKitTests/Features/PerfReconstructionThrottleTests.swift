import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// Phase 7: photogrammetry progress arrives many times per second. A change of the shown
/// percentage (so also reaching 100 %) passes at once; anything else (a new ETA, a
/// fraction within the same percent) at most every `progressInterval` (4 Hz). Terminal
/// states are not throttled, and a repeated stage is not reassigned.
@MainActor
@Suite("ReconstructionViewModel progress throttle")
struct PerfReconstructionThrottleTests {
    let scan = ScanMeta.fixture("Mug")
    let store: FakeScanStore
    let reconstructor = FakeReconstructor()
    let thumbnails = FakeThumbnailGenerator()
    let clock = PerfVMManualClock()

    init() {
        store = FakeScanStore(scans: [scan])
    }

    func makeViewModel() -> ReconstructionViewModel {
        let clock = self.clock
        return ReconstructionViewModel(
            scan: scan,
            store: store,
            reconstructor: reconstructor,
            thumbnails: thumbnails,
            fileExists: { _ in true },
            containsPhotos: { _ in true },
            removeFile: { _ in },
            now: { clock.now }
        )
    }

    func running() -> ReconstructionViewModel {
        let vm = makeViewModel()
        vm.start()
        return vm
    }

    @Test func intervalIsFourPerSecond() {
        #expect(ReconstructionViewModel.progressInterval == 0.25)
    }

    @Test func etaOnlyChangesWithinTheIntervalAreDropped() {
        let vm = running()
        vm.handleProgress(fraction: 0.30, estimatedRemaining: 200)
        #expect(vm.phase == .running(fraction: 0.30, estimatedRemaining: 200))

        clock.advance(by: 0.1)
        vm.handleProgress(fraction: 0.301, estimatedRemaining: 190)
        vm.handleProgress(fraction: 0.302, estimatedRemaining: 180)

        #expect(vm.phase == .running(fraction: 0.30, estimatedRemaining: 200))
    }

    @Test func updatesPassAgainAfterTheInterval() {
        let vm = running()
        vm.handleProgress(fraction: 0.30, estimatedRemaining: 200)
        clock.advance(by: 0.1)
        vm.handleProgress(fraction: 0.301, estimatedRemaining: 190)

        clock.advance(by: 0.2)
        vm.handleProgress(fraction: 0.302, estimatedRemaining: 180)

        #expect(vm.phase == .running(fraction: 0.302, estimatedRemaining: 180))
    }

    @Test func aNewPercentagePassesAtOnce() {
        let vm = running()
        vm.handleProgress(fraction: 0.30, estimatedRemaining: 200)

        vm.handleProgress(fraction: 0.31, estimatedRemaining: 200)

        #expect(vm.phase == .running(fraction: 0.31, estimatedRemaining: 200))
        #expect(vm.progressText.hasPrefix("31%"))
    }

    /// 100 % is a new percentage (the text rounds down), so it passes inside the interval
    /// in which a change within 99 % was just dropped.
    @Test func completionPassesInsideTheInterval() {
        let vm = running()
        vm.handleProgress(fraction: 0.995, estimatedRemaining: 5)
        vm.handleProgress(fraction: 0.999, estimatedRemaining: 1)
        #expect(vm.phase == .running(fraction: 0.995, estimatedRemaining: 5), "same percentage, same interval")

        vm.handleProgress(fraction: 1, estimatedRemaining: 0)

        #expect(vm.phase == .running(fraction: 1, estimatedRemaining: 0))
    }

    @Test func updatesAtFullProgressAreThrottledToo() {
        let vm = running()
        vm.handleProgress(fraction: 1, estimatedRemaining: 3)

        vm.handleProgress(fraction: 1, estimatedRemaining: 2)

        #expect(vm.phase == .running(fraction: 1, estimatedRemaining: 3))
    }

    @Test func anEqualUpdateDoesNotReassignThePhase() {
        let vm = running()
        vm.handleProgress(fraction: 0.5, estimatedRemaining: 60)
        clock.advance(by: 1)
        let probe = PerfVMObservationProbe()
        probe.track { _ = vm.phase }

        vm.handleProgress(fraction: 0.5, estimatedRemaining: 60)

        #expect(!probe.didChange)
    }

    @Test func aRepeatedStageIsNotReassigned() {
        let vm = running()
        vm.handleStage(.meshGeneration)
        let probe = PerfVMObservationProbe()
        probe.track { _ = vm.stage }

        vm.handleStage(.meshGeneration)

        #expect(!probe.didChange)
        #expect(vm.stage == .meshGeneration)
    }

    @Test func aNewStagePassesAtOnce() {
        let vm = running()
        vm.handleStage(.meshGeneration)

        vm.handleStage(.textureMapping)

        #expect(vm.stage == .textureMapping)
    }

    @Test func aNewRunStartsWithoutAThrottle() {
        let vm = running()
        vm.handleProgress(fraction: 0.30, estimatedRemaining: 200)
        vm.cancel()
        vm.start()

        vm.handleProgress(fraction: 0.001, estimatedRemaining: 300)

        #expect(vm.phase == .running(fraction: 0.001, estimatedRemaining: 300))
    }

    @Test func aFailureRightAfterThrottledProgressIsShown() async {
        let vm = running()
        reconstructor.continuation?.yield(.progress(fraction: 0.5, estimatedRemaining: 10))
        reconstructor.continuation?.yield(.progress(fraction: 0.501, estimatedRemaining: 9))
        reconstructor.continuation?.finish(throwing: ReconstructionError.failed("boom"))
        await vm.task?.value

        #expect(vm.phase == .failed("Reconstruction failed: boom"))
    }
}

/// A clock the test moves by hand.
final class PerfVMManualClock: Sendable {
    private let current = Mutex(Date(timeIntervalSince1970: 1_767_225_600))

    var now: Date { current.withLock { $0 } }

    func advance(by seconds: TimeInterval) {
        current.withLock { $0 = $0.addingTimeInterval(seconds) }
    }
}

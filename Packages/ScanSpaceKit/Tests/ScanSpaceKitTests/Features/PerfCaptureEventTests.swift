import Foundation
import Testing
@testable import ScanSpaceKit

/// Phase 7: the capture view models publish no per-frame state. Their events come from
/// change-based session streams (the live room controller also throttles the live summary
/// to a trailing 4 Hz), and an event that repeats the current value does not reassign the
/// observed property, so the capture overlay is not redrawn for it.
@MainActor
@Suite("Capture view models ignore repeated events")
struct PerfCaptureEventTests {
    // MARK: Object capture

    func capturingObjectViewModel() -> ObjectCaptureViewModel {
        let vm = ObjectCaptureViewModel(controller: FakeObjectCaptureController(), store: FakeScanStore(), now: { TestDates.jan3 })
        vm.start()
        vm.handle(.stateChanged(.capturing))
        return vm
    }

    @Test func repeatedObjectCaptureEventsDoNotReassign() {
        let vm = capturingObjectViewModel()
        vm.handle(.feedbackChanged([.objectTooClose]))
        vm.handle(.imageCountChanged(taken: 12, maximum: 250))
        vm.handle(.trackingChanged(isNormal: false))
        let probe = PerfVMObservationProbe()
        probe.track {
            _ = vm.phase
            _ = vm.feedback
            _ = vm.imageCount
            _ = vm.maximumImageCount
            _ = vm.isTrackingNormal
            _ = vm.primaryHint
        }

        vm.handle(.stateChanged(.capturing))
        vm.handle(.feedbackChanged([.objectTooClose]))
        vm.handle(.imageCountChanged(taken: 12, maximum: 250))
        vm.handle(.trackingChanged(isNormal: false))

        #expect(!probe.didChange)
    }

    @Test func changedObjectCaptureEventsStillApply() {
        let vm = capturingObjectViewModel()
        vm.handle(.imageCountChanged(taken: 12, maximum: 250))

        vm.handle(.imageCountChanged(taken: 13, maximum: 250))
        vm.handle(.trackingChanged(isNormal: false))

        #expect(vm.imageCount == 13)
        #expect(!vm.isTrackingNormal)
    }

    // MARK: Room capture

    func capturingRoomViewModel() -> RoomCaptureViewModel {
        let vm = RoomCaptureViewModel(
            controller: FakeRoomCaptureController(),
            store: FakeScanStore(),
            floorPlanStore: RoomFakeFloorPlanStore(),
            makeFloorPlan: { _ in FloorPlan.roomTestStudio() },
            now: { TestDates.jan3 }
        )
        vm.start()
        return vm
    }

    @Test func repeatedLiveSummaryDoesNotReassign() {
        let vm = capturingRoomViewModel()
        let summary = RoomCaptureSummary(wallCount: 3, doorCount: 1, windowCount: 0, openingCount: 0, objectCount: 2)
        vm.handle(.liveSummaryChanged(summary))
        #expect(vm.liveSummary == summary)
        let probe = PerfVMObservationProbe()
        probe.track { _ = vm.liveSummary; _ = vm.phase; _ = vm.scanningInstruction }

        vm.handle(.liveSummaryChanged(summary))

        #expect(!probe.didChange)
    }
}

import Foundation
import Testing
@testable import ScanSpaceKit

/// A one-room structure (4 × 3 m rectangle) for the default-mapper test.
func scanTuneCaptureRectangleStructure() -> CapturedStructureDTO {
    let room = RoomTestIDs.id(1)
    let walls = RoomMapperTestSupport.rectangleWalls(firstID: 10, minX: 0, minZ: 0, maxX: 4, maxZ: 3, roomID: room)
    return CapturedStructureDTO(rooms: [CapturedRoomDTO(id: room, name: "Studio")], surfaces: walls, objects: [])
}

@MainActor
@Suite("RoomCaptureViewModel guidance and interruptions")
struct ScanTuneCaptureRoomViewModelTests {
    let store: FakeScanStore
    let floorPlanStore: RoomFakeFloorPlanStore
    let controller: FakeRoomCaptureController
    let clock: ScanTuneCaptureClock

    static let walls = RoomCaptureSummary(wallCount: 4, doorCount: 1, windowCount: 2, openingCount: 0, objectCount: 0)
    static let empty = RoomCaptureSummary(wallCount: 0, doorCount: 0, windowCount: 0, openingCount: 0, objectCount: 0)

    init() {
        store = FakeScanStore()
        floorPlanStore = RoomFakeFloorPlanStore()
        controller = FakeRoomCaptureController()
        clock = ScanTuneCaptureClock()
    }

    func makeViewModel() -> RoomCaptureViewModel {
        let clock = self.clock
        return RoomCaptureViewModel(
            controller: controller,
            store: store,
            floorPlanStore: floorPlanStore,
            makeFloorPlan: { _ in FloorPlan.roomTestStudio() },
            now: { clock.date }
        )
    }

    func makeScanningViewModel() -> RoomCaptureViewModel {
        let vm = makeViewModel()
        vm.start()
        return vm
    }

    /// Scanning room 2 after room 1 was captured.
    func makeSecondRoomViewModel() -> RoomCaptureViewModel {
        let vm = makeScanningViewModel()
        vm.finishRoom()
        controller.capturedRoomCount += 1
        vm.handle(.roomCaptured(.roomTestFirst))
        vm.addAnotherRoom()
        return vm
    }

    // MARK: Instructions

    @Test func instructionIsShownAndHeldAgainstFlicker() {
        let vm = makeScanningViewModel()
        #expect(vm.scanningInstruction == nil)

        vm.handle(.instructionChanged(.slowDown))
        #expect(vm.scanningInstruction == .slowDown)
        #expect(vm.scanningInstructionMessage == "Slow down")

        clock.advance(by: 0.25)
        vm.handle(.instructionChanged(.normal))
        #expect(vm.scanningInstruction == .slowDown, "Held for at least a second")
        #expect(vm.instructionRefreshTask != nil)

        clock.advance(by: 0.75)
        vm.refreshInstruction()
        #expect(vm.scanningInstruction == nil)
        #expect(vm.scanningInstructionMessage == nil)
        #expect(vm.instructionRefreshTask == nil)
    }

    @Test func instructionsOutsideScanningAreIgnored() {
        let vm = makeScanningViewModel()
        vm.finishRoom()
        vm.handle(.instructionChanged(.turnOnLight))
        #expect(vm.scanningInstruction == nil)
    }

    @Test func finishingTheRoomClearsTheInstructionAtOnce() {
        let vm = makeScanningViewModel()
        vm.handle(.instructionChanged(.moveAwayFromWall))
        vm.finishRoom()
        #expect(vm.scanningInstruction == nil)
        #expect(vm.instructionRefreshTask == nil)
    }

    @Test func nextRoomStartsWithoutStaleInstruction() {
        let vm = makeScanningViewModel()
        vm.handle(.instructionChanged(.lowTexture))
        vm.finishRoom()
        controller.capturedRoomCount += 1
        vm.handle(.roomCaptured(.roomTestFirst))
        vm.addAnotherRoom()
        #expect(vm.phase == .capturing)
        #expect(vm.scanningInstruction == nil)
    }

    @Test func instructionAnnouncementsAreThrottled() {
        let vm = makeScanningViewModel()
        vm.handle(.instructionChanged(.slowDown))
        #expect(vm.nextInstructionAnnouncement() == "Slow down")
        #expect(vm.nextInstructionAnnouncement() == nil)

        clock.advance(by: 1)
        vm.handle(.instructionChanged(.turnOnLight))
        #expect(vm.scanningInstruction == .turnOnLight)
        #expect(vm.nextInstructionAnnouncement() == nil, "Too soon after the last one")

        clock.advance(by: 1.5)
        vm.handle(.instructionChanged(.moveCloseToWall))
        #expect(vm.nextInstructionAnnouncement() == "Move closer to the wall")
    }

    // MARK: Live summary and tips

    @Test func tipsShowUntilTheFirstWallIsFound() {
        let vm = makeScanningViewModel()
        #expect(vm.tipsText == RoomCaptureViewModel.scanningTips)
        #expect(vm.liveSummaryText == nil)

        vm.handle(.liveSummaryChanged(Self.empty))
        #expect(vm.tipsText != nil)

        vm.handle(.liveSummaryChanged(Self.walls))
        #expect(vm.tipsText == nil)
        #expect(vm.liveSummary == Self.walls)
        #expect(vm.liveSummaryText == "4 walls, 1 door, 2 windows")
    }

    @Test func liveSummaryIsClearedForTheNextRoom() {
        let vm = makeScanningViewModel()
        vm.handle(.liveSummaryChanged(Self.walls))
        vm.finishRoom()
        #expect(vm.liveSummaryText == nil, "Only shown while scanning")
        controller.capturedRoomCount += 1
        vm.handle(.roomCaptured(.roomTestFirst))
        vm.addAnotherRoom()

        #expect(vm.liveSummary == nil)
        #expect(vm.tipsText != nil)
    }

    @Test func liveSummaryOutsideScanningIsIgnored() {
        let vm = makeScanningViewModel()
        vm.finishRoom()
        vm.handle(.liveSummaryChanged(Self.walls))
        #expect(vm.liveSummary == nil)
    }

    // MARK: Interruptions

    @Test func backgroundInterruptsAndContinueResumesTheSameRoom() {
        let vm = makeScanningViewModel()
        vm.handle(.liveSummaryChanged(Self.walls))
        vm.handle(.instructionChanged(.slowDown))

        vm.handle(.interrupted(reason: .appInBackground))

        #expect(vm.phase == .interrupted(.appInBackground))
        #expect(vm.isInterrupted)
        #expect(vm.isShowingCaptureView, "The RoomPlan view (and its AR session) stays")
        #expect(vm.isActive)
        #expect(vm.instruction == RoomCaptureViewModel.interruptionBanner)
        #expect(vm.scanningInstruction == nil)
        #expect(vm.liveSummaryText == "4 walls, 1 door, 2 windows")
        #expect(!vm.canFinish, "No room captured yet")

        vm.continueScanning()

        #expect(controller.calls.last == .resumeRoom)
        #expect(vm.phase == .capturing)
        #expect(vm.roomNumber == 1)
        #expect(vm.liveSummary == Self.walls, "Same room: what was found is kept")
    }

    @Test func interruptedWithRoomsCanFinishWithTheRoomsCapturedSoFar() async throws {
        let vm = makeSecondRoomViewModel()
        vm.handle(.interrupted(reason: .appInBackground))
        #expect(vm.canFinish)

        vm.finish()
        #expect(vm.phase == .merging)
        await vm.saveTask?.value

        guard case .saved(let meta) = vm.phase else {
            Issue.record("Expected .saved, got \(vm.phase)")
            return
        }
        #expect(controller.exportCallCount == 1)
        #expect(!controller.calls.contains(.resumeRoom))
        #expect(store.snapshot.scans.map(\.id) == [meta.id])
    }

    @Test func resumedEventEndsTheInterruption() {
        let vm = makeScanningViewModel()
        vm.handle(.interrupted(reason: .appInBackground))
        vm.handle(.resumed)
        #expect(vm.phase == .capturing)
        #expect(!controller.calls.contains(.resumeRoom))
    }

    @Test func resumedOrInterruptedOutsideTheirPhaseAreIgnored() {
        let vm = makeScanningViewModel()
        vm.handle(.resumed)
        #expect(vm.phase == .capturing)

        vm.finishRoom()
        vm.handle(.interrupted(reason: .appInBackground))
        #expect(vm.phase == .processing, "A room being processed is not interrupted")

        vm.continueScanning()
        #expect(!controller.calls.contains(.resumeRoom))
    }

    @Test func sessionErrorWhilePausedKeepsThePauseAndRescansTheRoom() {
        let vm = makeSecondRoomViewModel()
        vm.handle(.liveSummaryChanged(Self.walls))
        vm.handle(.interrupted(reason: .appInBackground))

        vm.handle(.roomFailed("World tracking failed."))

        #expect(vm.phase == .interrupted(.sessionError("World tracking failed.")))
        #expect(vm.instruction.hasPrefix("Scanning stopped. World tracking failed. Tap Continue to scan room 2 again"))
        #expect(vm.instruction.hasSuffix("or Finish to save the rooms scanned so far."))
        #expect(vm.canFinish)

        vm.continueScanning()
        #expect(controller.calls.last == .resumeRoom)
        #expect(vm.phase == .capturing)
        #expect(vm.roomNumber == 2)
        #expect(vm.liveSummary == nil, "The room starts over")
    }

    @Test func resumeThatCannotStartShowsRoomFailed() {
        let vm = makeScanningViewModel()
        vm.handle(.interrupted(reason: .appInBackground))
        controller.resumeError = .notSupported

        vm.continueScanning()
        #expect(vm.phase == .roomFailed(UnsupportedCaptureMessage.body(for: .room)))
    }

    @Test func roomCapturedWhilePausedIsKept() {
        let vm = makeScanningViewModel()
        vm.handle(.interrupted(reason: .appInBackground))
        controller.capturedRoomCount += 1
        vm.handle(.roomCaptured(.roomTestFirst))
        #expect(vm.phase == .roomCaptured(.roomTestFirst))
        #expect(vm.capturedRoomCount == 1)
    }

    @Test func cancelWhilePausedStopsTheSessionOnce() {
        let vm = makeScanningViewModel()
        vm.handle(.liveSummaryChanged(Self.walls))
        vm.handle(.interrupted(reason: .appInBackground))
        vm.cancel()
        vm.cancel()
        #expect(vm.phase == .cancelled)
        #expect(controller.cancelCallCount == 1)
        #expect(vm.liveSummary == nil)
        #expect(!vm.isShowingCaptureView)
    }

    // MARK: Stream wiring

    @Test func newEventsTravelThroughTheControllerStream() async {
        let vm = makeScanningViewModel()

        controller.send(.instructionChanged(.moveCloseToWall))
        controller.send(.liveSummaryChanged(Self.walls))
        controller.send(.interrupted(reason: .appInBackground))
        controller.finishStream()
        await vm.eventsTask?.value

        #expect(vm.liveSummary == Self.walls)
        #expect(vm.phase == .interrupted(.appInBackground))
        #expect(vm.scanningInstruction == nil, "Cleared by the interruption")
    }

    // MARK: Default mapping

    @Test func defaultMakeFloorPlanRunsTheCleanUpAfterTheMapper() async throws {
        let structure = scanTuneCaptureRectangleStructure()
        controller.exportResult = .success(structure)
        let vm = RoomCaptureViewModel(
            controller: controller,
            store: store,
            floorPlanStore: floorPlanStore,
            now: { TestDates.jan3 }
        )
        vm.start()
        controller.capturedRoomCount += 1
        vm.handle(.roomCaptured(.roomTestFirst))
        vm.finish()
        await vm.saveTask?.value

        let scan = try #require(vm.scan)
        let saved = floorPlanStore.snapshot.plans[store.folderURL(id: scan.id, kind: .room)]
        let expected = FloorPlanPostProcessor().process(FloorPlanMapper.makeFloorPlan(from: structure)).plan
        #expect(saved == expected)
        #expect(RoomCaptureViewModel.defaultMakeFloorPlan(structure) == expected)
        #expect(expected.walls.count == 4)
    }
}

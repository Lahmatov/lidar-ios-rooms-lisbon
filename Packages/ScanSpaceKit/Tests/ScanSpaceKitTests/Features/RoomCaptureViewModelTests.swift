import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// Collects the structures passed to the injected mapper (the closure is `@Sendable`).
final class RoomStructureRecorder: Sendable {
    private let structures = Mutex<[CapturedStructureDTO]>([])

    func record(_ structure: CapturedStructureDTO) {
        structures.withLock { $0.append(structure) }
    }

    var recorded: [CapturedStructureDTO] { structures.withLock { $0 } }
}

extension RoomCaptureSummary {
    static let roomTestFirst = RoomCaptureSummary(wallCount: 4, doorCount: 1, windowCount: 1, openingCount: 0, objectCount: 1)
    static let roomTestSecond = RoomCaptureSummary(wallCount: 5, doorCount: 2, windowCount: 0, openingCount: 1, objectCount: 0)
}

/// Where `RoomCaptureViewModelTests.viewModel(at:)` stops the flow before a cancel.
enum RoomCancelPoint: CaseIterable, Sendable {
    case idle, capturing, processing, roomCaptured, roomFailed, startFailed, saveFailed
}

@MainActor
@Suite("RoomCaptureViewModel")
struct RoomCaptureViewModelTests {
    typealias Phase = RoomCaptureViewModel.Phase

    let store: FakeScanStore
    let floorPlanStore: RoomFakeFloorPlanStore
    let controller: FakeRoomCaptureController
    let recorder: RoomStructureRecorder

    init() {
        store = FakeScanStore()
        floorPlanStore = RoomFakeFloorPlanStore()
        controller = FakeRoomCaptureController()
        recorder = RoomStructureRecorder()
    }

    /// Uses a recording mapper that returns the studio fixture, so tests can tell the
    /// mapped plan apart from `FloorPlan.empty`.
    func makeViewModel() -> RoomCaptureViewModel {
        let recorder = self.recorder
        return RoomCaptureViewModel(
            controller: controller,
            store: store,
            floorPlanStore: floorPlanStore,
            makeFloorPlan: { structure in
                recorder.record(structure)
                return FloorPlan.roomTestStudio()
            },
            now: { TestDates.jan3 }
        )
    }

    /// The live controller appends the room before it emits `.roomCaptured`.
    func captureRoom(_ viewModel: RoomCaptureViewModel, _ summary: RoomCaptureSummary = .roomTestFirst) {
        controller.capturedRoomCount += 1
        viewModel.handle(.roomCaptured(summary))
    }

    /// Started view model that has captured one room and shows the "room captured" prompt.
    func makeRoomCapturedViewModel() -> RoomCaptureViewModel {
        let vm = makeViewModel()
        vm.start()
        vm.finishRoom()
        captureRoom(vm)
        return vm
    }

    var expectedScanName: String {
        "Room " + TestDates.jan3.formatted(date: .abbreviated, time: .shortened)
    }

    func folder(of meta: ScanMeta) -> URL {
        store.folderURL(id: meta.id, kind: .room)
    }

    // MARK: Start

    @Test func startSubscribesBeforeStartingTheFirstRoom() {
        let vm = makeViewModel()
        vm.start()

        #expect(controller.calls == [.events, .startRoom])
        #expect(vm.phase == .capturing)
        #expect(vm.roomNumber == 1)
        #expect(vm.capturedRoomCount == 0)
        #expect(vm.isShowingCaptureView)
        #expect(vm.isActive)
        #expect(!vm.canFinish)
        #expect(!vm.hasCapturedRooms)
        #expect(vm.eventsTask != nil)
    }

    @Test func startWritesNothingToDisk() {
        let vm = makeViewModel()
        vm.start()
        #expect(store.snapshot.createCalls.isEmpty)
        #expect(vm.scan == nil)
    }

    @Test func startTwiceHasNoEffect() {
        let vm = makeViewModel()
        vm.start()
        vm.start()
        #expect(controller.calls == [.events, .startRoom])
    }

    @Test func startFailureShowsErrorAndWritesNothing() {
        controller.startError = .notSupported
        let vm = makeViewModel()
        vm.start()

        #expect(vm.phase == .failed(UnsupportedCaptureMessage.body(for: .room)))
        #expect(vm.instruction == UnsupportedCaptureMessage.body(for: .room))
        #expect(store.snapshot.createCalls.isEmpty)
        #expect(vm.eventsTask == nil)
        #expect(!vm.canFinish)
        #expect(!vm.isShowingCaptureView)
        #expect(vm.isActive, "Still active so a dismissal stops the session")
    }

    // MARK: Scanning one room

    @Test func finishRoomShowsProcessing() {
        let vm = makeViewModel()
        vm.start()
        vm.finishRoom()

        #expect(controller.calls.last == .finishRoom)
        #expect(vm.phase == .processing)
        #expect(vm.instruction == "Processing room…")
        #expect(vm.isShowingCaptureView)
    }

    @Test func finishRoomTwiceForwardsOnce() {
        let vm = makeViewModel()
        vm.start()
        vm.finishRoom()
        vm.finishRoom()
        #expect(controller.calls.filter { $0 == .finishRoom }.count == 1)
    }

    @Test func roomCapturedShowsSummaryAndCount() {
        let vm = makeRoomCapturedViewModel()

        #expect(vm.phase == .roomCaptured(.roomTestFirst))
        #expect(vm.capturedRoomCount == 1)
        #expect(vm.roomNumber == 1)
        #expect(vm.roomCapturedTitle == "Room 1 captured")
        #expect(vm.instruction == "4 walls, 1 door, 1 window, 1 object")
        #expect(vm.isShowingCaptureView)
        #expect(vm.canFinish)
        #expect(vm.hasCapturedRooms)
    }

    @Test func roomCanBeCapturedWhileStillScanning() {
        // RoomPlan may end a room on its own (e.g. the session stopped), before Done.
        let vm = makeViewModel()
        vm.start()
        captureRoom(vm)
        #expect(vm.phase == .roomCaptured(.roomTestFirst))
    }

    @Test func eventsBeforeStartAreIgnored() {
        let vm = makeViewModel()
        vm.handle(.roomCaptured(.roomTestFirst))
        vm.handle(.roomFailed("Boom"))
        #expect(vm.phase == .idle)
        #expect(vm.capturedRoomCount == 0)
    }

    @Test func eventsOutsideScanningAreIgnored() {
        let vm = makeRoomCapturedViewModel()
        captureRoom(vm, .roomTestSecond)
        vm.handle(.roomFailed("Late"))

        #expect(vm.phase == .roomCaptured(.roomTestFirst))
        #expect(vm.capturedRoomCount == 1)
    }

    @Test func actionsOutsideTheirPhaseAreIgnored() {
        let vm = makeViewModel()
        vm.finishRoom()
        vm.addAnotherRoom()
        vm.retryRoom()
        vm.finish()

        #expect(controller.calls.isEmpty)
        #expect(vm.phase == .idle)

        vm.start()
        vm.addAnotherRoom()
        vm.retryRoom()
        vm.finish()
        #expect(controller.calls == [.events, .startRoom])
        #expect(vm.phase == .capturing)
        #expect(vm.saveTask == nil)
    }

    // MARK: Happy paths

    @Test func singleRoomIsMergedExportedAndSaved() async throws {
        store.update { $0.filesOnDisk = ["floorplan.json", "room.json", "room.usdz"] }
        let vm = makeRoomCapturedViewModel()

        vm.finish()
        #expect(vm.phase == .merging)
        #expect(vm.instruction == "Saving room…")
        #expect(!vm.isShowingCaptureView)
        await vm.saveTask?.value

        #expect(store.snapshot.createCalls == [expectedScanName])
        guard case .saved(let meta) = vm.phase else {
            Issue.record("Expected .saved, got \(vm.phase)")
            return
        }
        #expect(meta.kind == .room)
        // Only `syncFileList` fills `files` in the fake, so this is the synced meta.
        #expect(meta.files == ["floorplan.json", "room.json", "room.usdz"])
        #expect(vm.scan == meta)
        #expect(vm.instruction == "Room scan saved.")
        #expect(!vm.isActive)

        let scanFolder = folder(of: meta)
        #expect(controller.calls.last == .exportStructure(folder: scanFolder))
        #expect(floorPlanStore.snapshot.saveCalls == [scanFolder])
        #expect(floorPlanStore.snapshot.plans[scanFolder] == FloorPlan.roomTestStudio())
        #expect(store.snapshot.syncCalls == [FakeScanStore.SyncCall(id: meta.id, thumbnailFile: nil)])
        #expect(store.snapshot.deleteCalls.isEmpty)
        #expect(!controller.calls.contains(.cancel))
    }

    @Test func twoRoomsAreScannedInOneFlowAndMerged() async throws {
        let vm = makeViewModel()
        vm.start()
        #expect(vm.roomNumber == 1)
        vm.finishRoom()
        captureRoom(vm, .roomTestFirst)
        #expect(vm.roomCapturedTitle == "Room 1 captured")

        vm.addAnotherRoom()
        #expect(vm.phase == .capturing)
        #expect(vm.roomNumber == 2)
        #expect(vm.capturedRoomCount == 1)
        #expect(vm.hasCapturedRooms)
        #expect(!vm.canFinish, "Finish is offered once the second room is done")

        vm.finishRoom()
        captureRoom(vm, .roomTestSecond)
        #expect(vm.phase == .roomCaptured(.roomTestSecond))
        #expect(vm.roomNumber == 2)
        #expect(vm.capturedRoomCount == 2)
        #expect(vm.roomCapturedTitle == "Room 2 captured")

        vm.finish()
        #expect(vm.phase == .merging)
        #expect(vm.instruction == "Merging rooms…")
        await vm.saveTask?.value

        guard case .saved = vm.phase else {
            Issue.record("Expected .saved, got \(vm.phase)")
            return
        }
        #expect(controller.calls.filter { $0 == .startRoom }.count == 2)
        #expect(controller.exportCallCount == 1)
        #expect(store.snapshot.createCalls.count == 1, "Both rooms go into one scan")
    }

    @Test func scanIsCreatedOnlyOnceTheExportRuns() async throws {
        controller.holdExport()
        let vm = makeRoomCapturedViewModel()
        #expect(store.snapshot.createCalls.isEmpty)

        vm.finish()
        await controller.waitForExportToStart()

        let scan = try #require(vm.scan)
        #expect(store.snapshot.createCalls == [expectedScanName])
        #expect(controller.calls.last == .exportStructure(folder: folder(of: scan)))
        #expect(vm.phase == .merging)
        #expect(floorPlanStore.snapshot.saveCalls.isEmpty)

        controller.releaseExport()
        await vm.saveTask?.value
        let saved = try #require(vm.scan)
        #expect(vm.phase == .saved(saved))
    }

    @Test func mapperReceivesTheExportedStructureAndItsPlanIsSaved() async throws {
        let roomID = RoomTestIDs.id(90)
        let structure = CapturedStructureDTO(
            rooms: [CapturedRoomDTO(id: roomID, name: "Kitchen")],
            surfaces: [
                CapturedSurfaceDTO(
                    id: RoomTestIDs.id(91),
                    category: .wall,
                    dimensions: SIMD3<Float>(4, 2.5, 0),
                    transform: CapturedPose.matrix(position: SIMD3<Float>(2, 1.25, 0)),
                    roomID: roomID
                ),
            ],
            objects: [
                CapturedObjectDTO(
                    id: RoomTestIDs.id(92),
                    category: PlanObjectCategory.sofa,
                    dimensions: SIMD3<Float>(2, 0.8, 0.9),
                    transform: CapturedPose.matrix(position: SIMD3<Float>(2, 0.4, 2.5)),
                    roomID: roomID
                ),
            ]
        )
        controller.exportResult = .success(structure)
        let vm = makeRoomCapturedViewModel()

        vm.finish()
        await vm.saveTask?.value

        #expect(recorder.recorded == [structure])
        let scan = try #require(vm.scan)
        #expect(floorPlanStore.snapshot.plans[folder(of: scan)] == FloorPlan.roomTestStudio())
    }

    @Test func defaultMapperIsFloorPlanMapperFollowedByCleanUp() async throws {
        // An empty structure maps to the empty plan (documented by `FloorPlanMapper`); the
        // Phase 6 clean-up runs on the mapper's output.
        let vm = RoomCaptureViewModel(
            controller: controller,
            store: store,
            floorPlanStore: floorPlanStore,
            now: { TestDates.jan3 }
        )
        vm.start()
        captureRoom(vm)
        vm.finish()
        await vm.saveTask?.value

        let scan = try #require(vm.scan)
        let expected = FloorPlanPostProcessor().process(FloorPlanMapper.makeFloorPlan(from: CapturedStructureDTO())).plan
        #expect(floorPlanStore.snapshot.plans[folder(of: scan)] == expected)
    }

    @Test func finishTwiceSavesOnce() async {
        controller.holdExport()
        let vm = makeRoomCapturedViewModel()

        vm.finish()
        let firstTask = vm.saveTask
        vm.finish()
        #expect(vm.saveTask == firstTask)

        controller.releaseExport()
        await vm.saveTask?.value
        #expect(controller.exportCallCount == 1)
        #expect(store.snapshot.createCalls.count == 1)
        #expect(floorPlanStore.snapshot.saveCalls.count == 1)
    }

    @Test func finishAfterSavedDoesNothing() async {
        let vm = makeRoomCapturedViewModel()
        vm.finish()
        await vm.saveTask?.value
        vm.finish()
        await vm.saveTask?.value
        #expect(controller.exportCallCount == 1)
        #expect(store.snapshot.createCalls.count == 1)
    }

    // MARK: Room failures

    @Test func firstRoomFailureCanBeRetried() {
        let vm = makeViewModel()
        vm.start()
        vm.handle(.roomFailed("Tracking was lost."))

        #expect(vm.phase == .roomFailed("Tracking was lost."))
        #expect(vm.instruction == "Tracking was lost.")
        #expect(vm.isShowingCaptureView)
        #expect(!vm.canFinish, "No room to save yet")
        #expect(!vm.hasCapturedRooms)

        vm.retryRoom()
        #expect(controller.calls == [.events, .startRoom, .startRoom])
        #expect(vm.phase == .capturing)
        #expect(vm.roomNumber == 1)

        vm.finishRoom()
        captureRoom(vm)
        #expect(vm.phase == .roomCaptured(.roomTestFirst))
        #expect(vm.capturedRoomCount == 1)
    }

    @Test func roomFailureAfterFinishRoomKeepsEarlierRooms() async {
        let vm = makeRoomCapturedViewModel()
        vm.addAnotherRoom()
        vm.finishRoom()
        vm.handle(.roomFailed("Couldn't process the room."))

        #expect(vm.phase == .roomFailed("Couldn't process the room."))
        #expect(vm.roomNumber == 2)
        #expect(vm.capturedRoomCount == 1)
        #expect(vm.canFinish)
        #expect(vm.hasCapturedRooms)

        vm.finish()
        #expect(vm.phase == .merging)
        #expect(vm.instruction == "Saving room…", "Only one room is merged")
        await vm.saveTask?.value
        guard case .saved = vm.phase else {
            Issue.record("Expected .saved, got \(vm.phase)")
            return
        }
    }

    @Test func retryThatCannotStartStaysInRoomFailed() {
        let vm = makeViewModel()
        vm.start()
        vm.handle(.roomFailed("Tracking was lost."))
        controller.startError = .failed("Camera unavailable")
        vm.retryRoom()

        #expect(vm.phase == .roomFailed("Room scanning failed: Camera unavailable"))
    }

    @Test func addAnotherRoomThatCannotStartShowsRoomFailed() {
        let vm = makeRoomCapturedViewModel()
        controller.startError = .failed("Camera unavailable")
        vm.addAnotherRoom()

        #expect(vm.phase == .roomFailed("Room scanning failed: Camera unavailable"))
        #expect(vm.roomNumber == 1)
        #expect(vm.canFinish, "The captured room can still be saved")
    }

    // MARK: Save failures

    @Test func exportFailureDeletesScanAndFinishCanBeRetried() async throws {
        controller.exportResult = .failure(.failed("Out of space"))
        let vm = makeRoomCapturedViewModel()

        vm.finish()
        await vm.saveTask?.value

        #expect(vm.phase == .failed("Couldn't save the room scan. Room scanning failed: Out of space"))
        let firstID = try #require(store.snapshot.deleteCalls.first)
        #expect(store.snapshot.deleteCalls == [firstID])
        #expect(store.snapshot.scans.isEmpty)
        #expect(vm.scan == nil)
        #expect(vm.canFinish, "The controller keeps its rooms")
        #expect(vm.isActive)
        #expect(!vm.isShowingCaptureView)
        #expect(floorPlanStore.snapshot.saveCalls.isEmpty)
        #expect(!controller.calls.contains(.cancel))

        controller.exportResult = .success(CapturedStructureDTO())
        vm.finish()
        #expect(vm.phase == .merging)
        await vm.saveTask?.value

        guard case .saved(let meta) = vm.phase else {
            Issue.record("Expected .saved, got \(vm.phase)")
            return
        }
        #expect(meta.id != firstID, "The retry creates a new scan")
        #expect(store.snapshot.createCalls.count == 2)
        #expect(controller.exportCallCount == 2)
    }

    @Test func floorPlanSaveFailureDeletesScan() async throws {
        floorPlanStore.update { $0.saveError = .writeFailed("read-only") }
        let vm = makeRoomCapturedViewModel()

        vm.finish()
        await vm.saveTask?.value

        #expect(vm.phase == .failed("Couldn't save the room scan. " + (FloorPlanError.writeFailed("read-only").errorDescription ?? "")))
        #expect(store.snapshot.deleteCalls.count == 1)
        #expect(store.snapshot.scans.isEmpty)
        #expect(store.snapshot.syncCalls.isEmpty)
        #expect(vm.scan == nil)
        #expect(vm.canFinish)
    }

    @Test func syncFailureDeletesScan() async throws {
        store.update { $0.syncError = .fileSystem("busy") }
        let vm = makeRoomCapturedViewModel()

        vm.finish()
        await vm.saveTask?.value

        #expect(vm.phase == .failed("Couldn't save the room scan. File system error: busy"))
        #expect(store.snapshot.deleteCalls.count == 1)
        #expect(store.snapshot.scans.isEmpty)
        #expect(vm.scan == nil)
    }

    @Test func createFailureDoesNotExport() async {
        store.update { $0.createError = .fileSystem("disk full") }
        let vm = makeRoomCapturedViewModel()

        vm.finish()
        await vm.saveTask?.value

        #expect(vm.phase == .failed("Couldn't save the room scan. File system error: disk full"))
        #expect(controller.exportCallCount == 0)
        #expect(store.snapshot.deleteCalls.isEmpty)
        #expect(vm.scan == nil)
        #expect(vm.canFinish)

        store.update { $0.createError = nil }
        vm.finish()
        await vm.saveTask?.value
        guard case .saved = vm.phase else {
            Issue.record("Expected .saved, got \(vm.phase)")
            return
        }
    }

    @Test func saveFailureWhoseFolderIsAlreadyGoneShowsOnlyTheSaveError() async {
        controller.exportResult = .failure(.failed("Out of space"))
        store.update { $0.deleteError = .scanNotFound(UUID()) }
        let vm = makeRoomCapturedViewModel()

        vm.finish()
        await vm.saveTask?.value

        // A folder that no longer exists counts as deleted: nothing is left to mention.
        #expect(vm.phase == .failed("Couldn't save the room scan. Room scanning failed: Out of space"))
        #expect(store.snapshot.deleteCalls.count == 1)
        #expect(vm.scan == nil)
        #expect(vm.canFinish)
    }

    @Test func saveFailureWhoseFolderCannotBeDeletedTellsTheUserAboutTheLeftover() async {
        controller.exportResult = .failure(.failed("Out of space"))
        store.update { $0.deleteError = .fileSystem("busy") }
        let vm = makeRoomCapturedViewModel()

        vm.finish()
        await vm.saveTask?.value

        #expect(
            vm.phase == .failed(
                "Couldn't save the room scan. Room scanning failed: Out of space "
                    + RoomCaptureViewModel.incompleteScanHint
            )
        )
        #expect(store.snapshot.deleteCalls.count == 1)
        #expect(store.snapshot.scans.count == 1, "The half-made scan is still in the store")
        #expect(vm.scan == nil)
        #expect(vm.canFinish, "The rooms can still be saved into a new scan")
    }

    // MARK: Cancel

    /// Drives a fresh view model to `point`.
    func viewModel(at point: RoomCancelPoint) async -> RoomCaptureViewModel {
        let vm = makeViewModel()
        switch point {
        case .idle:
            break
        case .capturing:
            vm.start()
        case .processing:
            vm.start()
            vm.finishRoom()
        case .roomCaptured:
            vm.start()
            vm.finishRoom()
            captureRoom(vm)
        case .roomFailed:
            vm.start()
            vm.handle(.roomFailed("Boom"))
        case .startFailed:
            controller.startError = .notSupported
            vm.start()
        case .saveFailed:
            controller.exportResult = .failure(.failed("Out of space"))
            vm.start()
            vm.finishRoom()
            captureRoom(vm)
            vm.finish()
            await vm.saveTask?.value
        }
        return vm
    }

    @Test(arguments: RoomCancelPoint.allCases)
    func cancelStopsTheSessionOnceAndLeavesNothingOnDisk(point: RoomCancelPoint) async {
        let vm = await viewModel(at: point)

        vm.cancel()
        vm.cancel()

        #expect(vm.phase == .cancelled)
        #expect(controller.cancelCallCount == 1)
        #expect(vm.eventsTask == nil)
        #expect(vm.capturedRoomCount == 0)
        #expect(!vm.hasCapturedRooms)
        #expect(!vm.isActive)
        #expect(!vm.isShowingCaptureView)
        #expect(vm.instruction == "Scan cancelled.")
        #expect(vm.scan == nil)
        #expect(store.snapshot.scans.isEmpty)
        if point != .saveFailed {
            #expect(store.snapshot.createCalls.isEmpty, "No scan folder before Finish")
        }
    }

    @Test func cancelDuringMergingIsIgnoredAndTheSaveCompletes() async throws {
        controller.holdExport()
        let vm = makeRoomCapturedViewModel()
        vm.finish()
        await controller.waitForExportToStart()

        vm.cancel()
        #expect(vm.phase == .merging)
        #expect(!controller.calls.contains(.cancel))

        controller.releaseExport()
        await vm.saveTask?.value
        guard case .saved(let meta) = vm.phase else {
            Issue.record("Expected .saved, got \(vm.phase)")
            return
        }
        #expect(store.snapshot.scans.map(\.id) == [meta.id])
        #expect(store.snapshot.deleteCalls.isEmpty)
    }

    @Test func cancelAfterSavedDoesNothing() async {
        let vm = makeRoomCapturedViewModel()
        vm.finish()
        await vm.saveTask?.value
        vm.cancel()

        guard case .saved = vm.phase else {
            Issue.record("Expected .saved, got \(vm.phase)")
            return
        }
        #expect(!controller.calls.contains(.cancel))
        #expect(store.snapshot.deleteCalls.isEmpty)
    }

    @Test func actionsAfterCancelAreIgnored() {
        let vm = makeRoomCapturedViewModel()
        vm.cancel()
        let callCount = controller.calls.count

        vm.start()
        vm.addAnotherRoom()
        vm.finish()
        vm.handle(.roomCaptured(.roomTestSecond))

        #expect(controller.calls.count == callCount)
        #expect(vm.phase == .cancelled)
        #expect(vm.saveTask == nil)
    }

    // MARK: Stream wiring

    @Test func eventsFromControllerStreamReachViewModel() async {
        let vm = makeViewModel()
        vm.start()
        vm.finishRoom()

        controller.send(.roomCaptured(.roomTestFirst))
        controller.finishStream()
        await vm.eventsTask?.value

        #expect(vm.phase == .roomCaptured(.roomTestFirst))
        #expect(vm.capturedRoomCount == 1)
        #expect(vm.eventsTask == nil, "The task clears itself once the stream ends")
    }

    /// Covers the phase guard in `handle(_:)`: once cancelled, events that are still in
    /// the stream (or arrive later) change nothing. The `Task.isCancelled` check in the
    /// events task is a second line of defence that cannot be observed separately,
    /// because `cancel()` cancels the task and leaves the accepting phases in one step.
    @Test func eventsStillInTheStreamAfterCancelChangeNothing() async {
        // A real session may still emit while shutting down; keep the stream open after cancel().
        controller.finishesStreamOnCancel = false
        let vm = makeViewModel()
        vm.start()
        let task = vm.eventsTask

        controller.send(.roomCaptured(.roomTestFirst))
        vm.cancel()
        controller.send(.roomFailed("Late"))
        controller.finishStream()
        await task?.value

        #expect(vm.phase == .cancelled)
        #expect(vm.capturedRoomCount == 0)
        #expect(vm.eventsTask == nil)
    }
}

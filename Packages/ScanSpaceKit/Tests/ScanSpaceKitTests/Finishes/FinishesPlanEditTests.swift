import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("FinishesDocument plan edits")
struct FinishesPlanEditDocumentTests {
    private let kept = UUID()
    private let other = UUID()
    private let faceA = WallFaceRef.wall(id: UUID(), side: .left)
    private let faceB = WallFaceRef.wall(id: UUID(), side: .right)
    private let paint = FinishSpec(kind: .paint)
    private let plank = FinishSpec(kind: .plank)
    private let plain = FinishSpec(kind: .noFinish)

    @Test func aSplitCopiesEverySurfaceAndOverride() {
        let room = RoomFinishes(
            roomID: kept, wallDefault: paint,
            wallOverrides: [WallFaceFinish(face: faceA, finish: plain)], floor: plank
        )
        let document = FinishesDocument(rooms: [room])

        let result = document.applying([.roomSplit(roomID: kept, newRoomID: other)])

        var copy = room
        copy.roomID = other
        #expect(result.rooms == [room, copy])
    }

    @Test func aSplitKeepsAnExistingEntryOfTheNewRoom() {
        let document = FinishesDocument(rooms: [
            RoomFinishes(roomID: kept, floor: plank), RoomFinishes(roomID: other, floor: plain),
        ])
        let result = document.applying([.roomSplit(roomID: kept, newRoomID: other)])
        #expect(result == document)
    }

    @Test func aMergeFillsOnlyWhatTheKeptRoomLacksAndDeletesNothing() {
        let keptRoom = RoomFinishes(
            roomID: kept, wallOverrides: [WallFaceFinish(face: faceA, finish: paint)], floor: plank
        )
        let removed = RoomFinishes(
            roomID: other, wallDefault: paint,
            wallOverrides: [
                WallFaceFinish(face: faceA, finish: plain), WallFaceFinish(face: faceB, finish: plain),
            ],
            floor: plain
        )
        let document = FinishesDocument(rooms: [keptRoom, removed])
        let change = PlanEditFinishChange.roomsMerged(roomID: kept, removedRoomID: other)

        let result = document.applying([change])

        #expect(result.finishes(forRoom: kept).wallDefault == paint)
        #expect(result.finishes(forRoom: kept).floor == plank)
        #expect(result.finishes(forRoom: kept).wallOverrides == [
            WallFaceFinish(face: faceA, finish: paint), WallFaceFinish(face: faceB, finish: plain),
        ])
        #expect(result.room(id: other) == removed)
        #expect(result.applying([change]) == result)
    }

    @Test func aCopyBeyondTheRoomLimitIsSkipped() {
        let rooms = (0..<FinishesLimits.maxRooms).map { index in
            RoomFinishes(roomID: index == 0 ? kept : UUID(), floor: plank)
        }
        let document = FinishesDocument(rooms: rooms)
        let result = document.applying([.roomSplit(roomID: kept, newRoomID: other)])
        #expect(result == document)
    }
}

@MainActor
@Suite("FinishesEditorViewModel plan edits")
struct FinishesPlanEditViewModelTests {
    let harness = FinishesHarness()
    let newRoom = UUID()

    private var split: [PlanEditFinishChange] {
        [.roomSplit(roomID: FinishesHarness.roomA, newRoomID: newRoom)]
    }

    @Test func aSplitIsSavedOnceWithoutAnUndoStep() async {
        harness.finishes.setDocument(
            FinishesDocument(rooms: [RoomFinishes(roomID: FinishesHarness.roomA, floor: FinishSpec(kind: .plank))]),
            inScanFolder: harness.folder
        )
        let model = await harness.loaded()

        model.applyPlanEdit(split)
        await harness.finish(model)

        #expect(model.document.room(id: newRoom)?.floor == FinishSpec(kind: .plank))
        #expect(harness.stored == model.document)
        #expect(harness.finishes.saveCount == 1)
        #expect(!model.canUndo)
    }

    @Test func undoingAnEarlierEditKeepsTheMigratedRoom() async {
        let model = await harness.loaded()
        model.setFinish(FinishSpec(kind: .plank), for: .floor)
        model.setFinish(FinishSpec(kind: .paint), for: .ceiling)

        model.applyPlanEdit(split)
        model.undo()

        #expect(model.document.finishes(forRoom: newRoom).floor == FinishSpec(kind: .plank))
        #expect(model.document.finishes(forRoom: FinishesHarness.roomA).ceiling == nil)
        model.redo()
        #expect(model.document.finishes(forRoom: FinishesHarness.roomA).ceiling == FinishSpec(kind: .paint))
        #expect(!model.canRedo)
        await harness.finish(model)
    }

    @Test func aSplitWhileRedoIsAvailableKeepsTheRedoSteps() async {
        let plank = FinishSpec(kind: .plank)
        let paint = FinishSpec(kind: .paint)
        let roomA = FinishesHarness.roomA
        let model = await harness.loaded()
        model.setFinish(plank, for: .floor)
        model.setFinish(paint, for: .ceiling)
        model.setFinish(paint, for: .wallDefault)
        model.undo()
        model.undo()

        model.applyPlanEdit(split)

        #expect(model.canRedo)
        #expect(model.document.finishes(forRoom: newRoom).floor == plank)
        #expect(model.document.finishes(forRoom: roomA).ceiling == nil)

        // The redo steps come back in the order they were undone.
        model.redo()
        #expect(model.document.finishes(forRoom: roomA).ceiling == paint)
        #expect(model.document.finishes(forRoom: roomA).wallDefault == nil)
        #expect(model.document.finishes(forRoom: newRoom).floor == plank)
        #expect(model.canRedo)

        model.redo()
        #expect(model.document.finishes(forRoom: roomA).wallDefault == paint)
        #expect(model.document.finishes(forRoom: newRoom).floor == plank)
        #expect(!model.canRedo)
        await harness.finish(model)
    }

    @Test func wallFinishesStayOnTheirWallAfterAPlanChange() async {
        let roomA = FinishesHarness.roomA
        let wall1 = FinishesHarness.wall1
        // The measurement follows the plan: wall 1 is 4 m in the empty plan the harness
        // starts with and 5 m in every other plan.
        let model = harness.model(measure: { plan, options in
            let length: Double = plan.rooms.isEmpty ? 4 : 5
            let face = FinishesHarness.face(wall1, roomID: roomA, length: length, height: options.assumedWallHeight)
            return PlanSurfaceReport(rooms: [
                RoomSurfaceMeasurement(
                    roomID: roomA, name: "Living room", floorArea: 12, perimeter: 14, faces: [face]
                ),
            ])
        })
        await model.load()
        model.setFinish(FinishSpec(kind: .paint), for: .wallFace(wall1))
        #expect(model.report.rooms.first?.faces.first?.length == 4)

        model.planDidChange(.roomTestStudio())

        // Measured again for the new plan, and the finish is still on the same face.
        #expect(model.report.rooms.first?.faces.first?.face == wall1)
        #expect(model.report.rooms.first?.faces.first?.length == 5)
        #expect(model.selectedRoomID == roomA)
        #expect(model.finish(for: .wallFace(wall1)) == FinishSpec(kind: .paint))
        await harness.finish(model)
    }

    @Test func aSplitBeforeTheFinishesAreLoadedIsAppliedAfterTheLoad() async {
        harness.finishes.setDocument(
            FinishesDocument(rooms: [RoomFinishes(roomID: FinishesHarness.roomA, floor: FinishSpec(kind: .plank))]),
            inScanFolder: harness.folder
        )
        let model = harness.model()

        model.applyPlanEdit(split)
        #expect(model.document == .empty)

        await model.load()
        await harness.finish(model)

        #expect(model.document.room(id: newRoom)?.floor == FinishSpec(kind: .plank))
        #expect(harness.stored == model.document)
        #expect(harness.finishes.saveCount == 1)
        #expect(!model.canUndo)
        // Kept changes are applied once.
        #expect(model.pendingPlanEdits.isEmpty)
    }

    @Test func nothingIsWrittenWhileTheFinishesAreNotLoaded() async {
        let model = harness.model()

        model.applyPlanEdit(split)
        await harness.finish(model)

        #expect(model.document == .empty)
        #expect(harness.finishes.saveCount == 0)
    }
}

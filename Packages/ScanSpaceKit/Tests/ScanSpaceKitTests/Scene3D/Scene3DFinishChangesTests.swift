import Foundation
import Testing
@testable import ScanSpaceKit

private func finishChangesID(_ value: UInt8) -> UUID {
    UUID(uuid: (value, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 81))
}

private let finishChangesRed = Scene3DSurfaceLook(color: FurnitureColor(red: 0.8, green: 0.1, blue: 0.1))
private let finishChangesBlue = Scene3DSurfaceLook(color: FurnitureColor(red: 0.1, green: 0.2, blue: 0.8))

private func finishChangesKey(_ wall: UInt8, _ side: WallSide) -> Scene3DWallFaceKey {
    Scene3DWallFaceKey(wallID: finishChangesID(wall), side: side)
}

@Suite("Scene3DFinishChanges")
struct Scene3DFinishChangesTests {
    @Test("equal finishes have no changes")
    func equalFinishes() {
        let finishes = Scene3DFinishes(
            wallFaces: [finishChangesKey(1, .left): finishChangesRed],
            floors: [finishChangesID(2): finishChangesBlue],
            ceilings: [finishChangesID(2): Scene3DCeiling(height: 2.5, look: finishChangesRed)]
        )
        #expect(Scene3DFinishChanges(from: finishes, to: finishes).isEmpty)
        #expect(Scene3DFinishChanges(from: .none, to: .none).isEmpty)
    }

    @Test("a wall is reported once whichever of its sides was added, removed or changed")
    func changedWalls() {
        let old = Scene3DFinishes(wallFaces: [
            finishChangesKey(1, .left): finishChangesRed,
            finishChangesKey(1, .right): finishChangesRed,
            finishChangesKey(2, .left): finishChangesRed,
            finishChangesKey(3, .left): finishChangesRed,
        ])
        let new = Scene3DFinishes(wallFaces: [
            // Wall 1: both sides changed. Wall 2: untouched. Wall 3: moved to its other
            // side. Wall 4: new.
            finishChangesKey(1, .left): finishChangesBlue,
            finishChangesKey(1, .right): finishChangesBlue,
            finishChangesKey(2, .left): finishChangesRed,
            finishChangesKey(3, .right): finishChangesRed,
            finishChangesKey(4, .left): finishChangesRed,
        ])
        let changes = Scene3DFinishChanges(from: old, to: new)
        #expect(changes.wallIDs == [finishChangesID(1), finishChangesID(3), finishChangesID(4)])
        #expect(changes.floorRoomIDs.isEmpty)
        #expect(!changes.hasCeilingChanges)
        #expect(!changes.isEmpty)
    }

    @Test("floors are reported when added, removed or changed")
    func changedFloors() {
        let old = Scene3DFinishes(floors: [
            finishChangesID(1): finishChangesRed, finishChangesID(2): finishChangesRed, finishChangesID(3): finishChangesRed,
        ])
        let new = Scene3DFinishes(floors: [
            finishChangesID(1): finishChangesRed, finishChangesID(2): finishChangesBlue, finishChangesID(4): finishChangesRed,
        ])
        let changes = Scene3DFinishChanges(from: old, to: new)
        #expect(changes.floorRoomIDs == [finishChangesID(2), finishChangesID(3), finishChangesID(4)])
        #expect(changes.wallIDs.isEmpty)
        #expect(!changes.hasCeilingChanges)
    }

    @Test("ceilings are split into added, removed and changed (look or height)")
    func changedCeilings() {
        let old = Scene3DFinishes(ceilings: [
            finishChangesID(1): Scene3DCeiling(height: 2.5, look: finishChangesRed),
            finishChangesID(2): Scene3DCeiling(height: 2.5, look: finishChangesRed),
            finishChangesID(3): Scene3DCeiling(height: 2.5, look: finishChangesRed),
            finishChangesID(4): Scene3DCeiling(height: 2.5, look: finishChangesRed),
        ])
        let new = Scene3DFinishes(ceilings: [
            finishChangesID(1): Scene3DCeiling(height: 2.5, look: finishChangesRed),
            finishChangesID(2): Scene3DCeiling(height: 2.5, look: finishChangesBlue),
            finishChangesID(3): Scene3DCeiling(height: 2.8, look: finishChangesRed),
            finishChangesID(5): Scene3DCeiling(height: 2.5, look: finishChangesRed),
        ])
        let changes = Scene3DFinishChanges(from: old, to: new)
        #expect(changes.addedCeilings == [finishChangesID(5)])
        #expect(changes.removedCeilings == [finishChangesID(4)])
        #expect(changes.changedCeilings == [finishChangesID(2), finishChangesID(3)])
        #expect(changes.hasCeilingChanges)
        #expect(changes.wallIDs.isEmpty)
        #expect(changes.floorRoomIDs.isEmpty)
    }

    @Test("clearing every finish reports everything that had one")
    func clearing() {
        let old = Scene3DFinishes(
            wallFaces: [finishChangesKey(1, .left): finishChangesRed],
            floors: [finishChangesID(2): finishChangesBlue],
            ceilings: [finishChangesID(3): Scene3DCeiling(height: 2.5, look: finishChangesRed)]
        )
        let changes = Scene3DFinishChanges(from: old, to: .none)
        #expect(changes.wallIDs == [finishChangesID(1)])
        #expect(changes.floorRoomIDs == [finishChangesID(2)])
        #expect(changes.removedCeilings == [finishChangesID(3)])
    }
}

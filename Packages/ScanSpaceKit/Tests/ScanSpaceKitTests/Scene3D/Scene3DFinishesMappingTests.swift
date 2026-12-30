import Foundation
import Testing
@testable import ScanSpaceKit

private func finishesMappingID(_ value: UInt8) -> UUID {
    UUID(uuid: (value, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 80))
}

private let finishesMappingRoomA = finishesMappingID(1)
private let finishesMappingRoomB = finishesMappingID(2)
/// The partition between the rooms: its right side looks into A, its left side into B.
private let finishesMappingPartition = finishesMappingID(10)
private let finishesMappingOuterWall = finishesMappingID(11)

private let finishesMappingRed = FurnitureColor(red: 0.8, green: 0.1, blue: 0.1)
private let finishesMappingBlue = FurnitureColor(red: 0.1, green: 0.2, blue: 0.8)

private func finishesMappingFace(
    _ face: WallFaceRef, roomID: UUID?, height: Double = 2.5
) -> WallFaceMeasurement {
    WallFaceMeasurement(
        face: face, roomID: roomID, start: PlanPoint(x: 0, z: 0), end: PlanPoint(x: 3, z: 0), length: 3, height: height
    )
}

/// Room A: the partition's right side (2.5 m high) and the outer wall's right side (2.7 m
/// high). Room B: the partition's left side. Built by hand, so the test does not depend on
/// `SurfaceAreaEngine`.
private func finishesMappingReport() -> PlanSurfaceReport {
    PlanSurfaceReport(rooms: [
        RoomSurfaceMeasurement(
            roomID: finishesMappingRoomA, name: "A", floorArea: 12, perimeter: 14,
            faces: [
                finishesMappingFace(.wall(id: finishesMappingPartition, side: .right), roomID: finishesMappingRoomA),
                finishesMappingFace(
                    .wall(id: finishesMappingOuterWall, side: .right), roomID: finishesMappingRoomA, height: 2.7
                ),
            ]
        ),
        RoomSurfaceMeasurement(
            roomID: finishesMappingRoomB, name: "B", floorArea: 9, perimeter: 12,
            faces: [finishesMappingFace(.wall(id: finishesMappingPartition, side: .left), roomID: finishesMappingRoomB)]
        ),
    ])
}

/// The look of room A's floor finished with `spec`.
private func finishesMappingFloorLook(of spec: FinishSpec) -> Scene3DSurfaceLook? {
    let document = FinishesDocument.empty.setting(spec, for: .floor, inRoom: finishesMappingRoomA)
    return Scene3DFinishes.make(document: document, report: finishesMappingReport()).floors[finishesMappingRoomA]
}

@Suite("Scene3DFinishes mapping")
struct Scene3DFinishesMappingTests {
    private let partitionRight = Scene3DWallFaceKey(wallID: finishesMappingPartition, side: .right)
    private let partitionLeft = Scene3DWallFaceKey(wallID: finishesMappingPartition, side: .left)
    private let outerRight = Scene3DWallFaceKey(wallID: finishesMappingOuterWall, side: .right)

    @Test("no choices give no looks")
    func emptyDocument() {
        let finishes = Scene3DFinishes.make(document: .empty, report: finishesMappingReport())
        #expect(finishes == Scene3DFinishes.none)
    }

    @Test("the room default covers its faces and an override beats it")
    func overrideBeatsDefault() {
        let document = FinishesDocument.empty
            .setting(FinishSpec(kind: .paint, color: finishesMappingRed), for: .wallDefault, inRoom: finishesMappingRoomA)
            .setting(
                FinishSpec(kind: .wallpaper, color: finishesMappingBlue),
                for: .wallFace(.wall(id: finishesMappingPartition, side: .right)), inRoom: finishesMappingRoomA
            )
        let finishes = Scene3DFinishes.make(document: document, report: finishesMappingReport())

        #expect(Set(finishes.wallFaces.keys) == [partitionRight, outerRight])
        #expect(finishes.wallFaces[partitionRight]?.color == finishesMappingBlue)
        #expect(finishes.wallFaces[partitionRight]?.pattern == .plain)
        #expect(finishes.wallFaces[outerRight]?.color == finishesMappingRed)
        #expect(finishes.wallFaces[outerRight]?.pattern == .plain)
        #expect(finishes.floors.isEmpty)
        #expect(finishes.ceilings.isEmpty)
    }

    @Test("an override of kind noFinish switches the default off for that face")
    func noFinishSwitchesDefaultOff() {
        let document = FinishesDocument.empty
            .setting(FinishSpec(kind: .paint, color: finishesMappingRed), for: .wallDefault, inRoom: finishesMappingRoomA)
            .setting(
                FinishSpec(kind: .noFinish),
                for: .wallFace(.wall(id: finishesMappingPartition, side: .right)), inRoom: finishesMappingRoomA
            )
            .setting(FinishSpec(kind: .noFinish), for: .floor, inRoom: finishesMappingRoomA)
            .setting(FinishSpec(kind: .noFinish), for: .ceiling, inRoom: finishesMappingRoomA)
        let finishes = Scene3DFinishes.make(document: document, report: finishesMappingReport())

        #expect(Set(finishes.wallFaces.keys) == [outerRight])
        #expect(finishes.floors.isEmpty)
        #expect(finishes.ceilings.isEmpty)
    }

    @Test("the two sides of a partition follow their own rooms")
    func partitionSidesDiffer() {
        let document = FinishesDocument.empty
            .setting(FinishSpec(kind: .paint, color: finishesMappingRed), for: .wallDefault, inRoom: finishesMappingRoomA)
            .setting(FinishSpec(kind: .paint, color: finishesMappingBlue), for: .wallDefault, inRoom: finishesMappingRoomB)
        let finishes = Scene3DFinishes.make(document: document, report: finishesMappingReport())

        #expect(finishes.wallFaces[partitionRight]?.color == finishesMappingRed)
        #expect(finishes.wallFaces[partitionLeft]?.color == finishesMappingBlue)
    }

    /// Metres of one side beside room A and beside room B.
    struct SharedSideCase: Sendable {
        var lengthA: Double
        var lengthB: Double
        var showsRoomA: Bool
    }

    @Test("a side shared by two rooms shows the room with the longest part", arguments: [
        SharedSideCase(lengthA: 2, lengthB: 3, showsRoomA: false),
        SharedSideCase(lengthA: 3, lengthB: 2, showsRoomA: true),
        // Equal parts: the first room.
        SharedSideCase(lengthA: 2, lengthB: 2, showsRoomA: true),
    ])
    func sharedSide(_ testCase: SharedSideCase) {
        let side = WallFaceRef.wall(id: finishesMappingPartition, side: .right)
        var partA = finishesMappingFace(side, roomID: finishesMappingRoomA)
        partA.length = testCase.lengthA
        var partB = finishesMappingFace(side, roomID: finishesMappingRoomB)
        partB.length = testCase.lengthB
        let report = PlanSurfaceReport(rooms: [
            RoomSurfaceMeasurement(
                roomID: finishesMappingRoomA, name: "A", floorArea: 12, perimeter: 14, faces: [partA]
            ),
            RoomSurfaceMeasurement(
                roomID: finishesMappingRoomB, name: "B", floorArea: 9, perimeter: 12, faces: [partB]
            ),
        ])
        let red = FinishSpec(kind: .paint, color: finishesMappingRed)
        let blue = FinishSpec(kind: .paint, color: finishesMappingBlue)
        let onlyA = FinishesDocument.empty.setting(red, for: .wallDefault, inRoom: finishesMappingRoomA)
        let both = onlyA.setting(blue, for: .wallDefault, inRoom: finishesMappingRoomB)

        let shown = Scene3DFinishes.make(document: both, report: report)
        let shownForA = Scene3DFinishes.make(document: onlyA, report: report)

        let expected = testCase.showsRoomA ? finishesMappingRed : finishesMappingBlue
        #expect(shown.wallFaces[partitionRight]?.color == expected)
        // The main room has no finish: the side keeps its standard look.
        #expect(shownForA.wallFaces.isEmpty == !testCase.showsRoomA)
    }

    @Test("dangling room and wall ids, and the walls without a room, produce nothing")
    func danglingIDs() {
        let paint = FinishSpec(kind: .paint, color: finishesMappingRed)
        let missingRoom = finishesMappingID(99)
        let missingWall = WallFaceRef.wall(id: finishesMappingID(98), side: .left)
        let document = FinishesDocument.empty
            .setting(paint, for: .wallDefault, inRoom: missingRoom)
            .setting(FinishSpec(kind: .plank), for: .floor, inRoom: missingRoom)
            .setting(paint, for: .ceiling, inRoom: missingRoom)
            .setting(paint, for: .wallFace(missingWall), inRoom: finishesMappingRoomA)
        let looseWalls = RoomSurfaceMeasurement(
            roomID: nil, name: "Other walls", floorArea: 0, perimeter: 3,
            faces: [finishesMappingFace(.wall(id: finishesMappingID(12), side: .left), roomID: nil)]
        )
        var report = finishesMappingReport()
        report.rooms.append(looseWalls)

        let finishes = Scene3DFinishes.make(document: document, report: report)
        #expect(finishes == Scene3DFinishes.none)
    }

    @Test("edges of a room without walls are skipped; its floor and ceiling are not")
    func roomEdgesAreSkipped() {
        let paint = FinishSpec(kind: .paint, color: finishesMappingRed)
        let edge = WallFaceRef.roomEdge(roomID: finishesMappingRoomA, index: 0)
        let report = PlanSurfaceReport(rooms: [RoomSurfaceMeasurement(
            roomID: finishesMappingRoomA, name: "A", floorArea: 12, perimeter: 14,
            faces: [finishesMappingFace(edge, roomID: finishesMappingRoomA)], usesAssumedHeight: true
        )])
        let document = FinishesDocument.empty
            .setting(paint, for: .wallDefault, inRoom: finishesMappingRoomA)
            .setting(paint, for: .ceiling, inRoom: finishesMappingRoomA)
            .setting(FinishSpec(kind: .plank), for: .floor, inRoom: finishesMappingRoomA)

        let finishes = Scene3DFinishes.make(document: document, report: report)
        #expect(finishes.wallFaces.isEmpty)
        #expect(Set(finishes.floors.keys) == [finishesMappingRoomA])
        #expect(Set(finishes.ceilings.keys) == [finishesMappingRoomA])
    }

    @Test("a ceiling hangs at the highest face, or at the assumed height without faces")
    func ceilingHeight() {
        let paint = FinishSpec(kind: .paint, color: finishesMappingBlue)
        var document = FinishesDocument.empty.setting(paint, for: .ceiling, inRoom: finishesMappingRoomA)
        document.assumedWallHeight = 3.1

        // The faces of room A are 2.5 m and 2.7 m high.
        let measured = Scene3DFinishes.make(document: document, report: finishesMappingReport())
        #expect(measured.ceilings[finishesMappingRoomA]?.height == Double(2.7))
        #expect(measured.ceilings[finishesMappingRoomA]?.look.color == finishesMappingBlue)

        let bare = PlanSurfaceReport(rooms: [RoomSurfaceMeasurement(
            roomID: finishesMappingRoomA, name: "A", floorArea: 12, perimeter: 14, faces: []
        )])
        let assumed = Scene3DFinishes.make(document: document, report: bare)
        #expect(assumed.ceilings[finishesMappingRoomA]?.height == Double(3.1))
    }

    @Test("tile patterns keep the piece size and set the bond", arguments: TilePattern.allCases)
    func tilePatterns(pattern: TilePattern) {
        let parameters = TileParameters(pieceWidth: 0.2, pieceLength: 0.4, pattern: pattern)
        let look = finishesMappingFloorLook(of: FinishSpec(product: .tile(parameters), color: finishesMappingRed))
        let isStaggered = pattern == .brick || pattern == .herringbone
        let isDiagonal = pattern == .diagonal
        let expected = Scene3DSurfacePattern.tiles(
            width: 0.2, length: 0.4, isStaggered: isStaggered, isDiagonal: isDiagonal
        )
        #expect(look?.pattern == expected)
        #expect(look?.color == finishesMappingRed)
    }

    @Test("plank flooring has a fixed display size", arguments: PlankPattern.allCases)
    func plankPatterns(pattern: PlankPattern) {
        let look = finishesMappingFloorLook(of: FinishSpec(product: .plank(PlankParameters(pattern: pattern))))
        let expected = Scene3DSurfacePattern.planks(
            width: Scene3DFinishes.plankDisplayWidth,
            length: Scene3DFinishes.plankDisplayLength,
            isDiagonal: pattern == .diagonal
        )
        #expect(look?.pattern == expected)
    }

    @Test("skirting is not shown in 3D")
    func skirtingIsNotShown() {
        let document = FinishesDocument.empty
            .setting(FinishSpec(kind: .skirting), for: .skirting, inRoom: finishesMappingRoomA)
        let finishes = Scene3DFinishes.make(document: document, report: finishesMappingReport())
        #expect(finishes.isEmpty)
    }
}

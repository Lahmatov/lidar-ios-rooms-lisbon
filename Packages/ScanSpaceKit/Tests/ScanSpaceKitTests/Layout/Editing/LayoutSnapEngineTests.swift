import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Layout snap engine")
struct LayoutSnapEngineTests {
    typealias Support = SnapTestSupport

    private func snapRun(
        _ position: PlanPoint,
        rotation: Double = 0,
        size: SIMD2<Double> = SnapTestSupport.snapItemSize,
        context: LayoutSnapEngine.Context,
        settings: LayoutSnapSettings = .default
    ) -> (position: PlanPoint, guides: [SnapGuide]) {
        LayoutSnapEngine.snap(
            position: position, rotationDegrees: rotation, itemSize: size, context: context, settings: settings
        )
    }

    private func snapContext(_ plan: FloorPlan, others: [ResolvedPlacement] = []) -> LayoutSnapEngine.Context {
        LayoutSnapEngine.Context(plan: plan, others: others)
    }

    // MARK: Walls

    /// (start, expected) for a 1.0 × 0.5 m item 6 cm away from each wall of the 4 × 3 m room.
    static let rectangleCases: [(PlanPoint, PlanPoint)] = [
        (PlanPoint(x: 2, z: 0.31), PlanPoint(x: 2, z: 0.25)),
        (PlanPoint(x: 2, z: 2.69), PlanPoint(x: 2, z: 2.75)),
        (PlanPoint(x: 0.56, z: 1.5), PlanPoint(x: 0.5, z: 1.5)),
        (PlanPoint(x: 3.44, z: 1.5), PlanPoint(x: 3.5, z: 1.5)),
    ]

    @Test("an edge near a wall of a rectangular room snaps flush", arguments: 0..<4)
    func snapsFlushToEachWallOfARectangle(caseIndex: Int) {
        let (start, expected) = Self.rectangleCases[caseIndex]
        let result = snapRun(start, context: snapContext(Support.snapRectanglePlan()))
        #expect(Support.snapIsClose(result.position, expected))
        #expect(result.guides.count == 1)
        #expect(result.guides.first?.kind == .wall)
    }

    @Test("an edge sticking a little through a wall is pulled back flush")
    func snapsBackFromBehindTheWall() {
        let result = snapRun(PlanPoint(x: 2, z: 0.2), context: snapContext(Support.snapRectanglePlan()))
        #expect(Support.snapIsClose(result.position, PlanPoint(x: 2, z: 0.25)))
    }

    @Test("an item in a corner snaps to both walls, one per axis")
    func snapsToTwoWallsInACorner() {
        let result = snapRun(PlanPoint(x: 0.55, z: 0.32), context: snapContext(Support.snapRectanglePlan()))
        #expect(Support.snapIsClose(result.position, PlanPoint(x: 0.5, z: 0.25)))
        #expect(result.guides.map(\.kind) == [.wall, .wall])
    }

    @Test("edges snap to the inner and outer walls of an L-shaped room")
    func snapsInAnLShapedRoom() {
        let context = snapContext(Support.snapLShapedPlan())
        let besideInnerWall = snapRun(PlanPoint(x: 1.43, z: 3), context: context)
        #expect(Support.snapIsClose(besideInnerWall.position, PlanPoint(x: 1.5, z: 3)))

        let belowInnerWall = snapRun(PlanPoint(x: 3, z: 1.68), context: context)
        #expect(Support.snapIsClose(belowInnerWall.position, PlanPoint(x: 3, z: 1.75)))

        let atOuterWall = snapRun(PlanPoint(x: 0.57, z: 3), context: context)
        #expect(Support.snapIsClose(atOuterWall.position, PlanPoint(x: 0.5, z: 3)))
    }

    @Test("a wall only pulls an item lying alongside it")
    func ignoresAWallTheItemDoesNotFace() {
        // Near the line x = 2 of the inner wall, but beside the part of the room where
        // that line is open floor (z 0…2).
        let result = snapRun(PlanPoint(x: 1.44, z: 1.0), context: snapContext(Support.snapLShapedPlan()))
        #expect(Support.snapIsClose(result.position, PlanPoint(x: 1.44, z: 1.0)))
        #expect(result.guides.isEmpty)
    }

    @Test("a turned item parallel to a diagonal wall snaps flush to it")
    func snapsTurnedItemToADiagonalWall() {
        let half = 0.5.squareRoot()
        let normal = PlanPoint(x: half, z: half)
        let wallMiddle = PlanPoint(x: 3, z: 3)
        // Rotated 45°, the item's depth axis is the wall's normal; 5 cm away from the wall.
        let start = wallMiddle - normal * 0.30
        let expected = wallMiddle - normal * 0.25
        let result = snapRun(start, rotation: 45, context: snapContext(Support.snapDiagonalPlan()))
        #expect(Support.snapIsClose(result.position, expected))
        #expect(result.guides.first?.kind == .wall)
    }

    @Test("a turned item that is not parallel to a wall does not snap to it")
    func ignoresWallsThatAreNotParallel() {
        let result = snapRun(PlanPoint(x: 2, z: 0.4), rotation: 20, context: snapContext(Support.snapRectanglePlan()))
        #expect(Support.snapIsClose(result.position, PlanPoint(x: 2, z: 0.4)))
        #expect(result.guides.isEmpty)
    }

    @Test("an item slightly turned (within 5°) still snaps within the threshold")
    func snapsSlightlyTurnedItem() {
        let result = snapRun(PlanPoint(x: 2, z: 0.33), rotation: 3, context: snapContext(Support.snapRectanglePlan()))
        let footprint = LayoutMath.footprint(
            center: result.position, widthMeters: 1, depthMeters: 0.5, rotationDegrees: 3
        )
        let nearest = footprint.map(\.z).min() ?? .nan
        #expect(Support.snapIsClose(nearest, 0), "The corner nearest to the wall touches it")
        #expect(PlanGeometry.distance(result.position, PlanPoint(x: 2, z: 0.33)) <= 0.1)
    }

    // MARK: Threshold and switches

    @Test("snapping stops at the threshold")
    func respectsTheThreshold() {
        let context = snapContext(Support.snapRectanglePlan())
        let inside = snapRun(PlanPoint(x: 2, z: 0.349), context: context)
        #expect(Support.snapIsClose(inside.position, PlanPoint(x: 2, z: 0.25)))
        let outside = snapRun(PlanPoint(x: 2, z: 0.351), context: context)
        #expect(Support.snapIsClose(outside.position, PlanPoint(x: 2, z: 0.351)))
        #expect(outside.guides.isEmpty)

        let wider = LayoutSnapSettings(thresholdMeters: 0.2)
        let withWiderThreshold = snapRun(PlanPoint(x: 2, z: 0.4), context: context, settings: wider)
        #expect(Support.snapIsClose(withWiderThreshold.position, PlanPoint(x: 2, z: 0.25)))
    }

    @Test("switched-off snapping leaves the position alone")
    func respectsTheSwitches() {
        let other = Support.snapResolved(2, item: Support.snapItem(2), at: PlanPoint(x: 3.2, z: 1.0))
        let context = snapContext(Support.snapRectanglePlan(), others: [other])
        let nearWall = PlanPoint(x: 1.5, z: 0.31)
        let nearItem = PlanPoint(x: 1.5, z: 1.04)

        let noWalls = LayoutSnapSettings(snapsToWalls: false)
        #expect(Support.snapIsClose(snapRun(nearWall, context: context, settings: noWalls).position, nearWall))
        #expect(Support.snapIsClose(snapRun(nearItem, context: context, settings: noWalls).position, PlanPoint(x: 1.5, z: 1.0)))

        let noItems = LayoutSnapSettings(snapsToItems: false)
        #expect(Support.snapIsClose(snapRun(nearItem, context: context, settings: noItems).position, nearItem))
        #expect(Support.snapIsClose(snapRun(nearWall, context: context, settings: noItems).position, PlanPoint(x: 1.5, z: 0.25)))

        let off = snapRun(nearWall, context: context, settings: .off)
        #expect(Support.snapIsClose(off.position, nearWall))
        #expect(off.guides.isEmpty)
    }

    @Test("non-finite input is returned unchanged")
    func nonFiniteInput() {
        let context = snapContext(Support.snapRectanglePlan())
        let nan = snapRun(PlanPoint(x: .nan, z: 0.3), context: context)
        #expect(nan.position.x.isNaN)
        #expect(nan.guides.isEmpty)
        let badRotation = snapRun(PlanPoint(x: 2, z: 0.3), rotation: .infinity, context: context)
        #expect(badRotation.position == PlanPoint(x: 2, z: 0.3))
        let badSize = snapRun(PlanPoint(x: 2, z: 0.3), size: SIMD2<Double>(0, 0.5), context: context)
        #expect(badSize.position == PlanPoint(x: 2, z: 0.3))
        #expect(badSize.guides.isEmpty)
    }

    // MARK: Items

    @Test("an edge snaps in line with another item's edge")
    func snapsToAnItemEdge() {
        let table = Support.snapItem(2, widthCm: 50, depthCm: 50)
        let other = Support.snapResolved(2, item: table, at: PlanPoint(x: 3.5, z: 1.5))
        let context = LayoutSnapEngine.Context(plan: .empty, others: [other])
        let result = snapRun(PlanPoint(x: 2, z: 1.74), size: SIMD2<Double>(1.0, 0.9), context: context)

        #expect(Support.snapIsClose(result.position, PlanPoint(x: 2, z: 1.70)))
        #expect(result.guides.count == 1)
        let guide = result.guides.first
        #expect(guide?.kind == .itemEdge)
        #expect(guide.map { Support.snapIsClose($0.start, PlanPoint(x: 1.5, z: 1.25)) } == true)
        #expect(guide.map { Support.snapIsClose($0.end, PlanPoint(x: 3.75, z: 1.25)) } == true)
    }

    @Test("a centre snaps in line with another item's centre")
    func snapsToAnItemCentre() {
        let table = Support.snapItem(2, widthCm: 50, depthCm: 50)
        let other = Support.snapResolved(2, item: table, at: PlanPoint(x: 3.5, z: 1.5))
        let context = LayoutSnapEngine.Context(plan: .empty, others: [other])
        let result = snapRun(PlanPoint(x: 2, z: 1.53), size: SIMD2<Double>(1.0, 0.8), context: context)

        #expect(Support.snapIsClose(result.position, PlanPoint(x: 2, z: 1.5)))
        #expect(result.guides.map(\.kind) == [.itemCenter])
    }

    @Test("items far away or turned do not pull")
    func ignoresFarOrTurnedItems() {
        let table = Support.snapItem(2, widthCm: 50, depthCm: 50)
        let far = Support.snapResolved(2, item: table, at: PlanPoint(x: 6, z: 1.5))
        let turned = Support.snapResolved(3, item: table, at: PlanPoint(x: 3.5, z: 1.5), rotation: 30)
        let context = LayoutSnapEngine.Context(plan: .empty, others: [far, turned])
        let result = snapRun(PlanPoint(x: 2, z: 1.53), size: SIMD2<Double>(1.0, 0.8), context: context)
        #expect(Support.snapIsClose(result.position, PlanPoint(x: 2, z: 1.53)))
    }

    @Test("the nearest snap wins")
    func nearestWins() {
        // The wall is 8 cm away, the other item's top edge 3 cm.
        let other = Support.snapResolved(2, item: Support.snapItem(2), at: PlanPoint(x: 3.2, z: 0.30))
        let context = snapContext(Support.snapRectanglePlan(), others: [other])
        let result = snapRun(PlanPoint(x: 2, z: 0.33), context: context)
        #expect(Support.snapIsClose(result.position, PlanPoint(x: 2, z: 0.30)))
        #expect(result.guides.first?.kind != .wall)
    }

    @Test("a wall beats an item at the same distance")
    func wallWinsATie() {
        // Wall and the other item's top edge (z = 0) are both 6 cm away.
        let other = Support.snapResolved(2, item: Support.snapItem(2), at: PlanPoint(x: 3.2, z: 0.25))
        let context = snapContext(Support.snapRectanglePlan(), others: [other])
        let result = snapRun(PlanPoint(x: 2, z: 0.31), context: context)
        #expect(Support.snapIsClose(result.position, PlanPoint(x: 2, z: 0.25)))
        #expect(result.guides.first?.kind == .wall)
    }

    // MARK: Context

    @Test("interior walls offer both faces, outline walls only the outline")
    func wallFacesOfAPlan() {
        let faces = LayoutSnapEngine.wallFaces(in: Support.snapInteriorWallPlan())
        // Four outline edges plus two faces of the interior wall.
        #expect(faces.count == 6)
        let corners = Support.snapPoints([(0, 0), (4, 0), (4, 3), (0, 3)])
        let outline = faces.filter { corners.contains($0.start) && corners.contains($0.end) }
        #expect(outline.count == 4)
        // Items stand on the room's side of its outline.
        for face in outline {
            let middle = PlanGeometry.point(atFraction: 0.5, from: face.start, to: face.end)
            let toCenter = PlanPoint(x: 2, z: 1.5) - middle
            #expect(face.standingSide.map { PlanGeometry.dot($0, toCenter) > 0 } == true)
        }
        let interior = faces.filter { !outline.contains($0) }
        #expect(interior.count == 2)
        let interiorSides = interior.compactMap(\.standingSide)
        #expect(interiorSides.count == 2)
        let xs = interior.map(\.start.x).sorted()
        #expect(xs.count == 2 && Support.snapIsClose(xs[0], 1.95) && Support.snapIsClose(xs[1], 2.05))
    }

    @Test("an item beside an interior wall snaps to its face, not its centre line")
    func snapsToAnInteriorWallFace() {
        let context = snapContext(Support.snapInteriorWallPlan())
        // A 0.5 × 1.0 m item (turned 90°: width along z) left of the wall at x = 2.
        let result = snapRun(PlanPoint(x: 1.65, z: 0.75), rotation: 90, context: context)
        #expect(Support.snapIsClose(result.position, PlanPoint(x: 1.70, z: 0.75)))
    }

    @Test("an item snaps to its own room's outline, not to the other side of the partition")
    func staysOnItsSideOfThePartition() {
        let plan = FloorPlan(rooms: [
            FloorPlan.Room(
                id: RoomTestIDs.id(1), name: "A", polygon: Support.snapPoints([(0, 0), (4, 0), (4, 3), (0, 3)])
            ),
            // The other winding, so both signs of the area are covered.
            FloorPlan.Room(
                id: RoomTestIDs.id(2), name: "B", polygon: Support.snapPoints([(4.12, 0), (4.12, 3), (8, 3), (8, 0)])
            ),
        ])
        // Right edge at x = 4.07: 7 cm past A's outline, 5 cm before B's.
        let fromA = snapRun(PlanPoint(x: 3.57, z: 1.5), context: snapContext(plan))
        #expect(Support.snapIsClose(fromA.position, PlanPoint(x: 3.5, z: 1.5)))
        // From B: left edge at x = 4.05.
        let fromB = snapRun(PlanPoint(x: 4.55, z: 1.5), context: snapContext(plan))
        #expect(Support.snapIsClose(fromB.position, PlanPoint(x: 4.62, z: 1.5)))
    }
}

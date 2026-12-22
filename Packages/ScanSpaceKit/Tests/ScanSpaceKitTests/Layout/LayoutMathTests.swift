import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("LayoutMath")
struct LayoutMathTests {
    typealias Support = LayoutUITestSupport

    // MARK: Angles

    @Test("normalizedDegrees wraps into 0..<360", arguments: [
        (0.0, 0.0), (45.0, 45.0), (360.0, 0.0), (370.0, 10.0), (-10.0, 350.0), (-360.0, 0.0), (725.0, 5.0),
    ])
    func normalized(input: Double, expected: Double) {
        #expect(Support.isClose(LayoutMath.normalizedDegrees(input), expected))
    }

    @Test("normalizedDegrees maps non-finite input to 0", arguments: [Double.nan, .infinity, -.infinity])
    func normalizedNonFinite(input: Double) {
        #expect(LayoutMath.normalizedDegrees(input) == 0)
    }

    @Test("a tiny negative angle never becomes 360")
    func tinyNegative() {
        let result = LayoutMath.normalizedDegrees(-1e-14)
        #expect(result >= 0)
        #expect(result < 360)
    }

    @Test("snapping to 15° rounds to the nearest step and wraps", arguments: [
        (7.0, 0.0), (8.0, 15.0), (22.4, 15.0), (22.6, 30.0), (352.0, 345.0), (353.0, 0.0),
        (-7.0, 0.0), (-8.0, 345.0), (375.0, 15.0),
    ])
    func snapFine(input: Double, expected: Double) {
        #expect(Support.isClose(LayoutMath.snappedDegrees(input, snap: .fine), expected))
    }

    @Test("snapping to 90° rounds to the nearest right angle and wraps", arguments: [
        (44.0, 0.0), (46.0, 90.0), (134.0, 90.0), (136.0, 180.0), (314.0, 270.0), (316.0, 0.0),
        (-46.0, 270.0), (-44.0, 0.0), (450.0, 90.0),
    ])
    func snapRightAngle(input: Double, expected: Double) {
        #expect(Support.isClose(LayoutMath.snappedDegrees(input, snap: .rightAngle), expected))
    }

    @Test("snap off only normalises")
    func snapOff() {
        #expect(Support.isClose(LayoutMath.snappedDegrees(37.3, snap: .off), 37.3))
        #expect(Support.isClose(LayoutMath.snappedDegrees(-37.3, snap: .off), 322.7))
        #expect(LayoutMath.snappedDegrees(.nan, snap: .fine) == 0)
    }

    @Test("snap steps and titles")
    func snapSteps() {
        #expect(RotationSnap.off.stepDegrees == nil)
        #expect(RotationSnap.fine.stepDegrees == 15)
        #expect(RotationSnap.rightAngle.stepDegrees == 90)
        #expect(RotationSnap.allCases.map(\.title) == ["Free", "15°", "90°"])
    }

    // MARK: Footprints

    @Test("an unrotated footprint is axis aligned in (−w,−d), (+w,−d), (+w,+d), (−w,+d) order")
    func footprintUnrotated() {
        let corners = LayoutMath.footprint(
            center: PlanPoint(x: 2, z: 1), widthMeters: 2, depthMeters: 1, rotationDegrees: 0
        )
        let expected = [
            PlanPoint(x: 1, z: 0.5), PlanPoint(x: 3, z: 0.5), PlanPoint(x: 3, z: 1.5), PlanPoint(x: 1, z: 1.5),
        ]
        #expect(Support.isClose(corners, expected))
    }

    @Test("a 90° turn points the width axis up the plan (−z)")
    func footprintQuarterTurn() {
        let corners = LayoutMath.footprint(
            center: .zero, widthMeters: 2, depthMeters: 1, rotationDegrees: 90
        )
        // widthAxis(90°) = (0, −1), depthAxis(90°) = (1, 0).
        let expected = [
            PlanPoint(x: -0.5, z: 1), PlanPoint(x: -0.5, z: -1), PlanPoint(x: 0.5, z: -1), PlanPoint(x: 0.5, z: 1),
        ]
        #expect(Support.isClose(corners, expected))
    }

    @Test("footprints match FloorPlan.ExistingObject for any rotation", arguments: [0.0, 15.0, 30.0, 90.0, 137.0, 270.0, -45.0])
    func footprintMatchesExistingObject(rotation: Double) {
        let center = PlanPoint(x: 1.25, z: -0.75)
        let object = FloorPlan.ExistingObject(
            category: PlanObjectCategory.sofa, center: center, width: 2, depth: 0.9, height: 0.8,
            rotationDegrees: rotation
        )
        let corners = LayoutMath.footprint(
            center: center, widthMeters: 2, depthMeters: 0.9, rotationDegrees: rotation
        )
        #expect(Support.isClose(corners, object.footprint))
    }

    @Test("footprint(of:item:) uses the item's size in metres and the placement's pose")
    func footprintOfPlacement() {
        let sofa = Support.sofa()
        let placement = Support.placement(1, item: sofa, at: PlanPoint(x: 3, z: 2), rotation: 30)
        let expected = LayoutMath.footprint(
            center: PlanPoint(x: 3, z: 2), widthMeters: 2, depthMeters: 0.9, rotationDegrees: 30
        )
        #expect(Support.isClose(LayoutMath.footprint(of: placement, item: sofa), expected))
        #expect(Support.isClose(ResolvedPlacement(placement: placement, item: sofa).footprint, expected))
    }

    // MARK: Fronts

    @Test("front directions of an unrotated item", arguments: [
        (FurnitureFront.positiveZ, PlanPoint(x: 0, z: 1)),
        (FurnitureFront.negativeZ, PlanPoint(x: 0, z: -1)),
        (FurnitureFront.positiveX, PlanPoint(x: 1, z: 0)),
        (FurnitureFront.negativeX, PlanPoint(x: -1, z: 0)),
    ])
    func frontDirectionUnrotated(front: FurnitureFront, expected: PlanPoint) {
        #expect(Support.isClose(LayoutMath.frontDirection(of: front, rotationDegrees: 0), expected))
    }

    @Test("front directions turn with the item", arguments: [
        (FurnitureFront.positiveZ, PlanPoint(x: 1, z: 0)),
        (FurnitureFront.negativeZ, PlanPoint(x: -1, z: 0)),
        (FurnitureFront.positiveX, PlanPoint(x: 0, z: -1)),
        (FurnitureFront.negativeX, PlanPoint(x: 0, z: 1)),
    ])
    func frontDirectionQuarterTurn(front: FurnitureFront, expected: PlanPoint) {
        #expect(Support.isClose(LayoutMath.frontDirection(of: front, rotationDegrees: 90), expected))
    }

    @Test("the front edge is the footprint side the front direction points out of", arguments: FurnitureFront.allCases)
    func frontEdgeMatchesDirection(front: FurnitureFront) throws {
        let center = PlanPoint(x: 1, z: 2)
        for rotation in [0.0, 30.0, 90.0, 200.0] {
            let corners = LayoutMath.footprint(center: center, widthMeters: 2, depthMeters: 1, rotationDegrees: rotation)
            let edge = try #require(LayoutMath.frontEdge(of: corners, front: front))
            let sum = edge.start + edge.end
            let midpoint = sum * 0.5
            let outward = midpoint - center
            let direction = LayoutMath.frontDirection(of: front, rotationDegrees: rotation)
            let expectedDistance = front.localX != 0 ? 1.0 : 0.5
            #expect(Support.isClose(direction * expectedDistance, outward))
        }
    }

    @Test("front edge corners for each side of an unrotated box")
    func frontEdgeCorners() throws {
        let corners = LayoutMath.footprint(center: .zero, widthMeters: 2, depthMeters: 1, rotationDegrees: 0)
        let positiveZ = try #require(LayoutMath.frontEdge(of: corners, front: .positiveZ))
        #expect(Support.isClose(positiveZ.start, PlanPoint(x: -1, z: 0.5)))
        #expect(Support.isClose(positiveZ.end, PlanPoint(x: 1, z: 0.5)))
        let negativeX = try #require(LayoutMath.frontEdge(of: corners, front: .negativeX))
        #expect(Support.isClose(negativeX.start, PlanPoint(x: -1, z: -0.5)))
        #expect(Support.isClose(negativeX.end, PlanPoint(x: -1, z: 0.5)))
    }

    @Test("frontEdge needs four corners")
    func frontEdgeNeedsFourCorners() {
        #expect(LayoutMath.frontEdge(of: [], front: .positiveZ) == nil)
        #expect(LayoutMath.frontEdge(of: [.zero, .zero, .zero], front: .positiveZ) == nil)
    }

    // MARK: Hit testing

    @Test("contains checks the box in the item's own axes")
    func containsRotated() {
        let sofa = Support.sofa()
        let placement = Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 2), rotation: 90)
        // Turned by 90°, the 2 m width runs along z and the 0.9 m depth along x.
        #expect(LayoutMath.contains(PlanPoint(x: 2, z: 2.9), placement: placement, item: sofa))
        #expect(LayoutMath.contains(PlanPoint(x: 2.4, z: 2), placement: placement, item: sofa))
        #expect(!LayoutMath.contains(PlanPoint(x: 2.9, z: 2), placement: placement, item: sofa))
        #expect(!LayoutMath.contains(PlanPoint(x: 2, z: 3.1), placement: placement, item: sofa))
    }

    @Test("tolerance grows the box on every side")
    func containsTolerance() {
        let sofa = Support.sofa()
        let placement = Support.placement(1, item: sofa, at: .zero)
        let justOutside = PlanPoint(x: 1.05, z: 0)
        #expect(!LayoutMath.contains(justOutside, placement: placement, item: sofa))
        #expect(LayoutMath.contains(justOutside, placement: placement, item: sofa, tolerance: 0.1))
        #expect(!LayoutMath.contains(PlanPoint(x: 0, z: 0.6), placement: placement, item: sofa, tolerance: 0.1))
    }

    @Test("contains is false for non-finite input")
    func containsNonFinite() {
        let sofa = Support.sofa()
        let placement = Support.placement(1, item: sofa, at: .zero)
        #expect(!LayoutMath.contains(PlanPoint(x: .nan, z: 0), placement: placement, item: sofa))
        #expect(!LayoutMath.contains(.zero, placement: placement, item: sofa, tolerance: .infinity))
    }

    @Test("hit testing returns the topmost (last) placement")
    func hitTestTopmost() {
        let sofa = Support.sofa()
        let table = Support.table()
        let placements = [
            Support.resolved(1, item: sofa, at: PlanPoint(x: 1, z: 1)),
            Support.resolved(2, item: table, at: PlanPoint(x: 1.5, z: 1)),
        ]
        #expect(LayoutMath.hitTest(PlanPoint(x: 1.5, z: 1), in: placements) == RoomTestIDs.id(2))
        #expect(LayoutMath.hitTest(PlanPoint(x: 0.2, z: 1), in: placements) == RoomTestIDs.id(1))
        #expect(LayoutMath.hitTest(PlanPoint(x: 5, z: 5), in: placements) == nil)
        #expect(LayoutMath.hitTest(.zero, in: []) == nil)
    }

    @Test("hit testing honours rotation and tolerance")
    func hitTestRotationTolerance() {
        let sofa = Support.sofa()
        let placements = [Support.resolved(1, item: sofa, at: .zero, rotation: 90)]
        #expect(LayoutMath.hitTest(PlanPoint(x: 0, z: -0.95), in: placements) == RoomTestIDs.id(1))
        #expect(LayoutMath.hitTest(PlanPoint(x: 0.95, z: 0), in: placements) == nil)
        #expect(LayoutMath.hitTest(PlanPoint(x: 0.95, z: 0), in: placements, tolerance: 0.6) == RoomTestIDs.id(1))
    }

    // MARK: Moving

    @Test("a drag in view points moves the item by points / scale metres")
    func movedThroughFittedTransform() throws {
        let plan = FloorPlan.roomTestStudio()
        let bounds = try #require(plan.bounds)
        let transform = try #require(
            PlanLayout.ViewTransform.fit(bounds: bounds, in: CGSize(width: 400, height: 300), padding: 0)
        )
        // 4 m × 3 m (plus the sofa, inside) fills 400 × 300 points: 100 points per metre.
        #expect(Support.isClose(transform.scale, 100, tolerance: 1e-6))

        let start = PlanPoint(x: 2, z: 1.5)
        let moved = LayoutMath.moved(start, byViewTranslation: CGSize(width: 50, height: -100), transform: transform)
        #expect(Support.isClose(moved, PlanPoint(x: 2.5, z: 0.5), tolerance: 1e-6))

        // The same as mapping the start to the view, moving there and mapping back.
        let startView = transform.viewPoint(start)
        let endView = CGPoint(x: startView.x + 50, y: startView.y - 100)
        #expect(Support.isClose(transform.planPoint(endView), moved, tolerance: 1e-6))
    }

    @Test("an unusable transform or translation leaves the position alone")
    func movedUnusable() {
        let start = PlanPoint(x: 1, z: 2)
        let zeroScale = PlanLayout.ViewTransform(scale: 0, offset: .zero)
        let good = PlanLayout.ViewTransform(scale: 50, offset: .zero)
        #expect(LayoutMath.moved(start, byViewTranslation: CGSize(width: 10, height: 10), transform: zeroScale) == start)
        #expect(LayoutMath.moved(start, byViewTranslation: CGSize(width: CGFloat.nan, height: 0), transform: good) == start)
        #expect(LayoutMath.moved(start, byViewTranslation: .zero, transform: good) == start)
    }

    @Test("clamping keeps the position inside the bounds plus margin")
    func clamping() {
        let bounds = PlanBounds(minX: 0, minZ: 0, maxX: 4, maxZ: 3)
        #expect(LayoutMath.clamped(PlanPoint(x: 2, z: 1), to: bounds) == PlanPoint(x: 2, z: 1))
        #expect(LayoutMath.clamped(PlanPoint(x: -3, z: 9), to: bounds) == PlanPoint(x: 0, z: 3))
        #expect(LayoutMath.clamped(PlanPoint(x: -3, z: 9), to: bounds, margin: 0.5) == PlanPoint(x: -0.5, z: 3.5))
        #expect(LayoutMath.clamped(PlanPoint(x: 10, z: -10), to: bounds, margin: 1) == PlanPoint(x: 5, z: -1))
    }

    @Test("a negative margin larger than the bounds leaves the position alone")
    func clampingInvertedBounds() {
        let bounds = PlanBounds(minX: 0, minZ: 0, maxX: 1, maxZ: 1)
        #expect(LayoutMath.clamped(PlanPoint(x: 7, z: 7), to: bounds, margin: -2) == PlanPoint(x: 7, z: 7))
    }

    // MARK: Plan lookups

    @Test("roomID finds the room whose outline contains the point")
    func roomLookup() {
        let plan = Support.twoRoomPlan()
        #expect(LayoutMath.roomID(containing: PlanPoint(x: 1, z: 1), in: plan) == RoomTestIDs.room)
        #expect(LayoutMath.roomID(containing: PlanPoint(x: 5, z: 1), in: plan) == RoomTestIDs.id(2))
        #expect(LayoutMath.roomID(containing: PlanPoint(x: 9, z: 1), in: plan) == nil)
        #expect(LayoutMath.roomID(containing: .zero, in: .empty) == nil)
    }

    @Test("default position is the centre of the requested room, else the first room")
    func defaultPositionRooms() {
        let plan = Support.twoRoomPlan()
        #expect(Support.isClose(LayoutMath.defaultPosition(in: plan), PlanPoint(x: 2, z: 1.5)))
        #expect(Support.isClose(LayoutMath.defaultPosition(in: plan, roomID: RoomTestIDs.id(2)), PlanPoint(x: 5.5, z: 1.5)))
        #expect(Support.isClose(LayoutMath.defaultPosition(in: plan, roomID: UUID()), PlanPoint(x: 2, z: 1.5)))
    }

    @Test("default position falls back to the plan's centre, then the origin")
    func defaultPositionFallbacks() {
        let walls = FloorPlan.roomTestStudio().walls
        let wallsOnly = FloorPlan(walls: walls)
        #expect(Support.isClose(LayoutMath.defaultPosition(in: wallsOnly), PlanPoint(x: 2, z: 1.5)))
        #expect(LayoutMath.defaultPosition(in: .empty) == .zero)
    }

    // MARK: Resolving

    @Test("resolve keeps the layout's order and reports placements with deleted items")
    func resolveWithMissing() {
        let sofa = Support.sofa()
        let table = Support.table()
        let gone = FurnitureTestSupport.item(name: "Gone")
        let layout = FurnitureLayout(name: "A", placements: [
            Support.placement(1, item: table, at: .zero),
            Support.placement(2, item: gone, at: .zero),
            Support.placement(3, item: sofa, at: .zero),
        ])
        let catalog = FurnitureCatalog(userItems: [sofa], builtInItems: [table])

        let resolution = LayoutMath.resolve(layout, catalog: catalog)

        #expect(resolution.placements.map(\.id) == [RoomTestIDs.id(1), RoomTestIDs.id(3)])
        #expect(resolution.placements.map(\.item.id) == [table.id, sofa.id])
        #expect(resolution.missing.map(\.id) == [RoomTestIDs.id(2)])
    }

    @Test("resolve of an empty layout or catalog")
    func resolveEmpty() {
        let sofa = Support.sofa()
        #expect(LayoutMath.resolve(FurnitureLayout(name: "A"), catalog: .empty) == LayoutMath.Resolution())
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: .zero)])
        let resolution = LayoutMath.resolve(layout, catalog: .empty)
        #expect(resolution.placements.isEmpty)
        #expect(resolution.missing.count == 1)
    }

    @Test("a user override replaces the built-in item when resolving")
    func resolveUsesOverride() {
        let builtIn = Support.sofa()
        var edited = builtIn
        edited.widthCm = 150
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: builtIn, at: .zero)])
        let catalog = FurnitureCatalog(userItems: [edited], builtInItems: [builtIn])
        #expect(LayoutMath.resolve(layout, catalog: catalog).placements.first?.item.widthCm == 150)
    }

    // MARK: Turned plans and occupied places

    @Test("rotation steps count from the base angle", arguments: [
        (-30.0, RotationSnap.fine, 323.0), (-29.0, RotationSnap.fine, 338.0),
        (40.0, RotationSnap.rightAngle, 53.0), (12.5, RotationSnap.off, 12.5),
    ])
    func snappedFromABase(input: Double, snap: RotationSnap, expected: Double) {
        #expect(Support.isClose(LayoutMath.snappedDegrees(input, snap: snap, base: -37), expected))
    }

    @Test("default position in an L-shaped hall lies inside it, away from the walls")
    func defaultPositionInAConcaveRoom() {
        let polygon = [(0.0, 0.0), (5.0, 0.0), (5.0, 1.0), (1.0, 1.0), (1.0, 5.0), (0.0, 5.0)]
            .map { PlanPoint(x: $0.0, z: $0.1) }
        let plan = FloorPlan(rooms: [FloorPlan.Room(id: RoomTestIDs.room, name: "Hall", polygon: polygon)])

        let position = LayoutMath.defaultPosition(in: plan)

        #expect(PlanGeometry.contains(position, in: polygon))
        #expect(ValidatorGeometry.distance(from: position, toBoundaryOf: polygon) > 0.3)
    }

    @Test("default position moves aside while the place is taken")
    func defaultPositionAvoidsOccupiedPlaces() {
        let plan = Support.twoRoomPlan()
        let middle = PlanPoint(x: 2, z: 1.5)

        let second = LayoutMath.defaultPosition(in: plan, avoiding: [middle])
        let third = LayoutMath.defaultPosition(in: plan, avoiding: [middle, second])

        #expect(Support.isClose(second, PlanPoint(x: 2.3, z: 1.5)))
        #expect(Support.isClose(third, PlanPoint(x: 2, z: 1.8)))
        #expect(Support.isClose(LayoutMath.defaultPosition(in: plan, avoiding: [PlanPoint(x: 1, z: 1)]), middle))
    }
}

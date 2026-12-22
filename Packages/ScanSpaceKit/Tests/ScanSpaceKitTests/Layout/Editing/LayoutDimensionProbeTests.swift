import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Layout dimension probe")
struct LayoutDimensionProbeTests {
    typealias Support = SnapTestSupport

    private func snapLabels(
        center: PlanPoint,
        rotation: Double = 0,
        plan: FloorPlan = SnapTestSupport.snapRectanglePlan()
    ) -> [PlanDimensionLabel] {
        let footprint = LayoutMath.footprint(center: center, widthMeters: 1, depthMeters: 0.5, rotationDegrees: rotation)
        return LayoutDimensionProbe.dimensions(forFootprint: footprint, context: LayoutDimensionProbe.Context(plan: plan))
    }

    @Test("four free distances to the walls of a rectangular room")
    func fourDistancesInARectangle() {
        // Footprint x 1…2, z 0.75…1.25 in the 4 × 3 m room.
        let labels = snapLabels(center: PlanPoint(x: 1.5, z: 1))
        #expect(labels.count == 4)
        let distances = labels.map(\.distanceMeters)
        let expected: [Double] = [0.75, 2, 1.75, 1]
        #expect(distances.count == expected.count)
        #expect(zip(distances, expected).allSatisfy { Support.snapIsClose($0, $1) })
        // The first side (−depth, z = 0.75) measures up to the wall at z = 0.
        #expect(labels.first.map { Support.snapIsClose($0.start, PlanPoint(x: 1.5, z: 0.75)) } == true)
        #expect(labels.first.map { Support.snapIsClose($0.end, PlanPoint(x: 1.5, z: 0)) } == true)
    }

    @Test("a turned item measures along its own sides")
    func turnedItem() {
        // Turned 90°: the width runs along z, so the ±width sides face the z walls.
        let labels = snapLabels(center: PlanPoint(x: 2, z: 1.5), rotation: 90)
        let distances = labels.map(\.distanceMeters).sorted()
        let expected: [Double] = [1, 1, 1.75, 1.75]
        #expect(distances.count == 4)
        #expect(zip(distances, expected).allSatisfy { Support.snapIsClose($0, $1) })
    }

    @Test("a side flush against a wall reports zero")
    func flushSide() {
        let labels = snapLabels(center: PlanPoint(x: 2, z: 0.25))
        #expect(labels.count == 4)
        #expect(labels.first.map { Support.snapIsClose($0.distanceMeters, 0) } == true)
    }

    @Test("an item outside the room gets no labels, a side sticking out is skipped")
    func outsideTheRoom() {
        #expect(snapLabels(center: PlanPoint(x: 6, z: 1.5)).isEmpty)
        let protruding = snapLabels(center: PlanPoint(x: 3.8, z: 1.5))
        #expect(protruding.count == 3, "The +width side at x = 4.3 is outside the room")
    }

    @Test("rays stop at the nearer face of an interior wall")
    func interiorWallFace() {
        // Left of the interior wall (faces at x = 1.95 and 2.05), +width side at x = 1.
        let labels = snapLabels(center: PlanPoint(x: 0.5, z: 0.75), plan: Support.snapInteriorWallPlan())
        let towardWall = labels.first { $0.end.x > $0.start.x + 0.1 }
        #expect(towardWall.map { Support.snapIsClose($0.distanceMeters, 0.95) } == true)
    }

    @Test("an unusable footprint or a plan without rooms gives nothing")
    func degenerateInput() {
        let context = LayoutDimensionProbe.Context(plan: Support.snapRectanglePlan())
        #expect(LayoutDimensionProbe.dimensions(forFootprint: [], context: context).isEmpty)
        let nan = [PlanPoint(x: .nan, z: 0), PlanPoint(x: 1, z: 0), PlanPoint(x: 1, z: 1), PlanPoint(x: 0, z: 1)]
        #expect(LayoutDimensionProbe.dimensions(forFootprint: nan, context: context).isEmpty)
        #expect(snapLabels(center: PlanPoint(x: 1.5, z: 1), plan: .empty).isEmpty)
    }

    @Test("a ray misses segments it runs parallel to or that lie behind it")
    func rayHits() {
        let origin = PlanPoint(x: 0, z: 0)
        let east = PlanPoint(x: 1, z: 0)
        let ahead = LayoutDimensionProbe.rayHit(
            from: origin, direction: east, start: PlanPoint(x: 2, z: -1), end: PlanPoint(x: 2, z: 1)
        )
        #expect(ahead.map { Support.snapIsClose($0, 2) } == true)
        let behind = LayoutDimensionProbe.rayHit(
            from: origin, direction: east, start: PlanPoint(x: -2, z: -1), end: PlanPoint(x: -2, z: 1)
        )
        #expect(behind == nil)
        let parallel = LayoutDimensionProbe.rayHit(
            from: origin, direction: east, start: PlanPoint(x: 0, z: 1), end: PlanPoint(x: 3, z: 1)
        )
        #expect(parallel == nil)
        let beside = LayoutDimensionProbe.rayHit(
            from: origin, direction: east, start: PlanPoint(x: 2, z: 0.5), end: PlanPoint(x: 2, z: 1)
        )
        #expect(beside == nil)
    }
}

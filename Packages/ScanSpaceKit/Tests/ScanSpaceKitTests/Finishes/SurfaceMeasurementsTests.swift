import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Surface measurement values")
struct SurfaceMeasurementsTests {
    private func rect(_ x: ClosedRange<Double>, _ y: ClosedRange<Double>) -> SurfaceRect {
        SurfaceRect(minX: x.lowerBound, maxX: x.upperBound, minY: y.lowerBound, maxY: y.upperBound)
    }

    private func faceOpening(_ x: ClosedRange<Double>, _ y: ClosedRange<Double>) -> FaceOpening {
        FaceOpening(id: UUID(), kind: .window, rect: rect(x, y))
    }

    /// 4 x 2.5 m, gross 10 m².
    private func face(_ openings: [FaceOpening]) -> WallFaceMeasurement {
        WallFaceMeasurement(
            face: .wall(id: AreaPlanFixtures.northA, side: .right),
            roomID: AreaPlanFixtures.roomA,
            start: PlanPoint(x: 0, z: 0),
            end: PlanPoint(x: 4, z: 0),
            length: 4,
            height: 2.5,
            openings: openings
        )
    }

    // MARK: SurfaceSpan

    @Test("disjoint spans add up")
    func disjointSpans() {
        // 1 + 2 = 3, given out of order.
        let spans = [SurfaceSpan(lower: 3, upper: 5), SurfaceSpan(lower: 0, upper: 1)]

        #expect(AreaPlanFixtures.isClose(SurfaceSpan.unionLength(spans), 3))
    }

    @Test("nested and overlapping spans count once")
    func overlappingSpans() {
        let nested = [SurfaceSpan(lower: 0, upper: 4), SurfaceSpan(lower: 1, upper: 2)]
        let partial = [SurfaceSpan(lower: 0, upper: 2), SurfaceSpan(lower: 1.5, upper: 3)]
        // After a nested span the outer one still reaches to 4, so 3...5 only adds 1.
        let chained = nested + [SurfaceSpan(lower: 3, upper: 5)]

        #expect(AreaPlanFixtures.isClose(SurfaceSpan.unionLength(nested), 4))
        #expect(AreaPlanFixtures.isClose(SurfaceSpan.unionLength(partial), 3))
        #expect(AreaPlanFixtures.isClose(SurfaceSpan.unionLength(chained), 5))
    }

    @Test("empty, reversed and non-finite spans are ignored")
    func unusableSpans() {
        let spans = [
            SurfaceSpan(lower: 1, upper: 1),
            SurfaceSpan(lower: 3, upper: 2),
            SurfaceSpan(lower: Double.nan, upper: 2),
            SurfaceSpan(lower: 0, upper: Double.infinity),
        ]

        #expect(SurfaceSpan.unionLength([]) == 0.0)
        #expect(SurfaceSpan.unionLength(spans) == 0.0)
        #expect(AreaPlanFixtures.isClose(SurfaceSpan.unionLength(spans + [SurfaceSpan(lower: 0, upper: 2)]), 2))
    }

    // MARK: SurfaceRect

    @Test("disjoint rectangles add up")
    func disjointRects() {
        // 1 x 2 + 2 x 1 = 4.
        #expect(AreaPlanFixtures.isClose(SurfaceRect.unionArea([rect(0...1, 0...2), rect(2...4, 0...1)]), 4))
        // Above each other: 1 x 1 + 1 x 0.5 = 1.5.
        #expect(AreaPlanFixtures.isClose(SurfaceRect.unionArea([rect(0...1, 0...1), rect(0...1, 2...2.5)]), 1.5))
    }

    @Test("nested, repeated and partly overlapping rectangles count once")
    func overlappingRects() {
        let outer = rect(0...3, 0...2)

        #expect(AreaPlanFixtures.isClose(SurfaceRect.unionArea([outer, rect(1...2, 0.5...1)]), 6))
        #expect(AreaPlanFixtures.isClose(SurfaceRect.unionArea([outer, outer]), 6))
        // 2 x 2 + 2 x 2 - 1 x 1 = 7.
        #expect(AreaPlanFixtures.isClose(SurfaceRect.unionArea([rect(0...2, 0...2), rect(1...3, 1...3)]), 7))
    }

    @Test("unusable rectangles are ignored")
    func unusableRects() {
        let flat = rect(0...2, 1...1)
        let reversed = SurfaceRect(minX: 2, maxX: 1, minY: 0, maxY: 1)
        let notANumber = SurfaceRect(minX: Double.nan, maxX: 1, minY: 0, maxY: 1)
        let endless = SurfaceRect(minX: 0, maxX: Double.infinity, minY: 0, maxY: 1)

        #expect(SurfaceRect.unionArea([]) == 0.0)
        #expect(SurfaceRect.unionArea([flat, reversed, notANumber, endless]) == 0.0)
        #expect(AreaPlanFixtures.isClose(SurfaceRect.unionArea([flat, reversed, notANumber, rect(0...1, 0...1)]), 1))
        #expect(reversed.area == 0.0)
    }

    @Test("clipping keeps the part on the face")
    func clipping() {
        let partial = SurfaceRect(minX: -1, maxX: 5, minY: -0.5, maxY: 3)

        #expect(AreaPlanFixtures.isClose(partial.clipped(toWidth: 4, height: 2.5), x: 0...4, y: 0...2.5))
        #expect(rect(5...6, 0...1).clipped(toWidth: 4, height: 2.5) == nil)
        #expect(rect(4...6, 0...1).clipped(toWidth: 4, height: 2.5) == nil)
        #expect(rect(0...1, 0...1).clipped(toWidth: Double.nan, height: 2.5) == nil)
    }

    // MARK: Policies

    @Test("each policy deducts what it says")
    func policies() {
        // A 1 m² and a 0.5 m² opening in a 10 m² face.
        let measured = face([faceOpening(1...2, 1...2), faceOpening(3...3.5, 1...2)])

        #expect(AreaPlanFixtures.isClose(measured.netArea(policy: .deductAll), 8.5))
        #expect(AreaPlanFixtures.isClose(measured.netArea(policy: .doNotDeduct), 10))
        #expect(AreaPlanFixtures.isClose(measured.allOpeningsArea, 1.5))
        #expect(AreaPlanFixtures.isClose(measured.fullyDeductedArea, 8.5))
    }

    @Test("an opening exactly at the small-opening threshold is deducted")
    func ignoreSmallBoundary() {
        let measured = face([faceOpening(1...2, 1...2), faceOpening(3...3.5, 1...2)])
        let atThreshold = OpeningsPolicy(mode: .ignoreSmall, smallOpeningArea: 1)
        let above = OpeningsPolicy(mode: .ignoreSmall, smallOpeningArea: 1.001)
        let below = OpeningsPolicy(mode: .ignoreSmall, smallOpeningArea: 0.5)

        // Only the 1 m² opening; neither; both.
        #expect(AreaPlanFixtures.isClose(measured.netArea(policy: atThreshold), 9))
        #expect(AreaPlanFixtures.isClose(measured.netArea(policy: above), 10))
        #expect(AreaPlanFixtures.isClose(measured.netArea(policy: below), 8.5))
    }

    @Test("the deducted area never exceeds the face")
    func deductionIsBounded() {
        let measured = face([faceOpening(0...10, 0...10)])

        #expect(AreaPlanFixtures.isClose(measured.openingsArea(policy: .deductAll), 10))
        #expect(measured.netArea(policy: .deductAll) == 0.0)
    }

    // MARK: Skirting

    @Test("only openings that reach the floor interrupt the skirting")
    func floorLevelOpenings() {
        // Two overlapping doors (0.5...1.4 and 1.2...2.0: 1.5 m) and a window. A sill of
        // 1 cm still counts as floor level, 2 cm does not.
        let measured = face([
            faceOpening(0.5...1.4, 0...2.1), faceOpening(1.2...2, 0.01...2.1), faceOpening(2.5...3.5, 0.02...2),
        ])
        let room = RoomSurfaceMeasurement(roomID: nil, name: "Test", floorArea: 0, perimeter: 4, faces: [measured])

        #expect(AreaPlanFixtures.isClose(measured.floorLevelOpeningsWidth, 1.5))
        #expect(AreaPlanFixtures.isClose(room.skirtingRun, 2.5))
    }

    @Test("skirting is never negative")
    func skirtingIsBounded() {
        let measured = face([faceOpening(0...4, 0...2)])
        let room = RoomSurfaceMeasurement(roomID: nil, name: "Test", floorArea: 0, perimeter: 3, faces: [measured])

        #expect(room.skirtingRun == 0.0)
    }
}

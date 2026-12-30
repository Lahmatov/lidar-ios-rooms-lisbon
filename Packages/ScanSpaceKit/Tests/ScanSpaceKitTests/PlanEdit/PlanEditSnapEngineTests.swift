import Foundation
import Testing
@testable import ScanSpaceKit

private typealias Fixtures = PlanFeatureFixtures

private func snap(
    _ point: PlanPoint,
    anchors: [PlanPoint] = [],
    plan: FloorPlan = PlanFeatureFixtures.room(),
    ignored: Set<UUID> = [],
    settings: PlanEditSnapSettings = .default
) -> PlanEditPointSnap {
    PlanEditSnapEngine.snap(point, anchors: anchors, in: plan, ignoredWallIDs: ignored, settings: settings)
}

private func expectPoint(_ actual: PlanPoint, _ expected: PlanPoint, tolerance: Double = 1e-6) {
    let error = Fixtures.distance(actual, expected)
    #expect(error < tolerance)
}

/// `point` turned by 30 degrees about the origin, in the sense of `atan2(dz, dx)`.
private func turned(_ x: Double, _ z: Double) -> PlanPoint {
    let cosine: Double = 0.8660254037844386
    return PlanPoint(x: x * cosine - z * 0.5, z: x * 0.5 + z * cosine)
}

struct PlanEditSnapPointTests {
    @Test func aCornerBeatsWallAndAngle() {
        let result = snap(Fixtures.point(0.05, 0.03), anchors: [Fixtures.point(1, 0)])

        #expect(result.point == Fixtures.point(0, 0))
        #expect(result.guides.map(\.kind) == [.corner])
    }

    @Test func snapsOntoAWall() {
        let result = snap(Fixtures.point(2, 0.05))

        expectPoint(result.point, Fixtures.point(2, 0))
        #expect(result.guides.map(\.kind) == [.wall])
    }

    @Test func snapsToZeroDegreesFromTheAnchor() {
        let result = snap(Fixtures.point(2.5, 1.04), anchors: [Fixtures.point(1, 1)])

        expectPoint(result.point, Fixtures.point(2.5, 1))
        #expect(result.guides.map(\.kind) == [.angle])
    }

    @Test func snapsToFifteenDegrees() {
        let result = snap(Fixtures.point(2.441124, 1.417207), anchors: [Fixtures.point(1, 1)])

        expectPoint(result.point, Fixtures.point(2.448889, 1.388229), tolerance: 1e-5)
        #expect(result.guides.map(\.kind) == [.angle])
    }

    @Test func snapsToNinetyDegrees() {
        let result = snap(Fixtures.point(2.04, 2), anchors: [Fixtures.point(2, 0.5)])

        expectPoint(result.point, Fixtures.point(2, 2))
    }

    @Test func snapsToTheCrossingOfWallAndAngleLine() {
        let result = snap(Fixtures.point(3.95, 1.05), anchors: [Fixtures.point(1, 1)])

        expectPoint(result.point, Fixtures.point(4, 1))
        #expect(result.guides.map(\.kind) == [.wall, .angle])
    }

    @Test func keepsTheWallWhenTheCrossingIsBeyondTheThreshold() {
        let result = snap(Fixtures.point(3.92, 1.08), anchors: [Fixtures.point(1, 1)])

        expectPoint(result.point, Fixtures.point(4, 1.08))
        #expect(result.guides.map(\.kind) == [.wall])
    }

    @Test func respectsTheThreshold() {
        let point = Fixtures.point(2, 0.11)

        #expect(snap(point) == PlanEditPointSnap(point: point))
    }

    @Test func measuresAnglesFromTheMainDirectionOfATurnedPlan() {
        let plan = FloorPlanAxisAligner.rotated(Fixtures.room(), byRadians: .pi / 6, about: .zero)
        let settings = PlanEditSnapSettings(angleStepDegrees: 90)

        let along = snap(turned(2.5, 1.04), anchors: [turned(1, 1)], plan: plan, settings: settings)
        let flat = turned(1, 1) + Fixtures.point(1.5, 0.03)
        let unsnapped = snap(flat, anchors: [turned(1, 1)], plan: plan, settings: settings)

        expectPoint(along.point, turned(2.5, 1))
        #expect(unsnapped == PlanEditPointSnap(point: flat))
    }

    @Test func snapsToFifteenDegreeStepsInATurnedPlan() {
        let plan = FloorPlanAxisAligner.rotated(Fixtures.room(), byRadians: .pi / 6, about: .zero)
        // 15 degrees from the main direction, 1.5 m out and 3 cm aside.
        let point = turned(1 + 1.448889 - 0.007765, 1 + 0.388229 + 0.028978)

        let result = snap(point, anchors: [turned(1, 1)], plan: plan)

        expectPoint(result.point, turned(2.448889, 1.388229), tolerance: 1e-5)
    }

    @Test func ignoredWallsDoNotAttract() {
        let point = Fixtures.point(0.03, 0.02)

        let result = snap(point, ignored: [Fixtures.south, Fixtures.west])

        #expect(result == PlanEditPointSnap(point: point))
    }

    @Test func returnsTheInputWhenDisabledOrWithoutAThreshold() {
        let point = Fixtures.point(0.05, 0.03)

        let disabled = snap(point, settings: PlanEditSnapSettings(isEnabled: false))
        let zero = snap(point, settings: PlanEditSnapSettings(thresholdMeters: 0))

        #expect(disabled == PlanEditPointSnap(point: point))
        #expect(zero == PlanEditPointSnap(point: point))
    }

    @Test func returnsNonFiniteInputUnchanged() {
        let result = snap(Fixtures.point(.nan, 0))

        #expect(result.point.x.isNaN)
        #expect(result.guides == [])
    }
}

struct PlanEditSnapOffsetTests {
    private func offset(_ meters: Double, wall: UUID, plan: FloorPlan) -> PlanEditOffsetSnap {
        PlanEditSnapEngine.snapNormalOffset(meters, ofWall: wall, in: plan, settings: .default)
    }

    @Test func snapsInLineWithAParallelWall() {
        var plan = Fixtures.room()
        plan.walls.append(Fixtures.wall(Fixtures.extra, Fixtures.point(1, 1), Fixtures.point(2, 1)))

        let forward = offset(0.96, wall: Fixtures.south, plan: plan)
        // The north wall runs backwards, so its right side is towards z = 0.
        let backward = offset(1.95, wall: Fixtures.north, plan: plan)

        #expect(abs(forward.meters - 1) < 1e-9)
        #expect(forward.guides.map(\.kind) == [.wall])
        #expect(abs(backward.meters - 2) < 1e-9)
    }

    @Test func snapsOntoAWallEnd() {
        var plan = Fixtures.room()
        plan.walls.append(Fixtures.wall(Fixtures.extra, Fixtures.point(3, 1.5), Fixtures.point(3, 2)))

        let result = offset(1.55, wall: Fixtures.south, plan: plan)

        #expect(abs(result.meters - 1.5) < 1e-9)
    }

    @Test func leavesTheMoveWhenNothingIsNear() {
        let result = offset(0.5, wall: Fixtures.south, plan: Fixtures.room())

        #expect(result == PlanEditOffsetSnap(meters: 0.5))
    }

    @Test func theOtherCopyOfAPartitionDoesNotAttract() {
        let result = offset(-0.08, wall: Fixtures.east, plan: Fixtures.twinPartition())

        #expect(result == PlanEditOffsetSnap(meters: -0.08))
    }

    @Test func leavesAnUnknownWallUnchanged() {
        let result = offset(1, wall: Fixtures.extra, plan: Fixtures.room())

        #expect(result == PlanEditOffsetSnap(meters: 1))
    }
}

import Foundation
import Testing
import simd
@testable import ScanSpaceKit

/// Tolerant comparisons for the AR geometry tests.
enum ARTestMath {
    static let tolerance: Double = 1e-9

    static func isClose(_ a: Double, _ b: Double, tolerance: Double = ARTestMath.tolerance) -> Bool {
        abs(a - b) <= tolerance
    }

    static func isClose(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool {
        isClose(a.x, b.x) && isClose(a.y, b.y)
    }

    static func isClose(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool {
        isClose(a.x, b.x) && isClose(a.y, b.y) && isClose(a.z, b.z)
    }

    static func isClose(_ a: SIMD4<Double>, _ b: SIMD4<Double>) -> Bool {
        isClose(a.x, b.x) && isClose(a.y, b.y) && isClose(a.z, b.z) && isClose(a.w, b.w)
    }

    static func isClose(_ a: PlanPoint, _ b: PlanPoint) -> Bool {
        isClose(a.x, b.x) && isClose(a.z, b.z)
    }
}

@Suite("PlanAlignment mapping and fine adjustment")
struct PlanAlignmentTests {
    static let samples: [PlanAlignment] = [
        .identity,
        PlanAlignment(rotationRadians: .pi / 2, translation: SIMD2<Double>(1, 1), floorY: 0),
        PlanAlignment(rotationRadians: -2.3, translation: SIMD2<Double>(-4.5, 0.25), floorY: -1.4),
        PlanAlignment(rotationRadians: .pi, translation: SIMD2<Double>(0, 7), floorY: 0.8),
    ]

    @Test func quarterTurnTakesPlusXToMinusZ() {
        // (x cos a + z sin a, -x sin a + z cos a) with x 1, z 0, a 90 degrees is (0, -1).
        let turned = PlanAlignment.turned(SIMD2<Double>(1, 0), byRadians: .pi / 2)
        let axis = PlanGeometry.widthAxis(rotationRadians: .pi / 2)
        let matchesLiteral = ARTestMath.isClose(turned, SIMD2<Double>(0, -1))
        let matchesAxis = ARTestMath.isClose(turned, SIMD2<Double>(axis.x, axis.z))

        #expect(matchesLiteral)
        #expect(matchesAxis)
    }

    @Test(arguments: PlanAlignmentTests.samples)
    func planPointInvertsWorldPoint(alignment: PlanAlignment) {
        let point = PlanPoint(x: 2.5, z: -1.25)

        let world = alignment.worldPoint(of: point, elevation: 0.5)
        let back = alignment.planPoint(ofWorld: world)
        let elevation = alignment.elevation(ofWorld: world)

        let pointMatches = ARTestMath.isClose(back, point)
        let elevationMatches = ARTestMath.isClose(elevation, 0.5)
        #expect(pointMatches)
        #expect(elevationMatches)
    }

    @Test func worldPointTurnsShiftsAndLifts() {
        // (2, 0) turned 90 degrees is (0, -2); plus (1, 1) is (1, -1); floor -1 plus 0.5.
        let alignment = PlanAlignment(rotationRadians: .pi / 2, translation: SIMD2<Double>(1, 1), floorY: -1)

        let world = alignment.worldPoint(of: PlanPoint(x: 2, z: 0), elevation: 0.5)

        let matches = ARTestMath.isClose(world, SIMD3<Double>(1, -0.5, -1))
        #expect(matches)
    }

    @Test(arguments: PlanAlignmentTests.samples)
    func worldYawAndPlanRotationAreInverse(alignment: PlanAlignment) {
        let yaw = alignment.worldYaw(ofPlanRotation: 0.7)
        let back = alignment.planRotation(ofWorldYaw: yaw)

        let expected: Double = 0.7 + alignment.rotationRadians
        let yawMatches = ARTestMath.isClose(yaw, expected)
        let backMatches = ARTestMath.isClose(back, 0.7)
        #expect(yawMatches)
        #expect(backMatches)
    }

    @Test func wrappedRadiansStaysInHalfOpenRange() {
        let cases: [(input: Double, expected: Double)] = [
            (0, 0),
            (Double.pi, Double.pi),
            (-Double.pi, Double.pi),
            (3 * Double.pi, Double.pi),
            (Double.pi / 2, Double.pi / 2),
            (-3 * Double.pi / 2, Double.pi / 2),
        ]
        for item in cases {
            let wrapped = PlanAlignment.wrappedRadians(item.input)
            let matches = ARTestMath.isClose(wrapped, item.expected)
            #expect(matches, "\(item.input) wrapped to \(wrapped)")
        }
    }

    @Test func wrappedRadiansOfNonFiniteValuesIsZero() {
        let values: [Double] = [Double.nan, Double.infinity, -Double.infinity]
        for value in values {
            let wrapped = PlanAlignment.wrappedRadians(value)
            #expect(wrapped == 0.0)
        }
    }

    @Test func nudgeWithCameraYawZeroMovesAlongMinusZAndPlusX() {
        let forward = PlanAlignment.identity.nudged(right: 0, forward: 1, cameraYawRadians: 0)
        let right = PlanAlignment.identity.nudged(right: 1, forward: 0, cameraYawRadians: 0)

        let forwardMatches = ARTestMath.isClose(forward.translation, SIMD2<Double>(0, -1))
        let rightMatches = ARTestMath.isClose(right.translation, SIMD2<Double>(1, 0))
        #expect(forwardMatches)
        #expect(rightMatches)
    }

    @Test func nudgeFollowsTheCameraYaw() {
        // Turned a quarter turn to the left, the camera looks along -X and has -Z to its right.
        let forward = PlanAlignment.identity.nudged(right: 0, forward: 1, cameraYawRadians: .pi / 2)
        let right = PlanAlignment.identity.nudged(right: 1, forward: 0, cameraYawRadians: .pi / 2)

        let forwardMatches = ARTestMath.isClose(forward.translation, SIMD2<Double>(-1, 0))
        let rightMatches = ARTestMath.isClose(right.translation, SIMD2<Double>(0, -1))
        #expect(forwardMatches)
        #expect(rightMatches)
    }

    @Test(arguments: PlanAlignmentTests.samples)
    func turningAroundAPivotKeepsThePivotInPlace(alignment: PlanAlignment) {
        let pivot = SIMD2<Double>(0.75, -2)
        let pivotWorld = SIMD3<Double>(pivot.x, alignment.floorY, pivot.y)
        let before = alignment.planPoint(ofWorld: pivotWorld)

        let turned = alignment.turned(byRadians: 0.4, aroundWorld: pivot)
        let after = turned.planPoint(ofWorld: pivotWorld)

        let pivotStays = ARTestMath.isClose(before, after)
        let expected = PlanAlignment.wrappedRadians(alignment.rotationRadians + 0.4)
        let angleMatches = ARTestMath.isClose(turned.rotationRadians, expected)
        #expect(pivotStays)
        #expect(angleMatches)
        #expect(turned.floorY == alignment.floorY)
    }

    @Test func turningAroundAPivotMovesEverythingElse() {
        // The origin (0, 0) turned 90 degrees about (1, 0): offset (-1, 0) becomes (0, 1).
        let turned = PlanAlignment.identity.turned(byRadians: .pi / 2, aroundWorld: SIMD2<Double>(1, 0))

        let matches = ARTestMath.isClose(turned.translation, SIMD2<Double>(1, 1))
        #expect(matches)
    }

    @Test func raisingChangesOnlyTheFloor() {
        let raised = PlanAlignmentTests.samples[2].raised(by: 0.4)

        // -1.4 + 0.4
        let floorMatches = ARTestMath.isClose(raised.floorY, -1)
        #expect(floorMatches)
        #expect(raised.translation == PlanAlignmentTests.samples[2].translation)
        #expect(raised.rotationRadians == PlanAlignmentTests.samples[2].rotationRadians)
    }

    @Test func nonFiniteAdjustmentsChangeNothing() {
        let alignment = PlanAlignmentTests.samples[1]
        let pivot = SIMD2<Double>(0, 0)
        let badPivot = SIMD2<Double>(Double.nan, 0)

        let results: [PlanAlignment] = [
            alignment.nudged(right: Double.nan, forward: 0, cameraYawRadians: 0),
            alignment.nudged(right: 0, forward: Double.infinity, cameraYawRadians: 0),
            alignment.nudged(right: 1, forward: 1, cameraYawRadians: Double.nan),
            alignment.turned(byRadians: Double.nan, aroundWorld: pivot),
            alignment.turned(byRadians: 1, aroundWorld: badPivot),
            alignment.raised(by: Double.infinity),
        ]

        for result in results {
            #expect(result == alignment)
        }
    }

    @Test func isFiniteNoticesEveryComponent() {
        let zero = SIMD2<Double>(0, 0)
        let broken: [PlanAlignment] = [
            PlanAlignment(rotationRadians: Double.nan, translation: zero, floorY: 0),
            PlanAlignment(rotationRadians: 0, translation: SIMD2<Double>(Double.infinity, 0), floorY: 0),
            PlanAlignment(rotationRadians: 0, translation: SIMD2<Double>(0, Double.nan), floorY: 0),
            PlanAlignment(rotationRadians: 0, translation: zero, floorY: Double.infinity),
        ]

        #expect(PlanAlignment.identity.isFinite)
        for alignment in broken {
            #expect(!alignment.isFinite)
        }
    }
}

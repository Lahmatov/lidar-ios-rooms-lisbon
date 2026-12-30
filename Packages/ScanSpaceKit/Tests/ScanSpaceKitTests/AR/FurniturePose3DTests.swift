import Foundation
import Testing
import simd
@testable import ScanSpaceKit

@Suite("FurniturePose3D: one pose mapping for 3D and AR")
struct FurniturePose3DTests {
    /// The worked alignment of the solver tests: a quarter turn and a shift of (1, 1).
    static let quarter = PlanAlignment(rotationRadians: .pi / 2, translation: SIMD2<Double>(1, 1), floorY: 0)

    static func solid(centerY: Double, height: Double) -> PlacedFurnitureSolid {
        PlacedFurnitureSolid(
            id: RoomTestIDs.id(1),
            itemID: RoomTestIDs.id(2),
            center: SIMD3<Double>(2, centerY, 3),
            size: SIMD3<Double>(1, height, 0.5),
            rotationRadians: 0.5,
            color: .neutral,
            modelPath: nil
        )
    }

    // MARK: Sources

    @Test func solidPoseStandsOnItsBase() {
        // Centre 0.45 minus half of 0.9 is the floor.
        let pose = FurniturePose3D(solid: Self.solid(centerY: 0.45, height: 0.9))

        let matches = ARTestMath.isClose(pose.position, SIMD3<Double>(2, 0, 3))
        #expect(matches)
        #expect(pose.yawRadians == 0.5)
    }

    @Test func raisedSolidKeepsItsElevation() {
        // A television on a 0.5 m unit: centre 0.8, height 0.6.
        let pose = FurniturePose3D(solid: Self.solid(centerY: 0.8, height: 0.6))

        let matches = ARTestMath.isClose(pose.position.y, 0.5)
        #expect(matches)
    }

    @Test func livePoseKeepsTheGivenElevation() {
        let live = LivePlacementPose(
            placementID: RoomTestIDs.id(1), position: PlanPoint(x: 1.5, z: -2), rotationDegrees: 90
        )

        let pose = FurniturePose3D(livePose: live, baseElevation: 0.5)

        let positionMatches = ARTestMath.isClose(pose.position, SIMD3<Double>(1.5, 0.5, -2))
        let yawMatches = ARTestMath.isClose(pose.yawRadians, Double.pi / 2)
        #expect(positionMatches)
        #expect(yawMatches)
    }

    // MARK: Frames

    @Test func planPoseUnderTheWorkedAlignment() {
        // (1, 0) turns to (0, -1); plus (1, 1) is (1, 0).
        let pose = FurniturePose3D(position: SIMD3<Double>(1, 0.25, 0), yawRadians: 0)

        let world = pose.inWorld(Self.quarter)

        let positionMatches = ARTestMath.isClose(world.position, SIMD3<Double>(1, 0.25, 0))
        let yawMatches = ARTestMath.isClose(world.yawRadians, Double.pi / 2)
        #expect(positionMatches)
        #expect(yawMatches)
    }

    @Test(arguments: PlanAlignmentTests.samples)
    func inPlanInvertsInWorld(alignment: PlanAlignment) {
        let pose = FurniturePose3D(position: SIMD3<Double>(2.5, 0.5, -1), yawRadians: 0.3)

        let back = pose.inWorld(alignment).inPlan(alignment)

        let positionMatches = ARTestMath.isClose(back.position, pose.position)
        let yawMatches = ARTestMath.isClose(back.yawRadians, pose.yawRadians)
        #expect(positionMatches)
        #expect(yawMatches)
    }

    @Test func livePoseWrapsDegreesAndDropsTheHeight() {
        let pose = FurniturePose3D(position: SIMD3<Double>(1, 0.7, 2), yawRadians: -.pi / 2)

        let live = pose.livePose(placementID: RoomTestIDs.id(7))

        let degreesMatch = ARTestMath.isClose(live.rotationDegrees, 270)
        #expect(live.placementID == RoomTestIDs.id(7))
        #expect(live.position == PlanPoint(x: 1, z: 2))
        #expect(degreesMatch)
    }

    // MARK: Renderer forms

    @Test(arguments: [0.0, 0.6, Double.pi / 2, -2.5])
    func matrixTakesTheWidthAxisWhereThePlanSaysItIs(yaw: Double) {
        let pose = FurniturePose3D(position: SIMD3<Double>(1, 2, 3), yawRadians: yaw)

        let tip = pose.matrix * SIMD4<Double>(1, 0, 0, 1)

        let axis = PlanGeometry.widthAxis(rotationRadians: yaw)
        let expected = SIMD4<Double>(1 + cos(yaw), 2, 3 - sin(yaw), 1)
        let fromPlan = SIMD4<Double>(1 + axis.x, 2, 3 + axis.z, 1)
        let matchesExpected = ARTestMath.isClose(tip, expected)
        let matchesPlan = ARTestMath.isClose(tip, fromPlan)
        #expect(matchesExpected)
        #expect(matchesPlan)
    }

    @Test func floatMatrixAndPositionAgreeWithTheDoubleForms() {
        let pose = FurniturePose3D(position: SIMD3<Double>(1, 2, 3), yawRadians: 0.6)
        let single = pose.floatMatrix
        let double = pose.matrix

        for column in 0..<4 {
            for row in 0..<4 {
                let difference = abs(Double(single[column][row]) - double[column][row])
                #expect(difference < 1e-6)
            }
        }
        #expect(pose.floatPosition == SIMD3<Float>(1, 2, 3))
    }

    @Test func orientationTurnsLikeTheMatrix() {
        let pose = FurniturePose3D(position: SIMD3<Double>(0, 0, 0), yawRadians: 0.6)

        let turned = pose.orientation.act(SIMD3<Double>(1, 0, 0))

        let matches = ARTestMath.isClose(turned, SIMD3<Double>(cos(0.6), 0, -sin(0.6)))
        #expect(matches)
    }

    // MARK: Moving

    @Test func movedFollowsTheCameraAndKeepsHeightAndYaw() {
        let pose = FurniturePose3D(position: SIMD3<Double>(1, 0.5, 1), yawRadians: 0.2)

        let moved = pose.moved(right: 0, forward: 0.3, cameraYawRadians: .pi / 2)

        // Forward with the camera turned left is -X.
        let matches = ARTestMath.isClose(moved.position, SIMD3<Double>(0.7, 0.5, 1))
        #expect(matches)
        #expect(moved.yawRadians == 0.2)
    }

    @Test func turnedAddsAndWraps() {
        let pose = FurniturePose3D(position: SIMD3<Double>(1, 0, 1), yawRadians: 3)

        let turned = pose.turned(byRadians: 0.5)

        let expected: Double = 3.5 - 2 * Double.pi
        let matches = ARTestMath.isClose(turned.yawRadians, expected)
        #expect(matches)
        #expect(turned.position == pose.position)
    }

    @Test func nonFiniteMovesChangeNothing() {
        let pose = FurniturePose3D(position: SIMD3<Double>(1, 0, 1), yawRadians: 1)

        let moved = pose.moved(right: Double.nan, forward: 0, cameraYawRadians: 0)
        let turned = pose.turned(byRadians: Double.infinity)

        #expect(moved == pose)
        #expect(turned == pose)
        #expect(pose.isFinite)
        let broken = FurniturePose3D(position: SIMD3<Double>(0, Double.nan, 0), yawRadians: 0)
        #expect(!broken.isFinite)
    }
}

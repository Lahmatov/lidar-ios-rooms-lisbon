import Foundation
import Testing
@testable import ScanSpaceKit

private let scene3DCameraTolerance = 1e-9

private func scene3DCameraNear(_ lhs: Double, _ rhs: Double, tolerance: Double = scene3DCameraTolerance) -> Bool {
    abs(lhs - rhs) <= tolerance
}

private func scene3DCameraRectangle(minX: Double, minZ: Double, maxX: Double, maxZ: Double) -> [PlanPoint] {
    [
        PlanPoint(x: minX, z: minZ), PlanPoint(x: maxX, z: minZ),
        PlanPoint(x: maxX, z: maxZ), PlanPoint(x: minX, z: maxZ),
    ]
}

private func scene3DCameraIsFinite(_ pose: Scene3DCameraPose) -> Bool {
    let values: [Double] = [
        pose.eye.x, pose.eye.y, pose.eye.z, pose.target.x, pose.target.y, pose.target.z,
        pose.up.x, pose.up.y, pose.up.z, pose.fieldOfViewDegrees, pose.nearClip, pose.farClip,
    ]
    return values.allSatisfy { $0.isFinite }
}

/// Half the visible extent at `distance` for a vertical field of view.
private func scene3DCameraHalfHeight(distance: Double, fieldOfViewDegrees: Double) -> Double {
    let halfAngle: Double = fieldOfViewDegrees * .pi / 360
    return distance * tan(halfAngle)
}

@Suite("Scene3DCamera")
struct Scene3DCameraTests {
    let bounds = PlanBounds(minX: 0, minZ: 0, maxX: 6, maxZ: 4)

    @Test("perspective looks at the plan's centre from 45 degrees above the front")
    func perspectiveMatchesPhase5View() {
        let pose = Scene3DCamera.pose(for: .perspective, bounds: bounds, maxHeight: 2.5)
        // Extent 6 m, distance 9.6 m, offset 9.6 * sqrt(0.5) on y and z.
        let offset: Double = 6 * 1.6 * Double(0.5).squareRoot()
        #expect(scene3DCameraNear(pose.target.x, 3))
        #expect(scene3DCameraNear(pose.target.y, 1.25))
        #expect(scene3DCameraNear(pose.target.z, 2))
        #expect(scene3DCameraNear(pose.eye.x, 3))
        #expect(scene3DCameraNear(pose.eye.y, 1.25 + offset))
        #expect(scene3DCameraNear(pose.eye.z, 2 + offset))
        #expect(pose.up == SIMD3<Double>(0, 1, 0))
        #expect(pose.fieldOfViewDegrees == Scene3DCamera.perspectiveFieldOfViewDegrees)
        #expect(scene3DCameraNear(pose.nearClip, 0.06))
        #expect(scene3DCameraNear(pose.farClip, 120))
    }

    @Test("top looks straight down with the plan's top edge up on screen")
    func topLooksStraightDown() {
        let pose = Scene3DCamera.pose(for: .top, bounds: bounds, maxHeight: 2.5)
        #expect(scene3DCameraNear(pose.eye.x, pose.target.x))
        #expect(scene3DCameraNear(pose.eye.z, pose.target.z))
        #expect(scene3DCameraNear(pose.target.x, 3))
        #expect(scene3DCameraNear(pose.target.z, 2))
        #expect(pose.target.y == 0)
        #expect(pose.eye.y > 2.5)
        #expect(pose.up == SIMD3<Double>(0, 0, -1))
        #expect(pose.nearClip < pose.eye.y - 2.5)
        #expect(pose.farClip > pose.eye.y)
    }

    @Test("top fits the plan's width and depth for the aspect ratio", arguments: [0.5, 1.0, 2.0])
    func topFitsPlan(aspectRatio: Double) {
        let maxHeight = 2.5
        let pose = Scene3DCamera.pose(for: .top, bounds: bounds, maxHeight: maxHeight, aspectRatio: aspectRatio)
        // Measured at the wall tops (the nearest plane that must fit).
        let distance: Double = pose.eye.y - maxHeight
        let halfHeight = scene3DCameraHalfHeight(distance: distance, fieldOfViewDegrees: pose.fieldOfViewDegrees)
        let halfWidth: Double = halfHeight * aspectRatio
        #expect(halfHeight >= bounds.depth / 2 - 1e-9)
        #expect(halfWidth >= bounds.width / 2 - 1e-9)
        // Tight on at least one axis (the margin is 10 %, so no more than 1.1 + rounding).
        let fitsTightly = halfHeight <= bounds.depth / 2 * 1.11 || halfWidth <= bounds.width / 2 * 1.11
        #expect(fitsTightly)
    }

    @Test("walkthrough stands 1.6 m up inside the largest room and looks at its centre")
    func walkthroughInLargestRoom() {
        let small = scene3DCameraRectangle(minX: 6, minZ: 0, maxX: 8, maxZ: 2)
        let large = scene3DCameraRectangle(minX: 0, minZ: 0, maxX: 6, maxZ: 4)
        let pose = Scene3DCamera.pose(
            for: .walkthrough, bounds: PlanBounds(minX: 0, minZ: 0, maxX: 8, maxZ: 4), maxHeight: 2.5,
            roomOutlines: [small, large]
        )
        #expect(scene3DCameraNear(pose.eye.y, Scene3DCamera.eyeHeightMeters))
        #expect(PlanGeometry.contains(PlanPoint(x: pose.eye.x, z: pose.eye.z), in: large))
        #expect(scene3DCameraNear(pose.target.x, 3))
        #expect(scene3DCameraNear(pose.target.z, 2))
        #expect(pose.target.y < pose.eye.y)
        #expect(pose.fieldOfViewDegrees == Scene3DCamera.walkthroughFieldOfViewDegrees)
        // Not standing on the centre, so the look direction is well defined.
        let horizontal = PlanGeometry.distance(PlanPoint(x: pose.eye.x, z: pose.eye.z), PlanPoint(x: 3, z: 2))
        #expect(horizontal > 0.5)
        #expect(pose.nearClip <= 0.1)
    }

    @Test("walkthrough in an L-shaped room keeps the eye and target inside")
    func walkthroughInLShape() {
        let lShape = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 1),
            PlanPoint(x: 1, z: 1), PlanPoint(x: 1, z: 4), PlanPoint(x: 0, z: 4),
        ]
        let pose = Scene3DCamera.pose(
            for: .walkthrough, bounds: PlanBounds(points: lShape), maxHeight: 2.5, roomOutlines: [lShape]
        )
        #expect(PlanGeometry.contains(PlanPoint(x: pose.eye.x, z: pose.eye.z), in: lShape))
        #expect(PlanGeometry.contains(PlanPoint(x: pose.target.x, z: pose.target.z), in: lShape))
    }

    @Test("walkthrough lowers the eye under a low ceiling")
    func walkthroughLowCeiling() {
        let room = scene3DCameraRectangle(minX: 0, minZ: 0, maxX: 3, maxZ: 3)
        let pose = Scene3DCamera.pose(
            for: .walkthrough, bounds: PlanBounds(points: room), maxHeight: 1.5, roomOutlines: [room]
        )
        #expect(pose.eye.y < 1.5)
        #expect(pose.eye.y > 0)
        #expect(pose.target.y < pose.eye.y)
    }

    @Test("walkthrough without rooms uses the plan's bounds")
    func walkthroughWithoutRooms() {
        let pose = Scene3DCamera.pose(for: .walkthrough, bounds: bounds, maxHeight: 2.5)
        let outline = scene3DCameraRectangle(minX: 0, minZ: 0, maxX: 6, maxZ: 4)
        #expect(PlanGeometry.contains(PlanPoint(x: pose.eye.x, z: pose.eye.z), in: outline))
        #expect(scene3DCameraNear(pose.eye.y, Scene3DCamera.eyeHeightMeters))
    }

    @Test("every preset gives a finite pose for missing or broken input", arguments: Scene3DCameraPreset.allCases)
    func finiteForBrokenInput(preset: Scene3DCameraPreset) {
        let broken = PlanBounds(minX: .nan, minZ: 0, maxX: .infinity, maxZ: 1)
        let degenerateRoom = [PlanPoint(x: 1, z: 1), PlanPoint(x: 1, z: 1), PlanPoint(x: 1, z: 1)]
        let poses = [
            Scene3DCamera.pose(for: preset, bounds: nil, maxHeight: 0),
            Scene3DCamera.pose(for: preset, bounds: broken, maxHeight: .nan, roomOutlines: [degenerateRoom]),
            Scene3DCamera.pose(for: preset, bounds: bounds, maxHeight: -3, aspectRatio: .nan),
            Scene3DCamera.pose(for: preset, bounds: PlanBounds(minX: 2, minZ: 2, maxX: 2, maxZ: 2), maxHeight: 0),
        ]
        for pose in poses {
            #expect(scene3DCameraIsFinite(pose))
            #expect(pose.nearClip > 0)
            #expect(pose.farClip > pose.nearClip)
            #expect(pose.eye != pose.target)
        }
    }

    @Test("extent is the largest of width, depth and height, at least 1 m when empty")
    func extent() {
        #expect(Scene3DCamera.extent(bounds: bounds, maxHeight: 2.5) == 6)
        #expect(Scene3DCamera.extent(bounds: bounds, maxHeight: 9) == 9)
        #expect(Scene3DCamera.extent(bounds: nil, maxHeight: 0) == 2)
        #expect(Scene3DCamera.extent(bounds: PlanBounds(minX: 0, minZ: 0, maxX: 0, maxZ: 0), maxHeight: 0) == 1)
    }

    @Test("the largest room is picked by area and degenerate outlines are skipped")
    func largestRoom() {
        let line = [PlanPoint(x: 0, z: 0), PlanPoint(x: 10, z: 0), PlanPoint(x: 20, z: 0)]
        let small = scene3DCameraRectangle(minX: 0, minZ: 0, maxX: 1, maxZ: 1)
        let large = scene3DCameraRectangle(minX: 0, minZ: 0, maxX: 2, maxZ: 3)
        let nonFinite = scene3DCameraRectangle(minX: 0, minZ: 0, maxX: .infinity, maxZ: 3)
        #expect(Scene3DCamera.largestRoomOutline(in: [line, small, nonFinite, large]) == large)
        #expect(Scene3DCamera.largestRoomOutline(in: [line]) == nil)
        #expect(Scene3DCamera.largestRoomOutline(in: []) == nil)
    }
}

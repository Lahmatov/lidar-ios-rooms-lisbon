import Foundation
import Testing
@testable import ScanSpaceKit

private func scene3DWallID(_ value: UInt8) -> UUID {
    UUID(uuid: (value, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
}

/// A 4 m × 3 m room with the plan centre at (2, 1.5): north wall at z = 0, east at x = 4,
/// south at z = 3, west at x = 0.
private func scene3DWallRoom() -> [Scene3DWallSegment] {
    [
        Scene3DWallSegment(id: scene3DWallID(1), start: PlanPoint(x: 0, z: 0), end: PlanPoint(x: 4, z: 0)),
        Scene3DWallSegment(id: scene3DWallID(2), start: PlanPoint(x: 4, z: 0), end: PlanPoint(x: 4, z: 3)),
        Scene3DWallSegment(id: scene3DWallID(3), start: PlanPoint(x: 4, z: 3), end: PlanPoint(x: 0, z: 3)),
        Scene3DWallSegment(id: scene3DWallID(4), start: PlanPoint(x: 0, z: 3), end: PlanPoint(x: 0, z: 0)),
    ]
}

private let scene3DWallCenter = PlanPoint(x: 2, z: 1.5)

@Suite("Scene3DWallVisibility")
struct Scene3DWallVisibilityTests {
    @Test("a camera in front of the south wall sees only that wall as facing it")
    func cameraSouth() {
        let facing = Scene3DWallVisibility.facingWallIDs(
            camera: PlanPoint(x: 2, z: 10), walls: scene3DWallRoom(), planCenter: scene3DWallCenter
        )
        #expect(facing == [scene3DWallID(3)])
    }

    @Test("a camera at a corner sees both walls of that corner as facing it")
    func cameraCorner() {
        let facing = Scene3DWallVisibility.facingWallIDs(
            camera: PlanPoint(x: 9, z: -6), walls: scene3DWallRoom(), planCenter: scene3DWallCenter
        )
        #expect(facing == [scene3DWallID(1), scene3DWallID(2)])
    }

    @Test("a camera inside the room or right above the centre faces no wall")
    func cameraInside() {
        for camera in [scene3DWallCenter, PlanPoint(x: 1, z: 1), PlanPoint(x: 3.9, z: 2.9)] {
            let facing = Scene3DWallVisibility.facingWallIDs(
                camera: camera, walls: scene3DWallRoom(), planCenter: scene3DWallCenter
            )
            #expect(facing.isEmpty)
        }
    }

    @Test("doors and windows are matched to the wall they sit in")
    func wallIDsByFeature() {
        let door = FloorPlan.Door(
            wallID: scene3DWallID(1), start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 2, z: 0), height: 2
        )
        let window = FloorPlan.Window(
            wallID: scene3DWallID(1), start: PlanPoint(x: 3, z: 0), end: PlanPoint(x: 3.5, z: 0), height: 1, sillHeight: 1
        )
        let looseDoor = FloorPlan.Door(
            wallID: nil, start: PlanPoint(x: 1, z: 2), end: PlanPoint(x: 2, z: 2), height: 2
        )
        let orphanedDoor = FloorPlan.Door(
            wallID: scene3DWallID(9), start: PlanPoint(x: 1, z: 2), end: PlanPoint(x: 2, z: 2), height: 2
        )
        let wall = FloorPlan.Wall(
            id: scene3DWallID(1), roomID: nil, start: PlanPoint(x: 0, z: 0), end: PlanPoint(x: 4, z: 0),
            thickness: 0.1, height: 2.5
        )
        let plan = FloorPlan(walls: [wall], doors: [door, looseDoor, orphanedDoor], windows: [window])

        let wallIDs = Scene3DWallVisibility.wallIDsByFeature(of: plan)

        #expect(wallIDs == [door.id: scene3DWallID(1), window.id: scene3DWallID(1)])
    }

    @Test("the wall's direction does not matter")
    func directionIndependent() {
        let camera = PlanPoint(x: 2, z: -5)
        let forward = Scene3DWallVisibility.isFacingCamera(
            camera: camera, wallStart: PlanPoint(x: 0, z: 0), wallEnd: PlanPoint(x: 4, z: 0), planCenter: scene3DWallCenter
        )
        let backward = Scene3DWallVisibility.isFacingCamera(
            camera: camera, wallStart: PlanPoint(x: 4, z: 0), wallEnd: PlanPoint(x: 0, z: 0), planCenter: scene3DWallCenter
        )
        #expect(forward)
        #expect(backward)
    }

    @Test("a camera on the wall's line or a centre on it is not facing")
    func onTheLine() {
        let start = PlanPoint(x: 0, z: 0)
        let end = PlanPoint(x: 4, z: 0)
        #expect(!Scene3DWallVisibility.isFacingCamera(
            camera: PlanPoint(x: 10, z: 0), wallStart: start, wallEnd: end, planCenter: scene3DWallCenter
        ))
        #expect(!Scene3DWallVisibility.isFacingCamera(
            camera: PlanPoint(x: 2, z: -5), wallStart: start, wallEnd: end, planCenter: PlanPoint(x: 1, z: 0)
        ))
    }

    @Test("degenerate or non-finite walls are never facing")
    func degenerateWalls() {
        let camera = PlanPoint(x: 2, z: -5)
        let point = PlanPoint(x: 1, z: 0)
        #expect(!Scene3DWallVisibility.isFacingCamera(
            camera: camera, wallStart: point, wallEnd: point, planCenter: scene3DWallCenter
        ))
        #expect(!Scene3DWallVisibility.isFacingCamera(
            camera: camera, wallStart: PlanPoint(x: .nan, z: 0), wallEnd: point, planCenter: scene3DWallCenter
        ))
        #expect(!Scene3DWallVisibility.isFacingCamera(
            camera: PlanPoint(x: .infinity, z: -5), wallStart: PlanPoint(x: 0, z: 0), wallEnd: PlanPoint(x: 4, z: 0),
            planCenter: scene3DWallCenter
        ))
    }

    @Test("segments come from the plan's usable walls")
    func segmentsFromPlan() {
        let good = FloorPlan.Wall(
            id: scene3DWallID(7), start: PlanPoint(x: 0, z: 0), end: PlanPoint(x: 2, z: 0), thickness: 0.1, height: 2.5
        )
        let degenerate = FloorPlan.Wall(
            id: scene3DWallID(8), start: PlanPoint(x: 1, z: 1), end: PlanPoint(x: 1, z: 1), thickness: 0.1, height: 2.5
        )
        let broken = FloorPlan.Wall(
            id: scene3DWallID(9), start: PlanPoint(x: .nan, z: 1), end: PlanPoint(x: 1, z: 1), thickness: 0.1, height: 2.5
        )
        let segments = Scene3DWallVisibility.segments(of: FloorPlan(walls: [good, degenerate, broken]))
        #expect(segments == [Scene3DWallSegment(id: good.id, start: good.start, end: good.end)])
    }

    @Test("updates are needed for the first frame and after real camera movement only")
    func throttle() {
        let camera = PlanPoint(x: 1, z: 1)
        #expect(Scene3DWallVisibility.needsUpdate(previousCamera: nil, camera: camera))
        #expect(!Scene3DWallVisibility.needsUpdate(previousCamera: camera, camera: PlanPoint(x: 1.005, z: 1)))
        #expect(Scene3DWallVisibility.needsUpdate(previousCamera: camera, camera: PlanPoint(x: 1.05, z: 1)))
        #expect(Scene3DWallVisibility.needsUpdate(previousCamera: camera, camera: PlanPoint(x: .nan, z: 1)) == false)
    }

    @Test("display modes give the documented opacities")
    func displayModes() {
        #expect(Scene3DWallDisplayMode.cutAway.opacity(isFacingCamera: true) == Scene3DWallDisplayMode.cutAwayOpacity)
        #expect(Scene3DWallDisplayMode.cutAway.opacity(isFacingCamera: false) == 1)
        #expect(Scene3DWallDisplayMode.seeThrough.opacity(isFacingCamera: true) == Scene3DWallDisplayMode.seeThroughOpacity)
        #expect(Scene3DWallDisplayMode.seeThrough.opacity(isFacingCamera: false) == Scene3DWallDisplayMode.seeThroughOpacity)
        #expect(Scene3DWallDisplayMode.solid.opacity(isFacingCamera: true) == 1)
        #expect(Scene3DWallDisplayMode.cutAway.next == .seeThrough)
        #expect(Scene3DWallDisplayMode.seeThrough.next == .solid)
        #expect(Scene3DWallDisplayMode.solid.next == .cutAway)
        #expect(Scene3DWallDisplayMode.cutAway.needsCamera)
        #expect(!Scene3DWallDisplayMode.solid.needsCamera)
    }
}

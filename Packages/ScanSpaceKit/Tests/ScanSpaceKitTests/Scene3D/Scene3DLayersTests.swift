import Foundation
import Testing
@testable import ScanSpaceKit

private func scene3DLayersID(_ value: UInt8) -> UUID {
    UUID(uuid: (value, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2))
}

/// A 4 m × 3 m room with a door in the south wall, a window in the north wall and a sofa.
private func scene3DLayersPlan(doorStartX: Double = 1.4) -> FloorPlan {
    let corners = [PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 3), PlanPoint(x: 0, z: 3)]
    let roomID = scene3DLayersID(1)
    let walls = (0..<4).map { index in
        FloorPlan.Wall(
            id: scene3DLayersID(UInt8(10 + index)), roomID: roomID, start: corners[index],
            end: corners[(index + 1) % 4], thickness: 0.1, height: 2.5
        )
    }
    return FloorPlan(
        rooms: [FloorPlan.Room(id: roomID, name: "Room", polygon: corners)],
        walls: walls,
        doors: [FloorPlan.Door(
            id: scene3DLayersID(20), wallID: walls[2].id, start: PlanPoint(x: doorStartX, z: 3),
            end: PlanPoint(x: doorStartX - 0.9, z: 3), height: 2
        )],
        windows: [FloorPlan.Window(
            id: scene3DLayersID(21), wallID: walls[0].id, start: PlanPoint(x: 1, z: 0),
            end: PlanPoint(x: 2.5, z: 0), height: 1.2, sillHeight: 0.9
        )],
        objects: [FloorPlan.ExistingObject(
            id: scene3DLayersID(30), category: PlanObjectCategory.sofa, center: PlanPoint(x: 2, z: 2.4),
            width: 2, depth: 0.9, height: 0.8
        )]
    )
}

@Suite("Scene3D layers")
struct Scene3DLayersTests {
    @Test("the shell is split into floors, walls, openings and objects keyed by plan id")
    func layersByID() {
        let layers = Scene3DPlanLayers(shell: PlanSolidBuilder.makeShell(for: scene3DLayersPlan()))
        #expect(Set(layers.floors.keys) == [scene3DLayersID(1)])
        #expect(Set(layers.walls.keys) == Set((10...13).map { scene3DLayersID(UInt8($0)) }))
        #expect(Set(layers.openings.keys) == [scene3DLayersID(20), scene3DLayersID(21)])
        #expect(Set(layers.objects.keys) == [scene3DLayersID(30)])
        // The south wall is cut around the door, the north wall around the window.
        #expect((layers.walls[scene3DLayersID(12)]?.count ?? 0) > 1)
        #expect((layers.walls[scene3DLayersID(10)]?.count ?? 0) > 1)
        #expect(layers.walls.values.joined().allSatisfy { $0.kind == .wall })
        #expect(layers.openings[scene3DLayersID(20)]?.kind == .door)
        #expect(layers.openings[scene3DLayersID(21)]?.kind == .window)
    }

    @Test("an empty shell gives empty layers")
    func emptyLayers() {
        let layers = Scene3DPlanLayers(shell: PlanShell())
        #expect(layers.floors.isEmpty && layers.walls.isEmpty && layers.openings.isEmpty && layers.objects.isEmpty)
    }

    @Test("moving a door changes only that door and its wall")
    func movingDoorChangesOneWall() {
        let before = Scene3DPlanLayers(shell: PlanSolidBuilder.makeShell(for: scene3DLayersPlan()))
        let after = Scene3DPlanLayers(shell: PlanSolidBuilder.makeShell(for: scene3DLayersPlan(doorStartX: 2.4)))
        let walls = Scene3DLayerDiff(old: before.walls, new: after.walls)
        #expect(walls.added.isEmpty)
        #expect(walls.removed.isEmpty)
        #expect(walls.changed == [scene3DLayersID(12)])
        let openings = Scene3DLayerDiff(old: before.openings, new: after.openings)
        #expect(openings.changed == [scene3DLayersID(20)])
        #expect(Scene3DLayerDiff(old: before.floors, new: after.floors).isEmpty)
        #expect(Scene3DLayerDiff(old: before.objects, new: after.objects).isEmpty)
    }

    @Test("the diff reports added, removed and changed ids")
    func diff() {
        let old: [UUID: Int] = [scene3DLayersID(1): 1, scene3DLayersID(2): 2, scene3DLayersID(3): 3]
        let new: [UUID: Int] = [scene3DLayersID(2): 2, scene3DLayersID(3): 30, scene3DLayersID(4): 4]
        let diff = Scene3DLayerDiff(old: old, new: new)
        #expect(diff.added == [scene3DLayersID(4)])
        #expect(diff.removed == [scene3DLayersID(1)])
        #expect(diff.changed == [scene3DLayersID(3)])
        #expect(diff.needsBuilding == [scene3DLayersID(3), scene3DLayersID(4)])
        #expect(!diff.isEmpty)
        #expect(Scene3DLayerDiff(old: old, new: old).isEmpty)
    }

    @Test("layer node names are stable")
    func layerNames() {
        #expect(Scene3DLayer.floors.nodeName == "plan.floors")
        #expect(Scene3DLayer.walls.nodeName == "plan.walls")
        #expect(Scene3DLayer.openings.nodeName == "plan.openings")
        #expect(Scene3DLayer.objects.nodeName == "plan.objects")
        #expect(Scene3DLayer.furniture.nodeName == "layout.furniture")
        #expect(Set(Scene3DLayer.allCases.map(\.nodeName)).count == Scene3DLayer.allCases.count)
    }
}

import Foundation
import SceneKit
import simd
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// What the 3D scene does when the plan is edited while the room is open: it rebuilds only
/// what the edit changed. The plans are built by hand; the edit engine has its own tests.
@MainActor
@Suite("Edited plan in the 3D scene")
struct PlanEditSceneGraphTests {
    // MARK: Fixture

    /// One 4 x 3 m room with four walls, a door in the first and a window in the third.
    private struct EditedRoom {
        let roomID = UUID()
        let wallIDs = [UUID(), UUID(), UUID(), UUID()]
        let doorID = UUID()
        let windowID = UUID()

        /// `depth` moves the third wall (and the ends of its neighbours) along z.
        func plan(depth: Double = 3) -> FloorPlan {
            let corners = [
                PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: depth), PlanPoint(x: 0, z: depth),
            ]
            return FloorPlan(
                rooms: [FloorPlan.Room(id: roomID, name: "Studio", polygon: corners)],
                walls: (0..<4).map { index in
                    FloorPlan.Wall(
                        id: wallIDs[index], roomID: roomID, start: corners[index], end: corners[(index + 1) % 4],
                        thickness: 0.1, height: 2.5
                    )
                },
                doors: [
                    FloorPlan.Door(
                        id: doorID, wallID: wallIDs[0], start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 1.9, z: 0),
                        height: 2.1
                    ),
                ],
                windows: [
                    FloorPlan.Window(
                        id: windowID, wallID: wallIDs[2], start: PlanPoint(x: 3, z: depth), end: PlanPoint(x: 2, z: depth),
                        height: 1.2, sillHeight: 0.9
                    ),
                ]
            )
        }
    }

    private func shownGraph(_ plan: FloorPlan) -> FloorPlanSceneGraph {
        let registry = SceneKitResourceRegistry()
        let graph = FloorPlanSceneGraph(registry: registry, parametricCache: ParametricNodeCache(registry: registry))
        _ = graph.update(plan: plan, appearance: .standard)
        return graph
    }

    private func openingNames(of graph: FloorPlanSceneGraph) throws -> Set<String> {
        let roots = graph.scene.rootNode.childNodes
        let layer = try #require(roots.first { $0.name == Scene3DLayer.openings.rawValue })
        return Set(layer.childNodes.compactMap { $0.name })
    }

    // MARK: Tests

    @Test("the same plan again changes nothing")
    func identicalPlan() {
        let room = EditedRoom()
        let graph = shownGraph(room.plan())
        let walls = graph.wallNodes
        let floors = graph.floorNodes

        let result = graph.update(plan: room.plan(), appearance: .standard)

        #expect(result == .unchanged)
        #expect(graph.wallNodes == walls)
        #expect(graph.floorNodes == floors)
    }

    @Test("a free wall that moves is rebuilt; every other wall and the floor keep their nodes")
    func movedFreeWall() throws {
        let room = EditedRoom()
        let partition = FloorPlan.Wall(
            id: UUID(), roomID: nil, start: PlanPoint(x: 2.5, z: 1), end: PlanPoint(x: 2.5, z: 2),
            thickness: 0.1, height: 2.5
        )
        var plan = room.plan()
        plan.walls.append(partition)
        let graph = shownGraph(plan)
        let before = graph.wallNodes
        let floorBefore = try #require(graph.floorNodes[room.roomID])

        var edited = plan
        edited.walls[4].start.x = 3
        edited.walls[4].end.x = 3
        let result = graph.update(plan: edited, appearance: .standard)

        #expect(result == .changed)
        #expect(graph.wallNodes.count == 5)
        for id in room.wallIDs {
            #expect(graph.wallNodes[id] === before[id])
        }
        let moved = try #require(graph.wallNodes[partition.id])
        #expect(moved !== before[partition.id])
        #expect(before[partition.id]?.parent == nil, "The old node left the scene")
        #expect(graph.floorNodes[room.roomID] === floorBefore)
    }

    @Test("moving a room's wall rebuilds that wall, its neighbours and the floor, not the opposite wall")
    func movedRoomWall() throws {
        let room = EditedRoom()
        let graph = shownGraph(room.plan())
        let before = graph.wallNodes
        let floorBefore = try #require(graph.floorNodes[room.roomID])

        let result = graph.update(plan: room.plan(depth: 3.5), appearance: .standard)

        #expect(result == .changed)
        #expect(graph.wallNodes[room.wallIDs[0]] === before[room.wallIDs[0]])
        for index in 1...3 {
            #expect(graph.wallNodes[room.wallIDs[index]] !== before[room.wallIDs[index]])
        }
        let floorAfter = try #require(graph.floorNodes[room.roomID])
        #expect(floorAfter !== floorBefore)
        #expect(floorBefore.parent == nil)
        let names = try openingNames(of: graph)
        #expect(names == [room.doorID.uuidString, room.windowID.uuidString])
    }

    @Test("an added wall adds exactly one node")
    func addedWall() {
        let room = EditedRoom()
        let graph = shownGraph(room.plan())
        let before = graph.wallNodes
        let added = FloorPlan.Wall(
            id: UUID(), roomID: nil, start: PlanPoint(x: 2.5, z: 1), end: PlanPoint(x: 2.5, z: 2),
            thickness: 0.1, height: 2.5
        )

        var edited = room.plan()
        edited.walls.append(added)
        let result = graph.update(plan: edited, appearance: .standard)

        #expect(result == .changed)
        #expect(graph.wallNodes.count == 5)
        #expect(graph.wallNodes[added.id] != nil)
        for (id, node) in before {
            #expect(graph.wallNodes[id] === node)
        }
    }

    @Test("a deleted wall takes its node and its door along")
    func deletedWall() throws {
        let room = EditedRoom()
        let graph = shownGraph(room.plan())
        let before = graph.wallNodes
        let namesBefore = try openingNames(of: graph)
        #expect(namesBefore == [room.doorID.uuidString, room.windowID.uuidString])

        var edited = room.plan()
        edited.walls.removeFirst()
        edited.doors = []
        let result = graph.update(plan: edited, appearance: .standard)

        #expect(result == .changed)
        #expect(graph.wallNodes[room.wallIDs[0]] == nil)
        #expect(before[room.wallIDs[0]]?.parent == nil)
        for id in room.wallIDs.dropFirst() {
            #expect(graph.wallNodes[id] === before[id])
        }
        let namesAfter = try openingNames(of: graph)
        #expect(namesAfter == [room.windowID.uuidString])
    }

    @Test("an edit leaves the camera where the user put it")
    func cameraStays() {
        let room = EditedRoom()
        let graph = shownGraph(room.plan())
        graph.cameraNode.simdPosition = SIMD3<Float>(1, 2, 3)

        let result = graph.update(plan: room.plan(depth: 5), appearance: .standard)

        #expect(result == .changed)
        #expect(graph.cameraNode.simdPosition == SIMD3<Float>(1, 2, 3))
    }
}

import Foundation
import Testing
@testable import ScanSpaceKit

private let planSolidTestTolerance = 1e-9

private func planSolidTestWall(
    from start: PlanPoint, to end: PlanPoint, thickness: Double = 0.1, height: Double = 2.5, id: UUID = RoomTestIDs.id(100)
) -> FloorPlan.Wall {
    FloorPlan.Wall(id: id, start: start, end: end, thickness: thickness, height: height)
}

private func planSolidTestVolume(_ solids: [PlanSolid]) -> Double {
    solids.reduce(0) { $0 + $1.size.x * $1.size.y * $1.size.z }
}

private func planSolidTestWalls(_ shell: PlanShell) -> [PlanSolid] {
    shell.solids.filter { $0.kind == .wall }
}

private func planSolidTestNear(_ a: Double, _ b: Double) -> Bool {
    abs(a - b) < 1e-6
}

struct PlanSolidBuilderTests {
    @Test("empty plan gives an empty shell")
    func emptyPlan() {
        let shell = PlanSolidBuilder.makeShell(for: .empty)
        #expect(shell.solids.isEmpty)
        #expect(shell.floors.isEmpty)
        #expect(shell.bounds == nil)
        #expect(shell.maxHeight == 0)
    }

    @Test("plain +x wall: centre, size, rotation, corner extension")
    func plainWallAlongX() throws {
        let plan = FloorPlan(walls: [planSolidTestWall(from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0))])
        let solid = try #require(PlanSolidBuilder.makeShell(for: plan).solids.first)
        #expect(PlanSolidBuilder.makeShell(for: plan).solids.count == 1)
        #expect(solid.kind == .wall)
        #expect(planSolidTestNear(solid.center.x, 2) && planSolidTestNear(solid.center.y, 1.25))
        #expect(planSolidTestNear(solid.size.x, 4.1) && planSolidTestNear(solid.size.y, 2.5))
        #expect(planSolidTestNear(solid.size.z, 0.1))
        #expect(planSolidTestNear(solid.rotationRadians, 0))
    }

    @Test("plain +z wall rotates a quarter turn so local X follows the wall")
    func plainWallAlongZ() throws {
        let plan = FloorPlan(walls: [planSolidTestWall(from: PlanPoint(x: 1, z: 0), to: PlanPoint(x: 1, z: 3))])
        let solid = try #require(PlanSolidBuilder.makeShell(for: plan).solids.first)
        let axis = PlanGeometry.widthAxis(rotationRadians: solid.rotationRadians)
        #expect(planSolidTestNear(axis.x, 0) && planSolidTestNear(axis.z, 1))
        #expect(planSolidTestNear(solid.center.z, 1.5))
    }

    @Test("45 degree wall: local X rotated equals the wall direction")
    func diagonalWall() throws {
        let start = PlanPoint(x: 0, z: 0)
        let end = PlanPoint(x: 2, z: 2)
        let plan = FloorPlan(walls: [planSolidTestWall(from: start, to: end)])
        let solid = try #require(PlanSolidBuilder.makeShell(for: plan).solids.first)
        let axis = PlanGeometry.widthAxis(rotationRadians: solid.rotationRadians)
        let direction = try #require(PlanGeometry.direction(from: start, to: end))
        #expect(planSolidTestNear(axis.x, direction.x) && planSolidTestNear(axis.z, direction.z))
        #expect(planSolidTestNear(solid.center.x, 1) && planSolidTestNear(solid.center.z, 1))
    }

    @Test("wall with one door gives two full pieces and a lintel; volume matches")
    func wallWithDoor() {
        let wall = planSolidTestWall(from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0))
        let door = FloorPlan.Door(wallID: wall.id, start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 2, z: 0), height: 2)
        let walls = planSolidTestWalls(PlanSolidBuilder.makeShell(for: FloorPlan(walls: [wall], doors: [door])))
        #expect(walls.count == 3)
        #expect(walls.filter { planSolidTestNear($0.size.y, 2.5) }.count == 2)
        let lintel = walls.first { planSolidTestNear($0.size.y, 0.5) }
        #expect(lintel != nil)
        #expect(planSolidTestNear(lintel?.center.y ?? 0, 2.25))
        let term0: Double = 4.1 * 0.1 * 2.5
        let term1: Double = 1.0 * 2.0 * 0.1
        let expected: Double = term0 - term1
        #expect(planSolidTestNear(planSolidTestVolume(walls), expected))
    }

    @Test("window gives two pieces, a lintel and a sill piece")
    func wallWithWindow() {
        let wall = planSolidTestWall(from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0))
        let window = FloorPlan.Window(
            wallID: wall.id, start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 2.5, z: 0), height: 1.2, sillHeight: 0.9
        )
        let walls = planSolidTestWalls(PlanSolidBuilder.makeShell(for: FloorPlan(walls: [wall], windows: [window])))
        #expect(walls.count == 4)
        #expect(walls.contains { planSolidTestNear($0.size.y, 0.9) && planSolidTestNear($0.center.y, 0.45) })
        #expect(walls.contains { planSolidTestNear($0.size.y, 0.4) && planSolidTestNear($0.center.y, 2.3) })
        let term0: Double = 4.1 * 0.1 * 2.5
        let term1: Double = 1.5 * 1.2 * 0.1
        let expected: Double = term0 - term1
        #expect(planSolidTestNear(planSolidTestVolume(walls), expected))
    }

    @Test("two features on one wall")
    func twoFeatures() {
        let wall = planSolidTestWall(from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 6, z: 0))
        let door = FloorPlan.Door(wallID: wall.id, start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 2, z: 0), height: 2)
        let window = FloorPlan.Window(
            wallID: wall.id, start: PlanPoint(x: 3, z: 0), end: PlanPoint(x: 4, z: 0), height: 1, sillHeight: 1
        )
        let walls = planSolidTestWalls(PlanSolidBuilder.makeShell(for: FloorPlan(walls: [wall], doors: [door], windows: [window])))
        let term0: Double = 6.1 * 0.1 * 2.5
        let term1: Double = 1.0 * 2.0 * 0.1
        let term2: Double = 1.0 * 1.0 * 0.1
        let expected: Double = term0 - term1 - term2
        #expect(planSolidTestNear(planSolidTestVolume(walls), expected))
        #expect(walls.filter { planSolidTestNear($0.size.y, 2.5) }.count == 3)
    }

    @Test("overlapping features are merged without double cutting")
    func overlappingFeatures() {
        let wall = planSolidTestWall(from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0))
        let first = FloorPlan.Opening(wallID: wall.id, start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 2, z: 0), height: 2)
        let second = FloorPlan.Opening(wallID: wall.id, start: PlanPoint(x: 1.5, z: 0), end: PlanPoint(x: 3, z: 0), height: 2)
        let walls = planSolidTestWalls(PlanSolidBuilder.makeShell(for: FloorPlan(walls: [wall], openings: [first, second])))
        #expect(walls.count == 3)
        let term0: Double = 4.1 * 0.1 * 2.5
        let term1: Double = 2.0 * 2.0 * 0.1
        let expected: Double = term0 - term1
        #expect(planSolidTestNear(planSolidTestVolume(walls), expected))
    }

    @Test("feature at the very end of a wall leaves one full piece and a lintel that reaches the corner")
    func featureAtEnd() {
        let wall = planSolidTestWall(from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0))
        let door = FloorPlan.Door(wallID: wall.id, start: PlanPoint(x: 3, z: 0), end: PlanPoint(x: 4, z: 0), height: 2)
        let walls = planSolidTestWalls(PlanSolidBuilder.makeShell(for: FloorPlan(walls: [wall], doors: [door])))
        #expect(walls.count == 2)
        // The outer end is extended by half the thickness (0.05 m), lintel included, so the
        // hole under the lintel is 1.05 m long: a full piece of 3.05 m plus a 1.05 m lintel.
        let lintel = walls.first { planSolidTestNear($0.size.y, 0.5) }
        #expect(planSolidTestNear(lintel?.size.x ?? 0, 1.05))
        let term0: Double = 4.1 * 0.1 * 2.5
        let term1: Double = 1.05 * 2.0 * 0.1
        let expected: Double = term0 - term1
        #expect(planSolidTestNear(planSolidTestVolume(walls), expected))
    }

    @Test("feature wider than the wall is clamped and never traps")
    func featureWiderThanWall() {
        let wall = planSolidTestWall(from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 2, z: 0))
        let door = FloorPlan.Door(wallID: wall.id, start: PlanPoint(x: -3, z: 0), end: PlanPoint(x: 5, z: 0), height: 2)
        let shell = PlanSolidBuilder.makeShell(for: FloorPlan(walls: [wall], doors: [door]))
        let walls = planSolidTestWalls(shell)
        #expect(walls.count == 1)
        #expect(planSolidTestNear(walls[0].size.y, 0.5))
        let panel = shell.solids.first { $0.kind == .door }
        #expect(planSolidTestNear(panel?.size.x ?? 0, 2))
    }

    @Test("door and window panels sit in the gap")
    func panels() throws {
        let shell = PlanSolidBuilder.makeShell(for: .roomTestStudio())
        let door = try #require(shell.solids.first { $0.kind == .door })
        #expect(door.elementID == RoomTestIDs.door)
        #expect(planSolidTestNear(door.center.x, 0.95) && planSolidTestNear(door.center.z, 3))
        #expect(planSolidTestNear(door.center.y, 1.0))
        #expect(planSolidTestNear(door.size.x, 0.9) && planSolidTestNear(door.size.y, 2.0))
        #expect(planSolidTestNear(door.size.z, PlanSolidBuilder.panelThickness))
        let window = try #require(shell.solids.first { $0.kind == .window })
        #expect(planSolidTestNear(window.center.x, 1.75) && planSolidTestNear(window.center.y, 1.5))
        #expect(planSolidTestNear(window.size.x, 1.5) && planSolidTestNear(window.size.y, 1.2))
    }

    @Test("opening leaves a hole and no panel")
    func openingHasNoPanel() {
        let wall = planSolidTestWall(from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0))
        let opening = FloorPlan.Opening(wallID: wall.id, start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 2, z: 0), height: 2)
        let shell = PlanSolidBuilder.makeShell(for: FloorPlan(walls: [wall], openings: [opening]))
        #expect(shell.solids.allSatisfy { $0.kind == .wall })
        #expect(shell.solids.count == 3)
    }

    @Test("unattached door still gets a panel rotated along its own span")
    func unattachedFeature() throws {
        let door = FloorPlan.Door(start: PlanPoint(x: 1, z: 1), end: PlanPoint(x: 1, z: 2), height: 2)
        let solid = try #require(PlanSolidBuilder.makeShell(for: FloorPlan(doors: [door])).solids.first)
        let axis = PlanGeometry.widthAxis(rotationRadians: solid.rotationRadians)
        #expect(solid.kind == .door)
        #expect(planSolidTestNear(axis.x, 0) && planSolidTestNear(axis.z, 1))
        #expect(planSolidTestNear(solid.center.z, 1.5))
    }

    @Test("object box includes elevation and rotation")
    func objectBox() throws {
        let object = FloorPlan.ExistingObject(
            category: PlanObjectCategory.table, center: PlanPoint(x: 2, z: 1), elevation: 0.5,
            width: 1, depth: 0.5, height: 0.8, rotationDegrees: 90
        )
        let solid = try #require(PlanSolidBuilder.makeShell(for: FloorPlan(objects: [object])).solids.first)
        #expect(solid.kind == .object && solid.category == PlanObjectCategory.table)
        #expect(planSolidTestNear(solid.center.y, 0.9))
        #expect(planSolidTestNear(solid.size.x, 1) && planSolidTestNear(solid.size.y, 0.8) && planSolidTestNear(solid.size.z, 0.5))
        #expect(planSolidTestNear(solid.rotationRadians, .pi / 2))
    }

    @Test("floors: one per room with at least three corners")
    func floors() {
        let good = FloorPlan.Room(name: "A", polygon: [PlanPoint(x: 0, z: 0), PlanPoint(x: 1, z: 0), PlanPoint(x: 1, z: 1)])
        let bad = FloorPlan.Room(name: "B", polygon: [PlanPoint(x: 0, z: 0), PlanPoint(x: 1, z: 0)])
        let shell = PlanSolidBuilder.makeShell(for: FloorPlan(rooms: [good, bad]))
        #expect(shell.floors == [PlanFloor(roomID: good.id, polygon: good.polygon)])
    }

    @Test("studio has the expected solids, floor, bounds and height")
    func studioCounts() {
        let shell = PlanSolidBuilder.makeShell(for: .roomTestStudio())
        #expect(planSolidTestWalls(shell).count == 9)
        #expect(shell.solids.filter { $0.kind == .door }.count == 1)
        #expect(shell.solids.filter { $0.kind == .window }.count == 1)
        #expect(shell.solids.filter { $0.kind == .object }.count == 1)
        #expect(shell.solids.count == 12)
        #expect(shell.floors.count == 1)
        #expect(planSolidTestNear(shell.maxHeight, 2.5))
        #expect(shell.bounds != nil)
    }

    @Test("invalid sizes and non-finite values are skipped")
    func invalidInput() {
        let nan = Double.nan
        let walls = [
            planSolidTestWall(from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 0, z: 0)),
            planSolidTestWall(from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 1, z: 0), thickness: 0),
            planSolidTestWall(from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 1, z: 0), height: -1),
            planSolidTestWall(from: PlanPoint(x: nan, z: 0), to: PlanPoint(x: 1, z: 0)),
        ]
        let objects = [
            FloorPlan.ExistingObject(category: "x", center: PlanPoint(x: 0, z: 0), width: 0, depth: 1, height: 1),
            FloorPlan.ExistingObject(category: "x", center: PlanPoint(x: nan, z: 0), width: 1, depth: 1, height: 1),
        ]
        let door = FloorPlan.Door(start: PlanPoint(x: 0, z: 0), end: PlanPoint(x: 0, z: 0), height: 2)
        let shell = PlanSolidBuilder.makeShell(for: FloorPlan(walls: walls, doors: [door], objects: objects))
        #expect(shell.solids.isEmpty)
    }
}

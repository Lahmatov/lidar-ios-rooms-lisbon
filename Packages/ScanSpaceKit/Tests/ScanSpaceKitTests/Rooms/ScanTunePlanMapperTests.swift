import Foundation
import simd
import Testing
@testable import ScanSpaceKit

@Suite("FloorPlanMapper: duplicate features, clamping, whole-wall openings and object alignment")
struct ScanTunePlanMapperTests {
    private typealias Support = RoomMapperTestSupport

    private let roomA = RoomTestIDs.id(1)
    private let roomB = RoomTestIDs.id(2)
    private let northWall = RoomTestIDs.id(101)
    private let eastWallA = RoomTestIDs.id(102)
    private let southWall = RoomTestIDs.id(103)
    private let westWallB = RoomTestIDs.id(108)

    private func map(
        rooms: [CapturedRoomDTO] = [],
        surfaces: [CapturedSurfaceDTO] = [],
        objects: [CapturedObjectDTO] = []
    ) -> FloorPlan {
        FloorPlanMapper.makeFloorPlan(from: CapturedStructureDTO(rooms: rooms, surfaces: surfaces, objects: objects))
    }

    /// The 4 × 3 m studio: north 101, east 102, south 103, west 104.
    private func studioWalls() -> [CapturedSurfaceDTO] {
        Support.rectangleWalls(firstID: 101, minX: 0, minZ: 0, maxX: 4, maxZ: 3)
    }

    /// Room A (0…4 × 0…3, walls 101–104) and room B (4…7 × 0…3, walls 105–108) sharing
    /// the partition at x = 4: A's east wall 102 and B's west wall 108 (offset by
    /// `partitionOffset` towards B).
    private func twoRooms(partitionOffset: Double = 0) -> (rooms: [CapturedRoomDTO], walls: [CapturedSurfaceDTO]) {
        let wallsA = Support.rectangleWalls(firstID: 101, minX: 0, minZ: 0, maxX: 4, maxZ: 3, roomID: roomA)
        let wallsB = Support.rectangleWalls(
            firstID: 105, minX: 4 + partitionOffset, minZ: 0, maxX: 7, maxZ: 3, roomID: roomB
        )
        return ([CapturedRoomDTO(id: roomA), CapturedRoomDTO(id: roomB)], wallsA + wallsB)
    }

    // MARK: - (i) Duplicate features

    @Test("a door reported by both rooms of a shared partition is kept once", arguments: [0.0, 0.15])
    func duplicateDoorIsKeptOnce(partitionOffset: Double) throws {
        let structure = twoRooms(partitionOffset: partitionOffset)
        let fromA = Support.surface(
            .door(isOpen: false), id: RoomTestIDs.id(120), from: PlanPoint(x: 4, z: 1), to: PlanPoint(x: 4, z: 1.9),
            height: 2.0, parentID: eastWallA, roomID: roomA
        )
        let fromB = Support.surface(
            .door(isOpen: true), id: RoomTestIDs.id(121),
            from: PlanPoint(x: 4 + partitionOffset, z: 1.88), to: PlanPoint(x: 4 + partitionOffset, z: 0.98),
            height: 2.0, parentID: westWallB, roomID: roomB
        )

        let plan = map(rooms: structure.rooms, surfaces: structure.walls + [fromA, fromB])

        #expect(plan.doors.map(\.id) == [RoomTestIDs.id(120)])
        let door = try #require(plan.doors.first)
        #expect(door.wallID == eastWallA)
        #expect(door.isOpen == false)

        // Both sides of the partition are open at the door (z 1…1.9), in 3D …
        let solids = PlanSolidBuilder.makeShell(for: plan).solids
        for wallID in [eastWallA, westWallB] {
            let pieces = solids.filter { $0.kind == .wall && $0.elementID == wallID }
            let inDoorway = pieces.filter { piece in
                abs(piece.center.z - 1.45) < piece.size.x / 2 && abs(piece.center.y - 1) < piece.size.y / 2
            }
            #expect(!pieces.isEmpty)
            #expect(inDoorway.isEmpty)
        }
        // … and in 2D the gap reaches across both walls.
        let layout = PlanLayout.make(plan: plan, size: CGSize(width: 700, height: 400), unit: .cm)
        let transform = try #require(layout.transform)
        let gapCorners = try #require(layout.doors.first?.gap)
        let gapXs = gapCorners.map { transform.planPoint($0).x }
        let leftmost = try #require(gapXs.min())
        let rightmost = try #require(gapXs.max())
        #expect(leftmost <= 3.95 + 1e-3)
        #expect(rightmost >= 4.05 + partitionOffset - 1e-3)
    }

    @Test("duplicate windows and openings are removed per kind; distinct ones are kept")
    func duplicatesAreRemovedPerKind() {
        let structure = twoRooms()
        let surfaces = structure.walls + [
            Support.surface(
                .window, id: RoomTestIDs.id(130), from: PlanPoint(x: 4, z: 0.5), to: PlanPoint(x: 4, z: 1.5),
                bottom: 0.9, height: 1.2, parentID: eastWallA
            ),
            Support.surface(
                .window, id: RoomTestIDs.id(131), from: PlanPoint(x: 4, z: 0.52), to: PlanPoint(x: 4, z: 1.5),
                bottom: 0.9, height: 1.2, parentID: westWallB
            ),
            // Same place, but an opening: a different kind is never a duplicate.
            Support.surface(
                .opening, id: RoomTestIDs.id(132), from: PlanPoint(x: 4, z: 0.5), to: PlanPoint(x: 4, z: 1.5),
                bottom: 0.9, height: 1.2, parentID: eastWallA
            ),
            // Half overlapping: a second window, not a duplicate.
            Support.surface(
                .window, id: RoomTestIDs.id(133), from: PlanPoint(x: 4, z: 1.0), to: PlanPoint(x: 4, z: 2.0),
                bottom: 0.9, height: 1.2, parentID: westWallB
            ),
        ]

        let plan = map(rooms: structure.rooms, surfaces: surfaces)

        #expect(plan.windows.map(\.id) == [RoomTestIDs.id(130), RoomTestIDs.id(133)])
        #expect(plan.openings.map(\.id) == [RoomTestIDs.id(132)])
    }

    @Test("doors side by side on one wall are both kept")
    func neighbouringDoorsAreKept() {
        let doors = [
            Support.surface(
                .door(isOpen: false), id: RoomTestIDs.id(120), from: PlanPoint(x: 0.5, z: 3), to: PlanPoint(x: 1.4, z: 3),
                height: 2.0, parentID: southWall
            ),
            Support.surface(
                .door(isOpen: false), id: RoomTestIDs.id(121), from: PlanPoint(x: 1.5, z: 3), to: PlanPoint(x: 2.4, z: 3),
                height: 2.0, parentID: southWall
            ),
        ]

        let plan = map(surfaces: studioWalls() + doors)

        #expect(plan.doors.map(\.id) == [RoomTestIDs.id(120), RoomTestIDs.id(121)])
    }

    // MARK: - (ii) Clamping and dropping

    @Test("a feature longer than its wall is clamped to the wall's span")
    func featureIsClampedToTheWall() throws {
        let window = Support.surface(
            .window, id: RoomTestIDs.id(130), from: PlanPoint(x: -0.2, z: 0), to: PlanPoint(x: 4.3, z: 0),
            bottom: 0.9, height: 1.2, parentID: northWall
        )

        let plan = map(surfaces: studioWalls() + [window])

        let mapped = try #require(plan.windows.first)
        let wall = try #require(plan.wall(id: northWall))
        #expect(Support.isClose(mapped.start, wall.start))
        #expect(Support.isClose(mapped.end, wall.end))
        #expect(mapped.width <= wall.length + 1e-9)
    }

    @Test("a feature entirely beyond its wall's end, with no other wall to take it, is dropped")
    func featureBeyondItsWallIsDropped() {
        let door = Support.surface(
            .door(isOpen: false), id: RoomTestIDs.id(120), from: PlanPoint(x: 4.5, z: 0), to: PlanPoint(x: 5.3, z: 0),
            height: 2.0, parentID: northWall
        )

        let plan = map(surfaces: studioWalls() + [door])

        #expect(plan.doors.isEmpty)
    }

    @Test("a feature beyond its parent's end moves to the collinear wall it lies on")
    func featureBeyondItsWallMovesToTheNeighbour() throws {
        let extensionWall = Support.wall(RoomTestIDs.id(109), from: PlanPoint(x: 4, z: 0), to: PlanPoint(x: 6, z: 0))
        let door = Support.surface(
            .door(isOpen: false), id: RoomTestIDs.id(120), from: PlanPoint(x: 4.5, z: 0), to: PlanPoint(x: 5.3, z: 0),
            height: 2.0, parentID: northWall
        )

        let plan = map(surfaces: studioWalls() + [extensionWall, door])

        let mapped = try #require(plan.doors.first)
        #expect(mapped.wallID == extensionWall.id)
        #expect(Support.isClose(mapped.width, 0.8))
    }

    // MARK: - (iii) Whole-wall openings

    @Test("an opening from the floor across (almost) the whole wall is snapped to the wall and leaves no sliver")
    func wholeWallOpeningLeavesNoSliver() throws {
        let opening = Support.surface(
            .opening, id: RoomTestIDs.id(131), from: PlanPoint(x: 0.02, z: 0), to: PlanPoint(x: 3.97, z: 0),
            bottom: 0.02, height: 2.48, parentID: northWall
        )

        let plan = map(surfaces: studioWalls() + [opening])

        let mapped = try #require(plan.openings.first)
        let wall = try #require(plan.wall(id: northWall))
        #expect(mapped.start == wall.start)
        #expect(mapped.end == wall.end)
        #expect(mapped.sillHeight == 0)
        #expect(Support.isClose(mapped.height, 2.5, tolerance: 1e-3))
        let pieces = PlanSolidBuilder.makeShell(for: plan).solids.filter { $0.kind == .wall && $0.elementID == northWall }
        #expect(pieces.allSatisfy { $0.size.x >= 0.05 && $0.size.y >= 0.05 })
    }

    @Test("an opening that does not span the wall keeps its sill and ends")
    func partialOpeningIsUnchanged() throws {
        let opening = Support.surface(
            .opening, id: RoomTestIDs.id(131), from: PlanPoint(x: 1, z: 0), to: PlanPoint(x: 2, z: 0),
            bottom: 0.02, height: 2.0, parentID: northWall
        )

        let mapped = try #require(map(surfaces: studioWalls() + [opening]).openings.first)

        #expect(Support.isClose(mapped.sillHeight, 0.02))
        #expect(Support.isClose(mapped.start, PlanPoint(x: 1, z: 0)))
        #expect(Support.isClose(mapped.end, PlanPoint(x: 2, z: 0)))
    }

    @Test("a high opening across the whole wall keeps its sill")
    func highWholeWallOpeningKeepsItsSill() throws {
        let opening = Support.surface(
            .opening, id: RoomTestIDs.id(131), from: PlanPoint(x: 0.02, z: 0), to: PlanPoint(x: 3.98, z: 0),
            bottom: 1.0, height: 0.5, parentID: northWall
        )

        let mapped = try #require(map(surfaces: studioWalls() + [opening]).openings.first)

        #expect(Support.isClose(mapped.sillHeight, 1.0))
        #expect(Support.isClose(mapped.start, PlanPoint(x: 0.02, z: 0)))
    }

    // MARK: - (iv) Object alignment

    @Test(
        "an object near a wall and almost parallel to it is aligned to the wall",
        arguments: [(3.0, 0.0), (-4.5, 0.0), (88.0, 90.0), (183.0, 180.0)]
    )
    func objectNearAWallIsAligned(yawDegrees: Double, expected: Double) throws {
        // Back edge about 5 cm from the south wall (z = 3).
        let sofa = Support.object(
            RoomTestIDs.id(140), category: PlanObjectCategory.sofa, center: PlanPoint(x: 2, z: 2.5),
            width: 2, height: 0.8, depth: 0.9, yawDegrees: yawDegrees
        )
        let rotated = abs(expected.remainder(dividingBy: 180)) > 1
        let shelf = Support.object(
            RoomTestIDs.id(140), category: PlanObjectCategory.storage, center: PlanPoint(x: 3.65, z: 1.5),
            width: 1.2, height: 2, depth: 0.6, yawDegrees: yawDegrees
        )

        let object = try #require(map(surfaces: studioWalls(), objects: [rotated ? shelf : sofa]).objects.first)

        let difference = (object.rotationDegrees - expected).remainder(dividingBy: 360)
        #expect(abs(difference) < 1e-3)
        #expect(Support.isClose(object.center, rotated ? PlanPoint(x: 3.65, z: 1.5) : PlanPoint(x: 2, z: 2.5)))
        #expect(object.rotationDegrees > -180 && object.rotationDegrees <= 180)
    }

    @Test("objects turned more than 5° from the wall, or away from walls, keep their yaw")
    func objectsAreNotAlignedOutsideTheTolerances() throws {
        let skewed = Support.object(
            RoomTestIDs.id(140), category: PlanObjectCategory.sofa, center: PlanPoint(x: 2, z: 2.5),
            width: 2, height: 0.8, depth: 0.9, yawDegrees: 7
        )
        let middle = Support.object(
            RoomTestIDs.id(141), category: PlanObjectCategory.table, center: PlanPoint(x: 2, z: 1.5),
            width: 1.2, height: 0.75, depth: 0.8, yawDegrees: 3
        )

        let objects = map(surfaces: studioWalls(), objects: [skewed, middle]).objects

        #expect(objects.count == 2)
        guard objects.count == 2 else { return }
        #expect(Support.isClose(objects[0].rotationDegrees, 7, tolerance: 1e-3))
        #expect(Support.isClose(objects[1].rotationDegrees, 3, tolerance: 1e-3))
    }

    // MARK: - Clean-up of mapped plans

    @Test("a mapped skewed studio is cleaned without moving anything more than 5 cm")
    func mappedPlanCleansUp() throws {
        let room = RoomTestIDs.id(1)
        let corners = scanTunePlanRectangleCorners(width: 4, depth: 3)
        let turns = [0.4, -0.3, 0.5, -0.2]
        let walls = corners.indices.map { index -> CapturedSurfaceDTO in
            let skewed = scanTunePlanRotatedWall(
                101 + UInt8(index), corners[index], corners[(index + 1) % 4], degrees: turns[index]
            )
            return Support.wall(skewed.id, from: skewed.start, to: skewed.end, roomID: room)
        }
        let plan = map(rooms: [CapturedRoomDTO(id: room)], surfaces: walls)

        let result = scanTunePlanProcess(plan)

        #expect(result.report.straightenedWallCount == 4)
        #expect(scanTunePlanAreRightAngled(result.plan.walls, tolerance: 1e-6))
        #expect(result.report.largestShiftMeters <= 0.05 + scanTunePlanTolerance)
        let before = try #require(plan.rooms.first)
        let after = try #require(result.plan.rooms.first)
        #expect(scanTunePlanRelativeAreaChange(before.polygon, after.polygon) < 0.01)
    }
}

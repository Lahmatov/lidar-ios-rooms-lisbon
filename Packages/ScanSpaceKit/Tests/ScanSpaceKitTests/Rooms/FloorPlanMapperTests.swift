import Foundation
import simd
import Testing
@testable import ScanSpaceKit

@Suite("FloorPlanMapper: RoomPlan DTOs to FloorPlan")
struct FloorPlanMapperTests {
    private typealias Support = RoomMapperTestSupport

    private func map(
        rooms: [CapturedRoomDTO] = [],
        surfaces: [CapturedSurfaceDTO] = [],
        objects: [CapturedObjectDTO] = []
    ) -> FloorPlan {
        FloorPlanMapper.makeFloorPlan(from: CapturedStructureDTO(rooms: rooms, surfaces: surfaces, objects: objects))
    }

    /// Walls of the 4 × 3 m studio: north 101, east 102, south 103 (runs −x), west 104.
    private func studioWalls(floorY: Double = 0, roomID: UUID? = nil) -> [CapturedSurfaceDTO] {
        Support.rectangleWalls(firstID: 101, minX: 0, minZ: 0, maxX: 4, maxZ: 3, floorY: floorY, roomID: roomID)
    }

    private let northWall = RoomTestIDs.id(101)
    private let eastWall = RoomTestIDs.id(102)
    private let southWall = RoomTestIDs.id(103)
    private let westWall = RoomTestIDs.id(104)

    // MARK: - Walls

    @Test func axisAlignedWallRunsAlongLocalXCentredOnItsPosition() throws {
        let wallID = RoomTestIDs.id(100)
        let dto = CapturedSurfaceDTO(
            id: wallID,
            category: .wall,
            dimensions: SIMD3<Float>(4, 2.5, 0),
            transform: CapturedPose.matrix(position: SIMD3<Float>(2, 1.25, 0))
        )

        let plan = map(surfaces: [dto])

        #expect(plan.walls.count == 1)
        let wall = try #require(plan.walls.first)
        #expect(wall.id == wallID)
        #expect(Support.isClose(wall.start, PlanPoint(x: 0, z: 0)))
        #expect(Support.isClose(wall.end, PlanPoint(x: 4, z: 0)))
        #expect(Support.isClose(wall.height, 2.5))
        #expect(wall.roomID == nil)
    }

    @Test func wallRotatedBy90DegreesRunsTowardsNegativeZ() throws {
        // Local +X → (cos 90°, −sin 90°) = (0, −1) in plan (x, z).
        let dto = CapturedSurfaceDTO(
            id: RoomTestIDs.id(100),
            category: .wall,
            dimensions: SIMD3<Float>(2, 2.5, 0),
            transform: CapturedPose.matrix(position: SIMD3<Float>(1, 1.25, 1), yaw: .pi / 2)
        )

        let wall = try #require(map(surfaces: [dto]).walls.first)

        #expect(Support.isClose(wall.start, PlanPoint(x: 1, z: 2)))
        #expect(Support.isClose(wall.end, PlanPoint(x: 1, z: 0)))
    }

    @Test func wallRotatedBy45DegreesRunsTowardsPositiveXNegativeZ() throws {
        // Local +X → (cos 45°, −sin 45°) = (0.7071, −0.7071).
        let dto = CapturedSurfaceDTO(
            id: RoomTestIDs.id(100),
            category: .wall,
            dimensions: SIMD3<Float>(2, 2.5, 0),
            transform: CapturedPose.matrix(position: SIMD3<Float>(0, 1.25, 0), yaw: .pi / 4)
        )

        let wall = try #require(map(surfaces: [dto]).walls.first)

        let half = 0.5.squareRoot()
        #expect(Support.isClose(wall.start, PlanPoint(x: -half, z: half)))
        #expect(Support.isClose(wall.end, PlanPoint(x: half, z: -half)))
        #expect(Support.isClose(wall.length, 2))
    }

    @Test(arguments: [-135.0, -90, -30, 0, 60, 120, 180])
    func wallDirectionFollowsTheYawConvention(yawDegrees: Double) throws {
        let center = PlanPoint(x: 1.5, z: -2)
        let dto = CapturedSurfaceDTO(
            id: RoomTestIDs.id(100),
            category: .wall,
            dimensions: SIMD3<Float>(3, 2.4, 0),
            transform: Support.pose(center: center, y: 1.2, yawDegrees: yawDegrees)
        )

        let wall = try #require(map(surfaces: [dto]).walls.first)

        let axis = PlanGeometry.widthAxis(rotationRadians: yawDegrees * .pi / 180)
        #expect(Support.isClose(wall.start, center - axis * 1.5))
        #expect(Support.isClose(wall.end, center + axis * 1.5))
    }

    @Test func wallHeightIsKeptAndThicknessUsesMeasuredDepthOrTheDefault() {
        let start = PlanPoint(x: 0, z: 0)
        let end = PlanPoint(x: 3, z: 0)
        let surfaces = [
            Support.wall(RoomTestIDs.id(100), from: start, to: end, height: 2.7, depth: 0),
            Support.wall(RoomTestIDs.id(101), from: start, to: end, height: 2.7, depth: 0.005),
            Support.wall(RoomTestIDs.id(102), from: start, to: end, height: 2.7, depth: 0.2),
        ]

        let walls = map(surfaces: surfaces).walls

        #expect(walls.count == 3)
        guard walls.count == 3 else { return }
        #expect(walls.allSatisfy { Support.isClose($0.height, 2.7) })
        #expect(Support.isClose(walls[0].thickness, FloorPlanMapper.defaultWallThickness))
        #expect(Support.isClose(walls[1].thickness, FloorPlanMapper.defaultWallThickness))
        #expect(Support.isClose(walls[2].thickness, 0.2))
    }

    // MARK: - Floor level

    @Test func elevationsAreMeasuredFromTheLowestWallBottom() throws {
        // The AR origin was 1.2 m above the floor, so the floor is at world y = −1.2.
        let floorY = -1.2
        let window = Support.surface(
            .window, id: RoomTestIDs.id(130), from: PlanPoint(x: 1, z: 0), to: PlanPoint(x: 2.5, z: 0),
            bottom: floorY + 0.9, height: 1.2, parentID: northWall
        )
        let sofa = Support.object(
            RoomTestIDs.id(140), category: PlanObjectCategory.sofa, center: PlanPoint(x: 2, z: 2.5),
            bottom: floorY, width: 2, height: 0.8, depth: 0.9
        )
        let television = Support.object(
            RoomTestIDs.id(141), category: PlanObjectCategory.television, center: PlanPoint(x: 2, z: 0.3),
            bottom: floorY + 1.0, width: 1.2, height: 0.6, depth: 0.1
        )

        let plan = map(surfaces: studioWalls(floorY: floorY) + [window], objects: [sofa, television])

        let mappedWindow = try #require(plan.windows.first)
        #expect(Support.isClose(mappedWindow.sillHeight, 0.9))
        #expect(Support.isClose(mappedWindow.height, 1.2))
        #expect(plan.walls.allSatisfy { Support.isClose($0.height, 2.5) })
        #expect(plan.objects.count == 2)
        #expect(Support.isClose(plan.objects[0].elevation, 0))
        #expect(Support.isClose(plan.objects[1].elevation, 1.0))
    }

    @Test func floorLevelFallsBackToFloorSurfacesWithoutWalls() throws {
        let floor = Support.floor(RoomTestIDs.id(150), center: PlanPoint(x: 2, z: 1.5), y: -1.0, width: 4, length: 3)
        let shelf = Support.object(
            RoomTestIDs.id(140), category: PlanObjectCategory.storage, center: PlanPoint(x: 1, z: 1),
            bottom: -0.5, width: 1, height: 0.4, depth: 0.3
        )

        let object = try #require(map(surfaces: [floor], objects: [shelf]).objects.first)

        #expect(Support.isClose(object.elevation, 0.5))
    }

    @Test func floorLevelIsZeroWithoutWallsOrFloors() throws {
        let shelf = Support.object(
            RoomTestIDs.id(140), category: PlanObjectCategory.storage, center: PlanPoint(x: 1, z: 1),
            bottom: 0.3, width: 1, height: 0.4, depth: 0.3
        )

        let object = try #require(map(objects: [shelf]).objects.first)

        #expect(Support.isClose(object.elevation, 0.3))
    }

    @Test func elevationsJustBelowTheFloorClampToZero() throws {
        let passage = Support.surface(
            .opening, id: RoomTestIDs.id(130), from: PlanPoint(x: 1, z: 0), to: PlanPoint(x: 2, z: 0),
            bottom: -0.01, height: 2.0, parentID: northWall
        )
        let bin = Support.object(
            RoomTestIDs.id(140), category: PlanObjectCategory.storage, center: PlanPoint(x: 1, z: 1),
            bottom: -0.015, width: 0.4, height: 0.5, depth: 0.4
        )

        let plan = map(surfaces: studioWalls() + [passage], objects: [bin])

        let opening = try #require(plan.openings.first)
        let object = try #require(plan.objects.first)
        #expect(opening.sillHeight == 0)
        #expect(object.elevation == 0)
    }

    // MARK: - Doors

    @Test func doorWithParentIDIsAttachedAndSnappedOntoThatWall() throws {
        let door = Support.surface(
            .door(isOpen: false), id: RoomTestIDs.id(120), from: PlanPoint(x: 1.4, z: 3.05),
            to: PlanPoint(x: 0.5, z: 3.05), height: 2.0, parentID: southWall
        )

        let plan = map(surfaces: studioWalls() + [door])

        let mapped = try #require(plan.doors.first)
        #expect(mapped.id == RoomTestIDs.id(120))
        #expect(mapped.wallID == southWall)
        #expect(Support.isClose(mapped.start, PlanPoint(x: 1.4, z: 3)))
        #expect(Support.isClose(mapped.end, PlanPoint(x: 0.5, z: 3)))
        #expect(Support.isClose(mapped.width, 0.9))
        #expect(Support.isClose(mapped.height, 2.0))
        #expect(mapped.swing == nil)
        #expect(mapped.isOpen == false)
    }

    @Test func doorWithoutParentIsAttachedToTheNearestParallelWallAndSnapped() throws {
        // A short perpendicular wall stub is closer to the door's midpoint (0.55, 2.825)
        // than the south wall, but it is not parallel, so the south wall wins.
        let stub = Support.wall(RoomTestIDs.id(105), from: PlanPoint(x: 0.7, z: 2.0), to: PlanPoint(x: 0.7, z: 2.9))
        let door = Support.surface(
            .door(isOpen: false), id: RoomTestIDs.id(120), from: PlanPoint(x: 0.1, z: 2.8),
            to: PlanPoint(x: 1.0, z: 2.85), height: 2.0
        )

        let plan = map(surfaces: studioWalls() + [stub, door])

        let mapped = try #require(plan.doors.first)
        #expect(mapped.wallID == southWall)
        #expect(Support.isClose(mapped.start.z, 3))
        #expect(Support.isClose(mapped.end.z, 3))
        #expect(Support.isClose(mapped.start.x, 0.1, tolerance: 1e-3))
        #expect(Support.isClose(mapped.end.x, 1.0, tolerance: 1e-3))
    }

    @Test func doorWhoseParentIsNotAMappedWallFallsBackToTheNearestWall() throws {
        let door = Support.surface(
            .door(isOpen: true), id: RoomTestIDs.id(120), from: PlanPoint(x: 0.5, z: 3.1),
            to: PlanPoint(x: 1.4, z: 3.1), height: 2.0, parentID: RoomTestIDs.id(250)
        )

        let mapped = try #require(map(surfaces: studioWalls() + [door]).doors.first)

        #expect(mapped.wallID == southWall)
        #expect(Support.isClose(mapped.start, PlanPoint(x: 0.5, z: 3)))
    }

    @Test func doorFarFromAnyWallKeepsNoWallAndItsOwnSpan() throws {
        let middle = Support.surface(
            .door(isOpen: false), id: RoomTestIDs.id(120), from: PlanPoint(x: 1.5, z: 1.5),
            to: PlanPoint(x: 2.4, z: 1.5), height: 2.0
        )
        let justOutOfReach = Support.surface(
            .door(isOpen: false), id: RoomTestIDs.id(121), from: PlanPoint(x: 1.5, z: 2.6),
            to: PlanPoint(x: 2.4, z: 2.6), height: 2.0
        )

        let doors = map(surfaces: studioWalls() + [middle, justOutOfReach]).doors

        #expect(doors.count == 2)
        guard doors.count == 2 else { return }
        #expect(doors.allSatisfy { $0.wallID == nil })
        #expect(Support.isClose(doors[0].start, PlanPoint(x: 1.5, z: 1.5)))
        #expect(Support.isClose(doors[0].end, PlanPoint(x: 2.4, z: 1.5)))
        #expect(Support.isClose(doors[1].start, PlanPoint(x: 1.5, z: 2.6)))
    }

    @Test func doorOverhangingTheWallEndIsClampedToTheWall() throws {
        let door = Support.surface(
            .door(isOpen: false), id: RoomTestIDs.id(120), from: PlanPoint(x: -0.2, z: 3),
            to: PlanPoint(x: 0.7, z: 3), height: 2.0, parentID: southWall
        )

        let mapped = try #require(map(surfaces: studioWalls() + [door]).doors.first)

        #expect(Support.isClose(mapped.start, PlanPoint(x: 0, z: 3)))
        #expect(Support.isClose(mapped.end, PlanPoint(x: 0.7, z: 3)))
    }

    @Test func doorOpenStateIsMappedFromTheCategory() {
        let open = Support.surface(
            .door(isOpen: true), id: RoomTestIDs.id(120), from: PlanPoint(x: 0.5, z: 3),
            to: PlanPoint(x: 1.4, z: 3), height: 2.0, parentID: southWall
        )
        let closed = Support.surface(
            .door(isOpen: false), id: RoomTestIDs.id(121), from: PlanPoint(x: 4, z: 0.5),
            to: PlanPoint(x: 4, z: 1.4), height: 2.1, parentID: eastWall
        )

        let doors = map(surfaces: studioWalls() + [open, closed]).doors

        #expect(doors.map(\.id) == [RoomTestIDs.id(120), RoomTestIDs.id(121)])
        #expect(doors.map(\.isOpen) == [true, false])
        #expect(doors.map(\.wallID) == [southWall, eastWall])
        #expect(doors.allSatisfy { $0.swing == nil })
    }

    // MARK: - Windows and openings

    @Test func windowKeepsWidthHeightAndSill() throws {
        let window = Support.surface(
            .window, id: RoomTestIDs.id(130), from: PlanPoint(x: 1, z: 0), to: PlanPoint(x: 2.5, z: 0),
            bottom: 0.9, height: 1.2, parentID: northWall
        )

        let plan = map(surfaces: studioWalls() + [window])

        let mapped = try #require(plan.windows.first)
        #expect(plan.doors.isEmpty && plan.openings.isEmpty)
        #expect(mapped.id == RoomTestIDs.id(130))
        #expect(mapped.wallID == northWall)
        #expect(Support.isClose(mapped.width, 1.5))
        #expect(Support.isClose(mapped.height, 1.2))
        #expect(Support.isClose(mapped.sillHeight, 0.9))
        #expect(Support.isClose(mapped.start, PlanPoint(x: 1, z: 0)))
    }

    @Test func openingsAreAttachedAndKeepTheirSill() {
        let passage = Support.surface(
            .opening, id: RoomTestIDs.id(131), from: PlanPoint(x: 4.1, z: 0.5), to: PlanPoint(x: 4.1, z: 1.5),
            bottom: 0, height: 2.1
        )
        let hatch = Support.surface(
            .opening, id: RoomTestIDs.id(132), from: PlanPoint(x: 0, z: 1), to: PlanPoint(x: 0, z: 1.6),
            bottom: 1.0, height: 0.5
        )

        let openings = map(surfaces: studioWalls() + [passage, hatch]).openings

        #expect(openings.map(\.id) == [RoomTestIDs.id(131), RoomTestIDs.id(132)])
        #expect(openings.map(\.wallID) == [eastWall, westWall])
        #expect(openings.count == 2)
        guard openings.count == 2 else { return }
        #expect(Support.isClose(openings[0].sillHeight, 0))
        #expect(Support.isClose(openings[0].height, 2.1))
        #expect(Support.isClose(openings[0].width, 1.0))
        #expect(Support.isClose(openings[0].start.x, 4))
        #expect(Support.isClose(openings[1].sillHeight, 1.0))
    }

    // MARK: - Room outlines

    @Test func fourShuffledWallsWithMixedDirectionsFormTheRoomOutline() throws {
        let room = RoomTestIDs.id(1)
        let surfaces = [
            Support.wall(RoomTestIDs.id(103), from: PlanPoint(x: 0, z: 3), to: PlanPoint(x: 4, z: 3), roomID: room),
            Support.wall(RoomTestIDs.id(101), from: PlanPoint(x: 4, z: 0), to: PlanPoint(x: 0, z: 0), roomID: room),
            Support.wall(RoomTestIDs.id(104), from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 0, z: 3), roomID: room),
            Support.wall(RoomTestIDs.id(102), from: PlanPoint(x: 4, z: 3), to: PlanPoint(x: 4, z: 0), roomID: room),
        ]

        let plan = map(rooms: [CapturedRoomDTO(id: room)], surfaces: surfaces)

        let mapped = try #require(plan.rooms.first)
        #expect(plan.rooms.count == 1)
        #expect(mapped.id == room)
        #expect(mapped.name == "Room 1")
        #expect(Support.hasCorners(mapped.polygon, Support.rectangle(minX: 0, minZ: 0, maxX: 4, maxZ: 3)))
        #expect(Support.isClose(mapped.area, 12))
        #expect(plan.walls.allSatisfy { $0.roomID == room })
    }

    @Test func lShapedRoomWithSixWallsHasSixCorners() throws {
        let room = RoomTestIDs.id(1)
        let corners = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 2),
            PlanPoint(x: 2, z: 2), PlanPoint(x: 2, z: 3), PlanPoint(x: 0, z: 3),
        ]
        func wall(_ number: UInt8, _ from: Int, _ to: Int) -> CapturedSurfaceDTO {
            Support.wall(RoomTestIDs.id(number), from: corners[from], to: corners[to], roomID: room)
        }
        let surfaces = [wall(103, 2, 3), wall(105, 0, 5), wall(101, 1, 0), wall(104, 4, 3), wall(102, 1, 2), wall(106, 4, 5)]

        let mapped = try #require(map(rooms: [CapturedRoomDTO(id: room)], surfaces: surfaces).rooms.first)

        #expect(Support.hasCorners(mapped.polygon, corners))
        #expect(Support.isClose(mapped.area, 10))
    }

    @Test func cornersAreWallLineIntersectionsWhenEndpointsDoNotMeet() throws {
        // Every wall is 0.1 m short at both ends, as RoomPlan often reports them.
        let room = RoomTestIDs.id(1)
        let surfaces = [
            Support.wall(RoomTestIDs.id(101), from: PlanPoint(x: 0.1, z: 0), to: PlanPoint(x: 3.9, z: 0), roomID: room),
            Support.wall(RoomTestIDs.id(102), from: PlanPoint(x: 4, z: 0.1), to: PlanPoint(x: 4, z: 2.9), roomID: room),
            Support.wall(RoomTestIDs.id(103), from: PlanPoint(x: 3.9, z: 3), to: PlanPoint(x: 0.1, z: 3), roomID: room),
            Support.wall(RoomTestIDs.id(104), from: PlanPoint(x: 0, z: 2.9), to: PlanPoint(x: 0, z: 0.1), roomID: room),
        ]

        let mapped = try #require(map(rooms: [CapturedRoomDTO(id: room)], surfaces: surfaces).rooms.first)

        #expect(Support.hasCorners(mapped.polygon, Support.rectangle(minX: 0, minZ: 0, maxX: 4, maxZ: 3)))
        #expect(Support.isClose(mapped.area, 12))
    }

    @Test func wallsThatDoNotCloseFallBackToTheFloorRectangle() throws {
        let room = RoomTestIDs.id(1)
        let threeWalls = Array(studioWalls(roomID: room).prefix(3))
        let floor = Support.floor(RoomTestIDs.id(150), center: PlanPoint(x: 2, z: 1.5), width: 3.8, length: 2.8, roomID: room)

        let mapped = try #require(map(rooms: [CapturedRoomDTO(id: room)], surfaces: threeWalls + [floor]).rooms.first)

        #expect(Support.hasCorners(mapped.polygon, Support.rectangle(minX: 0.1, minZ: 0.1, maxX: 3.9, maxZ: 2.9)))
        #expect(Support.isClose(mapped.area, 3.8 * 2.8))
    }

    @Test func gapWiderThanTheJoinToleranceIsNotClosed() throws {
        let room = RoomTestIDs.id(1)
        var walls = Array(studioWalls(roomID: room).prefix(3))
        // West wall 0.4 m short at its northern end.
        walls.append(Support.wall(RoomTestIDs.id(104), from: PlanPoint(x: 0, z: 3), to: PlanPoint(x: 0, z: 0.4), roomID: room))
        let floor = Support.floor(RoomTestIDs.id(150), center: PlanPoint(x: 2, z: 1.5), width: 3.8, length: 2.8, roomID: room)

        let mapped = try #require(map(rooms: [CapturedRoomDTO(id: room)], surfaces: walls + [floor]).rooms.first)

        #expect(Support.isClose(mapped.area, 3.8 * 2.8))
    }

    @Test func floorPolygonCornersAreTransformedToThePlan() throws {
        // NOTE: assumes RoomPlan's polygonCorners are in the floor's local space.
        let room = RoomTestIDs.id(1)
        let threeWalls = Array(studioWalls(roomID: room).prefix(3))
        // L-shape (0,0) (4,0) (4,2) (2,2) (2,3) (0,3) around the centre (2, 1.5):
        // local a = x − 2, local b = 1.5 − z.
        let localCorners: [SIMD3<Float>] = [
            SIMD3(-2, 1.5, 0), SIMD3(2, 1.5, 0), SIMD3(2, -0.5, 0),
            SIMD3(0, -0.5, 0), SIMD3(0, -1.5, 0), SIMD3(-2, -1.5, 0),
        ]
        let floor = Support.floor(
            RoomTestIDs.id(150), center: PlanPoint(x: 2, z: 1.5), width: 4, length: 3,
            corners: localCorners, roomID: room
        )

        let mapped = try #require(map(rooms: [CapturedRoomDTO(id: room)], surfaces: threeWalls + [floor]).rooms.first)

        let expected = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 2),
            PlanPoint(x: 2, z: 2), PlanPoint(x: 2, z: 3), PlanPoint(x: 0, z: 3),
        ]
        #expect(Support.hasCorners(mapped.polygon, expected))
        #expect(Support.isClose(mapped.area, 10))
    }

    @Test func nonFinitePolygonCornersFallBackToTheFloorRectangle() throws {
        let room = RoomTestIDs.id(1)
        let floor = Support.floor(
            RoomTestIDs.id(150), center: PlanPoint(x: 2, z: 1.5), width: 4, length: 3,
            corners: [SIMD3<Float>(0, 0, 0), SIMD3<Float>(.nan, 1, 0), SIMD3<Float>(1, 1, 0)], roomID: room
        )

        let mapped = try #require(map(rooms: [CapturedRoomDTO(id: room)], surfaces: [floor]).rooms.first)

        #expect(Support.hasCorners(mapped.polygon, Support.rectangle(minX: 0, minZ: 0, maxX: 4, maxZ: 3)))
    }

    @Test func withoutClosedWallsOrFloorTheOutlineIsTheWallBoundingBox() throws {
        let room = RoomTestIDs.id(1)
        let twoWalls = Array(studioWalls(roomID: room).prefix(2))

        let mapped = try #require(map(rooms: [CapturedRoomDTO(id: room)], surfaces: twoWalls).rooms.first)

        #expect(Support.hasCorners(mapped.polygon, Support.rectangle(minX: 0, minZ: 0, maxX: 4, maxZ: 3)))
        #expect(Support.isClose(mapped.area, 12))
    }

    @Test func roomWithoutWallsOrFloorKeepsAnEmptyOutline() throws {
        let room = CapturedRoomDTO(id: RoomTestIDs.id(1), name: "Hall")

        let plan = map(rooms: [room])

        let mapped = try #require(plan.rooms.first)
        #expect(mapped.id == room.id)
        #expect(mapped.name == "Hall")
        #expect(mapped.polygon.isEmpty)
    }

    // MARK: - Multi-room structures

    @Test func twoRoomsSideBySideGetTheirOwnWallsOutlinesAndObjects() {
        let roomA = RoomTestIDs.id(1)
        let roomB = RoomTestIDs.id(2)
        let wallsA = Support.rectangleWalls(firstID: 101, minX: 0, minZ: 0, maxX: 4, maxZ: 3, roomID: roomA)
        let wallsB = Support.rectangleWalls(firstID: 105, minX: 4, minZ: 0, maxX: 7, maxZ: 3, roomID: roomB)
        let sofa = Support.object(
            RoomTestIDs.id(140), category: PlanObjectCategory.sofa, center: PlanPoint(x: 2, z: 2.5),
            width: 2, height: 0.8, depth: 0.9, roomID: roomA
        )
        let bed = Support.object(
            RoomTestIDs.id(141), category: PlanObjectCategory.bed, center: PlanPoint(x: 5.5, z: 1.5),
            width: 1.6, height: 0.5, depth: 2.0, roomID: roomB
        )

        let plan = map(
            rooms: [CapturedRoomDTO(id: roomA), CapturedRoomDTO(id: roomB)],
            surfaces: wallsA + wallsB,
            objects: [sofa, bed]
        )

        #expect(plan.rooms.map(\.id) == [roomA, roomB])
        #expect(plan.rooms.map(\.name) == ["Room 1", "Room 2"])
        #expect(plan.rooms.count == 2)
        guard plan.rooms.count == 2 else { return }
        #expect(Support.hasCorners(plan.rooms[0].polygon, Support.rectangle(minX: 0, minZ: 0, maxX: 4, maxZ: 3)))
        #expect(Support.hasCorners(plan.rooms[1].polygon, Support.rectangle(minX: 4, minZ: 0, maxX: 7, maxZ: 3)))
        #expect(Support.isClose(plan.rooms[0].area, 12))
        #expect(Support.isClose(plan.rooms[1].area, 9))
        let expectedWallRooms: [UUID?] = Array(repeating: roomA, count: 4) + Array(repeating: roomB, count: 4)
        #expect(plan.walls.map(\.roomID) == expectedWallRooms)
        #expect(plan.objects.map(\.roomID) == [roomA, roomB])
    }

    @Test func providedRoomNamesAreTrimmedAndKept() {
        let rooms = [
            CapturedRoomDTO(id: RoomTestIDs.id(1)),
            CapturedRoomDTO(id: RoomTestIDs.id(2), name: "  Kitchen \n"),
            CapturedRoomDTO(id: RoomTestIDs.id(3), name: "   "),
        ]

        let names = map(rooms: rooms).rooms.map(\.name)

        #expect(names == ["Room 1", "Kitchen", "Room 3"])
    }

    @Test func duplicateRoomIDsAreMappedOnce() {
        let rooms = [CapturedRoomDTO(id: RoomTestIDs.id(1), name: "A"), CapturedRoomDTO(id: RoomTestIDs.id(1), name: "B")]

        let mapped = map(rooms: rooms).rooms

        #expect(mapped.map(\.name) == ["A"])
    }

    @Test func objectWithoutAKnownRoomIsAssignedByContainment() {
        let roomA = RoomTestIDs.id(1)
        let roomB = RoomTestIDs.id(2)
        let walls = Support.rectangleWalls(firstID: 101, minX: 0, minZ: 0, maxX: 4, maxZ: 3, roomID: roomA)
            + Support.rectangleWalls(firstID: 105, minX: 4, minZ: 0, maxX: 7, maxZ: 3, roomID: roomB)
        func chair(_ number: UInt8, at center: PlanPoint, roomID: UUID?) -> CapturedObjectDTO {
            Support.object(
                RoomTestIDs.id(number), category: PlanObjectCategory.chair, center: center,
                width: 0.5, height: 0.9, depth: 0.5, roomID: roomID
            )
        }
        let objects = [
            chair(140, at: PlanPoint(x: 5.5, z: 1.5), roomID: nil),
            chair(141, at: PlanPoint(x: 1, z: 1), roomID: RoomTestIDs.id(250)),
            chair(142, at: PlanPoint(x: 10, z: 10), roomID: nil),
        ]

        let plan = map(rooms: [CapturedRoomDTO(id: roomA), CapturedRoomDTO(id: roomB)], surfaces: walls, objects: objects)

        #expect(plan.objects.map(\.roomID) == [roomB, roomA, nil])
    }

    @Test func wallsOfTheOnlyRoomFormItsOutlineEvenWithoutRoomIDs() throws {
        let room = RoomTestIDs.id(1)

        let plan = map(rooms: [CapturedRoomDTO(id: room)], surfaces: studioWalls(roomID: nil))

        let mapped = try #require(plan.rooms.first)
        #expect(Support.isClose(mapped.area, 12))
        #expect(plan.walls.allSatisfy { $0.roomID == nil })
    }

    @Test func structureWithoutRoomsKeepsWallsFeaturesAndObjects() {
        let unknownRoom = RoomTestIDs.id(250)
        let window = Support.surface(
            .window, id: RoomTestIDs.id(130), from: PlanPoint(x: 1, z: 0), to: PlanPoint(x: 2.5, z: 0),
            bottom: 0.9, height: 1.2, parentID: northWall
        )
        let sofa = Support.object(
            RoomTestIDs.id(140), category: PlanObjectCategory.sofa, center: PlanPoint(x: 2, z: 2.5),
            width: 2, height: 0.8, depth: 0.9, roomID: unknownRoom
        )

        let plan = map(surfaces: studioWalls(roomID: unknownRoom) + [window], objects: [sofa])

        #expect(plan.rooms.isEmpty)
        #expect(plan.walls.count == 4)
        #expect(plan.walls.allSatisfy { $0.roomID == nil })
        #expect(plan.windows.map(\.wallID) == [northWall])
        #expect(plan.objects.map(\.roomID) == [nil])
    }

    // MARK: - Objects

    @Test func objectKeepsSizeYawAndElevation() throws {
        let sofa = Support.object(
            RoomTestIDs.id(140), category: PlanObjectCategory.sofa, center: PlanPoint(x: 2, z: 2.5),
            width: 2, height: 0.8, depth: 0.9, yawDegrees: 30
        )
        let television = Support.object(
            RoomTestIDs.id(141), category: PlanObjectCategory.television, center: PlanPoint(x: 3.9, z: 1.5),
            bottom: 1.0, width: 1.2, height: 0.6, depth: 0.1, yawDegrees: -90
        )

        let objects = map(objects: [sofa, television]).objects

        #expect(objects.count == 2)
        let mappedSofa = try #require(objects.first)
        #expect(mappedSofa.id == RoomTestIDs.id(140))
        #expect(mappedSofa.category == PlanObjectCategory.sofa)
        #expect(Support.isClose(mappedSofa.center, PlanPoint(x: 2, z: 2.5)))
        #expect(Support.isClose(mappedSofa.width, 2))
        #expect(Support.isClose(mappedSofa.depth, 0.9))
        #expect(Support.isClose(mappedSofa.height, 0.8))
        #expect(Support.isClose(mappedSofa.elevation, 0))
        #expect(Support.isClose(mappedSofa.rotationDegrees, 30, tolerance: 1e-3))
        let mappedTV = try #require(objects.last)
        #expect(Support.isClose(mappedTV.elevation, 1.0))
        #expect(Support.isClose(mappedTV.rotationDegrees, -90, tolerance: 1e-3))
    }

    @Test func objectFootprintFollowsTheTransformAxes() throws {
        let yaw = 120.0
        let dto = Support.object(
            RoomTestIDs.id(140), category: PlanObjectCategory.bed, center: PlanPoint(x: 1, z: 1),
            width: 2, height: 0.5, depth: 1, yawDegrees: yaw
        )

        let object = try #require(map(objects: [dto]).objects.first)

        let xAxis = dto.transform.columns.0
        let zAxis = dto.transform.columns.2
        let widthAxis = PlanPoint(x: Double(xAxis.x), z: Double(xAxis.z))
        let depthAxis = PlanPoint(x: Double(zAxis.x), z: Double(zAxis.z))
        let center = PlanPoint(x: 1, z: 1)
        // footprint[2] is the (+w, +d) corner.
        #expect(object.footprint.count == 4)
        #expect(Support.isClose(object.footprint[2], center + widthAxis * 1 + depthAxis * 0.5, tolerance: 1e-3))
    }

    @Test func objectCategoriesAreKeptOrDefaultToUnknown() {
        let categories = [PlanObjectCategory.sofa, "piano", "", "  "]
        let objects = categories.enumerated().map { offset, category in
            Support.object(
                RoomTestIDs.id(140 + UInt8(offset)), category: category, center: PlanPoint(x: 1, z: 1),
                width: 1, height: 1, depth: 1
            )
        }

        let mapped = map(objects: objects).objects.map(\.category)

        #expect(mapped == [PlanObjectCategory.sofa, "piano", PlanObjectCategory.unknown, PlanObjectCategory.unknown])
    }

    // MARK: - Validation

    @Test func unusableSurfacesAndObjectsAreSkipped() {
        var nanTransform = CapturedPose.matrix(position: SIMD3<Float>(1, 1.25, 0))
        nanTransform.columns.3.x = .nan
        var infiniteRotation = CapturedPose.matrix(position: SIMD3<Float>(1, 1.25, 0))
        infiniteRotation.columns.0.z = .infinity
        let surfaces: [CapturedSurfaceDTO] = [
            CapturedSurfaceDTO(id: RoomTestIDs.id(200), category: .wall, dimensions: SIMD3(2, 2.5, 0), transform: nanTransform),
            CapturedSurfaceDTO(id: RoomTestIDs.id(201), category: .wall, dimensions: SIMD3(2, 2.5, 0), transform: infiniteRotation),
            CapturedSurfaceDTO(
                id: RoomTestIDs.id(202), category: .wall, dimensions: SIMD3(0, 2.5, 0),
                transform: CapturedPose.matrix(position: SIMD3(1, 1.25, 0))
            ),
            CapturedSurfaceDTO(
                id: RoomTestIDs.id(203), category: .wall, dimensions: SIMD3(0.0005, 2.5, 0),
                transform: CapturedPose.matrix(position: SIMD3(1, 1.25, 0))
            ),
            CapturedSurfaceDTO(
                id: RoomTestIDs.id(204), category: .door(isOpen: false), dimensions: SIMD3<Float>(0.9, .infinity, 0),
                transform: CapturedPose.matrix(position: SIMD3(1, 1, 0))
            ),
            CapturedSurfaceDTO(
                id: RoomTestIDs.id(205), category: .window, dimensions: SIMD3(1, -1, 0),
                transform: CapturedPose.matrix(position: SIMD3(1, 1, 0))
            ),
            Support.wall(RoomTestIDs.id(101), from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0)),
        ]
        let objects: [CapturedObjectDTO] = [
            CapturedObjectDTO(
                id: RoomTestIDs.id(210), category: "sofa", dimensions: SIMD3<Float>(.nan, 1, 1),
                transform: CapturedPose.matrix(position: SIMD3(1, 0.5, 1))
            ),
            CapturedObjectDTO(
                id: RoomTestIDs.id(211), category: "sofa", dimensions: SIMD3(0, 1, 1),
                transform: CapturedPose.matrix(position: SIMD3(1, 0.5, 1))
            ),
            CapturedObjectDTO(id: RoomTestIDs.id(212), category: "sofa", dimensions: SIMD3(1, 1, 1), transform: nanTransform),
            Support.object(RoomTestIDs.id(140), category: "sofa", center: PlanPoint(x: 1, z: 1), width: 2, height: 0.8, depth: 0.9),
        ]

        let plan = map(surfaces: surfaces, objects: objects)

        #expect(plan.walls.map(\.id) == [RoomTestIDs.id(101)])
        #expect(plan.doors.isEmpty)
        #expect(plan.windows.isEmpty)
        #expect(plan.objects.map(\.id) == [RoomTestIDs.id(140)])
    }

    @Test func nearVerticalWallIsSkipped() {
        // Local X points straight up: no direction in the plan.
        let transform = simd_float4x4(columns: (
            SIMD4<Float>(0, 1, 0, 0),
            SIMD4<Float>(-1, 0, 0, 0),
            SIMD4<Float>(0, 0, 1, 0),
            SIMD4<Float>(1, 1, 1, 1)
        ))
        let wall = CapturedSurfaceDTO(id: RoomTestIDs.id(100), category: .wall, dimensions: SIMD3(2, 2.5, 0), transform: transform)

        #expect(map(surfaces: [wall]).walls.isEmpty)
    }

    @Test func emptyOrEntirelyUnusableStructureGivesTheEmptyPlan() {
        var nanTransform = CapturedPose.matrix(position: SIMD3<Float>(1, 1.25, 0))
        nanTransform.columns.3.y = .nan
        let broken = CapturedSurfaceDTO(id: RoomTestIDs.id(200), category: .wall, dimensions: SIMD3(2, 2.5, 0), transform: nanTransform)

        #expect(FloorPlanMapper.makeFloorPlan(from: CapturedStructureDTO()) == .empty)
        #expect(map(surfaces: [broken]) == .empty)
        #expect(map(surfaces: [broken]).isEmpty)
    }

    // MARK: - Whole-plan properties

    private func studioStructure() -> CapturedStructureDTO {
        let room = RoomTestIDs.id(1)
        let features: [CapturedSurfaceDTO] = [
            Support.surface(
                .door(isOpen: false), id: RoomTestIDs.id(120), from: PlanPoint(x: 1.4, z: 3.02),
                to: PlanPoint(x: 0.5, z: 3.02), height: 2.0
            ),
            Support.surface(
                .window, id: RoomTestIDs.id(130), from: PlanPoint(x: 1, z: -0.03), to: PlanPoint(x: 2.5, z: -0.03),
                bottom: 0.9, height: 1.2, parentID: northWall
            ),
            Support.surface(
                .opening, id: RoomTestIDs.id(131), from: PlanPoint(x: 4, z: 0.5), to: PlanPoint(x: 4, z: 1.5),
                height: 2.1, parentID: eastWall
            ),
        ]
        let surfaces = studioWalls(roomID: room) + features
        let objects = [
            Support.object(
                RoomTestIDs.id(140), category: PlanObjectCategory.sofa, center: PlanPoint(x: 2, z: 2.5),
                width: 2, height: 0.8, depth: 0.9
            ),
        ]
        return CapturedStructureDTO(rooms: [CapturedRoomDTO(id: room, name: "Studio")], surfaces: surfaces, objects: objects)
    }

    @Test func mappingIsDeterministicAndKeepsDTOIDsInInputOrder() {
        let structure = studioStructure()

        let first = FloorPlanMapper.makeFloorPlan(from: structure)
        let second = FloorPlanMapper.makeFloorPlan(from: structure)

        #expect(first == second)
        #expect(first.schemaVersion == FloorPlan.currentSchemaVersion)
        #expect(first.rooms.map(\.id) == [RoomTestIDs.id(1)])
        #expect(first.walls.map(\.id) == [northWall, eastWall, southWall, westWall])
        #expect(first.doors.map(\.id) == [RoomTestIDs.id(120)])
        #expect(first.windows.map(\.id) == [RoomTestIDs.id(130)])
        #expect(first.openings.map(\.id) == [RoomTestIDs.id(131)])
        #expect(first.objects.map(\.id) == [RoomTestIDs.id(140)])
        #expect(first.objects.map(\.roomID) == [RoomTestIDs.id(1)])
    }

    @Test func everyAttachedFeatureLiesOnAnExistingWall() throws {
        let plan = FloorPlanMapper.makeFloorPlan(from: studioStructure())

        #expect(plan.wallFeatures.count == 3)
        for feature in plan.wallFeatures {
            let wallID = try #require(feature.wallID)
            let wall = try #require(plan.wall(id: wallID))
            #expect(Support.distance(of: feature.start, toWall: wall) < 1e-6)
            #expect(Support.distance(of: feature.end, toWall: wall) < 1e-6)
            #expect(feature.length > 0)
        }
        let room = try #require(plan.rooms.first)
        #expect(room.name == "Studio")
        #expect(Support.isClose(room.area, 12))
        #expect(plan.objects.allSatisfy { PlanGeometry.contains($0.center, in: room.polygon) })
    }

    @Test func mappedPlanSurvivesACodecRoundTrip() throws {
        let plan = FloorPlanMapper.makeFloorPlan(from: studioStructure())

        let decoded = try FloorPlanCodec.decode(FloorPlanCodec.encode(plan))

        #expect(decoded == plan)
    }
}

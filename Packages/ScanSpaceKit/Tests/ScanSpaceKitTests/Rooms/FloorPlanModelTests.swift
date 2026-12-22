import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("FloorPlan model")
struct FloorPlanModelTests {
    private func planIsClose(_ a: PlanPoint, _ b: PlanPoint) -> Bool {
        abs(a.x - b.x) < 1e-9 && abs(a.z - b.z) < 1e-9
    }

    private func planObject(rotationDegrees: Double) -> FloorPlan.ExistingObject {
        FloorPlan.ExistingObject(
            category: PlanObjectCategory.table,
            center: PlanPoint(x: 2, z: 2),
            width: 2,
            depth: 1,
            height: 0.75,
            rotationDegrees: rotationDegrees
        )
    }

    // MARK: Footprint

    @Test("footprint of an unrotated object")
    func footprintAtZero() {
        let corners = planObject(rotationDegrees: 0).footprint
        let expected = [
            PlanPoint(x: 1, z: 1.5), PlanPoint(x: 3, z: 1.5), PlanPoint(x: 3, z: 2.5), PlanPoint(x: 1, z: 2.5),
        ]

        #expect(corners.count == 4)
        #expect(zip(corners, expected).allSatisfy { planIsClose($0, $1) })
    }

    @Test("footprint of an object rotated by 90 degrees")
    func footprintAtNinety() {
        let corners = planObject(rotationDegrees: 90).footprint
        let expected = [
            PlanPoint(x: 1.5, z: 3), PlanPoint(x: 1.5, z: 1), PlanPoint(x: 2.5, z: 1), PlanPoint(x: 2.5, z: 3),
        ]

        #expect(corners.count == 4)
        #expect(zip(corners, expected).allSatisfy { planIsClose($0, $1) })
    }

    // MARK: Wall features

    @Test("wallFeatures lists doors, windows, then openings, doors with sill 0")
    func wallFeaturesOrder() throws {
        var plan = FloorPlan.roomTestStudio()
        plan.openings = [
            FloorPlan.Opening(
                id: RoomTestIDs.id(50), wallID: RoomTestIDs.eastWall,
                start: PlanPoint(x: 4, z: 1), end: PlanPoint(x: 4, z: 2), height: 2.1
            ),
        ]

        let features = plan.wallFeatures

        #expect(features.map(\.kind) == [.door, .window, .opening])
        #expect(features.map(\.id) == [RoomTestIDs.door, RoomTestIDs.window, RoomTestIDs.id(50)])
        #expect(features[0].sillHeight == 0)
        #expect(features[1].sillHeight == 0.9)
        #expect(features[2].sillHeight == 0)
        #expect(features[0].wallID == RoomTestIDs.southWall)
    }

    // MARK: Plan-wide properties

    @Test("bounds cover the studio")
    func studioBounds() {
        #expect(FloorPlan.roomTestStudio().bounds == PlanBounds(minX: 0, minZ: 0, maxX: 4, maxZ: 3))
    }

    @Test("bounds grow to include an object outside the walls")
    func boundsIncludeObjects() throws {
        var plan = FloorPlan.roomTestStudio()
        plan.objects.append(FloorPlan.ExistingObject(
            category: PlanObjectCategory.chair, center: PlanPoint(x: 10, z: -2), width: 1, depth: 1, height: 1
        ))

        let bounds = try #require(plan.bounds)

        #expect(bounds.maxX == 10.5)
        #expect(bounds.minZ == -2.5)
    }

    @Test("an empty plan has no bounds")
    func emptyBounds() {
        #expect(FloorPlan.empty.bounds == nil)
    }

    @Test("isEmpty and elementCount")
    func emptinessAndCount() {
        #expect(FloorPlan.empty.isEmpty)
        #expect(FloorPlan.empty.elementCount == 0)
        #expect(!FloorPlan.roomTestStudio().isEmpty)
        #expect(FloorPlan.roomTestStudio().elementCount == 8)
        #expect(FloorPlan.empty.schemaVersion == FloorPlan.currentSchemaVersion)
    }

    @Test("room and wall lookups by id")
    func lookups() {
        let plan = FloorPlan.roomTestStudio()

        #expect(plan.room(id: RoomTestIDs.room)?.name == "Studio")
        #expect(plan.wall(id: RoomTestIDs.westWall) != nil)
        #expect(plan.room(id: RoomTestIDs.id(99)) == nil)
        #expect(plan.wall(id: RoomTestIDs.id(99)) == nil)
    }

    @Test("room area of the studio")
    func studioRoomArea() throws {
        let room = try #require(FloorPlan.roomTestStudio().rooms.first)

        #expect(abs(room.area - 12) < 1e-9)
    }

    @Test("span length and midpoint")
    func spanLengthAndMidpoint() {
        let wall = FloorPlan.Wall(start: .zero, end: PlanPoint(x: 3, z: 4), thickness: 0.1, height: 2.5)

        #expect(abs(wall.length - 5) < 1e-9)
        #expect(wall.midpoint == PlanPoint(x: 1.5, z: 2))
    }

    @Test("door width is its span length")
    func doorWidth() {
        let door = FloorPlan.roomTestStudio().doors[0]

        #expect(abs(door.width - 0.9) < 1e-9)
    }

    // MARK: Categories

    @Test("every known category has a display name", arguments: PlanObjectCategory.all)
    func displayNameForKnownCategory(category: String) {
        #expect(!PlanObjectCategory.displayName(for: category).isEmpty)
    }

    @Test("unknown categories are shown as stored")
    func displayNameForUnknownCategory() {
        #expect(PlanObjectCategory.displayName(for: "gizmo") == "gizmo")
        #expect(PlanObjectCategory.displayName(for: PlanObjectCategory.unknown) == "Object")
    }

    // MARK: Capture summary

    @Test("summary text uses plurals and omits zero counts")
    func summaryPlurals() {
        let summary = RoomCaptureSummary(wallCount: 4, doorCount: 1, windowCount: 2, openingCount: 0, objectCount: 3)

        #expect(summary.text == "4 walls, 1 door, 2 windows, 3 objects")
    }

    @Test("summary text uses singulars")
    func summarySingulars() {
        let summary = RoomCaptureSummary(wallCount: 1, doorCount: 0, windowCount: 1, openingCount: 1, objectCount: 1)

        #expect(summary.text == "1 wall, 1 window, 1 opening, 1 object")
    }

    @Test("summary text always names walls, even zero")
    func summaryZeroWalls() {
        let summary = RoomCaptureSummary(wallCount: 0, doorCount: 0, windowCount: 0, openingCount: 2, objectCount: 0)

        #expect(summary.text == "0 walls, 2 openings")
    }

    @Test("capture errors have user-facing descriptions")
    func captureErrorDescriptions() {
        #expect(RoomCaptureError.noRooms.errorDescription == "No room has been scanned yet.")
        #expect(RoomCaptureError.failed("Boom").errorDescription == "Room scanning failed: Boom")
        #expect(RoomCaptureError.notSupported.errorDescription == UnsupportedCaptureMessage.body(for: .room))
    }
}

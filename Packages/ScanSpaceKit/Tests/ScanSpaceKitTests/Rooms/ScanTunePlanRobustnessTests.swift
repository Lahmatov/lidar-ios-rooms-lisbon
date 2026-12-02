import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Floor plan clean-up: settings, degenerate input, idempotence and properties")
struct ScanTunePlanRobustnessTests {
    private func skewedRectangle() -> FloorPlan {
        let corners = scanTunePlanRectangleCorners(width: 3, depth: 2.5)
        return FloorPlan(
            rooms: [FloorPlan.Room(id: scanTunePlanRoomID, name: "Room", polygon: corners)],
            walls: scanTunePlanPolygonWalls(corners: corners, degrees: [1.0, -1.2, 1.5, -1.0])
        )
    }

    /// Plans that each exercise one step of the clean-up.
    private func fixtures() throws -> [FloorPlan] {
        let studio = scanTunePlanPolygonWalls(corners: scanTunePlanRectangleCorners(width: 4, depth: 3))
        var gap = studio
        gap[0].end = PlanPoint(x: 3.97, z: 0)
        let tJunction = studio + [scanTunePlanWall(20, PlanPoint(x: 2, z: 3), PlanPoint(x: 2, z: 0.03))]
        let collinear = [
            scanTunePlanWall(10, PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0)),
            scanTunePlanWall(15, PlanPoint(x: 2.02, z: 0.01), PlanPoint(x: 4, z: 0.01)),
        ] + Array(studio.dropFirst()) // walls 11, 12, 13
        return [
            skewedRectangle(),
            FloorPlan(walls: gap),
            FloorPlan(walls: tJunction),
            FloorPlan(walls: collinear),
            scanTunePlanJitteredRectangle(seed: 7),
            try SampleFloorPlan.apartment(),
        ]
    }

    // MARK: - Settings

    @Test("disabled settings return the plan unchanged")
    func disabledSettingsChangeNothing() {
        let plan = skewedRectangle()

        let result = scanTunePlanProcess(plan, settings: .disabled)

        #expect(result.plan == plan)
        #expect(result.report == .unchanged)
        #expect(!result.report.changedAnything)
    }

    @Test("the processor keeps normalised settings")
    func settingsAreNormalized() {
        let processor = FloorPlanPostProcessor(settings: FloorPlanCleanupSettings(
            angleToleranceDegrees: .nan, cornerGapMeters: 5, collinearOffsetMeters: -1, maximumShiftMeters: .infinity
        ))

        #expect(processor.settings.angleToleranceDegrees == FloorPlanCleanupSettings.default.angleToleranceDegrees)
        #expect(processor.settings.cornerGapMeters == FloorPlanCleanupSettings.distanceRangeMeters.upperBound)
        #expect(processor.settings.collinearOffsetMeters == 0)
        #expect(processor.settings.maximumShiftMeters == FloorPlanCleanupSettings.default.maximumShiftMeters)
    }

    @Test(
        "every combination of settings respects the shift cap and is idempotent",
        arguments: [0.0, 0.5, 1, 3, 5, 10], [0.0, 0.01, 0.05, 0.2]
    )
    func settingsSweep(tolerance: Double, limit: Double) {
        let plan = skewedRectangle()
        for gap in [0.0, 0.05, 0.2] {
            let settings = FloorPlanCleanupSettings(
                angleToleranceDegrees: tolerance, cornerGapMeters: gap, maximumShiftMeters: limit
            )

            let result = scanTunePlanProcess(plan, settings: settings)
            let again = scanTunePlanProcess(result.plan, settings: settings)

            #expect(result.report.largestShiftMeters <= limit + scanTunePlanTolerance)
            #expect(scanTunePlanLargestWallShift(from: plan, to: result.plan) <= limit + scanTunePlanTolerance)
            #expect(again.plan == result.plan)
            #expect(again.report == .unchanged)
            if tolerance == 0 { #expect(result.report.straightenedWallCount == 0) }
            if gap == 0 { #expect(result.report.closedGapCount == 0) }
            if limit == 0 { #expect(result.plan == plan) }
        }
    }

    // MARK: - Degenerate input

    @Test("an empty plan and a plan without walls come back unchanged")
    func planWithoutWalls() {
        let roomOnly = FloorPlan(
            rooms: [FloorPlan.Room(id: scanTunePlanRoomID, name: "Room", polygon: scanTunePlanRectangleCorners(width: 2, depth: 2))],
            objects: [FloorPlan.ExistingObject(category: "sofa", center: PlanPoint(x: 1, z: 1), width: 1, depth: 1, height: 1)]
        )

        #expect(scanTunePlanProcess(.empty) == FloorPlanCleanupResult(plan: .empty, report: .unchanged))
        #expect(scanTunePlanProcess(roomOnly) == FloorPlanCleanupResult(plan: roomOnly, report: .unchanged))
    }

    @Test("a single slightly skewed wall is already straight on its own main direction")
    func singleWall() {
        let plan = FloorPlan(walls: [scanTunePlanRotatedWall(10, PlanPoint(x: 0, z: 0), PlanPoint(x: 3, z: 0), degrees: 2)])

        let result = scanTunePlanProcess(plan)

        #expect(result.plan == plan)
        #expect(result.report == .unchanged)
    }

    @Test("zero-length and non-finite walls alone come back unchanged")
    func onlyDegenerateWalls() {
        let plan = FloorPlan(walls: [
            scanTunePlanWall(10, PlanPoint(x: 1, z: 1), PlanPoint(x: 1, z: 1)),
            scanTunePlanWall(11, PlanPoint(x: .nan, z: 0), PlanPoint(x: 1, z: 0)),
            scanTunePlanWall(12, PlanPoint(x: 0, z: 0), PlanPoint(x: .infinity, z: 0)),
            scanTunePlanWall(13, PlanPoint(x: 0, z: 0), PlanPoint(x: 0.0005, z: 0)),
        ])

        let result = scanTunePlanProcess(plan)

        #expect(result.report == .unchanged)
        #expect(result.plan.walls.count == plan.walls.count)
        #expect(result.plan.walls.map(\.id) == plan.walls.map(\.id))
    }

    @Test("degenerate walls among good ones pass through untouched, in place")
    func degenerateWallsAmongGoodOnes() throws {
        var plan = skewedRectangle()
        let point = scanTunePlanWall(30, PlanPoint(x: 1, z: 1), PlanPoint(x: 1, z: 1))
        let broken = scanTunePlanWall(31, PlanPoint(x: .nan, z: 1), PlanPoint(x: 2, z: 1))
        plan.walls.insert(point, at: 1)
        plan.walls.append(broken)
        let brokenDoor = FloorPlan.Door(
            id: RoomTestIDs.id(100), wallID: broken.id, start: PlanPoint(x: .nan, z: 0), end: PlanPoint(x: 1, z: 0), height: 2
        )
        plan.doors = [brokenDoor]

        let result = scanTunePlanProcess(plan)

        #expect(result.report.straightenedWallCount == 4)
        #expect(result.plan.walls.map(\.id) == plan.walls.map(\.id))
        #expect(result.plan.walls[1] == point)
        let last = try #require(result.plan.walls.last)
        #expect(last.id == broken.id && last.start.x.isNaN && last.end == broken.end)
        #expect(result.plan.doors.count == 1)
        #expect(result.report.largestShiftMeters.isFinite)
    }

    @Test("non-finite room corners and feature ends never trap")
    func nonFiniteElements() {
        var plan = skewedRectangle()
        plan.rooms[0].polygon[0] = PlanPoint(x: .nan, z: .infinity)
        plan.windows = [FloorPlan.Window(
            wallID: plan.walls[0].id, start: PlanPoint(x: .infinity, z: 0), end: PlanPoint(x: 1, z: 0),
            height: 1, sillHeight: 1
        )]

        let result = scanTunePlanProcess(plan)

        #expect(result.plan.rooms[0].polygon[0].x.isNaN)
        #expect(result.plan.windows.first?.start.x == .infinity)
        #expect(result.report.straightenedWallCount == 4)
    }

    // MARK: - Identity, determinism, idempotence

    @Test("ids, element order and schema version are kept")
    func identityIsPreserved() {
        var plan = scanTunePlanJitteredRectangle(seed: 3)
        plan.schemaVersion = 1

        let result = scanTunePlanProcess(plan)

        #expect(result.plan.schemaVersion == plan.schemaVersion)
        #expect(result.plan.walls.map(\.id) == plan.walls.map(\.id))
        #expect(result.plan.rooms.map(\.id) == plan.rooms.map(\.id))
        #expect(result.plan.doors.map(\.id) == plan.doors.map(\.id))
        #expect(result.plan.walls.map(\.roomID) == plan.walls.map(\.roomID))
    }

    @Test("the same plan always gives the same result")
    func deterministic() throws {
        for plan in try fixtures() {
            #expect(scanTunePlanProcess(plan) == scanTunePlanProcess(plan))
        }
    }

    @Test("running the clean-up on its own output changes nothing")
    func idempotent() throws {
        for plan in try fixtures() {
            let first = scanTunePlanProcess(plan)

            let second = scanTunePlanProcess(first.plan)

            #expect(second.plan == first.plan)
            #expect(second.report == .unchanged)
        }
    }

    @Test("the sample apartment comes back unchanged")
    func sampleApartmentIsUnchanged() throws {
        let plan = try SampleFloorPlan.apartment()

        let result = scanTunePlanProcess(plan)

        #expect(result.plan == plan)
        #expect(result.report == .unchanged)
    }

    // MARK: - Property: jittered rectangles

    @Test("a randomly jittered rectangle comes back as an exact rectangle without new validator issues")
    func jitteredRectanglesBecomeRectangles() throws {
        for seed in UInt64(1)...40 {
            let plan = scanTunePlanJitteredRectangle(seed: seed)

            let result = scanTunePlanProcess(plan)

            #expect(result.plan.walls.count == 4, "seed \(seed)")
            #expect(scanTunePlanAreRightAngled(result.plan.walls), "seed \(seed)")
            #expect(scanTunePlanIsClosedLoop(result.plan.walls), "seed \(seed)")
            #expect(result.report.largestShiftMeters <= 0.05 + scanTunePlanTolerance, "seed \(seed)")
            let before = try #require(plan.rooms.first)
            let after = try #require(result.plan.rooms.first)
            #expect(scanTunePlanRelativeAreaChange(before.polygon, after.polygon) < 0.01, "seed \(seed)")
            let door = try #require(result.plan.doors.first)
            let wall = try #require(result.plan.walls.first)
            #expect(scanTunePlanLiesOnWall(door, wall), "seed \(seed)")
            let issuesBefore = FloorPlanValidator.issues(in: plan)
            #expect(FloorPlanValidator.issues(in: result.plan).allSatisfy { issuesBefore.contains($0) }, "seed \(seed)")
            #expect(scanTunePlanProcess(result.plan).plan == result.plan, "seed \(seed)")
        }
    }
}

import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Floor plan clean-up: main direction and straightening")
struct ScanTunePlanStraightenTests {
    // MARK: - Main direction

    @Test(
        "the main direction is the room's direction modulo 90°",
        arguments: [0.0, 10, 30, 44, -20, 60, 135]
    )
    func mainDirectionOfARotatedRectangle(degrees: Double) throws {
        let corners = scanTunePlanRectangleCorners(width: 4, depth: 3).map {
            scanTunePlanRotated($0, about: .zero, degrees: degrees)
        }
        let walls = scanTunePlanPolygonWalls(corners: corners).map { FloorPlanTrackedWall(wall: $0) }

        let main = try #require(FloorPlanWallStraightener.mainDirectionRadians(of: walls, settings: .default))

        let expected: Double = (degrees * .pi / 180).remainder(dividingBy: .pi / 2)
        #expect(abs((main - expected).remainder(dividingBy: .pi / 2)) < 1e-9)
    }

    @Test("walls 3.5° off do not pull the main direction away from the others")
    func mainDirectionIgnoresAnOutlier() throws {
        var walls = scanTunePlanPolygonWalls(corners: scanTunePlanRectangleCorners(width: 4, depth: 3))
        walls[0] = scanTunePlanRotatedWall(10, walls[0].start, walls[0].end, degrees: 3.5)

        let main = try #require(
            FloorPlanWallStraightener.mainDirectionRadians(of: walls.map { FloorPlanTrackedWall(wall: $0) }, settings: .default)
        )

        #expect(abs(main) < 1e-9)
    }

    @Test("no main direction without usable walls")
    func noMainDirectionWithoutWalls() {
        let degenerate = scanTunePlanWall(10, PlanPoint(x: 1, z: 1), PlanPoint(x: 1, z: 1))

        #expect(FloorPlanWallStraightener.mainDirectionRadians(of: [], settings: .default) == nil)
        #expect(
            FloorPlanWallStraightener.mainDirectionRadians(of: [FloorPlanTrackedWall(wall: degenerate)], settings: .default) == nil
        )
    }

    // MARK: - Straightening

    @Test(
        "a rectangle whose walls are 1–2.9° off becomes exactly right-angled, moving no end more than 5 cm",
        arguments: [
            [1.0, 2.9, 2.0, 1.5],
            [-1.0, -2.9, -2.0, -1.5],
            [1.0, -1.2, 1.5, -1.0],
            [2.9, 2.9, 1.0, 1.0],
        ]
    )
    func jitteredRectangleIsStraightened(degrees: [Double]) {
        let plan = FloorPlan(walls: scanTunePlanPolygonWalls(
            corners: scanTunePlanRectangleCorners(width: 3, depth: 2.5),
            degrees: degrees
        ))

        let result = scanTunePlanProcess(plan)

        #expect(result.report.straightenedWallCount == 4)
        #expect(result.plan.walls.count == 4)
        #expect(scanTunePlanAreRightAngled(result.plan.walls))
        #expect(scanTunePlanLargestWallShift(from: plan, to: result.plan) <= 0.05 + scanTunePlanTolerance)
        #expect(result.report.largestShiftMeters <= 0.05 + scanTunePlanTolerance)
        #expect(result.report.largestShiftMeters > 0)
        #expect(result.plan.walls.map(\.id) == plan.walls.map(\.id))
    }

    @Test("an axis-aligned rectangle with one wall 2° off ends up exactly axis-aligned to the main direction")
    func straightenedWallsShareTheMainDirection() throws {
        var walls = scanTunePlanPolygonWalls(corners: scanTunePlanRectangleCorners(width: 3, depth: 2.5))
        walls[2] = scanTunePlanRotatedWall(12, walls[2].start, walls[2].end, degrees: 2)
        let plan = FloorPlan(walls: walls)

        let result = scanTunePlanProcess(plan)

        let main = try #require(FloorPlanWallStraightener.mainDirectionRadians(
            of: result.plan.walls.map { FloorPlanTrackedWall(wall: $0) },
            settings: .default
        ))
        for wall in result.plan.walls {
            let angle = atan2(wall.end.z - wall.start.z, wall.end.x - wall.start.x)
            #expect(abs((angle - main).remainder(dividingBy: .pi / 2)) < 1e-9)
        }
        #expect(result.report.straightenedWallCount >= 1)
    }

    @Test("a wall 3.5° off is not straightened")
    func wallOutsideTheToleranceKeepsItsDirection() throws {
        var walls = scanTunePlanPolygonWalls(corners: scanTunePlanRectangleCorners(width: 4, depth: 3))
        walls[0] = scanTunePlanRotatedWall(10, walls[0].start, walls[0].end, degrees: 3.5)
        let plan = FloorPlan(walls: walls)

        let result = scanTunePlanProcess(plan)

        let skewed = try #require(result.plan.wall(id: walls[0].id))
        #expect(result.report.straightenedWallCount == 0)
        #expect(abs(scanTunePlanCross(scanTunePlanDirection(skewed), scanTunePlanDirection(walls[0]))) < 1e-12)
    }

    @Test("a 3.5° wall standing alone is returned exactly as it was")
    func isolatedWallOutsideTheToleranceIsUntouched() {
        let room = scanTunePlanPolygonWalls(corners: scanTunePlanRectangleCorners(width: 4, depth: 3))
        let skewed = scanTunePlanRotatedWall(20, PlanPoint(x: 0, z: 6), PlanPoint(x: 3, z: 6), degrees: 3.5, roomID: nil)
        let plan = FloorPlan(walls: room + [skewed])

        let result = scanTunePlanProcess(plan)

        #expect(result.plan == plan)
        #expect(result.report == .unchanged)
    }

    @Test("a long wall whose straightening would move an end more than the cap stays as it is")
    func longWallBeyondTheShiftCapIsUntouched() {
        let room = scanTunePlanPolygonWalls(corners: scanTunePlanRectangleCorners(width: 6, depth: 4))
        // 10 m at 2.5°: straightening about its midpoint would move each end by about 22 cm.
        let long = scanTunePlanRotatedWall(20, PlanPoint(x: 0, z: 6), PlanPoint(x: 10, z: 6), degrees: 2.5, roomID: nil)
        let plan = FloorPlan(walls: room + [long])

        let result = scanTunePlanProcess(plan)

        #expect(result.plan.wall(id: long.id) == long)
        #expect(result.report.straightenedWallCount == 0)
    }

    @Test("diagonal walls keep their direction while the others are straightened")
    func diagonalWallIsNotStraightened() throws {
        let corners = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 2),
            PlanPoint(x: 3, z: 3), PlanPoint(x: 0, z: 3),
        ]
        let plan = FloorPlan(
            rooms: [FloorPlan.Room(id: scanTunePlanRoomID, name: "Pentagon", polygon: corners)],
            walls: scanTunePlanPolygonWalls(corners: corners, degrees: [0.5, 0.8, 1.0, 0.6, 0.4])
        )

        let result = scanTunePlanProcess(plan)

        let diagonalBefore = plan.walls[2]
        let diagonalAfter = try #require(result.plan.wall(id: diagonalBefore.id))
        let others = result.plan.walls.filter { $0.id != diagonalBefore.id }
        #expect(abs(scanTunePlanCross(scanTunePlanDirection(diagonalBefore), scanTunePlanDirection(diagonalAfter))) < 1e-12)
        #expect(scanTunePlanAreRightAngled(others))
        #expect(scanTunePlanIsClosedLoop(result.plan.walls))
        #expect(result.report.straightenedWallCount == 4)
        #expect(scanTunePlanLargestWallShift(from: plan, to: result.plan) <= 0.05 + scanTunePlanTolerance)
    }

    // MARK: - Settings

    @Test("with an angle tolerance of 0 nothing is straightened")
    func zeroToleranceStraightensNothing() {
        let plan = FloorPlan(walls: scanTunePlanPolygonWalls(
            corners: scanTunePlanRectangleCorners(width: 3, depth: 2.5),
            degrees: [1, 2, 1.5, 1]
        ))

        let result = scanTunePlanProcess(plan, settings: FloorPlanCleanupSettings(angleToleranceDegrees: 0))

        #expect(result.report.straightenedWallCount == 0)
        for (before, after) in zip(plan.walls, result.plan.walls) {
            #expect(abs(scanTunePlanCross(scanTunePlanDirection(before), scanTunePlanDirection(after))) < 1e-12)
        }
    }

    @Test("a wider tolerance straightens a wall the default leaves alone")
    func widerToleranceStraightensMore() {
        var walls = scanTunePlanPolygonWalls(corners: scanTunePlanRectangleCorners(width: 2, depth: 2))
        walls[0] = scanTunePlanRotatedWall(10, walls[0].start, walls[0].end, degrees: 2.5)
        let plan = FloorPlan(walls: walls)

        let narrow = scanTunePlanProcess(plan, settings: FloorPlanCleanupSettings(angleToleranceDegrees: 1))
        let wide = scanTunePlanProcess(plan, settings: FloorPlanCleanupSettings(angleToleranceDegrees: 5))

        #expect(narrow.report.straightenedWallCount == 0)
        #expect(wide.report.straightenedWallCount >= 1)
        #expect(scanTunePlanAreRightAngled(wide.plan.walls))
    }
}

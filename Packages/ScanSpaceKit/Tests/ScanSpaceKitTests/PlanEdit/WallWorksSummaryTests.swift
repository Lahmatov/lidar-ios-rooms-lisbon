import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("WallWorksSummary")
struct WallWorksSummaryTests {
    private static func wall(
        _ number: UInt8, _ startX: Double, _ startZ: Double, _ endX: Double, _ endZ: Double, height: Double = 2.5
    ) -> FloorPlan.Wall {
        FloorPlan.Wall(
            id: RoomTestIDs.id(number), start: PlanPoint(x: startX, z: startZ), end: PlanPoint(x: endX, z: endZ),
            thickness: 0.1, height: height
        )
    }

    @Test("one demolished wall of 3 x 2.5 m")
    func oneDemolished() {
        let summary = WallWorksSummary.make(changes: PlanChangeSet(demolishedWalls: [Self.wall(1, 0, 0, 3, 0)]))
        let expected = WallWorksSummary(
            demolishedLengthMeters: 3, demolishedAreaSquareMeters: 7.5, demolishedWallCount: 1
        )
        #expect(summary == expected)
        #expect(!summary.isEmpty)
    }

    @Test("the two sides of a partition count once, with the longer side")
    func twins() {
        // 0.1 m apart and running the other way; the shorter copy comes first.
        let walls = [Self.wall(2, 2.9, 0.1, 0, 0.1), Self.wall(1, 0, 0, 3, 0)]
        let demolished = WallWorksSummary.make(changes: PlanChangeSet(demolishedWalls: walls))
        let built = WallWorksSummary.make(changes: PlanChangeSet(newWalls: walls))
        #expect(demolished.demolishedWallCount == 1)
        #expect(demolished.demolishedLengthMeters == 3)
        #expect(demolished.demolishedAreaSquareMeters == 7.5)
        #expect(built.builtWallCount == 1)
        #expect(built.builtLengthMeters == 3)
    }

    @Test("walls apart from each other or in line are counted each")
    func separateWalls() {
        let walls = [
            Self.wall(1, 0, 0, 3, 0),
            // 2 m beside it: 2 m x 2 m.
            Self.wall(2, 0, 2, 2, 2, height: 2),
            // Continues the first one without overlapping it.
            Self.wall(3, 3, 0, 4, 0),
        ]
        let summary = WallWorksSummary.make(changes: PlanChangeSet(newWalls: walls))
        #expect(summary.builtWallCount == 3)
        #expect(summary.builtLengthMeters == 6) // 3 + 2 + 1
        #expect(summary.builtAreaSquareMeters == 14) // 7.5 + 4 + 2.5
        #expect(summary.demolishedWallCount == 0)
    }

    @Test("values that are not finite are skipped")
    func notFinite() {
        let walls = [
            Self.wall(1, 0, 0, Double.nan, 0),
            Self.wall(2, 0, 1, 3, 1, height: Double.infinity),
        ]
        let summary = WallWorksSummary.make(changes: PlanChangeSet(demolishedWalls: walls))
        #expect(summary == WallWorksSummary.none)
    }

    @Test("corrected walls and no changes are no wall works")
    func nothing() {
        let corrected = PlanChangeSet(correctedWallIDs: [RoomTestIDs.id(1)])
        #expect(WallWorksSummary.make(changes: corrected) == WallWorksSummary.none)
        #expect(WallWorksSummary.make(changes: .none).isEmpty)
    }
}

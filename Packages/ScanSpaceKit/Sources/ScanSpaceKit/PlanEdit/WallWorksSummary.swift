import Foundation

/// The building work an edited plan means, as quantities only (docs/adr/0006, decision
/// 10): how much wall is demolished and how much is built. Corrected walls do not count.
public struct WallWorksSummary: Equatable, Sendable {
    public var demolishedLengthMeters: Double
    /// Length times height; doors, windows and openings are not deducted.
    public var demolishedAreaSquareMeters: Double
    public var builtLengthMeters: Double
    /// Length times height; doors, windows and openings are not deducted.
    public var builtAreaSquareMeters: Double
    public var demolishedWallCount: Int
    public var builtWallCount: Int

    public init(
        demolishedLengthMeters: Double = 0,
        demolishedAreaSquareMeters: Double = 0,
        builtLengthMeters: Double = 0,
        builtAreaSquareMeters: Double = 0,
        demolishedWallCount: Int = 0,
        builtWallCount: Int = 0
    ) {
        self.demolishedLengthMeters = demolishedLengthMeters
        self.demolishedAreaSquareMeters = demolishedAreaSquareMeters
        self.builtLengthMeters = builtLengthMeters
        self.builtAreaSquareMeters = builtAreaSquareMeters
        self.demolishedWallCount = demolishedWallCount
        self.builtWallCount = builtWallCount
    }

    public static let none = WallWorksSummary()

    /// Says how the areas are measured; shown wherever they are.
    public static let areaNote = "Wall areas are length times height. Doors, windows and openings are not deducted."

    /// No wall is demolished or built.
    public var isEmpty: Bool { demolishedWallCount == 0 && builtWallCount == 0 }

    public static func make(changes: PlanChangeSet) -> WallWorksSummary {
        let demolished = physicalWalls(changes.demolishedWalls)
        let built = physicalWalls(changes.newWalls)
        return WallWorksSummary(
            demolishedLengthMeters: demolished.reduce(0) { $0 + $1.length },
            demolishedAreaSquareMeters: demolished.reduce(0) { $0 + $1.length * $1.height },
            builtLengthMeters: built.reduce(0) { $0 + $1.length },
            builtAreaSquareMeters: built.reduce(0) { $0 + $1.length * $1.height },
            demolishedWallCount: demolished.count,
            builtWallCount: built.count
        )
    }

    /// `walls` without unusable ones and with the two copies of a partition counted once:
    /// the longer copy stays.
    private static func physicalWalls(_ walls: [FloorPlan.Wall]) -> [FloorPlan.Wall] {
        let usable = walls.filter { wall in
            wall.length.isFinite && wall.length > 0 && wall.height.isFinite && wall.height >= 0
                && (wall.length * wall.height).isFinite
        }
        // Longest first; equal lengths keep their order, so the result is repeatable.
        let ordered = usable.enumerated().sorted { first, second in
            first.element.length == second.element.length
                ? first.offset < second.offset
                : first.element.length > second.element.length
        }
        var kept: [FloorPlan.Wall] = []
        for (_, wall) in ordered where !kept.contains(where: { isOtherCopy(wall, of: $0) }) {
            kept.append(wall)
        }
        return kept
    }

    /// Whether `shorter` is the other side of the partition `longer`: parallel, close
    /// beside it and running along most of its own length next to it.
    private static func isOtherCopy(_ shorter: FloorPlan.Wall, of longer: FloorPlan.Wall) -> Bool {
        guard let direction = PlanGeometry.direction(from: longer.start, to: longer.end),
              let otherDirection = PlanGeometry.direction(from: shorter.start, to: shorter.end),
              abs(PlanGeometry.dot(direction, otherDirection)) > FloorPlanMapper.parallelDotThreshold,
              abs(PlanEditGeometry.signedDistance(of: shorter.midpoint, from: longer))
                  <= FloorPlanMapper.duplicateFeatureLineDistance
        else { return false }
        let own = PlanWallExtent(lower: 0, upper: longer.length)
        let other = PlanEditGeometry.extent(of: shorter, on: longer)
        let overlap: Double = Swift.min(own.upper, other.upper) - Swift.max(own.lower, other.lower)
        return overlap >= FloorPlanMapper.duplicateFeatureOverlapShare * shorter.length
    }
}

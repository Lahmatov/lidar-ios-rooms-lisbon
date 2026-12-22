import Foundation

// A partition scanned from both sides comes as two parallel walls. The mapper keeps a door
// both rooms reported only once, on one of the two, so everything that cuts features out of
// walls asks here which walls a feature goes through.
extension FloorPlan {
    /// Shortest cut (metres along the wall) that counts.
    static let minimumWallCut: Double = 0.001

    /// The walls a door, window or opening on the wall `wallID` goes through: that wall, and
    /// every parallel wall whose line is at most `FloorPlanMapper.duplicateFeatureLineDistance`
    /// away (the other side of the same partition) and that runs along the feature. In plan
    /// order; empty for a feature without a wall.
    func wallsCut(by span: some PlanSpan, wallID: UUID?) -> [Wall] {
        guard let wallID else { return [] }
        guard let own = wall(id: wallID), let direction = PlanGeometry.direction(from: own.start, to: own.end) else {
            return walls.filter { $0.id == wallID }
        }
        return walls.filter { other in
            other.id == wallID || FloorPlan.isOtherSide(other, ofWallFrom: own.start, direction: direction, along: span)
        }
    }

    private static func isOtherSide(
        _ wall: Wall,
        ofWallFrom start: PlanPoint,
        direction: PlanPoint,
        along span: some PlanSpan
    ) -> Bool {
        guard let wallDirection = PlanGeometry.direction(from: wall.start, to: wall.end),
              abs(PlanGeometry.dot(direction, wallDirection)) > FloorPlanMapper.parallelDotThreshold
        else { return false }
        let lineDistance = abs(FloorPlanMapper.cross(direction, wall.midpoint - start))
        guard lineDistance <= FloorPlanMapper.duplicateFeatureLineDistance else { return false }
        let first = PlanGeometry.closestPoint(to: span.start, onSegmentFrom: wall.start, to: wall.end).fraction
        let second = PlanGeometry.closestPoint(to: span.end, onSegmentFrom: wall.start, to: wall.end).fraction
        let overlap: Double = abs(first - second) * wall.length
        return overlap >= minimumWallCut
    }
}

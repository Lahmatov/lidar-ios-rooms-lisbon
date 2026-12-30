import Foundation

/// Check group (c), first part: a gap between two pieces in the same room is either
/// closed (they stand side by side) or wide enough to walk through. Gaps to walls are
/// not checked here; the reachability flood fill covers them.
enum ValidatorClearanceChecks {
    /// `clearanceTooNarrow` once per unordered pair (in layout order) of walking-blocking
    /// items in the same room, not stacked, with `adjacentGap < gap < minClearance` and
    /// nothing standing in the gap that closes it (a nightstand between two beds).
    static func clearance(_ context: LayoutValidatorContext) -> [LayoutViolation] {
        let settings = context.settings
        let placements = context.placements
        var violations: [LayoutViolation] = []
        for firstIndex in placements.indices {
            let first = placements[firstIndex]
            guard first.blocksWalking, let roomID = first.room?.id else { continue }
            for secondIndex in placements.indices where secondIndex > firstIndex {
                let second = placements[secondIndex]
                guard second.blocksWalking, second.room?.id == roomID,
                      !ValidatorCollisionChecks.mayOverlap(first.shape, second.shape)
                else { continue }
                let gap = ValidatorGeometry.distance(between: first.footprint, and: second.footprint)
                guard gap.isFinite, gap > settings.adjacentGapMeters, gap < settings.minClearanceMeters,
                      !isClosed(gapBetween: first, and: second, context: context)
                else { continue }
                violations.append(ValidatorMessages.clearanceTooNarrow(first, second, gap: gap, settings: settings))
            }
        }
        return violations
    }

    /// Facing edges overlapping by less than this (metres) only meet at a corner.
    static let minimumFacingWidth: Double = 0.01

    /// `true` when other pieces or fixed objects between the two leave no more than
    /// `adjacentGap` open anywhere across the gap, so it is a closed row and not a passage.
    static func isClosed(
        gapBetween first: ValidatorPlacement,
        and second: ValidatorPlacement,
        context: LayoutValidatorContext
    ) -> Bool {
        guard let gap = gapStrip(between: first.footprint, and: second.footprint) else { return false }
        let pieces = context.placements
            .filter { $0.blocksWalking && $0.id != first.id && $0.id != second.id }
            .map(\.footprint)
        let fillers = pieces + context.fixedObjects.map(\.footprint)
        let covered = fillers.compactMap { ValidatorZones.coveredInterval(of: gap.strip, by: $0, along: gap.across) }
        guard !covered.isEmpty else { return false }
        let open = ValidatorZones.widestUncovered(in: gap.range, covered: covered)
        return open <= context.settings.adjacentGapMeters + ValidatorGeometry.epsilon
    }

    /// The area between the facing edges of two disjoint footprints, the unit vector from the
    /// first to the second and the strip's extent along it. A band between the closest
    /// points when the two only face each other corner to corner.
    private static func gapStrip(
        between first: [PlanPoint],
        and second: [PlanPoint]
    ) -> (strip: [PlanPoint], across: PlanPoint, range: ClosedRange<Double>)? {
        guard let points = ValidatorZones.closestPoints(between: first, and: second),
              let across = PlanGeometry.direction(from: points.0, to: points.1)
        else { return nil }
        let along = PlanPoint(x: -across.z, z: across.x)
        let near = ValidatorZones.projection(of: first, on: across).max
        let far = ValidatorZones.projection(of: second, on: across).min
        guard near.isFinite, far.isFinite, near < far else { return nil }
        let firstSide = ValidatorZones.projection(of: first, on: along)
        let secondSide = ValidatorZones.projection(of: second, on: along)
        let lower = Swift.max(firstSide.min, secondSide.min)
        let upper = Swift.min(firstSide.max, secondSide.max)
        let strip: [PlanPoint]
        if upper - lower >= minimumFacingWidth {
            let start = across * near + along * lower
            let end = across * far + along * lower
            strip = ValidatorGeometry.rectangle(from: start, to: end, toward: along, depth: upper - lower)
        } else {
            strip = ValidatorZones.gapRegion(between: first, and: second)
        }
        return (strip, across, near...far)
    }
}

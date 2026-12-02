import Foundation

/// Check group (c), first part: a gap between two pieces in the same room is either
/// closed (they stand side by side) or wide enough to walk through. Gaps to walls are
/// not checked here; the reachability flood fill covers them.
enum ValidatorClearanceChecks {
    /// `clearanceTooNarrow` once per unordered pair (in layout order) of walking-blocking
    /// items in the same room, not stacked, with `adjacentGap < gap < minClearance`.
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
                      !ValidatorCollisionChecks.isStacked(first, second)
                else { continue }
                let gap = ValidatorGeometry.distance(between: first.footprint, and: second.footprint)
                guard gap.isFinite, gap > settings.adjacentGapMeters, gap < settings.minClearanceMeters else { continue }
                violations.append(ValidatorMessages.clearanceTooNarrow(first, second, gap: gap, settings: settings))
            }
        }
        return violations
    }
}

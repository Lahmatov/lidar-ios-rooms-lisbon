import Foundation

/// Check group (a): every footprint inside its room, clear of interior walls and fixed
/// objects, and not overlapping another footprint.
enum ValidatorCollisionChecks {
    // MARK: Room bounds

    /// `outsideRoom` for placements without a room and for those whose inset footprint
    /// is not inside their room's outline (flush against a wall is fine).
    static func roomBounds(_ context: LayoutValidatorContext) -> [LayoutViolation] {
        var violations: [LayoutViolation] = []
        for placement in context.placements {
            guard let room = placement.room else {
                violations.append(ValidatorMessages.outsideAnyRoom(placement))
                continue
            }
            guard !ValidatorGeometry.contains(placement.insetFootprint, in: room.polygon) else { continue }
            let protrusion = protrusionDistance(of: placement.footprint, outside: room.polygon)
            violations.append(ValidatorMessages.outsideRoom(placement, room: room, protrusion: protrusion))
        }
        return violations
    }

    /// How far the farthest corner outside `outline` lies from it; 0 when every corner
    /// is inside.
    static func protrusionDistance(of footprint: [PlanPoint], outside outline: [PlanPoint]) -> Double {
        var farthest: Double = 0
        for corner in footprint where !PlanGeometry.contains(corner, in: outline) {
            let distance = ValidatorGeometry.distance(from: corner, toBoundaryOf: outline)
            if distance.isFinite {
                farthest = Swift.max(farthest, distance)
            }
        }
        return farthest
    }

    // MARK: Walls and fixed objects

    /// `wallCollision` for footprints cutting across an interior wall's reference line,
    /// `fixedObjectCollision` for footprints overlapping a fixed object.
    static func walls(_ context: LayoutValidatorContext) -> [LayoutViolation] {
        let tolerance = context.tolerance
        var violations: [LayoutViolation] = []
        for placement in context.placements {
            for wall in context.interiorWalls
            where ValidatorGeometry.overlapDepth(placement.insetFootprint, wall.band) > ValidatorGeometry.epsilon {
                let distance = ValidatorZones.separationDistance(placement.insetFootprint, wall.band)
                violations.append(
                    ValidatorMessages.wallCollision(placement, wall: wall, distance: distance, tolerance: tolerance)
                )
            }
            for object in context.fixedObjects
            where ValidatorGeometry.overlapDepth(placement.footprint, object.footprint) > tolerance {
                let distance = ValidatorZones.separationDistance(placement.footprint, object.footprint)
                violations.append(
                    ValidatorMessages.fixedObjectCollision(
                        placement, object: object, distance: distance, tolerance: tolerance
                    )
                )
            }
        }
        return violations
    }

    // MARK: Overlaps

    /// `itemOverlap` once per unordered pair (in layout order), except an item standing
    /// completely on an item that may carry it (a television on a TV unit).
    static func overlaps(_ context: LayoutValidatorContext) -> [LayoutViolation] {
        let placements = context.placements
        let tolerance = context.tolerance
        var violations: [LayoutViolation] = []
        for firstIndex in placements.indices {
            let first = placements[firstIndex]
            for secondIndex in placements.indices where secondIndex > firstIndex {
                let second = placements[secondIndex]
                guard ValidatorGeometry.overlapDepth(first.footprint, second.footprint) > tolerance,
                      !isStacked(first, second)
                else { continue }
                let distance = ValidatorZones.separationDistance(first.footprint, second.footprint)
                violations.append(ValidatorMessages.itemOverlap(first, second, distance: distance, tolerance: tolerance))
            }
        }
        return violations
    }

    /// `true` when one of the two may stand on the other and its inset footprint lies
    /// inside the other's footprint.
    static func isStacked(_ first: ValidatorPlacement, _ second: ValidatorPlacement) -> Bool {
        if LayoutValidationRules.canStand(first.item, on: second.item),
           ValidatorGeometry.contains(first.insetFootprint, in: second.footprint) {
            return true
        }
        if LayoutValidationRules.canStand(second.item, on: first.item),
           ValidatorGeometry.contains(second.insetFootprint, in: first.footprint) {
            return true
        }
        return false
    }
}

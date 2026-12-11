import Foundation

/// Check group (e): beds keep their long sides and sofas their front free. A side is free
/// when the strip `accessDepthMeters` deep along it lies inside the room and overlaps no
/// other walking-blocking footprint, fixed object or interior wall.
enum ValidatorAccessChecks {
    static func access(_ context: LayoutValidatorContext) -> [LayoutViolation] {
        var violations: [LayoutViolation] = []
        for placement in context.placements where LayoutValidationRules.needsFreeAccessZone(placement.item) {
            guard let room = placement.room else { continue }
            let requirement = LayoutValidationRules.accessRequirement(for: placement.item, settings: context.settings)
            let sides = requirement.sides
            guard !sides.isEmpty else { continue }
            let blocked = sides.compactMap { blockedSide($0, of: placement, room: room, context: context) }
            let requiresAll: Bool
            if case .allOf = requirement {
                requiresAll = true
            } else {
                requiresAll = false
            }
            let isSatisfied = requiresAll ? blocked.isEmpty : blocked.count < sides.count
            guard !isSatisfied else { continue }
            violations.append(
                ValidatorMessages.accessBlocked(
                    placement, room: room, blockedSides: blocked,
                    requiresAll: requiresAll, settings: context.settings
                )
            )
        }
        return violations
    }

    /// The side with its strip and blockers, or `nil` when the strip is free.
    static func blockedSide(
        _ side: FurnitureFront,
        of placement: ValidatorPlacement,
        room: ValidatorRoom,
        context: LayoutValidatorContext
    ) -> ValidatorMessages.BlockedSide? {
        let strip = ValidatorZones.accessStrip(of: placement, side: side, depth: context.settings.accessDepthMeters)
        guard !strip.isEmpty else { return nil }
        let blockers = blockerNames(of: strip, for: placement, room: room, context: context)
        guard !blockers.isEmpty else { return nil }
        return ValidatorMessages.BlockedSide(side: side, strip: strip, blockers: blockers)
    }

    /// Model-facing names of everything that blocks `strip`, in a fixed order: the room
    /// outline, other placements (layout order), fixed objects, interior walls.
    static func blockerNames(
        of strip: [PlanPoint],
        for placement: ValidatorPlacement,
        room: ValidatorRoom,
        context: LayoutValidatorContext
    ) -> [String] {
        let tolerance = context.tolerance
        let inset = ValidatorGeometry.insetRectangle(strip, by: tolerance)
        var names: [String] = []
        if !ValidatorGeometry.contains(inset, in: room.polygon) {
            names.append(ValidatorMessages.outlineBlocker(room))
        }
        for other in context.placements where other.id != placement.id && other.blocksWalking {
            if ValidatorGeometry.overlapDepth(strip, other.footprint) > tolerance {
                names.append(other.modelLabel)
            }
        }
        for object in context.fixedObjects where ValidatorGeometry.overlapDepth(strip, object.footprint) > tolerance {
            names.append(object.label)
        }
        for wall in context.interiorWalls
        where ValidatorGeometry.overlapDepth(inset, wall.band) > ValidatorGeometry.epsilon {
            names.append("the interior \(wall.label)")
        }
        return names
    }
}

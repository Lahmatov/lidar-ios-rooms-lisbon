import Foundation

/// The texts of every geometry violation.
///
/// `message` is for the model: English, with the placement's label, plan coordinates
/// (`x` = plan x, `y` = plan z, two decimals), the feature's label, the measured and
/// the required value, and a concrete fix. `userDescription` is for the app: short, item
/// and room names, centimetres, no references. Numbers are formatted with
/// `String(format:)` (POSIX, independent of the locale), so the same input always gives
/// the same text.
enum ValidatorMessages {
    // MARK: Formatting

    /// Two decimals, never `-0.00`; `?` for a non-finite value.
    static func meters(_ value: Double) -> String {
        guard value.isFinite else { return "?" }
        let hundredths: Double = (value * 100).rounded()
        let rounded: Double = hundredths / 100
        let clean: Double = rounded == 0 ? 0 : rounded
        return String(format: "%.2f", clean)
    }

    /// `(x: 1.20, y: 3.40)`: the model's `x` / `y` are plan `x` / `z`.
    static func point(_ point: PlanPoint) -> String {
        "(x: \(meters(point.x)), y: \(meters(point.z)))"
    }

    /// Whole centimetres, e.g. `35 cm`; `?` for a non-finite value.
    static func centimetres(_ value: Double) -> String {
        guard value.isFinite else { return "? cm" }
        let raw: Double = (value * 100).rounded()
        let capped: Double = Swift.min(Swift.max(raw, -1_000_000), 1_000_000)
        let clean: Double = capped == 0 ? 0 : capped
        return "\(Int(clean)) cm"
    }

    /// Whole degrees in `0..<360`.
    static func degrees(_ value: Double) -> String {
        let normalized = LayoutMath.normalizedDegrees(value)
        return String(format: "%.0f", normalized)
    }

    /// `placement 2 (i7 "MALM bed") at (x: 1.20, y: 3.40), rotation 90 degrees`.
    static func subject(_ placement: ValidatorPlacement) -> String {
        let location = point(placement.position)
        let rotation = degrees(placement.rotationDegrees)
        return "\(placement.modelLabel) at \(location), rotation \(rotation) degrees"
    }

    /// ` in Living room`, or nothing without a room.
    static func inRoom(_ room: ValidatorRoom?) -> String {
        guard let room else { return "" }
        return " in \(room.userName)"
    }

    /// The model axis a plan direction mostly points along: `+x`, `-x`, `+y` or `-y`.
    static func facing(_ direction: PlanPoint) -> String {
        if abs(direction.x) >= abs(direction.z) {
            return direction.x >= 0 ? "+x" : "-x"
        }
        return direction.z >= 0 ? "+y" : "-y"
    }

    /// `its front (facing +y)` or `its side facing -x`.
    static func sideName(_ side: FurnitureFront, of placement: ValidatorPlacement) -> String {
        let direction = LayoutMath.frontDirection(of: side, rotationDegrees: placement.rotationDegrees)
        let axis = facing(direction)
        if side == placement.item.front {
            return "its front (facing \(axis))"
        }
        return "its side facing \(axis)"
    }

    static func sideNames(_ sides: [FurnitureFront], of placement: ValidatorPlacement) -> String {
        sides.map { sideName($0, of: placement) }.joined(separator: " and ")
    }

    // MARK: (a) Room bounds and collisions

    static func outsideAnyRoom(_ placement: ValidatorPlacement) -> LayoutViolation {
        let width = meters(placement.item.widthMeters)
        let depth = meters(placement.item.depthMeters)
        let problem = "\(subject(placement)) is not inside any room: its centre lies outside every room outline."
        let fix = "Move it into a room so that its whole \(width) x \(depth) m footprint lies inside the outline."
        return LayoutViolation(
            kind: .outsideRoom,
            placementIDs: [placement.id],
            itemIDs: [placement.item.id],
            message: "\(problem) \(fix)",
            userDescription: "\(placement.userName) is not inside any room.",
            region: placement.footprint
        )
    }

    /// - Parameter protrusion: how far the farthest corner lies outside the outline; 0
    ///   when every corner is inside and an edge crosses the outline (a concave room).
    static func outsideRoom(
        _ placement: ValidatorPlacement,
        room: ValidatorRoom,
        protrusion: Double
    ) -> LayoutViolation {
        let message: String
        let user: String
        if protrusion > 0 {
            let amount = meters(protrusion)
            let problem = "\(subject(placement)) sticks out of \(room.label) by \(amount) m (allowed: 0.00 m)."
            let fix = "Move it at least \(amount) m inwards or turn it so its footprint lies completely inside the room."
            message = "\(problem) \(fix)"
            user = "\(placement.userName) sticks out of \(room.userName) by \(centimetres(protrusion))."
        } else {
            let problem = "\(subject(placement)) crosses the outline of \(room.label): it straddles an inner corner of the room."
            let fix = "Move it so that its whole footprint lies on one side of that corner, inside the room."
            message = "\(problem) \(fix)"
            user = "\(placement.userName) crosses the outline of \(room.userName)."
        }
        return LayoutViolation(
            kind: .outsideRoom,
            placementIDs: [placement.id],
            itemIDs: [placement.item.id],
            roomID: room.id,
            message: message,
            userDescription: user,
            region: placement.footprint
        )
    }

    static func wallCollision(
        _ placement: ValidatorPlacement,
        wall: ValidatorWall,
        distance: Double,
        tolerance: Double
    ) -> LayoutViolation {
        let amount = meters(distance)
        let problem = "\(subject(placement)) cuts into the interior \(wall.label) (allowed: \(meters(tolerance)) m)."
        let fix = "Move it at least \(amount) m so that it stands completely on one side of the wall."
        return LayoutViolation(
            kind: .wallCollision,
            placementIDs: [placement.id],
            itemIDs: [placement.item.id],
            roomID: placement.room?.id,
            featureID: wall.id,
            message: "\(problem) \(fix)",
            userDescription: "\(placement.userName) cuts into a wall\(inRoom(placement.room)).",
            region: ValidatorZones.intersection(placement.footprint, wall.band)
        )
    }

    static func fixedObjectCollision(
        _ placement: ValidatorPlacement,
        object: ValidatorFixedObject,
        distance: Double,
        tolerance: Double
    ) -> LayoutViolation {
        let amount = meters(distance)
        let objectAt = point(object.object.center)
        let problem = "\(subject(placement)) overlaps \(object.label) at \(objectAt) (allowed: \(meters(tolerance)) m)."
        let fix = "Fixed objects cannot be moved: move the item at least \(amount) m away from it."
        let user = "\(placement.userName) overlaps the \(object.userName)\(inRoom(placement.room))."
        return LayoutViolation(
            kind: .fixedObjectCollision,
            placementIDs: [placement.id],
            itemIDs: [placement.item.id],
            roomID: placement.room?.id,
            featureID: object.id,
            message: "\(problem) \(fix)",
            userDescription: user,
            region: ValidatorZones.intersection(placement.footprint, object.footprint)
        )
    }

    static func itemOverlap(
        _ first: ValidatorPlacement,
        _ second: ValidatorPlacement,
        distance: Double,
        tolerance: Double
    ) -> LayoutViolation {
        let amount = meters(distance)
        let problem = "\(subject(first)) overlaps \(subject(second)) (allowed: \(meters(tolerance)) m)."
        let fix = "Move one of them at least \(amount) m away from the other, or remove one."
        let note = stackingNote(first, second)
        let user = "\(first.userName) and \(second.userName) overlap by \(centimetres(distance))."
        let overlap = ValidatorZones.intersection(first.footprint, second.footprint)
        return LayoutViolation(
            kind: .itemOverlap,
            placementIDs: [first.id, second.id],
            itemIDs: [first.item.id, second.item.id],
            roomID: first.room?.id,
            message: "\(problem) \(fix)\(note)",
            userDescription: user,
            region: overlap.isEmpty ? first.footprint : overlap
        )
    }

    /// Explains the stacking rule when one of the two may stand on the other.
    private static func stackingNote(_ first: ValidatorPlacement, _ second: ValidatorPlacement) -> String {
        let firstOnSecond = LayoutValidationRules.canStand(first.item, on: second.item)
        let secondOnFirst = LayoutValidationRules.canStand(second.item, on: first.item)
        guard firstOnSecond || secondOnFirst else { return "" }
        let upper = firstOnSecond ? first : second
        return " \(upper.modelLabel) may stand on the other one only when its whole footprint lies on top of it."
    }

    // MARK: (b) Doors

    static func doorSwingBlocked(
        _ placement: ValidatorPlacement,
        entrance: ValidatorEntrance,
        distance: Double,
        zone: [PlanPoint]
    ) -> LayoutViolation {
        let amount = meters(distance)
        let width = meters(entrance.width)
        let span = "from \(point(entrance.start)) to \(point(entrance.end))"
        let area: String
        if let door = entrance.door, let swing = door.swing {
            let hinge = swing.hinge == .start ? entrance.start : entrance.end
            area = "the leaf sweeps a quarter circle of radius \(width) m around its hinge at \(point(hinge))"
        } else {
            area = "its swing side is unknown, so \(width) m on both sides of the door must stay free"
        }
        let problem = "\(subject(placement)) stands in the swing area of \(entrance.label) (\(span), \(width) m wide; \(area))."
        let fix = "Move it at least \(amount) m away from \(entrance.label)."
        return LayoutViolation(
            kind: .doorSwingBlocked,
            placementIDs: [placement.id],
            itemIDs: [placement.item.id],
            roomID: placement.room?.id,
            featureID: entrance.id,
            message: "\(problem) It reaches \(amount) m into that area. \(fix)",
            userDescription: "\(placement.userName) blocks the swing of a door\(inRoom(placement.room)).",
            region: zone
        )
    }

    static func doorwayBlocked(
        _ placement: ValidatorPlacement,
        entrance: ValidatorEntrance,
        distance: Double,
        depth: Double,
        zone: [PlanPoint]
    ) -> LayoutViolation {
        let amount = meters(distance)
        let span = "from \(point(entrance.start)) to \(point(entrance.end))"
        let problem = "\(subject(placement)) reaches \(amount) m into the doorway of \(entrance.label) (\(span))."
        let rule = "The \(meters(depth)) m in front of it on both sides must stay free."
        let fix = "Move it at least \(amount) m away from \(entrance.label)."
        let what = entrance.kind == .door ? "a doorway" : "an opening"
        return LayoutViolation(
            kind: .doorwayBlocked,
            placementIDs: [placement.id],
            itemIDs: [placement.item.id],
            roomID: placement.room?.id,
            featureID: entrance.id,
            message: "\(problem) \(rule) \(fix)",
            userDescription: "\(placement.userName) blocks \(what)\(inRoom(placement.room)).",
            region: zone
        )
    }

    // MARK: (c) Clearance and reachability

    static func clearanceTooNarrow(
        _ first: ValidatorPlacement,
        _ second: ValidatorPlacement,
        gap: Double,
        settings: LayoutValidatorSettings
    ) -> LayoutViolation {
        let clearance = settings.minClearanceMeters
        let missing: Double = clearance - gap
        let problem = "The gap between \(subject(first)) and \(subject(second)) is \(meters(gap)) m, "
            + "narrower than the walking width of \(meters(clearance)) m."
        let fix = "Either push them together (gap at most \(meters(settings.adjacentGapMeters)) m) "
            + "or move them at least \(meters(missing)) m further apart."
        let user = "The gap between \(first.userName) and \(second.userName) is \(centimetres(gap)); "
            + "close it or widen it to \(centimetres(clearance))."
        return LayoutViolation(
            kind: .clearanceTooNarrow,
            placementIDs: [first.id, second.id],
            itemIDs: [first.item.id, second.item.id],
            roomID: first.room?.id,
            message: "\(problem) \(fix)",
            userDescription: user,
            region: ValidatorZones.gapRegion(between: first.footprint, and: second.footprint)
        )
    }

    /// - Parameter isBlockedInFront: `true` when furniture covers the area right in front
    ///   of the door, `false` when that area is free but cut off from the room's main area.
    static func doorUnreachable(
        _ entrance: ValidatorEntrance,
        room: ValidatorRoom,
        isBlockedInFront: Bool,
        settings: LayoutValidatorSettings,
        region: [PlanPoint]
    ) -> LayoutViolation {
        let width = meters(settings.minClearanceMeters)
        let span = "from \(point(entrance.start)) to \(point(entrance.end))"
        let reason = isBlockedInFront
            ? "furniture blocks the area right in front of it"
            : "furniture cuts it off from the room's other doors and openings"
        let problem = "\(entrance.label) (\(span)) of \(room.label) cannot be reached on a walking path \(width) m wide: \(reason)."
        let fix = "Clear a path at least \(width) m wide from it into the room."
        let what = entrance.kind == .door ? "A door" : "An opening"
        return LayoutViolation(
            kind: .doorUnreachable,
            roomID: room.id,
            featureID: entrance.id,
            message: "\(problem) \(fix)",
            userDescription: "\(what) of \(room.userName) cannot be reached.",
            region: region
        )
    }

    static func itemUnreachable(
        _ placement: ValidatorPlacement,
        room: ValidatorRoom,
        unreachableSides: [FurnitureFront],
        requiresAll: Bool,
        settings: LayoutValidatorSettings
    ) -> LayoutViolation {
        let width = meters(settings.minClearanceMeters)
        let sides = sideNames(unreachableSides, of: placement)
        let rule = requiresAll ? " (every one of them must be reachable)" : ""
        let problem = "No walking path \(width) m wide leads from the main walking area of \(room.label) to \(sides) of \(subject(placement))\(rule)."
        let fix = "Clear a path at least \(width) m wide to that side, or turn the item so that side faces open floor."
        let user = "\(placement.userName) cannot be reached on a \(centimetres(settings.minClearanceMeters)) path\(inRoom(room))."
        return LayoutViolation(
            kind: .itemUnreachable,
            placementIDs: [placement.id],
            itemIDs: [placement.item.id],
            roomID: room.id,
            message: "\(problem) \(fix)",
            userDescription: user,
            region: placement.footprint
        )
    }

    // MARK: (d) Windows

    static func windowBlocked(
        _ placement: ValidatorPlacement,
        window: ValidatorWindow,
        heightLimit: Double,
        distance: Double,
        settings: LayoutValidatorSettings,
        zone: [PlanPoint]
    ) -> LayoutViolation {
        let height = placement.item.heightMeters
        let span = "from \(point(window.window.start)) to \(point(window.window.end))"
        let sill = meters(window.window.sillHeight)
        let reach = meters(settings.windowDistanceMeters)
        let limit = meters(heightLimit)
        let problem = "\(subject(placement)) is \(meters(height)) m tall and stands in front of \(window.label) "
            + "(\(span), sill \(sill) m)."
        let rule = "Items taller than \(limit) m must stay at least \(reach) m away from a window."
        let fix = "Move it at least \(meters(distance)) m away from \(window.label) or use a piece lower than \(limit) m."
        let user = "\(placement.userName) (\(centimetres(height)) tall) stands in front of a window\(inRoom(placement.room))."
        return LayoutViolation(
            kind: .windowBlocked,
            placementIDs: [placement.id],
            itemIDs: [placement.item.id],
            roomID: placement.room?.id,
            featureID: window.id,
            message: "\(problem) \(rule) \(fix)",
            userDescription: user,
            region: zone
        )
    }

    // MARK: (e) Access

    /// One blocked side: the side and what blocks its strip.
    struct BlockedSide {
        var side: FurnitureFront
        var strip: [PlanPoint]
        var blockers: [String]
    }

    /// Longest list of blockers named for one side.
    static let maxBlockersNamed = 3

    static func accessBlocked(
        _ placement: ValidatorPlacement,
        room: ValidatorRoom,
        blockedSides: [BlockedSide],
        requiresAll: Bool,
        settings: LayoutValidatorSettings
    ) -> LayoutViolation {
        let depth = meters(settings.accessDepthMeters)
        let details = blockedSides.map { blocked -> String in
            let names = blocked.blockers.prefix(maxBlockersNamed).joined(separator: ", ")
            return "\(sideName(blocked.side, of: placement)) is blocked by \(names)"
        }
        let rule = requirementText(for: placement.item, requiresAll: requiresAll)
        let problem = "\(subject(placement)) in \(room.label) needs \(rule) free over a \(depth) m deep strip, "
            + "but \(details.joined(separator: "; "))."
        let fix = "Move or turn it, or move the blocking pieces, so that the strip stays free."
        let user = "\(placement.userName) needs \(userRequirementText(for: placement.item, requiresAll: requiresAll))"
            + "\(inRoom(room))."
        return LayoutViolation(
            kind: .accessBlocked,
            placementIDs: [placement.id],
            itemIDs: [placement.item.id],
            roomID: room.id,
            message: "\(problem) \(fix)",
            userDescription: user,
            region: blockedSides.first?.strip ?? []
        )
    }

    private static func requirementText(for item: FurnitureItem, requiresAll: Bool) -> String {
        if item.category == .bed {
            return requiresAll ? "both long sides (it is a double bed)" : "at least one long side"
        }
        return "its front"
    }

    private static func userRequirementText(for item: FurnitureItem, requiresAll: Bool) -> String {
        if item.category == .bed {
            return requiresAll ? "both long sides free" : "one free long side"
        }
        return "a free front"
    }

    /// How the blocking things are named in an access message.
    static func outlineBlocker(_ room: ValidatorRoom) -> String {
        "the outline of \(room.label) (the strip lies outside the room)"
    }
}

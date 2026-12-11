import Foundation

/// The cheap overlap check run on every drag or rotation tick: the moving item against
/// its room outline, interior walls, fixed objects and the other items. The full
/// validator runs once the gesture ended (`LayoutEditorViewModel+Validation.swift`).
///
/// Everything static is prepared once per gesture (`init`); a tick only builds the moving
/// rectangle and tests it, with a bounding-box reject before every polygon test. The
/// rules and tolerances are the validator's (`ValidatorCollisionChecks`), so the live
/// feedback agrees with the report after the edit:
/// - `roomBounds`: the moving item is reported when its centre is in no room or its
///   footprint (inset by the tolerance) is not inside the room containing the centre;
/// - `walls`: when it cuts into an interior wall or overlaps a fixed object;
/// - `overlaps`: both ids of every overlapping pair, except an item standing completely
///   on one that may carry it (`LayoutValidationRules.canStand`).
struct LayoutLiveCollisionChecker {
    struct Obstacle {
        let polygon: [PlanPoint]
        let bounds: PlanBounds
    }

    struct OtherItem {
        let id: UUID
        let item: FurnitureItem
        let footprint: [PlanPoint]
        let insetFootprint: [PlanPoint]
        let bounds: PlanBounds
    }

    let movingID: UUID
    let movingItem: FurnitureItem
    let settings: LayoutValidatorSettings
    let rooms: [ValidatorRoom]
    let walls: [Obstacle]
    let fixedObjects: [Obstacle]
    let others: [OtherItem]

    /// - Parameters:
    ///   - others: every placement of the layout but the moving one (the moving one is
    ///     skipped when it is in the list).
    init(
        plan: FloorPlan,
        others: [ResolvedPlacement],
        movingID: UUID,
        movingItem: FurnitureItem,
        settings: LayoutValidatorSettings
    ) {
        let normalized = settings.normalized()
        let rooms = LayoutValidatorContext.makeRooms(plan, labels: [:])
        self.movingID = movingID
        self.movingItem = movingItem
        self.settings = normalized
        self.rooms = rooms
        self.walls = LayoutValidatorContext.makeInteriorWalls(plan, rooms: rooms, settings: normalized)
            .compactMap { Self.obstacle($0.band) }
        self.fixedObjects = LayoutValidatorContext.makeFixedObjects(plan, labels: [:])
            .compactMap { Self.obstacle($0.footprint) }
        self.others = others.compactMap { Self.otherItem($0, movingID: movingID, tolerance: normalized.toleranceMeters) }
    }

    /// The ids to mark while the moving item stands at this pose (empty when nothing
    /// collides, every check is off or the pose is not usable).
    func collidingPlacementIDs(position: PlanPoint, rotationDegrees: Double) -> Set<UUID> {
        let width = movingItem.widthMeters
        let depth = movingItem.depthMeters
        let values = [position.x, position.z, rotationDegrees, width, depth]
        guard values.allSatisfy(\.isFinite), width > 0, depth > 0 else { return [] }
        let footprint = LayoutMath.footprint(
            center: position, widthMeters: width, depthMeters: depth, rotationDegrees: rotationDegrees
        )
        let inset = ValidatorGeometry.insetRectangle(footprint, by: settings.toleranceMeters)
        guard inset.count == 4, let bounds = ValidatorGeometry.bounds(of: footprint) else { return [] }

        var ids = Set<UUID>()
        if settings.isEnabled(.roomBounds), leavesRoom(center: position, inset: inset) {
            ids.insert(movingID)
        }
        if settings.isEnabled(.walls), hitsWallOrFixedObject(footprint: footprint, inset: inset, bounds: bounds) {
            ids.insert(movingID)
        }
        if settings.isEnabled(.overlaps) {
            for other in others where overlaps(other, footprint: footprint, inset: inset, bounds: bounds) {
                ids.insert(movingID)
                ids.insert(other.id)
            }
        }
        return ids
    }

    // MARK: Checks

    private func leavesRoom(center: PlanPoint, inset: [PlanPoint]) -> Bool {
        guard let room = rooms.first(where: { PlanGeometry.contains(center, in: $0.polygon) }) else { return true }
        return !ValidatorGeometry.contains(inset, in: room.polygon)
    }

    private func hitsWallOrFixedObject(footprint: [PlanPoint], inset: [PlanPoint], bounds: PlanBounds) -> Bool {
        for wall in walls where Self.intersects(bounds, wall.bounds) {
            if ValidatorGeometry.overlapDepth(inset, wall.polygon) > ValidatorGeometry.epsilon { return true }
        }
        let tolerance = settings.toleranceMeters
        for object in fixedObjects where Self.intersects(bounds, object.bounds) {
            if ValidatorGeometry.overlapDepth(footprint, object.polygon) > tolerance { return true }
        }
        return false
    }

    private func overlaps(_ other: OtherItem, footprint: [PlanPoint], inset: [PlanPoint], bounds: PlanBounds) -> Bool {
        guard Self.intersects(bounds, other.bounds),
              ValidatorGeometry.overlapDepth(footprint, other.footprint) > settings.toleranceMeters
        else { return false }
        return !isStacked(other, footprint: footprint, inset: inset)
    }

    /// Mirrors `ValidatorCollisionChecks.isStacked`.
    private func isStacked(_ other: OtherItem, footprint: [PlanPoint], inset: [PlanPoint]) -> Bool {
        if LayoutValidationRules.canStand(movingItem, on: other.item),
           ValidatorGeometry.contains(inset, in: other.footprint) {
            return true
        }
        if LayoutValidationRules.canStand(other.item, on: movingItem),
           ValidatorGeometry.contains(other.insetFootprint, in: footprint) {
            return true
        }
        return false
    }

    // MARK: Building

    static func intersects(_ a: PlanBounds, _ b: PlanBounds) -> Bool {
        a.minX <= b.maxX && b.minX <= a.maxX && a.minZ <= b.maxZ && b.minZ <= a.maxZ
    }

    private static func obstacle(_ polygon: [PlanPoint]) -> Obstacle? {
        guard ValidatorGeometry.isUsable(polygon), let bounds = ValidatorGeometry.bounds(of: polygon) else { return nil }
        return Obstacle(polygon: polygon, bounds: bounds)
    }

    private static func otherItem(_ resolved: ResolvedPlacement, movingID: UUID, tolerance: Double) -> OtherItem? {
        guard resolved.id != movingID else { return nil }
        let entry = LayoutValidationPlacement(placement: resolved.placement, item: resolved.item, modelLabel: "")
        guard LayoutValidatorContext.isCheckable(entry) else { return nil }
        let footprint = entry.footprint
        let inset = ValidatorGeometry.insetRectangle(footprint, by: tolerance)
        guard inset.count == 4, let bounds = ValidatorGeometry.bounds(of: footprint) else { return nil }
        return OtherItem(id: resolved.id, item: resolved.item, footprint: footprint, insetFootprint: inset, bounds: bounds)
    }
}

import Foundation

/// Door, window and opening edits of the plan editor (Phase 9, docs/adr/0006).
///
/// The editor checks its inputs (ids, finite numbers, `PlanEditQuantity.allowedRange`)
/// and returns the edited state without checking the geometry: `PlanEditEngine` runs
/// `PlanEditInvariants` on every result (fit into the wall, overlaps, validator).
/// Walls, rooms and locks are never touched.
///
/// A feature on a partition scanned as two walls is stored once, on the wall the
/// operation names; `FloorPlan.wallsCut` makes it cut the other copy too.
enum PlanFeatureEditor {
    static func apply(
        _ operation: PlanFeatureOperation,
        to state: PlanEditState
    ) -> Result<PlanEditCandidate, PlanEditFailure> {
        edited(state.plan, by: operation).map { plan in
            var next = state
            next.plan = plan
            return PlanEditCandidate(state: next)
        }
    }

    private static func edited(
        _ plan: FloorPlan,
        by operation: PlanFeatureOperation
    ) -> Result<FloorPlan, PlanEditFailure> {
        switch operation {
        case .add(let kind, let id, let wallID, let centerOffset, let width, let height, let sillHeight):
            let request = NewFeature(
                kind: kind, id: id, wallID: wallID, centerOffset: centerOffset,
                width: width, height: height, sillHeight: sillHeight
            )
            return adding(request, to: plan)
        case .move(let ref, let centerOffset):
            return moving(ref, toCenter: centerOffset, in: plan)
        case .resize(let ref, let width, let anchor):
            return resizing(ref, to: width, anchor: anchor, in: plan)
        case .setHeight(let ref, let meters):
            return settingHeight(ref, to: meters, in: plan)
        case .setSillHeight(let ref, let meters):
            return settingSillHeight(ref, to: meters, in: plan)
        case .delete(let ref):
            return deleting(ref, from: plan)
        case .flipDoorSwing(let doorID, let flip):
            return flippingSwing(ofDoor: doorID, flip, in: plan)
        }
    }

    // MARK: Add

    private struct NewFeature {
        var kind: FloorPlan.WallFeature.Kind
        var id: UUID
        var wallID: UUID
        var centerOffset: Double
        var width: Double
        var height: Double
        var sillHeight: Double
    }

    private static func adding(_ new: NewFeature, to plan: FloorPlan) -> Result<FloorPlan, PlanEditFailure> {
        guard let wall = plan.wall(id: new.wallID) else { return .failure(.wallNotFound) }
        if let failure = valueFailure(new.centerOffset, .position)
            ?? valueFailure(new.width, .featureWidth)
            ?? valueFailure(new.height, .featureHeight)
            ?? valueFailure(new.sillHeight, .sillHeight) {
            return .failure(failure)
        }
        if new.kind == .door, new.sillHeight != 0 { return .failure(.valueOutOfRange(.sillHeight)) }
        guard !isUsed(new.id, in: plan) else {
            return .failure(.invalidResult("The id is used by more than one element."))
        }
        guard PlanGeometry.direction(from: wall.start, to: wall.end) != nil else {
            let name = PlanElementNaming.wallName(wall.id, in: plan)
            return .failure(.wallTooShort(wallID: wall.id, wallName: name))
        }
        let start = PlanEditGeometry.point(atOffset: new.centerOffset - new.width / 2, along: wall)
        let end = PlanEditGeometry.point(atOffset: new.centerOffset + new.width / 2, along: wall)
        var result = plan
        switch new.kind {
        case .door:
            result.doors.append(FloorPlan.Door(
                id: new.id, wallID: wall.id, start: start, end: end, height: new.height
            ))
        case .window:
            result.windows.append(FloorPlan.Window(
                id: new.id, wallID: wall.id, start: start, end: end,
                height: new.height, sillHeight: new.sillHeight
            ))
        case .opening:
            result.openings.append(FloorPlan.Opening(
                id: new.id, wallID: wall.id, start: start, end: end,
                height: new.height, sillHeight: new.sillHeight
            ))
        }
        return .success(result)
    }

    private static func isUsed(_ id: UUID, in plan: FloorPlan) -> Bool {
        plan.rooms.contains { $0.id == id }
            || plan.walls.contains { $0.id == id }
            || plan.wallFeatures.contains { $0.id == id }
            || plan.objects.contains { $0.id == id }
    }

    // MARK: Position and width

    private static func moving(
        _ ref: PlanFeatureRef,
        toCenter centerOffset: Double,
        in plan: FloorPlan
    ) -> Result<FloorPlan, PlanEditFailure> {
        attachedFeature(ref, in: plan).flatMap { feature, wall in
            if let failure = valueFailure(centerOffset, .position) { return .failure(failure) }
            return .success(placing(feature, on: wall, center: centerOffset, width: feature.length, in: plan))
        }
    }

    private static func resizing(
        _ ref: PlanFeatureRef,
        to width: Double,
        anchor: PlanFeatureAnchor,
        in plan: FloorPlan
    ) -> Result<FloorPlan, PlanEditFailure> {
        attachedFeature(ref, in: plan).flatMap { feature, wall in
            if let failure = valueFailure(width, .featureWidth) { return .failure(failure) }
            let extent = PlanEditGeometry.extent(of: feature, on: wall)
            let center: Double = switch anchor {
            case .center: extent.center
            case .nearWallStart: extent.lower + width / 2
            case .nearWallEnd: extent.upper - width / 2
            }
            return .success(placing(feature, on: wall, center: center, width: width, in: plan))
        }
    }

    /// The plan with the feature on the wall's line at `center`, running the same way
    /// along the wall as before (the swing of a door depends on it).
    private static func placing(
        _ feature: FloorPlan.WallFeature,
        on wall: FloorPlan.Wall,
        center: Double,
        width: Double,
        in plan: FloorPlan
    ) -> FloorPlan {
        let runsForward = PlanEditGeometry.offset(of: feature.end, along: wall)
            >= PlanEditGeometry.offset(of: feature.start, along: wall)
        let half: Double = runsForward ? width / 2 : -width / 2
        var placed = feature
        placed.start = PlanEditGeometry.point(atOffset: center - half, along: wall)
        placed.end = PlanEditGeometry.point(atOffset: center + half, along: wall)
        return replacing(placed, in: plan)
    }

    // MARK: Heights

    private static func settingHeight(
        _ ref: PlanFeatureRef,
        to meters: Double,
        in plan: FloorPlan
    ) -> Result<FloorPlan, PlanEditFailure> {
        attachedFeature(ref, in: plan).flatMap { feature, _ in
            if let failure = valueFailure(meters, .featureHeight) { return .failure(failure) }
            var changed = feature
            changed.height = meters
            return .success(replacing(changed, in: plan))
        }
    }

    private static func settingSillHeight(
        _ ref: PlanFeatureRef,
        to meters: Double,
        in plan: FloorPlan
    ) -> Result<FloorPlan, PlanEditFailure> {
        attachedFeature(ref, in: plan).flatMap { feature, _ in
            guard feature.kind != .door else {
                return .failure(.notSupported("A door starts at the floor, so it has no sill height."))
            }
            if let failure = valueFailure(meters, .sillHeight) { return .failure(failure) }
            var changed = feature
            changed.sillHeight = meters
            return .success(replacing(changed, in: plan))
        }
    }

    // MARK: Delete and swing

    private static func deleting(
        _ ref: PlanFeatureRef,
        from plan: FloorPlan
    ) -> Result<FloorPlan, PlanEditFailure> {
        guard find(ref, in: plan) != nil else { return .failure(.featureNotFound) }
        var result = plan
        switch ref.kind {
        case .door: result.doors.removeAll { $0.id == ref.id }
        case .window: result.windows.removeAll { $0.id == ref.id }
        case .opening: result.openings.removeAll { $0.id == ref.id }
        }
        return .success(result)
    }

    private static func flippingSwing(
        ofDoor doorID: UUID,
        _ flip: DoorSwingFlip,
        in plan: FloorPlan
    ) -> Result<FloorPlan, PlanEditFailure> {
        attachedFeature(PlanFeatureRef(kind: .door, id: doorID), in: plan).map { _, _ in
            var result = plan
            result.doors = plan.doors.map { door in
                guard door.id == doorID else { return door }
                var changed = door
                changed.swing = flipped(door.swing ?? PlanFeatureDefaults.doorSwing, flip)
                return changed
            }
            return result
        }
    }

    private static func flipped(_ swing: DoorSwing, _ flip: DoorSwingFlip) -> DoorSwing {
        var result = swing
        switch flip {
        case .side: result.side = swing.side == .left ? .right : .left
        case .hinge: result.hinge = swing.hinge == .start ? .end : .start
        }
        return result
    }

    // MARK: Lookup and replacement

    private static func find(_ ref: PlanFeatureRef, in plan: FloorPlan) -> FloorPlan.WallFeature? {
        plan.wallFeatures.first { $0.kind == ref.kind && $0.id == ref.id }
    }

    /// The feature with its wall. Every operation but delete needs both.
    private static func attachedFeature(
        _ ref: PlanFeatureRef,
        in plan: FloorPlan
    ) -> Result<(FloorPlan.WallFeature, FloorPlan.Wall), PlanEditFailure> {
        guard let feature = find(ref, in: plan) else { return .failure(.featureNotFound) }
        guard let wallID = feature.wallID, let wall = plan.wall(id: wallID),
              PlanGeometry.direction(from: wall.start, to: wall.end) != nil
        else {
            let name = PlanElementNaming.featureName(ref.kind)
            return .failure(.notSupported(
                "This \(name) is not attached to a wall. Delete it and add a new one."
            ))
        }
        return .success((feature, wall))
    }

    /// The plan with the stored element of `feature` taking its ends and heights.
    private static func replacing(_ feature: FloorPlan.WallFeature, in plan: FloorPlan) -> FloorPlan {
        var result = plan
        switch feature.kind {
        case .door:
            result.doors = plan.doors.map { door in
                guard door.id == feature.id else { return door }
                var changed = door
                changed.start = feature.start
                changed.end = feature.end
                changed.height = feature.height
                return changed
            }
        case .window:
            result.windows = plan.windows.map { window in
                guard window.id == feature.id else { return window }
                var changed = window
                changed.start = feature.start
                changed.end = feature.end
                changed.height = feature.height
                changed.sillHeight = feature.sillHeight
                return changed
            }
        case .opening:
            result.openings = plan.openings.map { opening in
                guard opening.id == feature.id else { return opening }
                var changed = opening
                changed.start = feature.start
                changed.end = feature.end
                changed.height = feature.height
                changed.sillHeight = feature.sillHeight
                return changed
            }
        }
        return result
    }

    private static func valueFailure(_ value: Double, _ quantity: PlanEditQuantity) -> PlanEditFailure? {
        guard value.isFinite else { return .valueNotFinite(quantity) }
        return quantity.allowedRange.contains(value) ? nil : .valueOutOfRange(quantity)
    }
}

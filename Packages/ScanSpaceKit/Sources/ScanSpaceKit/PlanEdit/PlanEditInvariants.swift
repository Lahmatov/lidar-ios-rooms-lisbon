import Foundation

/// What must hold after every edit of the plan (docs/adr/0006). `PlanEditEngine` runs
/// these checks on the result of every operation and refuses the operation when one
/// fails, so `PlanWallEditor` and `PlanFeatureEditor` cannot hand out a broken plan.
///
/// **The locking rule.** A lock is a check, not a constraint to solve: the operation is
/// worked out as if there were no locks, and it is refused when afterwards a locked wall
/// is gone or its length differs from the locked length by more than
/// `PlanEditLimits.lockTolerance`. The only operations that may change a locked wall's
/// length or lock are the ones that name that wall on purpose: `setLength`, `setLock`
/// and `deleteWall`.
public enum PlanEditInvariants {
    /// - Returns: `nil` when `after` may replace `before`, else why not.
    public static func failure(
        before: PlanEditState,
        after: PlanEditState,
        operation: PlanEditOperation
    ) -> PlanEditFailure? {
        if let failure = sizeFailure(after.plan) { return failure }
        if let failure = numberFailure(before: before.plan, after: after.plan) { return failure }
        if let failure = wallFailure(before: before.plan, after: after.plan) { return failure }
        if let failure = roomFailure(before: before.plan, after: after.plan) { return failure }
        if let failure = lockFailure(before: before, after: after, operation: operation) { return failure }
        if let failure = featureFailure(before: before.plan, after: after.plan, operation: operation) {
            return failure
        }
        return validatorFailure(before: before.plan, after: after.plan)
    }

    // MARK: Size

    private static func sizeFailure(_ plan: FloorPlan) -> PlanEditFailure? {
        guard plan.elementCount <= FloorPlanCodec.maxElementCount else { return .tooManyElements }
        for room in plan.rooms where room.polygon.count > FloorPlanCodec.maxPolygonPoints {
            return .tooManyElements
        }
        return nil
    }

    // MARK: Numbers

    private static func isUsable(_ point: PlanPoint) -> Bool {
        point.x.isFinite && point.z.isFinite
            && abs(point.x) <= PlanEditLimits.maximumCoordinate
            && abs(point.z) <= PlanEditLimits.maximumCoordinate
    }

    /// Every changed element has finite coordinates near the plan. Elements the edit did
    /// not touch are not checked, so a scan with an odd value stays editable elsewhere.
    private static func numberFailure(before: FloorPlan, after: FloorPlan) -> PlanEditFailure? {
        for wall in after.walls where before.wall(id: wall.id) != wall {
            guard isUsable(wall.start), isUsable(wall.end) else { return .valueOutOfRange(.position) }
            guard wall.height.isFinite else { return .valueNotFinite(.wallHeight) }
            guard wall.thickness.isFinite else { return .valueNotFinite(.wallThickness) }
        }
        let oldFeatures = before.wallFeatures
        for feature in after.wallFeatures where !oldFeatures.contains(feature) {
            guard isUsable(feature.start), isUsable(feature.end) else { return .valueOutOfRange(.position) }
            guard feature.height.isFinite else { return .valueNotFinite(.featureHeight) }
            guard feature.sillHeight.isFinite else { return .valueNotFinite(.sillHeight) }
        }
        for room in after.rooms where before.room(id: room.id) != room {
            for corner in room.polygon {
                guard isUsable(corner) else { return .valueOutOfRange(.position) }
            }
        }
        return nil
    }

    // MARK: Walls

    /// No changed wall is shorter than the shortest wall the editor allows.
    private static func wallFailure(before: FloorPlan, after: FloorPlan) -> PlanEditFailure? {
        for wall in after.walls where before.wall(id: wall.id) != wall {
            if wall.length < PlanEditLimits.wallLengthRange.lowerBound {
                return .wallTooShort(wallID: wall.id, wallName: PlanElementNaming.wallName(wall.id, in: after))
            }
        }
        return nil
    }

    // MARK: Rooms

    /// Every changed or new room outline is a simple polygon with a usable area.
    private static func roomFailure(before: FloorPlan, after: FloorPlan) -> PlanEditFailure? {
        for room in after.rooms where before.room(id: room.id)?.polygon != room.polygon {
            let isSound = PlanEditGeometry.isSimple(room.polygon) && room.area >= PlanEditLimits.minimumRoomArea
            if !isSound {
                return .roomOutlineInvalid(roomName: PlanElementNaming.roomName(room.id, in: after))
            }
        }
        return nil
    }

    // MARK: Locks

    private static func lockFailure(
        before: PlanEditState,
        after: PlanEditState,
        operation: PlanEditOperation
    ) -> PlanEditFailure? {
        let named = explicitlyNamedWall(of: operation)
        // No lock may be lost or changed by an operation that does not name its wall.
        for lock in before.locks where lock.wallID != named {
            guard let wall = after.plan.wall(id: lock.wallID),
                  after.lock(forWall: lock.wallID) == lock,
                  abs(wall.length - lock.lengthMeters) <= PlanEditLimits.lockTolerance
            else {
                return .lockedLength(
                    wallID: lock.wallID,
                    wallName: PlanElementNaming.wallName(lock.wallID, in: before.plan)
                )
            }
        }
        // Every lock that is stored holds: its wall exists and has the locked length.
        guard after.locks.count <= PlanEditLimits.maxLocks else { return .tooManyElements }
        for lock in after.locks {
            guard let wall = after.plan.wall(id: lock.wallID) else {
                return .invalidResult("A locked wall is missing.")
            }
            guard lock.lengthMeters.isFinite,
                  abs(wall.length - lock.lengthMeters) <= PlanEditLimits.lockTolerance
            else {
                return .lockedLength(
                    wallID: lock.wallID,
                    wallName: PlanElementNaming.wallName(lock.wallID, in: after.plan)
                )
            }
        }
        return nil
    }

    /// The wall whose length or lock the operation changes on purpose.
    private static func explicitlyNamedWall(of operation: PlanEditOperation) -> UUID? {
        guard case .wall(let wallOperation) = operation else { return nil }
        switch wallOperation {
        case .setLength(let wallID, _, _, _): return wallID
        case .setLock(let wallID, _): return wallID
        case .deleteWall(let wallID, _): return wallID
        case .moveAlongNormal, .moveCorner, .setHeight, .setThickness, .addWall: return nil
        }
    }

    // MARK: Validator

    /// The edit adds no `FloorPlanValidator` issue. Issues the plan already had (a scan
    /// can come with some) do not block editing.
    private static func validatorFailure(before: FloorPlan, after: FloorPlan) -> PlanEditFailure? {
        let existing = FloorPlanValidator.issues(in: before)
        for issue in FloorPlanValidator.issues(in: after) where !existing.contains(issue) {
            return .invalidResult(issue.message)
        }
        return nil
    }
}

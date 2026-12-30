import Foundation

/// Wall and room edits of the plan editor (Phase 9, docs/adr/0006): lengths, moves,
/// corners, new and deleted walls, room splits and merges, locks.
///
/// Pure: the same operation on the same state always gives the same result, and new ids
/// come from the caller. The editor checks what it is asked for (ids, numbers, ranges) but
/// not what comes out: `PlanEditEngine` runs `PlanEditInvariants` on every result (locks,
/// room outlines, wall lengths, features, validator). Locks are ignored here on purpose; an
/// edit that would break one is worked out and then refused.
///
/// One file per group of operations: `+Length`, `+Move`, `+AddWall`, `+DeleteWall`.
/// `PlanTopology` finds what is joined to a wall.
enum PlanWallEditor {
    static func apply(
        _ operation: PlanWallOperation,
        to state: PlanEditState
    ) -> Result<PlanEditCandidate, PlanEditFailure> {
        do throws(PlanEditFailure) {
            return .success(try candidate(for: operation, in: state))
        } catch {
            return .failure(error)
        }
    }

    private static func candidate(
        for operation: PlanWallOperation,
        in state: PlanEditState
    ) throws(PlanEditFailure) -> PlanEditCandidate {
        switch operation {
        case .setLength(let wallID, let meters, let movingEnd, let lock):
            return try setLength(of: wallID, to: meters, movingEnd: movingEnd, lock: lock, in: state)
        case .setLock(let wallID, let isLocked):
            return try setLock(of: wallID, isLocked: isLocked, in: state)
        case .moveAlongNormal(let wallID, let meters):
            return try moveAlongNormal(wallID, by: meters, in: state)
        case .moveCorner(let wallID, let end, let position):
            return try moveCorner(of: wallID, at: end, to: position, in: state)
        case .setHeight(let wallIDs, let meters):
            return try setHeight(of: wallIDs, to: meters, in: state)
        case .setThickness(let wallIDs, let meters):
            return try setThickness(of: wallIDs, to: meters, in: state)
        case .addWall(let id, let start, let end, let thickness, let height, let newRoomID):
            // The room is assigned when the wall is placed.
            let wall = FloorPlan.Wall(
                id: id, roomID: nil, start: start, end: end, thickness: thickness, height: height
            )
            return try addWall(wall, newRoomID: newRoomID, in: state)
        case .deleteWall(let wallID, let confirmsOuterWall):
            return try deleteWall(wallID, confirmsOuterWall: confirmsOuterWall, in: state)
        }
    }

    // MARK: Lock, height, thickness

    private static func setLock(
        of wallID: UUID,
        isLocked: Bool,
        in state: PlanEditState
    ) throws(PlanEditFailure) -> PlanEditCandidate {
        guard let wall = state.plan.wall(id: wallID) else { throw PlanEditFailure.wallNotFound }
        guard isLocked else { return PlanEditCandidate(state: state.settingLock(nil, forWall: wallID)) }
        // A lock outside the range could not be read back from the file.
        try validate(wall.length, as: .wallLength)
        let lock = WallLengthLock(wallID: wallID, lengthMeters: wall.length)
        return PlanEditCandidate(state: state.settingLock(lock, forWall: wallID))
    }

    private static func setHeight(
        of wallIDs: [UUID],
        to meters: Double,
        in state: PlanEditState
    ) throws(PlanEditFailure) -> PlanEditCandidate {
        try validate(meters, as: .wallHeight)
        return try changingWalls(wallIDs, in: state) { $0.height = meters }
    }

    private static func setThickness(
        of wallIDs: [UUID],
        to meters: Double,
        in state: PlanEditState
    ) throws(PlanEditFailure) -> PlanEditCandidate {
        try validate(meters, as: .wallThickness)
        return try changingWalls(wallIDs, in: state) { $0.thickness = meters }
    }

    /// The same change on every listed wall; nothing changes when one of them is unknown.
    private static func changingWalls(
        _ wallIDs: [UUID],
        in state: PlanEditState,
        change: (inout FloorPlan.Wall) -> Void
    ) throws(PlanEditFailure) -> PlanEditCandidate {
        var edited = state
        for wallID in wallIDs {
            guard let index = edited.plan.walls.firstIndex(where: { $0.id == wallID }) else {
                throw PlanEditFailure.wallNotFound
            }
            change(&edited.plan.walls[index])
        }
        return PlanEditCandidate(state: edited)
    }

    // MARK: Checks

    /// Refuses NaN, infinity and values outside `PlanEditQuantity.allowedRange`.
    static func validate(_ value: Double, as quantity: PlanEditQuantity) throws(PlanEditFailure) {
        guard value.isFinite else { throw PlanEditFailure.valueNotFinite(quantity) }
        guard quantity.allowedRange.contains(value) else { throw PlanEditFailure.valueOutOfRange(quantity) }
    }

    static func validate(_ point: PlanPoint) throws(PlanEditFailure) {
        try validate(point.x, as: .position)
        try validate(point.z, as: .position)
    }

    static func wallTooShort(_ wallID: UUID, in plan: FloorPlan) -> PlanEditFailure {
        .wallTooShort(wallID: wallID, wallName: PlanElementNaming.wallName(wallID, in: plan))
    }

    /// Refuses a wall that was pushed past its other end. Its length alone would look
    /// fine afterwards, but the room would be turned inside out.
    static func checkNoWallIsReversed(from before: FloorPlan, to after: FloorPlan) throws(PlanEditFailure) {
        for (old, new) in zip(before.walls, after.walls) where old != new {
            let direction = PlanGeometry.dot(old.end - old.start, new.end - new.start)
            let hadLength = old.length > PlanTopology.motionNoise
            if hadLength, direction <= 0 { throw wallTooShort(new.id, in: after) }
        }
    }

    /// Refuses a room outline that was turned inside out: still a simple polygon, but with
    /// its corners running the other way round.
    static func checkNoRoomIsReversed(from before: FloorPlan, to after: FloorPlan) throws(PlanEditFailure) {
        for (old, new) in zip(before.rooms, after.rooms) where old.polygon != new.polygon {
            let areas = PlanGeometry.signedArea(of: old.polygon) * PlanGeometry.signedArea(of: new.polygon)
            if areas < 0 {
                throw PlanEditFailure.roomOutlineInvalid(roomName: PlanElementNaming.roomName(new.id, in: after))
            }
        }
    }
}

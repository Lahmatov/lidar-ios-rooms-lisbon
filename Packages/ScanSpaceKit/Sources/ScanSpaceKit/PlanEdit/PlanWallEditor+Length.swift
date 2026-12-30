import Foundation

// Typing a wall length.
extension PlanWallEditor {
    /// The moving end slides along the wall's own line until the wall is `meters` long.
    ///
    /// Walls joined there that run in the same direction get their joined end moved. Every
    /// other wall there (also one the moving end is only attached to) is carried along as a
    /// whole, with its twins, so it keeps its direction and length; what is joined or
    /// attached to a carried wall has that end moved by the same distance and stretches. A
    /// right-angled room stays right-angled. The edit goes no further than that: a wall that
    /// continues a carried wall in a straight line turns.
    static func setLength(
        of wallID: UUID,
        to meters: Double,
        movingEnd: PlanWallEnd,
        lock: Bool,
        in state: PlanEditState
    ) throws(PlanEditFailure) -> PlanEditCandidate {
        let topology = PlanTopology(plan: state.plan)
        guard let index = topology.wallIndex(id: wallID) else { throw PlanEditFailure.wallNotFound }
        try validate(meters, as: .wallLength)
        guard let direction = topology.direction(ofWall: index) else { throw wallTooShort(wallID, in: state.plan) }

        let newLock = lock ? WallLengthLock(wallID: wallID, lengthMeters: meters) : nil
        let lockedState = state.settingLock(newLock, forWall: wallID)
        // Confirming the length a wall already has must not move anything by a rounding error.
        guard abs(state.plan.walls[index].length - meters) > PlanTopology.motionNoise else {
            return PlanEditCandidate(state: lockedState)
        }

        let moving = PlanWallEndRef(wall: index, end: movingEnd)
        let fixed = topology.position(of: PlanWallEndRef(wall: index, end: movingEnd.opposite))
        let outwards: Double = movingEnd == .end ? meters : -meters
        let shift = PlanShift(from: topology.position(of: moving), to: fixed + direction * outwards)
        let moves = lengthMoves(of: moving, along: direction, by: shift, in: topology)
        let plan = topology.applying(moves)
        try checkNoWallIsReversed(from: state.plan, to: plan)
        try checkNoRoomIsReversed(from: state.plan, to: plan)
        return PlanEditCandidate(state: PlanEditState(plan: plan, locks: lockedState.locks))
    }

    private static func lengthMoves(
        of moving: PlanWallEndRef,
        along direction: PlanPoint,
        by shift: PlanShift,
        in topology: PlanTopology
    ) -> PlanNodeMoves {
        // The edited wall and the same end of its twins.
        var slidingEnds = [moving]
        for twin in topology.twins(of: moving.wall) {
            if let end = topology.end(ofWall: twin, beside: shift.from, along: direction) {
                slidingEnds.append(PlanWallEndRef(wall: twin, end: end))
            }
        }
        let slidingWalls = Set(slidingEnds.map(\.wall))

        var moves = PlanNodeMoves()
        var pinnedWalls = Set<Int>()
        for ref in slidingEnds {
            moves.shift(topology.joint(at: topology.position(of: ref)), by: shift, in: topology)
            // The corner at the other end stays, or the wall would not get the typed length.
            let fixedEnd = PlanWallEndRef(wall: ref.wall, end: ref.end.opposite)
            let joint = topology.joint(at: topology.position(of: fixedEnd))
            moves.pin(joint, in: topology)
            pinnedWalls.formUnion(joint.ends.map(\.wall))
        }

        var carried: [Int] = []
        for ref in slidingEnds {
            let corner = topology.position(of: ref)
            let joined = topology.joint(at: corner).ends.map(\.wall) + topology.hosts(of: corner)
            for wall in joined where !slidingWalls.contains(wall) && !carried.contains(wall) {
                if !topology.runs(wall: wall, along: direction) { carried.append(wall) }
            }
        }
        let carriedPartitions = topology.partition(of: carried) { wall in
            !slidingWalls.contains(wall) && !pinnedWalls.contains(wall)
        }
        for wall in carriedPartitions {
            moves.shift(topology.joint(alongWall: wall), by: shift, in: topology)
        }
        return moves
    }
}

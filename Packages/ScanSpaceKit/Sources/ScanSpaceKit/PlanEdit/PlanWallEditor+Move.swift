import Foundation

// Dragging a wall sideways and dragging a corner.
extension PlanWallEditor {
    // MARK: Whole wall

    /// Moves the wall and all copies of its partition sideways. Joined and attached walls
    /// slide their end along their own line to the moved wall, so they never turn; the
    /// moved wall itself changes its length only where such a wall is not perpendicular.
    static func moveAlongNormal(
        _ wallID: UUID,
        by meters: Double,
        in state: PlanEditState
    ) throws(PlanEditFailure) -> PlanEditCandidate {
        let topology = PlanTopology(plan: state.plan)
        guard let index = topology.wallIndex(id: wallID) else { throw PlanEditFailure.wallNotFound }
        try validate(meters, as: .position)
        guard let direction = topology.direction(ofWall: index) else { throw wallTooShort(wallID, in: state.plan) }
        guard meters != 0 else { return PlanEditCandidate(state: state) }

        let motion = PlanGeometry.normal(of: direction, side: .right) * meters
        let partition = topology.partition(of: [index])
        var moves = PlanNodeMoves()
        var translations: [Int: PlanPoint] = [:]
        for wall in partition {
            guard let wallDirection = topology.direction(ofWall: wall) else { continue }
            let slide = PlanWallSlide(
                topology: topology, wall: wall, direction: wallDirection, motion: motion, movedWalls: Set(partition)
            )
            try slide.addMoves(to: &moves)
            translations[wall] = motion
        }
        let plan = topology.applying(moves, translations: translations)
        try checkNoWallIsReversed(from: state.plan, to: plan)
        try checkNoRoomIsReversed(from: state.plan, to: plan)
        return PlanEditCandidate(state: PlanEditState(plan: plan, locks: state.locks))
    }

    // MARK: Corner

    /// Moves every wall end and room corner at the wall's end to `position`. The same corner
    /// of the other copy of a partition moves by the same distance, so the two copies stay
    /// parallel and a door on one keeps cutting both.
    static func moveCorner(
        of wallID: UUID,
        at end: PlanWallEnd,
        to position: PlanPoint,
        in state: PlanEditState
    ) throws(PlanEditFailure) -> PlanEditCandidate {
        let topology = PlanTopology(plan: state.plan)
        guard let index = topology.wallIndex(id: wallID) else { throw PlanEditFailure.wallNotFound }
        try validate(position)
        let corner = topology.position(of: PlanWallEndRef(wall: index, end: end))
        guard corner != position else { return PlanEditCandidate(state: state) }

        var moves = PlanNodeMoves()
        let joint = topology.joint(at: corner)
        gather(joint, at: position, in: &moves)
        let vector = position - corner
        for wall in joint.ends.map(\.wall) {
            guard let direction = topology.direction(ofWall: wall) else { continue }
            for twin in topology.twins(of: wall) {
                guard let twinEnd = topology.end(ofWall: twin, beside: corner, along: direction) else { continue }
                let twinCorner = topology.position(of: PlanWallEndRef(wall: twin, end: twinEnd))
                gather(topology.joint(at: twinCorner), at: twinCorner + vector, in: &moves)
            }
        }
        let plan = topology.applying(moves)
        try checkNoRoomIsReversed(from: state.plan, to: plan)
        return PlanEditCandidate(state: PlanEditState(plan: plan, locks: state.locks))
    }

    private static func gather(_ joint: PlanJoint, at position: PlanPoint, in moves: inout PlanNodeMoves) {
        for ref in joint.ends { moves.move(ref, to: position) }
        for ref in joint.corners { moves.move(ref, to: position) }
    }
}

/// One wall that moves sideways, and how the walls and room corners on it follow.
private struct PlanWallSlide {
    /// A wall that ends on the moved wall, or on which the moved wall ends.
    struct Neighbour {
        var position: PlanPoint
        var direction: PlanPoint
        /// How far that point slides along the neighbour's own line.
        var shift: PlanPoint
    }

    var topology: PlanTopology
    var wall: Int
    var direction: PlanPoint
    /// The move of the wall's line.
    var motion: PlanPoint
    /// All walls that move as a whole.
    var movedWalls: Set<Int>

    func addMoves(to moves: inout PlanNodeMoves) throws(PlanEditFailure) {
        let joint = topology.joint(alongWall: wall)
        var neighbours: [Neighbour] = []
        for ref in joint.ends where !movedWalls.contains(ref.wall) {
            let joined = try makeNeighbour(at: ref)
            moves.move(ref, to: joined.position + joined.shift)
            neighbours.append(joined)
        }
        neighbours += hostNeighbours()
        for end in PlanWallEnd.allCases {
            let ref = PlanWallEndRef(wall: wall, end: end)
            moves.move(ref, to: topology.position(of: ref) + ownShift(at: end, neighbours: neighbours))
        }
        for ref in joint.corners {
            moves.move(ref, to: topology.position(of: ref) + cornerShift(of: ref, neighbours: neighbours))
        }
    }

    /// The vector along `line` that reaches the moved line of the wall; `nil` for a line
    /// that runs along the wall and never reaches it.
    private func shift(along line: PlanPoint) -> PlanPoint? {
        guard abs(FloorPlanMapper.cross(line, direction)) >= PlanTopology.parallelCross else { return nil }
        let normal = PlanGeometry.normal(of: direction, side: .right)
        return line * (PlanGeometry.dot(motion, normal) / PlanGeometry.dot(line, normal))
    }

    private func makeNeighbour(at ref: PlanWallEndRef) throws(PlanEditFailure) -> Neighbour {
        let place = topology.position(of: ref)
        guard let line = topology.direction(ofWall: ref.wall) else {
            return Neighbour(position: place, direction: .zero, shift: motion)
        }
        guard let slide = shift(along: line) else {
            let plan = topology.plan
            let name = PlanElementNaming.wallName(plan.walls[wall].id, in: plan)
            let other = PlanElementNaming.wallName(plan.walls[ref.wall].id, in: plan)
            throw PlanEditFailure.notSupported(
                "\(name) continues straight into \(other). Move the corner instead, or delete one of the two walls."
            )
        }
        return Neighbour(position: place, direction: line, shift: slide)
    }

    /// The walls the moved wall's own ends are attached to. They stay; the end slides
    /// along them.
    private func hostNeighbours() -> [Neighbour] {
        PlanWallEnd.allCases.flatMap { end -> [Neighbour] in
            let place = topology.position(of: PlanWallEndRef(wall: wall, end: end))
            return topology.hosts(of: place).compactMap { host -> Neighbour? in
                guard !movedWalls.contains(host), let line = topology.direction(ofWall: host),
                      let slide = shift(along: line)
                else { return nil }
                return Neighbour(position: place, direction: line, shift: slide)
            }
        }
    }

    /// The wall reaches as far as the neighbour that takes it furthest, so that neighbours
    /// of different directions at one corner all still end on it.
    private func ownShift(at end: PlanWallEnd, neighbours: [Neighbour]) -> PlanPoint {
        let place = topology.position(of: PlanWallEndRef(wall: wall, end: end))
        let outwards: Double = end == .end ? 1 : -1
        let shifts = neighbours.filter { PlanTopology.isJoined($0.position, place) }.map(\.shift)
        let furthest = shifts.max { first, second in
            PlanGeometry.dot(first, direction) * outwards < PlanGeometry.dot(second, direction) * outwards
        }
        return furthest ?? motion
    }

    /// A room corner follows the neighbour that runs along the outline edge leaving the wall.
    /// Without one it stays with the wall's own end, or, on the middle of the wall, slides
    /// along that edge.
    private func cornerShift(of ref: PlanRoomCornerRef, neighbours: [Neighbour]) -> PlanPoint {
        let place = topology.position(of: ref)
        let joined = neighbours.filter { PlanTopology.isJoined($0.position, place) }
        let edge = leavingEdge(at: ref)
        if let edge {
            let along = joined.max { first, second in
                abs(PlanGeometry.dot(first.direction, edge)) < abs(PlanGeometry.dot(second.direction, edge))
            }
            if let along, abs(PlanGeometry.dot(along.direction, edge)) > FloorPlanMapper.parallelDotThreshold {
                return along.shift
            }
        }
        for end in PlanWallEnd.allCases {
            let ownEnd = topology.position(of: PlanWallEndRef(wall: wall, end: end))
            if PlanTopology.isJoined(ownEnd, place) { return ownShift(at: end, neighbours: neighbours) }
        }
        if let first = joined.first { return first.shift }
        return edge.flatMap { shift(along: $0) } ?? motion
    }

    /// Direction of the outline edge at the corner that runs along the wall least; `nil`
    /// when both edges run along it.
    private func leavingEdge(at ref: PlanRoomCornerRef) -> PlanPoint? {
        let polygon = topology.plan.rooms[ref.room].polygon
        let corner = polygon[ref.corner]
        let others = [
            polygon[(ref.corner + polygon.count - 1) % polygon.count],
            polygon[(ref.corner + 1) % polygon.count],
        ]
        let edges = others.compactMap { PlanGeometry.direction(from: corner, to: $0) }
        let steepest = edges.max { first, second in
            abs(FloorPlanMapper.cross(first, direction)) < abs(FloorPlanMapper.cross(second, direction))
        }
        guard let steepest, shift(along: steepest) != nil else { return nil }
        return steepest
    }
}

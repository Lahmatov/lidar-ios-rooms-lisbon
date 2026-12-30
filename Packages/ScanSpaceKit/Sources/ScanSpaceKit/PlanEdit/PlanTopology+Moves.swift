import Foundation

/// The move of one point. Points at exactly `from` land exactly on `to`; others next to
/// it are moved by the same vector.
struct PlanShift: Equatable, Sendable {
    var from: PlanPoint
    var to: PlanPoint

    var vector: PlanPoint { to - from }

    func applied(to point: PlanPoint) -> PlanPoint {
        point == from ? to : point + vector
    }
}

/// New positions of wall ends and room corners. The first position given to a point
/// counts; later ones are ignored, so an edit records its most important moves first.
struct PlanNodeMoves: Equatable, Sendable {
    private(set) var ends: [PlanWallEndRef: PlanPoint] = [:]
    private(set) var corners: [PlanRoomCornerRef: PlanPoint] = [:]

    mutating func move(_ ref: PlanWallEndRef, to position: PlanPoint) {
        guard ends[ref] == nil else { return }
        ends[ref] = position
    }

    mutating func move(_ ref: PlanRoomCornerRef, to position: PlanPoint) {
        guard corners[ref] == nil else { return }
        corners[ref] = position
    }

    /// Moves everything in the joint by the same vector.
    mutating func shift(_ joint: PlanJoint, by shift: PlanShift, in topology: PlanTopology) {
        for ref in joint.ends { move(ref, to: shift.applied(to: topology.position(of: ref))) }
        for ref in joint.corners { move(ref, to: shift.applied(to: topology.position(of: ref))) }
    }

    /// Everything in the joint stays where it is, whatever is moved later.
    mutating func pin(_ joint: PlanJoint, in topology: PlanTopology) {
        for ref in joint.ends { move(ref, to: topology.position(of: ref)) }
        for ref in joint.corners { move(ref, to: topology.position(of: ref)) }
    }
}

/// How the doors, windows and openings of a wall follow it.
private enum PlanFeatureMotion {
    case translation(PlanPoint)
    /// The wall turned: a feature keeps its distance to `oldAnchor` along the wall, which
    /// is now `newAnchor`.
    case turn(oldAnchor: PlanPoint, oldDirection: PlanPoint, newAnchor: PlanPoint, newDirection: PlanPoint)

    func applied(to point: PlanPoint) -> PlanPoint {
        switch self {
        case .translation(let vector):
            return point + vector
        case .turn(let oldAnchor, let oldDirection, let newAnchor, let newDirection):
            return newAnchor + newDirection * PlanGeometry.dot(point - oldAnchor, oldDirection)
        }
    }
}

// Carrying out the moves of an edit.
extension PlanTopology {
    /// Smaller changes of a position (metres) are rounding, no change.
    static let motionNoise: Double = 1e-9

    /// The plan with the moves carried out:
    ///
    /// - what is attached to the middle of a wall that turns keeps its fraction along it;
    /// - features move with a wall that moves as a whole. On a wall whose one end moved they
    ///   keep their distance to the other end: on the same line they stay where they are, on
    ///   a turned wall they are put onto the new line.
    ///
    /// - Parameter translations: walls (by index) whose features move by a given vector
    ///   although the two ends of the wall do not move by the same one.
    func applying(_ moves: PlanNodeMoves, translations: [Int: PlanPoint] = [:]) -> FloorPlan {
        let allMoves = addingAttachments(ofTurnedWallsIn: moves)
        var edited = plan
        for index in plan.walls.indices {
            edited.walls[index] = movedWall(index, moves: allMoves)
        }
        let movedRooms = Set(allMoves.corners.keys.map(\.room))
        for room in movedRooms {
            let polygon = plan.rooms[room].polygon.enumerated().map { corner, position in
                allMoves.corners[PlanRoomCornerRef(room: room, corner: corner)] ?? position
            }
            edited.rooms[room].polygon = PlanTopology.withoutRepeatedCorners(polygon, comparedWith: plan.rooms[room].polygon)
        }
        return movingFeatures(of: edited, translations: translations)
    }

    private func movedWall(_ index: Int, moves: PlanNodeMoves) -> FloorPlan.Wall {
        var wall = plan.walls[index]
        wall.start = moves.ends[PlanWallEndRef(wall: index, end: .start)] ?? wall.start
        wall.end = moves.ends[PlanWallEndRef(wall: index, end: .end)] ?? wall.end
        return wall
    }

    /// Two corners that were next to each other (up to `PlanEditLimits.joinTolerance`) and
    /// were moved to one point become one corner.
    private static func withoutRepeatedCorners(
        _ polygon: [PlanPoint],
        comparedWith original: [PlanPoint]
    ) -> [PlanPoint] {
        guard polygon != original, polygon.count > 3, let last = polygon.last else { return polygon }
        var previous = last
        var kept: [PlanPoint] = []
        for corner in polygon {
            if corner != previous { kept.append(corner) }
            previous = corner
        }
        return kept
    }

    // MARK: Attachments

    /// Adds what is attached to the middle of walls that turn, and to the middle of walls
    /// that turn because of that. Every wall is looked at once at most after it turned.
    private func addingAttachments(ofTurnedWallsIn moves: PlanNodeMoves) -> PlanNodeMoves {
        var result = moves
        var settled = Set<Int>()
        var didAdd = true
        while didAdd {
            didAdd = false
            let turned = Set(result.ends.keys.map(\.wall)).subtracting(settled).sorted()
            for index in turned {
                let old = plan.walls[index]
                let new = movedWall(index, moves: result)
                guard PlanTopology.isTurned(from: old, to: new) else { continue }
                settled.insert(index)
                didAdd = true
                addAttachments(of: old, turnedTo: new, along: joint(alongWall: index), to: &result)
            }
        }
        return result
    }

    private func addAttachments(
        of old: FloorPlan.Wall,
        turnedTo new: FloorPlan.Wall,
        along joint: PlanJoint,
        to moves: inout PlanNodeMoves
    ) {
        func attachedPosition(of point: PlanPoint) -> PlanPoint? {
            // The wall's own corners are the edit's business.
            guard !PlanTopology.isJoined(point, old.start), !PlanTopology.isJoined(point, old.end) else { return nil }
            let fraction = PlanGeometry.closestPoint(to: point, onSegmentFrom: old.start, to: old.end).fraction
            let from = PlanGeometry.point(atFraction: fraction, from: old.start, to: old.end)
            let to = PlanGeometry.point(atFraction: fraction, from: new.start, to: new.end)
            return point + (to - from)
        }
        for ref in joint.ends {
            if let target = attachedPosition(of: position(of: ref)) { moves.move(ref, to: target) }
        }
        for ref in joint.corners {
            if let target = attachedPosition(of: position(of: ref)) { moves.move(ref, to: target) }
        }
    }

    /// Whether the wall changed its direction (not only its length or place).
    private static func isTurned(from old: FloorPlan.Wall, to new: FloorPlan.Wall) -> Bool {
        guard let oldDirection = PlanGeometry.direction(from: old.start, to: old.end),
              let newDirection = PlanGeometry.direction(from: new.start, to: new.end)
        else { return false }
        return abs(FloorPlanMapper.cross(oldDirection, newDirection)) * new.length > motionNoise
            || PlanGeometry.dot(oldDirection, newDirection) < 0
    }

    // MARK: Features

    private func movingFeatures(of edited: FloorPlan, translations: [Int: PlanPoint]) -> FloorPlan {
        var motions: [UUID: PlanFeatureMotion] = [:]
        for index in plan.walls.indices {
            let old = plan.walls[index]
            // Features refer to the first wall with an id.
            guard motions[old.id] == nil else { continue }
            if let vector = translations[index] {
                motions[old.id] = .translation(vector)
            } else if old != edited.walls[index] {
                motions[old.id] = PlanTopology.featureMotion(from: old, to: edited.walls[index])
            }
        }
        guard !motions.isEmpty else { return edited }

        func wallMotion(_ wallID: UUID?) -> PlanFeatureMotion? {
            wallID.flatMap { motions[$0] }
        }
        var result = edited
        for (index, door) in edited.doors.enumerated() {
            guard let motion = wallMotion(door.wallID) else { continue }
            result.doors[index].start = motion.applied(to: door.start)
            result.doors[index].end = motion.applied(to: door.end)
        }
        for (index, window) in edited.windows.enumerated() {
            guard let motion = wallMotion(window.wallID) else { continue }
            result.windows[index].start = motion.applied(to: window.start)
            result.windows[index].end = motion.applied(to: window.end)
        }
        for (index, opening) in edited.openings.enumerated() {
            guard let motion = wallMotion(opening.wallID) else { continue }
            result.openings[index].start = motion.applied(to: opening.start)
            result.openings[index].end = motion.applied(to: opening.end)
        }
        return result
    }

    /// `nil` when the features stay where they are.
    private static func featureMotion(from old: FloorPlan.Wall, to new: FloorPlan.Wall) -> PlanFeatureMotion? {
        let startMove = new.start - old.start
        let endMove = new.end - old.end
        if PlanGeometry.distance(startMove, endMove) <= motionNoise {
            return .translation(startMove)
        }
        guard let oldDirection = PlanGeometry.direction(from: old.start, to: old.end),
              let newDirection = PlanGeometry.direction(from: new.start, to: new.end)
        else { return nil }
        // The end that stayed; when both moved, the one that moved less.
        let isStartAnchor = startMove.magnitude <= endMove.magnitude
        let anchorMove = isStartAnchor ? startMove : endMove
        if anchorMove.magnitude <= motionNoise, !isTurned(from: old, to: new) { return nil }
        return .turn(
            oldAnchor: isStartAnchor ? old.start : old.end,
            oldDirection: oldDirection,
            newAnchor: isStartAnchor ? new.start : new.end,
            newDirection: newDirection
        )
    }
}

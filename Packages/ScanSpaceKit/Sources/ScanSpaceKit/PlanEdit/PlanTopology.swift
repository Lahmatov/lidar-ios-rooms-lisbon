import Foundation

/// One end of a wall, by the wall's index in `FloorPlan.walls`.
struct PlanWallEndRef: Hashable, Sendable {
    var wall: Int
    var end: PlanWallEnd
}

/// One corner of a room outline, by index in `FloorPlan.rooms` and `Room.polygon`.
struct PlanRoomCornerRef: Hashable, Sendable {
    var room: Int
    var corner: Int
}

/// Wall ends and room corners that lie together: in one corner of the plan, or along one
/// wall.
struct PlanJoint: Equatable, Sendable {
    var ends: [PlanWallEndRef]
    var corners: [PlanRoomCornerRef]
}

/// How the walls and room outlines of a plan hang together. The plan file stores no
/// connections, so they are found from the positions, once per edit:
///
/// - a **corner** is every wall end and room corner within `PlanEditLimits.joinTolerance`
///   of a point (`joint(at:)`);
/// - a wall end or room corner on the middle of another wall is **attached** to it
///   (`joint(alongWall:)`, `hosts(of:)`);
/// - two parallel walls beside each other are **twins**, the two copies of one partition
///   that was scanned from both sides (`twins(of:)`, the same rule as `FloorPlan.wallsCut`).
struct PlanTopology: Sendable {
    /// Two directions with a smaller `|cross|` run along one line.
    static let parallelCross: Double = FloorPlanMapper.parallelCrossThreshold

    let plan: FloorPlan
    private let ends: [PlanWallEndRef]
    private let corners: [PlanRoomCornerRef]

    init(plan: FloorPlan) {
        self.plan = plan
        self.ends = plan.walls.indices.flatMap { wall in
            PlanWallEnd.allCases.map { PlanWallEndRef(wall: wall, end: $0) }
        }
        self.corners = plan.rooms.indices.flatMap { room in
            plan.rooms[room].polygon.indices.map { PlanRoomCornerRef(room: room, corner: $0) }
        }
    }

    // MARK: Elements

    func wallIndex(id: UUID) -> Int? {
        plan.walls.firstIndex { $0.id == id }
    }

    func position(of ref: PlanWallEndRef) -> PlanPoint {
        let wall = plan.walls[ref.wall]
        switch ref.end {
        case .start: return wall.start
        case .end: return wall.end
        }
    }

    func position(of ref: PlanRoomCornerRef) -> PlanPoint {
        plan.rooms[ref.room].polygon[ref.corner]
    }

    /// Unit vector from the wall's start to its end; `nil` for a wall without a length.
    func direction(ofWall index: Int) -> PlanPoint? {
        PlanGeometry.direction(from: plan.walls[index].start, to: plan.walls[index].end)
    }

    /// Whether the wall runs along `direction` (either way). A wall without a direction
    /// counts as parallel: nothing can be carried along with it.
    func runs(wall index: Int, along direction: PlanPoint) -> Bool {
        guard let own = self.direction(ofWall: index) else { return true }
        return abs(FloorPlanMapper.cross(own, direction)) < PlanTopology.parallelCross
    }

    // MARK: Corners and attachments

    static func isJoined(_ first: PlanPoint, _ second: PlanPoint) -> Bool {
        PlanGeometry.distance(first, second) <= PlanEditLimits.joinTolerance
    }

    /// Every wall end and room corner at `point`.
    func joint(at point: PlanPoint) -> PlanJoint {
        PlanJoint(
            ends: ends.filter { PlanTopology.isJoined(position(of: $0), point) },
            corners: corners.filter { PlanTopology.isJoined(position(of: $0), point) }
        )
    }

    /// Every wall end and room corner on the wall, from end to end: its own ends, the walls
    /// joined at its corners and everything attached between them.
    func joint(alongWall index: Int) -> PlanJoint {
        let wall = plan.walls[index]
        func isOnWall(_ point: PlanPoint) -> Bool {
            let closest = PlanGeometry.closestPoint(to: point, onSegmentFrom: wall.start, to: wall.end)
            return closest.distance <= PlanEditLimits.joinTolerance
        }
        return PlanJoint(
            ends: ends.filter { isOnWall(position(of: $0)) },
            corners: corners.filter { isOnWall(position(of: $0)) }
        )
    }

    /// The walls `point` is attached to: it lies on them, but not at one of their ends.
    func hosts(of point: PlanPoint) -> [Int] {
        plan.walls.indices.filter { index in
            let wall = plan.walls[index]
            guard !PlanTopology.isJoined(wall.start, point), !PlanTopology.isJoined(wall.end, point) else {
                return false
            }
            let closest = PlanGeometry.closestPoint(to: point, onSegmentFrom: wall.start, to: wall.end)
            return closest.distance <= PlanEditLimits.joinTolerance
        }
    }

    // MARK: Twins

    /// The other copies of the partition this wall is a copy of, in plan order.
    func twins(of index: Int) -> [Int] {
        let wall = plan.walls[index]
        return plan.walls.indices.filter { other in
            other != index && plan.walls[other].id != wall.id && isTwin(plan.walls[other], of: wall)
        }
    }

    private func isTwin(_ other: FloorPlan.Wall, of wall: FloorPlan.Wall) -> Bool {
        guard let overlap = PlanTopology.overlap(of: other, with: wall),
              overlap.lineDistance <= FloorPlanMapper.duplicateFeatureLineDistance
        else { return false }
        let shorter = Swift.min(wall.length, other.length)
        return overlap.length >= shorter * FloorPlanMapper.duplicateFeatureOverlapShare
    }

    /// The whole partition the walls belong to: the walls, their twins, the twins of those
    /// (a long wall with several rooms behind it), and so on. `isAllowed` leaves walls out.
    func partition(of walls: [Int], where isAllowed: (Int) -> Bool = { _ in true }) -> [Int] {
        var found = walls
        var next = 0
        while next < found.count {
            for twin in twins(of: found[next]) where !found.contains(twin) && isAllowed(twin) {
                found.append(twin)
            }
            next += 1
        }
        return found
    }

    /// The end of the wall that lies beside `point`, measured along `direction`; `nil` when
    /// both ends are further away than the two copies of a partition can differ.
    func end(ofWall index: Int, beside point: PlanPoint, along direction: PlanPoint) -> PlanWallEnd? {
        func gap(_ end: PlanWallEnd) -> Double {
            let endPoint = position(of: PlanWallEndRef(wall: index, end: end))
            return abs(PlanGeometry.dot(endPoint - point, direction))
        }
        let nearest: PlanWallEnd = gap(.end) < gap(.start) ? .end : .start
        return gap(nearest) <= FloorPlanMapper.duplicateFeatureLineDistance ? nearest : nil
    }

    // MARK: Parallel lines

    /// How far two parallel lines run beside each other.
    struct Overlap: Equatable, Sendable {
        /// Shared stretch along the second line in metres; negative when there is none.
        var length: Double
        /// Distance between the two lines in metres.
        var lineDistance: Double
    }

    /// `nil` when the lines are not parallel (`FloorPlanMapper.parallelDotThreshold`).
    static func overlap(of other: some PlanSpan, with line: some PlanSpan) -> Overlap? {
        guard let direction = PlanGeometry.direction(from: line.start, to: line.end),
              let otherDirection = PlanGeometry.direction(from: other.start, to: other.end),
              abs(PlanGeometry.dot(direction, otherDirection)) > FloorPlanMapper.parallelDotThreshold
        else { return nil }
        let extent = PlanWallExtent(
            lower: PlanGeometry.dot(other.start - line.start, direction),
            upper: PlanGeometry.dot(other.end - line.start, direction)
        )
        return Overlap(
            length: Swift.min(line.length, extent.upper) - Swift.max(0, extent.lower),
            lineDistance: abs(FloorPlanMapper.cross(direction, other.midpoint - line.start))
        )
    }
}

/// A straight piece of a room outline.
struct PlanOutlineEdge: Equatable, Sendable, PlanSpan {
    var start: PlanPoint
    var end: PlanPoint
}

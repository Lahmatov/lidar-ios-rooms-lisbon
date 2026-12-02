import Foundation
import simd

// Room outlines: from the room's walls, else its floor surface, else the bounding box
// of its walls, else empty.
extension FloorPlanMapper {
    // MARK: Rooms

    /// The rooms with their first occurrence of each id, in input order.
    static func uniqueRooms(_ rooms: [CapturedRoomDTO]) -> [CapturedRoomDTO] {
        var seen = Set<UUID>()
        return rooms.filter { seen.insert($0.id).inserted }
    }

    /// One room per captured room. When the structure has exactly one room, every wall
    /// and floor counts as part of it (RoomPlan may leave `roomID` unset for a
    /// single-room scan); otherwise only those with that `roomID`.
    static func makeRooms(
        from capturedRooms: [CapturedRoomDTO],
        walls: [FloorPlan.Wall],
        surfaces: [CapturedSurfaceDTO]
    ) -> [FloorPlan.Room] {
        let isSingleRoom = capturedRooms.count == 1
        let floors = surfaces.filter { $0.category == .floor }
        return capturedRooms.enumerated().map { index, room in
            let roomWalls = walls.filter { isSingleRoom || $0.roomID == room.id }
            let roomFloors = floors.filter { isSingleRoom || $0.roomID == room.id }
            return FloorPlan.Room(
                id: room.id,
                name: roomName(room.name, number: index + 1),
                polygon: outline(walls: roomWalls, floors: roomFloors)
            )
        }
    }

    /// The trimmed suggested name, or "Room N" (1-based position in the structure).
    static func roomName(_ name: String?, number: Int) -> String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Room \(number)" : trimmed
    }

    static func outline(walls: [FloorPlan.Wall], floors: [CapturedSurfaceDTO]) -> [PlanPoint] {
        if let loop = wallLoop(walls) { return loop }
        for floor in floors {
            if let polygon = floorOutline(of: floor) { return polygon }
        }
        return boundingRectangle(of: walls) ?? []
    }

    static func isValidOutline(_ corners: [PlanPoint]) -> Bool {
        corners.count >= 3 && PlanGeometry.area(of: corners) > minimumRoomArea
    }

    // MARK: Wall loop

    /// A wall reference line in chaining order (possibly flipped).
    struct ChainSegment {
        var start: PlanPoint
        var end: PlanPoint

        var reversed: ChainSegment { ChainSegment(start: end, end: start) }
    }

    /// The corners of the closed loop formed by all `walls`; `nil` when they do not
    /// form one (fewer than three walls, a gap wider than `cornerJoinDistance`, or a
    /// degenerate outline).
    static func wallLoop(_ walls: [FloorPlan.Wall]) -> [PlanPoint]? {
        guard walls.count >= 3 else { return nil }
        let segments = walls.map { ChainSegment(start: $0.start, end: $0.end) }
        guard let chain = chained(segments) else { return nil }
        let corners = chain.indices.map { index in
            corner(joining: chain[(index + chain.count - 1) % chain.count], chain[index])
        }
        return isValidOutline(corners) ? corners : nil
    }

    /// Starting with the first segment, repeatedly appends the unused segment with an
    /// endpoint closest to the current end (flipped when needed). Succeeds when every
    /// segment is used and the last end meets the first start.
    static func chained(_ segments: [ChainSegment]) -> [ChainSegment]? {
        guard let first = segments.first else { return nil }
        var chain = [first]
        var unused = Array(segments.dropFirst())
        while let current = chain.last, !unused.isEmpty {
            guard let next = closestSegment(to: current.end, in: unused) else { return nil }
            unused.remove(at: next.index)
            chain.append(next.segment)
        }
        guard let last = chain.last, PlanGeometry.distance(last.end, first.start) <= cornerJoinDistance else {
            return nil
        }
        return chain
    }

    /// The segment (oriented to start near `point`) with the endpoint closest to `point`
    /// within `cornerJoinDistance`; the first one wins a tie.
    static func closestSegment(
        to point: PlanPoint,
        in segments: [ChainSegment]
    ) -> (index: Int, segment: ChainSegment)? {
        var best: (index: Int, segment: ChainSegment, distance: Double)?
        for (index, segment) in segments.enumerated() {
            let toStart = PlanGeometry.distance(point, segment.start)
            let toEnd = PlanGeometry.distance(point, segment.end)
            let oriented = toStart <= toEnd ? segment : segment.reversed
            let distance = min(toStart, toEnd)
            guard distance <= cornerJoinDistance else { continue }
            if let current = best, current.distance <= distance { continue }
            best = (index, oriented, distance)
        }
        return best.map { (index: $0.index, segment: $0.segment) }
    }

    /// The corner between a segment and the next: the intersection of their lines, or
    /// the midpoint of the joined endpoints when the lines are (nearly) parallel or the
    /// intersection lies too far away.
    static func corner(joining incoming: ChainSegment, _ outgoing: ChainSegment) -> PlanPoint {
        let midpoint = (incoming.end + outgoing.start) * 0.5
        guard let intersection = lineIntersection(incoming, outgoing),
              PlanGeometry.distance(intersection, midpoint) <= maximumCornerShift
        else { return midpoint }
        return intersection
    }

    static func lineIntersection(_ first: ChainSegment, _ second: ChainSegment) -> PlanPoint? {
        guard let firstDirection = PlanGeometry.direction(from: first.start, to: first.end),
              let secondDirection = PlanGeometry.direction(from: second.start, to: second.end)
        else { return nil }
        let denominator = cross(firstDirection, secondDirection)
        guard abs(denominator) > parallelCrossThreshold else { return nil }
        let along = cross(second.start - first.start, secondDirection) / denominator
        return first.start + firstDirection * along
    }

    /// z-component of the 3D cross product of two plan vectors.
    static func cross(_ a: PlanPoint, _ b: PlanPoint) -> Double {
        a.x * b.z - a.z * b.x
    }

    // MARK: Floor surface

    /// The floor's outline projected to the plan; `nil` when degenerate.
    static func floorOutline(of floor: CapturedSurfaceDTO) -> [PlanPoint]? {
        let corners = floorLocalCorners(of: floor).map { local in
            let world = floor.transform * SIMD4<Float>(local.x, local.y, local.z, 1)
            return PlanPoint(x: Double(world.x), z: Double(world.z))
        }
        return isValidOutline(corners) ? corners : nil
    }

    /// `polygonCorners` when there are at least three finite ones, else the rectangle
    /// `(±width/2, ±height/2, 0)`: the floor lies in its local X/Y plane, local Z being
    /// its normal (see `CapturedSurfaceDTO.transform`).
    static func floorLocalCorners(of floor: CapturedSurfaceDTO) -> [SIMD3<Float>] {
        // NOTE: verify on a device that RoomPlan's `polygonCorners` are in the floor's
        // local space (not world space) and that local Z is the floor normal.
        let corners = floor.polygonCorners
        if corners.count >= 3, corners.allSatisfy({ isFinite($0) }) { return corners }
        let halfWidth = floor.dimensions.x / 2
        let halfLength = floor.dimensions.y / 2
        return [
            SIMD3<Float>(-halfWidth, -halfLength, 0),
            SIMD3<Float>(halfWidth, -halfLength, 0),
            SIMD3<Float>(halfWidth, halfLength, 0),
            SIMD3<Float>(-halfWidth, halfLength, 0),
        ]
    }

    // MARK: Bounding box

    static func boundingRectangle(of walls: [FloorPlan.Wall]) -> [PlanPoint]? {
        guard let bounds = PlanBounds(points: walls.flatMap { [$0.start, $0.end] }) else { return nil }
        let corners = [
            PlanPoint(x: bounds.minX, z: bounds.minZ),
            PlanPoint(x: bounds.maxX, z: bounds.minZ),
            PlanPoint(x: bounds.maxX, z: bounds.maxZ),
            PlanPoint(x: bounds.minX, z: bounds.maxZ),
        ]
        return isValidOutline(corners) ? corners : nil
    }
}

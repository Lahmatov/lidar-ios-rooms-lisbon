import Foundation

/// A corner of a room's floor outline that can be used to align the plan with the room.
public struct PlanAlignmentCorner: Identifiable, Equatable, Sendable {
    public struct ID: Hashable, Sendable {
        public var roomID: UUID
        /// Index into `FloorPlan.Room.polygon`.
        public var index: Int

        public init(roomID: UUID, index: Int) {
            self.roomID = roomID
            self.index = index
        }
    }

    public var id: ID
    public var point: PlanPoint
    /// Unit directions of the two outline edges that leave the corner: to the next
    /// corner and to the previous one. Used for "one corner plus a wall direction".
    public var nextDirection: PlanPoint
    public var previousDirection: PlanPoint

    public init(id: ID, point: PlanPoint, nextDirection: PlanPoint, previousDirection: PlanPoint) {
        self.id = id
        self.point = point
        self.nextDirection = nextDirection
        self.previousDirection = previousDirection
    }
}

/// Which corners the small plan of the alignment step offers. Pure.
///
/// The corners are those of the rooms' floor outlines (`FloorPlan.Room.polygon`): the
/// inner corners where two walls meet at floor level, which is what a person can point
/// the phone at.
public enum PlanAlignmentCorners {
    /// Every usable corner of `plan`, room by room in outline order. Rooms with fewer
    /// than three corners and corners with a non-finite coordinate or a neighbouring
    /// corner at the same point are left out. With `roomID` only that room's corners.
    public static func corners(in plan: FloorPlan, roomID: UUID? = nil) -> [PlanAlignmentCorner] {
        var result: [PlanAlignmentCorner] = []
        for room in plan.rooms where roomID == nil || room.id == roomID {
            let polygon = room.polygon
            let count = polygon.count
            guard count >= 3 else { continue }
            for index in 0..<count {
                let point = polygon[index]
                let next = polygon[(index + 1) % count]
                let previous = polygon[(index + count - 1) % count]
                guard point.x.isFinite, point.z.isFinite,
                      let nextDirection = PlanGeometry.direction(from: point, to: next),
                      let previousDirection = PlanGeometry.direction(from: point, to: previous)
                else { continue }
                result.append(PlanAlignmentCorner(
                    id: PlanAlignmentCorner.ID(roomID: room.id, index: index),
                    point: point,
                    nextDirection: nextDirection,
                    previousDirection: previousDirection
                ))
            }
        }
        return result
    }

    /// The pair the screen suggests first: the two ends of the longest outline edge of
    /// `plan` (of the room `roomID` when given). Both ends of one wall are easy to find,
    /// and a long baseline makes the direction exact. `nil` when no edge between two
    /// usable corners is at least `PlanAlignmentSolver.minimumBaselineMeters` long. Of
    /// edges of the same length the first in room and outline order wins.
    public static func suggestedPair(
        in plan: FloorPlan,
        roomID: UUID? = nil
    ) -> (first: PlanAlignmentCorner, second: PlanAlignmentCorner)? {
        let all = corners(in: plan, roomID: roomID)
        var byID: [PlanAlignmentCorner.ID: PlanAlignmentCorner] = [:]
        for corner in all { byID[corner.id] = corner }
        var best: (first: PlanAlignmentCorner, second: PlanAlignmentCorner)?
        var bestLength: Double = 0
        for corner in all {
            guard let room = plan.room(id: corner.id.roomID), !room.polygon.isEmpty else { continue }
            let nextIndex = (corner.id.index + 1) % room.polygon.count
            let nextID = PlanAlignmentCorner.ID(roomID: corner.id.roomID, index: nextIndex)
            guard let next = byID[nextID] else { continue }
            let length = PlanGeometry.distance(corner.point, next.point)
            guard length.isFinite, length >= PlanAlignmentSolver.minimumBaselineMeters, length > bestLength else {
                continue
            }
            best = (first: corner, second: next)
            bestLength = length
        }
        return best
    }

    /// Whether two corners can be used together: different corners at least
    /// `PlanAlignmentSolver.minimumBaselineMeters` apart.
    public static func isUsablePair(_ first: PlanAlignmentCorner, _ second: PlanAlignmentCorner) -> Bool {
        guard first.id != second.id else { return false }
        let distance = PlanGeometry.distance(first.point, second.point)
        return distance.isFinite && distance >= PlanAlignmentSolver.minimumBaselineMeters
    }
}

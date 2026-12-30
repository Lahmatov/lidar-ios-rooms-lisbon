import Foundation

// Adding walls and splitting rooms.
extension PlanWallEditor {
    /// Adds the wall. When it runs through a room from one side of its outline to the other,
    /// the room is split: the larger part keeps the id and name. A new wall that splits a
    /// room is shared by both parts (`roomID` is `nil`), any other belongs to the room its
    /// middle is in.
    static func addWall(
        _ newWall: FloorPlan.Wall,
        newRoomID: UUID,
        in state: PlanEditState
    ) throws(PlanEditFailure) -> PlanEditCandidate {
        try validate(newWall.start)
        try validate(newWall.end)
        try validate(newWall.thickness, as: .wallThickness)
        try validate(newWall.height, as: .wallHeight)
        try checkIsUnused(newWall.id, in: state.plan)

        let topology = PlanTopology(plan: state.plan)
        var wall = newWall
        wall.start = topology.attached(newWall.start)
        wall.end = topology.attached(newWall.end)
        try validate(wall.length, as: .wallLength)

        for (index, room) in state.plan.rooms.enumerated() {
            guard let split = PlanTopology.split(room.polygon, from: wall.start, to: wall.end) else { continue }
            try checkIsUnused(newRoomID, in: state.plan)
            guard newRoomID != wall.id else { throw idIsUsed }
            wall.roomID = nil
            var plan = splitting(roomAt: index, into: split, newRoomID: newRoomID, in: state.plan)
            plan.walls.append(wall)
            return PlanEditCandidate(
                state: PlanEditState(plan: plan, locks: state.locks),
                finishChanges: [.roomSplit(roomID: room.id, newRoomID: newRoomID)]
            )
        }

        let middle = wall.midpoint
        wall.roomID = state.plan.rooms.first { PlanGeometry.contains(middle, in: $0.polygon) }?.id
        var plan = state.plan
        plan.walls.append(wall)
        return PlanEditCandidate(state: PlanEditState(plan: plan, locks: state.locks))
    }

    private static var idIsUsed: PlanEditFailure {
        .invalidResult("The id of the new element is already used.")
    }

    private static func checkIsUnused(_ id: UUID, in plan: FloorPlan) throws(PlanEditFailure) {
        let isUsed = plan.rooms.contains { $0.id == id }
            || plan.walls.contains { $0.id == id }
            || plan.wallFeatures.contains { $0.id == id }
            || plan.objects.contains { $0.id == id }
        if isUsed { throw idIsUsed }
    }

    /// The room keeps the larger part; the other part becomes a new room at the end of the
    /// list, with the walls that border only it and the objects that stand in it.
    private static func splitting(
        roomAt index: Int,
        into split: PlanOutlineSplit,
        newRoomID: UUID,
        in plan: FloorPlan
    ) -> FloorPlan {
        let room = plan.rooms[index]
        var edited = plan
        edited.rooms[index].polygon = split.larger.polygon
        edited.rooms.append(
            FloorPlan.Room(id: newRoomID, name: partName(ofRoomAt: index, in: plan), polygon: split.smaller.polygon)
        )
        edited.walls = plan.walls.map { wall in
            guard wall.roomID == room.id, PlanTopology.bordersOnlySmallerPart(wall, of: split) else { return wall }
            var moved = wall
            moved.roomID = newRoomID
            return moved
        }
        edited.objects = plan.objects.map { object in
            guard PlanGeometry.contains(object.center, in: split.smaller.polygon) else { return object }
            var moved = object
            moved.roomID = newRoomID
            return moved
        }
        return edited
    }

    /// "Bedroom 2", or the next number that no room has; "Room 2" for a room without a name.
    private static func partName(ofRoomAt index: Int, in plan: FloorPlan) -> String {
        let trimmed = plan.rooms[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "Room" : trimmed
        let usedNames = Set(plan.rooms.map { PlanElementNaming.roomName($0.id, in: plan) })
        var number = 2
        while usedNames.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }
}

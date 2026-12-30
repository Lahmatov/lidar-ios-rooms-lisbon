import Foundation

// Deleting walls and merging rooms.
extension PlanWallEditor {
    /// Deletes the wall, the other copies of its partition and their doors, windows and
    /// openings. A room on one side and a room on the other are merged when no other wall is
    /// left along their shared border.
    ///
    /// Only the lock of `wallID` is removed. The lock of another copy stays in the state, so
    /// the invariants refuse the edit and name that wall.
    static func deleteWall(
        _ wallID: UUID,
        confirmsOuterWall: Bool,
        in state: PlanEditState
    ) throws(PlanEditFailure) -> PlanEditCandidate {
        let topology = PlanTopology(plan: state.plan)
        guard let index = topology.wallIndex(id: wallID) else { throw PlanEditFailure.wallNotFound }
        let copies = [index] + topology.twins(of: index)
        let sides = roomSides(of: copies, in: topology)
        guard confirmsOuterWall || !sides.isOuterWall else {
            throw PlanEditFailure.outerWallNeedsConfirmation(
                wallID: wallID, wallName: PlanElementNaming.wallName(wallID, in: state.plan)
            )
        }

        var plan = removing(Set(copies.map { state.plan.walls[$0].id }), from: state.plan)
        let opened = PlanTopology(plan: plan)
        var finishChanges: [PlanEditFinishChange] = []
        // Where a room went that was already merged into another one.
        var keptRooms: [UUID: UUID] = [:]
        for left in sides.left {
            for right in sides.right where isOpen(between: left, and: right, in: opened) {
                let first = keptRooms[left] ?? left
                let second = keptRooms[right] ?? right
                guard let merge = merging(first, second, in: plan) else { continue }
                plan = merge.plan
                finishChanges.append(.roomsMerged(roomID: merge.keptID, removedRoomID: merge.removedID))
                keptRooms = keptRooms.mapValues { $0 == merge.removedID ? merge.keptID : $0 }
                keptRooms[merge.removedID] = merge.keptID
            }
        }
        let edited = PlanEditState(plan: plan, locks: state.locks).settingLock(nil, forWall: wallID)
        return PlanEditCandidate(state: edited, finishChanges: finishChanges)
    }

    private static func removing(_ wallIDs: Set<UUID>, from plan: FloorPlan) -> FloorPlan {
        func isInRemovedWall(_ wallID: UUID?) -> Bool {
            wallID.map { wallIDs.contains($0) } ?? false
        }
        var edited = plan
        edited.walls.removeAll { wallIDs.contains($0.id) }
        edited.doors.removeAll { isInRemovedWall($0.wallID) }
        edited.windows.removeAll { isInRemovedWall($0.wallID) }
        edited.openings.removeAll { isInRemovedWall($0.wallID) }
        return edited
    }

    // MARK: Sides

    /// The rooms on the two sides of a partition, each room once per side, in plan order.
    private struct RoomSides {
        var left: [UUID]
        var right: [UUID]

        /// A wall with rooms on one side at most.
        var isOuterWall: Bool { left.isEmpty || right.isEmpty }
    }

    /// Which rooms the partition stands between, found the way the surface areas are measured
    /// (`SurfaceAreaEngine.roomStretches`), so a wall that has a face in a room also counts as
    /// a wall of that room here. Sides are those of the first copy.
    private static func roomSides(of copies: [Int], in topology: PlanTopology) -> RoomSides {
        let plan = topology.plan
        let rooms = SurfaceAreaEngine.measuredRooms(of: plan)
        guard let first = copies.first, let direction = topology.direction(ofWall: first) else {
            return RoomSides(left: [], right: [])
        }
        var left = Set<Int>()
        var right = Set<Int>()
        for copy in copies {
            let wall = plan.walls[copy]
            guard let line = SurfaceAreaEngine.FaceLine(from: wall.start, to: wall.end) else { continue }
            let measured = SurfaceAreaEngine.MeasuredWall(wall: wall, line: line)
            let ownRoom = rooms.firstIndex { $0.id == wall.roomID }
            let runsAlike = PlanGeometry.dot(line.direction, direction) > 0
            for side in WallSide.allCases {
                let stretches = SurfaceAreaEngine.roomStretches(
                    beside: measured, side: side, ownRoom: ownRoom, rooms: rooms
                )
                let isLeft = (side == .left) == runsAlike
                if isLeft {
                    left.formUnion(stretches.map(\.room))
                } else {
                    right.formUnion(stretches.map(\.room))
                }
            }
        }
        return RoomSides(left: left.sorted().map { rooms[$0].id }, right: right.sorted().map { rooms[$0].id })
    }

    // MARK: Merging

    /// Whether no wall is left along the border of the two rooms. Asked about the rooms as they
    /// were before any merge, so the result does not depend on the order of the merges.
    private static func isOpen(between first: UUID, and second: UUID, in topology: PlanTopology) -> Bool {
        guard first != second, let room = topology.plan.room(id: first), let other = topology.plan.room(id: second) else {
            return false
        }
        return !topology.hasWall(between: room.polygon, and: other.polygon)
    }

    private struct RoomMerge {
        var plan: FloorPlan
        var keptID: UUID
        var removedID: UUID
    }

    /// The plan with the two rooms as one; `nil` when they stay two rooms. The larger one
    /// keeps its id, name and place in the list (the first one when they are equal).
    private static func merging(_ first: UUID, _ second: UUID, in plan: FloorPlan) -> RoomMerge? {
        guard first != second,
              let firstIndex = plan.rooms.firstIndex(where: { $0.id == first }),
              let secondIndex = plan.rooms.firstIndex(where: { $0.id == second })
        else { return nil }
        let earlier = plan.rooms[Swift.min(firstIndex, secondIndex)]
        let later = plan.rooms[Swift.max(firstIndex, secondIndex)]
        let isLaterLarger = later.area > earlier.area + PlanTopology.areaNoise
        let kept = isLaterLarger ? later : earlier
        let removed = isLaterLarger ? earlier : later
        guard let outline = PlanTopology(plan: plan).mergedOutline(of: kept.polygon, with: removed.polygon) else {
            return nil
        }

        var edited = plan
        edited.rooms.removeAll { $0.id == removed.id }
        for index in edited.rooms.indices where edited.rooms[index].id == kept.id {
            edited.rooms[index].polygon = outline
        }
        for index in edited.walls.indices where edited.walls[index].roomID == removed.id {
            edited.walls[index].roomID = kept.id
        }
        for index in edited.objects.indices where edited.objects[index].roomID == removed.id {
            edited.objects[index].roomID = kept.id
        }
        return RoomMerge(plan: edited, keptID: kept.id, removedID: removed.id)
    }
}

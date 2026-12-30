import Foundation

/// What an edit of the plan means for the finishes of the rooms (`finishes.json`). The
/// plan engine never reads or writes finishes; the room screen passes these on to
/// `FinishesEditorViewModel`.
public enum PlanEditFinishChange: Equatable, Sendable {
    /// A new wall split `roomID`; `newRoomID` is the new room and starts with a copy of
    /// the finishes of `roomID`.
    case roomSplit(roomID: UUID, newRoomID: UUID)
    /// Deleting a wall merged `removedRoomID` into `roomID`. `roomID` keeps its
    /// finishes and takes those of `removedRoomID` for surfaces it has none for.
    case roomsMerged(roomID: UUID, removedRoomID: UUID)
}

/// What `PlanWallEditor` and `PlanFeatureEditor` hand to the engine: the edited state
/// before the engine has checked it.
struct PlanEditCandidate: Equatable, Sendable {
    var state: PlanEditState
    var finishChanges: [PlanEditFinishChange]

    init(state: PlanEditState, finishChanges: [PlanEditFinishChange] = []) {
        self.state = state
        self.finishChanges = finishChanges
    }
}

/// The result of an accepted edit.
public struct PlanEditOutcome: Equatable, Sendable {
    /// The edited plan and its locks. It passed `PlanEditInvariants`.
    public var state: PlanEditState
    public var finishChanges: [PlanEditFinishChange]
    /// Walls that were added or whose geometry, height or thickness changed.
    public var changedWallIDs: Set<UUID>
    /// Rooms that were added or whose outline or name changed.
    public var changedRoomIDs: Set<UUID>
    /// Doors, windows and openings that were added or changed.
    public var changedFeatureIDs: Set<UUID>
    /// Walls, rooms and features that are no longer in the plan.
    public var removedIDs: Set<UUID>

    public init(
        state: PlanEditState,
        finishChanges: [PlanEditFinishChange] = [],
        changedWallIDs: Set<UUID> = [],
        changedRoomIDs: Set<UUID> = [],
        changedFeatureIDs: Set<UUID> = [],
        removedIDs: Set<UUID> = []
    ) {
        self.state = state
        self.finishChanges = finishChanges
        self.changedWallIDs = changedWallIDs
        self.changedRoomIDs = changedRoomIDs
        self.changedFeatureIDs = changedFeatureIDs
        self.removedIDs = removedIDs
    }

    /// The outcome of going from `before` to `after`, with the changed and removed ids
    /// found by comparing the two plans element by element.
    public init(before: FloorPlan, after: PlanEditState, finishChanges: [PlanEditFinishChange] = []) {
        let plan = after.plan
        let oldWalls = Dictionary(before.walls.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let oldRooms = Dictionary(before.rooms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let oldFeatures = Dictionary(
            before.wallFeatures.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let oldDoors = Dictionary(before.doors.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var changedWalls = Set<UUID>()
        for wall in plan.walls where oldWalls[wall.id] != wall { changedWalls.insert(wall.id) }
        var changedRooms = Set<UUID>()
        for room in plan.rooms where oldRooms[room.id] != room { changedRooms.insert(room.id) }
        var changedFeatures = Set<UUID>()
        for feature in plan.wallFeatures where oldFeatures[feature.id] != feature { changedFeatures.insert(feature.id) }
        // A flipped swing does not show in `WallFeature`.
        for door in plan.doors where oldDoors[door.id] != door { changedFeatures.insert(door.id) }

        let remaining = Set(plan.walls.map(\.id))
            .union(plan.rooms.map(\.id))
            .union(plan.wallFeatures.map(\.id))
        var removed = Set<UUID>()
        for id in oldWalls.keys where !remaining.contains(id) { removed.insert(id) }
        for id in oldRooms.keys where !remaining.contains(id) { removed.insert(id) }
        for id in oldFeatures.keys where !remaining.contains(id) { removed.insert(id) }

        self.init(
            state: after,
            finishChanges: finishChanges,
            changedWallIDs: changedWalls,
            changedRoomIDs: changedRooms,
            changedFeatureIDs: changedFeatures,
            removedIDs: removed
        )
    }
}

/// Applies edits to a plan. Pure: no UI, no files, no clock. The same operation on the
/// same state always gives the same result.
public protocol PlanEditing: Sendable {
    /// - Returns: the new state, or why the edit is refused. `state` is never changed.
    func apply(_ operation: PlanEditOperation, to state: PlanEditState) -> Result<PlanEditOutcome, PlanEditFailure>
}

/// The plan editing engine (docs/adr/0006): passes wall operations to `PlanWallEditor`
/// and door, window and opening operations to `PlanFeatureEditor`, then checks the
/// result with `PlanEditInvariants`. An edit that fails a check is refused as a whole,
/// so a state that comes out of the engine can always be stored and drawn.
public struct PlanEditEngine: PlanEditing {
    public init() {}

    public func apply(
        _ operation: PlanEditOperation,
        to state: PlanEditState
    ) -> Result<PlanEditOutcome, PlanEditFailure> {
        let edited: Result<PlanEditCandidate, PlanEditFailure>
        switch operation {
        case .wall(let wallOperation):
            edited = PlanWallEditor.apply(wallOperation, to: state)
        case .feature(let featureOperation):
            edited = PlanFeatureEditor.apply(featureOperation, to: state)
        }
        switch edited {
        case .failure(let failure):
            return .failure(failure)
        case .success(let candidate):
            // Locks are checked exactly as the editors returned them: a lock whose wall is
            // gone or changed must be refused by the invariants, never dropped quietly.
            let after = candidate.state
            if let failure = PlanEditInvariants.failure(before: state, after: after, operation: operation) {
                return .failure(failure)
            }
            return .success(
                PlanEditOutcome(before: state.plan, after: after, finishChanges: candidate.finishChanges)
            )
        }
    }
}

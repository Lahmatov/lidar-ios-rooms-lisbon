import Foundation

// The edits of the plan editor as values (Phase 9, docs/adr/0006). An operation says
// what the user asked for; `PlanEditing.apply` turns it into a new `PlanEditState` or a
// `PlanEditFailure`. Ids of new elements come from the caller, so applying the same
// operation to the same state always gives the same result (undo, redo and tests rely
// on it).
//
// All lengths are metres. Element ids never change: finishes, layouts and locks refer
// to walls and rooms by id.

/// An edit of a wall or of the rooms it borders. Implemented by `PlanWallEditor`.
public enum PlanWallOperation: Equatable, Sendable {
    /// Sets the wall's length to `meters`. `movingEnd` slides along the wall's own line,
    /// the other end stays. Walls joined at the moving end follow (see `PlanWallEditor`);
    /// the other copy of a partition stored as two walls follows as well. With `lock` the
    /// new length is locked. Allowed on a locked wall: typing a length is explicit.
    case setLength(wallID: UUID, meters: Double, movingEnd: PlanWallEnd, lock: Bool)
    /// Locks the wall's current length, or unlocks it.
    case setLock(wallID: UUID, isLocked: Bool)
    /// Moves the wall sideways by `meters` along its normal. Positive is the `.right`
    /// side seen from `start` to `end` (`PlanGeometry.normal(of:side:)`), negative the
    /// `.left` side. The wall keeps its direction; joined walls stretch or shrink.
    case moveAlongNormal(wallID: UUID, meters: Double)
    /// Moves the corner at this end of the wall to `position`, with every wall end and
    /// room corner joined there. Snapping is the caller's business.
    case moveCorner(wallID: UUID, end: PlanWallEnd, to: PlanPoint)
    /// Sets the height of every listed wall (one wall, or all walls of a room).
    case setHeight(wallIDs: [UUID], meters: Double)
    /// Sets the thickness of every listed wall.
    case setThickness(wallIDs: [UUID], meters: Double)
    /// Adds a wall with the given id. When both ends lie on the outline of one room and
    /// the wall runs through it, the room is split: the larger part keeps the room's id,
    /// name and finishes, the other part becomes a new room with `newRoomID`.
    case addWall(id: UUID, start: PlanPoint, end: PlanPoint, thickness: Double, height: Double, newRoomID: UUID)
    /// Deletes the wall (both copies of a partition stored as two walls) with its doors,
    /// windows and openings. Two rooms it was the only border of are merged. A wall
    /// with a room on one side only is an outer wall and is deleted only with
    /// `confirmsOuterWall`.
    case deleteWall(wallID: UUID, confirmsOuterWall: Bool)
}

/// Which part of a door's swing to flip.
public enum DoorSwingFlip: String, CaseIterable, Sendable {
    /// The leaf opens to the other side of the wall.
    case side
    /// The hinges move to the other end of the door.
    case hinge
}

/// The point of a door, window or opening that stays where it is while its width changes.
public enum PlanFeatureAnchor: String, CaseIterable, Sendable {
    case center
    /// The end nearer to the wall's start.
    case nearWallStart
    /// The end nearer to the wall's end.
    case nearWallEnd
}

/// An edit of a door, window or opening. Implemented by `PlanFeatureEditor`.
///
/// Positions along a wall are offsets in metres from the wall's `start` to the centre of
/// the feature (`PlanEditGeometry.extent(of:on:)`).
public enum PlanFeatureOperation: Equatable, Sendable {
    /// Adds a feature with the given id to the wall. A door gets no swing (`nil`), like a
    /// scanned one; a door's `sillHeight` must be 0.
    case add(
        kind: FloorPlan.WallFeature.Kind,
        id: UUID,
        wallID: UUID,
        centerOffset: Double,
        width: Double,
        height: Double,
        sillHeight: Double
    )
    /// Moves the feature along its wall.
    case move(PlanFeatureRef, centerOffset: Double)
    /// Changes the feature's width; `anchor` stays where it is.
    case resize(PlanFeatureRef, width: Double, anchor: PlanFeatureAnchor)
    case setHeight(PlanFeatureRef, meters: Double)
    /// Not for doors (their bottom is the floor).
    case setSillHeight(PlanFeatureRef, meters: Double)
    case delete(PlanFeatureRef)
    /// Flips the swing of a door. A door without a known swing first gets
    /// `PlanFeatureDefaults.doorSwing`, then the flip is applied.
    case flipDoorSwing(doorID: UUID, flip: DoorSwingFlip)
}

/// Every edit the plan editor can make.
public enum PlanEditOperation: Equatable, Sendable {
    case wall(PlanWallOperation)
    case feature(PlanFeatureOperation)
}

/// Sizes of newly added walls, doors, windows and openings, in metres. Common European
/// values; every one can be changed in the property panel afterwards.
public enum PlanFeatureDefaults {
    public static let doorWidth: Double = 0.9
    public static let doorHeight: Double = 2.1
    public static let windowWidth: Double = 1.2
    public static let windowHeight: Double = 1.4
    public static let windowSillHeight: Double = 0.9
    public static let openingWidth: Double = 0.9
    public static let openingHeight: Double = 2.1
    /// Thickness of a new partition.
    public static let partitionThickness: Double = 0.1
    /// Height of a new wall in a plan without walls.
    public static let wallHeight: Double = 2.5
    /// What a door without a known swing starts from when it is flipped.
    public static let doorSwing = DoorSwing(hinge: .start, side: .left)

    public static func width(of kind: FloorPlan.WallFeature.Kind) -> Double {
        switch kind {
        case .door: doorWidth
        case .window: windowWidth
        case .opening: openingWidth
        }
    }

    public static func height(of kind: FloorPlan.WallFeature.Kind) -> Double {
        switch kind {
        case .door: doorHeight
        case .window: windowHeight
        case .opening: openingHeight
        }
    }

    public static func sillHeight(of kind: FloorPlan.WallFeature.Kind) -> Double {
        switch kind {
        case .door, .opening: 0
        case .window: windowSillHeight
        }
    }
}

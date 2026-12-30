import Foundation

// Plan correction and replanning (Phase 9, docs/adr/0006).
//
// The scanned `floorplan.json` is never changed. The plan editor works on a
// `PlanEditState` (the edited plan and its locked lengths), which is stored in its own
// file (`PlanEditDocument`, `PlanEditStoring`). `CurrentPlanResolver` is the one place
// that decides whether a room shows the scan or the edited plan.

/// One end of a wall, or of a door, window or opening along its wall.
public enum PlanWallEnd: String, Codable, CaseIterable, Sendable {
    case start
    case end

    public var opposite: PlanWallEnd {
        switch self {
        case .start: .end
        case .end: .start
        }
    }
}

/// A door, window or opening of a plan, by kind and id.
public struct PlanFeatureRef: Hashable, Sendable {
    public var kind: FloorPlan.WallFeature.Kind
    public var id: UUID

    public init(kind: FloorPlan.WallFeature.Kind, id: UUID) {
        self.kind = kind
        self.id = id
    }
}

/// A wall length the user typed and locked. No later edit may change the length of that
/// wall without the user unlocking it first (the rule is in `PlanEditInvariants`).
public struct WallLengthLock: Codable, Hashable, Identifiable, Sendable {
    /// `FloorPlan.Wall.id`.
    public var wallID: UUID
    /// The locked length in metres: the value the user typed.
    public var lengthMeters: Double

    public init(wallID: UUID, lengthMeters: Double) {
        self.wallID = wallID
        self.lengthMeters = lengthMeters
    }

    public var id: UUID { wallID }
}

/// What the plan editor works on: the edited plan and its locked wall lengths. A value;
/// every edit makes a new one (`PlanEditing.apply`).
public struct PlanEditState: Equatable, Sendable {
    public var plan: FloorPlan
    /// At most one lock per wall is used (the first).
    public var locks: [WallLengthLock]

    public init(plan: FloorPlan, locks: [WallLengthLock] = []) {
        self.plan = plan
        self.locks = locks
    }

    /// The lock of the wall, when its length is locked.
    public func lock(forWall wallID: UUID) -> WallLengthLock? {
        locks.first { $0.wallID == wallID }
    }

    public func isLocked(wallID: UUID) -> Bool {
        lock(forWall: wallID) != nil
    }

    /// A copy with the wall's lock replaced by `lock`; `nil` unlocks the wall.
    public func settingLock(_ lock: WallLengthLock?, forWall wallID: UUID) -> PlanEditState {
        var copy = self
        copy.locks.removeAll { $0.wallID == wallID }
        if let lock { copy.locks.append(lock) }
        return copy
    }

    /// A copy without the locks of walls that are not in the plan.
    public func droppingDanglingLocks() -> PlanEditState {
        let wallIDs = Set(plan.walls.map(\.id))
        var copy = self
        copy.locks.removeAll { !wallIDs.contains($0.wallID) }
        return copy
    }
}

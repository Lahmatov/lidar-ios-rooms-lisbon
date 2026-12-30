import Foundation

/// A side of a wall, seen in the top-down plan while looking from the wall's `start` to
/// its `end`: the same convention as `DoorSwing.Side` and `PlanGeometry.normal(of:side:)`.
public enum WallSide: String, Codable, CaseIterable, Sendable {
    case left
    case right

    public var opposite: WallSide {
        switch self {
        case .left: .right
        case .right: .left
        }
    }

    /// The side as `PlanGeometry.normal(of:side:)` takes it.
    public var swingSide: DoorSwing.Side {
        switch self {
        case .left: .left
        case .right: .right
        }
    }
}

/// One finishable wall surface of a room.
///
/// - `wall`: one side of a `FloorPlan.Wall`. A partition stored once has two faces, one
///   per room; a partition stored as two parallel walls has one face per copy (the sides
///   facing each other are inside the partition). A side that runs past several rooms is
///   the same reference in each of them; every room keeps its own finish for its part.
/// - `roomEdge`: edge `index` of a room's outline (from corner `index` to the next one),
///   for a room that has no walls. Its height is assumed.
public enum WallFaceRef: Codable, Hashable, Sendable {
    case wall(id: UUID, side: WallSide)
    case roomEdge(roomID: UUID, index: Int)
}

/// A finish for one wall face that differs from the room's wall default.
public struct WallFaceFinish: Codable, Hashable, Sendable {
    public var face: WallFaceRef
    public var finish: FinishSpec

    public init(face: WallFaceRef, finish: FinishSpec) {
        self.face = face
        self.finish = finish
    }
}

/// A place in a room that a finish can be assigned to.
public enum RoomSurface: Hashable, Sendable {
    /// Every wall face of the room without an override.
    case wallDefault
    /// One wall face (an override of the default).
    case wallFace(WallFaceRef)
    case floor
    case ceiling
    case skirting

    public var surfaceKind: FinishSurfaceKind {
        switch self {
        case .wallDefault, .wallFace: .wall
        case .floor: .floor
        case .ceiling: .ceiling
        case .skirting: .skirting
        }
    }
}

/// The finishes chosen for one room. `nil` means "not chosen yet": the surface keeps
/// its standard look and is left out of the estimate. A finish of kind `noFinish` is a
/// deliberate "leave as it is" (for a wall face it switches the room default off).
public struct RoomFinishes: Codable, Equatable, Identifiable, Sendable {
    /// `FloorPlan.Room.id`. May point to a room that no longer exists; such an entry is
    /// kept in the file and ignored by the estimate and the 3D view.
    public var roomID: UUID
    public var wallDefault: FinishSpec?
    /// At most one entry per face is used (the first).
    public var wallOverrides: [WallFaceFinish]
    public var floor: FinishSpec?
    public var ceiling: FinishSpec?
    public var skirting: FinishSpec?

    public init(
        roomID: UUID,
        wallDefault: FinishSpec? = nil,
        wallOverrides: [WallFaceFinish] = [],
        floor: FinishSpec? = nil,
        ceiling: FinishSpec? = nil,
        skirting: FinishSpec? = nil
    ) {
        self.roomID = roomID
        self.wallDefault = wallDefault
        self.wallOverrides = wallOverrides
        self.floor = floor
        self.ceiling = ceiling
        self.skirting = skirting
    }

    public var id: UUID { roomID }

    /// `true` when nothing is chosen for the room.
    public var isEmpty: Bool {
        wallDefault == nil && wallOverrides.isEmpty && floor == nil && ceiling == nil && skirting == nil
    }

    /// What is stored for `surface`: for a wall face its own override only.
    public func finish(for surface: RoomSurface) -> FinishSpec? {
        switch surface {
        case .wallDefault: return wallDefault
        case .wallFace(let face): return wallOverrides.first { $0.face == face }?.finish
        case .floor: return floor
        case .ceiling: return ceiling
        case .skirting: return skirting
        }
    }

    /// The finish a wall face shows and is estimated with: its override, else the
    /// room's wall default.
    public func effectiveWallFinish(for face: WallFaceRef) -> FinishSpec? {
        finish(for: .wallFace(face)) ?? wallDefault
    }

    /// A copy with `finish` on `surface`; `nil` removes the choice (for a wall face: the
    /// override, so the face follows the room default again).
    public func setting(_ finish: FinishSpec?, for surface: RoomSurface) -> RoomFinishes {
        var copy = self
        switch surface {
        case .wallDefault:
            copy.wallDefault = finish
        case .wallFace(let face):
            copy.wallOverrides.removeAll { $0.face == face }
            if let finish { copy.wallOverrides.append(WallFaceFinish(face: face, finish: finish)) }
        case .floor:
            copy.floor = finish
        case .ceiling:
            copy.ceiling = finish
        case .skirting:
            copy.skirting = finish
        }
        return copy
    }
}

/// The finishes of a room scan, stored as `finishes.json` in the scan folder
/// (`FinishesStoring`, docs/adr/0005). It only refers to the plan by room and wall ids
/// and never changes `floorplan.json`. Ids that match nothing are tolerated.
///
/// **Versioning:** `schemaVersion` is checked by `FinishesCodec`. Bump
/// `currentSchemaVersion` for changes an older app could not read.
public struct FinishesDocument: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let assumedWallHeightRange: ClosedRange<Double> = 1.5...6
    /// Estimate: used only for rooms without walls, and always flagged in the output.
    public static let defaultAssumedWallHeight: Double = 2.5

    public var schemaVersion: Int
    /// At most one entry per room is used (the first).
    public var rooms: [RoomFinishes]
    /// Wall height in metres for rooms that have no walls in the plan.
    public var assumedWallHeight: Double

    public init(
        rooms: [RoomFinishes] = [],
        assumedWallHeight: Double = FinishesDocument.defaultAssumedWallHeight,
        schemaVersion: Int = FinishesDocument.currentSchemaVersion
    ) {
        self.schemaVersion = schemaVersion
        self.rooms = rooms
        self.assumedWallHeight = assumedWallHeight
    }

    /// Nothing chosen, default settings: what a scan without `finishes.json` has.
    public static let empty = FinishesDocument()

    /// `true` when no room has a choice (settings do not count).
    public var hasNoFinishes: Bool {
        for room in rooms where !room.isEmpty { return false }
        return true
    }

    /// The stored entry of the room; `nil` when nothing was ever chosen for it.
    public func room(id: UUID) -> RoomFinishes? {
        rooms.first { $0.roomID == id }
    }

    /// The entry of the room, empty when there is none.
    public func finishes(forRoom id: UUID) -> RoomFinishes {
        room(id: id) ?? RoomFinishes(roomID: id)
    }

    /// A copy with `finish` on `surface` of the room (see `RoomFinishes.setting`). An
    /// entry that becomes empty is removed.
    public func setting(_ finish: FinishSpec?, for surface: RoomSurface, inRoom roomID: UUID) -> FinishesDocument {
        replacing(finishes(forRoom: roomID).setting(finish, for: surface))
    }

    /// A copy with `finish` on `surface` in every room of `roomIDs` ("apply to all
    /// rooms"). Meant for room-wide surfaces; wall-face overrides of the rooms are kept.
    public func setting(_ finish: FinishSpec?, for surface: RoomSurface, inRooms roomIDs: [UUID]) -> FinishesDocument {
        var copy = self
        for roomID in roomIDs {
            copy = copy.setting(finish, for: surface, inRoom: roomID)
        }
        return copy
    }

    /// A copy with the entry of `room.roomID` replaced (added, or removed when empty).
    public func replacing(_ room: RoomFinishes) -> FinishesDocument {
        var copy = self
        let index = copy.rooms.firstIndex { $0.roomID == room.roomID }
        if let index {
            if room.isEmpty {
                copy.rooms.remove(at: index)
            } else {
                copy.rooms[index] = room
            }
        } else if !room.isEmpty {
            copy.rooms.append(room)
        }
        return copy
    }
}

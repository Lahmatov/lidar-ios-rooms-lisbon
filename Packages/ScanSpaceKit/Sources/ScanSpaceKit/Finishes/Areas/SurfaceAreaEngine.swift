import Foundation

/// Measures the finishable surfaces of a `FloorPlan` (Phase 8). Pure geometry: it never
/// traps and never changes the plan; elements it cannot use are skipped.
///
/// - A wall face belongs to the room its side looks into (`SurfaceAreaEngine+Faces`). A
///   side that runs past several rooms has one face per room, each only as long as the
///   part beside that room (`SurfaceAreaEngine+Stretches`).
/// - A door, window or opening counts on every face of every wall it goes through
///   (`SurfaceAreaEngine+Openings`).
/// - A room no wall face looks into gets its outline's edges as faces, with an assumed
///   height. A room with some walls gets no faces for the missing ones; their length is
///   reported instead (`SurfaceAreaEngine+MissingWalls`).
///
/// Simplification: a face beside one room has the length of the wall's reference line, so
/// it does not account for wall thickness at corners.
public enum SurfaceAreaEngine {
    /// Upper bound for each pass that compares every element of one kind with every
    /// element of another (walls with walls, walls with room corners, features with walls
    /// or edges). A real plan needs a few thousand checks; `FloorPlanCodec` allows 20 000
    /// elements, so above the bound the pass is skipped and only stored ids are used.
    static let maximumPairChecks = 1_000_000

    /// Name of the group of wall faces that belong to no room.
    static let otherWallsName = "Other walls"

    /// Outlines with a smaller area (square metres) are degenerate, as in
    /// `FloorPlanValidator`.
    static let minimumRoomArea: Double = 1e-9

    /// Rooms, walls and features that repeat the id of an earlier usable one are skipped,
    /// so every face, room and opening in the report has its own identity.
    ///
    /// - Returns: one `RoomSurfaceMeasurement` per room in plan order, then the group of
    ///   wall faces that belong to no room when there are any.
    public static func measure(
        _ plan: FloorPlan,
        options: SurfaceMeasureOptions = SurfaceMeasureOptions()
    ) -> PlanSurfaceReport {
        let rooms = measuredRooms(of: plan)
        let walls = measuredWalls(of: plan)
        let features = measuredFeatures(of: plan)
        let openings = openingsByWall(walls: walls, features: features)

        var facesByRoom: [UUID: [WallFaceMeasurement]] = [:]
        var otherFaces: [WallFaceMeasurement] = []
        for face in wallFaces(walls: walls, rooms: rooms, openings: openings) {
            if let roomID = face.roomID {
                facesByRoom[roomID, default: []].append(face)
            } else {
                otherFaces.append(face)
            }
        }

        let edgeFaces = roomEdgeFaces(
            rooms: rooms.filter { facesByRoom[$0.id] == nil },
            height: assumedHeight(for: options),
            features: features
        )
        var measurements: [RoomSurfaceMeasurement] = rooms.map { room in
            let walled = facesByRoom[room.id]
            let faces: [WallFaceMeasurement] = walled ?? edgeFaces[room.id] ?? []
            return RoomSurfaceMeasurement(
                roomID: room.id,
                name: room.name,
                floorArea: room.floorArea,
                perimeter: room.perimeter,
                faces: faces,
                usesAssumedHeight: walled == nil && !faces.isEmpty,
                missingWallLength: walled.map { missingWallLength(of: room, faces: $0) } ?? 0
            )
        }
        if !otherFaces.isEmpty {
            measurements.append(otherWalls(otherFaces))
        }
        return PlanSurfaceReport(rooms: measurements)
    }

    private static func otherWalls(_ faces: [WallFaceMeasurement]) -> RoomSurfaceMeasurement {
        RoomSurfaceMeasurement(
            roomID: nil,
            name: otherWallsName,
            floorArea: 0,
            perimeter: faces.reduce(0) { $0 + $1.length },
            faces: faces
        )
    }

    /// The option moved into the range `FinishesDocument` allows.
    private static func assumedHeight(for options: SurfaceMeasureOptions) -> Double {
        FinishBounds.clamped(
            options.assumedWallHeight,
            to: FinishesDocument.assumedWallHeightRange,
            fallback: FinishesDocument.defaultAssumedWallHeight
        )
    }
}

// MARK: - Usable input

extension SurfaceAreaEngine {
    /// A room reduced to what the measurement needs.
    struct MeasuredRoom {
        var id: UUID
        var name: String
        /// Empty for a degenerate outline.
        var corners: [PlanPoint]
        var floorArea: Double
        var perimeter: Double
        /// `nil` when the outline has no finite centre.
        var center: PlanPoint?
    }

    /// A wall with a finite, positive length and height.
    struct MeasuredWall {
        var wall: FloorPlan.Wall
        var line: FaceLine
    }

    /// A door, window or opening with a finite, positive size.
    struct MeasuredFeature {
        var feature: FloorPlan.WallFeature
        var line: FaceLine
    }

    static func isFinite(_ point: PlanPoint) -> Bool {
        point.x.isFinite && point.z.isFinite
    }

    static func measuredRooms(of plan: FloorPlan) -> [MeasuredRoom] {
        var seen = Set<UUID>()
        var rooms: [MeasuredRoom] = []
        for (index, room) in plan.rooms.enumerated() where seen.insert(room.id).inserted {
            rooms.append(measuredRoom(room, number: index + 1))
        }
        return rooms
    }

    private static func measuredRoom(_ room: FloorPlan.Room, number: Int) -> MeasuredRoom {
        let trimmed = room.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let center = PlanGeometry.centroid(of: room.polygon).flatMap { isFinite($0) ? $0 : nil }
        let area = PlanGeometry.area(of: room.polygon)
        let perimeter = outlineLength(room.polygon)
        let isUsable = area.isFinite && area > minimumRoomArea && perimeter.isFinite
        return MeasuredRoom(
            id: room.id,
            name: trimmed.isEmpty ? "Room \(number)" : trimmed,
            corners: isUsable ? room.polygon : [],
            floorArea: isUsable ? area : 0,
            perimeter: isUsable ? perimeter : 0,
            center: center
        )
    }

    /// Length of the closed outline.
    private static func outlineLength(_ corners: [PlanPoint]) -> Double {
        guard var previous = corners.last else { return 0 }
        var total = 0.0
        for corner in corners {
            total += PlanGeometry.distance(previous, corner)
            previous = corner
        }
        return total
    }

    static func measuredWalls(of plan: FloorPlan) -> [MeasuredWall] {
        var seen = Set<UUID>()
        var walls: [MeasuredWall] = []
        for wall in plan.walls {
            guard wall.height.isFinite, wall.height > 0,
                  let line = FaceLine(from: wall.start, to: wall.end),
                  (line.length * wall.height).isFinite,
                  seen.insert(wall.id).inserted
            else { continue }
            walls.append(MeasuredWall(wall: wall, line: line))
        }
        return walls
    }

    static func measuredFeatures(of plan: FloorPlan) -> [MeasuredFeature] {
        var seen = Set<UUID>()
        var features: [MeasuredFeature] = []
        for feature in plan.wallFeatures {
            guard feature.height.isFinite, feature.height > 0, feature.sillHeight.isFinite,
                  let line = FaceLine(from: feature.start, to: feature.end),
                  seen.insert(feature.id).inserted
            else { continue }
            features.append(MeasuredFeature(feature: feature, line: line))
        }
        return features
    }
}

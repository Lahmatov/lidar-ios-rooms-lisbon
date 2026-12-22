import Foundation
import simd

/// Builds the app's `FloorPlan` from the plain copies of RoomPlan's results
/// (`CapturedStructureDTO`). Pure: no RoomPlan, no IO, same input gives the same output.
/// Output order follows input order and every element keeps its DTO id.
///
/// Mapping rules (see the conventions on `FloorPlan`, `CapturedSurfaceDTO` and `CapturedPose`):
/// - Surfaces and objects with non-finite values, negative sizes or a width of about
///   1 mm or less are skipped rather than failing the whole scan.
/// - Floor level (`y == 0` in the plan) is the lowest wall bottom of the structure
///   (without walls: the lowest floor surface; without either: world `y == 0`). Every
///   elevation is measured from it and clamped to `>= 0`.
/// - A wall runs along its transform's local X axis: `start`/`end` are the centre
///   ∓ half the width, projected to `(x, z)`; `height` is `dimensions.y`, `thickness`
///   is `dimensions.z` when measured, else `defaultWallThickness`.
/// - Doors, windows and openings get their span the same way, are attached to their
///   parent wall (or the nearest parallel one), snapped onto its line and clamped to its
///   span; one that ends up (almost) zero wide is moved to the nearest other parallel wall
///   or dropped. A feature a multi-room structure reports twice (once per room) is kept
///   once. An opening from the floor across (almost) the whole wall is snapped to the
///   wall's ends and the floor, so it leaves no sliver of wall.
/// - A room's outline is built from its walls, else from its floor surface, else from
///   the bounding box of its walls (see `FloorPlanMapper+Rooms.swift`).
/// - Objects keep their category, size and centre; `rotationDegrees` is the yaw of the
///   transform, aligned to the nearest wall when it stands right next to it and is
///   almost parallel or perpendicular to it (RoomPlan's boxes jitter by a few degrees).
public enum FloorPlanMapper {
    /// RoomPlan reports walls as surfaces without thickness; scanned walls get this
    /// nominal thickness in metres.
    public static let defaultWallThickness: Double = 0.1

    // MARK: Tolerances

    /// Surfaces and objects at most this wide (metres) are noise and skipped.
    static let minimumWidth: Double = 0.001
    /// A wall depth (metres) at or below this counts as "not measured".
    static let minimumMeasuredThickness: Double = 0.01
    /// Share of a surface's (unit) local X axis that must lie in the horizontal plane
    /// for it to define a direction in the plan; steeper surfaces are skipped.
    static let minimumHorizontalAxisShare: Double = 0.2
    /// Largest distance (metres) from a feature's midpoint to a wall it is attached to
    /// when RoomPlan reported no parent.
    static let featureAttachDistance: Double = 0.3
    /// `|dot|` of two unit directions above which they count as parallel.
    static let parallelDotThreshold: Double = 0.9
    /// Largest gap (metres) between two wall endpoints that are joined into a corner.
    static let cornerJoinDistance: Double = 0.25
    /// Largest distance (metres) a corner may move from the joined endpoints towards the
    /// intersection of the two wall lines; nearly parallel walls use the midpoint instead.
    static let maximumCornerShift: Double = 0.5
    /// `|cross|` of two unit directions below which their lines count as parallel
    /// (about 5.7°), so no intersection is computed.
    static let parallelCrossThreshold: Double = 0.1
    /// Outlines with a smaller area (square metres) are degenerate.
    static let minimumRoomArea: Double = 0.01
    /// Largest distance (metres) between the lines of two parallel features of the same
    /// kind that can still be one feature reported twice (by the two rooms sharing a
    /// partition, whose wall copies may be a wall thickness apart).
    static let duplicateFeatureLineDistance: Double = 0.3
    /// Two such features are one when they overlap by more than this share of the longer one.
    static let duplicateFeatureOverlapShare: Double = 0.8
    /// An opening whose bottom is at most this high (metres) starts at the floor.
    static let openingFloorSnapHeight: Double = 0.05
    /// An opening from the floor whose ends are both within this distance (metres) of its
    /// wall's ends spans the whole wall: its ends and sill are snapped to the wall's.
    static let openingWallEndSnapDistance: Double = 0.05
    /// Largest angle (degrees) between an object's yaw and a wall's direction, modulo 90°,
    /// for the object to be aligned to that wall.
    static let objectWallAlignmentDegrees: Double = 5
    /// Largest distance (metres) from an object's footprint to the nearest wall for it to
    /// count as standing against that wall.
    static let objectWallAlignmentDistance: Double = 0.1

    /// - Returns: a plan with `FloorPlan.currentSchemaVersion`. An empty structure
    ///   gives `FloorPlan.empty`; surfaces with unusable values (non-finite, zero
    ///   width) are skipped rather than failing the whole scan.
    public static func makeFloorPlan(from structure: CapturedStructureDTO) -> FloorPlan {
        let surfaces = structure.surfaces.filter { isUsable($0) }
        let capturedObjects = structure.objects.filter { isUsable($0) }
        let capturedRooms = uniqueRooms(structure.rooms)
        let roomIDs = Set(capturedRooms.map(\.id))
        let floorY = floorLevel(of: surfaces)

        let walls = makeWalls(from: surfaces, roomIDs: roomIDs)
        let rooms = makeRooms(from: capturedRooms, walls: walls, surfaces: surfaces)
        let objects = capturedObjects.map { object in
            makeObject(from: object, floorY: floorY, rooms: rooms, roomIDs: roomIDs, walls: walls)
        }
        return FloorPlan(
            rooms: rooms,
            walls: walls,
            doors: withoutDuplicates(makeDoors(from: surfaces, walls: walls), wallID: \.wallID, walls: walls),
            windows: withoutDuplicates(
                makeWindows(from: surfaces, walls: walls, floorY: floorY), wallID: \.wallID, walls: walls
            ),
            openings: withoutDuplicates(
                makeOpenings(from: surfaces, walls: walls, floorY: floorY), wallID: \.wallID, walls: walls
            ),
            objects: objects,
            schemaVersion: FloorPlan.currentSchemaVersion
        )
    }
}

// MARK: - Validation

extension FloorPlanMapper {
    static func isUsable(_ surface: CapturedSurfaceDTO) -> Bool {
        hasUsableSize(surface.dimensions) && isFinite(surface.transform)
    }

    static func isUsable(_ object: CapturedObjectDTO) -> Bool {
        hasUsableSize(object.dimensions) && isFinite(object.transform)
    }

    /// Finite, not negative, and wider than `minimumWidth`.
    static func hasUsableSize(_ dimensions: SIMD3<Float>) -> Bool {
        isFinite(dimensions)
            && Double(dimensions.x) > minimumWidth
            && dimensions.y >= 0
            && dimensions.z >= 0
    }

    static func isFinite<Vector: SIMD>(_ vector: Vector) -> Bool where Vector.Scalar == Float {
        vector.indices.allSatisfy { vector[$0].isFinite }
    }

    static func isFinite(_ matrix: simd_float4x4) -> Bool {
        isFinite(matrix.columns.0) && isFinite(matrix.columns.1)
            && isFinite(matrix.columns.2) && isFinite(matrix.columns.3)
    }

    /// `roomID` when it names a room of the structure, else `nil`.
    static func knownRoomID(_ roomID: UUID?, in roomIDs: Set<UUID>) -> UUID? {
        guard let roomID, roomIDs.contains(roomID) else { return nil }
        return roomID
    }
}

// MARK: - Floor level and spans

extension FloorPlanMapper {
    /// World y of the floor: the lowest wall bottom; without walls the lowest floor
    /// surface; otherwise 0.
    static func floorLevel(of surfaces: [CapturedSurfaceDTO]) -> Double {
        let wallBottoms = surfaces
            .filter { $0.category == .wall }
            .map { centerY(of: $0.transform) - Double($0.dimensions.y) / 2 }
        if let lowestWallBottom = wallBottoms.min() { return lowestWallBottom }
        let floorLevels = surfaces
            .filter { $0.category == .floor }
            .map { centerY(of: $0.transform) }
        return floorLevels.min() ?? 0
    }

    /// Height of world `y` above the floor, clamped to `>= 0` (scans put things a few
    /// centimetres below the floor; nothing in the plan lies under it).
    static func heightAboveFloor(_ y: Double, floorY: Double) -> Double {
        max(0, y - floorY)
    }

    static func centerY(of transform: simd_float4x4) -> Double {
        Double(CapturedPose.position(of: transform).y)
    }

    static func planCenter(of transform: simd_float4x4) -> PlanPoint {
        let position = CapturedPose.position(of: transform)
        return PlanPoint(x: Double(position.x), z: Double(position.z))
    }

    /// A vertical surface reduced to the plan: its line along the local X axis.
    struct SurfaceSpan: PlanSpan {
        var start: PlanPoint
        var end: PlanPoint
        /// Unit vector from `start` to `end`.
        var direction: PlanPoint
    }

    /// The surface's width along its local X axis projected to `(x, z)`, centred on its
    /// position; `nil` when that axis is (nearly) vertical.
    static func span(of surface: CapturedSurfaceDTO) -> SurfaceSpan? {
        let xAxis = surface.transform.columns.0
        let axisLength = Double(simd_length(SIMD3<Float>(xAxis.x, xAxis.y, xAxis.z)))
        let horizontal = PlanPoint(x: Double(xAxis.x), z: Double(xAxis.z))
        guard axisLength > 0, horizontal.magnitude / axisLength >= minimumHorizontalAxisShare,
              let direction = PlanGeometry.direction(from: .zero, to: horizontal)
        else { return nil }
        let center = planCenter(of: surface.transform)
        let halfWidth = direction * (Double(surface.dimensions.x) / 2)
        return SurfaceSpan(start: center - halfWidth, end: center + halfWidth, direction: direction)
    }
}

// MARK: - Objects

extension FloorPlanMapper {
    static func makeObject(
        from object: CapturedObjectDTO,
        floorY: Double,
        rooms: [FloorPlan.Room],
        roomIDs: Set<UUID>,
        walls: [FloorPlan.Wall]
    ) -> FloorPlan.ExistingObject {
        let center = planCenter(of: object.transform)
        let height = Double(object.dimensions.y)
        let bottom = centerY(of: object.transform) - height / 2
        let roomID = knownRoomID(object.roomID, in: roomIDs)
            ?? rooms.first(where: { PlanGeometry.contains(center, in: $0.polygon) })?.id
        var mapped = FloorPlan.ExistingObject(
            id: object.id,
            category: categoryName(object.category),
            roomID: roomID,
            center: center,
            elevation: heightAboveFloor(bottom, floorY: floorY),
            width: Double(object.dimensions.x),
            depth: Double(object.dimensions.z),
            height: height,
            rotationDegrees: Double(CapturedPose.yaw(of: object.transform)) * 180 / .pi
        )
        mapped.rotationDegrees = alignedRotationDegrees(of: mapped, walls: walls)
        return mapped
    }

    /// The object's rotation turned onto the nearest wall's direction (modulo 90°) when
    /// its footprint is within `objectWallAlignmentDistance` of that wall and its yaw
    /// within `objectWallAlignmentDegrees` of it; otherwise unchanged. Result in (−180, 180].
    static func alignedRotationDegrees(of object: FloorPlan.ExistingObject, walls: [FloorPlan.Wall]) -> Double {
        let footprint = object.footprint
        var nearest: (distance: Double, direction: PlanPoint)?
        for wall in walls {
            guard let direction = PlanGeometry.direction(from: wall.start, to: wall.end) else { continue }
            let distances = footprint.map {
                PlanGeometry.closestPoint(to: $0, onSegmentFrom: wall.start, to: wall.end).distance
            }
            guard let distance = distances.min(), distance.isFinite else { continue }
            if let current = nearest, current.distance <= distance { continue }
            nearest = (distance, direction)
        }
        guard let nearest, nearest.distance <= objectWallAlignmentDistance else { return object.rotationDegrees }
        let wallYaw = PlanGeometry.rotationRadians(forWidthAxis: nearest.direction)
        let quarterTurn: Double = .pi / 2
        let deviation = (object.rotationRadians - wallYaw).remainder(dividingBy: quarterTurn)
        let limit: Double = objectWallAlignmentDegrees * .pi / 180
        guard deviation.isFinite, abs(deviation) <= limit else { return object.rotationDegrees }
        let deviationDegrees: Double = deviation * 180 / .pi
        return normalizedDegrees(object.rotationDegrees - deviationDegrees)
    }

    /// `degrees` folded into (−180, 180].
    static func normalizedDegrees(_ degrees: Double) -> Double {
        let folded = degrees.remainder(dividingBy: 360)
        return folded <= -180 ? folded + 360 : folded
    }

    /// The scan's category trimmed, or `PlanObjectCategory.unknown` when it is blank.
    static func categoryName(_ category: String) -> String {
        let trimmed = category.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? PlanObjectCategory.unknown : trimmed
    }
}

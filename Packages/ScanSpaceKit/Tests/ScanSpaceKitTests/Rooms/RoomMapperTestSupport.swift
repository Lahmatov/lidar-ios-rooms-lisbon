import Foundation
import simd
@testable import ScanSpaceKit

/// Hand-made RoomPlan DTOs and tolerance checks for `FloorPlanMapperTests`.
///
/// Every transform is built with `CapturedPose.matrix(position:yaw:)` (or, for floors,
/// an explicit upright-normal matrix), so the tests exercise the documented conventions
/// rather than re-deriving them. DTO values are `Float`, so plan values are compared
/// with a tolerance, never exactly.
enum RoomMapperTestSupport {
    /// Float transforms carry ~1e-7 relative error; 0.1 mm is far below anything visible.
    static let defaultTolerance = 1e-4

    // MARK: Tolerance checks

    static func isClose(_ a: Double, _ b: Double, tolerance: Double = RoomMapperTestSupport.defaultTolerance) -> Bool {
        abs(a - b) <= tolerance
    }

    static func isClose(
        _ a: PlanPoint,
        _ b: PlanPoint,
        tolerance: Double = RoomMapperTestSupport.defaultTolerance
    ) -> Bool {
        isClose(a.x, b.x, tolerance: tolerance) && isClose(a.z, b.z, tolerance: tolerance)
    }

    /// `polygon` has exactly the `expected` corners, in any start corner and winding.
    static func hasCorners(
        _ polygon: [PlanPoint],
        _ expected: [PlanPoint],
        tolerance: Double = RoomMapperTestSupport.defaultTolerance
    ) -> Bool {
        polygon.count == expected.count
            && expected.allSatisfy { corner in polygon.contains { isClose($0, corner, tolerance: tolerance) } }
    }

    /// Distance from `point` to the segment of `wall`.
    static func distance(of point: PlanPoint, toWall wall: FloorPlan.Wall) -> Double {
        PlanGeometry.closestPoint(to: point, onSegmentFrom: wall.start, to: wall.end).distance
    }

    // MARK: Poses

    static func vector(_ point: PlanPoint, y: Double) -> SIMD3<Float> {
        SIMD3<Float>(Float(point.x), Float(y), Float(point.z))
    }

    static func pose(center: PlanPoint, y: Double, yawDegrees: Double = 0) -> simd_float4x4 {
        CapturedPose.matrix(position: vector(center, y: y), yaw: Float(yawDegrees * .pi / 180))
    }

    // MARK: Vertical surfaces

    /// A wall, door, window or opening whose local X axis runs from `start` to `end` in
    /// the plan, with its bottom edge at `bottom` (world y).
    static func surface(
        _ category: CapturedSurfaceDTO.Category,
        id: UUID,
        from start: PlanPoint,
        to end: PlanPoint,
        bottom: Double = 0,
        height: Double,
        depth: Double = 0,
        parentID: UUID? = nil,
        roomID: UUID? = nil
    ) -> CapturedSurfaceDTO {
        let delta = end - start
        let yaw = PlanGeometry.rotationRadians(forWidthAxis: delta)
        let center = PlanGeometry.point(atFraction: 0.5, from: start, to: end)
        return CapturedSurfaceDTO(
            id: id,
            category: category,
            dimensions: SIMD3<Float>(Float(delta.magnitude), Float(height), Float(depth)),
            transform: CapturedPose.matrix(position: vector(center, y: bottom + height / 2), yaw: Float(yaw)),
            parentID: parentID,
            roomID: roomID
        )
    }

    static func wall(
        _ id: UUID,
        from start: PlanPoint,
        to end: PlanPoint,
        floorY: Double = 0,
        height: Double = 2.5,
        depth: Double = 0,
        roomID: UUID? = nil
    ) -> CapturedSurfaceDTO {
        surface(.wall, id: id, from: start, to: end, bottom: floorY, height: height, depth: depth, roomID: roomID)
    }

    /// The four walls of an axis-aligned rectangle, in the order north (min z), east
    /// (max x), south (max z), west (min x), running clockwise on screen.
    /// Ids are `firstID`, `firstID + 1`, `firstID + 2`, `firstID + 3`.
    static func rectangleWalls(
        firstID: UInt8,
        minX: Double,
        minZ: Double,
        maxX: Double,
        maxZ: Double,
        floorY: Double = 0,
        roomID: UUID? = nil
    ) -> [CapturedSurfaceDTO] {
        let northWest = PlanPoint(x: minX, z: minZ)
        let northEast = PlanPoint(x: maxX, z: minZ)
        let southEast = PlanPoint(x: maxX, z: maxZ)
        let southWest = PlanPoint(x: minX, z: maxZ)
        let corners = [(northWest, northEast), (northEast, southEast), (southEast, southWest), (southWest, northWest)]
        return corners.enumerated().map { offset, pair in
            wall(RoomTestIDs.id(firstID + UInt8(offset)), from: pair.0, to: pair.1, floorY: floorY, roomID: roomID)
        }
    }

    /// Corners of an axis-aligned rectangle (for comparisons).
    static func rectangle(minX: Double, minZ: Double, maxX: Double, maxZ: Double) -> [PlanPoint] {
        [
            PlanPoint(x: minX, z: minZ), PlanPoint(x: maxX, z: minZ),
            PlanPoint(x: maxX, z: maxZ), PlanPoint(x: minX, z: maxZ),
        ]
    }

    // MARK: Floors

    /// A floor surface: local Z (its normal) points up (+Y), local X runs along +x and
    /// local Y along −z. So the local point `(a, b, 0)` lands at plan
    /// `(center.x + a, center.z − b)`.
    static func floor(
        _ id: UUID,
        center: PlanPoint,
        y: Double = 0,
        width: Double,
        length: Double,
        corners: [SIMD3<Float>] = [],
        roomID: UUID? = nil
    ) -> CapturedSurfaceDTO {
        let transform = simd_float4x4(columns: (
            SIMD4<Float>(1, 0, 0, 0),
            SIMD4<Float>(0, 0, -1, 0),
            SIMD4<Float>(0, 1, 0, 0),
            SIMD4<Float>(Float(center.x), Float(y), Float(center.z), 1)
        ))
        return CapturedSurfaceDTO(
            id: id,
            category: .floor,
            dimensions: SIMD3<Float>(Float(width), Float(length), 0),
            transform: transform,
            roomID: roomID,
            polygonCorners: corners
        )
    }

    // MARK: Objects

    static func object(
        _ id: UUID,
        category: String,
        center: PlanPoint,
        bottom: Double = 0,
        width: Double,
        height: Double,
        depth: Double,
        yawDegrees: Double = 0,
        roomID: UUID? = nil
    ) -> CapturedObjectDTO {
        CapturedObjectDTO(
            id: id,
            category: category,
            dimensions: SIMD3<Float>(Float(width), Float(height), Float(depth)),
            transform: pose(center: center, y: bottom + height / 2, yawDegrees: yawDegrees),
            roomID: roomID
        )
    }
}

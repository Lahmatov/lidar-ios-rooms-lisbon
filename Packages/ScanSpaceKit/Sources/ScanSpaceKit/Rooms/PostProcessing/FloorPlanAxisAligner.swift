import Foundation

/// Turns a scanned plan so that its main wall direction runs along the plan's x and z axes.
///
/// RoomPlan's world axes follow the phone's heading when the scan started, so the walls of
/// a scan can stand at any angle. The layout editor, the rotation steps, the wall snapping
/// and the assistant all work along the plan axes, so the whole plan (walls, features, room
/// outlines and objects) is turned once, before the clean-up. Sizes, ids, references and
/// door swings (which are relative to the door) do not change.
public enum FloorPlanAxisAligner {
    /// Plans turned by this much or less (radians, about 0.006°, 1 mm over 17 m) count as
    /// aligned and come back unchanged.
    static let minimumAngleRadians: Double = 1e-4

    /// `plan` turned about the centre of its bounds by minus its main direction (at most
    /// 45° either way); the same plan when it is already aligned or has no usable walls.
    public static func aligned(_ plan: FloorPlan) -> FloorPlan {
        let main = mainAngleRadians(of: plan)
        guard main != 0, let center = plan.bounds?.center, FloorPlanCleanupGeometry.isFinite(center) else { return plan }
        return rotated(plan, byRadians: -main, about: center)
    }

    /// The angle (radians, −π/4…π/4, `atan2(dz, dx)` like a wall's direction) of the plan's
    /// main wall direction to the x axis; exactly 0 for an aligned plan or one without
    /// usable walls.
    static func mainAngleRadians(of plan: FloorPlan) -> Double {
        let walls = plan.walls.map { FloorPlanTrackedWall(wall: $0) }
        let usableCount = walls.filter(\.isUsable).count
        guard usableCount > 0, usableCount <= FloorPlanCleanupGeometry.maximumWallCount,
              let main = FloorPlanWallStraightener.mainDirectionRadians(of: walls, settings: .default),
              abs(main) > minimumAngleRadians
        else { return 0 }
        return main
    }

    /// The `rotationDegrees` (−45…45) of an item standing parallel to the plan's main wall
    /// direction; exactly 0 for an aligned plan. Plans saved before scans were aligned, and
    /// imported ones, can have any angle.
    static func mainRotationDegrees(of plan: FloorPlan) -> Double {
        let main = mainAngleRadians(of: plan)
        // A rotation about +Y turns the width axis towards −z: the opposite sense of `atan2(dz, dx)`.
        return main == 0 ? 0 : -main * 180 / .pi
    }

    /// `plan` with every position turned by `radians` (in the sense of `atan2(dz, dx)`)
    /// about `center`, and every object turned along.
    static func rotated(_ plan: FloorPlan, byRadians radians: Double, about center: PlanPoint) -> FloorPlan {
        let cosine = cos(radians)
        let sine = sin(radians)
        func turned(_ point: PlanPoint) -> PlanPoint {
            let offset = point - center
            let x: Double = offset.x * cosine - offset.z * sine
            let z: Double = offset.x * sine + offset.z * cosine
            return PlanPoint(x: center.x + x, z: center.z + z)
        }
        func turnedFeature<Feature: FloorPlanRefittableFeature>(_ feature: Feature) -> Feature {
            var result = feature
            result.start = turned(feature.start)
            result.end = turned(feature.end)
            return result
        }
        let degrees: Double = radians * 180 / .pi
        var result = plan
        result.rooms = plan.rooms.map { room in
            var moved = room
            moved.polygon = room.polygon.map { turned($0) }
            return moved
        }
        result.walls = plan.walls.map { wall in
            var moved = wall
            moved.start = turned(wall.start)
            moved.end = turned(wall.end)
            return moved
        }
        result.doors = plan.doors.map { turnedFeature($0) }
        result.windows = plan.windows.map { turnedFeature($0) }
        result.openings = plan.openings.map { turnedFeature($0) }
        result.objects = plan.objects.map { object in
            var moved = object
            moved.center = turned(object.center)
            moved.rotationDegrees = FloorPlanMapper.normalizedDegrees(object.rotationDegrees - degrees)
            return moved
        }
        return result
    }
}

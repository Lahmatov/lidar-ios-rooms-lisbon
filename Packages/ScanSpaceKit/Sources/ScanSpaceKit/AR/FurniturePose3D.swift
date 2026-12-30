import Foundation
import simd

/// Where a piece of furniture stands in 3D: THE mapping from a placement to a pose.
///
/// The SceneKit 3D view (`FloorPlanSceneBuilder.applyPose`) and the AR try-on both take
/// their node and entity transforms from this type, so the two views can never disagree
/// about where an item is or which way it faces.
///
/// Conventions (those of `FloorPlan`, `PlacedFurnitureSolid` and a normalised catalog
/// model): metres, +Y up; `position` is the centre of the item's footprint on the plane
/// its bottom rests on; `yawRadians` turns the item right-handed about +Y, so its width
/// axis (+X) points to `(cos yaw, −sin yaw)` in `(x, z)`. An item's model stands on
/// `y == 0` with its footprint centred on the origin, so applying the pose to the model
/// puts it in place without further offsets.
///
/// A pose is in whichever frame it was made for: the plan frame (`init(solid:)`,
/// `init(livePose:baseElevation:)`) or the AR world frame (`inWorld(_:)`).
public struct FurniturePose3D: Equatable, Sendable {
    public var position: SIMD3<Double>
    public var yawRadians: Double

    public init(position: SIMD3<Double>, yawRadians: Double) {
        self.position = position
        self.yawRadians = yawRadians
    }

    /// The committed pose of a placed item, in the plan frame: its footprint centre at
    /// its base elevation (0 on the floor, the top of the item below for a television on
    /// a unit), turned by the placement's rotation.
    public init(solid: PlacedFurnitureSolid) {
        self.init(
            position: SIMD3<Double>(solid.center.x, solid.baseElevation, solid.center.z),
            yawRadians: solid.rotationRadians
        )
    }

    /// The pose of an item under the finger, in the plan frame. A moving item keeps the
    /// height it had (`baseElevation`) until the gesture ends.
    public init(livePose: LivePlacementPose, baseElevation: Double) {
        self.init(
            position: SIMD3<Double>(livePose.position.x, baseElevation, livePose.position.z),
            yawRadians: livePose.rotationRadians
        )
    }

    public var isFinite: Bool {
        position.x.isFinite && position.y.isFinite && position.z.isFinite && yawRadians.isFinite
    }

    // MARK: Frames

    /// This plan-frame pose in the AR world frame.
    public func inWorld(_ alignment: PlanAlignment) -> FurniturePose3D {
        FurniturePose3D(
            position: alignment.worldPoint(of: PlanPoint(x: position.x, z: position.z), elevation: position.y),
            yawRadians: alignment.worldYaw(ofPlanRotation: yawRadians)
        )
    }

    /// This AR-world pose in the plan frame: the inverse of `inWorld(_:)`.
    public func inPlan(_ alignment: PlanAlignment) -> FurniturePose3D {
        let point = alignment.planPoint(ofWorld: position)
        return FurniturePose3D(
            position: SIMD3<Double>(point.x, alignment.elevation(ofWorld: position), point.z),
            yawRadians: alignment.planRotation(ofWorldYaw: yawRadians)
        )
    }

    /// This plan-frame pose as the layout editor's pose of placement `placementID`:
    /// the position on the plan and the rotation in degrees within `0..<360`. The height
    /// is dropped (the layout works it out from what the item stands on).
    public func livePose(placementID: UUID) -> LivePlacementPose {
        LivePlacementPose(
            placementID: placementID,
            position: PlanPoint(x: position.x, z: position.z),
            rotationDegrees: LayoutMath.normalizedDegrees(yawRadians * 180 / .pi)
        )
    }

    // MARK: Moving without gestures

    /// The pose shifted `right` and `forward` metres as seen from a camera with yaw
    /// `cameraYawRadians` (see `PlanAlignment.nudged`). The height stays.
    public func moved(right: Double, forward: Double, cameraYawRadians: Double) -> FurniturePose3D {
        guard right.isFinite, forward.isFinite, cameraYawRadians.isFinite else { return self }
        let offset = PlanAlignment.turned(SIMD2<Double>(right, -forward), byRadians: cameraYawRadians)
        var copy = self
        copy.position.x += offset.x
        copy.position.z += offset.y
        return copy
    }

    /// The pose turned by `radians` about its own vertical axis (positive is
    /// counter-clockwise seen from above).
    public func turned(byRadians radians: Double) -> FurniturePose3D {
        guard radians.isFinite else { return self }
        var copy = self
        copy.yawRadians = PlanAlignment.wrappedRadians(yawRadians + radians)
        return copy
    }

    // MARK: Renderer forms

    /// The rotation as a quaternion (right-handed about +Y), for RealityKit's
    /// `Transform.rotation` and SceneKit's `simdOrientation`.
    public var orientation: simd_quatd {
        simd_quatd(angle: yawRadians, axis: SIMD3<Double>(0, 1, 0))
    }

    /// The rigid transform that takes item space to this pose's frame: columns are the
    /// turned X axis, +Y, the turned Z axis and the position.
    public var matrix: simd_double4x4 {
        let cosine = cos(yawRadians)
        let sine = sin(yawRadians)
        return simd_double4x4(columns: (
            SIMD4<Double>(cosine, 0, -sine, 0),
            SIMD4<Double>(0, 1, 0, 0),
            SIMD4<Double>(sine, 0, cosine, 0),
            SIMD4<Double>(position.x, position.y, position.z, 1)
        ))
    }

    /// `matrix` in single precision, as renderers take it.
    public var floatMatrix: simd_float4x4 {
        let cosine = Float(cos(yawRadians))
        let sine = Float(sin(yawRadians))
        return simd_float4x4(columns: (
            SIMD4<Float>(cosine, 0, -sine, 0),
            SIMD4<Float>(0, 1, 0, 0),
            SIMD4<Float>(sine, 0, cosine, 0),
            SIMD4<Float>(Float(position.x), Float(position.y), Float(position.z), 1)
        ))
    }

    /// The position in single precision.
    public var floatPosition: SIMD3<Float> {
        SIMD3<Float>(Float(position.x), Float(position.y), Float(position.z))
    }
}

import Foundation
import simd

// Value types of the AR furniture try-on (Phase 10, docs/adr/0008). Everything here is
// plain data in the AR world frame (metres, +Y up, see `PlanAlignment.swift`), so the
// view model and its tests never see ARKit or RealityKit.

/// The two ways to try furniture on.
public enum ARTryOnMode: String, CaseIterable, Identifiable, Sendable {
    /// One item, put on the floor where the user taps. Needs no alignment.
    case placeItem
    /// Every item of the open layout, after the plan was aligned with the room.
    case wholeLayout

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .placeItem: "Place an item"
        case .wholeLayout: "Whole layout"
        }
    }
}

/// One piece of furniture shown in the camera view.
///
/// Rendering rule, the same as the 3D view's (`FloorPlanFurnitureLayer`): a loadable
/// `modelPath` first, else the procedural model of `parametric`, else a box of `size` in
/// `color`. Always at true size: an attached model is fitted to `size` exactly as
/// `FloorPlanSceneBuilder.fit` does, and nothing in the try-on scales an item.
public struct ARTryOnItem: Identifiable, Equatable, Sendable {
    /// The placement's id in "Whole layout" mode; a fresh id for a single item.
    public var id: UUID
    /// The catalog item.
    public var itemID: UUID
    /// Local X width, Y height, local Z depth, in metres.
    public var size: SIMD3<Double>
    public var color: FurnitureColor
    /// `FurnitureItem.modelPath`, relative to the catalog folder.
    public var modelPath: String?
    public var parametric: ParametricModelRequest?
    /// Where the item stands, in the AR world frame.
    public var pose: FurniturePose3D
    /// `false` for a locked placement: it is shown but gestures and buttons leave it.
    public var isMovable: Bool
    /// What VoiceOver calls the item, e.g. "Sofa".
    public var name: String

    public init(
        id: UUID,
        itemID: UUID,
        size: SIMD3<Double>,
        color: FurnitureColor,
        modelPath: String? = nil,
        parametric: ParametricModelRequest? = nil,
        pose: FurniturePose3D,
        isMovable: Bool = true,
        name: String
    ) {
        self.id = id
        self.itemID = itemID
        self.size = size
        self.color = color
        self.modelPath = modelPath
        self.parametric = parametric
        self.pose = pose
        self.isMovable = isMovable
        self.name = name
    }

    /// A placed item of the layout, moved from the plan into the room by `alignment`.
    public init(solid: PlacedFurnitureSolid, alignment: PlanAlignment, isMovable: Bool = true, name: String) {
        self.init(
            id: solid.id,
            itemID: solid.itemID,
            size: solid.size,
            color: solid.color,
            modelPath: solid.modelPath,
            parametric: solid.parametric,
            pose: FurniturePose3D(solid: solid).inWorld(alignment),
            isMovable: isMovable,
            name: name
        )
    }

    /// A catalog item put down at `pose` ("Place an item"); `nil` when its dimensions
    /// are not finite and positive.
    public init?(item: FurnitureItem, id: UUID, pose: FurniturePose3D) {
        let width = item.widthMeters
        let depth = item.depthMeters
        let height = item.heightMeters
        let sides = [width, depth, height]
        let isUsable = sides.allSatisfy { $0.isFinite && $0 > 0 }
        guard isUsable, pose.isFinite else { return nil }
        self.init(
            id: id,
            itemID: item.id,
            size: SIMD3<Double>(width, height, depth),
            color: item.color,
            modelPath: item.modelPath,
            parametric: ParametricModelRequest(item: item),
            pose: pose,
            isMovable: true,
            name: item.name
        )
    }
}

/// A floor mark of the alignment, shown as a flat disc with a number.
public struct ARTryOnMarker: Identifiable, Equatable, Sendable {
    /// 1 for the first corner, 2 for the second.
    public var id: Int
    public var position: SIMD3<Double>

    public init(id: Int, position: SIMD3<Double>) {
        self.id = id
        self.position = position
    }
}

/// Where a ray from the screen met the floor.
public struct ARFloorHit: Equatable, Sendable {
    public var position: SIMD3<Double>
    /// `true` when the hit lies on a plane ARKit has detected; `false` for an estimated
    /// plane, which is less exact.
    public var isOnDetectedPlane: Bool

    public init(position: SIMD3<Double>, isOnDetectedPlane: Bool) {
        self.position = position
        self.isOnDetectedPlane = isOnDetectedPlane
    }
}

/// Where the phone is and which way it looks.
public struct ARCameraPose: Equatable, Sendable {
    public var position: SIMD3<Double>
    /// Yaw of the camera, right-handed about +Y (ARKit's `ARCamera.eulerAngles.y`): 0
    /// looks along world −Z.
    public var yawRadians: Double

    public init(position: SIMD3<Double>, yawRadians: Double) {
        self.position = position
        self.yawRadians = yawRadians
    }
}

/// Why tracking is limited, mirroring `ARCamera.TrackingState.Reason`.
public enum ARTrackingLimitation: String, CaseIterable, Sendable {
    case initializing
    case excessiveMotion
    case insufficientFeatures
    case relocalizing
}

/// How well the session knows where the phone is.
public enum ARTrackingQuality: Equatable, Sendable {
    case normal
    case limited(ARTrackingLimitation)
    case notAvailable

    /// Plain advice for the screen; `nil` while tracking is normal.
    public var coachingText: String? {
        switch self {
        case .normal:
            nil
        case .limited(.initializing):
            "Starting up. Move the phone slowly from side to side."
        case .limited(.excessiveMotion):
            "Move the phone more slowly."
        case .limited(.insufficientFeatures):
            "Not enough detail to see here. Point at the floor or furniture, and turn on more lights."
        case .limited(.relocalizing):
            "Finding the room again. Point the phone at where you were before."
        case .notAvailable:
            "Position tracking is not available right now. Hold the phone still for a moment."
        }
    }
}

/// How hot the device runs, mirroring `ProcessInfo.ThermalState`.
public enum ARThermalLevel: Int, Comparable, CaseIterable, Sendable {
    case nominal
    case fair
    case serious
    case critical

    public static func < (lhs: ARThermalLevel, rhs: ARThermalLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// From `serious` on, occlusion and scene reconstruction are switched off.
    public var reducesEffects: Bool { self >= .serious }
}

/// What the session should spend effort on.
public struct ARTryOnSessionOptions: Equatable, Sendable {
    /// Real objects hide virtual furniture behind them. Needs the LiDAR scene mesh.
    public var usesOcclusion: Bool
    /// LiDAR scene reconstruction. Without it there is no occlusion.
    public var usesSceneReconstruction: Bool

    public init(usesOcclusion: Bool = true, usesSceneReconstruction: Bool = true) {
        self.usesOcclusion = usesOcclusion
        self.usesSceneReconstruction = usesSceneReconstruction
    }

    public static let full = ARTryOnSessionOptions()
    public static let reduced = ARTryOnSessionOptions(usesOcclusion: false, usesSceneReconstruction: false)

    /// What actually runs: the user's switch, the device's support and the heat
    /// together. Occlusion needs reconstruction; under thermal pressure both go.
    public static func effective(
        wantsOcclusion: Bool,
        supportsSceneReconstruction: Bool,
        thermal: ARThermalLevel
    ) -> ARTryOnSessionOptions {
        guard supportsSceneReconstruction, !thermal.reducesEffects else { return .reduced }
        return ARTryOnSessionOptions(usesOcclusion: wantsOcclusion, usesSceneReconstruction: wantsOcclusion)
    }
}

/// What a finger on the camera view does.
public enum ARTryOnInteraction: Equatable, Sendable {
    /// Touches do nothing (before the floor is found, while interrupted).
    case none
    /// A tap on the floor reports `.floorTapped`; a reticle marks the screen's centre.
    case markFloor
    /// A tap selects an item (`.itemTapped`) or, on the floor, reports `.floorTapped`.
    /// One finger drags the selected movable item over the floor, two fingers turn it.
    case moveItems
}

/// What the device can do, known before a session starts.
public struct ARTryOnSupport: Equatable, Sendable {
    /// World tracking works on this device (never in the Simulator).
    public var isSupported: Bool
    /// The device has a LiDAR scanner, so occlusion can be offered.
    public var supportsSceneReconstruction: Bool

    public init(isSupported: Bool, supportsSceneReconstruction: Bool) {
        self.isSupported = isSupported
        self.supportsSceneReconstruction = supportsSceneReconstruction
    }

    public static let unsupported = ARTryOnSupport(isSupported: false, supportsSceneReconstruction: false)

    public static let unsupportedTitle = "AR try-on isn't available"
    public static let unsupportedMessage =
        "Seeing furniture in the room needs an iPhone or iPad with ARKit. It never works in the Simulator. You can still plan in the 2D and 3D views."
}

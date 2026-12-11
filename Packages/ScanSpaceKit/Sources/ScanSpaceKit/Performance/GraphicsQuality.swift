import Foundation

/// The "Graphics quality" setting (Settings, stored in `AppSettings`).
public enum GraphicsQuality: String, CaseIterable, Codable, Identifiable, Sendable {
    /// Cheap rendering: the default, tuned for a steady frame rate.
    case fast
    /// Soft shadows, ambient occlusion and 4x antialiasing.
    case nice

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fast: "Fast"
        case .nice: "Nice"
        }
    }

    /// One line for the Settings screen.
    public var summary: String {
        switch self {
        case .fast: "Smooth 3D: simple shadows, no extra effects."
        case .nice: "Soft shadows, ambient occlusion and 4x antialiasing. Slower."
        }
    }
}

/// How much of a procedural furniture model a scene draws (Phase 7.1). The level follows
/// from the number of placed items (`Scene3DRenderSettings.detailLevel(itemCount:)`), so
/// furniture stays recognisable in a full flat and the frame rate stays steady.
public enum ParametricDetailLevel: String, CaseIterable, Sendable {
    /// Every part, with the segment counts of the graphics quality.
    case full
    /// The same builder output with fewer parts and segments: small parts (handles,
    /// knobs, trims) dropped, at most `Scene3DRenderSettings.lowDetailMaximumPartCount`
    /// parts, square edges, coarse round shapes, flattened into one node per item. A sofa
    /// still has a seat, a back and armrests; a lamp still has a pole and a shade.
    case low
    /// One plain box per item in the item's colour: the last resort for very large scenes.
    case box
}

/// What a 3D view may spend, derived from `GraphicsQuality`. The SceneKit code in `App/`
/// reads only this value, so the mapping is tested without a renderer.
public struct Scene3DRenderSettings: Equatable, Sendable {
    public enum Antialiasing: Equatable, Sendable {
        case none
        case multisampling2X
        case multisampling4X
    }

    public enum Shadows: Equatable, Sendable {
        case none
        /// One directional light, hard-edged shadow map with `mapSide` pixels per side.
        case hard(mapSide: Int)
        /// Blurred shadow map (`sampleCount` samples, edge blur `radius` in map pixels).
        case soft(mapSide: Int, sampleCount: Int, radius: Double)
    }

    public var antialiasing: Antialiasing
    /// Antialiasing of off-screen thumbnail renders (rendered once, then cached).
    public var thumbnailAntialiasing: Antialiasing
    public var shadows: Shadows
    /// Screen-space ambient occlusion; 0 turns the pass off.
    public var ambientOcclusionIntensity: Double
    /// HDR camera with bloom. Off in both qualities.
    public var usesHDR: Bool
    public var preferredFramesPerSecond: Int
    /// Segments of a rounded box edge.
    public var chamferSegmentCount: Int
    /// Segments around a cylinder or cone.
    public var radialSegmentCount: Int
    public var sphereSegmentCount: Int
    /// With more placed items than this, the scene draws low-detail procedural models
    /// (`ParametricDetailLevel.low`). Phase 7 drew plain boxes from here on; since Phase
    /// 7.1 boxes start only above `boxModelItemThreshold`.
    public var simplifiedModelItemThreshold: Int
    /// With more placed items than this, the scene draws one plain box per item
    /// (`ParametricDetailLevel.box`). Always at least `simplifiedModelItemThreshold`.
    public var boxModelItemThreshold: Int

    public init(
        antialiasing: Antialiasing,
        thumbnailAntialiasing: Antialiasing,
        shadows: Shadows,
        ambientOcclusionIntensity: Double,
        usesHDR: Bool,
        preferredFramesPerSecond: Int,
        chamferSegmentCount: Int,
        radialSegmentCount: Int,
        sphereSegmentCount: Int,
        simplifiedModelItemThreshold: Int,
        boxModelItemThreshold: Int = Scene3DRenderSettings.defaultBoxModelItemThreshold
    ) {
        self.antialiasing = antialiasing
        self.thumbnailAntialiasing = thumbnailAntialiasing
        self.shadows = shadows
        self.ambientOcclusionIntensity = ambientOcclusionIntensity
        self.usesHDR = usesHDR
        self.preferredFramesPerSecond = preferredFramesPerSecond
        self.chamferSegmentCount = chamferSegmentCount
        self.radialSegmentCount = radialSegmentCount
        self.sphereSegmentCount = sphereSegmentCount
        self.simplifiedModelItemThreshold = simplifiedModelItemThreshold
        self.boxModelItemThreshold = Swift.max(boxModelItemThreshold, simplifiedModelItemThreshold)
    }

    /// Plain boxes start above this many placed items unless a quality says otherwise.
    /// A furnished flat has 30 to 80 items; 150 is far beyond what a room scan holds, so
    /// boxes are a safety net, not something a user normally sees.
    public static let defaultBoxModelItemThreshold = 150
    /// Segments around a cylinder or cone of a low-detail model (an octagon still reads
    /// as round at layout-view distances).
    public static let lowDetailRadialSegmentCount = 8
    /// Segments of an ellipsoid of a low-detail model.
    public static let lowDetailSphereSegmentCount = 6
    /// Most parts a low-detail model keeps (the largest ones).
    public static let lowDetailMaximumPartCount = 14
    /// Parts whose box holds less than this share of the model's box are dropped from a
    /// low-detail model. Chair and table legs (about 0.2 %) stay, so nothing floats.
    public static let lowDetailMinimumVolumeFraction = 0.001

    /// 2x antialiasing, one hard shadow map, no ambient occlusion, low segment counts.
    public static let fast = Scene3DRenderSettings(
        antialiasing: .multisampling2X,
        thumbnailAntialiasing: .multisampling4X,
        shadows: .hard(mapSide: 1024),
        ambientOcclusionIntensity: 0,
        usesHDR: false,
        preferredFramesPerSecond: 60,
        chamferSegmentCount: 1,
        radialSegmentCount: 12,
        sphereSegmentCount: 10,
        simplifiedModelItemThreshold: 24,
        boxModelItemThreshold: Scene3DRenderSettings.defaultBoxModelItemThreshold
    )

    /// The Phase 6 look: 4x antialiasing, soft shadows and ambient occlusion.
    public static let nice = Scene3DRenderSettings(
        antialiasing: .multisampling4X,
        thumbnailAntialiasing: .multisampling4X,
        shadows: .soft(mapSide: 2048, sampleCount: 8, radius: 4),
        ambientOcclusionIntensity: 0.35,
        usesHDR: false,
        preferredFramesPerSecond: 60,
        chamferSegmentCount: 3,
        radialSegmentCount: 24,
        sphereSegmentCount: 20,
        simplifiedModelItemThreshold: 60,
        boxModelItemThreshold: 300
    )

    public static func settings(for quality: GraphicsQuality) -> Scene3DRenderSettings {
        switch quality {
        case .fast: .fast
        case .nice: .nice
        }
    }

    public var usesAmbientOcclusion: Bool { ambientOcclusionIntensity > 0 }

    /// `true` when a scene with `itemCount` placed items should draw simplified models
    /// (low detail or boxes): `detailLevel(itemCount:) != .full`.
    public func usesSimplifiedModels(itemCount: Int) -> Bool {
        detailLevel(itemCount: itemCount) != .full
    }

    /// The detail of procedural models in a scene with `itemCount` placed items: `full`
    /// up to `simplifiedModelItemThreshold`, `low` up to `boxModelItemThreshold`, `box`
    /// above it.
    public func detailLevel(itemCount: Int) -> ParametricDetailLevel {
        if itemCount > boxModelItemThreshold { return .box }
        if itemCount > simplifiedModelItemThreshold { return .low }
        return .full
    }

    /// Segments around a cylinder or cone at `level` (never more than the quality's own).
    public func radialSegmentCount(for level: ParametricDetailLevel) -> Int {
        switch level {
        case .full: radialSegmentCount
        case .low, .box: Swift.min(radialSegmentCount, Self.lowDetailRadialSegmentCount)
        }
    }

    /// Segments of an ellipsoid at `level` (never more than the quality's own).
    public func sphereSegmentCount(for level: ParametricDetailLevel) -> Int {
        switch level {
        case .full: sphereSegmentCount
        case .low, .box: Swift.min(sphereSegmentCount, Self.lowDetailSphereSegmentCount)
        }
    }
}

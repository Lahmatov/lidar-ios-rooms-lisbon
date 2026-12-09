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
    /// With more placed items than this, the scene draws simplified models (plain boxes
    /// without rounded edges and small parts).
    public var simplifiedModelItemThreshold: Int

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
        simplifiedModelItemThreshold: Int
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
    }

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
        simplifiedModelItemThreshold: 24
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
        simplifiedModelItemThreshold: 60
    )

    public static func settings(for quality: GraphicsQuality) -> Scene3DRenderSettings {
        switch quality {
        case .fast: .fast
        case .nice: .nice
        }
    }

    public var usesAmbientOcclusion: Bool { ambientOcclusionIntensity > 0 }

    /// `true` when a scene with `itemCount` placed items should draw simplified models.
    public func usesSimplifiedModels(itemCount: Int) -> Bool {
        itemCount > simplifiedModelItemThreshold
    }
}

import ScanSpaceKit

/// How procedural models are built for one view: the segment counts of a graphics
/// quality and the detail level (`ParametricDetailLevel`: every part, a low-detail model
/// flattened into one node, or one box). Part of `ParametricNodeCache`'s key, so a Fast
/// and a Nice copy, or a full and a low-detail copy, of a model never mix.
struct ParametricRenderStyle: Hashable, Sendable {
    var quality: GraphicsQuality
    var detailLevel: ParametricDetailLevel

    init(quality: GraphicsQuality, detailLevel: ParametricDetailLevel = .full) {
        self.quality = quality
        self.detailLevel = detailLevel
    }

    /// The default for callers that do not know the quality.
    static let standard = ParametricRenderStyle(quality: .fast)
    /// Off-screen thumbnails are rendered once and cached on disk under a key without the
    /// quality, so they always use the detailed geometry.
    static let thumbnail = ParametricRenderStyle(quality: .nice)

    /// `true` for the low-detail and box levels (crowded scenes).
    var isSimplified: Bool { detailLevel != .full }

    /// The style of a scene with `itemCount` placed items
    /// (`Scene3DRenderSettings.detailLevel(itemCount:)`).
    static func forScene(quality: GraphicsQuality, itemCount: Int) -> ParametricRenderStyle {
        let settings = Scene3DRenderSettings.settings(for: quality)
        return ParametricRenderStyle(quality: quality, detailLevel: settings.detailLevel(itemCount: itemCount))
    }

    var settings: Scene3DRenderSettings { Scene3DRenderSettings.settings(for: quality) }

    /// The segment count that matters for `primitive` (0 for plain boxes), so shapes that
    /// look the same in both qualities share one geometry. Round shapes of a low-detail
    /// model use the coarse counts (`Scene3DRenderSettings.radialSegmentCount(for:)`).
    func segmentCount(for primitive: ParametricPrimitive) -> Int {
        let settings = self.settings
        switch primitive {
        case .box: return 0
        case .roundedBox: return settings.chamferSegmentCount
        case .cylinder, .cone: return settings.radialSegmentCount(for: detailLevel)
        case .ellipsoid: return settings.sphereSegmentCount(for: detailLevel)
        }
    }
}

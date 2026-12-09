import ScanSpaceKit

/// How procedural models are built for one view: the segment counts of a graphics
/// quality and whether to draw simplified models (plain boxes, no small parts). Part of
/// `ParametricNodeCache`'s key, so a Fast and a Nice copy of a model never mix.
struct ParametricRenderStyle: Hashable, Sendable {
    var quality: GraphicsQuality
    /// Plain boxes without small parts, for scenes with many placed items.
    var isSimplified: Bool

    init(quality: GraphicsQuality, isSimplified: Bool = false) {
        self.quality = quality
        self.isSimplified = isSimplified
    }

    /// The default for callers that do not know the quality.
    static let standard = ParametricRenderStyle(quality: .fast)
    /// Off-screen thumbnails are rendered once and cached on disk under a key without the
    /// quality, so they always use the detailed geometry.
    static let thumbnail = ParametricRenderStyle(quality: .nice)

    /// The style of a scene with `itemCount` placed items.
    static func forScene(quality: GraphicsQuality, itemCount: Int) -> ParametricRenderStyle {
        let settings = Scene3DRenderSettings.settings(for: quality)
        return ParametricRenderStyle(quality: quality, isSimplified: settings.usesSimplifiedModels(itemCount: itemCount))
    }

    var settings: Scene3DRenderSettings { Scene3DRenderSettings.settings(for: quality) }

    /// The segment count that matters for `primitive` (0 for plain boxes), so shapes that
    /// look the same in both qualities share one geometry.
    func segmentCount(for primitive: ParametricPrimitive) -> Int {
        let settings = self.settings
        switch primitive {
        case .box: return 0
        case .roundedBox: return settings.chamferSegmentCount
        case .cylinder, .cone: return settings.radialSegmentCount
        case .ellipsoid: return settings.sphereSegmentCount
        }
    }
}

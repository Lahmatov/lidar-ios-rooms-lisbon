import SceneKit
import ScanSpaceKit

/// Built procedural models, keyed by `ParametricModelRequest` (category, name, size,
/// colour, front) and `ParametricRenderStyle` (graphics quality, simplified or not).
/// Each model is built once per style and handed out as `clone()`s, which share
/// geometry and materials, so placing the same sofa five times costs one set of
/// geometry. Bounded by count and by an estimated triangle budget (`LRUCache`); the
/// least recently used model goes first. Emptied on a memory warning (`PerformanceProbe`).
///
/// Never change a clone's geometry or materials in place (that would change every copy):
/// use node `opacity` or extra child nodes instead.
@MainActor
final class ParametricNodeCache {
    /// Shared by the layout scene, the item preview and the thumbnails.
    static let shared = ParametricNodeCache()

    nonisolated static let defaultMaximumEntries = 128
    /// About 40 detailed sofas; procedural models are a few thousand triangles each.
    nonisolated static let defaultMaximumTriangles = 600_000

    struct Key: Hashable {
        var request: ParametricModelRequest
        var style: ParametricRenderStyle
    }

    private let builder: any ParametricModelBuilding
    private let registry: SceneKitResourceRegistry
    private var prototypes: LRUCache<Key, SCNNode>

    init(
        builder: any ParametricModelBuilding = ParametricFurnitureModelBuilder(),
        maximumEntries: Int = ParametricNodeCache.defaultMaximumEntries,
        maximumTriangles: Int? = ParametricNodeCache.defaultMaximumTriangles,
        registry: SceneKitResourceRegistry? = nil
    ) {
        self.builder = builder
        self.registry = registry ?? .shared
        prototypes = LRUCache(countLimit: maximumEntries, costLimit: maximumTriangles)
    }

    /// Number of models kept.
    var count: Int { prototypes.count }

    func contains(_ request: ParametricModelRequest, style: ParametricRenderStyle = .standard) -> Bool {
        prototypes.contains(Key(request: request, style: style))
    }

    /// A fresh clone of the model for `request` in `style` (built now when not cached).
    func node(for request: ParametricModelRequest, style: ParametricRenderStyle = .standard) -> SCNNode {
        prototype(for: request, style: style).clone()
    }

    /// The cached prototype (never add it to a scene; use `node(for:style:)`).
    func prototype(for request: ParametricModelRequest, style: ParametricRenderStyle = .standard) -> SCNNode {
        let key = Key(request: request, style: style)
        if let cached = prototypes.value(forKey: key) { return cached }
        let model = builder.model(for: request)
        let built = ParametricSceneKitNodeBuilder.node(for: model, style: style, registry: registry)
        prototypes.insert(built, forKey: key, cost: SceneKitTriangleEstimate.triangles(in: built))
        return built
    }

    func removeAll() {
        prototypes.removeAll()
    }
}

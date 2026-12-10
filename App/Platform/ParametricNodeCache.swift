import SceneKit
import ScanSpaceKit

/// Built procedural models, keyed by `ParametricModelRequest` (category, name, size,
/// colour, front) and `ParametricRenderStyle` (graphics quality, detail level). Each
/// model is built once per style and handed out as `clone()`s, which share geometry and
/// materials, so placing the same sofa five times costs one set of geometry. Bounded by
/// count and by an estimated triangle budget (`LRUCache`); the least recently used model
/// goes first. Emptied on a memory warning (`PerformanceProbe.evictSharedCaches`).
///
/// Low-detail and box prototypes (`ParametricDetailLevel.low`, `.box`) are one node each
/// (`ParametricSceneKitNodeBuilder`). They are also kept by the model they draw, so two
/// catalog items that simplify to the same shape, size and colour (say, the same chair
/// under two names) share one merged geometry. Building records `.parametricBuild`.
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

    /// What a low-detail or box prototype draws: the model it was built from.
    private struct ShapeKey: Hashable {
        var model: ParametricModel
        var style: ParametricRenderStyle
    }

    private let builder: any ParametricModelBuilding
    private let registry: SceneKitResourceRegistry
    private let performance: any PerformanceRecording
    private var prototypes: LRUCache<Key, SCNNode>
    /// Low-detail and box prototypes by model, with the same limits.
    private var shapes: LRUCache<ShapeKey, Built>

    init(
        builder: any ParametricModelBuilding = ParametricFurnitureModelBuilder(),
        maximumEntries: Int = ParametricNodeCache.defaultMaximumEntries,
        maximumTriangles: Int? = ParametricNodeCache.defaultMaximumTriangles,
        registry: SceneKitResourceRegistry? = nil,
        performance: any PerformanceRecording = PerformanceMonitor.shared
    ) {
        self.builder = builder
        self.registry = registry ?? .shared
        self.performance = performance
        prototypes = LRUCache(countLimit: maximumEntries, costLimit: maximumTriangles)
        shapes = LRUCache(countLimit: maximumEntries, costLimit: maximumTriangles)
    }

    /// Number of models kept (by request and style).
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
        let token = performance.begin(.parametricBuild)
        let model = builder.model(for: request)
        let built = prototype(for: model, style: style)
        performance.end(token)
        prototypes.insert(built.node, forKey: key, cost: built.cost)
        return built.node
    }

    func removeAll() {
        prototypes.removeAll()
        shapes.removeAll()
    }

    // MARK: Building

    /// A prototype and its estimated triangle count (the cache cost).
    private struct Built {
        let node: SCNNode
        let cost: Int
    }

    private func prototype(for model: ParametricModel, style: ParametricRenderStyle) -> Built {
        let registry = self.registry
        switch style.detailLevel {
        case .full:
            let node = ParametricSceneKitNodeBuilder.node(for: model, style: style, registry: registry)
            return Built(node: node, cost: SceneKitTriangleEstimate.triangles(in: node))
        case .low:
            let simplified = ParametricLowDetailModel.simplified(model)
            return shared(ShapeKey(model: simplified, style: style)) {
                let source = ParametricSceneKitNodeBuilder.partsNode(for: simplified, style: style, registry: registry)
                // Estimated on the unmerged parts: counting the merged geometry's
                // elements could make SceneKit build the mesh on the CPU.
                let cost = SceneKitTriangleEstimate.triangles(in: source)
                return Built(node: ParametricSceneKitNodeBuilder.flattened(source), cost: cost)
            }
        case .box:
            return shared(ShapeKey(model: model, style: style)) {
                let node = ParametricSceneKitNodeBuilder.boxNode(for: model, registry: registry)
                return Built(node: node, cost: SceneKitTriangleEstimate.triangles(in: node))
            }
        }
    }

    /// The prototype kept for `key`, else the one `make` builds (then kept).
    private func shared(_ key: ShapeKey, make: () -> Built) -> Built {
        if let cached = shapes.value(forKey: key) { return cached }
        let made = make()
        shapes.insert(made, forKey: key, cost: made.cost)
        return made
    }
}

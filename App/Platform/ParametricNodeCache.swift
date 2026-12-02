import SceneKit
import ScanSpaceKit

/// Built procedural models, keyed by `ParametricModelRequest` (category, name, size,
/// colour, front: the foundation's cache key). Each model is built once and handed out
/// as `clone()`s, which share geometry and materials, so placing the same sofa five
/// times costs one set of geometry. Bounded; the least recently used entry goes first.
///
/// Never change a clone's geometry or materials in place (that would change every copy):
/// use node `opacity` or extra child nodes instead.
@MainActor
final class ParametricNodeCache {
    /// Shared by the layout scene, the item preview and the thumbnails.
    static let shared = ParametricNodeCache()

    static let defaultMaximumEntries = 128

    private let builder: any ParametricModelBuilding
    private let maximumEntries: Int
    private var prototypes: [ParametricModelRequest: SCNNode] = [:]
    /// Least recently used first.
    private var recency: [ParametricModelRequest] = []

    init(
        builder: any ParametricModelBuilding = ParametricFurnitureModelBuilder(),
        maximumEntries: Int = ParametricNodeCache.defaultMaximumEntries
    ) {
        self.builder = builder
        self.maximumEntries = Swift.max(1, maximumEntries)
    }

    /// Number of models kept.
    var count: Int { prototypes.count }

    /// A fresh clone of the model for `request` (built now when not cached).
    func node(for request: ParametricModelRequest) -> SCNNode {
        prototype(for: request).clone()
    }

    /// The cached prototype (never add it to a scene; use `node(for:)`).
    func prototype(for request: ParametricModelRequest) -> SCNNode {
        if let cached = prototypes[request] {
            touch(request)
            return cached
        }
        let model = builder.model(for: request)
        let built = ParametricSceneKitNodeBuilder.node(for: model)
        if prototypes.count >= maximumEntries, let oldest = recency.first {
            recency.removeFirst()
            prototypes[oldest] = nil
        }
        prototypes[request] = built
        recency.append(request)
        return built
    }

    func removeAll() {
        prototypes.removeAll()
        recency.removeAll()
    }

    private func touch(_ request: ParametricModelRequest) {
        guard let index = recency.firstIndex(of: request), index != recency.count - 1 else { return }
        recency.remove(at: index)
        recency.append(request)
    }
}

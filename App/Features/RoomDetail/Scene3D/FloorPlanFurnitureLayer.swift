import Foundation
import SceneKit
import ScanSpaceKit

/// The `layout.furniture` layer: one wrapper node per placement id.
///
/// - Rendering rule per solid: a loadable `modelPath` > `solid.parametric` (procedural)
///   > a plain box in `solid.color`. Attached models load off the main actor; the
///   procedural model (or box) stands in until the file is in, then the content is
///   swapped inside the same wrapper.
/// - Diffing by placement id: a solid that looks the same keeps its node and only gets
///   its new pose (a move or turn never rebuilds geometry).
/// - Procedural models follow the graphics quality and the item count
///   (`ParametricRenderStyle.forScene`): full models, then low-detail models merged
///   into one node per item above 24 (Fast) / 60 (Nice) items, then one box per item
///   above 150 / 300. Crossing a threshold changes the style, which rebuilds every entry
///   (a style change is one rebuild, never one per drag tick).
/// - Identical items share geometry: placeholders are clones of `ParametricNodeCache`
///   prototypes.
/// - The live gesture pose moves exactly one wrapper and touches nothing else; when it
///   ends, the solid's own pose applies again.
@MainActor
final class FloorPlanFurnitureLayer {
    private struct Entry {
        var solid: PlacedFurnitureSolid
        let node: SCNNode
        /// Identifies this build of the entry, so a late model load for a replaced entry
        /// is ignored.
        let token: UUID
        /// The attached model file this entry was built from (`nil`: none).
        let modelVersion: FurnitureModelNodeCache.FileVersion?
        var loadTask: Task<Void, Never>?
    }

    let root: SCNNode
    private let parametricCache: ParametricNodeCache
    private let modelCache: FurnitureModelNodeCache
    private var entries: [UUID: Entry] = [:]
    private var hasSynced = false
    private var style = ParametricRenderStyle.standard
    private var lastSolids: [PlacedFurnitureSolid] = []
    private var lastCatalogDirectory: URL?
    private var livePose: LivePlacementPose?
    private var selectedID: UUID?
    private var outline: SCNNode?
    private var outlinedSize: SIMD3<Double>?

    init(
        root: SCNNode,
        parametricCache: ParametricNodeCache = .shared,
        modelCache: FurnitureModelNodeCache = .shared
    ) {
        self.root = root
        self.parametricCache = parametricCache
        self.modelCache = modelCache
    }

    // MARK: Sync

    /// Adds, moves and removes placed items. Items whose look did not change keep their
    /// node and only move; everything is rebuilt when the catalog folder or the style
    /// (quality, detail level) changes.
    /// - Parameter otherItemCount: furniture the scene draws besides `solids` (the scanned
    ///   objects); it counts towards the detail level.
    /// - Returns: `true` when anything was synced (`false`: the same input as last time).
    @discardableResult
    func sync(
        _ solids: [PlacedFurnitureSolid],
        catalogDirectory: URL?,
        quality: GraphicsQuality = .fast,
        otherItemCount: Int = 0
    ) -> Bool {
        let nextStyle = ParametricRenderStyle.forScene(quality: quality, itemCount: solids.count + otherItemCount)
        let directoryChanged = lastCatalogDirectory != catalogDirectory
        let styleChanged = nextStyle != style
        guard !hasSynced || directoryChanged || styleChanged || lastSolids != solids else { return false }
        let rebuildsAll = hasSynced && (directoryChanged || styleChanged)
        hasSynced = true
        lastSolids = solids
        lastCatalogDirectory = catalogDirectory
        style = nextStyle

        var remaining = entries
        var next: [UUID: Entry] = [:]
        for solid in solids where next[solid.id] == nil {
            let previous = remaining.removeValue(forKey: solid.id)
            if let previous, !rebuildsAll, Self.looksTheSame(previous.solid, solid) {
                FloorPlanSceneBuilder.applyPose(of: solid, to: previous.node)
                var kept = previous
                kept.solid = solid
                next[solid.id] = kept
                continue
            }
            if let previous { discard(previous) }
            next[solid.id] = makeEntry(for: solid, catalogDirectory: catalogDirectory)
        }
        remaining.values.forEach(discard)
        entries = next
        restorePoseAndOutline()
        return true
    }

    /// Rebuilds the items whose attached model file was replaced since it was read. A
    /// replacement keeps its path, so `sync` cannot see it in the solids; call this after
    /// the catalog changed.
    /// - Returns: `true` when anything was rebuilt.
    @discardableResult
    func refreshReplacedModels() -> Bool {
        guard let catalogDirectory = lastCatalogDirectory else { return false }
        let replaced = entries.values.filter { entry in
            modelVersion(of: entry.solid, catalogDirectory: catalogDirectory) != entry.modelVersion
        }
        guard !replaced.isEmpty else { return false }
        for entry in replaced {
            discard(entry)
            entries[entry.solid.id] = makeEntry(for: entry.solid, catalogDirectory: catalogDirectory)
        }
        restorePoseAndOutline()
        return true
    }

    /// New nodes stand at their committed pose without an outline.
    private func restorePoseAndOutline() {
        if let livePose, let entry = entries[livePose.placementID] {
            FloorPlanSceneBuilder.applyPose(livePose, to: entry.node)
        }
        updateOutline()
    }

    private func modelVersion(
        of solid: PlacedFurnitureSolid, catalogDirectory: URL?
    ) -> FurnitureModelNodeCache.FileVersion? {
        guard let path = solid.modelPath, let catalogDirectory else { return nil }
        return modelCache.fileVersion(relativePath: path, inCatalog: catalogDirectory)
    }

    /// The procedural style of the last sync (tests and diagnostics).
    var currentStyle: ParametricRenderStyle { style }

    /// Same item, size, colour, model and procedural request: the node can stay.
    static func looksTheSame(_ lhs: PlacedFurnitureSolid, _ rhs: PlacedFurnitureSolid) -> Bool {
        lhs.itemID == rhs.itemID && lhs.size == rhs.size && lhs.color == rhs.color
            && lhs.modelPath == rhs.modelPath && lhs.parametric == rhs.parametric
    }

    private func makeEntry(for solid: PlacedFurnitureSolid, catalogDirectory: URL?) -> Entry {
        let wrapper = FloorPlanSceneBuilder.makeFurnitureWrapper(for: solid)
        let token = UUID()
        // Read before the model, so a file replaced meanwhile counts as changed.
        let version = modelVersion(of: solid, catalogDirectory: catalogDirectory)
        var loadTask: Task<Void, Never>?
        var content: SCNNode?
        if let path = solid.modelPath, let catalogDirectory {
            switch modelCache.lookup(relativePath: path, inCatalog: catalogDirectory) {
            case .loaded(let model):
                if FloorPlanSceneBuilder.fit(model, to: solid.size) { content = model }
            case .unavailable:
                break
            case .needsLoading:
                loadTask = startLoading(path, in: catalogDirectory, placementID: solid.id, token: token)
            }
        }
        let shown = content ?? FloorPlanSceneBuilder.makePlaceholderContent(
            for: solid, parametricCache: parametricCache, style: style
        )
        FloorPlanSceneBuilder.setContent(shown, of: wrapper)
        root.addChildNode(wrapper)
        return Entry(solid: solid, node: wrapper, token: token, modelVersion: version, loadTask: loadTask)
    }

    private func startLoading(
        _ path: String, in catalogDirectory: URL, placementID: UUID, token: UUID
    ) -> Task<Void, Never> {
        let cache = modelCache
        return Task { [weak self] in
            let model = await cache.node(forRelativePath: path, inCatalog: catalogDirectory)
            guard !Task.isCancelled, let model, let self else { return }
            self.finishLoading(model, placementID: placementID, token: token)
        }
    }

    private func finishLoading(_ model: SCNNode, placementID: UUID, token: UUID) {
        guard let entry = entries[placementID], entry.token == token,
              FloorPlanSceneBuilder.fit(model, to: entry.solid.size)
        else { return }
        FloorPlanSceneBuilder.setContent(model, of: entry.node)
        entries[placementID]?.loadTask = nil
    }

    private func discard(_ entry: Entry) {
        entry.loadTask?.cancel()
        entry.node.removeFromParentNode()
    }

    /// Cancels pending model loads (the view is going away).
    func cancelLoads() {
        for entry in entries.values { entry.loadTask?.cancel() }
    }

    // MARK: Live pose

    /// Shows the moving item at `pose`; `nil` puts it back to its committed pose.
    func apply(livePose pose: LivePlacementPose?) {
        guard pose != livePose else { return }
        if let previous = livePose, previous.placementID != pose?.placementID,
           let entry = entries[previous.placementID] {
            FloorPlanSceneBuilder.applyPose(of: entry.solid, to: entry.node)
        }
        livePose = pose
        if let pose, let entry = entries[pose.placementID] {
            FloorPlanSceneBuilder.applyPose(pose, to: entry.node)
        }
    }

    // MARK: Selection

    /// Outlines the item with `id` (`nil` clears the outline).
    func select(_ id: UUID?) {
        guard id != selectedID else { return }
        selectedID = id
        updateOutline()
    }

    /// Puts the outline on the selected item's current node, rebuilt when the node or the
    /// size changed.
    private func updateOutline() {
        let entry = selectedID.flatMap { entries[$0] }
        if let entry, let outline, outline.parent === entry.node, outlinedSize == entry.solid.size {
            return
        }
        outline?.removeFromParentNode()
        outline = nil
        outlinedSize = nil
        guard let entry else { return }
        let marker = FloorPlanSceneBuilder.makeSelectionOutline(size: entry.solid.size)
        entry.node.addChildNode(marker)
        outline = marker
        outlinedSize = entry.solid.size
    }

    // MARK: Hit testing

    /// The placement id of a wrapper node (a direct child of `root`).
    func placementID(forWrapper node: SCNNode) -> UUID? {
        guard node.parent === root, let name = node.name, let id = UUID(uuidString: name), entries[id] != nil else {
            return nil
        }
        return id
    }
}

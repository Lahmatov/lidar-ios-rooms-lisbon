import Foundation
import SceneKit
import ScanSpaceKit

/// Loaded catalog models (`<catalog>/<itemId>/model.usdz`) for the room's 3D view, keyed
/// by file path and file version, so a model replaced in the catalog (always at the same
/// path) is re-read and an item placed several times is loaded once. Hands out clones that share geometry.
///
/// Files are parsed off the main actor (`BlockingWork.run` + `SceneKitModelFiles`); the
/// view shows the procedural model until `node(forRelativePath:inCatalog:)` returns.
/// Concurrent requests for the same file share one load (`.modelLoad` is recorded once);
/// failures are remembered so a broken file is not re-read on every update.
///
/// Bounded by count and by triangles (`LRUCache`), shared by every layout scene, and
/// emptied on a memory warning (`PerformanceProbe`).
@MainActor
final class FurnitureModelNodeCache {
    static let shared = FurnitureModelNodeCache()

    private struct Key: Hashable {
        var path: String
        var version: FileVersion
    }

    /// Tells a replaced file from the one before it. The date alone is not enough: replacing
    /// a file may keep the old one's metadata.
    struct FileVersion: Hashable {
        var modified: Date?
        var byteCount: Int?
        var fileNumber: Int?
    }

    /// What is known about a model without loading it.
    enum Lookup {
        /// A fresh clone, ready to use.
        case loaded(SCNNode)
        /// The path is unsafe, the file is missing or it failed to load before.
        case unavailable
        /// The file exists and has not been loaded yet: call
        /// `node(forRelativePath:inCatalog:)`.
        case needsLoading
    }

    /// Upper bound of distinct models kept, so a huge catalog cannot pile up memory.
    nonisolated static let maximumEntries = 32
    /// Triangles kept over all models (an imported model may have up to
    /// `FurnitureModelLimits`' budget; a few of them fit).
    nonisolated static let maximumTriangles = 2_000_000

    private var prototypes: LRUCache<Key, SCNNode>
    /// Files that failed to load.
    private var failures: Set<Key> = []
    private var inFlight: [Key: Task<PrototypeHandoff?, Never>] = [:]
    private let performance: any PerformanceRecording

    init(
        maximumEntries: Int = FurnitureModelNodeCache.maximumEntries,
        maximumTriangles: Int = FurnitureModelNodeCache.maximumTriangles,
        performance: any PerformanceRecording = PerformanceMonitor.shared
    ) {
        prototypes = LRUCache(countLimit: maximumEntries, costLimit: maximumTriangles)
        self.performance = performance
    }

    /// Number of models kept.
    var count: Int { prototypes.count }

    /// Synchronous check: a clone when the model is cached, without touching the file's
    /// contents (only its attributes).
    func lookup(relativePath: String, inCatalog catalogDirectory: URL) -> Lookup {
        guard case let (key, _)? = resolve(relativePath: relativePath, inCatalog: catalogDirectory) else {
            return .unavailable
        }
        if let prototype = prototypes.value(forKey: key) { return .loaded(prototype.clone()) }
        if failures.contains(key) { return .unavailable }
        return .needsLoading
    }

    /// A fresh clone of the model at `relativePath`, loading it off the main actor when
    /// needed; `nil` when the path is unsafe, the file is missing or SceneKit can't read it.
    /// Every caller waiting for the same file clones the one prototype its load built.
    func node(forRelativePath relativePath: String, inCatalog catalogDirectory: URL) async -> SCNNode? {
        guard case let (key, url)? = resolve(relativePath: relativePath, inCatalog: catalogDirectory) else { return nil }
        if let prototype = prototypes.value(forKey: key) { return prototype.clone() }
        guard !failures.contains(key) else { return nil }

        let task = inFlight[key] ?? startLoading(url, key: key)
        return await task.value?.node.clone()
    }

    /// The version of the file at `relativePath` right now; `nil` when the path is unsafe or
    /// the file is missing.
    func fileVersion(relativePath: String, inCatalog catalogDirectory: URL) -> FileVersion? {
        guard case let (key, _)? = resolve(relativePath: relativePath, inCatalog: catalogDirectory) else { return nil }
        return key.version
    }

    func removeAll() {
        prototypes.removeAll()
        failures.removeAll()
        inFlight.values.forEach { $0.cancel() }
        inFlight.removeAll()
    }

    // MARK: Helpers

    /// Parses the file on a GCD thread, then builds the prototype on the main actor once
    /// (whoever waits gets the same one, even when it is too large to keep in the cache).
    private func startLoading(_ url: URL, key: Key) -> Task<PrototypeHandoff?, Never> {
        let performance = self.performance
        let task = Task<PrototypeHandoff?, Never> { [weak self] in
            let span = performance.begin(.modelLoad)
            let handoff = try? await BlockingWork.run(qos: .userInitiated) {
                try SceneKitSceneHandoff(scene: SceneKitModelFiles.loadScene(from: url))
            }
            performance.end(span)
            return self?.finishLoading(handoff, key: key)
        }
        inFlight[key] = task
        return task
    }

    private func finishLoading(_ handoff: SceneKitSceneHandoff?, key: Key) -> PrototypeHandoff? {
        inFlight[key] = nil
        guard let handoff else {
            failures.insert(key)
            return nil
        }
        let prototype = SCNNode()
        // `childNodes` is a copy, so re-parenting while iterating is safe.
        for child in handoff.scene.rootNode.childNodes {
            child.removeFromParentNode()
            prototype.addChildNode(child)
        }
        // A model over the whole budget is not kept, but its waiting callers still show it.
        prototypes.insert(prototype, forKey: key, cost: SceneKitTriangleEstimate.triangles(in: prototype))
        return PrototypeHandoff(node: prototype)
    }

    private func resolve(relativePath: String, inCatalog catalogDirectory: URL) -> (Key, URL)? {
        guard let url = CatalogLayout.resolve(relativePath: relativePath, inCatalog: catalogDirectory) else {
            return nil
        }
        let path = url.path(percentEncoded: false)
        // NOTE: One `stat` per new or changed placement on the main actor; cheap compared
        // with parsing, which happens off the main actor.
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        let version = FileVersion(
            modified: attributes[.modificationDate] as? Date,
            byteCount: (attributes[.size] as? NSNumber)?.intValue,
            fileNumber: (attributes[.systemFileNumber] as? NSNumber)?.intValue
        )
        return (Key(path: path, version: version), url)
    }
}

/// A built prototype handed from the loading task to its waiters. Created and used on
/// the main actor only; `@unchecked` because `Task` results must be `Sendable`.
private struct PrototypeHandoff: @unchecked Sendable {
    let node: SCNNode
}

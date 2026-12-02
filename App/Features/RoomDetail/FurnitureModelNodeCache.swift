import Foundation
import SceneKit
import ScanSpaceKit

/// Loaded catalog models (`<catalog>/<itemId>/model.usdz`) for the room's 3D view, keyed
/// by file path and modification date, so a model replaced in the catalog is re-read and
/// an item placed several times is loaded once. Hands out clones that share geometry.
///
/// Files are parsed off the main actor (`BlockingWork.run` + `SceneKitModelFiles`); the
/// view shows the procedural model until `node(forRelativePath:inCatalog:)` returns.
/// Concurrent requests for the same file share one load; failures are remembered so a
/// broken file is not re-read on every update.
@MainActor
final class FurnitureModelNodeCache {
    private struct Key: Hashable {
        var path: String
        var modified: Date?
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
    static let maximumEntries = 64

    private var prototypes: [Key: SCNNode] = [:]
    /// Files that failed to load.
    private var failures: Set<Key> = []
    private var inFlight: [Key: Task<SceneKitSceneHandoff?, Never>] = [:]

    /// Synchronous check: a clone when the model is cached, without touching the file's
    /// contents (only its attributes).
    func lookup(relativePath: String, inCatalog catalogDirectory: URL) -> Lookup {
        guard case let (key, _)? = resolve(relativePath: relativePath, inCatalog: catalogDirectory) else {
            return .unavailable
        }
        if let prototype = prototypes[key] { return .loaded(prototype.clone()) }
        if failures.contains(key) { return .unavailable }
        return .needsLoading
    }

    /// A fresh clone of the model at `relativePath`, loading it off the main actor when
    /// needed; `nil` when the path is unsafe, the file is missing or SceneKit can't read it.
    func node(forRelativePath relativePath: String, inCatalog catalogDirectory: URL) async -> SCNNode? {
        guard case let (key, url)? = resolve(relativePath: relativePath, inCatalog: catalogDirectory) else { return nil }
        if let prototype = prototypes[key] { return prototype.clone() }
        guard !failures.contains(key) else { return nil }

        let task = inFlight[key] ?? startLoading(url, key: key)
        let handoff = await task.value
        // Another caller may have finished the same load first.
        if let prototype = prototypes[key] { return prototype.clone() }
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
        if prototypes.count >= Self.maximumEntries { prototypes.removeAll() }
        prototypes[key] = prototype
        return prototype.clone()
    }

    func removeAll() {
        prototypes.removeAll()
        failures.removeAll()
        inFlight.values.forEach { $0.cancel() }
        inFlight.removeAll()
    }

    // MARK: Helpers

    private func startLoading(_ url: URL, key: Key) -> Task<SceneKitSceneHandoff?, Never> {
        let task = Task<SceneKitSceneHandoff?, Never> {
            try? await BlockingWork.run(qos: .userInitiated) {
                try SceneKitSceneHandoff(scene: SceneKitModelFiles.loadScene(from: url))
            }
        }
        inFlight[key] = task
        return task
    }

    private func resolve(relativePath: String, inCatalog catalogDirectory: URL) -> (Key, URL)? {
        guard let url = CatalogLayout.resolve(relativePath: relativePath, inCatalog: catalogDirectory) else {
            return nil
        }
        let path = url.path(percentEncoded: false)
        // NOTE: One `stat` per new or changed placement on the main actor; cheap compared
        // with parsing, which happens off the main actor.
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return (Key(path: path, modified: attributes[.modificationDate] as? Date), url)
    }
}

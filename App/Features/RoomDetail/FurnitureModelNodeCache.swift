import Foundation
import SceneKit
import ScanSpaceKit

/// Loaded catalog models (`<catalog>/<itemId>/model.usdz`) for the room's 3D view, keyed
/// by file path and modification date, so a model replaced in the catalog is re-read and
/// an item placed several times is loaded once. Hands out clones that share geometry.
@MainActor
final class FurnitureModelNodeCache {
    private struct Key: Hashable {
        var path: String
        var modified: Date?
    }

    /// Upper bound of distinct models kept, so a huge catalog cannot pile up memory.
    static let maximumEntries = 64

    private var prototypes: [Key: SCNNode] = [:]
    /// Files that failed to load, so a broken model is not re-read on every update.
    private var failures: Set<Key> = []

    /// A fresh clone of the model at `relativePath` (relative to `catalogDirectory`), or
    /// `nil` when the path is unsafe, the file is missing or SceneKit can't read it.
    func node(forRelativePath relativePath: String, inCatalog catalogDirectory: URL) -> SCNNode? {
        guard let url = CatalogLayout.resolve(relativePath: relativePath, inCatalog: catalogDirectory) else {
            return nil
        }
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let key = Key(path: path, modified: attributes?[.modificationDate] as? Date)
        if let prototype = prototypes[key] { return prototype.clone() }
        guard !failures.contains(key) else { return nil }

        // NOTE: `SCNScene(url:)` parses the USDZ on the main actor. Catalog models are
        // limited to the triangle budget (100k), but a layout with many different models
        // may stall the first 3D frame; measure on device and move loading off the main
        // actor (e.g. `BlockingWork.run` + `SCNScene(url:)`, then attach) if needed.
        guard let scene = try? SCNScene(url: url, options: nil) else {
            failures.insert(key)
            return nil
        }
        let prototype = SCNNode()
        for child in scene.rootNode.childNodes {
            prototype.addChildNode(child)
        }
        if prototypes.count >= Self.maximumEntries { prototypes.removeAll() }
        prototypes[key] = prototype
        return prototype.clone()
    }

    func removeAll() {
        prototypes.removeAll()
        failures.removeAll()
    }
}

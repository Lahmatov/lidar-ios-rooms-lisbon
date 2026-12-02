import CoreGraphics
import Metal
import SceneKit
import ScanSpaceKit

/// Catalog thumbnails of procedural models, rendered on demand with an off-screen
/// `SCNRenderer` (same framing and lights as file thumbnails, `SceneKitThumbnailStudio`)
/// and kept in memory, keyed by `ParametricModelRequest` + pixel size.
///
/// Scrolling stays smooth because at most one render runs at a time, the caller yields
/// between renders, and a request whose view went away (task cancelled) while waiting is
/// dropped without rendering. Nothing is written to disk: a thumbnail file, when the item
/// has one, always wins (`FurnitureThumbnailView`).
@MainActor
final class ParametricThumbnailCache {
    static let shared = ParametricThumbnailCache()

    static let defaultMaximumEntries = 96
    /// Pause between polls while another render is running.
    static let waitInterval = Duration.milliseconds(16)

    private struct Key: Hashable {
        var request: ParametricModelRequest
        var pixelSize: Int
    }

    private let nodeCache: ParametricNodeCache
    private let maximumEntries: Int
    private var images: [Key: CGImage] = [:]
    /// Least recently used first.
    private var recency: [Key] = []
    /// Requests that could not be rendered (no Metal, empty bitmap); not retried.
    private var failures: Set<Key> = []
    private var isRendering = false
    private var renderer: SCNRenderer?

    init(nodeCache: ParametricNodeCache = .shared, maximumEntries: Int = ParametricThumbnailCache.defaultMaximumEntries) {
        self.nodeCache = nodeCache
        self.maximumEntries = Swift.max(1, maximumEntries)
    }

    /// The thumbnail when it was rendered before; never renders.
    func cachedImage(for request: ParametricModelRequest, pixelSize: Int) -> CGImage? {
        let key = Key(request: request, pixelSize: pixelSize)
        guard let image = images[key] else { return nil }
        touch(key)
        return image
    }

    /// The thumbnail, rendered when needed after any render already in flight. `nil` when
    /// the task is cancelled while waiting, the size is not positive or rendering fails.
    func image(for request: ParametricModelRequest, pixelSize: Int) async -> CGImage? {
        guard pixelSize > 0 else { return nil }
        let key = Key(request: request, pixelSize: pixelSize)
        while isRendering {
            do {
                try await Task.sleep(for: Self.waitInterval)
            } catch {
                return nil
            }
        }
        if let cached = cachedImage(for: request, pixelSize: pixelSize) { return cached }
        guard !failures.contains(key), !Task.isCancelled else { return nil }

        // Main actor: nothing can start another render between the check and this line.
        isRendering = true
        let image = render(request, pixelSize: pixelSize)
        isRendering = false
        if let image {
            store(image, for: key)
        } else {
            failures.insert(key)
        }
        // Let scrolling and other views run before the next render starts.
        await Task.yield()
        return image
    }

    func removeAll() {
        images.removeAll()
        recency.removeAll()
        failures.removeAll()
    }

    // MARK: Rendering

    private func render(_ request: ParametricModelRequest, pixelSize: Int) -> CGImage? {
        guard let renderer = sharedRenderer() else { return nil }
        let scene = SCNScene()
        scene.rootNode.addChildNode(nodeCache.node(for: request))
        let image = SceneKitThumbnailStudio.snapshot(of: scene, pixelSize: pixelSize, renderer: renderer)
        // Drop the scene so the renderer keeps no reference to the nodes.
        renderer.scene = nil
        return image
    }

    /// One renderer for every thumbnail, so the Metal pipeline is set up once.
    private func sharedRenderer() -> SCNRenderer? {
        if let renderer { return renderer }
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let created = SCNRenderer(device: device, options: nil)
        renderer = created
        return created
    }

    // MARK: Bookkeeping

    private func store(_ image: CGImage, for key: Key) {
        if images[key] == nil, images.count >= maximumEntries, let oldest = recency.first {
            recency.removeFirst()
            images[oldest] = nil
        }
        images[key] = image
        touch(key)
    }

    private func touch(_ key: Key) {
        if let index = recency.firstIndex(of: key) {
            guard index != recency.count - 1 else { return }
            recency.remove(at: index)
        }
        recency.append(key)
    }
}

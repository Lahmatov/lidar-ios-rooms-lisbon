import Foundation
import Observation
import ScanSpaceKit

/// How a catalog item names its thumbnail in the `ThumbnailPipeline` cache (pure: the
/// file URL and the revision are passed in, so building a key never touches the disk).
enum CatalogThumbnailKey {
    /// A stamp that changes when the item's thumbnail or model path changes or when
    /// `revision` is bumped (the file at the same path was replaced). Made from values
    /// already in memory.
    static func fileStamp(for item: FurnitureItem, revision: Int) -> Int64 {
        let text = "\(item.thumbnailPath ?? "")|\(item.modelPath ?? "")|\(revision)"
        return Int64(bitPattern: StableHash.fnv1a64(text))
    }

    /// The key of the item's own `thumbnail.jpg`, or `nil` when it has none.
    static func fileKey(
        for item: FurnitureItem, fileURL: URL?, revision: Int, points: Double, displayScale: Double
    ) -> ThumbnailCacheKey? {
        guard let fileURL else { return nil }
        let source = ThumbnailSource.file(path: fileURL.path, stamp: fileStamp(for: item, revision: revision))
        return ThumbnailCacheKey(source: source, points: points, displayScale: displayScale)
    }

    /// The key of the item's procedural model, rendered off screen.
    static func parametricKey(for item: FurnitureItem, points: Double, displayScale: Double) -> ThumbnailCacheKey {
        ThumbnailCacheKey(
            source: .parametric(ParametricModelRequest(item: item)), points: points, displayScale: displayScale
        )
    }
}

/// Counts how often the thumbnail file at a path was replaced, so a row whose item value
/// did not change still reloads its image.
@MainActor
@Observable
final class CatalogThumbnailRevisions {
    static let shared = CatalogThumbnailRevisions()

    private var revisions: [String: Int] = [:]

    func revision(forPath path: String) -> Int {
        revisions[path] ?? 0
    }

    func bump(path: String) {
        revisions[path, default: 0] += 1
    }

    /// Call after a model was attached to or removed from `item`: forgets the cached
    /// images of its thumbnail file and makes visible rows load it again.
    static func invalidate(_ item: FurnitureItem, catalogStore: any CatalogStoring) {
        guard let url = catalogStore.thumbnailURL(for: item) else { return }
        ThumbnailPipeline.shared.invalidate(filePath: url.path)
        shared.bump(path: url.path)
    }
}

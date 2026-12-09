import CoreGraphics
import ScanSpaceKit

/// The Phase 6 entry point for procedural thumbnails, kept only so callers that have not
/// moved to `ThumbnailPipeline` yet still build. It owns nothing: every call goes to the
/// pipeline with a `.parametric` key (memory LRU, disk cache, one render at a time).
///
/// New code uses `ThumbnailPipeline.shared` with a `ThumbnailCacheKey` directly; delete
/// this type once nothing references it.
@MainActor
final class ParametricThumbnailCache {
    static let shared = ParametricThumbnailCache()

    private let pipeline: ThumbnailPipeline

    init(pipeline: ThumbnailPipeline? = nil) {
        self.pipeline = pipeline ?? .shared
    }

    /// The thumbnail when it is in memory; never renders.
    func cachedImage(for request: ParametricModelRequest, pixelSize: Int) -> CGImage? {
        guard pixelSize > 0 else { return nil }
        return pipeline.cachedImage(for: Self.key(request, pixelSize: pixelSize))
    }

    /// The thumbnail from memory, disk or a new render; `nil` when the task is cancelled,
    /// the size is not positive or rendering fails.
    func image(for request: ParametricModelRequest, pixelSize: Int) async -> CGImage? {
        guard pixelSize > 0 else { return nil }
        return await pipeline.image(for: Self.key(request, pixelSize: pixelSize))
    }

    /// Empties the pipeline's memory cache.
    func removeAll() {
        pipeline.removeAllFromMemory()
    }

    private static func key(_ request: ParametricModelRequest, pixelSize: Int) -> ThumbnailCacheKey {
        ThumbnailCacheKey(source: .parametric(request), pixelSize: pixelSize)
    }
}

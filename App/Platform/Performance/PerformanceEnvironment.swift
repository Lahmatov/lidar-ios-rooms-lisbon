import CoreGraphics
import SwiftUI
import ScanSpaceKit

// App-side contracts of the Phase 7 performance work (docs/adr/0003). The pure logic
// (`PerformanceMonitor`, `LRUCache`, `ThumbnailCacheKey`, `Scene3DRenderSettings`) is in
// ScanSpaceKit; the types below are what screens use.

private struct GraphicsQualityKey: EnvironmentKey {
    static let defaultValue: GraphicsQuality = .fast
}

extension EnvironmentValues {
    /// The "Graphics quality" setting. Set once at the root from
    /// `SettingsViewModel.graphicsQuality`; every SceneKit view reads it and maps it with
    /// `Scene3DRenderSettings.settings(for:)`, so screens never pass it along.
    var graphicsQuality: GraphicsQuality {
        get { self[GraphicsQualityKey.self] }
        set { self[GraphicsQualityKey.self] = newValue }
    }
}

/// Small images for list rows: decoded or rendered off the main actor at display size,
/// kept in a bounded in-memory LRU (emptied on a memory warning) and, for off-screen
/// renders, in an on-disk cache.
///
/// The live implementation is `ThumbnailPipeline.shared`
/// (`App/Platform/Performance/ThumbnailPipeline.swift`). Rows use it like this:
/// ```swift
/// .task(id: key) {                       // cancelled when the row disappears
///     image = ThumbnailPipeline.shared.cachedImage(for: key)
///     if image == nil { image = await ThumbnailPipeline.shared.image(for: key) }
/// }
/// ```
@MainActor
protocol ThumbnailImageProviding: AnyObject {
    /// The image when it is in memory; never loads, decodes or renders.
    func cachedImage(for key: ThumbnailCacheKey) -> CGImage?
    /// The image, loaded (file), read from the disk cache or rendered (procedural model)
    /// when needed. `nil` when the calling task was cancelled, the file is missing or
    /// unreadable, or rendering is not possible.
    func image(for key: ThumbnailCacheKey) async -> CGImage?
    /// Forgets every cached size of the image file at `path` (its `thumbnail.jpg` was replaced).
    func invalidate(filePath path: String)
    /// Empties the in-memory cache (memory warning).
    func removeAllFromMemory()
}

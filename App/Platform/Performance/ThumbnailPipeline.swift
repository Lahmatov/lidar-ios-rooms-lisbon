import CoreGraphics
import Foundation
import ImageIO
import SceneKit
import UniformTypeIdentifiers
import ScanSpaceKit

/// The app's `ThumbnailImageProviding` (docs/adr/0003, decision 3): small images for list
/// rows, never decoded at full size and never on the main actor.
///
/// - Memory: one `LRUCache` keyed by `ThumbnailCacheKey`, bounded by entry count and by
///   pixel bytes, emptied on a memory warning (`PerformanceProbe`).
/// - Files (`.file`): decoded with `CGImageSourceCreateThumbnailAtIndex` at the key's
///   pixel size on a GCD thread (`BlockingWork.run`, utility QoS), at most
///   `maximumConcurrentDecodes` at a time. `.thumbnailDecode` is recorded.
/// - Procedural models (`.parametric`): read from `Caches/Thumbnails/<diskFileName>`
///   when an earlier launch rendered them; otherwise rendered once off screen with the
///   shared `SCNRenderer` (one render at a time, spaced so scrolling keeps its frames),
///   `.thumbnailRender` recorded, and written as PNG on a GCD thread. The disk cache is
///   pruned with `DiskCachePolicy.thumbnails` at most once per launch, off the main actor.
/// - Requests for the same key share one decode or render. A caller whose task is
///   cancelled gets `nil`; work that has not started yet is dropped with it.
@MainActor
final class ThumbnailPipeline: ThumbnailImageProviding {
    static let shared = ThumbnailPipeline(diskDirectory: ThumbnailPipeline.defaultDiskDirectory)

    nonisolated static let defaultCountLimit = 400
    /// 32 MiB of decoded pixels: about 200 thumbnails of 192 x 192 (64 pt at 3x).
    nonisolated static let defaultMemoryCostLimit = 32 * 1_024 * 1_024
    /// Decodes and disk reads running at once; more would only add GCD threads.
    nonisolated static let maximumConcurrentDecodes = 3
    /// How often a waiting request checks for a free slot.
    nonisolated static let pollInterval = Duration.milliseconds(8)
    /// Minimum time between two off-screen renders (one frame at 60 Hz), so a screen
    /// full of new rows never renders back to back on the main actor.
    nonisolated static let renderSpacing: TimeInterval = 0.016
    /// Prefix of the hidden staging files `writePNG` moves into place.
    nonisolated static let stagingPrefix = ".thumbnail-"
    /// A staging file older than this was left behind by a killed process; `prune` removes it.
    nonisolated static let staleStagingAge: TimeInterval = 3_600
    /// Procedural thumbnails use the detailed geometry: they are rendered once and kept.
    static let renderStyle = ParametricRenderStyle.thumbnail

    /// `Caches/Thumbnails/`. Building the URL touches no file.
    nonisolated static var defaultDiskDirectory: URL {
        URL.cachesDirectory.appending(path: "Thumbnails", directoryHint: .isDirectory)
    }

    private enum Outcome: Sendable {
        case finished(ThumbnailImageHandoff?)
        /// The producing caller was cancelled before any work started.
        case abandoned
    }

    private var memory: LRUCache<ThumbnailCacheKey, CGImage>
    /// Keys a caller is producing right now; others wait in `waiters`.
    private var producing: Set<ThumbnailCacheKey> = []
    private var waiters: [ThumbnailCacheKey: [CheckedContinuation<Outcome, Never>]] = [:]
    /// Procedural renders that failed (no Metal, empty bitmap); not retried until the
    /// memory cache is emptied.
    private var renderFailures: Set<ThumbnailCacheKey> = []
    private var activeDecodes = 0
    /// Most decodes and disk reads at once. Tests lower it to hold requests back.
    var decodeSlotLimit = ThumbnailPipeline.maximumConcurrentDecodes
    private var lastRenderEnd: TimeInterval = -.infinity
    private var hasScheduledPrune = false
    /// Disk writes and the prune run one after another, in this chain.
    private var pendingDiskWork: Task<Void, Never>?

    private let diskDirectory: URL?
    private let nodeCache: ParametricNodeCache
    private let performance: any PerformanceRecording
    private let diskPolicy: DiskCachePolicy

    /// - Parameters:
    ///   - diskDirectory: where procedural renders are kept; `nil` keeps them in memory only.
    ///   - nodeCache: builds the procedural models (`nil`: the shared cache).
    init(
        diskDirectory: URL?,
        nodeCache: ParametricNodeCache? = nil,
        performance: any PerformanceRecording = PerformanceMonitor.shared,
        countLimit: Int = ThumbnailPipeline.defaultCountLimit,
        memoryCostLimit: Int = ThumbnailPipeline.defaultMemoryCostLimit,
        diskPolicy: DiskCachePolicy = .thumbnails
    ) {
        self.diskDirectory = diskDirectory
        self.nodeCache = nodeCache ?? .shared
        self.performance = performance
        self.diskPolicy = diskPolicy
        memory = LRUCache(countLimit: countLimit, costLimit: memoryCostLimit)
    }

    /// Number of images in memory.
    var memoryCount: Int { memory.count }

    /// `true` while a caller decodes or renders `key` (tests).
    func isProducing(_ key: ThumbnailCacheKey) -> Bool {
        producing.contains(key)
    }

    /// Callers waiting for the producer of `key` (tests).
    func waiterCount(for key: ThumbnailCacheKey) -> Int {
        waiters[key]?.count ?? 0
    }

    // MARK: ThumbnailImageProviding

    func cachedImage(for key: ThumbnailCacheKey) -> CGImage? {
        memory.value(forKey: key)
    }

    func image(for key: ThumbnailCacheKey) async -> CGImage? {
        while true {
            if let cached = memory.value(forKey: key) { return cached }
            guard !Task.isCancelled else { return nil }

            let outcome: Outcome
            if producing.contains(key) {
                outcome = await withCheckedContinuation { continuation in
                    waiters[key, default: []].append(continuation)
                }
                // The producer gave up before starting: try again (maybe as the producer).
                if case .abandoned = outcome { continue }
            } else {
                producing.insert(key)
                outcome = await produce(key)
                producing.remove(key)
                for waiter in waiters.removeValue(forKey: key) ?? [] {
                    waiter.resume(returning: outcome)
                }
            }
            guard case .finished(let image) = outcome, !Task.isCancelled else { return nil }
            return image?.image
        }
    }

    func invalidate(filePath path: String) {
        for key in memory.keysByRecency {
            if case .file(let filePath, _) = key.source, filePath == path {
                memory.removeValue(forKey: key)
            }
        }
    }

    func removeAllFromMemory() {
        memory.removeAll()
        renderFailures.removeAll()
    }

    /// Waits until queued disk writes and the prune are done (tests).
    func waitForDiskWork() async {
        await pendingDiskWork?.value
    }

    // MARK: Producing

    private func produce(_ key: ThumbnailCacheKey) async -> Outcome {
        switch key.source {
        case .file(let path, _):
            return await decodeFile(atPath: path, key: key)
        case .parametric(let request):
            return await renderParametric(request, key: key)
        }
    }

    private func decodeFile(atPath path: String, key: ThumbnailCacheKey) async -> Outcome {
        guard await acquireDecodeSlot() else { return .abandoned }
        let span = performance.begin(.thumbnailDecode)
        let decoded = await Self.decodeOffMain(atPath: path, maxPixelSize: key.pixelSize)
        activeDecodes -= 1
        guard let decoded else { return .finished(nil) }
        performance.end(span)
        store(decoded.image, for: key)
        return .finished(decoded)
    }

    private func renderParametric(_ request: ParametricModelRequest, key: ThumbnailCacheKey) async -> Outcome {
        if let diskDirectory {
            guard await acquireDecodeSlot() else { return .abandoned }
            let path = diskDirectory.appending(path: key.diskFileName, directoryHint: .notDirectory)
                .path(percentEncoded: false)
            let span = performance.begin(.thumbnailDecode)
            let stored = await Self.decodeOffMain(atPath: path, maxPixelSize: key.pixelSize)
            activeDecodes -= 1
            schedulePruneIfNeeded(in: diskDirectory)
            if let stored {
                performance.end(span)
                store(stored.image, for: key)
                return .finished(stored)
            }
        }
        guard !renderFailures.contains(key) else { return .finished(nil) }
        guard await waitForRenderTurn() else { return .abandoned }

        let rendered = performance.measure(.thumbnailRender) {
            render(request, pixelSize: key.pixelSize)
        }
        lastRenderEnd = ProcessInfo.processInfo.systemUptime
        guard let rendered else {
            renderFailures.insert(key)
            return .finished(nil)
        }
        store(rendered, for: key)
        if let diskDirectory {
            writeToDisk(rendered, named: key.diskFileName, in: diskDirectory)
        }
        return .finished(ThumbnailImageHandoff(image: rendered))
    }

    /// One synchronous render on the main actor with the shared renderer.
    private func render(_ request: ParametricModelRequest, pixelSize: Int) -> CGImage? {
        guard let renderer = SceneKitOffscreenRenderer.shared() else { return nil }
        let scene = SCNScene()
        scene.rootNode.addChildNode(nodeCache.node(for: request, style: Self.renderStyle))
        let antialiasing = Self.renderStyle.settings.thumbnailAntialiasing.sceneKitMode
        guard let image = SceneKitThumbnailStudio.snapshot(
            of: scene, pixelSize: pixelSize, renderer: renderer, antialiasing: antialiasing
        ) else { return nil }
        // NOTE: The snapshot is assumed to be `pixelSize` pixels; should SceneKit apply a
        // screen scale, the larger bitmap is scaled down here (small, so cheap).
        guard Swift.max(image.width, image.height) > pixelSize else { return image }
        return (try? SceneKitFurnitureThumbnailRenderer.downscaled(image, maxPixelSize: pixelSize)) ?? image
    }

    private func store(_ image: CGImage, for key: ThumbnailCacheKey) {
        memory.insert(image, forKey: key, cost: image.bytesPerRow * image.height)
    }

    // MARK: Gates

    /// Waits for a free decode slot; `false` when the task was cancelled meanwhile.
    private func acquireDecodeSlot() async -> Bool {
        while activeDecodes >= decodeSlotLimit {
            do {
                try await Task.sleep(for: Self.pollInterval)
            } catch {
                return false
            }
        }
        guard !Task.isCancelled else { return false }
        activeDecodes += 1
        return true
    }

    /// Waits until the previous render is `renderSpacing` ago; `false` when cancelled.
    private func waitForRenderTurn() async -> Bool {
        while ProcessInfo.processInfo.systemUptime - lastRenderEnd < Self.renderSpacing {
            do {
                try await Task.sleep(for: Self.pollInterval)
            } catch {
                return false
            }
        }
        return !Task.isCancelled
    }

    // MARK: Disk

    private func writeToDisk(_ image: CGImage, named name: String, in directory: URL) {
        let handoff = ThumbnailImageHandoff(image: image)
        let url = directory.appending(path: name, directoryHint: .notDirectory)
        enqueueDiskWork {
            try? Self.writePNG(handoff.image, to: url)
        }
        schedulePruneIfNeeded(in: directory)
    }

    private func schedulePruneIfNeeded(in directory: URL) {
        guard !hasScheduledPrune else { return }
        hasScheduledPrune = true
        let policy = diskPolicy
        enqueueDiskWork {
            Self.prune(directory, policy: policy, now: Date())
        }
    }

    /// Runs `work` on a GCD thread after the previously queued disk work.
    private func enqueueDiskWork(_ work: @escaping @Sendable () -> Void) {
        let previous = pendingDiskWork
        pendingDiskWork = Task {
            await previous?.value
            _ = try? await BlockingWork.run(qos: .utility) { work() }
        }
    }

    // MARK: Blocking helpers (GCD threads)

    private static func decodeOffMain(atPath path: String, maxPixelSize: Int) async -> ThumbnailImageHandoff? {
        // `try?` flattens the optional result.
        let decoded = try? await BlockingWork.run(qos: .utility) {
            Self.decodeThumbnail(atPath: path, maxPixelSize: maxPixelSize).map(ThumbnailImageHandoff.init)
        }
        return decoded
    }

    /// The image at `path` scaled so its longest edge is at most `maxPixelSize`, with the
    /// EXIF orientation applied; ImageIO decodes only what that size needs. `nil` for a
    /// missing or unreadable file. Blocking.
    nonisolated static func decodeThumbnail(atPath path: String, maxPixelSize: Int) -> CGImage? {
        let url = URL(filePath: path, directoryHint: .notDirectory)
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Swift.max(1, maxPixelSize),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Writes `image` as PNG next to `url` first, then moves it in place, so a reader
    /// never sees half a file. Blocking.
    nonisolated static func writePNG(_ image: CGImage, to url: URL) throws {
        let fileManager = FileManager.default
        let directory = url.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporaryURL = directory.appending(
            path: "\(stagingPrefix)\(UUID().uuidString).png", directoryHint: .notDirectory
        )
        defer { try? fileManager.removeItem(at: temporaryURL) }
        guard let destination = CGImageDestinationCreateWithURL(
            temporaryURL as CFURL, UTType.png.identifier as CFString, 1, nil
        ) else {
            throw ThumbnailPipelineError.writeFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ThumbnailPipelineError.writeFailed }
        if fileManager.fileExists(atPath: url.path(percentEncoded: false)) {
            _ = try fileManager.replaceItemAt(url, withItemAt: temporaryURL)
        } else {
            try fileManager.moveItem(at: temporaryURL, to: url)
        }
    }

    /// Deletes the files of `directory` that `policy` rejects, and staging files that a
    /// killed process left behind (`writePNG` could not clean up; they are hidden, so the
    /// policy never counts them). Blocking; errors only mean a file stays until the next
    /// launch.
    nonisolated static func prune(_ directory: URL, policy: DiskCachePolicy, now: Date) {
        let fileManager = FileManager.default
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: []
        ) else { return }
        var urlsByName: [String: URL] = [:]
        var entries: [DiskCacheEntry] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            let name = url.lastPathComponent
            let modifiedAt = values.contentModificationDate ?? .distantPast
            if name.hasPrefix(stagingPrefix) {
                // A young staging file may belong to a write that is running right now.
                if now.timeIntervalSince(modifiedAt) > staleStagingAge {
                    try? fileManager.removeItem(at: url)
                }
                continue
            }
            // Other hidden files are not thumbnails.
            guard !name.hasPrefix(".") else { continue }
            urlsByName[name] = url
            entries.append(DiskCacheEntry(name: name, byteCount: values.fileSize ?? 0, modifiedAt: modifiedAt))
        }
        for name in policy.namesToRemove(from: entries, now: now) {
            if let url = urlsByName[name] { try? fileManager.removeItem(at: url) }
        }
    }
}

enum ThumbnailPipelineError: Error {
    case writeFailed
}

/// Hands a decoded or rendered image between threads. `CGImage` is immutable.
struct ThumbnailImageHandoff: @unchecked Sendable {
    let image: CGImage
}

import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// Runs the real ImageIO and SceneKit code of `ThumbnailPipeline` (hosted in the app,
/// Simulator) against a fresh temporary folder per test.
@MainActor
@Suite("ThumbnailPipeline")
struct ThumbnailPipelineTests {
    let root: URL
    let diskDirectory: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "ScanSpaceThumbnailTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        diskDirectory = root.appending(path: "Thumbnails", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    // MARK: Helpers

    private func pipelineTestsRemoveRoot() {
        try? FileManager.default.removeItem(at: root)
    }

    private func pipelineTestsMake(
        performance: any PerformanceRecording = NoopPerformanceRecorder()
    ) -> ThumbnailPipeline {
        ThumbnailPipeline(diskDirectory: diskDirectory, performance: performance)
    }

    /// Writes a solid-colour PNG of the given pixel size and returns its path.
    private func pipelineTestsWriteImage(named name: String, width: Int, height: Int) throws -> String {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.8, green: 0.3, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let url = root.appending(path: name, directoryHint: .notDirectory)
        let destination = try #require(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url.path(percentEncoded: false)
    }

    private func pipelineTestsFileKey(path: String, pixelSize: Int = 128, stamp: Int64 = 1) -> ThumbnailCacheKey {
        ThumbnailCacheKey(source: .file(path: path, stamp: stamp), pixelSize: pixelSize)
    }

    private func pipelineTestsParametricKey(pixelSize: Int = 64) -> ThumbnailCacheKey {
        let request = ParametricModelRequest(
            category: .chair, name: "Pipeline test chair", widthCm: 45, depthCm: 50, heightCm: 90
        )
        return ThumbnailCacheKey(source: .parametric(request), pixelSize: pixelSize)
    }

    /// Polls `condition` until it holds or about five seconds passed.
    private func pipelineTestsWait(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<2_500 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return condition()
    }

    private func pipelineTestsExists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    private func pipelineTestsSpanNames(_ recorder: any PerformanceRecording) -> Set<PerformanceSpanName> {
        Set(recorder.snapshot().spans.map(\.name))
    }

    // MARK: Files

    @Test("a file thumbnail is decoded at the key's pixel size, not at full size")
    func fileDownsampled() async throws {
        defer { pipelineTestsRemoveRoot() }
        let path = try pipelineTestsWriteImage(named: "photo.png", width: 1_200, height: 600)
        let pipeline = pipelineTestsMake()

        let image = try #require(await pipeline.image(for: pipelineTestsFileKey(path: path, pixelSize: 128)))

        #expect(Swift.max(image.width, image.height) <= 128)
        #expect(Swift.max(image.width, image.height) >= 120)
        #expect(image.width > image.height, "The aspect ratio is kept")
    }

    @Test("a decoded thumbnail is served from memory afterwards")
    func fileCacheHit() async throws {
        defer { pipelineTestsRemoveRoot() }
        let path = try pipelineTestsWriteImage(named: "photo.png", width: 400, height: 400)
        let monitor = PerformanceMonitor()
        let recorder: any PerformanceRecording = monitor
        let pipeline = pipelineTestsMake(performance: recorder)
        let key = pipelineTestsFileKey(path: path)
        #expect(pipeline.cachedImage(for: key) == nil, "Nothing is decoded by a lookup")

        let first = try #require(await pipeline.image(for: key))
        let cached = try #require(pipeline.cachedImage(for: key))
        let second = try #require(await pipeline.image(for: key))

        #expect(cached === first)
        #expect(second === first)
        #expect(recorder.snapshot().spans.first { $0.name == .thumbnailDecode }?.count == 1)
    }

    @Test("concurrent requests for the same key share one decode")
    func concurrentRequestsShareWork() async throws {
        defer { pipelineTestsRemoveRoot() }
        let path = try pipelineTestsWriteImage(named: "photo.png", width: 800, height: 800)
        let monitor = PerformanceMonitor()
        let recorder: any PerformanceRecording = monitor
        let pipeline = pipelineTestsMake(performance: recorder)
        let key = pipelineTestsFileKey(path: path)

        // Bools cross the child tasks (CGImage need not be Sendable).
        async let first: Bool = pipeline.image(for: key) != nil
        async let second: Bool = pipeline.image(for: key) != nil
        let results = await [first, second]

        #expect(results == [true, true])
        #expect(recorder.snapshot().spans.first { $0.name == .thumbnailDecode }?.count == 1)
    }

    @Test("invalidating a file forgets every size of it and nothing else")
    func invalidateFile() async throws {
        defer { pipelineTestsRemoveRoot() }
        let path = try pipelineTestsWriteImage(named: "a.png", width: 300, height: 300)
        let otherPath = try pipelineTestsWriteImage(named: "b.png", width: 300, height: 300)
        let pipeline = pipelineTestsMake()
        let small = pipelineTestsFileKey(path: path, pixelSize: 64)
        let large = pipelineTestsFileKey(path: path, pixelSize: 128)
        let other = pipelineTestsFileKey(path: otherPath, pixelSize: 64)
        _ = await pipeline.image(for: small)
        _ = await pipeline.image(for: large)
        _ = await pipeline.image(for: other)

        pipeline.invalidate(filePath: path)

        #expect(pipeline.cachedImage(for: small) == nil)
        #expect(pipeline.cachedImage(for: large) == nil)
        #expect(pipeline.cachedImage(for: other) != nil)
    }

    @Test("removing everything from memory empties the cache")
    func removeAllFromMemory() async throws {
        defer { pipelineTestsRemoveRoot() }
        let path = try pipelineTestsWriteImage(named: "a.png", width: 300, height: 300)
        let pipeline = pipelineTestsMake()
        let key = pipelineTestsFileKey(path: path)
        _ = await pipeline.image(for: key)
        #expect(pipeline.memoryCount == 1)

        pipeline.removeAllFromMemory()

        #expect(pipeline.memoryCount == 0)
        #expect(pipeline.cachedImage(for: key) == nil)
    }

    @Test("a missing or unreadable file gives nil")
    func missingFile() async throws {
        defer { pipelineTestsRemoveRoot() }
        let pipeline = pipelineTestsMake()
        let missing = root.appending(path: "missing.png").path(percentEncoded: false)
        let missingImage = await pipeline.image(for: pipelineTestsFileKey(path: missing))
        #expect(missingImage == nil)

        let garbage = root.appending(path: "garbage.png")
        try Data("not an image".utf8).write(to: garbage)
        let garbageImage = await pipeline.image(for: pipelineTestsFileKey(path: garbage.path(percentEncoded: false)))
        #expect(garbageImage == nil)
    }

    @Test("a cancelled caller gets nil")
    func cancelledCaller() async throws {
        defer { pipelineTestsRemoveRoot() }
        let path = try pipelineTestsWriteImage(named: "a.png", width: 300, height: 300)
        let pipeline = pipelineTestsMake()
        let key = pipelineTestsFileKey(path: path)

        let task = Task { @MainActor in await pipeline.image(for: key) == nil }
        task.cancel()

        let gotNil = await task.value
        #expect(gotNil, "Cancelled before it ran, so it gets nil")
        #expect(pipeline.cachedImage(for: key) == nil, "Nothing was decoded for it")
    }

    @Test("when the producing caller is cancelled before any work started, a waiting caller takes over")
    func cancelledProducerHandsOver() async throws {
        defer { pipelineTestsRemoveRoot() }
        let path = try pipelineTestsWriteImage(named: "a.png", width: 300, height: 300)
        let pipeline = pipelineTestsMake()
        let key = pipelineTestsFileKey(path: path)
        // No decode slot: the producer waits before any work has started.
        pipeline.decodeSlotLimit = 0

        let producer = Task { @MainActor in await pipeline.image(for: key) == nil }
        let isProducing = await pipelineTestsWait { pipeline.isProducing(key) }
        #expect(isProducing)
        let waiter = Task { @MainActor in await pipeline.image(for: key) != nil }
        let isWaiting = await pipelineTestsWait { pipeline.waiterCount(for: key) == 1 }
        #expect(isWaiting)

        producer.cancel()
        let producerGotNil = await producer.value
        pipeline.decodeSlotLimit = ThumbnailPipeline.maximumConcurrentDecodes
        let waiterGotImage = await waiter.value

        #expect(producerGotNil)
        #expect(waiterGotImage, "The waiter tried again as the producer")
        #expect(pipeline.cachedImage(for: key) != nil)
        #expect(pipeline.waiterCount(for: key) == 0)
    }

    @Test("the memory cache stays within its pixel-byte budget")
    func memoryBudget() async throws {
        defer { pipelineTestsRemoveRoot() }
        // One 64 x 64 RGBA thumbnail is 16 KiB: a 20 KiB budget holds exactly one.
        let pipeline = ThumbnailPipeline(
            diskDirectory: diskDirectory, performance: NoopPerformanceRecorder(), memoryCostLimit: 20 * 1_024
        )
        let first = try pipelineTestsWriteImage(named: "a.png", width: 64, height: 64)
        let second = try pipelineTestsWriteImage(named: "b.png", width: 64, height: 64)
        _ = await pipeline.image(for: pipelineTestsFileKey(path: first, pixelSize: 64))
        _ = await pipeline.image(for: pipelineTestsFileKey(path: second, pixelSize: 64))

        #expect(pipeline.memoryCount == 1)
        #expect(pipeline.cachedImage(for: pipelineTestsFileKey(path: second, pixelSize: 64)) != nil)
    }

    // MARK: Procedural models

    @Test("a procedural thumbnail is rendered once, written to disk and read back in the next launch")
    func parametricDiskCache() async throws {
        defer { pipelineTestsRemoveRoot() }
        let key = pipelineTestsParametricKey(pixelSize: 64)
        let firstRecorder: any PerformanceRecording = PerformanceMonitor()
        let firstLaunch = pipelineTestsMake(performance: firstRecorder)

        let rendered = try #require(await firstLaunch.image(for: key))
        await firstLaunch.waitForDiskWork()

        #expect(rendered.width == 64 && rendered.height == 64)
        #expect(pipelineTestsSpanNames(firstRecorder).contains(.thumbnailRender))
        let file = diskDirectory.appending(path: key.diskFileName)
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))

        let secondRecorder: any PerformanceRecording = PerformanceMonitor()
        let secondLaunch = pipelineTestsMake(performance: secondRecorder)
        let reloaded = try #require(await secondLaunch.image(for: key))

        #expect(reloaded.width == 64)
        #expect(!pipelineTestsSpanNames(secondRecorder).contains(.thumbnailRender), "Read from disk, not rendered")
        #expect(pipelineTestsSpanNames(secondRecorder).contains(.thumbnailDecode))
    }

    @Test("pruning removes files the disk policy rejects")
    func pruneDiskCache() throws {
        defer { pipelineTestsRemoveRoot() }
        try FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        let old = diskDirectory.appending(path: "old.png")
        let fresh = diskDirectory.appending(path: "fresh.png")
        try Data(repeating: 1, count: 10).write(to: old)
        try Data(repeating: 1, count: 10).write(to: fresh)
        let now = Date()
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-3_600)], ofItemAtPath: old.path(percentEncoded: false)
        )

        ThumbnailPipeline.prune(diskDirectory, policy: DiskCachePolicy(maximumBytes: 1_000, maximumCount: 1), now: now)

        #expect(!FileManager.default.fileExists(atPath: old.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: fresh.path(percentEncoded: false)))
    }

    @Test("pruning removes staging files a killed write left behind and does not count the others")
    func pruneStagingFiles() throws {
        defer { pipelineTestsRemoveRoot() }
        try FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        let stale = diskDirectory.appending(path: ThumbnailPipeline.stagingPrefix + "stale.png")
        let inUse = diskDirectory.appending(path: ThumbnailPipeline.stagingPrefix + "in-use.png")
        let kept = diskDirectory.appending(path: "kept.png")
        for url in [stale, inUse, kept] {
            try Data(repeating: 1, count: 10).write(to: url)
        }
        let now = Date()
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-2 * ThumbnailPipeline.staleStagingAge)],
            ofItemAtPath: stale.path(percentEncoded: false)
        )

        // One file allowed: a staging file must not push the real thumbnail out.
        ThumbnailPipeline.prune(diskDirectory, policy: DiskCachePolicy(maximumBytes: 1_000, maximumCount: 1), now: now)

        #expect(!pipelineTestsExists(stale))
        #expect(pipelineTestsExists(inUse), "A young staging file may belong to a running write")
        #expect(pipelineTestsExists(kept))
    }

    @Test("a procedural thumbnail is served from memory afterwards and forgotten with the memory cache")
    func parametricThumbnailFromMemory() async throws {
        defer { pipelineTestsRemoveRoot() }
        let pipeline = ThumbnailPipeline(diskDirectory: nil, performance: NoopPerformanceRecorder())
        let key = pipelineTestsParametricKey(pixelSize: 64)
        #expect(pipeline.cachedImage(for: key) == nil, "Nothing is rendered before it is asked for")
        let image = try #require(await pipeline.image(for: key))
        #expect(pipeline.cachedImage(for: key) === image)
        let again = await pipeline.image(for: key)
        #expect(again === image)
        pipeline.removeAllFromMemory()
        #expect(pipeline.cachedImage(for: key) == nil)
        #expect(pipeline.memoryCount == 0)
    }
}

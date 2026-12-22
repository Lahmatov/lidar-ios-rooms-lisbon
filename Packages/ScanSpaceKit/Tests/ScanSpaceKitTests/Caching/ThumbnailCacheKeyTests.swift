import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("ThumbnailCacheKey")
struct ThumbnailCacheKeyTests {
    private func request(
        name: String = "Sofa",
        widthCm: Double = 200,
        color: FurnitureColor = .neutral
    ) throws -> ParametricModelRequest {
        let category = try #require(FurnitureCategory.allCases.first)
        return ParametricModelRequest(
            category: category, name: name, widthCm: widthCm, depthCm: 90, heightCm: 80, color: color
        )
    }

    private func parametricKey(
        _ request: ParametricModelRequest, pixelSize: Int = 128, modelVersion: Int = 1
    ) -> ThumbnailCacheKey {
        ThumbnailCacheKey(source: .parametric(request), pixelSize: pixelSize, modelVersion: modelVersion)
    }

    // MARK: Bucketing

    @Test(arguments: [
        (0.0, 64), (-3.0, 64), (Double.nan, 64), (Double.infinity, 64),
        (1.0, 64), (64.0, 64), (64.5, 96), (96.0, 96), (100.0, 128), (150.0, 192),
        (500.0, 512), (512.0, 512), (513.0, 512), (5_000.0, 512),
    ])
    func bucketsPixelsUpToTheNextBucket(pixels: Double, expected: Int) {
        #expect(ThumbnailCacheKey.bucketedPixelSize(points: pixels, displayScale: 1) == expected)
    }

    @Test func bucketingMultipliesByTheDisplayScale() {
        #expect(ThumbnailCacheKey.bucketedPixelSize(points: 50, displayScale: 3) == 192)
        #expect(ThumbnailCacheKey.bucketedPixelSize(points: 32, displayScale: 2) == 64)
        #expect(ThumbnailCacheKey.bucketedPixelSize(points: 50, displayScale: 0) == 64)
        #expect(ThumbnailCacheKey.bucketedPixelSize(points: 50, displayScale: .nan) == 64)
    }

    @Test func nearbySizesShareAKey() throws {
        let source = ThumbnailSource.parametric(try request())
        let first = ThumbnailCacheKey(source: source, points: 44, displayScale: 3)
        let second = ThumbnailCacheKey(source: source, points: 46, displayScale: 3)
        #expect(first == second)
        #expect(first.pixelSize == 192)
        #expect(first.modelVersion == ThumbnailCacheKey.currentModelVersion)
    }

    @Test func pixelSizeIsAtLeastOne() throws {
        let key = ThumbnailCacheKey(source: .parametric(try request()), pixelSize: -5)
        #expect(key.pixelSize == 1)
    }

    // MARK: File names

    @Test func fileNameIsStableAcrossInstances() throws {
        let first = parametricKey(try request())
        let second = parametricKey(try request())
        #expect(first == second)
        #expect(first.diskFileName == second.diskFileName)
        #expect(first.hashValue == second.hashValue)
    }

    @Test func fileNameLooksLikeSixteenHexDigitsSizeAndPNG() throws {
        let name = parametricKey(try request(), pixelSize: 192).diskFileName
        #expect(name.hasSuffix("-192.png"))
        let hash = name.prefix(16)
        #expect(hash.count == 16)
        #expect(hash.allSatisfy { "0123456789abcdef".contains($0) })
        #expect(name.count == 16 + "-192.png".count)
    }

    @Test func fileNameChangesWithEveryInput() throws {
        let base = parametricKey(try request())
        let variants: [(String, ThumbnailCacheKey)] = [
            ("color", parametricKey(try request(color: FurnitureColor(red: 1, green: 0, blue: 0)))),
            ("size", parametricKey(try request(widthCm: 201))),
            ("name", parametricKey(try request(name: "Couch"))),
            ("pixel size", parametricKey(try request(), pixelSize: 256)),
            ("model version", parametricKey(try request(), modelVersion: 2)),
        ]
        var names: Set<String> = [base.diskFileName]
        for (label, key) in variants {
            #expect(key != base, "\(label) must change the key")
            #expect(key.diskFileName != base.diskFileName, "\(label) must change the file name")
            names.insert(key.diskFileName)
        }
        #expect(names.count == variants.count + 1)
    }

    @Test func fileSourceNameChangesWithStampAndPath() {
        let base = ThumbnailCacheKey(source: .file(path: "/a/b.jpg", stamp: 42), pixelSize: 128)
        let newerStamp = ThumbnailCacheKey(source: .file(path: "/a/b.jpg", stamp: 43), pixelSize: 128)
        let otherPath = ThumbnailCacheKey(source: .file(path: "/a/c.jpg", stamp: 42), pixelSize: 128)
        #expect(base.diskFileName != newerStamp.diskFileName)
        #expect(base.diskFileName != otherPath.diskFileName)
        #expect(base.canonicalDescription == "file|/a/b.jpg|42|128|v\(ThumbnailCacheKey.currentModelVersion)")
    }

    @Test func fileNameContainsNoUserText() throws {
        let item = try request(name: "Müller secret sofa")
        let parametric = parametricKey(item).diskFileName
        let file = ThumbnailCacheKey(
            source: .file(path: "/Users/alice/Scans/Kitchen/thumbnail.jpg", stamp: 1), pixelSize: 128
        ).diskFileName
        for name in [parametric, file] {
            for forbidden in ["secret", "sofa", "Müller", "alice", "Kitchen", "/", " "] {
                #expect(!name.contains(forbidden), "\(name) contains \(forbidden)")
            }
        }
    }

    @Test func parametricDescriptionListsAllInputs() throws {
        let item = try request(name: "Sofa", widthCm: 200.04)
        let key = parametricKey(item, pixelSize: 128)
        let expected = "parametric|\(item.category.rawValue)|Sofa|2000x900x800|"
            + "\(item.color.hexString)|\(item.front.rawValue)|128|v1"
        #expect(key.canonicalDescription == expected)
    }

    @Test func extremeDimensionsDoNotTrap() throws {
        let huge = ParametricModelRequest(
            category: try #require(FurnitureCategory.allCases.first),
            name: "x", widthCm: 1e300, depthCm: .nan, heightCm: -.infinity
        )
        let name = parametricKey(huge).diskFileName
        #expect(name.hasSuffix(".png"))
    }

    // MARK: Disk storage

    @Test func onlyOffscreenRendersAreStoredOnDisk() throws {
        #expect(parametricKey(try request()).isStoredOnDisk)
        let file = ThumbnailCacheKey(source: .file(path: "/a.jpg", stamp: 1), pixelSize: 64)
        #expect(!file.isStoredOnDisk)
    }

    @Test func pixelBucketsAreSortedAndPositive() {
        let buckets = ThumbnailCacheKey.pixelBuckets
        #expect(buckets == buckets.sorted())
        #expect(Set(buckets).count == buckets.count)
        #expect(buckets.allSatisfy { $0 > 0 })
    }
}

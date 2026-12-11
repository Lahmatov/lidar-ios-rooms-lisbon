import Foundation

/// 64-bit FNV-1a: a hash that is the same in every launch (unlike `Hasher`), for names of
/// files in on-disk caches. Not cryptographic.
public enum StableHash {
    public static func fnv1a64(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    /// 16 lower-case hex digits.
    public static func hex(_ text: String) -> String {
        let digits = String(fnv1a64(text), radix: 16)
        return String(repeating: "0", count: Swift.max(0, 16 - digits.count)) + digits
    }
}

/// What a thumbnail shows.
public enum ThumbnailSource: Hashable, Sendable {
    /// An image file (`thumbnail.jpg` of a scan or a catalog item). `stamp` is any number
    /// that changes when the file is replaced; take it from metadata already in memory
    /// (`ScanMeta.modifiedAt` in whole seconds) so building a key never touches the disk.
    case file(path: String, stamp: Int64)
    /// The procedural model of a catalog item, rendered off screen.
    case parametric(ParametricModelRequest)
}

/// Identifies one cached thumbnail: source, pixel size and model version. `Hashable` for
/// the in-memory LRU; `diskFileName` for the on-disk cache.
public struct ThumbnailCacheKey: Hashable, Sendable {
    /// Bump when procedural models, the thumbnail lighting or framing change, so cached
    /// renders are made again.
    public static let currentModelVersion = 1
    /// Pixel sizes are rounded up to these, so Dynamic Type steps share cache entries.
    public static let pixelBuckets = [64, 96, 128, 192, 256, 384, 512]

    public var source: ThumbnailSource
    /// Longest edge in pixels (already bucketed).
    public var pixelSize: Int
    public var modelVersion: Int

    public init(source: ThumbnailSource, pixelSize: Int, modelVersion: Int = ThumbnailCacheKey.currentModelVersion) {
        self.source = source
        self.pixelSize = Swift.max(1, pixelSize)
        self.modelVersion = modelVersion
    }

    /// A key for a view `points` wide on a screen with `displayScale`.
    public init(source: ThumbnailSource, points: Double, displayScale: Double) {
        self.init(source: source, pixelSize: Self.bucketedPixelSize(points: points, displayScale: displayScale))
    }

    /// The smallest bucket that covers `points * displayScale` (the largest bucket when
    /// none does; the smallest for non-finite or non-positive input).
    public static func bucketedPixelSize(points: Double, displayScale: Double) -> Int {
        let pixels = points * displayScale
        let smallest = pixelBuckets.first ?? 64
        guard pixels.isFinite, pixels > 0 else { return smallest }
        return pixelBuckets.first { Double($0) >= pixels } ?? pixelBuckets.last ?? smallest
    }

    /// Everything the key depends on as one line of text; the input of `diskFileName`.
    public var canonicalDescription: String {
        switch source {
        case .file(let path, let stamp):
            return "file|\(path)|\(stamp)|\(pixelSize)|v\(modelVersion)"
        case .parametric(let request):
            let width = Self.tenths(request.widthCm)
            let depth = Self.tenths(request.depthCm)
            let height = Self.tenths(request.heightCm)
            let color = request.color.hexString
            return "parametric|\(request.category.rawValue)|\(request.name)|\(width)x\(depth)x\(height)"
                + "|\(color)|\(request.front.rawValue)|\(pixelSize)|v\(modelVersion)"
        }
    }

    /// File name in the on-disk thumbnail cache, the same in every launch:
    /// 16 hex digits, the pixel size and `.png`. Contains no user text.
    public var diskFileName: String {
        "\(StableHash.hex(canonicalDescription))-\(pixelSize).png"
    }

    /// `true` for sources worth writing to the disk cache (off-screen renders; a file
    /// thumbnail is already a small file and is only downsampled in memory).
    public var isStoredOnDisk: Bool {
        if case .parametric = source { return true }
        return false
    }

    private static func tenths(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        // Clamped so absurd sizes cannot trap the conversion.
        return Int(Swift.min(Swift.max((value * 10).rounded(), -1e12), 1e12))
    }
}

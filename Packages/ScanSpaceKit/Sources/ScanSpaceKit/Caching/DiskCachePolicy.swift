import Foundation

/// One file of an on-disk cache, as listed by the cache's owner.
public struct DiskCacheEntry: Equatable, Sendable {
    public var name: String
    public var byteCount: Int
    public var modifiedAt: Date

    public init(name: String, byteCount: Int, modifiedAt: Date) {
        self.name = name
        self.byteCount = byteCount
        self.modifiedAt = modifiedAt
    }
}

/// Which files of an on-disk cache to delete so it stays within its limits. Pure: the
/// caller lists the directory and removes the files (off the main actor).
public struct DiskCachePolicy: Equatable, Sendable {
    public var maximumBytes: Int
    public var maximumCount: Int
    /// Files older than this are removed regardless of the limits; `nil` keeps them.
    public var maximumAge: TimeInterval?

    public init(maximumBytes: Int, maximumCount: Int, maximumAge: TimeInterval? = nil) {
        self.maximumBytes = Swift.max(0, maximumBytes)
        self.maximumCount = Swift.max(0, maximumCount)
        self.maximumAge = maximumAge
    }

    /// 20 MB, 600 files, 90 days: generous for 256-pixel thumbnails of a personal catalog.
    public static let thumbnails = DiskCachePolicy(
        maximumBytes: 20 * 1_024 * 1_024, maximumCount: 600, maximumAge: 90 * 24 * 3_600
    )

    /// Names to delete: everything too old, then the oldest files until both limits hold.
    /// Ties are broken by name, so the result is deterministic.
    public func namesToRemove(from entries: [DiskCacheEntry], now: Date) -> [String] {
        var removed: [String] = []
        var kept: [DiskCacheEntry] = []
        for entry in entries {
            if let maximumAge, now.timeIntervalSince(entry.modifiedAt) > maximumAge {
                removed.append(entry.name)
            } else {
                kept.append(entry)
            }
        }
        // Oldest first.
        kept.sort { lhs, rhs in
            if lhs.modifiedAt != rhs.modifiedAt { return lhs.modifiedAt < rhs.modifiedAt }
            return lhs.name < rhs.name
        }
        var totalBytes = kept.reduce(0) { $0 + Swift.max(0, $1.byteCount) }
        var remaining = kept.count
        for entry in kept {
            guard remaining > maximumCount || totalBytes > maximumBytes else { break }
            removed.append(entry.name)
            totalBytes -= Swift.max(0, entry.byteCount)
            remaining -= 1
        }
        return removed
    }
}

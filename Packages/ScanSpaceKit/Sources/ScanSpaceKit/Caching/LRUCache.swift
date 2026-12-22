import Foundation

/// A bounded least-recently-used cache as a plain value: no locks, no clock. The owner
/// (an actor or a `@MainActor` class) provides the isolation.
///
/// Bounded by entry count and, optionally, by total cost (bytes, triangles, pixels).
/// Reading with `value(forKey:)` makes an entry the most recently used; `peek` does not.
/// Eviction scans for the oldest entry (O(n)), which is fine for the few hundred entries
/// the app's caches hold.
public struct LRUCache<Key: Hashable, Value> {
    private struct Entry {
        var value: Value
        var cost: Int
        /// Larger is more recently used.
        var tick: UInt64
    }

    public let countLimit: Int
    /// `nil` means the cost is not limited.
    public let costLimit: Int?
    public private(set) var totalCost = 0
    private var entries: [Key: Entry] = [:]
    private var clock: UInt64 = 0

    /// - Parameters:
    ///   - countLimit: most entries kept (at least 1).
    ///   - costLimit: most total cost kept; `nil` for no limit.
    public init(countLimit: Int, costLimit: Int? = nil) {
        self.countLimit = Swift.max(1, countLimit)
        self.costLimit = costLimit.map { Swift.max(0, $0) }
    }

    public var count: Int { entries.count }
    public var isEmpty: Bool { entries.isEmpty }

    /// Keys from least to most recently used.
    public var keysByRecency: [Key] {
        entries.sorted { $0.value.tick < $1.value.tick }.map { $0.key }
    }

    /// The value, marked as most recently used.
    public mutating func value(forKey key: Key) -> Value? {
        guard var entry = entries[key] else { return nil }
        clock += 1
        entry.tick = clock
        entries[key] = entry
        return entry.value
    }

    /// The value without changing the order.
    public func peek(_ key: Key) -> Value? {
        entries[key]?.value
    }

    public func contains(_ key: Key) -> Bool {
        entries[key] != nil
    }

    /// Stores `value` as the most recently used entry and evicts the least recently used
    /// ones until both limits hold. A value whose own cost exceeds `costLimit` is not kept
    /// (an older entry under the same key is dropped, other entries stay).
    /// - Returns: the evicted keys, least recently used first; `[key]` for an oversized value.
    @discardableResult
    public mutating func insert(_ value: Value, forKey key: Key, cost: Int = 1) -> [Key] {
        let safeCost = Swift.max(0, cost)
        if let costLimit, safeCost > costLimit {
            removeValue(forKey: key)
            return [key]
        }
        if let existing = entries[key] {
            totalCost -= existing.cost
        }
        clock += 1
        entries[key] = Entry(value: value, cost: safeCost, tick: clock)
        totalCost += safeCost
        return evict(downToCount: countLimit)
    }

    @discardableResult
    public mutating func removeValue(forKey key: Key) -> Value? {
        guard let entry = entries.removeValue(forKey: key) else { return nil }
        totalCost -= entry.cost
        return entry.value
    }

    public mutating func removeAll() {
        entries.removeAll()
        totalCost = 0
    }

    /// Drops the least recently used entries until at most `count` remain (memory warnings).
    /// - Returns: the evicted keys, least recently used first.
    @discardableResult
    public mutating func trim(toCount count: Int) -> [Key] {
        evict(downToCount: Swift.max(0, count))
    }

    private mutating func evict(downToCount limit: Int) -> [Key] {
        var evicted: [Key] = []
        while entries.count > limit || isOverCost {
            guard let oldest = entries.min(by: { $0.value.tick < $1.value.tick })?.key else { break }
            removeValue(forKey: oldest)
            evicted.append(oldest)
        }
        return evicted
    }

    private var isOverCost: Bool {
        guard let costLimit else { return false }
        return totalCost > costLimit
    }
}

// Only values are stored; `@unchecked` because the private `Entry` is generic over `Value`.
extension LRUCache: @unchecked Sendable where Key: Sendable, Value: Sendable {}

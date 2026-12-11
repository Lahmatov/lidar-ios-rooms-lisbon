import Testing
@testable import ScanSpaceKit

@Suite("LRUCache")
struct LRUCacheTests {
    @Test func evictsTheLeastRecentlyInsertedAtTheCountLimit() {
        var cache = LRUCache<String, Int>(countLimit: 2)
        cache.insert(1, forKey: "a")
        cache.insert(2, forKey: "b")
        let evicted = cache.insert(3, forKey: "c")
        #expect(evicted == ["a"])
        #expect(cache.count == 2)
        #expect(cache.keysByRecency == ["b", "c"])
        #expect(!cache.contains("a"))
    }

    @Test func readingMakesAnEntryMostRecent() {
        var cache = LRUCache<String, Int>(countLimit: 2)
        cache.insert(1, forKey: "a")
        cache.insert(2, forKey: "b")
        let value = cache.value(forKey: "a")
        #expect(value == 1)
        #expect(cache.keysByRecency == ["b", "a"])
        let evicted = cache.insert(3, forKey: "c")
        #expect(evicted == ["b"])
    }

    @Test func peekDoesNotTouch() {
        var cache = LRUCache<String, Int>(countLimit: 2)
        cache.insert(1, forKey: "a")
        cache.insert(2, forKey: "b")
        #expect(cache.peek("a") == 1)
        #expect(cache.keysByRecency == ["a", "b"])
        let evicted = cache.insert(3, forKey: "c")
        #expect(evicted == ["a"])
    }

    @Test func missingKeysGiveNil() {
        var cache = LRUCache<String, Int>(countLimit: 2)
        let value = cache.value(forKey: "x")
        #expect(value == nil)
        #expect(cache.peek("x") == nil)
        #expect(cache.isEmpty)
    }

    @Test func replacingAKeyUpdatesValueCostAndRecency() {
        var cache = LRUCache<String, Int>(countLimit: 5, costLimit: 100)
        cache.insert(1, forKey: "a", cost: 40)
        cache.insert(2, forKey: "b", cost: 40)
        #expect(cache.totalCost == 80)
        let evicted = cache.insert(9, forKey: "a", cost: 10)
        #expect(evicted.isEmpty)
        #expect(cache.totalCost == 50)
        #expect(cache.count == 2)
        #expect(cache.peek("a") == 9)
        #expect(cache.keysByRecency == ["b", "a"])
    }

    @Test func costLimitEvictsOldestFirstUntilItFits() {
        var cache = LRUCache<String, Int>(countLimit: 10, costLimit: 10)
        cache.insert(1, forKey: "a", cost: 4)
        cache.insert(2, forKey: "b", cost: 4)
        let first = cache.insert(3, forKey: "c", cost: 4)
        #expect(first == ["a"])
        #expect(cache.totalCost == 8)
        let second = cache.insert(4, forKey: "d", cost: 6)
        #expect(second == ["b"])
        #expect(cache.totalCost == 10)
        #expect(cache.keysByRecency == ["c", "d"])
    }

    @Test func oversizedValueIsNotKeptAndOthersStay() {
        var cache = LRUCache<String, Int>(countLimit: 10, costLimit: 10)
        cache.insert(1, forKey: "a")
        cache.insert(2, forKey: "b")
        let evicted = cache.insert(3, forKey: "big", cost: 11)
        #expect(evicted == ["big"])
        #expect(!cache.contains("big"))
        #expect(cache.count == 2)
        #expect(cache.totalCost == 2)
    }

    @Test func oversizedReplacementDropsTheOldEntryOfThatKey() {
        var cache = LRUCache<String, Int>(countLimit: 10, costLimit: 10)
        cache.insert(1, forKey: "a")
        cache.insert(2, forKey: "b")
        cache.insert(3, forKey: "a", cost: 20)
        #expect(!cache.contains("a"))
        #expect(cache.contains("b"))
        #expect(cache.totalCost == 1)
    }

    @Test func removeValueReturnsItAndFreesItsCost() {
        var cache = LRUCache<String, Int>(countLimit: 5, costLimit: 100)
        cache.insert(7, forKey: "a", cost: 30)
        let removed = cache.removeValue(forKey: "a")
        let again = cache.removeValue(forKey: "a")
        #expect(removed == 7)
        #expect(again == nil)
        #expect(cache.totalCost == 0)
        #expect(cache.isEmpty)
    }

    @Test func trimDropsTheOldestEntries() {
        var cache = LRUCache<Int, Int>(countLimit: 10)
        for key in 1...5 { cache.insert(key * 10, forKey: key) }
        let evicted = cache.trim(toCount: 2)
        #expect(evicted == [1, 2, 3])
        #expect(cache.keysByRecency == [4, 5])
        let nothing = cache.trim(toCount: 5)
        #expect(nothing.isEmpty)
        let all = cache.trim(toCount: -3)
        #expect(all == [4, 5])
        #expect(cache.isEmpty)
        #expect(cache.totalCost == 0)
    }

    @Test func countLimitIsAtLeastOne() {
        var zero = LRUCache<String, Int>(countLimit: 0)
        zero.insert(1, forKey: "a")
        zero.insert(2, forKey: "b")
        #expect(zero.countLimit == 1)
        #expect(zero.keysByRecency == ["b"])
        let negative = LRUCache<String, Int>(countLimit: -9)
        #expect(negative.countLimit == 1)
    }

    @Test func negativeCostCountsAsZeroAndNegativeCostLimitAsZero() {
        var cache = LRUCache<String, Int>(countLimit: 5, costLimit: -4)
        #expect(cache.costLimit == 0)
        cache.insert(1, forKey: "a", cost: -7)
        #expect(cache.totalCost == 0)
        #expect(cache.contains("a"))
    }

    @Test func removeAllEmptiesTheCache() {
        var cache = LRUCache<String, Int>(countLimit: 5, costLimit: 100)
        cache.insert(1, forKey: "a", cost: 10)
        cache.removeAll()
        #expect(cache.isEmpty)
        #expect(cache.totalCost == 0)
        #expect(cache.keysByRecency.isEmpty)
    }

    @Test func copiesAreIndependent() {
        var original = LRUCache<String, Int>(countLimit: 3)
        original.insert(1, forKey: "a")
        var copy = original
        copy.insert(2, forKey: "b")
        #expect(original.count == 1)
        #expect(copy.count == 2)
    }

    @Test func holdsManyEntriesWithinItsLimit() {
        var cache = LRUCache<Int, Int>(countLimit: 500)
        for key in 0..<10_000 { cache.insert(key, forKey: key) }
        #expect(cache.count == 500)
        #expect(cache.contains(9_999))
        #expect(!cache.contains(9_499))
        #expect(cache.contains(9_500))
    }
}

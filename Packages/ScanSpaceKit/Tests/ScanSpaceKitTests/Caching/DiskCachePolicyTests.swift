import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("DiskCachePolicy")
struct DiskCachePolicyTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func entry(_ name: String, bytes: Int = 10, ageSeconds: TimeInterval = 0) -> DiskCacheEntry {
        DiskCacheEntry(name: name, byteCount: bytes, modifiedAt: now.addingTimeInterval(-ageSeconds))
    }

    @Test func removesNothingWithinLimits() {
        let policy = DiskCachePolicy(maximumBytes: 100, maximumCount: 3, maximumAge: 1_000)
        let entries = [entry("a", bytes: 30), entry("b", bytes: 30, ageSeconds: 100), entry("c", bytes: 40)]
        #expect(policy.namesToRemove(from: entries, now: now).isEmpty)
        #expect(policy.namesToRemove(from: [], now: now).isEmpty)
    }

    @Test func removesFilesOlderThanTheMaximumAge() {
        let policy = DiskCachePolicy(maximumBytes: 1_000, maximumCount: 10, maximumAge: 100)
        let entries = [entry("old", ageSeconds: 150), entry("edge", ageSeconds: 100), entry("new", ageSeconds: 50)]
        // Exactly the maximum age is still kept.
        #expect(policy.namesToRemove(from: entries, now: now) == ["old"])
    }

    @Test func nilAgeKeepsOldFiles() {
        let policy = DiskCachePolicy(maximumBytes: 1_000, maximumCount: 10, maximumAge: nil)
        #expect(policy.namesToRemove(from: [entry("ancient", ageSeconds: 1e9)], now: now).isEmpty)
    }

    @Test func removesTheOldestFilesOverTheCountLimit() {
        let policy = DiskCachePolicy(maximumBytes: 1_000, maximumCount: 2)
        let entries = [
            entry("newest", ageSeconds: 10), entry("oldest", ageSeconds: 40),
            entry("middle", ageSeconds: 20), entry("older", ageSeconds: 30),
        ]
        #expect(policy.namesToRemove(from: entries, now: now) == ["oldest", "older"])
    }

    @Test func removesTheOldestFilesOverTheByteLimit() {
        let policy = DiskCachePolicy(maximumBytes: 100, maximumCount: 10)
        let entries = [
            entry("a", bytes: 60, ageSeconds: 30), entry("b", bytes: 60, ageSeconds: 20),
            entry("c", bytes: 60, ageSeconds: 10),
        ]
        #expect(policy.namesToRemove(from: entries, now: now) == ["a", "b"])
    }

    @Test func exactlyAtTheLimitsKeepsEverything() {
        let policy = DiskCachePolicy(maximumBytes: 20, maximumCount: 2)
        let entries = [entry("a", bytes: 10, ageSeconds: 5), entry("b", bytes: 10)]
        #expect(policy.namesToRemove(from: entries, now: now).isEmpty)
    }

    @Test func tiesAreBrokenByNameSoTheResultIsDeterministic() {
        let policy = DiskCachePolicy(maximumBytes: 1_000, maximumCount: 1)
        let forward = [entry("b"), entry("a"), entry("c")]
        let reversed = Array(forward.reversed())
        #expect(policy.namesToRemove(from: forward, now: now) == ["a", "b"])
        #expect(policy.namesToRemove(from: reversed, now: now) == ["a", "b"])
    }

    @Test func expiredFilesComeFirstAndDoNotCountAgainstTheLimits() {
        let policy = DiskCachePolicy(maximumBytes: 100, maximumCount: 2, maximumAge: 100)
        let entries = [
            entry("expired", bytes: 500, ageSeconds: 500), entry("x", ageSeconds: 30),
            entry("y", ageSeconds: 20), entry("z", ageSeconds: 10),
        ]
        #expect(policy.namesToRemove(from: entries, now: now) == ["expired", "x"])
    }

    @Test func negativeByteCountsCountAsZero() {
        let policy = DiskCachePolicy(maximumBytes: 10, maximumCount: 10)
        let entries = [entry("a", bytes: -500, ageSeconds: 5), entry("b", bytes: 10)]
        #expect(policy.namesToRemove(from: entries, now: now).isEmpty)
    }

    @Test func limitsOfZeroRemoveEverything() {
        let policy = DiskCachePolicy(maximumBytes: -5, maximumCount: -1)
        #expect(policy.maximumBytes == 0)
        #expect(policy.maximumCount == 0)
        #expect(policy.namesToRemove(from: [entry("a"), entry("b", ageSeconds: 1)], now: now) == ["b", "a"])
    }

    @Test func thumbnailPolicyIsGenerousButBounded() {
        let policy = DiskCachePolicy.thumbnails
        #expect(policy.maximumBytes == 20 * 1_024 * 1_024)
        #expect(policy.maximumCount == 600)
        let ninetyDays: TimeInterval = 90 * 24 * 3_600
        #expect(policy.maximumAge == ninetyDays)
    }
}

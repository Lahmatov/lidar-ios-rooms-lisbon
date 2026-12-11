import Foundation
import Testing
@testable import ScanSpaceKit

/// Phase 7.1: a scan folder skipped because its `meta.json` was unreadable is listed again
/// once the file is repaired in place, without `invalidate()`. The kind's folder date is
/// forced back after every change, so only the remembered `meta.json` stamps can show it.
@Suite("CachingScanStore repaired meta.json")
struct PolishCachingScanStoreRepairTests {
    let temp: TemporaryDirectory
    let base: CacheCountingScanStore
    let monitor = PerformanceMonitor()
    let cache: CachingScanStore

    init() throws {
        temp = try TemporaryDirectory()
        base = CacheCountingScanStore(base: ScanStore(rootURL: temp.url, now: { TestDates.jan1 }))
        cache = CachingScanStore(base: base, performance: monitor)
        try base.prepareDirectories()
    }

    var objectsDirectory: URL { base.directoryURL(for: .object) }

    func metaURL(_ meta: ScanMeta) -> URL {
        base.folderURL(id: meta.id, kind: meta.kind).appending(path: ScanStore.metaFileName, directoryHint: .notDirectory)
    }

    func ageDirectory() throws {
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: objectsDirectory)
    }

    func age(_ url: URL) throws {
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: url)
    }

    /// A readable "Mug", and a scan "Broken" whose `meta.json` is garbage. Everything is aged.
    /// - Returns: the broken scan and the good content of its `meta.json`.
    func makeMugAndBrokenScan() throws -> (broken: ScanMeta, good: Data) {
        let mug = try base.create(kind: .object, name: "Mug")
        let broken = try base.create(kind: .object, name: "Broken")
        let good = try Data(contentsOf: metaURL(broken))
        try Data("{ not json".utf8).write(to: metaURL(broken))
        try age(metaURL(mug))
        try age(metaURL(broken))
        try ageDirectory()
        return (broken, good)
    }

    @Test func anUnreadableScanIsSkipped() throws {
        _ = try makeMugAndBrokenScan()

        let listed = try cache.list(.object)

        #expect(listed.map(\.name) == ["Mug"])
    }

    @Test func aRepairInPlaceIsListedOnTheNextCall() throws {
        let (broken, good) = try makeMugAndBrokenScan()
        #expect(try cache.list(.object).map(\.name) == ["Mug"])
        #expect(base.snapshot.list == 1)

        try good.write(to: metaURL(broken))
        try age(metaURL(broken))
        try ageDirectory()

        let listed = try cache.list(.object)
        #expect(Set(listed.map(\.name)) == ["Mug", "Broken"])
        #expect(base.snapshot.list == 2)
    }

    @Test func aRepairWithTheSameSizeAndANewerDateIsSeen() throws {
        let (broken, good) = try makeMugAndBrokenScan()
        // Garbage of exactly the size of the good file.
        let garbage = Data(repeating: UInt8(ascii: "x"), count: good.count)
        try garbage.write(to: metaURL(broken))
        try age(metaURL(broken))
        try ageDirectory()
        #expect(try cache.list(.object).map(\.name) == ["Mug"])

        try good.write(to: metaURL(broken))
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate.addingTimeInterval(60), of: metaURL(broken))
        try ageDirectory()

        #expect(Set(try cache.list(.object).map(\.name)) == ["Mug", "Broken"])
    }

    @Test func aMissingMetaThatAppearsLaterIsListed() throws {
        let (broken, good) = try makeMugAndBrokenScan()
        try FileManager.default.removeItem(at: metaURL(broken))
        try ageDirectory()
        #expect(try cache.list(.object).map(\.name) == ["Mug"])
        #expect(try cache.list(.object).map(\.name) == ["Mug"])
        #expect(base.snapshot.list == 1)

        try good.write(to: metaURL(broken))
        try age(metaURL(broken))
        try ageDirectory()

        #expect(Set(try cache.list(.object).map(\.name)) == ["Mug", "Broken"])
    }

    @Test func aStillUnreadableScanStaysACacheHit() throws {
        _ = try makeMugAndBrokenScan()

        _ = try cache.list(.object)
        _ = try cache.list(.object)
        let third = try cache.list(.object)

        #expect(third.map(\.name) == ["Mug"])
        #expect(base.snapshot.list == 1)
        #expect(PerfVMSupport.spanCount(.scanListLoad, in: monitor) == 1)
    }

    @Test func aDeletedSkippedFolderIsASafeMiss() throws {
        let (broken, _) = try makeMugAndBrokenScan()
        #expect(try cache.list(.object).map(\.name) == ["Mug"])

        try FileManager.default.removeItem(at: base.folderURL(id: broken.id, kind: .object))
        try ageDirectory()

        #expect(try cache.list(.object).map(\.name) == ["Mug"])
        #expect(base.snapshot.list == 2)
        // The new listing has nothing skipped any more, so the next call is a hit.
        #expect(try cache.list(.object).map(\.name) == ["Mug"])
        #expect(base.snapshot.list == 2)
    }

    @Test func invalidateStillForcesAReRead() throws {
        _ = try makeMugAndBrokenScan()
        _ = try cache.list(.object)

        cache.invalidate()
        _ = try cache.list(.object)

        #expect(base.snapshot.list == 2)
    }

    @Test func tooManySkippedFoldersAreNotCached() throws {
        _ = try makeMugAndBrokenScan()
        for _ in 0..<CachingScanStore.skippedFolderLimit {
            let folder = objectsDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try ageDirectory()

        _ = try cache.list(.object)
        _ = try cache.list(.object)

        // Broken plus the empty folders exceed the limit: every call reads the disk.
        #expect(base.snapshot.list == 2)
    }

    @Test func aFewSkippedFoldersWithoutMetaAreCached() throws {
        _ = try makeMugAndBrokenScan()
        for _ in 0..<3 {
            let folder = objectsDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try ageDirectory()

        _ = try cache.list(.object)
        _ = try cache.list(.object)

        #expect(base.snapshot.list == 1)
    }

    @Test func foldersThatAreNotScansAreIgnored() throws {
        let mug = try base.create(kind: .object, name: "Mug")
        try age(metaURL(mug))
        try FileManager.default.createDirectory(
            at: objectsDirectory.appending(path: "not-a-uuid", directoryHint: .isDirectory),
            withIntermediateDirectories: true
        )
        try ageDirectory()

        _ = try cache.list(.object)
        _ = try cache.list(.object)

        #expect(base.snapshot.list == 1)
    }
}

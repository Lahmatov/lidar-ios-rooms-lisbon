import Foundation
import Testing
@testable import ScanSpaceKit

/// `CachingScanStore` on a real folder. "Files app" changes are made with a second,
/// uncached `ScanStore` on the same root. Files are aged to `PerfVMSupport.oldDate`
/// before such a change, so the change always gets a newer modification date.
@Suite("CachingScanStore")
struct CachingScanStoreTests {
    let temp: TemporaryDirectory
    let base: CacheCountingScanStore
    let filesApp: ScanStore
    let monitor = PerformanceMonitor()
    let cache: CachingScanStore

    init() throws {
        temp = try TemporaryDirectory()
        let clock = SequenceClock([TestDates.jan1, TestDates.jan2, TestDates.jan3])
        base = CacheCountingScanStore(base: ScanStore(rootURL: temp.url, now: { clock.next() }))
        filesApp = ScanStore(rootURL: temp.url, now: { TestDates.jan3 })
        cache = CachingScanStore(base: base, performance: monitor)
        try base.prepareDirectories()
    }

    var objectsDirectory: URL { base.directoryURL(for: .object) }

    func metaURL(_ meta: ScanMeta) -> URL {
        base.folderURL(id: meta.id, kind: meta.kind).appending(path: ScanStore.metaFileName, directoryHint: .notDirectory)
    }

    /// Ages the Objects folder and the `meta.json` of `scans`.
    func cacheAge(_ scans: [ScanMeta]) throws {
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: objectsDirectory)
        for scan in scans {
            try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: metaURL(scan))
        }
    }

    /// Two object scans written behind the cache's back, aged.
    func cacheTwoScans() throws -> (mug: ScanMeta, chair: ScanMeta) {
        let mug = try base.create(kind: .object, name: "Mug")
        let chair = try base.create(kind: .object, name: "Chair")
        try cacheAge([mug, chair])
        return (mug, chair)
    }

    // MARK: Hits

    @Test func repeatedListIsServedFromTheCache() throws {
        _ = try cacheTwoScans()

        let first = try cache.list(.object)
        let second = try cache.list(.object)

        #expect(first.map(\.name) == ["Chair", "Mug"])
        #expect(second == first)
        #expect(base.snapshot.list == 1)
    }

    @Test func kindsAreCachedSeparately() throws {
        _ = try cacheTwoScans()
        _ = try base.create(kind: .room, name: "Flat")

        #expect(try cache.list(.object).count == 2)
        #expect(try cache.list(.room).map(\.name) == ["Flat"])
        #expect(try cache.list(.object).count == 2)
        #expect(base.snapshot.list == 2)
    }

    @Test func recordsAListingOnlyOnACacheMiss() throws {
        _ = try cacheTwoScans()

        _ = try cache.list(.object)
        _ = try cache.list(.object)

        #expect(PerfVMSupport.spanCount(.scanListLoad, in: monitor) == 1)
        #expect(PerfVMSupport.lastCount(.scanListLoad, in: monitor) == 2)
    }

    // MARK: Writes through the cache

    @Test func createInvalidates() throws {
        _ = try cacheTwoScans()
        _ = try cache.list(.object)

        let lamp = try cache.create(kind: .object, name: "Lamp")
        // The dates are put back: only the explicit drop can make the next list re-read.
        try cacheAge([lamp])

        #expect(try cache.list(.object).contains(lamp))
        #expect(base.snapshot.list == 2)
    }

    @Test func renameInvalidates() throws {
        let (mug, _) = try cacheTwoScans()
        _ = try cache.list(.object)

        _ = try cache.rename(id: mug.id, kind: .object, to: "Cup")
        try cacheAge([mug])

        #expect(try cache.list(.object).map(\.name).sorted() == ["Chair", "Cup"])
        #expect(base.snapshot.list == 2)
    }

    @Test func deleteInvalidates() throws {
        let (mug, _) = try cacheTwoScans()
        _ = try cache.list(.object)

        try cache.delete(id: mug.id, kind: .object)

        #expect(try cache.list(.object).map(\.name) == ["Chair"])
        #expect(base.snapshot.list == 2)
    }

    @Test func syncFileListInvalidates() throws {
        let (mug, _) = try cacheTwoScans()
        _ = try cache.list(.object)
        let folder = base.folderURL(id: mug.id, kind: .object)
        try Data("x".utf8).write(to: folder.appending(path: "model.usdz", directoryHint: .notDirectory))

        _ = try cache.syncFileList(id: mug.id, kind: .object, thumbnailFile: nil)
        try cacheAge([mug])

        #expect(try cache.list(.object).first { $0.id == mug.id }?.files == ["model.usdz"])
        #expect(base.snapshot.list == 2)
    }

    @Test func invalidateForcesAReRead() throws {
        _ = try cacheTwoScans()
        _ = try cache.list(.object)

        cache.invalidate()
        _ = try cache.list(.object)

        #expect(base.snapshot.list == 2)
    }

    @Test func invalidateListCacheIsInvalidate() throws {
        _ = try cacheTwoScans()
        _ = try cache.list(.object)
        let store: any ScanStoring = cache

        store.invalidateListCache()
        _ = try cache.list(.object)

        #expect(base.snapshot.list == 2)
    }

    /// A listing that was running while a write went through the cache predates the
    /// write: it is returned but must not be stored. The dates are put back before the
    /// listing ends, so only the generation check can keep it out of the cache.
    @Test func listingThatOverlapsAWriteIsNotStored() async throws {
        let (mug, _) = try cacheTwoScans()
        let cache = self.cache
        let base = self.base
        base.holdNextList()
        let running = Task { try await BlockingWork.run { try cache.list(.object) } }
        var polls = 0
        while base.listsHeld == 0, polls < 2_500 {
            polls += 1
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(base.listsHeld == 1)

        _ = try cache.rename(id: mug.id, kind: .object, to: "Cup")
        try cacheAge([mug])
        base.releaseList()
        let overlapping = try await running.value

        #expect(overlapping.map(\.name).sorted() == ["Chair", "Mug"])
        #expect(try cache.list(.object).map(\.name).sorted() == ["Chair", "Cup"])
        #expect(base.snapshot.list == 2)
    }

    // MARK: Changes made in the Files app

    @Test func scanAddedInTheFilesAppIsListed() throws {
        _ = try cacheTwoScans()
        _ = try cache.list(.object)

        let lamp = try filesApp.create(kind: .object, name: "Lamp")

        #expect(try cache.list(.object).contains(lamp))
        #expect(base.snapshot.list == 2)
    }

    @Test func scanDeletedInTheFilesAppDisappears() throws {
        let (mug, _) = try cacheTwoScans()
        _ = try cache.list(.object)

        try FileManager.default.removeItem(at: base.folderURL(id: mug.id, kind: .object))

        #expect(try cache.list(.object).map(\.name) == ["Chair"])
    }

    /// Editing `meta.json` inside a scan folder does not change the Objects folder's date;
    /// the entry's own `meta.json` date catches it.
    @Test func metaEditedInTheFilesAppIsReRead() throws {
        let (mug, _) = try cacheTwoScans()
        _ = try cache.list(.object)

        _ = try filesApp.rename(id: mug.id, kind: .object, to: "Cup")
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: objectsDirectory)

        #expect(try cache.list(.object).map(\.name).sorted() == ["Chair", "Cup"])
        #expect(base.snapshot.list == 2)
    }

    // MARK: meta(id:kind:)

    @Test func metaIsServedFromTheCacheWhileValid() throws {
        let (mug, _) = try cacheTwoScans()
        _ = try cache.list(.object)

        #expect(try cache.meta(id: mug.id, kind: .object) == mug)
        #expect(base.snapshot.meta == 0)
    }

    @Test func metaEditedInTheFilesAppAsksTheBaseStore() throws {
        let (mug, _) = try cacheTwoScans()
        _ = try cache.list(.object)

        _ = try filesApp.rename(id: mug.id, kind: .object, to: "Cup")

        #expect(try cache.meta(id: mug.id, kind: .object).name == "Cup")
        #expect(base.snapshot.meta == 1)
    }

    @Test func metaOfAnUnlistedScanAsksTheBaseStore() throws {
        let (mug, _) = try cacheTwoScans()

        #expect(try cache.meta(id: mug.id, kind: .object) == mug)
        #expect(base.snapshot.meta == 1)
    }

    @Test func metaOfAMissingScanThrowsNotFound() throws {
        _ = try cache.list(.object)
        let id = UUID()

        #expect(throws: ScanStoreError.scanNotFound(id)) {
            try cache.meta(id: id, kind: .object)
        }
    }

    // MARK: Failures and edge cases

    @Test func failedListIsNotCached() throws {
        _ = try cacheTwoScans()
        base.failLists(with: .fileSystem("disk"))
        #expect(throws: ScanStoreError.fileSystem("disk")) {
            try cache.list(.object)
        }

        base.failLists(with: nil)
        #expect(try cache.list(.object).count == 2)
        #expect(try cache.list(.object).count == 2)
        #expect(base.snapshot.list == 2)
    }

    @Test func missingDirectoryIsNeverCached() throws {
        let empty = try TemporaryDirectory()
        let counting = CacheCountingScanStore(base: ScanStore(rootURL: empty.url))
        let uncached = CachingScanStore(base: counting, performance: NoopPerformanceRecorder())

        #expect(try uncached.list(.object).isEmpty)
        #expect(try uncached.list(.object).isEmpty)
        #expect(counting.snapshot.list == 2)
    }

    @Test func forwardsPathsOfTheBaseStore() {
        let id = UUID()
        #expect(cache.folderURL(id: id, kind: .room) == base.folderURL(id: id, kind: .room))
        #expect(cache.directoryURL(for: .room) == base.directoryURL(for: .room))
    }

    @Test func defaultDirectoryURLIsTheParentOfAScanFolder() {
        let fake = FakeScanStore()
        #expect(fake.directoryURL(for: .object).lastPathComponent == ScanKind.object.directoryName)
        #expect(fake.directoryURL(for: .room).lastPathComponent == ScanKind.room.directoryName)
    }

    @Test func concurrentListsAgree() async throws {
        _ = try cacheTwoScans()
        let cache = self.cache
        let results = try await withThrowingTaskGroup(of: [ScanMeta].self) { group in
            for _ in 0..<8 {
                group.addTask { try await BlockingWork.run { try cache.list(.object) } }
            }
            var collected: [[ScanMeta]] = []
            for try await listed in group { collected.append(listed) }
            return collected
        }

        #expect(results.count == 8)
        #expect(Set(results.map { $0.map(\.name) }) == [["Chair", "Mug"]])
    }
}

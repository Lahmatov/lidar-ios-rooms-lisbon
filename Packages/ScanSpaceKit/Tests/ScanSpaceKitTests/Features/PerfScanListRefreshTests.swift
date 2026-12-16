import Foundation
import Testing
@testable import ScanSpaceKit

/// `ScanListViewModel.refresh()` and `remove(_:)` (Phase 7): off the main actor, newest
/// result wins, unchanged lists are not reassigned.
@MainActor
@Suite("ScanListViewModel refresh and remove")
struct PerfScanListRefreshTests {
    let mug = ScanMeta.fixture("Mug", createdAt: TestDates.jan1)
    let chair = ScanMeta.fixture("Chair", createdAt: TestDates.jan2)
    let monitor = PerformanceMonitor()

    func makeViewModel(store: any ScanStoring) -> ScanListViewModel {
        ScanListViewModel(kind: .object, store: store, now: { TestDates.jan3 }, performance: monitor)
    }

    // MARK: refresh()

    @Test func refreshListsOffTheMainThreadAndMarksLoaded() async {
        let gated = PerfGatedScanStore(fake: FakeScanStore(scans: [mug, chair]))
        let vm = makeViewModel(store: gated)

        await vm.refresh()

        #expect(vm.scans.map(\.name) == ["Chair", "Mug"])
        #expect(vm.hasLoaded)
        #expect(gated.listedOnMainThread == [false])
    }

    @Test func refreshFailureShowsErrorAndStillMarksLoaded() async {
        let store = FakeScanStore()
        store.update { $0.listError = .fileSystem("disk full") }
        let vm = makeViewModel(store: store)

        await vm.refresh()

        #expect(vm.errorMessage == "File system error: disk full")
        #expect(vm.hasLoaded)
        #expect(vm.isEmpty)
    }

    @Test func unchangedListIsNotReassigned() async {
        let vm = makeViewModel(store: FakeScanStore(scans: [mug, chair]))
        await vm.refresh()
        let probe = PerfVMObservationProbe()
        probe.track { _ = vm.scans; _ = vm.hasLoaded }

        await vm.refresh()

        #expect(!probe.didChange)
        #expect(vm.scans.count == 2)
    }

    @Test func changedListIsReplaced() async {
        let store = FakeScanStore(scans: [mug])
        let vm = makeViewModel(store: store)
        await vm.refresh()
        let chair = self.chair
        store.update { $0.scans.append(chair) }

        await vm.refresh()

        #expect(vm.scans.map(\.name) == ["Chair", "Mug"])
    }

    @Test func staleRefreshIsDropped() async {
        let fake = FakeScanStore(scans: [mug])
        let gated = PerfGatedScanStore(fake: fake)
        let vm = makeViewModel(store: gated)
        gated.closeGate()
        let older = Task { await vm.refresh() }
        let started = await PerfVMSupport.waitUntil { gated.listsStarted == 1 }
        #expect(started)

        let chair = self.chair
        fake.update { $0.scans.append(chair) }
        gated.openGate()
        await vm.refresh()
        gated.release()
        await older.value

        #expect(vm.scans.map(\.name) == ["Chair", "Mug"], "the older listing (Mug only) must not win")
    }

    // MARK: Forced refresh

    @Test func forcedRefreshAsksTheStoreToForgetItsListing() async {
        let store = FakeScanStore(scans: [mug])
        let vm = makeViewModel(store: store)

        await vm.refresh()
        #expect(store.snapshot.invalidateListCacheCalls == 0)
        await vm.refresh(force: true)

        #expect(store.snapshot.invalidateListCacheCalls == 1)
        #expect(vm.scans == [mug])
    }

    /// A scan whose `meta.json` was unreadable when listed and is repaired in place is
    /// found by the next plain refresh (Phase 7.1: the cache remembers skipped folders).
    /// The refresh before the repair is a cache hit, so the find is the cache's doing.
    @Test func refreshFindsAScanRepairedInPlace() async throws {
        let temp = try TemporaryDirectory()
        let base = ScanStore(rootURL: temp.url)
        let store = CachingScanStore(base: base, performance: monitor)
        try store.prepareDirectories()
        let mug = try base.create(kind: .object, name: "Mug")
        let objects = base.directoryURL(for: .object)
        let metaURL = base.folderURL(id: mug.id, kind: .object)
            .appending(path: ScanStore.metaFileName, directoryHint: .notDirectory)
        let intact = try Data(contentsOf: metaURL)
        try Data("damaged".utf8).write(to: metaURL)
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: metaURL)
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: objects)
        let vm = makeViewModel(store: store)
        await vm.refresh()
        #expect(vm.scans.isEmpty)
        // The listing was kept: a second refresh is a cache hit and lists nothing anew.
        let listingsBeforeRepair = PerfVMSupport.spanCount(.scanListLoad, in: monitor)
        await vm.refresh()
        let listingsAfterHit = PerfVMSupport.spanCount(.scanListLoad, in: monitor)
        #expect(listingsAfterHit == listingsBeforeRepair)

        try intact.write(to: metaURL)
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: objects)
        await vm.refresh()

        #expect(vm.scans.map(\.name) == ["Mug"])
        let listingsAfterRepair = PerfVMSupport.spanCount(.scanListLoad, in: monitor)
        #expect(listingsAfterRepair == listingsBeforeRepair + 1)
    }

    // MARK: Changes during a refresh

    /// A local change during the very first refresh drops that listing; the folder is
    /// listed again, so the screen still leaves its loading state with the whole list.
    @Test func changeDuringTheFirstRefreshStillLoadsTheWholeList() async {
        let fake = FakeScanStore(scans: [mug])
        let gated = PerfGatedScanStore(fake: fake)
        let vm = makeViewModel(store: gated)
        gated.closeGate()
        let first = Task { await vm.refresh() }
        let started = await PerfVMSupport.waitUntil { gated.listsStarted == 1 }
        #expect(started)

        vm.addSampleScan()
        gated.release()
        await first.value

        #expect(vm.hasLoaded)
        #expect(vm.scans.count == 2)
        #expect(vm.scans.contains(mug))
        #expect(gated.listsStarted == 2)
    }

    // MARK: remove(_:)

    @Test func removeDeletesOffTheMainActorAndRecordsIt() async {
        let store = FakeScanStore(scans: [mug, chair])
        let vm = makeViewModel(store: store)
        await vm.refresh()

        await vm.remove(mug)

        #expect(vm.scans.map(\.name) == ["Chair"])
        #expect(store.snapshot.deleteCalls == [mug.id])
        #expect(PerfVMSupport.spanCount(.scanDelete, in: monitor) == 1)
    }

    @Test func removeOfAScanThatIsAlreadyGoneCountsAsDeleted() async {
        let store = FakeScanStore(scans: [mug])
        let vm = makeViewModel(store: store)
        await vm.refresh()
        store.update { $0.deleteError = .scanNotFound(UUID()) }

        await vm.remove(mug)

        #expect(vm.scans.isEmpty)
        #expect(vm.errorMessage == nil)
    }

    @Test func removeFailureKeepsTheRowAndShowsTheError() async {
        let store = FakeScanStore(scans: [mug])
        let vm = makeViewModel(store: store)
        await vm.refresh()
        store.update { $0.deleteError = .fileSystem("busy") }

        await vm.remove(mug)

        #expect(vm.scans == [mug])
        #expect(vm.errorMessage == "File system error: busy")
    }

    /// A listing that started before the delete must not bring the deleted row back.
    @Test func refreshRunningDuringRemoveDoesNotResurrectTheRow() async {
        let fake = FakeScanStore(scans: [mug, chair])
        let gated = PerfGatedScanStore(fake: fake)
        let vm = makeViewModel(store: gated)
        await vm.refresh()
        gated.closeGate()
        let refresh = Task { await vm.refresh() }
        let started = await PerfVMSupport.waitUntil { gated.listsStarted == 2 }
        #expect(started)

        await vm.remove(mug)
        gated.release()
        await refresh.value

        #expect(vm.scans.map(\.name) == ["Chair"])
    }

    // MARK: Rename next to refresh

    @Test func renameAfterRefreshUpdatesTheRow() async {
        let store = FakeScanStore(scans: [mug, chair])
        let vm = makeViewModel(store: store)
        await vm.refresh()

        vm.beginRename(mug)
        vm.renameDraft = "Cup"
        vm.commitRename()
        await vm.refresh()

        #expect(vm.scans.map(\.name) == ["Chair", "Cup"])
        #expect(store.snapshot.scans.first { $0.id == mug.id }?.name == "Cup")
    }

    @Test func refreshRunningDuringRenameDoesNotRestoreTheOldName() async {
        let fake = FakeScanStore(scans: [mug])
        let gated = PerfGatedScanStore(fake: fake)
        let vm = makeViewModel(store: gated)
        await vm.refresh()
        gated.closeGate()
        let refresh = Task { await vm.refresh() }
        let started = await PerfVMSupport.waitUntil { gated.listsStarted == 2 }
        #expect(started)

        vm.beginRename(mug)
        vm.renameDraft = "Cup"
        vm.commitRename()
        gated.release()
        await refresh.value

        #expect(vm.scans.map(\.name) == ["Cup"])
    }

    @Test func refreshThroughACachingStoreSeesARenameAtOnce() async throws {
        let temp = try TemporaryDirectory()
        let store = CachingScanStore(base: ScanStore(rootURL: temp.url), performance: monitor)
        try store.prepareDirectories()
        let created = try store.create(kind: .object, name: "Mug")
        let vm = makeViewModel(store: store)
        await vm.refresh()

        vm.beginRename(created)
        vm.renameDraft = "Cup"
        vm.commitRename()
        await vm.refresh()

        #expect(vm.scans.map(\.name) == ["Cup"])
        #expect(PerfVMSupport.spanCount(.scanListLoad, in: monitor) == 2)
    }
}

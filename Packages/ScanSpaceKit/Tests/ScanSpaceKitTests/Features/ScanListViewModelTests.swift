import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("ScanListViewModel")
struct ScanListViewModelTests {
    let mug = ScanMeta.fixture("Mug", createdAt: TestDates.jan1)
    let chair = ScanMeta.fixture("Chair", createdAt: TestDates.jan2)
    let kitchen = ScanMeta.fixture("Kitchen", kind: .room, createdAt: TestDates.jan3)

    func makeViewModel(kind: ScanKind = .object, store: FakeScanStore) -> ScanListViewModel {
        ScanListViewModel(kind: kind, store: store, now: { TestDates.jan3 })
    }

    // MARK: Loading

    @Test func isNotEmptyBeforeFirstLoad() {
        let vm = makeViewModel(store: FakeScanStore())
        #expect(!vm.hasLoaded)
        #expect(!vm.isEmpty, "Empty state must not flash before loading")
    }

    @Test func loadShowsOnlyScansOfItsKindNewestFirst() {
        let vm = makeViewModel(store: FakeScanStore(scans: [mug, chair, kitchen]))
        vm.load()
        #expect(vm.scans.map(\.name) == ["Chair", "Mug"])
        #expect(vm.hasLoaded)
        #expect(!vm.isEmpty)
    }

    @Test func emptyStateAfterLoadingNothing() {
        let vm = makeViewModel(store: FakeScanStore(scans: [kitchen]))
        vm.load()
        #expect(vm.isEmpty)
    }

    @Test func loadFailureShowsErrorAndDismisses() {
        let store = FakeScanStore()
        store.update { $0.listError = .fileSystem("disk full") }
        let vm = makeViewModel(store: store)
        vm.load()
        #expect(vm.errorMessage == "File system error: disk full")
        vm.dismissError()
        #expect(vm.errorMessage == nil)
    }

    // MARK: Rename

    @Test func renameFlowUpdatesListInPlace() {
        let store = FakeScanStore(scans: [mug, chair])
        let vm = makeViewModel(store: store)
        vm.load()

        vm.beginRename(mug)
        #expect(vm.renameTarget == mug)
        #expect(vm.renameDraft == "Mug")

        vm.renameDraft = " Espresso cup "
        #expect(vm.canCommitRename)
        vm.commitRename()

        #expect(vm.scans.map(\.name) == ["Chair", "Espresso cup"])
        #expect(vm.renameTarget == nil)
        #expect(vm.renameDraft.isEmpty)
        #expect(store.snapshot.scans.first { $0.id == mug.id }?.name == "Espresso cup")
    }

    @Test func blankRenameCannotBeCommitted() {
        let vm = makeViewModel(store: FakeScanStore(scans: [mug]))
        vm.load()
        vm.beginRename(mug)
        vm.renameDraft = "   "
        #expect(!vm.canCommitRename)
    }

    @Test func cancelRenameLeavesNameUntouched() {
        let store = FakeScanStore(scans: [mug])
        let vm = makeViewModel(store: store)
        vm.load()
        vm.beginRename(mug)
        vm.renameDraft = "Other"
        vm.cancelRename()
        #expect(vm.renameTarget == nil)
        #expect(vm.scans.first?.name == "Mug")
    }

    @Test func commitWithoutTargetDoesNothing() {
        let store = FakeScanStore(scans: [mug])
        let vm = makeViewModel(store: store)
        vm.load()
        vm.renameDraft = "Other"
        vm.commitRename()
        #expect(vm.scans.first?.name == "Mug")
        #expect(vm.errorMessage == nil)
    }

    @Test func renameOfScanDeletedElsewhereShowsErrorAndResyncs() {
        let store = FakeScanStore(scans: [mug, chair])
        let vm = makeViewModel(store: store)
        vm.load()
        store.update { $0.scans.removeAll { $0.id == mug.id } }

        vm.beginRename(mug)
        vm.renameDraft = "New"
        vm.commitRename()

        #expect(vm.errorMessage == ScanStoreError.scanNotFound(mug.id).errorDescription)
        #expect(vm.scans.map(\.name) == ["Chair"])
    }

    // MARK: Delete

    @Test func deleteRemovesScan() {
        let store = FakeScanStore(scans: [mug, chair])
        let vm = makeViewModel(store: store)
        vm.load()
        vm.delete(mug)
        #expect(vm.scans.map(\.name) == ["Chair"])
        #expect(store.snapshot.deleteCalls == [mug.id])
    }

    @Test func deleteOfAlreadyMissingScanIsTreatedAsSuccess() {
        let store = FakeScanStore(scans: [mug])
        store.update { $0.deleteError = .scanNotFound(mug.id) }
        let vm = makeViewModel(store: store)
        vm.load()
        vm.delete(mug)
        #expect(vm.scans.isEmpty)
        #expect(vm.errorMessage == nil)
    }

    @Test func deleteFailureKeepsScanAndShowsError() {
        let store = FakeScanStore(scans: [mug])
        store.update { $0.deleteError = .fileSystem("locked") }
        let vm = makeViewModel(store: store)
        vm.load()
        vm.delete(mug)
        #expect(vm.scans == [mug])
        #expect(vm.errorMessage == "File system error: locked")
    }

    @Test func deleteAtOffsetsIgnoresOutOfRangeIndices() {
        let store = FakeScanStore(scans: [mug, chair])
        let vm = makeViewModel(store: store)
        vm.load() // [Chair, Mug]
        vm.delete(atOffsets: IndexSet([1, 5]))
        #expect(vm.scans.map(\.name) == ["Chair"])
        #expect(store.snapshot.deleteCalls == [mug.id])
    }

    // MARK: Sample scans

    @Test func addSampleScanInsertsAtTop() {
        let store = FakeScanStore(scans: [mug])
        let vm = makeViewModel(store: store)
        vm.load()
        vm.addSampleScan()
        #expect(vm.scans.count == 2)
        #expect(vm.scans.first?.name.hasPrefix("Sample object") == true)
        #expect(store.snapshot.scans.count == 2)
    }

    @Test func addSampleScanFailureShowsError() {
        let store = FakeScanStore()
        store.update { $0.createError = .fileSystem("read-only") }
        let vm = makeViewModel(store: store)
        vm.load()
        vm.addSampleScan()
        #expect(vm.scans.isEmpty)
        #expect(vm.errorMessage == "File system error: read-only")
    }

    // MARK: URLs

    @Test func thumbnailURLPointsIntoScanFolder() {
        var scan = mug
        scan.thumbnailFile = "thumbnail.png"
        let vm = makeViewModel(store: FakeScanStore(scans: [scan]))
        #expect(vm.thumbnailURL(for: scan)?.lastPathComponent == "thumbnail.png")
        #expect(vm.thumbnailURL(for: scan)?.deletingLastPathComponent().lastPathComponent == mug.id.uuidString)
        #expect(vm.thumbnailURL(for: mug) == nil)
    }

    @Test(arguments: ["../../Rooms/x/thumbnail.png", "/etc/passwd", "..", ""])
    func thumbnailURLIgnoresUnsafePathsFromEditedMeta(_ file: String) {
        var scan = mug
        scan.thumbnailFile = file
        let vm = makeViewModel(store: FakeScanStore(scans: [scan]))
        #expect(vm.thumbnailURL(for: scan) == nil)
    }
}

/// End-to-end: view model on top of the real file-system store.
@MainActor
@Suite("ScanListViewModel + ScanStore integration")
struct ScanListIntegrationTests {
    let temp: TemporaryDirectory

    init() throws {
        temp = try TemporaryDirectory()
    }

    @Test func createRenameDeleteRoundTripOnDisk() throws {
        let store = ScanStore(rootURL: temp.url)
        let vm = ScanListViewModel(kind: .room, store: store)
        vm.load()
        #expect(vm.isEmpty)

        vm.addSampleScan()
        let created = try #require(vm.scans.first)
        vm.beginRename(created)
        vm.renameDraft = "Bedroom"
        vm.commitRename()

        let reloaded = ScanListViewModel(kind: .room, store: store)
        reloaded.load()
        #expect(reloaded.scans.map(\.name) == ["Bedroom"])

        reloaded.delete(created)
        #expect(try store.list(.room).isEmpty)
        #expect(vm.errorMessage == nil && reloaded.errorMessage == nil)
    }
}

@MainActor
@Suite("CaptureCapabilities")
struct CaptureCapabilitiesTests {
    @Test func mapsKindToFlag() {
        let caps = StaticCaptureCapabilities(supportsObjectCapture: true, supportsRoomCapture: false)
        #expect(caps.isSupported(.object))
        #expect(!caps.isSupported(.room))
    }

    @Test(arguments: ScanKind.allCases)
    func unsupportedMessageMentionsLiDARAndSimulator(kind: ScanKind) {
        let body = UnsupportedCaptureMessage.body(for: kind)
        #expect(body.contains("LiDAR"))
        #expect(body.contains("Simulator"))
        #expect(!UnsupportedCaptureMessage.title(for: kind).isEmpty)
    }
}

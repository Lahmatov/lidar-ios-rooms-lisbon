import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("ScanListViewModel sample apartment")
struct RoomSampleApartmentTests {
    let store = FakeScanStore()
    let floorPlans = RoomFakeFloorPlanStore()

    func makeViewModel(kind: ScanKind = .room) -> ScanListViewModel {
        ScanListViewModel(kind: kind, store: store, now: { TestDates.jan3 })
    }

    @Test func createsScanSavesPlanAndInsertsAtTop() async {
        let existing = ScanMeta.fixture("Old", kind: .room, createdAt: TestDates.jan1)
        store.update { $0.scans = [existing]; $0.filesOnDisk = [RoomScanLayout.floorPlanFileName] }
        let vm = makeViewModel()
        vm.load()

        let meta = await vm.addSampleApartment(floorPlanStore: floorPlans, loadSample: { .roomTestStudio() })

        #expect(meta?.name == SampleFloorPlan.scanName)
        #expect(meta?.kind == .room)
        // Only `syncFileList` fills `files` in the fake, so this is the synced meta.
        #expect(meta?.files == [RoomScanLayout.floorPlanFileName])
        #expect(store.snapshot.createCalls == [SampleFloorPlan.scanName])
        let folder = store.folderURL(id: meta?.id ?? UUID(), kind: .room)
        #expect(floorPlans.snapshot.saveCalls == [folder])
        #expect(floorPlans.snapshot.plans[folder] == .roomTestStudio())
        #expect(store.snapshot.syncCalls == [FakeScanStore.SyncCall(id: meta?.id ?? UUID(), thumbnailFile: nil)])
        #expect(vm.scans.map(\.name) == [SampleFloorPlan.scanName, "Old"])
        #expect(vm.scans.first == meta)
        #expect(vm.errorMessage == nil)
    }

    @Test func onDiskTheScanListsItsFloorPlanFile() async throws {
        let temp = try TemporaryDirectory()
        let diskStore = ScanStore(rootURL: temp.url)
        let planStore = FloorPlanFileStore()
        let vm = ScanListViewModel(kind: .room, store: diskStore)

        let created = await vm.addSampleApartment(floorPlanStore: planStore, loadSample: { FloorPlan.roomTestStudio() })

        let meta = try #require(created)
        #expect(meta.files == [RoomScanLayout.floorPlanFileName])
        #expect(meta.thumbnailFile == nil)
        let stored = try diskStore.meta(id: meta.id, kind: .room)
        #expect(stored.files == [RoomScanLayout.floorPlanFileName])
        let plan = try planStore.loadFloorPlan(inScanFolder: diskStore.folderURL(id: meta.id, kind: .room))
        #expect(plan == FloorPlan.roomTestStudio())
        #expect(vm.errorMessage == nil)
    }

    @Test func sampleLoadFailureCreatesNothing() async {
        let vm = makeViewModel()
        let meta = await vm.addSampleApartment(
            floorPlanStore: floorPlans,
            loadSample: { throw FloorPlanError.sampleUnavailable }
        )

        #expect(meta == nil)
        #expect(store.snapshot.createCalls.isEmpty)
        #expect(floorPlans.snapshot.saveCalls.isEmpty)
        #expect(vm.errorMessage == FloorPlanError.sampleUnavailable.errorDescription)
        #expect(vm.scans.isEmpty)
    }

    @Test func createFailureShowsErrorAndSavesNothing() async {
        store.update { $0.createError = .fileSystem("disk full") }
        let vm = makeViewModel()
        let meta = await vm.addSampleApartment(floorPlanStore: floorPlans, loadSample: { .roomTestStudio() })

        #expect(meta == nil)
        #expect(floorPlans.snapshot.saveCalls.isEmpty)
        #expect(store.snapshot.deleteCalls.isEmpty)
        #expect(vm.errorMessage == ScanStoreError.fileSystem("disk full").errorDescription)
    }

    @Test func saveFailureDeletesScanAndLeavesListUnchanged() async {
        floorPlans.update { $0.saveError = .writeFailed("no space") }
        let vm = makeViewModel()
        let meta = await vm.addSampleApartment(floorPlanStore: floorPlans, loadSample: { .roomTestStudio() })

        #expect(meta == nil)
        #expect(store.snapshot.createCalls.count == 1)
        #expect(store.snapshot.deleteCalls.count == 1)
        #expect(store.snapshot.scans.isEmpty)
        #expect(store.snapshot.syncCalls.isEmpty)
        #expect(vm.scans.isEmpty)
        #expect(vm.errorMessage == FloorPlanError.writeFailed("no space").errorDescription)
    }

    @Test func syncFailureDeletesScanAndLeavesListUnchanged() async {
        store.update { $0.syncError = .fileSystem("sync failed") }
        let vm = makeViewModel()
        let meta = await vm.addSampleApartment(floorPlanStore: floorPlans, loadSample: { .roomTestStudio() })

        #expect(meta == nil)
        #expect(store.snapshot.deleteCalls.count == 1)
        #expect(store.snapshot.scans.isEmpty)
        #expect(vm.scans.isEmpty)
        #expect(vm.errorMessage == ScanStoreError.fileSystem("sync failed").errorDescription)
    }

    @Test func objectKindReturnsNilAndCreatesNothing() async {
        let vm = makeViewModel(kind: .object)
        let meta = await vm.addSampleApartment(floorPlanStore: floorPlans, loadSample: { .roomTestStudio() })

        #expect(meta == nil)
        #expect(store.snapshot.createCalls.isEmpty)
        #expect(floorPlans.snapshot.saveCalls.isEmpty)
        #expect(vm.errorMessage == nil)
    }
}

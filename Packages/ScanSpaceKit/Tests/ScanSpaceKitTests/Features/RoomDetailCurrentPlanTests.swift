import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("RoomDetailViewModel current plan")
struct RoomDetailCurrentPlanTests {
    let scan = ScanMeta.fixture("Flat", kind: .room)
    let store = FakeScanStore()
    let floorPlans = RoomFakeFloorPlanStore()
    let edits = InMemoryPlanEditStore()

    var folder: URL { store.folderURL(id: scan.id, kind: .room) }

    var scanned: FloorPlan { .roomTestStudio() }
    var edited: FloorPlan { RoomDetailViewModelTests.twoRoomPlan() }

    var document: PlanEditDocument {
        PlanEditDocument(plan: edited, scanFingerprint: PlanFingerprint.make(of: scanned))
    }

    func makeViewModel(floorPlans: (any FloorPlanStoring)? = nil) -> RoomDetailViewModel {
        RoomDetailViewModel(
            scan: scan,
            store: store,
            floorPlanStore: floorPlans ?? self.floorPlans,
            planEditStore: edits,
            settingsStore: InMemorySettingsStore(),
            locale: RoomDetailViewModelTests.posix,
            fileExists: { _ in false }
        )
    }

    func loaded() async -> RoomDetailViewModel {
        floorPlans.update { $0.plans[folder] = .roomTestStudio() }
        let vm = makeViewModel()
        await vm.load()
        return vm
    }

    @Test func aRoomWithoutAnEditOpensAsBefore() async {
        let vm = await loaded()

        #expect(vm.state == .loaded(scanned))
        #expect(vm.planEditNotice == nil)
        #expect(!vm.isPlanChangedFromScan)
        #expect(vm.scannedPlan == scanned)
        #expect(edits.saveCount == 0)
    }

    @Test func anEditedRoomShowsTheEditedPlanAndItsSummaries() async {
        edits.setDocument(document, inScanFolder: folder)

        let vm = await loaded()

        #expect(vm.state == .loaded(edited))
        #expect(vm.roomSummaries.map(\.areaText) == ["12.0 m²", "9.0 m²"])
        #expect(vm.totalAreaText == "21.0 m²")
        #expect(vm.isPlanChangedFromScan)
        #expect(vm.scannedPlan == scanned)
    }

    @Test func aDamagedEditShowsTheScanWithANotice() async {
        edits.setUnreadable(.unreadable("Damaged."), inScanFolder: folder)

        let vm = await loaded()

        #expect(vm.state == .loaded(scanned))
        #expect(vm.planEditNotice == .editUnreadable("Damaged."))
        #expect(!vm.isPlanChangedFromScan)
    }

    @Test func aCommittedEditIsShownWithoutReadingFiles() async {
        let vm = await loaded()
        let loads = edits.loadCount
        let current = CurrentFloorPlan(scanned: scanned).replacingEdit(with: PlanEditState(plan: edited))

        vm.planEditDidCommit(current)

        #expect(vm.current == current)
        #expect(vm.plan == edited)
        #expect(vm.totalAreaText == "21.0 m²")
        #expect(vm.isPlanChangedFromScan)
        #expect(edits.loadCount == loads)
        #expect(edits.saveCount == 0)
        #expect(floorPlans.snapshot.saveCalls.isEmpty)
    }

    @Test func aStaleLoadDoesNotOverwriteACommit() async {
        let gated = RoomGatedFloorPlanStore(firstPlan: scanned, laterPlan: scanned)
        let vm = makeViewModel(floorPlans: gated)
        let first = Task { await vm.load() }
        let started = await gated.waitUntilFirstLoadStarted()
        guard started else {
            Issue.record("The load never started")
            gated.releaseFirstLoad()
            await first.value
            return
        }

        vm.planEditDidCommit(CurrentFloorPlan(scanned: scanned, edit: document))
        gated.releaseFirstLoad()
        await first.value

        #expect(vm.plan == edited)
    }

    @Test func aFailedReloadForgetsTheCurrentPlan() async {
        let vm = await loaded()
        floorPlans.update { $0.plans = [:] }

        await vm.load()

        #expect(vm.current == nil)
        #expect(vm.plan == nil)
    }
}

import Foundation
import Testing
@testable import ScanSpaceKit

/// Phase 7: the layout editor's lists, price rows, 3D solids and violation set are stored
/// and updated when their inputs change (not rebuilt on every access by large views);
/// gesture ticks touch none of them; loads, saves and validations are measured.
@MainActor
@Suite("LayoutEditorViewModel stored derived data")
struct PerfLayoutEditorTests {
    typealias Support = LayoutUITestSupport

    let scan = ScanMeta.fixture("Flat", kind: .room)
    let scanStore: FakeScanStore
    let layoutStore = FurnitureFakeLayoutStore()
    let catalogStore = FurnitureFakeCatalogStore()
    let monitor = PerformanceMonitor()
    let sofa = Support.sofa()
    let table = Support.table()
    let transform = PlanLayout.ViewTransform(scale: 100, offset: .zero)

    init() {
        scanStore = FakeScanStore(scans: [scan])
        scanStore.update { $0.filesOnDisk = ["floorplan.json", "layouts"] }
    }

    var folder: URL { scanStore.folderURL(id: scan.id, kind: .room) }

    func makeViewModel() -> LayoutEditorViewModel {
        let vm = LayoutEditorViewModel(
            scan: scan,
            plan: Support.twoRoomPlan(),
            store: scanStore,
            furniture: FurnitureTestSupport.services(
                catalogStore: catalogStore,
                builtInCatalog: FurnitureFakeBuiltInCatalog(items: [table]),
                layoutStore: layoutStore
            ),
            locale: Support.posix,
            lengthUnit: .cm,
            saveCoalescingWindow: .zero,
            performance: monitor
        )
        vm.snapSettings = .off
        return vm
    }

    func twoItemLayout() -> FurnitureLayout {
        FurnitureLayout(name: "A", placements: [
            Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5)),
            Support.placement(2, item: table, at: PlanPoint(x: 5.5, z: 1.5)),
        ])
    }

    func loaded(_ layouts: [FurnitureLayout]) async -> LayoutEditorViewModel {
        let sofa = self.sofa
        catalogStore.update { $0.items = [sofa] }
        let folder = self.folder
        layoutStore.update { $0.layouts[folder] = layouts }
        let vm = makeViewModel()
        await vm.load()
        await vm.waitForValidation()
        return vm
    }

    // MARK: Stored lists

    @Test func detectedObjectsAreReadyBeforeLoading() {
        let vm = makeViewModel()

        #expect(vm.detectedObjects.count == Support.twoRoomPlan().objects.count)
        #expect(!vm.detectedObjects.isEmpty)
    }

    @Test func rowsFollowTheOpenLayout() async {
        let vm = await loaded([twoItemLayout()])

        #expect(vm.placedItemRows.map(\.name) == ["Sofa", "Table"])
        #expect(vm.accessibilityDescription(forPlacement: RoomTestIDs.id(1)) == vm.placedItemRows[0].accessibilityLabel)
        #expect(vm.accessibilityDescription(forPlacement: UUID()).isEmpty)

        vm.select(placementID: RoomTestIDs.id(2))
        vm.deleteSelected()

        #expect(vm.placedItemRows.map(\.name) == ["Sofa"])
    }

    @Test func rowsFollowTheLengthUnit() async {
        let vm = await loaded([twoItemLayout()])
        let inCentimetres = vm.placedItemRows[0].detail
        let detectedInCentimetres = vm.detectedObjects.first?.sizeText

        vm.lengthUnit = .mm

        #expect(vm.placedItemRows[0].detail != inCentimetres)
        #expect(vm.placedItemRows[0].detail.contains("mm"))
        #expect(vm.detectedObjects.first?.sizeText != detectedInCentimetres)
    }

    @Test func rowsFollowACatalogReload() async {
        let vm = await loaded([twoItemLayout()])

        catalogStore.update { $0.items = [] }
        await vm.reloadCatalog()

        #expect(vm.placedItemRows.map(\.name) == ["Missing item", "Table"])
        #expect(vm.placedItemRows[0].isMissing)
    }

    @Test func detectedObjectsFollowTheCatalog() async throws {
        let vm = await loaded([])
        let object = try #require(vm.detectedObjects.first)
        #expect(!object.isInCatalog)

        _ = await vm.addDetectedObjectToCatalog(objectID: object.id)

        #expect(vm.detectedObjects.first?.isInCatalog == true)
    }

    @Test func priceRowsAndSolidsFollowTheLayout() async {
        var pricedSofa = sofa
        pricedSofa.source = .ikea
        pricedSofa.price = Support.price("499", "EUR")
        catalogStore.update { $0.items = [pricedSofa] }
        let folder = self.folder
        let layout = twoItemLayout()
        layoutStore.update { $0.layouts[folder] = [layout] }
        let vm = makeViewModel()
        await vm.load()

        #expect(vm.priceRows.map(\.id) == ["EUR"])
        #expect(vm.priceRows.first?.itemCountText == "1 item")
        #expect(vm.solids == LayoutSolidBuilder.solids(for: vm.resolution.placements))
        #expect(vm.solids.count == 2)

        vm.select(placementID: RoomTestIDs.id(1))
        vm.deleteSelected()

        #expect(vm.priceRows.isEmpty)
        #expect(vm.solids.count == 1)
    }

    @Test func violatingPlacementsFollowTheReport() async {
        let overlapping = FurnitureLayout(name: "A", placements: [
            Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5)),
            Support.placement(2, item: sofa, at: PlanPoint(x: 2, z: 1.5)),
        ])
        let vm = await loaded([overlapping])

        #expect(vm.violatingPlacementIDs == (vm.validationReport?.violatingPlacementIDs ?? []))
        #expect(vm.violatingPlacementIDs.contains(RoomTestIDs.id(1)))
    }

    // MARK: Gestures

    @Test func dragTicksDoNotTouchTheStoredData() async {
        let vm = await loaded([twoItemLayout()])
        #expect(vm.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 1.5)))
        let probe = PerfVMObservationProbe()
        probe.track {
            _ = vm.layout
            _ = vm.placedItemRows
            _ = vm.solids
            _ = vm.priceRows
            _ = vm.resolution
            _ = vm.violatingPlacementIDs
        }

        for step in 1...20 {
            vm.drag(byViewTranslation: CGSize(width: Double(step), height: 0), transform: transform)
        }

        #expect(!probe.didChange)
        vm.endDrag()
        await vm.waitForPendingWrites()
        #expect(layoutStore.snapshot.savedLayouts.count == 1, "a drag saves once, when it ends")
        #expect(probe.didChange)
    }

    // MARK: Measurements

    @Test func loadSaveAndValidationAreRecorded() async {
        let vm = await loaded([twoItemLayout()])

        #expect(PerfVMSupport.spanCount(.layoutLoad, in: monitor) >= 1)
        #expect(PerfVMSupport.lastCount(.layoutLoad, in: monitor) == 2)
        #expect(PerfVMSupport.spanCount(.layoutValidation, in: monitor) >= 1)
        #expect(PerfVMSupport.lastCount(.layoutValidation, in: monitor) == 2)

        vm.nudgeSelected(dx: 0.1, dz: 0)
        vm.select(placementID: RoomTestIDs.id(1))
        vm.nudgeSelected(dx: 0.1, dz: 0)
        await vm.waitForPendingWrites()

        #expect(PerfVMSupport.spanCount(.layoutSave, in: monitor) == 1)
        #expect(PerfVMSupport.lastCount(.layoutSave, in: monitor) == 2)
    }
}

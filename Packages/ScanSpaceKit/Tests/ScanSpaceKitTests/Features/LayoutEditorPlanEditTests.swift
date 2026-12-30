import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("LayoutEditorViewModel plan edits")
struct LayoutEditorPlanEditTests {
    typealias Support = LayoutUITestSupport

    let scan = ScanMeta.fixture("Flat", kind: .room)
    let scanStore: FakeScanStore
    let layoutStore = FurnitureFakeLayoutStore()
    let catalogStore = FurnitureFakeCatalogStore()
    let sofa = Support.sofa()

    init() {
        scanStore = FakeScanStore(scans: [scan])
        scanStore.update { $0.filesOnDisk = ["floorplan.json", "layouts"] }
    }

    var folder: URL { scanStore.folderURL(id: scan.id, kind: .room) }

    /// The sofa stands at (5.5, 1.5), stored in the bedroom (`RoomTestIDs.id(2)`).
    var layout: FurnitureLayout {
        var placement = Support.placement(1, item: sofa, at: PlanPoint(x: 5.5, z: 1.5))
        placement.roomID = RoomTestIDs.id(2)
        return FurnitureLayout(name: "Layout 1", placements: [placement])
    }

    static func room(_ id: UUID, _ name: String, from minX: Double, to maxX: Double) -> FloorPlan.Room {
        FloorPlan.Room(id: id, name: name, polygon: [
            PlanPoint(x: minX, z: 0), PlanPoint(x: maxX, z: 0), PlanPoint(x: maxX, z: 3), PlanPoint(x: minX, z: 3),
        ])
    }

    func loaded() async -> LayoutEditorViewModel {
        catalogStore.update { $0.items = [sofa] }
        layoutStore.update { $0.layouts[folder] = [layout] }
        let vm = LayoutEditorViewModel(
            scan: scan,
            plan: Support.twoRoomPlan(),
            store: scanStore,
            furniture: FurnitureTestSupport.services(
                catalogStore: catalogStore,
                builtInCatalog: FurnitureFakeBuiltInCatalog(items: []),
                layoutStore: layoutStore
            ),
            locale: Support.posix,
            lengthUnit: .cm,
            saveCoalescingWindow: .zero
        )
        await vm.load()
        await vm.waitForValidation()
        return vm
    }

    @Test func aMergedRoomShowsTheRoomThatContainsTheItemAndWritesNothing() async {
        let vm = await loaded()
        var merged = Support.twoRoomPlan()
        merged.rooms = [Self.room(RoomTestIDs.room, "Great room", from: 0, to: 7)]

        vm.planDidChange(merged)
        await vm.waitForValidation()
        await vm.waitForPendingWrites()

        #expect(vm.placedItemRows.first?.detail.hasSuffix("Great room") == true)
        #expect(vm.layout == layout)
        #expect(layoutStore.snapshot.savedLayouts.isEmpty)
    }

    @Test func aSplitRoomKeepsItsStoredRoomAndIsValidatedAgain() async {
        let vm = await loaded()
        var split = Support.twoRoomPlan()
        split.rooms = [
            Self.room(RoomTestIDs.room, "Studio", from: 0, to: 4),
            Self.room(RoomTestIDs.id(2), "Bedroom", from: 4, to: 5),
            Self.room(RoomTestIDs.id(3), "Closet", from: 5, to: 7),
        ]
        let generation = vm.validationGeneration

        vm.planDidChange(split)
        await vm.waitForValidation()
        await vm.waitForPendingWrites()

        #expect(vm.plan == split)
        #expect(vm.validationGeneration == generation + 1)
        #expect(vm.validationReport != nil)
        #expect(vm.placedItemRows.first?.detail.hasSuffix("Bedroom") == true)
        #expect(layoutStore.snapshot.savedLayouts.isEmpty)
    }

    @Test func aPlanChangeCancelsARunningDrag() async {
        let vm = await loaded()
        let started = vm.beginDrag(atPlanPoint: PlanPoint(x: 5.5, z: 1.5))
        // Half a metre to the right: without the cancel, `endDrag` would store this move.
        vm.drag(
            byViewTranslation: CGSize(width: 50, height: 0),
            transform: PlanLayout.ViewTransform(scale: 100, offset: .zero)
        )
        let hadLivePose = vm.interaction.livePose != nil
        var changed = Support.twoRoomPlan()
        changed.rooms[1].name = "Office"

        vm.planDidChange(changed)
        let wasDraggingAfterTheChange = vm.isDragging
        vm.endDrag()
        await vm.waitForPendingWrites()

        #expect(started)
        #expect(hadLivePose)
        #expect(!wasDraggingAfterTheChange)
        #expect(vm.interaction.livePose == nil)
        #expect(!vm.isDragging)
        #expect(vm.layout == layout)
        #expect(layoutStore.snapshot.savedLayouts.isEmpty)
    }
}

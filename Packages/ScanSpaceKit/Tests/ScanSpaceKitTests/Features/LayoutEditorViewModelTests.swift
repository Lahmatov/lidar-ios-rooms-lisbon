import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("LayoutEditorViewModel")
struct LayoutEditorViewModelTests {
    typealias Support = LayoutUITestSupport

    let scan = ScanMeta.fixture("Flat", kind: .room)
    let scanStore: FakeScanStore
    let layoutStore = FurnitureFakeLayoutStore()
    let catalogStore = FurnitureFakeCatalogStore()
    let sofa = Support.sofa()
    let table = Support.table()

    init() {
        scanStore = FakeScanStore(scans: [scan])
        scanStore.update { $0.filesOnDisk = ["floorplan.json", "layouts"] }
    }

    var folder: URL { scanStore.folderURL(id: scan.id, kind: .room) }

    func makeViewModel(
        plan: FloorPlan = Support.twoRoomPlan(),
        layoutStore: (any LayoutStoring)? = nil,
        onScanChanged: @escaping @MainActor (ScanMeta) -> Void = { _ in }
    ) -> LayoutEditorViewModel {
        let vm = LayoutEditorViewModel(
            scan: scan,
            plan: plan,
            store: scanStore,
            furniture: FurnitureTestSupport.services(
                catalogStore: catalogStore,
                builtInCatalog: FurnitureFakeBuiltInCatalog(items: [table]),
                layoutStore: layoutStore ?? self.layoutStore
            ),
            locale: Support.posix,
            lengthUnit: .cm,
            onScanChanged: onScanChanged,
            saveCoalescingWindow: .zero
        )
        // These tests check free movement and one write per button press; snapping and
        // save coalescing have their own tests (LayoutEditorGestureTests, LayoutEditorEditingTests).
        vm.snapSettings = .off
        return vm
    }

    /// A loaded view model whose scan has `layouts` stored and the sofa in the user catalog.
    func loaded(
        layouts: [FurnitureLayout] = [],
        plan: FloorPlan = Support.twoRoomPlan()
    ) async -> LayoutEditorViewModel {
        catalogStore.update { $0.items = [sofa] }
        if !layouts.isEmpty { layoutStore.update { $0.layouts[folder] = layouts } }
        let vm = makeViewModel(plan: plan)
        await vm.load()
        return vm
    }

    func storedLayout(_ name: String) -> FurnitureLayout? {
        layoutStore.snapshot.layouts[folder]?.first { $0.name == name }
    }

    /// A transform of 100 points per metre with the plan origin at the view origin.
    let transform = PlanLayout.ViewTransform(scale: 100, offset: .zero)

    // MARK: Loading

    @Test func loadReadsCatalogAndNamesAndOpensTheFirstLayout() async {
        let first = FurnitureLayout(name: "Layout 1", placements: [Support.placement(1, item: sofa, at: .zero)])
        let vm = await loaded(layouts: [FurnitureLayout(name: "Layout 2"), first])

        #expect(vm.hasLoaded)
        #expect(!vm.isLoading)
        #expect(vm.layoutNames == ["Layout 1", "Layout 2"])
        #expect(vm.layout == first)
        #expect(vm.catalog.item(id: sofa.id) == sofa)
        #expect(vm.catalog.item(id: table.id) == table)
        #expect(vm.resolution.placements.map(\.id) == [RoomTestIDs.id(1)])
    }

    @Test func viewingARoomWithoutLayoutsNeverWrites() async {
        let vm = await loaded()

        #expect(vm.layout == nil)
        #expect(vm.layoutNames.isEmpty)
        #expect(layoutStore.snapshot.savedLayouts.isEmpty)
        #expect(scanStore.snapshot.syncCalls.isEmpty)
        #expect(vm.placedItemRows.isEmpty)
        #expect(vm.priceSummary.isEmpty)
    }

    @Test func loadErrorsSurfaceButKeepWorking() async {
        catalogStore.update { $0.loadError = .unreadable("Broken.") }
        layoutStore.update { $0.listError = .unreadable("Bad folder.") }
        let vm = makeViewModel()
        await vm.load()

        #expect(vm.hasLoaded)
        #expect(vm.errorMessage?.contains("Bad folder.") == true)
        #expect(vm.errorMessage?.contains(CatalogError.unreadable("Broken.").errorDescription ?? "-") == true)
        vm.dismissError()
        #expect(vm.errorMessage == nil)
    }

    @Test func reloadKeepsTheOpenLayout() async {
        let vm = await loaded(layouts: [FurnitureLayout(name: "A"), FurnitureLayout(name: "B")])
        #expect(await vm.selectLayout(named: "B"))
        await vm.load()
        #expect(vm.layout?.name == "B")
    }

    @Test func staleLoadDoesNotOverwriteNewerOne() async {
        layoutStore.update { $0.layouts[folder] = [FurnitureLayout(name: "Old")] }
        let gated = LayoutUIGatedLayoutStore(inner: layoutStore, gating: [.layoutNames])
        let vm = makeViewModel(layoutStore: gated)

        let first = Task { await vm.load() }
        let started = await gated.waitUntilStarted(.layoutNames)
        guard started else {
            Issue.record("The first load never started")
            gated.release(.layoutNames)
            await first.value
            return
        }
        layoutStore.update { $0.layouts[folder] = [FurnitureLayout(name: "New")] }
        await vm.load()
        #expect(vm.layoutNames == ["New"])

        gated.release(.layoutNames)
        await first.value
        #expect(!gated.timedOut(.layoutNames), "The first load must still be waiting when the newer one finishes")
        #expect(vm.layoutNames == ["New"])
        #expect(vm.layout?.name == "New")
    }

    // MARK: Layout management

    @Test func createUsesTheDefaultNameThenTheNextFreeOne() async {
        let vm = await loaded()

        #expect(vm.suggestedNewLayoutName == LayoutLimits.defaultLayoutName)
        #expect(await vm.createLayout())
        #expect(vm.layout?.name == "Layout 1")
        #expect(vm.suggestedNewLayoutName == "Layout 2")
        #expect(await vm.createLayout())
        #expect(vm.layout?.name == "Layout 2")
        #expect(vm.layoutNames == ["Layout 1", "Layout 2"])
        #expect(storedLayout("Layout 2") != nil)
    }

    @Test func nextFreeNameFillsGapsAndIgnoresCase() {
        #expect(LayoutEditorViewModel.nextLayoutName(existing: []) == "Layout 1")
        #expect(LayoutEditorViewModel.nextLayoutName(existing: ["layout 1", "Layout 3"]) == "Layout 2")
    }

    @Test func duplicateNamesStayWithinTheLimit() {
        #expect(LayoutEditorViewModel.duplicateName(for: "Plan", existing: ["Plan"]) == "Plan copy")
        #expect(LayoutEditorViewModel.duplicateName(for: "Plan", existing: ["Plan", "plan copy"]) == "Plan copy 2")
        let long = String(repeating: "x", count: LayoutLimits.maxNameLength)
        let copy = LayoutEditorViewModel.duplicateName(for: long, existing: [long])
        #expect(copy.count <= LayoutLimits.maxNameLength)
        #expect(copy.hasSuffix(" copy"))
    }

    @Test func createWithATakenNameShowsTheStoreError() async {
        let vm = await loaded(layouts: [FurnitureLayout(name: "Living")])

        #expect(await !vm.createLayout(named: "living"))
        #expect(vm.errorMessage == LayoutError.nameTaken("living").errorDescription)
        #expect(vm.layout?.name == "Living")
        #expect(vm.layoutNameProblem("LIVING") == LayoutError.nameTaken("LIVING").errorDescription)
        #expect(vm.layoutNameProblem("  ") == LayoutError.invalidName.errorDescription)
        #expect(vm.layoutNameProblem("Living", renaming: "Living") == nil)
        let tooLong = String(repeating: "a", count: LayoutLimits.maxNameLength + 1)
        #expect(vm.layoutNameProblem(tooLong) == LayoutError.nameTooLong(maxLength: LayoutLimits.maxNameLength).errorDescription)
    }

    @Test func selectOpensAnotherLayout() async {
        let other = FurnitureLayout(name: "B", placements: [Support.placement(5, item: sofa, at: .zero)])
        let vm = await loaded(layouts: [FurnitureLayout(name: "A"), other])
        vm.select(placementID: nil)

        #expect(await vm.selectLayout(named: "B"))
        #expect(vm.layout == other)
        #expect(await !vm.selectLayout(named: "Nope"))
        #expect(vm.errorMessage == LayoutError.notFound("Nope").errorDescription)
    }

    @Test func renameKeepsPlacementsAndUpdatesNames() async {
        let original = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: .zero)])
        let vm = await loaded(layouts: [original, FurnitureLayout(name: "B")])

        #expect(await vm.renameCurrentLayout(to: "  Cosy  "))
        #expect(vm.layout?.name == "Cosy")
        #expect(vm.layout?.placements == original.placements)
        #expect(vm.layoutNames == ["B", "Cosy"])
        #expect(storedLayout("Cosy") != nil)
        #expect(storedLayout("A") == nil)
    }

    @Test func renameToATakenNameFails() async {
        let vm = await loaded(layouts: [FurnitureLayout(name: "A"), FurnitureLayout(name: "B")])

        #expect(await !vm.renameCurrentLayout(to: "b"))
        #expect(vm.errorMessage == LayoutError.nameTaken("b").errorDescription)
        #expect(vm.layout?.name == "A")
        #expect(vm.layoutNames == ["A", "B"])
    }

    @Test func renameToOtherLetterCaseIsAllowed() async {
        let vm = await loaded(layouts: [FurnitureLayout(name: "plan")])
        #expect(await vm.renameCurrentLayout(to: "Plan"))
        #expect(vm.layoutNames == ["Plan"])
    }

    @Test func duplicateOpensACopyWithNewPlacementIDs() async {
        let original = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: PlanPoint(x: 1, z: 1))])
        let vm = await loaded(layouts: [original])

        #expect(await vm.duplicateCurrentLayout())
        #expect(vm.layout?.name == "A copy")
        #expect(vm.layout?.placements.map(\.position) == [PlanPoint(x: 1, z: 1)])
        #expect(vm.layout?.placements.map(\.id) != original.placements.map(\.id))
        #expect(vm.layoutNames == ["A", "A copy"])
        #expect(vm.statusMessage?.contains("A copy") == true)

        #expect(await !vm.duplicateCurrentLayout(as: "a"))
        #expect(vm.errorMessage == LayoutError.nameTaken("a").errorDescription)
    }

    @Test func deleteOpensTheNextLayoutOrNone() async {
        let vm = await loaded(layouts: [FurnitureLayout(name: "A"), FurnitureLayout(name: "B")])

        #expect(await vm.deleteCurrentLayout())
        #expect(layoutStore.snapshot.deletedNames == ["A"])
        #expect(vm.layoutNames == ["B"])
        #expect(vm.layout?.name == "B")

        #expect(await vm.deleteCurrentLayout())
        #expect(vm.layout == nil)
        #expect(vm.layoutNames.isEmpty)
        #expect(await !vm.deleteCurrentLayout())
    }

    @Test func deleteFailureKeepsTheLayout() async {
        let vm = await loaded(layouts: [FurnitureLayout(name: "A")])
        layoutStore.update { $0.deleteError = .writeFailed("Disk full.") }

        #expect(await !vm.deleteCurrentLayout())
        #expect(vm.errorMessage == LayoutError.writeFailed("Disk full.").errorDescription)
        #expect(vm.layout?.name == "A")
    }

    // MARK: Adding

    @Test func addCreatesTheFirstLayoutAndPlacesTheItemInTheRoomCentre() async {
        let vm = await loaded()

        #expect(await vm.add(sofa))
        await vm.waitForPendingWrites()

        let placement = vm.layout?.placements.first
        #expect(vm.layout?.name == LayoutLimits.defaultLayoutName)
        #expect(placement?.itemID == sofa.id)
        #expect(placement.map { Support.isClose($0.position, PlanPoint(x: 2, z: 1.5)) } == true)
        #expect(placement?.roomID == RoomTestIDs.room)
        #expect(vm.selectedPlacementID == placement?.id)
        #expect(storedLayout(LayoutLimits.defaultLayoutName)?.placements.count == 1)
    }

    @Test func addIntoARequestedRoom() async {
        let vm = await loaded(layouts: [FurnitureLayout(name: "A")])
        #expect(await vm.add(table, roomID: RoomTestIDs.id(2)))
        #expect(vm.layout?.placements.first?.roomID == RoomTestIDs.id(2))
        #expect(vm.resolution.placements.first?.item == table)
    }

    @Test func addBeforeLoadDoesNothing() async {
        let vm = makeViewModel()
        #expect(await !vm.add(sofa))
        #expect(layoutStore.snapshot.savedLayouts.isEmpty)
    }

    @Test func addingAnItemTheCatalogDoesNotKnowYetReloadsIt() async {
        let vm = await loaded(layouts: [FurnitureLayout(name: "A")])
        let fresh = FurnitureTestSupport.item(name: "New chair", category: .chair)
        catalogStore.update { $0.items.append(fresh) }

        #expect(await vm.add(fresh))
        #expect(vm.resolution.missing.isEmpty)
        #expect(vm.resolution.placements.last?.item.name == "New chair")
    }

    // MARK: First write syncs meta.files

    @Test func firstWriteAddsLayoutsToMetaFiles() async {
        let recorder = LayoutUIMetaRecorder()
        catalogStore.update { $0.items = [sofa] }
        let vm = makeViewModel { recorder.metas.append($0) }
        await vm.load()

        #expect(await vm.add(sofa))
        await vm.waitForPendingWrites()

        #expect(scanStore.snapshot.syncCalls == [FakeScanStore.SyncCall(id: scan.id, thumbnailFile: nil)])
        #expect(vm.scan.files.contains("layouts"))
        #expect(recorder.metas.last?.files.contains("layouts") == true)

        // Later writes do not sync again.
        vm.nudgeSelected(dx: 0.1, dz: 0)
        await vm.waitForPendingWrites()
        #expect(scanStore.snapshot.syncCalls.count == 1)
    }

    // MARK: Selecting

    @Test func tapSelectsTheTopmostItemOrClears() async {
        let layout = FurnitureLayout(name: "A", placements: [
            Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5)),
            Support.placement(2, item: table, at: PlanPoint(x: 2.5, z: 1.5)),
        ])
        let vm = await loaded(layouts: [layout])

        #expect(vm.select(atPlanPoint: PlanPoint(x: 2.5, z: 1.5)) == RoomTestIDs.id(2))
        #expect(vm.selectedPlacementID == RoomTestIDs.id(2))
        #expect(vm.select(atPlanPoint: PlanPoint(x: 1.2, z: 1.5)) == RoomTestIDs.id(1))
        #expect(vm.select(atPlanPoint: PlanPoint(x: 6, z: 2.5)) == nil)
        #expect(vm.selectedPlacementID == nil)
    }

    @Test func tapInViewPointsUsesATouchTolerance() async {
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5))])
        let vm = await loaded(layouts: [layout])
        // The sofa ends at x = 3 m = 300 pt; 308 pt is within the 12 pt tolerance, 320 pt is not.
        #expect(vm.select(atViewPoint: CGPoint(x: 308, y: 150), transform: transform) == RoomTestIDs.id(1))
        #expect(vm.select(atViewPoint: CGPoint(x: 320, y: 150), transform: transform) == nil)
    }

    @Test func selectByIDIgnoresUnknownPlacements() async {
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: .zero)])
        let vm = await loaded(layouts: [layout])
        vm.select(placementID: RoomTestIDs.id(1))
        vm.select(placementID: UUID())
        #expect(vm.selectedPlacementID == RoomTestIDs.id(1))
        #expect(vm.selectedResolved?.item == sofa)
    }

    // MARK: Dragging

    @Test func dragMovesFromTheStartPositionWithoutDriftAndSavesOnce() async {
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5))])
        let vm = await loaded(layouts: [layout])
        let savesBefore = layoutStore.snapshot.savedLayouts.count

        #expect(vm.beginDrag(atViewPoint: CGPoint(x: 200, y: 150), transform: transform))
        #expect(vm.isDragging)
        vm.drag(byViewTranslation: CGSize(width: 100, height: 0), transform: transform)
        vm.drag(byViewTranslation: CGSize(width: 250, height: 50), transform: transform)
        #expect(vm.interaction.livePose.map { Support.isClose($0.position, PlanPoint(x: 4.5, z: 2)) } == true)
        #expect(vm.displayedPlacement(id: RoomTestIDs.id(1)).map { Support.isClose($0.position, PlanPoint(x: 4.5, z: 2)) } == true)
        #expect(vm.layout == layout, "The layout changes only when the drag ends")
        #expect(layoutStore.snapshot.savedLayouts.count == savesBefore, "Gesture updates are not saved")

        vm.endDrag()
        await vm.waitForPendingWrites()
        #expect(!vm.isDragging)
        #expect(layoutStore.snapshot.savedLayouts.count == savesBefore + 1)
        let stored = storedLayout("A")?.placements.first
        #expect(stored.map { Support.isClose($0.position, PlanPoint(x: 4.5, z: 2)) } == true)
        #expect(stored?.roomID == RoomTestIDs.id(2), "The item now stands in the bedroom")
    }

    @Test func dragIsClampedToThePlanPlusMargin() async {
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5))])
        let vm = await loaded(layouts: [layout])

        #expect(vm.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 1.5)))
        vm.drag(byViewTranslation: CGSize(width: -10_000, height: 10_000), transform: transform)
        vm.endDrag()
        await vm.waitForPendingWrites()

        let margin = LayoutEditorViewModel.dragMarginMeters
        let expected = PlanPoint(x: -margin, z: 3 + margin)
        #expect(vm.layout?.placements.first.map { Support.isClose($0.position, expected) } == true)
        #expect(vm.layout?.placements.first?.roomID == nil)
    }

    @Test func dragOnEmptyFloorDoesNotStart() async {
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5))])
        let vm = await loaded(layouts: [layout])
        #expect(!vm.beginDrag(atPlanPoint: PlanPoint(x: 6, z: 2.8)))
        vm.drag(byViewTranslation: CGSize(width: 100, height: 0), transform: transform)
        vm.endDrag()
        #expect(vm.layout == layout)
    }

    @Test func dragWithoutMovementDoesNotSave() async {
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5))])
        let vm = await loaded(layouts: [layout])
        #expect(vm.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 1.5)))
        vm.endDrag()
        await vm.waitForPendingWrites()
        #expect(layoutStore.snapshot.savedLayouts.isEmpty)
    }

    @Test func cancelledDragPutsTheItemBack() async {
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5))])
        let vm = await loaded(layouts: [layout])
        #expect(vm.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 1.5)))
        vm.drag(byViewTranslation: CGSize(width: 100, height: 0), transform: transform)
        vm.cancelGesture()
        #expect(vm.layout == layout)
        #expect(vm.interaction.livePose == nil)
        #expect(!vm.isDragging)
    }

    // MARK: Rotating

    @Test func rotateButtonsSnapWithTheCurrentStep() async {
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5))])
        let vm = await loaded(layouts: [layout])
        vm.select(placementID: RoomTestIDs.id(1))

        vm.snap = .rightAngle
        vm.rotateSelected(byDegrees: vm.rotationStepDegrees)
        #expect(vm.selectedPlacement?.rotationDegrees == 90)
        vm.rotateSelected(byDegrees: -vm.rotationStepDegrees)
        vm.rotateSelected(byDegrees: -vm.rotationStepDegrees)
        #expect(vm.selectedPlacement?.rotationDegrees == 270)

        vm.snap = .fine
        vm.setRotation(degrees: 37)
        #expect(vm.selectedPlacement?.rotationDegrees == 30)

        vm.snap = .off
        #expect(vm.rotationStepDegrees == LayoutEditorViewModel.freeRotationStepDegrees)
        vm.setRotation(degrees: 37)
        #expect(vm.selectedPlacement?.rotationDegrees == 37)

        await vm.waitForPendingWrites()
        #expect(storedLayout("A")?.placements.first?.rotationDegrees == 37)
    }

    @Test func rotationGestureSnapsFromItsStartAndSavesAtTheEnd() async {
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5), rotation: 30)])
        let vm = await loaded(layouts: [layout])
        vm.select(placementID: RoomTestIDs.id(1))
        vm.snap = .fine

        #expect(vm.beginRotation())
        vm.rotation(byDegrees: 10)
        #expect(vm.displayedPlacement(id: RoomTestIDs.id(1))?.rotationDegrees == 45)
        vm.rotation(byDegrees: -50)
        #expect(vm.interaction.livePose?.rotationDegrees == 345)
        #expect(vm.selectedPlacement?.rotationDegrees == 30, "The layout changes only when the rotation ends")
        #expect(layoutStore.snapshot.savedLayouts.isEmpty)
        vm.endRotation()
        await vm.waitForPendingWrites()
        #expect(storedLayout("A")?.placements.first?.rotationDegrees == 345)
    }

    @Test func rotationNeedsASelection() async {
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: .zero)])
        let vm = await loaded(layouts: [layout])
        #expect(!vm.beginRotation())
        vm.rotateSelected(byDegrees: 90)
        #expect(vm.layout == layout)
    }

    // MARK: Nudging and deleting

    @Test func nudgeMovesTheSelectionAndUpdatesTheRoom() async {
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: PlanPoint(x: 3.95, z: 1.5))])
        let vm = await loaded(layouts: [layout])
        vm.select(placementID: RoomTestIDs.id(1))

        vm.nudgeSelected(dx: LayoutEditorViewModel.nudgeStepMeters, dz: 0)
        await vm.waitForPendingWrites()

        #expect(vm.selectedPlacement.map { Support.isClose($0.position, PlanPoint(x: 4.05, z: 1.5)) } == true)
        #expect(storedLayout("A")?.placements.first?.roomID == RoomTestIDs.id(2))
    }

    @Test func deleteSelectedRemovesAndSaves() async {
        let layout = FurnitureLayout(name: "A", placements: [
            Support.placement(1, item: sofa, at: .zero),
            Support.placement(2, item: table, at: .zero),
        ])
        let vm = await loaded(layouts: [layout])
        vm.select(placementID: RoomTestIDs.id(1))

        vm.deleteSelected()
        await vm.waitForPendingWrites()

        #expect(vm.selectedPlacementID == nil)
        #expect(vm.layout?.placements.map(\.id) == [RoomTestIDs.id(2)])
        #expect(storedLayout("A")?.placements.map(\.id) == [RoomTestIDs.id(2)])
    }

    // MARK: Persistence

    @Test func failedSaveShowsAnErrorAndKeepsTheEdit() async {
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5))])
        let vm = await loaded(layouts: [layout])
        layoutStore.update { $0.saveError = .writeFailed("Disk full.") }
        vm.select(placementID: RoomTestIDs.id(1))

        vm.nudgeSelected(dx: 0.1, dz: 0)
        #expect(vm.isSaving)
        await vm.waitForPendingWrites()

        #expect(!vm.isSaving)
        #expect(vm.errorMessage == LayoutError.writeFailed("Disk full.").errorDescription)
        #expect(vm.selectedPlacement.map { Support.isClose($0.position, PlanPoint(x: 2.1, z: 1.5)) } == true)
        #expect(storedLayout("A") == layout)
    }

    @Test func anOlderSaveNeverOverwritesANewerOne() async {
        layoutStore.update {
            $0.layouts[folder] = [FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5))])]
        }
        catalogStore.update { $0.items = [sofa] }
        let gated = LayoutUIGatedLayoutStore(inner: layoutStore, gating: [.saveLayout])
        let vm = makeViewModel(layoutStore: gated)
        await vm.load()
        vm.select(placementID: RoomTestIDs.id(1))

        vm.nudgeSelected(dx: 0.1, dz: 0)
        let started = await gated.waitUntilStarted(.saveLayout)
        guard started else {
            Issue.record("The first save never started")
            gated.release(.saveLayout)
            await vm.waitForPendingWrites()
            return
        }
        vm.nudgeSelected(dx: 0.1, dz: 0)
        #expect(gated.startedCount(.saveLayout) == 1, "The second save waits for the first")

        gated.release(.saveLayout)
        await vm.waitForPendingWrites()

        #expect(!gated.timedOut(.saveLayout))
        #expect(gated.startedCount(.saveLayout) == 2)
        let stored = storedLayout("A")?.placements.first
        #expect(stored.map { Support.isClose($0.position, PlanPoint(x: 2.2, z: 1.5)) } == true)
        #expect(storedLayout("A") == vm.layout)
    }

    // MARK: Missing items

    @Test func missingItemsAreReportedAndCanBeRemoved() async {
        let gone = FurnitureTestSupport.item(name: "Gone")
        let layout = FurnitureLayout(name: "A", placements: [
            Support.placement(1, item: sofa, at: .zero),
            Support.placement(2, item: gone, at: .zero),
            Support.placement(3, item: gone, at: .zero),
        ])
        let vm = await loaded(layouts: [layout])

        #expect(vm.resolution.missing.map(\.id) == [RoomTestIDs.id(2), RoomTestIDs.id(3)])
        #expect(vm.placedItemRows.map(\.isMissing) == [false, true, true])
        #expect(vm.placedItemRows[1].name == "Missing item")
        #expect(vm.overlayPlacements.map(\.id) == [RoomTestIDs.id(1)])

        vm.removePlacement(id: RoomTestIDs.id(2))
        #expect(vm.resolution.missing.map(\.id) == [RoomTestIDs.id(3)])
        vm.removeMissingPlacements()
        await vm.waitForPendingWrites()
        #expect(vm.resolution.missing.isEmpty)
        #expect(storedLayout("A")?.placements.map(\.id) == [RoomTestIDs.id(1)])
    }

    // MARK: Derived

    @Test func priceSummaryCountsIKEAItems() async {
        let ikeaSofa = FurnitureTestSupport.item(name: "IKEA sofa", source: .ikea, price: Support.price("499.99", "EUR"))
        let ikeaLamp = FurnitureTestSupport.item(name: "IKEA lamp", source: .ikea)
        catalogStore.update { $0.items = [ikeaSofa, ikeaLamp] }
        let layout = FurnitureLayout(name: "A", placements: [
            FurniturePlacement(itemID: ikeaSofa.id, position: .zero),
            FurniturePlacement(itemID: ikeaSofa.id, position: .zero),
            FurniturePlacement(itemID: ikeaLamp.id, position: .zero),
            FurniturePlacement(itemID: table.id, position: .zero),
        ])
        layoutStore.update { $0.layouts[folder] = [layout] }
        let vm = makeViewModel()
        await vm.load()

        #expect(vm.priceSummary.totals.map(\.amount) == [Support.decimal("999.98")])
        #expect(vm.priceRows.map(\.id) == ["EUR"])
        #expect(vm.priceRows.first?.itemCountText == "2 items")
        #expect(vm.priceRows.first?.amountText.contains("999.98") == true)
        #expect(vm.unpricedText == "1 item without a price")
    }

    @Test func rowsAndSolidsDescribeThePlacements() async {
        var placement = Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5), rotation: 45)
        placement.roomID = RoomTestIDs.room
        let vm = await loaded(layouts: [FurnitureLayout(name: "A", placements: [placement])])

        let row = vm.placedItemRows.first
        #expect(row?.name == "Sofa")
        #expect(row?.detail == "200.0 cm × 90.0 cm · 45° · Studio")
        #expect(row?.accessibilityLabel == "Sofa, 200.0 cm by 90.0 cm, turned 45 degrees, in Studio")
        #expect(vm.accessibilityDescription(forPlacement: RoomTestIDs.id(1)) == row?.accessibilityLabel)
        #expect(vm.solids.map(\.id) == [RoomTestIDs.id(1)])
        #expect(vm.solids.first.map { Support.isClose($0.rotationRadians, Double.pi / 4) } == true)
    }

    // MARK: Detected furniture

    @Test func detectedObjectsAreListedWithTheirSize() async {
        let vm = await loaded()
        let row = vm.detectedObjects.first
        #expect(vm.detectedObjects.count == 1)
        #expect(row?.id == RoomTestIDs.sofa)
        #expect(row?.name == "Sofa")
        #expect(row?.sizeText == "200.0 cm × 90.0 cm × 80.0 cm")
        #expect(row?.roomName == "Studio")
        #expect(row?.canBeAdded == true)
        #expect(row?.isInCatalog == false)
    }

    @Test func addingADetectedObjectStoresARoomPlanItem() async throws {
        let vm = await loaded()

        let item = try #require(await vm.addDetectedObjectToCatalog(objectID: RoomTestIDs.sofa))

        #expect(item.id == RoomTestIDs.sofa)
        #expect(item.source == .roomplan)
        #expect(item.category == .sofa)
        #expect(item.widthCm == 200)
        #expect(catalogStore.snapshot.savedItems.map(\.id) == [RoomTestIDs.sofa])
        #expect(vm.catalog.item(id: RoomTestIDs.sofa) != nil, "The catalog was reloaded")
        #expect(vm.detectedObjects.first?.isInCatalog == true)
        #expect(vm.statusMessage == "Added “Sofa” to My furniture.")

        // A second tap does not store a duplicate.
        _ = await vm.addDetectedObjectToCatalog(objectID: RoomTestIDs.sofa)
        #expect(catalogStore.snapshot.savedItems.count == 1)
    }

    @Test func aDetectedObjectWithAnUnusableSizeIsNotAdded() async {
        var plan = Support.twoRoomPlan()
        plan.objects[0].width = 25 // 2500 cm, beyond the catalog's limit
        let vm = await loaded(plan: plan)

        #expect(vm.detectedObjects.first?.canBeAdded == false)
        #expect(await vm.addDetectedObjectToCatalog(objectID: RoomTestIDs.sofa) == nil)
        #expect(vm.errorMessage?.contains("can't be added") == true)
        #expect(catalogStore.snapshot.savedItems.isEmpty)
    }

    @Test func addingAnUnknownOrUnsavableObjectReportsWhy() async {
        let vm = await loaded()
        #expect(await vm.addDetectedObjectToCatalog(objectID: UUID()) == nil)
        #expect(vm.errorMessage == "This object is no longer in the floor plan.")

        catalogStore.update { $0.saveError = .writeFailed("Disk full.") }
        #expect(await vm.addDetectedObjectToCatalog(objectID: RoomTestIDs.sofa) == nil)
        #expect(vm.errorMessage?.contains("couldn't be added") == true)
        #expect(vm.addingObjectIDs.isEmpty)
    }

    // MARK: Status and catalog reload

    @Test func dismissStatusClearsTheMessage() async {
        let vm = await loaded(layouts: [FurnitureLayout(name: "A")])
        #expect(await vm.duplicateCurrentLayout())
        #expect(vm.statusMessage != nil)

        vm.dismissStatus()

        #expect(vm.statusMessage == nil)
    }

    @Test func failedCatalogReloadShowsAnErrorAndKeepsTheCatalog() async {
        let vm = await loaded()
        let before = vm.catalog
        catalogStore.update { $0.loadError = .unreadable("Broken.") }

        await vm.reloadCatalog()

        #expect(vm.errorMessage == CatalogError.unreadable("Broken.").errorDescription)
        #expect(vm.catalog == before)
        #expect(vm.catalog.item(id: sofa.id) == sofa)
    }

    // MARK: Plan and scan updates

    @Test func planAndScanUpdatesAreKept() async {
        let vm = await loaded()
        var renamed = scan
        renamed.name = "Renamed"
        vm.scanDidChange(renamed)
        #expect(vm.scan.name == "Renamed")
        vm.planDidChange(.roomTestStudio())
        #expect(vm.plan == .roomTestStudio())
        #expect(vm.detectedObjects.count == 1)
    }
}

/// Collects the metas a view model reports through `onScanChanged`.
@MainActor
final class LayoutUIMetaRecorder {
    var metas: [ScanMeta] = []
}

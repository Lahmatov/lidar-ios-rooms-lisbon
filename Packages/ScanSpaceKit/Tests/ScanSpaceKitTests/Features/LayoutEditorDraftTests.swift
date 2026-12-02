import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("LayoutEditorViewModel draft mode")
struct LayoutEditorDraftTests {
    typealias Support = AssistantVMTestSupport

    let env = AssistantVMEnvironment()
    var sofa: FurnitureItem { env.sofa }
    var table: FurnitureItem { env.table }

    /// "Plan" with the sofa at (1, 1) in the studio.
    func storedPlan() -> FurnitureLayout {
        FurnitureLayout(name: "Plan", placements: [Support.placement(1, item: sofa, x: 1, z: 1)])
    }

    func proposal() -> [FurniturePlacement] {
        [Support.placement(20, item: table, x: 5, z: 1), Support.placement(21, item: sofa, x: 2, z: 2)]
    }

    // MARK: Loading a draft

    @Test func loadDraftShowsThePlacementsWithoutWriting() async {
        let editor = await env.loadedEditor(layouts: [storedPlan()])

        editor.loadDraft(proposal())
        await editor.waitForPendingWrites()

        #expect(editor.hasUnsavedDraft)
        #expect(editor.unsavedDraft?.savedLayout == storedPlan())
        #expect(editor.layout?.name == "Plan")
        #expect(editor.layout?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(editor.resolution.placements.count == 2)
        #expect(env.saveCount == 0)
        #expect(env.storedLayout("Plan") == storedPlan())
    }

    @Test func loadDraftWithoutAnOpenLayoutUsesTheSuggestedName() async {
        let editor = await env.loadedEditor()

        editor.loadDraft(proposal())

        #expect(editor.layout?.name == LayoutLimits.defaultLayoutName)
        #expect(editor.unsavedDraft == LayoutEditorViewModel.UnsavedDraft(savedLayout: nil))
        #expect(editor.storedPlacementCount == 0)
        #expect(editor.replacingNeedsConfirmation)
        #expect(env.saveCount == 0)
        #expect(env.layoutStore.snapshot.layouts[env.folder] == nil)
    }

    @Test func loadingASecondDraftKeepsTheStoredLayout() async {
        let editor = await env.loadedEditor(layouts: [storedPlan()])

        editor.loadDraft(proposal())
        editor.loadDraft([Support.placement(30, item: table, x: 2, z: 1)])

        #expect(editor.unsavedDraft?.savedLayout == storedPlan())
        #expect(editor.layout?.placements.map(\.id) == [RoomTestIDs.id(30)])
    }

    @Test func loadDraftKeepsPlacementsOfDeletedItems() async {
        let ghost = FurnitureTestSupport.item(name: "Gone")
        let stored = FurnitureLayout(name: "Plan", placements: [Support.placement(9, item: ghost, x: 1, z: 1)])
        let editor = await env.loadedEditor(layouts: [stored])

        editor.loadDraft(proposal())

        #expect(editor.layout?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21), RoomTestIDs.id(9)])
        #expect(editor.resolution.missing.map(\.id) == [RoomTestIDs.id(9)])
    }

    @Test func editsInDraftModeStayInMemory() async {
        let editor = await env.loadedEditor(layouts: [storedPlan()])
        editor.loadDraft(proposal())

        #expect(await editor.add(table))
        editor.select(placementID: RoomTestIDs.id(21))
        editor.nudgeSelected(dx: 0.1, dz: 0)
        editor.rotateSelected(byDegrees: 90)
        editor.removePlacement(id: RoomTestIDs.id(20))
        await editor.waitForPendingWrites()

        #expect(env.saveCount == 0)
        #expect(env.storedLayout("Plan") == storedPlan())
        #expect(editor.layout?.placements.count == 2)
        #expect(editor.pendingSaveCount == 0)
        #expect(editor.hasUnsavedDraft)
    }

    @Test func layoutManagementIsLockedDuringADraft() async {
        let editor = await env.loadedEditor(layouts: [storedPlan()])
        #expect(editor.canManageLayouts)

        editor.loadDraft(proposal())

        #expect(!editor.canManageLayouts)
        #expect(editor.canEdit)
        #expect(!(await editor.createLayout(named: "Other")))
        #expect(!(await editor.renameCurrentLayout(to: "Renamed")))
        #expect(env.saveCount == 0)
    }

    @Test func loadDuringADraftKeepsIt() async {
        let editor = await env.loadedEditor(layouts: [storedPlan()])
        editor.loadDraft(proposal())
        let newTable = FurnitureTestSupport.item(name: "New", category: .table)
        env.catalogStore.update { $0.items.append(newTable) }

        await editor.load()
        await editor.reloadCatalog()

        #expect(editor.hasUnsavedDraft)
        #expect(editor.layout?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(editor.catalog.item(id: newTable.id) == newTable)
        #expect(editor.resolution.placements.count == 2)
        #expect(env.saveCount == 0)
    }

    // MARK: Saving and discarding

    @Test func saveDraftNeedsConfirmationWhenTheStoredLayoutHasItems() async {
        let editor = await env.loadedEditor(layouts: [storedPlan()])
        editor.loadDraft(proposal())
        #expect(editor.storedPlacementCount == 1)

        #expect(!(await editor.saveDraft(confirmedOverwrite: false)))
        #expect(editor.hasUnsavedDraft)
        #expect(env.saveCount == 0)
        #expect(editor.errorMessage == nil)

        #expect(await editor.saveDraft(confirmedOverwrite: true))
        #expect(!editor.hasUnsavedDraft)
        let stored = env.storedLayout("Plan")
        #expect(stored?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(stored?.placements.first?.roomID == RoomTestIDs.id(2))
        #expect(stored?.placements.last?.roomID == RoomTestIDs.room)
        #expect(editor.layout == stored)
        #expect(editor.canManageLayouts)
    }

    @Test func saveDraftOverAnEmptyLayoutNeedsNoConfirmation() async {
        let editor = await env.loadedEditor(layouts: [FurnitureLayout(name: "Empty")])
        editor.loadDraft(proposal())

        #expect(await editor.saveDraft(confirmedOverwrite: false))
        #expect(env.storedLayout("Empty")?.placements.count == 2)
    }

    @Test func saveDraftWithoutAStoredLayoutCreatesOne() async {
        let editor = await env.loadedEditor()
        editor.loadDraft(proposal())

        #expect(await editor.saveDraft(confirmedOverwrite: false))
        #expect(env.storedLayout(LayoutLimits.defaultLayoutName)?.placements.count == 2)
        #expect(editor.layoutNames == [LayoutLimits.defaultLayoutName])
        #expect(!editor.hasUnsavedDraft)
    }

    @Test func editsAfterSavingTheDraftAreAutoSavedAgain() async {
        let editor = await env.loadedEditor(layouts: [storedPlan()])
        editor.loadDraft(proposal())
        #expect(await editor.saveDraft(confirmedOverwrite: true))
        let savesAfterDraft = env.saveCount

        editor.removePlacement(id: RoomTestIDs.id(20))
        await editor.waitForPendingWrites()

        #expect(env.saveCount == savesAfterDraft + 1)
        #expect(env.storedLayout("Plan")?.placements.map(\.id) == [RoomTestIDs.id(21)])
    }

    @Test func saveDraftAsNewLayoutLeavesTheOriginalUntouched() async {
        let editor = await env.loadedEditor(layouts: [storedPlan()])
        editor.loadDraft(proposal())

        #expect(await editor.saveDraftAsNewLayout(named: "Proposal"))

        #expect(env.storedLayout("Plan") == storedPlan())
        #expect(env.storedLayout("Proposal")?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(editor.layout?.name == "Proposal")
        #expect(editor.layoutNames == ["Plan", "Proposal"])
        #expect(!editor.hasUnsavedDraft)
    }

    @Test func discardDraftRestoresTheStoredLayout() async {
        let editor = await env.loadedEditor(layouts: [storedPlan()])
        editor.loadDraft(proposal())
        editor.removePlacement(id: RoomTestIDs.id(20))

        editor.discardDraft()

        #expect(!editor.hasUnsavedDraft)
        #expect(editor.layout == storedPlan())
        #expect(editor.canManageLayouts)
        #expect(env.saveCount == 0)
    }

    @Test func discardDraftWithoutAStoredLayoutClosesIt() async {
        let editor = await env.loadedEditor()
        editor.loadDraft(proposal())

        editor.discardDraft()

        #expect(editor.layout == nil)
        #expect(editor.resolution.placements.isEmpty)
    }

    // MARK: Applying placements

    @Test func applyPlacementsRefusesToOverwriteWithoutConfirmation() async {
        let editor = await env.loadedEditor(layouts: [storedPlan()])
        #expect(editor.replacingNeedsConfirmation)

        #expect(!(await editor.applyPlacements(proposal(), confirmedOverwrite: false)))

        #expect(editor.layout == storedPlan())
        #expect(env.saveCount == 0)
        #expect(editor.errorMessage == nil)
        #expect(editor.statusMessage == nil)
    }

    @Test func applyPlacementsKeepsMissingItemsAndRecomputesRooms() async {
        let ghost = FurnitureTestSupport.item(name: "Gone")
        let stored = FurnitureLayout(
            name: "Plan",
            placements: [Support.placement(1, item: sofa, x: 1, z: 1), Support.placement(9, item: ghost, x: 2, z: 2)]
        )
        let editor = await env.loadedEditor(layouts: [stored])
        var wrongRoom = Support.placement(20, item: table, x: 5, z: 1)
        wrongRoom.roomID = RoomTestIDs.room

        #expect(await editor.applyPlacements([wrongRoom], confirmedOverwrite: true))

        let saved = env.storedLayout("Plan")
        #expect(saved?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(9)])
        #expect(saved?.placements.first?.roomID == RoomTestIDs.id(2))
        #expect(editor.layout == saved)
        #expect(editor.statusMessage == "Applied to “Plan”.")
    }

    @Test func applyPlacementsOnAnEmptyRoomCreatesALayout() async {
        let editor = await env.loadedEditor()
        #expect(!editor.replacingNeedsConfirmation)

        #expect(await editor.applyPlacements(proposal(), confirmedOverwrite: false))

        #expect(env.storedLayout(LayoutLimits.defaultLayoutName)?.placements.count == 2)
        #expect(editor.layout?.name == LayoutLimits.defaultLayoutName)
        #expect(editor.layoutNames == [LayoutLimits.defaultLayoutName])
        #expect(env.scanStore.snapshot.syncCalls.count == 1)
    }

    @Test func applyPlacementsAreCappedAtTheLayoutLimit() async {
        let editor = await env.loadedEditor()
        let many = (0..<(LayoutLimits.maxPlacements + 5)).map { _ in
            FurniturePlacement(itemID: table.id, position: PlanPoint(x: 1, z: 1))
        }

        #expect(await editor.applyPlacements(many, confirmedOverwrite: false))
        #expect(env.storedLayout(LayoutLimits.defaultLayoutName)?.placements.count == LayoutLimits.maxPlacements)
    }

    @Test func failedApplyRestoresTheStateAndReportsTheError() async {
        let editor = await env.loadedEditor(layouts: [storedPlan()])
        editor.loadDraft(proposal())
        env.layoutStore.update { $0.saveError = .writeFailed("Disk full.") }

        #expect(!(await editor.saveDraft(confirmedOverwrite: true)))

        #expect(editor.errorMessage == LayoutError.writeFailed("Disk full.").errorDescription)
        #expect(editor.hasUnsavedDraft)
        #expect(editor.unsavedDraft?.savedLayout == storedPlan())
        #expect(editor.layout?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(env.storedLayout("Plan") == storedPlan())
        #expect(!editor.isManagingLayouts)
    }

    @Test func failedApplyWithoutADraftKeepsTheOpenLayout() async {
        let editor = await env.loadedEditor(layouts: [storedPlan()])
        env.layoutStore.update { $0.saveError = .writeFailed("Disk full.") }

        #expect(!(await editor.applyPlacements(proposal(), confirmedOverwrite: true)))

        #expect(editor.layout == storedPlan())
        #expect(editor.errorMessage == LayoutError.writeFailed("Disk full.").errorDescription)
        #expect(editor.statusMessage == nil)
    }

    @Test func savePlacementsAsNewLayoutKeepsTheOpenLayoutFile() async {
        let editor = await env.loadedEditor(layouts: [storedPlan()])

        #expect(await editor.savePlacementsAsNewLayout(proposal()))

        #expect(env.storedLayout("Plan") == storedPlan())
        #expect(editor.layout?.name == "Layout 1")
        #expect(env.storedLayout("Layout 1")?.placements.count == 2)
        #expect(editor.layoutNames == ["Layout 1", "Plan"])
    }

    @Test func savePlacementsAsNewLayoutWithATakenNameFails() async {
        let editor = await env.loadedEditor(layouts: [storedPlan()])

        #expect(!(await editor.savePlacementsAsNewLayout(proposal(), named: "plan")))

        #expect(editor.errorMessage == LayoutError.nameTaken("plan").errorDescription)
        #expect(editor.layout == storedPlan())
        #expect(env.storedLayout("Plan") == storedPlan())
    }

    @Test func draftCallsBeforeLoadDoNothing() async {
        let editor = env.makeEditor()

        editor.loadDraft(proposal())
        #expect(!editor.hasUnsavedDraft)
        #expect(!(await editor.applyPlacements(proposal(), confirmedOverwrite: true)))
        #expect(!(await editor.savePlacementsAsNewLayout(proposal())))
        #expect(!(await editor.saveDraft(confirmedOverwrite: true)))
        #expect(env.saveCount == 0)
    }

    // MARK: Without a draft

    @Test func withoutADraftEditsAreStillAutoSaved() async {
        let editor = await env.loadedEditor(layouts: [storedPlan()])

        editor.removePlacement(id: RoomTestIDs.id(1))
        await editor.waitForPendingWrites()

        #expect(!editor.hasUnsavedDraft)
        #expect(env.saveCount == 1)
        #expect(env.storedLayout("Plan")?.placements.isEmpty == true)
        #expect(editor.storedPlacementCount == 0)
    }
}

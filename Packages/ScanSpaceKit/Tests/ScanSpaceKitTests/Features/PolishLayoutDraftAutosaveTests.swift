import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// A draft store whose calls fail on demand and that counts them.
final class PolishThrowingDraftStore: LayoutDraftStoring {
    struct State {
        var loadError: (any Error)?
        var saveError: LayoutError?
        var loadCount = 0
        var saveCount = 0
        var deleteCount = 0
    }

    private let state: Mutex<State>

    init(loadError: (any Error)? = nil, saveError: LayoutError? = nil) {
        state = Mutex(State(loadError: loadError, saveError: saveError))
    }

    var snapshot: State { state.withLock { $0 } }

    func loadDraft(inScanFolder folder: URL) throws -> StoredLayoutDraft? {
        let error = state.withLock { state -> (any Error)? in
            state.loadCount += 1
            return state.loadError
        }
        if let error { throw error }
        return nil
    }

    func saveDraft(_ draft: StoredLayoutDraft, inScanFolder folder: URL) throws {
        try state.withLock { state in
            state.saveCount += 1
            if let error = state.saveError { throw error }
        }
    }

    func deleteDraft(inScanFolder folder: URL) throws {
        state.withLock { $0.deleteCount += 1 }
    }
}

/// An editor on a fake scan with an in-memory draft store.
@MainActor
struct PolishDraftEnvironment {
    let scan = ScanMeta.fixture("Flat", kind: .room)
    let scanStore: FakeScanStore
    let layoutStore = FurnitureFakeLayoutStore()
    let catalogStore = FurnitureFakeCatalogStore()
    let drafts = InMemoryLayoutDraftStore()
    let sofa = LayoutUITestSupport.sofa()
    let table = LayoutUITestSupport.table()

    init() {
        scanStore = FakeScanStore(scans: [scan])
        scanStore.update { $0.filesOnDisk = ["floorplan.json", "layouts"] }
        let sofa = self.sofa
        catalogStore.update { $0.items = [sofa] }
    }

    var folder: URL { scanStore.folderURL(id: scan.id, kind: .room) }
    var saveCount: Int { layoutStore.snapshot.savedLayouts.count }

    func storedPlan() -> FurnitureLayout {
        FurnitureLayout(name: "Plan", placements: [placement(1, item: sofa, x: 1, z: 1)])
    }

    func proposal() -> [FurniturePlacement] {
        [placement(20, item: table, x: 5, z: 1), placement(21, item: sofa, x: 2, z: 2)]
    }

    func placement(_ number: UInt8, item: FurnitureItem, x: Double, z: Double) -> FurniturePlacement {
        LayoutUITestSupport.placement(number, item: item, at: PlanPoint(x: x, z: z))
    }

    func makeEditor(
        window: Duration = .zero,
        draftStore: (any LayoutDraftStoring)? = nil
    ) -> LayoutEditorViewModel {
        LayoutEditorViewModel(
            scan: scan,
            plan: LayoutUITestSupport.twoRoomPlan(),
            store: scanStore,
            furniture: FurnitureTestSupport.services(
                catalogStore: catalogStore,
                builtInCatalog: FurnitureFakeBuiltInCatalog(items: [table]),
                layoutStore: layoutStore,
                draftStore: draftStore ?? drafts
            ),
            locale: LayoutUITestSupport.posix,
            lengthUnit: .cm,
            draftAutosaveWindow: window
        )
    }

    func loadedEditor(
        layouts: [FurnitureLayout] = [],
        window: Duration = .zero,
        draftStore: (any LayoutDraftStoring)? = nil
    ) async -> LayoutEditorViewModel {
        let folder = self.folder
        if !layouts.isEmpty { layoutStore.update { $0.layouts[folder] = layouts } }
        let editor = makeEditor(window: window, draftStore: draftStore)
        await editor.load()
        return editor
    }

    func storedDraft() throws -> StoredLayoutDraft? {
        try drafts.loadDraft(inScanFolder: folder)
    }
}

/// An immediate window and one that only a flush or the end of the draft ends.
private let polishDraftWindows: [Duration] = [.zero, .seconds(60)]

@MainActor
@Suite("LayoutEditorViewModel draft autosave")
struct PolishLayoutDraftAutosaveTests {
    let env = PolishDraftEnvironment()

    // MARK: Writing

    @Test func aZeroWindowWritesTheDraftAtOnce() async throws {
        let editor = await env.loadedEditor(layouts: [env.storedPlan()])

        editor.loadDraft(env.proposal())
        await editor.waitForPendingWrites()

        let stored = try #require(try env.storedDraft())
        #expect(env.drafts.saveCount == 1)
        #expect(stored.baseLayoutName == "Plan")
        #expect(stored.layout.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(env.saveCount == 0)
    }

    @Test func aDraftWithoutABaseLayoutIsStoredWithoutABaseName() async throws {
        let editor = await env.loadedEditor()

        editor.loadDraft(env.proposal())
        await editor.waitForPendingWrites()

        let stored = try #require(try env.storedDraft())
        #expect(stored.baseLayoutName == nil)
        #expect(stored.layout.name == LayoutLimits.defaultLayoutName)
    }

    @Test func editsInsideTheWindowAreWrittenOnceWithTheNewestPlacements() async throws {
        let editor = await env.loadedEditor(layouts: [env.storedPlan()], window: .seconds(60))
        editor.loadDraft(env.proposal())

        editor.select(placementID: RoomTestIDs.id(21))
        editor.nudgeSelected(dx: 0.1, dz: 0)
        editor.nudgeSelected(dx: 0.1, dz: 0)
        editor.rotateSelected(byDegrees: 90)
        #expect(env.drafts.saveCount == 0)
        await editor.waitForPendingWrites()

        #expect(env.drafts.saveCount == 1)
        let stored = try #require(try env.storedDraft())
        #expect(stored.layout.placements == editor.layout?.placements)
        let expectedRotation: Double = 90
        #expect(stored.layout.placements.last?.rotationDegrees == expectedRotation)
    }

    @Test func flushWritesAPendingAutosaveAtOnce() async throws {
        let editor = await env.loadedEditor(layouts: [env.storedPlan()], window: .seconds(60))
        editor.loadDraft(env.proposal())

        editor.flushDraftAutosave()
        await editor.waitForPendingWrites()

        #expect(env.drafts.saveCount == 1)
    }

    @Test func theWindowEndsOnItsOwn() async {
        let editor = await env.loadedEditor(layouts: [env.storedPlan()], window: .milliseconds(20))

        editor.loadDraft(env.proposal())
        let drafts = env.drafts
        let written = await PerfVMSupport.waitUntil { drafts.saveCount == 1 }

        #expect(written)
        await editor.waitForPendingWrites()
        #expect(env.drafts.saveCount == 1)
    }

    @Test func aStaleTimerNeverWrites() async {
        let editor = await env.loadedEditor(layouts: [env.storedPlan()], window: .milliseconds(30))
        editor.loadDraft(env.proposal())
        // The window is running, so there is a timer that could go stale.
        #expect(editor.draftAutosaveTimer != nil)

        editor.discardDraft()
        #expect(editor.draftAutosaveTimer == nil)
        await editor.waitForPendingWrites()
        // A margin only: the cancelled timer's sleep ends at once, and its token is stale.
        try? await Task.sleep(for: .milliseconds(150))
        await editor.waitForPendingWrites()

        #expect(env.drafts.saveCount == 0)
    }

    @Test func dragTicksDoNotWriteTheDraftButTheEndOfTheDragDoes() async {
        let editor = await env.loadedEditor(layouts: [env.storedPlan()])
        editor.loadDraft(env.proposal())
        await editor.waitForPendingWrites()
        let savesBefore = env.drafts.saveCount
        let transform = PlanLayout.ViewTransform(scale: 100, offset: .zero)

        #expect(editor.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 2)))
        for step in 1...10 {
            editor.drag(byViewTranslation: CGSize(width: Double(step) * 8, height: 0), transform: transform)
        }
        await editor.waitForPendingWrites()
        #expect(env.drafts.saveCount == savesBefore)

        editor.endDrag()
        await editor.waitForPendingWrites()
        #expect(env.drafts.saveCount == savesBefore + 1)
    }

    @Test func aFailingAutosaveShowsNoError() async {
        let failing = PolishThrowingDraftStore(saveError: .writeFailed("disk full"))
        let editor = await env.loadedEditor(layouts: [env.storedPlan()], draftStore: failing)

        editor.loadDraft(env.proposal())
        await editor.waitForPendingWrites()

        #expect(failing.snapshot.saveCount >= 1)
        #expect(editor.errorMessage == nil)
        #expect(editor.hasUnsavedDraft)
    }

    // MARK: A finished draft leaves no file

    func expectNoStoredDraft(window: Duration, _ end: (LayoutEditorViewModel) async -> Void) async throws {
        let editor = await env.loadedEditor(layouts: [env.storedPlan()], window: window)
        editor.loadDraft(env.proposal())
        await end(editor)
        await editor.waitForPendingWrites()
        try #require(!editor.hasUnsavedDraft)

        #expect(try env.storedDraft() == nil)
        #expect(env.drafts.deleteCount >= 1)
    }

    @Test(arguments: polishDraftWindows)
    func savingTheDraftRemovesTheFile(window: Duration) async throws {
        try await expectNoStoredDraft(window: window) { editor in
            #expect(await editor.saveDraft(confirmedOverwrite: true))
        }
    }

    @Test(arguments: polishDraftWindows)
    func savingTheDraftAsANewLayoutRemovesTheFile(window: Duration) async throws {
        try await expectNoStoredDraft(window: window) { editor in
            #expect(await editor.saveDraftAsNewLayout(named: "Other"))
        }
    }

    @Test(arguments: polishDraftWindows)
    func applyingPlacementsRemovesTheFile(window: Duration) async throws {
        let placements = env.proposal()
        try await expectNoStoredDraft(window: window) { editor in
            #expect(await editor.applyPlacements(placements, confirmedOverwrite: true))
        }
    }

    @Test(arguments: polishDraftWindows)
    func discardingTheDraftRemovesTheFile(window: Duration) async throws {
        try await expectNoStoredDraft(window: window) { editor in
            editor.discardDraft()
        }
    }

    @Test func aPendingAutosaveIsNotWrittenAfterTheDraftEnded() async throws {
        let editor = await env.loadedEditor(layouts: [env.storedPlan()], window: .seconds(60))
        editor.loadDraft(env.proposal())

        #expect(await editor.saveDraft(confirmedOverwrite: true))
        await editor.waitForPendingWrites()

        #expect(env.drafts.saveCount == 0)
        #expect(try env.storedDraft() == nil)
    }

    // MARK: Restoring

    func storeDraftFromAnEarlierRun(base: String?, placements: [FurniturePlacement]) throws {
        let stored = StoredLayoutDraft(
            baseLayoutName: base,
            layout: FurnitureLayout(name: base ?? "Layout", placements: placements)
        )
        try env.drafts.saveDraft(stored, inScanFolder: env.folder)
    }

    @Test func aNewEditorOnTheSameFolderPublishesTheStoredDraft() async throws {
        let first = await env.loadedEditor(layouts: [env.storedPlan()])
        first.loadDraft(env.proposal())
        await first.waitForPendingWrites()

        let second = await env.loadedEditor()

        let pending = try #require(second.pendingDraftRestore)
        #expect(pending.baseLayoutName == "Plan")
        #expect(pending.layout.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(!second.hasUnsavedDraft)
        #expect(second.layout?.placements.map(\.id) == [RoomTestIDs.id(1)])
    }

    @Test func restoreReopensTheBaseLayoutInDraftMode() async throws {
        try storeDraftFromAnEarlierRun(base: "Plan", placements: env.proposal())
        let alpha = FurnitureLayout(name: "Alpha")
        let editor = await env.loadedEditor(layouts: [alpha, env.storedPlan()])
        #expect(editor.layout?.name == "Alpha")
        let savesBefore = env.saveCount

        let restored = await editor.restorePendingDraft()

        #expect(restored)
        #expect(editor.pendingDraftRestore == nil)
        #expect(editor.hasUnsavedDraft)
        #expect(editor.layout?.name == "Plan")
        #expect(editor.unsavedDraft?.savedLayout == env.storedPlan())
        #expect(editor.layout?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(env.saveCount == savesBefore)
        #expect(env.storedLayoutNamed("Plan") == env.storedPlan())
    }

    @Test func restoreWhenTheBaseLayoutIsAlreadyOpen() async throws {
        try storeDraftFromAnEarlierRun(base: "Plan", placements: env.proposal())
        let editor = await env.loadedEditor(layouts: [env.storedPlan()])

        #expect(await editor.restorePendingDraft())

        #expect(editor.layout?.name == "Plan")
        #expect(editor.unsavedDraft?.savedLayout == env.storedPlan())
        #expect(editor.layout?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(env.saveCount == 0)
    }

    @Test func restoreWhenTheBaseLayoutNoLongerExistsUsesTheOpenLayout() async throws {
        try storeDraftFromAnEarlierRun(base: "Gone", placements: env.proposal())
        let editor = await env.loadedEditor(layouts: [env.storedPlan()])

        #expect(await editor.restorePendingDraft())

        #expect(editor.layout?.name == "Plan")
        #expect(editor.unsavedDraft?.savedLayout?.name == "Plan")
        #expect(editor.layout?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(env.saveCount == 0)
    }

    @Test func restoreInARoomWithoutLayoutsStartsANewDraft() async throws {
        try storeDraftFromAnEarlierRun(base: nil, placements: env.proposal())
        let editor = await env.loadedEditor()

        #expect(await editor.restorePendingDraft())

        #expect(editor.unsavedDraft == LayoutEditorViewModel.UnsavedDraft(savedLayout: nil))
        #expect(editor.layout?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(env.saveCount == 0)
    }

    @Test func restoreKeepsPlacementsOfCatalogItemsThatNoLongerExist() async throws {
        let ghost = FurnitureTestSupport.item(name: "Gone")
        let ghostPlacement = env.placement(30, item: ghost, x: 1, z: 1)
        try storeDraftFromAnEarlierRun(base: "Plan", placements: env.proposal() + [ghostPlacement])
        let editor = await env.loadedEditor(layouts: [env.storedPlan()])

        #expect(await editor.restorePendingDraft())

        #expect(editor.layout?.placements.contains { $0.id == RoomTestIDs.id(30) } == true)
        #expect(editor.resolution.missing.map(\.id) == [RoomTestIDs.id(30)])
    }

    @Test func restoreWithNothingPendingDoesNothing() async {
        let editor = await env.loadedEditor(layouts: [env.storedPlan()])

        #expect(await editor.restorePendingDraft() == false)
        #expect(!editor.hasUnsavedDraft)
    }

    @Test func aRestoredDraftIsAutosavedAgain() async throws {
        try storeDraftFromAnEarlierRun(base: "Plan", placements: env.proposal())
        let editor = await env.loadedEditor(layouts: [env.storedPlan()])
        let savesBefore = env.drafts.saveCount

        #expect(await editor.restorePendingDraft())
        await editor.waitForPendingWrites()

        #expect(env.drafts.saveCount == savesBefore + 1)
        #expect(try env.storedDraft()?.layout.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
    }

    // MARK: Discarding and unusable files

    @Test func discardingThePendingDraftRemovesTheFile() async throws {
        try storeDraftFromAnEarlierRun(base: "Plan", placements: env.proposal())
        let editor = await env.loadedEditor(layouts: [env.storedPlan()])
        #expect(editor.pendingDraftRestore != nil)

        await editor.discardPendingDraft()

        #expect(editor.pendingDraftRestore == nil)
        #expect(try env.storedDraft() == nil)
        let next = await env.loadedEditor()
        #expect(next.pendingDraftRestore == nil)
    }

    @Test func aDamagedDraftIsRemovedNotOffered() async {
        let broken = PolishThrowingDraftStore(loadError: LayoutError.unreadable("damaged"))
        let editor = await env.loadedEditor(layouts: [env.storedPlan()], draftStore: broken)
        await editor.waitForPendingWrites()

        #expect(editor.pendingDraftRestore == nil)
        #expect(broken.snapshot.deleteCount == 1)
        #expect(editor.errorMessage == nil)
    }

    @Test func aDraftFromANewerAppVersionIsKeptNotOffered() async {
        let newerVersion = StoredLayoutDraft.currentSchemaVersion + 1
        let newer = PolishThrowingDraftStore(loadError: LayoutError.unsupportedSchemaVersion(newerVersion))
        let editor = await env.loadedEditor(layouts: [env.storedPlan()], draftStore: newer)
        await editor.waitForPendingWrites()

        #expect(editor.pendingDraftRestore == nil)
        #expect(newer.snapshot.loadCount == 1)
        #expect(newer.snapshot.deleteCount == 0)
        #expect(editor.errorMessage == nil)
    }

    @Test func aDraftThatCouldNotBeReadJustNowIsKeptNotOffered() async {
        let failing = PolishThrowingDraftStore(loadError: CocoaError(.fileReadNoPermission))
        let editor = await env.loadedEditor(layouts: [env.storedPlan()], draftStore: failing)
        await editor.waitForPendingWrites()

        #expect(editor.pendingDraftRestore == nil)
        #expect(failing.snapshot.loadCount == 1)
        #expect(failing.snapshot.deleteCount == 0)
        #expect(editor.errorMessage == nil)
    }

    @Test func aNewDraftReplacesAKeptUnreadableOne() async {
        let newerVersion = StoredLayoutDraft.currentSchemaVersion + 1
        let newer = PolishThrowingDraftStore(loadError: LayoutError.unsupportedSchemaVersion(newerVersion))
        let editor = await env.loadedEditor(layouts: [env.storedPlan()], draftStore: newer)

        editor.loadDraft(env.proposal())
        await editor.waitForPendingWrites()

        #expect(newer.snapshot.saveCount == 1)
        #expect(newer.snapshot.deleteCount == 0)
    }

    @Test func anEmptyStoredDraftIsRemovedNotOffered() async throws {
        try storeDraftFromAnEarlierRun(base: "Plan", placements: [])

        let editor = await env.loadedEditor(layouts: [env.storedPlan()])
        await editor.waitForPendingWrites()

        #expect(editor.pendingDraftRestore == nil)
        #expect(try env.storedDraft() == nil)
    }

    @Test func theStoredDraftIsLookedForOncePerEditor() async throws {
        let counting = PolishThrowingDraftStore()
        let editor = await env.loadedEditor(layouts: [env.storedPlan()], draftStore: counting)

        await editor.load()
        await editor.checkForStoredDraft()

        #expect(counting.snapshot.loadCount == 1)
    }

    @Test func loadingANewDraftClearsThePendingRestore() async throws {
        try storeDraftFromAnEarlierRun(base: "Plan", placements: env.proposal())
        let editor = await env.loadedEditor(layouts: [env.storedPlan()])
        #expect(editor.pendingDraftRestore != nil)
        let newer = [env.placement(40, item: env.sofa, x: 2, z: 2)]

        editor.loadDraft(newer)
        await editor.waitForPendingWrites()

        #expect(editor.pendingDraftRestore == nil)
        #expect(try env.storedDraft()?.layout.placements.map(\.id) == [RoomTestIDs.id(40)])
    }

    @Test func noDraftIsOfferedWhileOneIsOpen() async throws {
        let editor = await env.loadedEditor(layouts: [env.storedPlan()])
        editor.loadDraft(env.proposal())
        await editor.waitForPendingWrites()

        await editor.checkForStoredDraft()

        #expect(editor.pendingDraftRestore == nil)
    }

    // MARK: Disabled store

    @Test func withTheDisabledStoreNothingIsScheduledOrPending() async {
        let folder = env.folder
        env.layoutStore.update { $0.layouts[folder] = [env.storedPlan()] }
        let editor = LayoutEditorViewModel(
            scan: env.scan,
            plan: LayoutUITestSupport.twoRoomPlan(),
            store: env.scanStore,
            furniture: FurnitureTestSupport.services(
                catalogStore: env.catalogStore,
                layoutStore: env.layoutStore
            ),
            locale: LayoutUITestSupport.posix,
            lengthUnit: .cm,
            draftAutosaveWindow: .seconds(60)
        )
        await editor.load()

        editor.loadDraft(env.proposal())
        await editor.waitForPendingWrites()
        editor.discardDraft()
        await editor.waitForPendingWrites()

        #expect(!editor.isDraftAutosaveEnabled)
        #expect(editor.draftAutosaveTimer == nil)
        #expect(editor.pendingDraftRestore == nil)
        #expect(env.drafts.saveCount == 0)
        #expect(env.drafts.deleteCount == 0)
    }

    // MARK: A base layout that cannot be read

    @Test func restoreOverAnUnreadableBaseLayoutNeverTargetsTheOpenOne() async throws {
        try storeDraftFromAnEarlierRun(base: "Plan", placements: env.proposal())
        let alpha = FurnitureLayout(name: "Alpha", placements: [env.placement(1, item: env.sofa, x: 1, z: 1)])
        let editor = await env.loadedEditor(layouts: [alpha, env.storedPlan()])
        #expect(editor.layout?.name == "Alpha")
        env.layoutStore.update { $0.loadError = .unreadable("Damaged.") }

        #expect(await editor.restorePendingDraft())

        #expect(editor.errorMessage != nil)
        #expect(editor.unsavedDraft == LayoutEditorViewModel.UnsavedDraft(savedLayout: nil))
        #expect(editor.layout?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(await editor.saveDraft(confirmedOverwrite: true))
        await editor.waitForPendingWrites()
        #expect(env.storedLayoutNamed("Alpha") == alpha)
        #expect(env.storedLayoutNamed("Plan") == env.storedPlan())
    }
}

extension PolishDraftEnvironment {
    func storedLayoutNamed(_ name: String) -> FurnitureLayout? {
        layoutStore.snapshot.layouts[folder]?.first { $0.name == name }
    }
}

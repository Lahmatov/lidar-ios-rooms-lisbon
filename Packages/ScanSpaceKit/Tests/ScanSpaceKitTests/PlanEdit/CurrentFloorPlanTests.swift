import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("CurrentFloorPlan")
struct CurrentFloorPlanTests {
    typealias Fixtures = PlanEditPersistenceFixtures

    private struct ReadFailure: Error {}

    private let folder = URL(filePath: "/tmp/current-floor-plan-tests", directoryHint: .isDirectory)

    private func resolve(_ edit: Result<PlanEditDocument?, any Error>) -> CurrentFloorPlan {
        CurrentPlanResolver.resolve(scanned: Fixtures.scan, edit: edit)
    }

    @Test func withoutAFileTheScanIsCurrent() {
        let current = resolve(.success(nil))
        #expect(current.plan == Fixtures.scan)
        #expect(current.edit == nil)
        #expect(current.notice == nil)
        #expect(current.canEdit)
        #expect(!current.isChangedFromScan)
        #expect(current.editState == PlanEditState(plan: Fixtures.scan))
    }

    @Test func anEditOfTheSameScanIsCurrentWithoutNotice() {
        let current = resolve(.success(Fixtures.document))
        #expect(current.plan == Fixtures.edited)
        #expect(current.scanned == Fixtures.scan)
        #expect(current.notice == nil)
        #expect(current.isChangedFromScan)
        #expect(current.editState == Fixtures.document.state)
    }

    @Test func anEditOfAnOlderScanStaysCurrentWithANotice() {
        var document = Fixtures.document
        document.scanFingerprint = "0000000000000000"
        let current = resolve(.success(document))
        #expect(current.plan == Fixtures.edited)
        #expect(current.notice == .scanChangedSinceEdit)
        #expect(current.canEdit)
    }

    @Test func unreadableAndNewerFilesShowTheScanAndBlockEditing() {
        let damaged = resolve(.failure(PlanEditError.unreadable("Damaged.")))
        let newer = resolve(.failure(PlanEditError.unsupportedSchemaVersion(4)))
        #expect(damaged.notice == .editUnreadable("Damaged."))
        #expect(newer.notice == .editFromNewerVersion(4))
        #expect(damaged.plan == Fixtures.scan)
        #expect(newer.plan == Fixtures.scan)
        #expect(!damaged.canEdit)
        #expect(!newer.canEdit)
    }

    @Test func anotherReadErrorIsTemporary() {
        let current = resolve(.failure(ReadFailure()))
        var isTemporary = false
        if case .editTemporarilyUnavailable? = current.notice { isTemporary = true }
        #expect(isTemporary)
        #expect(!current.canEdit)
        #expect(current.plan == Fixtures.scan)
    }

    @Test func aLockAloneCountsAsChanged() {
        let state = PlanEditState(
            plan: Fixtures.scan,
            locks: [WallLengthLock(wallID: RoomTestIDs.northWall, lengthMeters: 4)]
        )
        let current = CurrentFloorPlan(scanned: Fixtures.scan).replacingEdit(with: state)
        #expect(current.edit != nil)
        #expect(current.isChangedFromScan)
    }

    @Test func replacingTheEditWithTheScanRemovesItAndTheOldScanNotice() {
        let old = CurrentFloorPlan(scanned: Fixtures.scan, edit: Fixtures.document, notice: .scanChangedSinceEdit)
        let reset = old.replacingEdit(with: PlanEditState(plan: Fixtures.scan))
        #expect(reset.edit == nil)
        #expect(reset.notice == nil)
        #expect(reset.plan == Fixtures.scan)
    }

    // MARK: Loader

    @Test func theLoaderStillThrowsForAMissingScan() {
        let loader = CurrentFloorPlanLoader(
            floorPlanStore: RoomFakeFloorPlanStore(), planEditStore: InMemoryPlanEditStore()
        )
        #expect(throws: FloorPlanError.missing) {
            try loader.loadCurrentPlan(inScanFolder: folder)
        }
    }

    @Test func theLoaderDoesNotThrowForADamagedEdit() throws {
        let edits = InMemoryPlanEditStore()
        edits.setUnreadable(.unreadable("Damaged."), inScanFolder: folder)
        let loader = CurrentFloorPlanLoader(
            floorPlanStore: RoomFakeFloorPlanStore(plans: [folder: Fixtures.scan]), planEditStore: edits
        )
        let current = try loader.loadCurrentPlan(inScanFolder: folder)
        #expect(current.plan == Fixtures.scan)
        #expect(current.notice == .editUnreadable("Damaged."))
    }
}

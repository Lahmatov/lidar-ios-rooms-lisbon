import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

@MainActor
private final class FinishesScanLog {
    var metas: [ScanMeta] = []
}

/// `FinishesStoring` whose first save blocks until `releaseFirstSave()` is called; loads
/// and later saves go straight to the in-memory store. Lets a test edit while a save runs.
///
/// `saveFinishes` is synchronous and runs on a GCD thread inside `BlockingWork.run`, so a
/// bounded semaphore wait there is fine. A test must check `firstSaveTimedOut`.
private final class FinishesGatedStore: FinishesStoring {
    /// How long the first save waits for `releaseFirstSave()` before it gives up.
    private static let gateTimeoutSeconds = 10

    let inner = InMemoryFinishesStore()
    private let startedSaves = Mutex(0)
    private let timedOut = Mutex(false)
    private let gate = DispatchSemaphore(value: 0)

    /// Saves that were entered, finished or not.
    var startedSaveCount: Int { startedSaves.withLock { $0 } }
    /// `true` when the first save gave up waiting, so it was not held back by the gate.
    var firstSaveTimedOut: Bool { timedOut.withLock { $0 } }

    func releaseFirstSave() {
        gate.signal()
    }

    func loadFinishes(inScanFolder folder: URL) throws -> FinishesDocument? {
        try inner.loadFinishes(inScanFolder: folder)
    }

    func saveFinishes(_ document: FinishesDocument, inScanFolder folder: URL, overwrite: FinishesOverwrite) throws {
        let number = startedSaves.withLock { count -> Int in
            count += 1
            return count
        }
        // The deadline is computed per call, as in `RoomGatedFloorPlanStore`.
        if number == 1, gate.wait(timeout: .now() + .seconds(Self.gateTimeoutSeconds)) == .timedOut {
            timedOut.withLock { $0 = true }
        }
        try inner.saveFinishes(document, inScanFolder: folder, overwrite: overwrite)
    }
}

@MainActor
@Suite("FinishesEditorViewModel saving")
struct FinishesEditorSavingTests {
    let harness = FinishesHarness()

    @Test func rapidEditsAreSavedOnceAfterTheDelay() async {
        let model = await harness.loaded()
        model.setKind(.paint, for: .wallDefault)
        model.setKind(.plank, for: .floor)
        model.setKind(.paint, for: .ceiling)
        // With the debounce no write has been started, so this wait returns at once. Without
        // it the wait would run the queued save, and the count below would be 1.
        await model.waitForPendingWrites()
        #expect(harness.finishes.saveCount == 0)
        #expect(model.hasUnsavedChanges)

        harness.gate.open()
        let saved = await PerfVMSupport.waitUntil { harness.finishes.saveCount == 1 }
        await model.waitForPendingWrites()

        #expect(saved)
        #expect(harness.finishes.saveCount == 1)
        #expect(harness.stored == model.document)
        #expect(!model.hasUnsavedChanges)
    }

    @Test func flushSavesWithoutWaiting() async {
        let model = await harness.loaded()
        model.setKind(.plank, for: .floor)

        model.flush()
        await model.waitForPendingWrites()

        #expect(harness.finishes.saveCount == 1)
        #expect(PerfVMSupport.spanCount(.finishesSave, in: harness.monitor) == 1)
        harness.gate.open()
    }

    // The save that is running wrote the older document: the newer edit must still be
    // unsaved after it, and the next save in the chain must write it.
    @Test func anEditMadeWhileASaveRunsIsSavedAfterIt() async {
        let gated = FinishesGatedStore()
        let model = harness.model(finishesStore: gated)
        await model.load()

        model.setKind(.plank, for: .floor)
        model.flush()
        let started = await PerfVMSupport.waitUntil { gated.startedSaveCount == 1 }
        #expect(started)

        model.setKind(.paint, for: .ceiling)
        model.flush()
        #expect(model.hasUnsavedChanges)
        gated.releaseFirstSave()
        await model.waitForPendingWrites()
        harness.gate.open()

        #expect(!gated.firstSaveTimedOut)
        #expect(gated.inner.saveCount == 2)
        #expect(gated.inner.storedDocument(inScanFolder: harness.folder) == model.document)
        #expect(!model.hasUnsavedChanges)
    }

    @Test func saveErrorKeepsTheEditAndTheNextEditRetries() async {
        let model = await harness.loaded()
        harness.finishes.setSaveError(.writeFailed("Disk full."))
        model.setKind(.plank, for: .floor)
        model.flush()
        await model.waitForPendingWrites()

        #expect(model.saveError != nil)
        #expect(model.finish(for: .floor)?.kind == .plank)
        #expect(model.hasUnsavedChanges)

        harness.finishes.setSaveError(nil)
        model.setKind(.paint, for: .ceiling)
        model.flush()
        await model.waitForPendingWrites()

        #expect(model.saveError == nil)
        #expect(harness.stored == model.document)
        harness.gate.open()
    }

    @Test func flushRetriesAFailedSave() async {
        let model = await harness.loaded()
        harness.finishes.setSaveError(.writeFailed("Disk full."))
        model.setKind(.plank, for: .floor)
        model.flush()
        await model.waitForPendingWrites()

        harness.finishes.setSaveError(nil)
        await harness.finish(model)

        #expect(harness.finishes.saveCount == 1)
        #expect(harness.stored == model.document)
    }

    @Test func aFileThatBecameUnreadableIsNotReplaced() async {
        let model = await harness.loaded()
        harness.finishes.setUnreadable(.unsupportedSchemaVersion(9), inScanFolder: harness.folder)
        model.setKind(.plank, for: .floor)
        await harness.finish(model)

        #expect(harness.finishes.saveCount == 0)
        #expect(model.saveError != nil)
    }

    @Test func theFirstSaveSyncsTheFileList() async {
        let log = FinishesScanLog()
        let model = harness.model(onScanChanged: { log.metas.append($0) })
        await model.load()

        model.setKind(.plank, for: .floor)
        model.flush()
        await model.waitForPendingWrites()
        model.setKind(.paint, for: .ceiling)
        await harness.finish(model)

        #expect(harness.scanStore.snapshot.syncCalls.count == 1)
        #expect(log.metas.count == 1)
        #expect(model.scan.files.contains("finishes.json"))
    }
}

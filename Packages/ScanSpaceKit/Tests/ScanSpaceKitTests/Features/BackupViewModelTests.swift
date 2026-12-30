import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("BackupViewModel")
struct BackupViewModelTests {
    /// Counts `onDataReplaced` calls.
    @MainActor
    final class Counter {
        var value = 0
    }

    private let exporter = FakeBackupExporter()
    private let importer = FakeBackupImporter()
    private let replaced = Counter()
    private let archive = URL(filePath: "/tmp/in.zip")

    private func makeModel() -> BackupViewModel {
        let counter = replaced
        return BackupViewModel(exporter: exporter, importer: importer) { counter.value += 1 }
    }

    private func wait(_ condition: () -> Bool) async {
        let isReached = await PerfVMSupport.waitUntil(condition)
        #expect(isReached)
    }

    private func isReadyToImport(_ model: BackupViewModel) -> Bool {
        if case .readyToImport = model.state { return true }
        return false
    }

    private func isConfirming(_ model: BackupViewModel) -> Bool {
        if case .confirming = model.state { return true }
        return false
    }

    private func inspected(_ model: BackupViewModel) async {
        model.inspect(archiveAt: archive)
        await wait { isReadyToImport(model) }
    }

    // MARK: Export

    @Test("an export ends ready and saving it removes the temporary archive")
    func exportSuccess() async {
        let model = makeModel()
        model.startExport(.everything)
        await wait { model.state == .exportReady(BackupFakeData.exportResult) }
        #expect(model.exportScope == .everything)

        model.exportWasSaved()
        #expect(model.state == .idle)
        #expect(model.exportScope == nil)
        #expect(model.statusMessage == BackupTexts.exportSaved)
        await wait { exporter.removed == [BackupFakeData.exportResult] }
    }

    @Test("closing a finished export also removes the archive, without a saved message")
    func exportDismissed() async {
        let model = makeModel()
        model.startExport(.everything)
        await wait { model.state == .exportReady(BackupFakeData.exportResult) }
        model.exportWasDismissed()
        #expect(model.statusMessage == nil)
        await wait { exporter.removed.count == 1 }
    }

    @Test("a failed export shows the error's own text")
    func exportFailure() async {
        let error = BackupError.sourceUnreadable("Gone.")
        exporter.fail(with: error)
        let model = makeModel()
        model.startExport(.everything)
        await wait { model.state == .failed(error.errorDescription ?? "") }
        model.dismissResult()
        #expect(model.state == .idle)
    }

    @Test("a cancelled export returns to idle silently")
    func exportCancel() async {
        exporter.gate.close()
        let model = makeModel()
        model.startExport(.everything)
        await wait { exporter.scopes.count == 1 }
        model.cancel()
        await wait { model.state == .idle }
        #expect(model.exportScope == nil)
    }

    @Test("an export that finishes despite a cancel is thrown away")
    func exportFinishesAfterCancel() async {
        exporter.gate.close()
        exporter.ignoreCancellation()
        let model = makeModel()
        model.startExport(.everything)
        await wait { exporter.scopes.count == 1 }
        model.cancel()
        #expect(model.isCancelling)
        exporter.gate.open()
        await wait { model.state == .idle }
        #expect(exporter.removed == [BackupFakeData.exportResult])
    }

    @Test("only one operation runs at a time")
    func oneAtATime() async {
        exporter.gate.close()
        let model = makeModel()
        model.startExport(.everything)
        await wait { exporter.scopes.count == 1 }
        model.startExport(.scan(id: UUID(), kind: .room))
        model.inspect(archiveAt: archive)
        // Both are refused at once: a start would change these before any task runs.
        #expect(model.exportScope == .everything)
        #expect(model.state == .exporting(BackupProgress(phase: .preparing)))

        exporter.gate.open()
        await wait { model.state == .exportReady(BackupFakeData.exportResult) }
        #expect(exporter.scopes == [.everything])
        #expect(importer.inspected.isEmpty)
    }

    @Test("a late progress callback of a cancelled run is ignored")
    func lateProgress() async {
        exporter.gate.close()
        let model = makeModel()
        model.startExport(.everything)
        await wait { exporter.handlers.count == 1 }
        model.cancel()
        await wait { model.state == .idle }

        model.startExport(.everything)
        await wait { exporter.handlers.count == 2 }
        let stale = BackupProgress(phase: .copying, completedBytes: 99, totalBytes: 100)
        let current = BackupProgress(phase: .copying, completedBytes: 5, totalBytes: 100)
        exporter.handlers[1](current)
        await wait { model.state == .exporting(current) }
        // The stale report arrives last: without the run check it would win.
        exporter.handlers[0](stale)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(model.state == .exporting(current))
        model.cancel()
        await wait { model.state == .idle }
    }

    @Test("the estimate is read, and a failure leaves it unavailable")
    func estimate() async {
        let model = makeModel()
        await model.refreshEstimate()
        #expect(model.estimate == BackupEstimate(fileCount: 4, totalBytes: 2_000_000))
        exporter.fail(with: .sourceUnreadable("Gone."))
        await model.refreshEstimate()
        #expect(model.estimate == nil)
        #expect(model.isEstimateUnavailable)
    }

    // MARK: Import

    @Test("inspect, merge and confirm finish and report replaced data exactly once")
    func mergeImport() async {
        let model = makeModel()
        await inspected(model)
        #expect(!model.isRestoring)

        model.chooseMode(.merge)
        #expect(model.isRestoring)
        await wait { isConfirming(model) }
        #expect(model.isRestoring)
        #expect(replaced.value == 0)

        model.confirmImport()
        model.confirmImport()
        await wait { model.state == .finished(BackupImportPlan(mode: .merge, scansAdded: 2)) }
        #expect(replaced.value == 1)
        #expect(importer.committed.count == 1)
        #expect(model.importCount == 1)
        #expect(!model.isRestoring)

        model.closeImport()
        #expect(model.state == .idle)
    }

    @Test("replace all needs the confirmation first")
    func replaceAllNeedsConfirmation() async {
        let model = makeModel()
        await inspected(model)

        model.chooseMode(.replaceAll)
        #expect(model.isConfirmingReplaceAll)
        #expect(isReadyToImport(model))
        #expect(importer.preparedModes.isEmpty)

        model.cancelReplaceAll()
        #expect(!model.isConfirmingReplaceAll)

        model.confirmReplaceAll()
        model.chooseMode(.replaceAll)
        await wait { isConfirming(model) }
        #expect(importer.preparedModes == [.replaceAll])
    }

    @Test("a single-scan archive never offers replace all")
    func singleScanNeverReplaces() async {
        importer.setSummary(BackupFakeData.summary(scope: .singleScan))
        let model = makeModel()
        await inspected(model)
        #expect(!model.canReplaceAll)
        model.confirmReplaceAll()
        model.chooseMode(.replaceAll)
        #expect(!model.isConfirmingReplaceAll)
        #expect(isReadyToImport(model))
        #expect(importer.preparedModes.isEmpty)
    }

    @Test("discarding removes the prepared import and keeps restoring until it is gone")
    func discard() async {
        let model = makeModel()
        await inspected(model)
        model.chooseMode(.merge)
        await wait { isConfirming(model) }
        importer.discardGate.close()
        model.discardImport()
        #expect(model.state == .discarding)
        #expect(model.isRestoring)
        importer.discardGate.open()
        await wait { model.state == .idle }
        #expect(importer.discarded.count == 1)
        #expect(!model.isRestoring)
        #expect(replaced.value == 0)
    }

    @Test("cancelling the preparation returns to idle silently")
    func cancelPrepare() async {
        importer.prepareGate.close()
        let model = makeModel()
        await inspected(model)
        model.chooseMode(.merge)
        await wait { importer.preparedModes.count == 1 }
        model.closeImport()
        await wait { model.state == .idle }
        #expect(!model.isRestoring)
    }

    @Test("a preparation that finishes despite a cancel is discarded")
    func prepareFinishesAfterCancel() async {
        importer.prepareGate.close()
        importer.ignoreCancellation()
        let model = makeModel()
        await inspected(model)
        model.chooseMode(.merge)
        await wait { importer.preparedModes.count == 1 }
        model.cancel()
        #expect(model.isRestoring)
        importer.prepareGate.open()
        await wait { model.state == .idle }
        #expect(importer.discarded.count == 1)
    }

    @Test("inspect, prepare and commit failures show the error's own text")
    func importFailures() async {
        let model = makeModel()
        let notBackup = BackupError.notABackup("Nope.")
        importer.failInspect(with: notBackup)
        model.inspect(archiveAt: archive)
        await wait { model.state == .failed(notBackup.errorDescription ?? "") }
        #expect(model.showsImport)

        importer.failInspect(with: nil)
        importer.failPrepare(with: .compressedEntry)
        await inspected(model)
        model.chooseMode(.merge)
        await wait { model.state == .failed(BackupError.compressedEntry.errorDescription ?? "") }
        #expect(!model.isRestoring)

        importer.failPrepare(with: nil)
        importer.failCommit(with: .writeFailed("Full."))
        await inspected(model)
        model.chooseMode(.merge)
        await wait { isConfirming(model) }
        model.confirmImport()
        await wait { model.state == .failed(BackupError.writeFailed("Full.").errorDescription ?? "") }
        #expect(replaced.value == 0)
        #expect(!model.isRestoring)
        // Nothing is left to repair, so the next operation may start.
        #expect(!model.needsRestart)
        #expect(model.canStart)
    }

    @Test("a commit can be neither cancelled, closed nor discarded")
    func commitCannotBeInterrupted() async {
        importer.commitGate.close()
        let model = makeModel()
        await inspected(model)
        model.chooseMode(.merge)
        await wait { isConfirming(model) }
        model.confirmImport()

        model.cancel()
        model.closeImport()
        model.discardImport()
        #expect(model.state == .committing)
        #expect(model.isBusy)
        #expect(model.isRestoring)
        #expect(!model.isCancelling)
        #expect(!model.canStart)

        importer.commitGate.open()
        await wait { model.state == .finished(BackupImportPlan(mode: .merge, scansAdded: 2)) }
        #expect(importer.discarded.isEmpty)
        #expect(replaced.value == 1)
    }

    @Test("a commit that leaves a repair for the next launch stops everything until then")
    func failedCommitNeedsRestart() async {
        importer.failCommit(with: .writeFailed("Halfway."))
        importer.setInterrupted(true)
        let model = makeModel()
        await inspected(model)
        model.chooseMode(.merge)
        await wait { isConfirming(model) }
        model.confirmImport()
        await wait { model.state == .failed(BackupError.writeFailed("Halfway.").errorDescription ?? "") }

        #expect(model.needsRestart)
        #expect(!model.canStart)
        #expect(model.statusMessage == BackupTexts.restartMessage)
        #expect(replaced.value == 0)
        #expect(importer.discarded.isEmpty)

        model.closeImport()
        #expect(model.state == .idle)
        model.startExport(.everything)
        model.inspect(archiveAt: archive)
        #expect(model.state == .idle)
        #expect(model.needsRestart)
        #expect(model.statusMessage == BackupTexts.restartMessage)
    }

    @Test("closing the window while the archive is read returns to idle silently")
    func cancelInspect() async {
        importer.inspectGate.close()
        let model = makeModel()
        model.inspect(archiveAt: archive)
        await wait { importer.inspected.count == 1 }
        #expect(model.showsImport)
        model.closeImport()
        await wait { model.state == .idle }
        #expect(!model.showsImport)
        #expect(!model.isCancelling)
    }

    @Test("an inspection that finishes despite a cancel is thrown away")
    func inspectFinishesAfterCancel() async {
        importer.inspectGate.close()
        importer.ignoreCancellation()
        let model = makeModel()
        model.inspect(archiveAt: archive)
        await wait { importer.inspected.count == 1 }
        model.closeImport()
        #expect(model.isCancelling)
        #expect(model.state == .inspecting)
        importer.inspectGate.open()
        await wait { model.state == .idle }
        #expect(!model.showsImport)
    }

    @Test("a file picker failure is shown as an import error")
    func pickerFailure() {
        let model = makeModel()
        model.importPickerFailed(BackupError.readFailed("Offline."))
        #expect(model.state == .failed(BackupError.readFailed("Offline.").errorDescription ?? ""))
        #expect(model.showsImport)
    }
}

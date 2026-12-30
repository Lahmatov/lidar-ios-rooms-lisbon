import Foundation
import Synchronization
@testable import ScanSpaceKit

/// Holds a fake backup operation until the test opens it.
final class BackupFakeGate: Sendable {
    private let closed = Mutex(false)

    var isClosed: Bool { closed.withLock { $0 } }

    func close() { closed.withLock { $0 = true } }
    func open() { closed.withLock { $0 = false } }

    /// Waits while the gate is closed.
    /// - Parameter honoursCancellation: `true` throws `BackupError.cancelled` once the task
    ///   is cancelled, as the real engine does.
    func wait(honoursCancellation: Bool) async throws {
        while isClosed {
            if honoursCancellation, Task.isCancelled { throw BackupError.cancelled }
            // Detached: a sleep in a cancelled task would return at once and spin.
            await Task.detached { try? await Task.sleep(for: .milliseconds(2)) }.value
        }
        if honoursCancellation, Task.isCancelled { throw BackupError.cancelled }
    }
}

enum BackupFakeData {
    static func summary(scope: BackupScopeKind = .everything) -> BackupArchiveSummary {
        BackupArchiveSummary(
            formatVersion: 1, appVersion: "0.1.0 (1)", createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            scope: scope, objectScanCount: 3, roomScanCount: 12, layoutCount: 5, furnitureModelCount: 2,
            catalogItemCount: 40, includesSettings: scope == .everything, fileCount: 90, totalBytes: 1_200_000_000
        )
    }

    static let exportResult = BackupExportResult(
        archiveURL: URL(filePath: "/tmp/BackupExport-fake/ScanSpace-Backup.zip"), summary: summary()
    )
}

final class FakeBackupExporter: BackupExporting {
    struct State {
        var scopes: [BackupScope] = []
        var removed: [BackupExportResult] = []
        var handlers: [BackupProgressHandler] = []
        var failure: BackupError?
        var honoursCancellation = true
    }

    let gate = BackupFakeGate()
    private let state = Mutex(State())

    var scopes: [BackupScope] { state.withLock { $0.scopes } }
    var removed: [BackupExportResult] { state.withLock { $0.removed } }
    var handlers: [BackupProgressHandler] { state.withLock { $0.handlers } }

    func fail(with error: BackupError?) { state.withLock { $0.failure = error } }
    func ignoreCancellation() { state.withLock { $0.honoursCancellation = false } }

    func estimate(_ scope: BackupScope) async throws -> BackupEstimate {
        if let failure = state.withLock({ $0.failure }) { throw failure }
        return BackupEstimate(fileCount: 4, totalBytes: 2_000_000)
    }

    func export(_ scope: BackupScope, progress: @escaping BackupProgressHandler) async throws -> BackupExportResult {
        let honours = state.withLock { state -> Bool in
            state.scopes.append(scope)
            state.handlers.append(progress)
            return state.honoursCancellation
        }
        try await gate.wait(honoursCancellation: honours)
        if let failure = state.withLock({ $0.failure }) { throw failure }
        return BackupFakeData.exportResult
    }

    func removeExportedArchive(_ result: BackupExportResult) async {
        state.withLock { $0.removed.append(result) }
    }

    func removeStaleExports() {}
}

final class FakeBackupImporter: BackupImporting {
    struct State {
        var summary = BackupFakeData.summary()
        var inspected: [URL] = []
        var preparedModes: [BackupImportMode] = []
        var committed: [PreparedBackupImport] = []
        var discarded: [PreparedBackupImport] = []
        var inspectFailure: BackupError?
        var prepareFailure: BackupError?
        var commitFailure: BackupError?
        var honoursCancellation = true
        var isInterrupted = false
    }

    let inspectGate = BackupFakeGate()
    let prepareGate = BackupFakeGate()
    let commitGate = BackupFakeGate()
    let discardGate = BackupFakeGate()
    private let state = Mutex(State())

    var inspected: [URL] { state.withLock { $0.inspected } }
    var preparedModes: [BackupImportMode] { state.withLock { $0.preparedModes } }
    var committed: [PreparedBackupImport] { state.withLock { $0.committed } }
    var discarded: [PreparedBackupImport] { state.withLock { $0.discarded } }

    func setSummary(_ summary: BackupArchiveSummary) { state.withLock { $0.summary = summary } }
    func failInspect(with error: BackupError?) { state.withLock { $0.inspectFailure = error } }
    func failPrepare(with error: BackupError?) { state.withLock { $0.prepareFailure = error } }
    func failCommit(with error: BackupError?) { state.withLock { $0.commitFailure = error } }
    func ignoreCancellation() { state.withLock { $0.honoursCancellation = false } }
    /// What `hasInterruptedImport` answers: a journal or staged files are left.
    func setInterrupted(_ isInterrupted: Bool) { state.withLock { $0.isInterrupted = isInterrupted } }

    func inspect(archiveAt url: URL) async throws -> BackupArchiveSummary {
        let (summary, failure, honours) = state.withLock { state -> (BackupArchiveSummary, BackupError?, Bool) in
            state.inspected.append(url)
            return (state.summary, state.inspectFailure, state.honoursCancellation)
        }
        try await inspectGate.wait(honoursCancellation: honours)
        if let failure { throw failure }
        return summary
    }

    func prepareImport(
        archiveAt url: URL,
        mode: BackupImportMode,
        progress: @escaping BackupProgressHandler
    ) async throws -> PreparedBackupImport {
        let (summary, failure, honours) = state.withLock { state -> (BackupArchiveSummary, BackupError?, Bool) in
            state.preparedModes.append(mode)
            return (state.summary, state.prepareFailure, state.honoursCancellation)
        }
        try await prepareGate.wait(honoursCancellation: honours)
        if let failure { throw failure }
        return PreparedBackupImport(id: UUID(), summary: summary, plan: BackupImportPlan(mode: mode, scansAdded: 2))
    }

    func commit(_ prepared: PreparedBackupImport) async throws -> BackupImportPlan {
        try await commitGate.wait(honoursCancellation: false)
        let failure = state.withLock { state -> BackupError? in
            state.committed.append(prepared)
            return state.commitFailure
        }
        if let failure { throw failure }
        return prepared.plan
    }

    func discard(_ prepared: PreparedBackupImport) async {
        try? await discardGate.wait(honoursCancellation: false)
        state.withLock { $0.discarded.append(prepared) }
    }

    var hasInterruptedImport: Bool { state.withLock { $0.isInterrupted } }

    func recoverInterruptedImport() -> BackupRecoveryOutcome { .nothingToDo }
}

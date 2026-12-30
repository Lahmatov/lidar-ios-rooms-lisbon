import Foundation
import Observation

/// Backup and restore (Phase 10): one operation at a time, for the Settings page and the
/// scan lists. The import half is in `BackupViewModel+Import.swift`.
///
/// Cancelling keeps the state until the engine's call has returned, so a second operation
/// never runs beside one that is still cleaning up.
@MainActor
@Observable
public final class BackupViewModel {
    public enum State: Equatable, Sendable {
        case idle
        case exporting(BackupProgress)
        case exportReady(BackupExportResult)
        case inspecting
        case readyToImport(BackupArchiveSummary)
        case preparing(BackupProgress, BackupImportMode)
        case confirming(PreparedBackupImport)
        case discarding
        case committing
        case finished(BackupImportPlan)
        case failed(String)
    }

    public internal(set) var state: State = .idle {
        didSet { updateIsRestoring() }
    }

    /// `true` from the start of the preparation until the commit or discard has finished:
    /// the app hides the data tabs meanwhile. Stored, so it changes only when it flips.
    public private(set) var isRestoring = false

    /// `true` after a commit that left something for the next launch to repair (it could
    /// be neither finished nor undone): Documents may be half swapped, so the app keeps
    /// the data tabs hidden and starts no other backup work until it is reopened.
    public internal(set) var needsRestart = false

    /// What the running or finished export holds; `nil` while importing. Tells the screens
    /// which of them presents the export.
    public internal(set) var exportScope: BackupScope?
    public internal(set) var isCancelling = false
    /// `true` while the "Replace all" warning should be on screen.
    public internal(set) var isConfirmingReplaceAll = false
    public internal(set) var statusMessage: String?
    public private(set) var estimate: BackupEstimate?
    public private(set) var isEstimateUnavailable = false
    /// Number of finished imports; screens re-read sizes when it changes.
    public internal(set) var importCount = 0

    @ObservationIgnored let exporter: any BackupExporting
    @ObservationIgnored let importer: any BackupImporting
    @ObservationIgnored let onDataReplaced: @MainActor () -> Void
    @ObservationIgnored var task: Task<Void, Never>?
    /// Bumped by every start and cancel; progress of an older run is dropped.
    @ObservationIgnored var generation = 0
    @ObservationIgnored var archiveURL: URL?
    @ObservationIgnored var hasConfirmedReplaceAll = false
    @ObservationIgnored private var estimateGeneration = 0

    public init(
        exporter: any BackupExporting,
        importer: any BackupImporting,
        onDataReplaced: @escaping @MainActor () -> Void = {}
    ) {
        self.exporter = exporter
        self.importer = importer
        self.onDataReplaced = onDataReplaced
    }

    /// A new operation may start.
    public var canStart: Bool {
        guard !needsRestart else { return false }
        return switch state {
        case .idle, .finished, .failed: true
        default: false
        }
    }

    /// Work is running; the screen should stay on.
    public var isBusy: Bool {
        switch state {
        case .exporting, .inspecting, .preparing, .discarding, .committing: true
        default: false
        }
    }

    // MARK: Export

    public func startExport(_ scope: BackupScope) {
        guard canStart else { return }
        let run = beginRun()
        exportScope = scope
        state = .exporting(BackupProgress(phase: .preparing))
        let progress = progressHandler(run: run)
        task = Task {
            do {
                let result = try await exporter.export(scope, progress: progress)
                if isCancelling {
                    await exporter.removeExportedArchive(result)
                    finishCancelled()
                } else {
                    state = .exportReady(result)
                }
            } catch {
                finish(with: error)
            }
        }
    }

    /// Cancels an export, an inspection or a preparation. A commit can't be cancelled.
    public func cancel() {
        switch state {
        case .exporting, .inspecting, .preparing:
            guard !isCancelling else { return }
            isCancelling = true
            generation += 1
            task?.cancel()
        default:
            break
        }
    }

    public func exportWasSaved() {
        finishExport(message: BackupTexts.exportSaved)
    }

    public func exportWasDismissed() {
        finishExport(message: nil)
    }

    /// Closes a finished import or an error.
    public func dismissResult() {
        switch state {
        case .finished, .failed:
            exportScope = nil
            archiveURL = nil
            state = .idle
        default:
            break
        }
    }

    /// Reads how large a backup of everything would be.
    public func refreshEstimate() async {
        estimateGeneration += 1
        let run = estimateGeneration
        do {
            let value = try await exporter.estimate(.everything)
            guard run == estimateGeneration else { return }
            estimate = value
            isEstimateUnavailable = false
        } catch {
            guard run == estimateGeneration else { return }
            estimate = nil
            isEstimateUnavailable = true
        }
    }

    // MARK: Runs

    func beginRun() -> Int {
        generation += 1
        isCancelling = false
        statusMessage = nil
        return generation
    }

    /// Hops to the main actor: the engine reports from a background thread.
    func progressHandler(run: Int) -> BackupProgressHandler {
        { [weak self] progress in
            Task { @MainActor [weak self] in
                self?.apply(progress, run: run)
            }
        }
    }

    private func apply(_ progress: BackupProgress, run: Int) {
        guard run == generation else { return }
        switch state {
        case .exporting:
            state = .exporting(progress)
        case .preparing(_, let mode):
            state = .preparing(progress, mode)
        default:
            break
        }
    }

    func finish(with error: any Error) {
        let wasCancelled = error is CancellationError || (error as? BackupError) == .cancelled
        if isCancelling || wasCancelled {
            finishCancelled()
        } else {
            state = .failed(Self.describe(error))
        }
    }

    func finishCancelled() {
        isCancelling = false
        exportScope = nil
        archiveURL = nil
        state = .idle
    }

    static func describe(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    private func finishExport(message: String?) {
        guard case .exportReady(let result) = state else { return }
        exportScope = nil
        statusMessage = message
        state = .idle
        let exporter = self.exporter
        Task { await exporter.removeExportedArchive(result) }
    }

    private func updateIsRestoring() {
        let restoring = switch state {
        case .preparing, .confirming, .discarding, .committing: true
        default: false
        }
        if restoring != isRestoring { isRestoring = restoring }
    }
}

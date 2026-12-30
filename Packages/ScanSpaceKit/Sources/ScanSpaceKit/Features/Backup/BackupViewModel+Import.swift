import Foundation

extension BackupViewModel {
    /// The import window should be on screen.
    public var showsImport: Bool {
        switch state {
        case .inspecting, .readyToImport, .preparing, .confirming, .discarding, .committing, .finished: true
        case .failed: exportScope == nil
        case .idle, .exporting, .exportReady: false
        }
    }

    /// Only a backup of everything can replace everything.
    public var canReplaceAll: Bool {
        guard case .readyToImport(let summary) = state else { return false }
        return summary.scope == .everything
    }

    public func inspect(archiveAt url: URL) {
        guard canStart else { return }
        _ = beginRun()
        exportScope = nil
        archiveURL = url
        isConfirmingReplaceAll = false
        hasConfirmedReplaceAll = false
        state = .inspecting
        task = Task {
            do {
                let summary = try await importer.inspect(archiveAt: url)
                if isCancelling {
                    finishCancelled()
                } else {
                    state = .readyToImport(summary)
                }
            } catch {
                finish(with: error)
            }
        }
    }

    /// The file picker itself failed.
    public func importPickerFailed(_ error: any Error) {
        guard canStart else { return }
        exportScope = nil
        state = .failed(Self.describe(error))
    }

    /// Starts preparing the import. `.replaceAll` without `confirmReplaceAll()` only asks
    /// for the confirmation.
    public func chooseMode(_ mode: BackupImportMode) {
        guard case .readyToImport = state, let url = archiveURL else { return }
        if mode == .replaceAll {
            guard canReplaceAll else { return }
            guard hasConfirmedReplaceAll else {
                isConfirmingReplaceAll = true
                return
            }
        }
        hasConfirmedReplaceAll = false
        isConfirmingReplaceAll = false
        let run = beginRun()
        state = .preparing(BackupProgress(phase: .preparing), mode)
        let progress = progressHandler(run: run)
        task = Task {
            do {
                let prepared = try await importer.prepareImport(archiveAt: url, mode: mode, progress: progress)
                if isCancelling {
                    await importer.discard(prepared)
                    finishCancelled()
                } else {
                    state = .confirming(prepared)
                }
            } catch {
                finish(with: error)
            }
        }
    }

    public func confirmReplaceAll() {
        guard canReplaceAll else { return }
        hasConfirmedReplaceAll = true
        isConfirmingReplaceAll = false
    }

    public func cancelReplaceAll() {
        isConfirmingReplaceAll = false
    }

    public func confirmImport() {
        guard case .confirming(let prepared) = state else { return }
        state = .committing
        task = Task {
            do {
                let plan = try await importer.commit(prepared)
                importCount += 1
                // Before the state changes: the tabs come back already re-read.
                onDataReplaced()
                state = .finished(plan)
            } catch {
                // The staging folder is not discarded here: if moving back failed too, it
                // holds displaced data, and the next launch needs it.
                if importer.hasInterruptedImport {
                    needsRestart = true
                    statusMessage = BackupTexts.restartMessage
                }
                state = .failed(Self.describe(error))
            }
        }
    }

    public func discardImport() {
        switch state {
        case .readyToImport:
            archiveURL = nil
            state = .idle
        case .confirming(let prepared):
            state = .discarding
            task = Task {
                await importer.discard(prepared)
                archiveURL = nil
                state = .idle
            }
        default:
            break
        }
    }

    /// The close button of the import window, whatever it shows.
    public func closeImport() {
        switch state {
        case .inspecting, .preparing: cancel()
        case .readyToImport, .confirming: discardImport()
        case .finished, .failed: dismissResult()
        case .idle, .exporting, .exportReady, .discarding, .committing: break
        }
    }
}

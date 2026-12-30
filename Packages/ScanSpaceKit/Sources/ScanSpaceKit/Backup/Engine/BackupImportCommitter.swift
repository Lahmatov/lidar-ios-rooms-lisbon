import Foundation

/// One action of a commit or a rollback that changes something on disk. Tests stop at
/// each of them.
struct BackupCommitStep: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case writeJournal
        /// Moves what is at the path (relative to Documents) out of the way.
        case displace(String)
        /// Moves the staged item to the path.
        case install(String)
        case createFolders
        case markCommitted
        case applySettings
        case removeStaging
        case removeJournal
        /// Rollback: moves an installed item back to the staging folder.
        case uninstall(String)
        /// Rollback: moves a displaced item back to the path.
        case restore(String)
    }

    /// Position within one run, from 0.
    var index: Int
    var action: Action
}

/// Called before every step. A `BackupProcessStopped` it throws simulates the end of the
/// process; any other error is a failure of that step.
typealias BackupCommitStepHook = @Sendable (BackupCommitStep) throws -> Void

/// Thrown by a test's hook for "the process died here": nothing more happens, no
/// rollback, no cleaning up.
struct BackupProcessStopped: Error {}

/// Moves a prepared import into place under a journal, and finishes or undoes an
/// interrupted one (docs/adr/0007, decision 8).
///
/// Where each piece is says what was done, so every step can be repeated:
/// - staged item present: not installed yet; absent with something at the destination:
///   installed;
/// - displaced item present: the original was moved away and is safe there.
///
/// The settings are written only after the journal says `committed`. Everything that can
/// fail comes before that, so a rollback never has to undo a settings change, and
/// recovery applies them again if the process ended in between.
struct BackupImportCommitter {
    /// Folder in Documents (so the Files app shows it) for data that was in the way of a
    /// recovery; see `makeRoom(at:)`.
    static let recoveredFolderName = "Recovered"

    let locations: BackupLocations
    let settingsStore: any SettingsStore
    var stepHook: BackupCommitStepHook?

    // MARK: Commit

    /// - Throws: `BackupError.importPending`, `.invalidContent`, `.writeFailed`.
    func commit(importID: UUID) throws {
        guard !BackupFileSystem.exists(locations.journalURL) else { throw BackupError.importPending }
        let staging = BackupImportStaging(id: importID, locations: locations)
        guard let prepared = try? BackupImportJournal.read(from: staging.recordURL),
              prepared.state == .prepared, prepared.importID == importID
        else {
            throw BackupError.invalidContent("The checked files are no longer there. Choose the backup again.")
        }
        let journal = prepared.with(state: .committing)
        let steps = StepRunner(hook: stepHook)
        do {
            try steps.run(.writeJournal) { try journal.write(to: locations.journalURL) }
            try complete(journal, staging: staging, steps: steps)
        } catch let stopped as BackupProcessStopped {
            throw stopped
        } catch {
            try undoFailedCommit(journal, staging: staging, steps: steps, reason: error)
        }
        try cleanUp(journal, staging: staging, steps: steps)
    }

    /// Always throws: the failure as the user sees it.
    private func undoFailedCommit(
        _ journal: BackupImportJournal,
        staging: BackupImportStaging,
        steps: StepRunner,
        reason: any Error
    ) throws -> Never {
        do {
            try rollBack(journal, staging: staging, steps: steps)
        } catch let stopped as BackupProcessStopped {
            throw stopped
        } catch {
            // The journal and the displaced data stay; the next launch tries again.
            throw BackupError.writeFailed("The import stopped halfway. Close and reopen ScanSpace to repair it.")
        }
        // A `BackupError` has a whole sentence of its own; the system's reasons are appended.
        let detail = reason is BackupError ? "" : " " + reason.localizedDescription
        throw BackupError.writeFailed("Your data is as it was before." + detail)
    }

    // MARK: Recovery

    func recover() -> BackupRecoveryOutcome {
        guard BackupFileSystem.exists(locations.journalURL) else { return removeLeftovers() }
        let journal: BackupImportJournal
        do {
            journal = try BackupImportJournal.read(from: locations.journalURL)
        } catch {
            return .failed("The import journal can't be read.")
        }
        let staging = BackupImportStaging(id: journal.importID, locations: locations)
        let steps = StepRunner(hook: stepHook)
        switch journal.state {
        case .prepared:
            return .failed("The import journal has an unexpected state.")
        case .committed:
            return finished(journal, staging: staging, steps: steps)
        case .committing:
            break
        }
        // Without the staging folder there is neither new data to install nor old data to
        // put back, and no telling which of the two is in Documents.
        guard staging.exists else { return .failed("The files of the interrupted import are missing.") }
        do {
            try complete(journal, staging: staging, steps: steps)
        } catch is BackupProcessStopped {
            return .failed("Stopped.")
        } catch {
            return rolledBack(journal, staging: staging, steps: steps)
        }
        return finished(journal, staging: staging, steps: steps)
    }

    private func finished(
        _ journal: BackupImportJournal, staging: BackupImportStaging, steps: StepRunner
    ) -> BackupRecoveryOutcome {
        do {
            try cleanUp(journal, staging: staging, steps: steps)
        } catch {
            return .failed("Stopped.")
        }
        _ = removeLeftovers()
        return .completedImport
    }

    private func rolledBack(
        _ journal: BackupImportJournal, staging: BackupImportStaging, steps: StepRunner
    ) -> BackupRecoveryOutcome {
        do {
            try rollBack(journal, staging: staging, steps: steps)
        } catch {
            return .failed("The interrupted import could be neither finished nor undone.")
        }
        _ = removeLeftovers()
        return .rolledBack
    }

    /// Without a journal no staging folder holds anything but copies of an archive.
    private func removeLeftovers() -> BackupRecoveryOutcome {
        guard !BackupFileSystem.exists(locations.journalURL) else { return .nothingToDo }
        let folders = BackupImportStaging.leftovers(in: locations)
        guard !folders.isEmpty else { return .nothingToDo }
        for folder in folders {
            do {
                try BackupFileSystem.remove(folder)
            } catch {
                return .failed("Files of an unfinished import can't be deleted.")
            }
        }
        return .removedStagedFiles
    }

    // MARK: Forward

    /// Makes every move that is not made yet and marks the journal committed.
    private func complete(_ journal: BackupImportJournal, staging: BackupImportStaging, steps: StepRunner) throws {
        for move in journal.moves {
            try install(Places(move, staging: staging, locations: locations), steps: steps)
        }
        try steps.run(.createFolders) {
            for kind in ScanKind.allCases {
                try BackupFileSystem.createDirectory(locations.directoryURL(for: kind))
            }
            try BackupFileSystem.createDirectory(locations.catalogURL)
        }
        try steps.run(.markCommitted) {
            try journal.with(state: .committed).write(to: locations.journalURL)
        }
    }

    private func install(_ places: Places, steps: StepRunner) throws {
        if let staged = places.staged, !BackupFileSystem.exists(staged) {
            // Installed by an earlier run.
            guard BackupFileSystem.exists(places.destination) else {
                throw BackupError.writeFailed("A prepared file is missing.")
            }
            return
        }
        try clearDestination(places, steps: steps)
        guard let staged = places.staged else { return }
        try BackupFileSystem.createDirectory(places.destination.deletingLastPathComponent())
        try steps.run(.install(places.path)) {
            try FileManager.default.moveItem(at: staged, to: places.destination)
        }
    }

    private func clearDestination(_ places: Places, steps: StepRunner) throws {
        guard BackupFileSystem.exists(places.destination) else { return }
        if BackupFileSystem.exists(places.displaced) {
            // The original is safe already. What is here now came later: an empty folder
            // the app made, or data written after a commit that stopped halfway.
            try makeRoom(at: places)
            return
        }
        try BackupFileSystem.createDirectory(places.displaced.deletingLastPathComponent())
        try steps.run(.displace(places.path)) {
            try FileManager.default.moveItem(at: places.destination, to: places.displaced)
        }
    }

    /// The import is complete: settings, staging folder, journal. A file that cannot be
    /// deleted is no failure of the import; the journal then stays and the next launch
    /// cleans up.
    /// - Throws: only `BackupProcessStopped`.
    private func cleanUp(_ journal: BackupImportJournal, staging: BackupImportStaging, steps: StepRunner) throws {
        do {
            if let snapshot = journal.settings {
                try steps.run(.applySettings) {
                    settingsStore.save(snapshot.applied(to: settingsStore.load()))
                }
            }
            try steps.run(.removeStaging) { try staging.remove() }
            try steps.run(.removeJournal) { try BackupFileSystem.remove(locations.journalURL) }
        } catch let stopped as BackupProcessStopped {
            throw stopped
        } catch {
            return
        }
    }

    // MARK: Backward

    /// Puts everything back, last move first. The journal goes before the staging folder:
    /// from then on the folder holds only copies.
    private func rollBack(_ journal: BackupImportJournal, staging: BackupImportStaging, steps: StepRunner) throws {
        for move in journal.moves.reversed() {
            try putBack(Places(move, staging: staging, locations: locations), steps: steps)
        }
        try steps.run(.removeJournal) { try BackupFileSystem.remove(locations.journalURL) }
        // A folder that stays is deleted at the next launch.
        try? staging.remove()
    }

    private func putBack(_ places: Places, steps: StepRunner) throws {
        if let staged = places.staged, !BackupFileSystem.exists(staged), BackupFileSystem.exists(places.destination) {
            try BackupFileSystem.createDirectory(staged.deletingLastPathComponent())
            try steps.run(.uninstall(places.path)) {
                try FileManager.default.moveItem(at: places.destination, to: staged)
            }
        }
        guard BackupFileSystem.exists(places.displaced) else { return }
        if BackupFileSystem.exists(places.destination) {
            try makeRoom(at: places)
        }
        try BackupFileSystem.createDirectory(places.destination.deletingLastPathComponent())
        try steps.run(.restore(places.path)) {
            try FileManager.default.moveItem(at: places.displaced, to: places.destination)
        }
    }

    /// Frees `places.destination` while the original is safe in the staging folder. An
    /// empty folder (the app makes them at launch) is deleted. Anything else was written
    /// after a commit stopped halfway: it is never thrown away, and it must not block the
    /// recovery at every launch either, so it is moved to
    /// `Documents/Recovered/<import id>/`, where the Files app shows it. A rename, so a
    /// process that ends here leaves a state the next run reads the same way.
    private func makeRoom(at places: Places) throws {
        let url = places.destination
        let isDirectory = BackupFileSystem.item(at: url)?.isDirectory == true
        if isDirectory, try BackupFileSystem.names(in: url).isEmpty {
            try FileManager.default.removeItem(at: url)
            return
        }
        var target = places.recovered
        var copy = 1
        while BackupFileSystem.exists(target) {
            copy += 1
            target = places.recovered.appendingPathExtension(String(copy))
        }
        try BackupFileSystem.createDirectory(target.deletingLastPathComponent())
        try FileManager.default.moveItem(at: url, to: target)
    }

    // MARK: Helpers

    /// The places of a move as URLs.
    private struct Places {
        let path: String
        let destination: URL
        let staged: URL?
        let displaced: URL
        /// Where data found in the way of a recovery is set aside.
        let recovered: URL

        init(_ move: BackupImportMove, staging: BackupImportStaging, locations: BackupLocations) {
            path = move.destination
            destination = locations.documentsURL.appending(path: move.destination, directoryHint: .notDirectory)
            staged = move.staged.map { staging.payloadURL.appending(path: $0, directoryHint: .notDirectory) }
            displaced = staging.displacedURL.appending(path: move.displaced, directoryHint: .notDirectory)
            recovered = locations.documentsURL
                .appending(path: BackupImportCommitter.recoveredFolderName, directoryHint: .isDirectory)
                .appending(path: staging.id.uuidString, directoryHint: .isDirectory)
                .appending(path: move.destination, directoryHint: .notDirectory)
        }
    }

    /// Numbers the steps of one run and lets the hook in before each.
    private final class StepRunner {
        private let hook: BackupCommitStepHook?
        private var nextIndex = 0

        init(hook: BackupCommitStepHook?) {
            self.hook = hook
        }

        func run(_ action: BackupCommitStep.Action, _ work: () throws -> Void) throws {
            let step = BackupCommitStep(index: nextIndex, action: action)
            nextIndex += 1
            try hook?(step)
            try work()
        }
    }
}

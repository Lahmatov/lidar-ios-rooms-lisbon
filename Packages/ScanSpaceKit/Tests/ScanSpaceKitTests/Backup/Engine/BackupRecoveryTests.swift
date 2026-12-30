import Foundation
import Testing
@testable import ScanSpaceKit

/// The commit is stopped or made to fail at every single step; the data must always end
/// up either completely imported or exactly as it was (docs/adr/0007, decision 8).
@Suite("Backup import recovery")
struct BackupRecoveryTests {
    private struct StepFailure: Error {}

    /// What a run of the import is compared with.
    private struct Reference {
        var archive: URL
        var before: [String: Data]
        var after: [String: Data]
        var settingsAfter: AppSettings
        var steps: [BackupCommitStep]
        /// Keeps the archive's folder alive.
        var source: BackupTestDevice
    }

    /// The archive: a newer object, a new room, new furniture and other settings.
    private func makeSource() throws -> BackupTestDevice {
        let source = try BackupTestDevice(settings: BackupTestDevice.customSettings)
        try source.populate(changedAt: TestDates.jan2)
        return source
    }

    /// The device before the import: an older copy of the object, a scan and an item of
    /// its own. The same bytes every time.
    private func makeTarget() throws -> BackupTestDevice {
        let target = try BackupTestDevice()
        try target.addObject(content: "device", changedAt: TestDates.jan1)
        try target.addObject(BackupTestIDs.make(60), content: "own", changedAt: TestDates.jan1)
        try target.addItem(BackupTestIDs.make(61), name: "Own item", model: "own")
        return target
    }

    private func makeReference(_ mode: BackupImportMode) async throws -> Reference {
        let source = try makeSource()
        let archive = try await source.backup()
        let target = try makeTarget()
        let before = try target.tree()
        let recorder = BackupTestRecorder<BackupCommitStep>()
        let importer = target.importer(stepHook: { recorder.append($0) })
        _ = try await importer.commit(try await importer.prepareImport(archiveAt: archive, mode: mode) { _ in })
        let after = try target.tree()
        #expect(after != before)
        return Reference(
            archive: archive, before: before, after: after,
            settingsAfter: target.settings.load(), steps: recorder.values, source: source
        )
    }

    /// Prepares and commits on `target` with a hook; the error the commit ends with.
    private func commit(
        _ reference: Reference,
        mode: BackupImportMode,
        on target: BackupTestDevice,
        hook: @escaping BackupCommitStepHook
    ) async throws -> (any Error)? {
        let importer = target.importer(stepHook: hook)
        let prepared = try await importer.prepareImport(archiveAt: reference.archive, mode: mode) { _ in }
        do {
            _ = try await importer.commit(prepared)
            return nil
        } catch {
            return error
        }
    }

    /// What the app does at launch before anyone could stop it: it makes the folders.
    private func createStandardFolders(on target: BackupTestDevice) throws {
        try target.scans.prepareDirectories()
        try target.catalog.prepareDirectory()
    }

    // MARK: Killed

    @Test(arguments: BackupImportMode.allCases, [false, true])
    func aCommitKilledAtAnyStepIsCompleted(mode: BackupImportMode, appMadeFolders: Bool) async throws {
        let reference = try await makeReference(mode)
        #expect(reference.steps.count > 6)
        #expect(reference.steps.map(\.index) == Array(0..<reference.steps.count))

        for step in reference.steps {
            let target = try makeTarget()
            let error = try await commit(reference, mode: mode, on: target) { current in
                if current.index == step.index { throw BackupProcessStopped() }
            }
            #expect(error is BackupProcessStopped, "\(step)")
            if appMadeFolders { try createStandardFolders(on: target) }

            let importer = target.importer()
            #expect(importer.hasInterruptedImport, "\(step)")
            let outcome = importer.recoverInterruptedImport()

            let tree = try target.tree()
            let settings = target.settings.load()
            if step.action == .writeJournal {
                // The commit had not begun.
                #expect(outcome == .removedStagedFiles)
                #expect(tree == reference.before)
                #expect(settings == .default)
            } else {
                #expect(outcome == .completedImport, "\(step)")
                #expect(tree == reference.after, "\(step)")
                #expect(settings == reference.settingsAfter, "\(step)")
            }
            #expect(target.isWorkFolderClean, "\(step)")
            #expect(!importer.hasInterruptedImport)
            #expect(importer.recoverInterruptedImport() == .nothingToDo)
        }
    }

    @Test(arguments: BackupImportMode.allCases)
    func aRecoveryThatIsKilledItselfIsCompletedLater(mode: BackupImportMode) async throws {
        let reference = try await makeReference(mode)
        let target = try makeTarget()
        _ = try await commit(reference, mode: mode, on: target) { step in
            if step.index == 1 { throw BackupProcessStopped() }
        }
        // Steps that are repeated at every launch (folders, settings) come first, so each
        // launch is stopped one step later than the one before.
        var launches = 0
        var outcome = BackupRecoveryOutcome.failed("not started")
        while outcome != .completedImport, launches < 50 {
            launches += 1
            let stop = launches
            let importer = target.importer(stepHook: { step in
                if step.index == stop { throw BackupProcessStopped() }
            })
            outcome = importer.recoverInterruptedImport()
        }
        #expect(outcome == .completedImport)
        #expect(launches > 2)
        let tree = try target.tree()
        #expect(tree == reference.after)
        #expect(target.isWorkFolderClean)
    }

    // MARK: Failed

    @Test(arguments: BackupImportMode.allCases)
    func aStepThatFailsUndoesTheCommit(mode: BackupImportMode) async throws {
        let reference = try await makeReference(mode)
        let cleaningUp: [BackupCommitStep.Action] = [.applySettings, .removeStaging, .removeJournal]
        for step in reference.steps where !cleaningUp.contains(step.action) {
            let target = try makeTarget()
            let error = try await commit(reference, mode: mode, on: target) { current in
                if current.index == step.index { throw StepFailure() }
            }
            guard case .writeFailed? = error as? BackupError else {
                Issue.record("\(step): \(String(describing: error))")
                continue
            }
            let tree = try target.tree()
            #expect(tree == reference.before, "\(step)")
            #expect(target.settings.load() == .default)
            #expect(target.isWorkFolderClean, "\(step)")
            #expect(!target.importer().hasInterruptedImport)
        }
    }

    @Test(arguments: [BackupCommitStep.Action.applySettings, .removeStaging, .removeJournal])
    func aFailureWhileCleaningUpIsFinishedAtTheNextLaunch(action: BackupCommitStep.Action) async throws {
        let reference = try await makeReference(.replaceAll)
        let target = try makeTarget()
        let error = try await commit(reference, mode: .replaceAll, on: target) { step in
            if step.action == action { throw StepFailure() }
        }
        #expect(error == nil)
        let committed = try target.tree()
        #expect(committed == reference.after)

        let importer = target.importer()
        #expect(importer.recoverInterruptedImport() == .completedImport)
        #expect(target.settings.load() == reference.settingsAfter)
        #expect(target.isWorkFolderClean)
    }

    /// A real refusal of the file system: nothing can be moved out of or into `Objects/`.
    @Test func anUnwritableFolderUndoesTheCommit() async throws {
        let reference = try await makeReference(.merge)
        let target = try makeTarget()
        let objects = target.locations.directoryURL(for: .object).path(percentEncoded: false)
        let importer = target.importer()
        let prepared = try await importer.prepareImport(archiveAt: reference.archive, mode: .merge) { _ in }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: objects)
        let error = await backupFailure { try await importer.commit(prepared) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: objects)

        guard case .writeFailed? = error else {
            Issue.record("Expected writeFailed, got \(String(describing: error))")
            return
        }
        let tree = try target.tree()
        #expect(tree == reference.before)
        #expect(target.isWorkFolderClean)
    }

    @Test(arguments: BackupImportMode.allCases)
    func aRecoveryThatCannotFinishRollsBack(mode: BackupImportMode) async throws {
        let reference = try await makeReference(mode)
        let installs = reference.steps.filter { step in
            if case .install = step.action { return true }
            return false
        }
        let second = try #require(installs.dropFirst().first)
        let target = try makeTarget()
        _ = try await commit(reference, mode: mode, on: target) { step in
            if step.index == second.index { throw BackupProcessStopped() }
        }
        let importer = target.importer(stepHook: { step in
            if step.action == second.action { throw StepFailure() }
        })
        #expect(importer.recoverInterruptedImport() == .rolledBack)
        let tree = try target.tree()
        #expect(tree == reference.before)
        #expect(target.settings.load() == .default)
        #expect(target.isWorkFolderClean)
    }

    @Test func whenNeitherWorksTheJournalStaysForTheNextLaunch() async throws {
        let reference = try await makeReference(.replaceAll)
        let target = try makeTarget()
        let error = try await commit(reference, mode: .replaceAll, on: target) { step in
            if step.index >= 3 { throw StepFailure() }
        }
        guard case .writeFailed? = error as? BackupError else {
            Issue.record("Expected writeFailed, got \(String(describing: error))")
            return
        }
        let broken = target.importer(stepHook: { _ in throw StepFailure() })
        guard case .failed = broken.recoverInterruptedImport() else {
            Issue.record("The recovery should have failed.")
            return
        }
        // Until it is repaired no other import starts, and discarding deletes nothing.
        let importer = target.importer()
        #expect(importer.hasInterruptedImport)
        let pending = await backupFailure {
            try await importer.prepareImport(archiveAt: reference.archive, mode: .merge) { _ in }
        }
        #expect(pending == .importPending)

        #expect(importer.recoverInterruptedImport() == .completedImport)
        let tree = try target.tree()
        #expect(tree == reference.after)
        #expect(target.isWorkFolderClean)
    }

    @Test func discardNeverDeletesDisplacedData() async throws {
        let reference = try await makeReference(.replaceAll)
        let target = try makeTarget()
        let importer = target.importer(stepHook: { step in
            if step.index == 2 { throw BackupProcessStopped() }
        })
        let prepared = try await importer.prepareImport(archiveAt: reference.archive, mode: .replaceAll) { _ in }
        do {
            _ = try await importer.commit(prepared)
            Issue.record("The commit should have been stopped.")
        } catch {}
        await importer.discard(prepared)

        #expect(target.importer().recoverInterruptedImport() == .completedImport)
        let tree = try target.tree()
        #expect(tree == reference.after)
    }

    /// The tree without what a recovery set aside; every set-aside file must be `text`.
    private func withoutSetAside(_ tree: [String: Data], expecting text: String) -> [String: Data] {
        let prefix = BackupImportCommitter.recoveredFolderName + "/"
        let setAside = tree.keys.filter { $0.hasPrefix(prefix) }
        #expect(setAside.count == 1)
        var rest = tree
        for path in setAside {
            #expect(path.hasSuffix("/Objects/unexpected.txt"))
            #expect(tree[path] == Data(text.utf8))
            rest[path] = nil
        }
        return rest
    }

    /// Data written where a displaced folder was is neither deleted nor allowed to block
    /// the recovery: it is set aside in `Documents/Recovered/`.
    @Test func unexpectedDataInTheWayIsSetAsideNotDeleted() async throws {
        let reference = try await makeReference(.replaceAll)
        let target = try makeTarget()
        // Stopped after `Objects/` was moved away and before the new one is in place.
        _ = try await commit(reference, mode: .replaceAll, on: target) { step in
            if step.action == .install("Objects") { throw BackupProcessStopped() }
        }
        try target.write("new", to: "Objects/unexpected.txt")

        #expect(target.importer().recoverInterruptedImport() == .completedImport)

        let tree = try target.tree()
        let rest = withoutSetAside(tree, expecting: "new")
        #expect(rest == reference.after)
        #expect(target.isWorkFolderClean)
        #expect(!target.importer().hasInterruptedImport)
    }

    /// A commit and its rollback both fail, a recovery fails too, and the user then makes
    /// new data where the originals were. The next launch must still repair everything.
    @Test func dataWrittenAfterAFailedRecoveryDoesNotBlockTheNextOne() async throws {
        let reference = try await makeReference(.replaceAll)
        let found = reference.steps.first { $0.action == .install("Objects") }
        let install = try #require(found)
        let target = try makeTarget()
        let error = try await commit(reference, mode: .replaceAll, on: target) { step in
            if step.index >= install.index { throw StepFailure() }
        }
        guard case .writeFailed? = error as? BackupError else {
            Issue.record("Expected writeFailed, got \(String(describing: error))")
            return
        }
        let broken = target.importer(stepHook: { _ in throw StepFailure() })
        guard case .failed = broken.recoverInterruptedImport() else {
            Issue.record("The recovery should have failed.")
            return
        }
        try target.write("new", to: "Objects/unexpected.txt")

        let importer = target.importer()
        #expect(importer.hasInterruptedImport)
        #expect(importer.recoverInterruptedImport() == .completedImport)

        let tree = try target.tree()
        let rest = withoutSetAside(tree, expecting: "new")
        #expect(rest == reference.after)
        #expect(target.isWorkFolderClean)
        #expect(!importer.hasInterruptedImport)
    }

    // MARK: Leftovers

    @Test func nothingToRecoverOnANormalLaunch() throws {
        let target = try makeTarget()
        let importer = target.importer()
        #expect(!importer.hasInterruptedImport)
        #expect(importer.recoverInterruptedImport() == .nothingToDo)
    }

    @Test func aStagingFolderAloneIsRemoved() async throws {
        let source = try makeSource()
        let archive = try await source.backup()
        let target = try makeTarget()
        let before = try target.tree()
        _ = try await target.importer().prepareImport(archiveAt: archive, mode: .replaceAll) { _ in }

        let importer = target.importer()
        #expect(importer.hasInterruptedImport)
        #expect(importer.recoverInterruptedImport() == .removedStagedFiles)
        let after = try target.tree()
        #expect(after == before)
        #expect(target.isWorkFolderClean)
    }

    @Test(arguments: ["garbage", #"{"version":99}"#])
    func anUnreadableJournalIsNotGuessedAt(text: String) throws {
        let target = try makeTarget()
        let before = try target.tree()
        try BackupFileSystem.createDirectory(target.locations.workURL)
        try Data(text.utf8).write(to: target.locations.journalURL)
        let staging = BackupImportStaging(id: UUID(), locations: target.locations)
        try staging.create()

        guard case .failed(let reason) = target.importer().recoverInterruptedImport() else {
            Issue.record("The recovery should have failed.")
            return
        }
        #expect(!reason.contains("/"))
        #expect(staging.exists)
        #expect(BackupFileSystem.exists(target.locations.journalURL))
        let after = try target.tree()
        #expect(after == before)
    }
}

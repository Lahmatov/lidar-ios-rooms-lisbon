import Foundation

/// `BackupImporting` on the real file system (docs/adr/0007): inspect, prepare in a
/// staging folder, commit with renames under a journal, recover at launch.
///
/// - `BackupArchiveInspector` refuses anything that is not an intact archive of this app.
/// - `BackupImportStaging` extracts and verifies, `BackupContentValidator` runs the app's
///   codecs, `BackupMergePlanner` decides what is taken.
/// - `BackupImportCommitter` changes Documents. Nothing before it does.
public struct BackupImporter: BackupImporting {
    private let locations: BackupLocations
    private let settingsStore: any SettingsStore
    private let diskSpace: any DiskSpaceProviding
    private let now: @Sendable () -> Date
    private let performance: any PerformanceRecording
    private let stepHook: BackupCommitStepHook?

    /// - Parameter now: the date of the merged `catalog.json`.
    public init(
        locations: BackupLocations,
        settingsStore: any SettingsStore,
        diskSpace: any DiskSpaceProviding = VolumeDiskSpace(),
        now: @escaping @Sendable () -> Date = { Date() },
        performance: any PerformanceRecording = PerformanceMonitor.shared
    ) {
        self.init(
            locations: locations, settingsStore: settingsStore, diskSpace: diskSpace,
            now: now, performance: performance, stepHook: nil
        )
    }

    /// For tests: `stepHook` runs before every step of a commit and of a recovery.
    init(
        locations: BackupLocations,
        settingsStore: any SettingsStore,
        diskSpace: any DiskSpaceProviding,
        now: @escaping @Sendable () -> Date,
        performance: any PerformanceRecording,
        stepHook: BackupCommitStepHook?
    ) {
        self.locations = locations
        self.settingsStore = settingsStore
        self.diskSpace = diskSpace
        self.now = now
        self.performance = performance
        self.stepHook = stepHook
    }

    private var committer: BackupImportCommitter {
        BackupImportCommitter(locations: locations, settingsStore: settingsStore, stepHook: stepHook)
    }

    // MARK: Inspect

    public func inspect(archiveAt url: URL) async throws -> BackupArchiveSummary {
        try await BackupCancellation.run { cancellation in
            try cancellation.check()
            let span = performance.begin(.backupInspect)
            let summary = try BackupArchiveInspector.withArchive(at: url) { $0.summary }
            performance.end(span, count: summary.fileCount)
            return summary
        }
    }

    // MARK: Prepare

    public func prepareImport(
        archiveAt url: URL,
        mode: BackupImportMode,
        progress: @escaping BackupProgressHandler
    ) async throws -> PreparedBackupImport {
        try await BackupCancellation.run { cancellation in
            let reporter = BackupProgressReporter(handler: progress)
            let span = performance.begin(.backupPrepare)
            let prepared = try prepare(archiveAt: url, mode: mode, cancellation: cancellation, reporter: reporter)
            performance.end(span, count: prepared.summary.fileCount)
            return prepared
        }
    }

    private func prepare(
        archiveAt url: URL,
        mode: BackupImportMode,
        cancellation: BackupCancellation,
        reporter: BackupProgressReporter
    ) throws -> PreparedBackupImport {
        reporter.report(BackupProgress(phase: .preparing))
        try cancellation.check()
        guard !BackupFileSystem.exists(locations.journalURL) else { throw BackupError.importPending }

        return try BackupArchiveInspector.withArchive(at: url) { archive in
            if mode == .replaceAll, archive.manifest.scope == .singleScan {
                throw BackupError.replaceNeedsWholeBackup
            }
            let total = archive.manifest.totalBytes
            // The folder must exist for the system to say how much space its volume has.
            try BackupFileSystem.createDirectory(locations.workURL)
            try diskSpace.requireSpace(for: total, at: locations.workURL)

            let staging = BackupImportStaging(id: UUID(), locations: locations)
            do {
                try staging.create()
                try staging.extract(archive, cancellation: cancellation, reporter: reporter)
                let checking = BackupProgress(phase: .validating, completedBytes: total, totalBytes: total)
                reporter.report(checking)
                let validator = BackupContentValidator(payloadURL: staging.payloadURL, cancellation: cancellation)
                let content = try validator.validate(archive.entries)
                try content.requireSomethingToImport(mode: mode)
                let plan = try stage(content, mode: mode, in: staging)
                try cancellation.check()
                reporter.report(checking, isFinal: true)
                return PreparedBackupImport(id: staging.id, summary: archive.summary, plan: plan)
            } catch {
                // What cannot be deleted now is deleted at the next launch.
                try? staging.remove()
                throw BackupFileSystem.backupError(error)
            }
        }
    }

    // MARK: Plan

    /// Works out the moves and writes them to the staging folder.
    private func stage(
        _ content: BackupValidatedContent,
        mode: BackupImportMode,
        in staging: BackupImportStaging
    ) throws -> BackupImportPlan {
        let collector = BackupFileCollector(locations: locations)
        let deviceScans = try ScanKind.allCases.flatMap { try collector.scans(of: $0) }
        let plan: BackupImportPlan
        let moves: [BackupImportMove]
        switch mode {
        case .merge:
            var dates: [BackupScanKey: Date] = [:]
            // Only the scans both sides have are compared.
            for scan in deviceScans where content.scanDates[scan] != nil {
                dates[scan] = try collector.changeDate(of: scan) ?? .distantPast
            }
            let scans = BackupMergePlanner.mergeScans(device: dates, archive: content.scanDates)
            let catalog = try mergedCatalog(content, in: staging)
            let added = catalog?.addedIDs ?? []
            moves = BackupMergePlanner.mergeMoves(
                scans: scans,
                itemFolders: added.filter { content.catalogItemsWithFiles.contains($0) },
                replacesCatalogFile: !added.isEmpty
            )
            plan = BackupMergePlanner.mergePlan(scans: scans, catalog: catalog, content: content)
        case .replaceAll:
            let staged = try Set(BackupFileSystem.names(in: staging.payloadURL))
            moves = BackupMergePlanner.replaceAllMoves(
                stagedFolders: staged, keepsCatalog: content.isCatalogUnreadable
            )
            plan = BackupMergePlanner.replaceAllPlan(device: Set(deviceScans), content: content)
        }
        let record = BackupImportJournal(
            state: .prepared, importID: staging.id, mode: mode, moves: moves,
            settings: mode == .replaceAll ? content.settings : nil
        )
        try record.write(to: staging.recordURL)
        return plan
    }

    /// Writes the merged `catalog.json` over the archive's one in the payload when it
    /// brings something new. `nil` when the archive has no catalog, or when the device's
    /// cannot be read: it then stays as it is, because a merge would lose what is in it.
    private func mergedCatalog(
        _ content: BackupValidatedContent,
        in staging: BackupImportStaging
    ) throws -> BackupCatalogMerge? {
        guard let archive = content.catalog, let device = deviceCatalog() else { return nil }
        let merge = try BackupMergePlanner.mergeCatalog(device: device, archive: archive)
        guard !merge.addedIDs.isEmpty else { return merge }

        let data = try CatalogCodec.encode(merge.contents)
        guard data.count <= CatalogLimits.maxCatalogFileBytes else {
            throw BackupError.limitExceeded("The furniture catalog would be too large.")
        }
        let folder = CatalogLayout.catalogDirectory(inDocuments: staging.payloadURL)
        let url = CatalogLayout.catalogFileURL(inCatalog: folder)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes(
            [.modificationDate: now()], ofItemAtPath: url.path(percentEncoded: false)
        )
        return merge
    }

    /// The device's catalog, empty when it has none; `nil` when it cannot be read.
    private func deviceCatalog() -> CatalogCodec.Contents? {
        let url = CatalogLayout.catalogFileURL(inCatalog: locations.catalogURL)
        guard BackupFileSystem.exists(url) else { return .empty }
        guard let data = try? BackupFileSystem.readData(at: url, maxBytes: CatalogLimits.maxCatalogFileBytes) else {
            return nil
        }
        return try? CatalogCodec.decodeFile(data)
    }

    // MARK: Commit

    public func commit(_ prepared: PreparedBackupImport) async throws -> BackupImportPlan {
        // Not cancellable on purpose: a commit is finished or undone, never left halfway.
        try await BlockingWork.run {
            let span = performance.begin(.backupCommit)
            try committer.commit(importID: prepared.id)
            performance.end(span)
        }
        return prepared.plan
    }

    public func discard(_ prepared: PreparedBackupImport) async {
        let staging = BackupImportStaging(id: prepared.id, locations: locations)
        let journalURL = locations.journalURL
        try? await BlockingWork.run(qos: .utility) {
            // After a commit that could not be undone the folder holds the original data.
            guard !BackupFileSystem.exists(journalURL) else { return }
            try staging.remove()
        }
    }

    // MARK: Recovery

    public var hasInterruptedImport: Bool {
        BackupFileSystem.exists(locations.journalURL) || !BackupImportStaging.leftovers(in: locations).isEmpty
    }

    public func recoverInterruptedImport() -> BackupRecoveryOutcome {
        committer.recover()
    }
}

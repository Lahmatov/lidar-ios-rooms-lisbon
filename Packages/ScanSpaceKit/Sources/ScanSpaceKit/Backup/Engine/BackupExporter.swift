import Foundation

/// `BackupExporting` on the real file system (docs/adr/0007).
///
/// It is given no `SecretStore`, so the Claude API key cannot reach an archive, and the
/// only settings it writes are a `BackupSettingsSnapshot`, which has no field for the AI
/// consent.
public struct BackupExporter: BackupExporting {
    /// Export folders younger than this are left alone by `removeStaleExports`: the
    /// system exporter may still be copying out of one.
    static let staleExportAge: TimeInterval = 10 * 60

    private let locations: BackupLocations
    private let settingsStore: any SettingsStore
    private let appVersion: String
    private let diskSpace: any DiskSpaceProviding
    private let now: @Sendable () -> Date
    private let performance: any PerformanceRecording

    /// - Parameters:
    ///   - appVersion: marketing version and build, e.g. `0.1.0 (1)`; written to the manifest.
    ///   - now: the date of the archive (its name and `createdAt`).
    public init(
        locations: BackupLocations,
        settingsStore: any SettingsStore,
        appVersion: String,
        diskSpace: any DiskSpaceProviding = VolumeDiskSpace(),
        now: @escaping @Sendable () -> Date = { Date() },
        performance: any PerformanceRecording = PerformanceMonitor.shared
    ) {
        self.locations = locations
        self.settingsStore = settingsStore
        self.appVersion = appVersion
        self.diskSpace = diskSpace
        self.now = now
        self.performance = performance
    }

    // MARK: BackupExporting

    public func estimate(_ scope: BackupScope) async throws -> BackupEstimate {
        try await BackupCancellation.run { _ in
            Self.estimate(of: try collect(scope, at: now()))
        }
    }

    public func export(
        _ scope: BackupScope,
        progress: @escaping BackupProgressHandler
    ) async throws -> BackupExportResult {
        try await BackupCancellation.run { cancellation in
            try export(scope, cancellation: cancellation, reporter: BackupProgressReporter(handler: progress))
        }
    }

    public func removeExportedArchive(_ result: BackupExportResult) async {
        let name = result.archiveURL.deletingLastPathComponent().lastPathComponent
        // Only ever a folder this type made, whatever URL is passed in.
        guard name.hasPrefix(BackupLocations.exportFolderPrefix) else { return }
        let folder = locations.temporaryURL.appending(path: name, directoryHint: .isDirectory)
        try? await BlockingWork.run(qos: .utility) {
            try BackupFileSystem.remove(folder)
        }
    }

    public func removeStaleExports() {
        let names = (try? BackupFileSystem.names(in: locations.temporaryURL)) ?? []
        let limit = now().addingTimeInterval(-Self.staleExportAge)
        for name in names where name.hasPrefix(BackupLocations.exportFolderPrefix) {
            let folder = locations.temporaryURL.appending(path: name, directoryHint: .isDirectory)
            guard lastChange(inExportFolder: folder) < limit else { continue }
            // A folder that cannot be deleted now is tried again at the next launch.
            try? BackupFileSystem.remove(folder)
        }
    }

    // MARK: Collecting

    private func collect(_ scope: BackupScope, at date: Date) throws -> [BackupSourceFile] {
        let settings = BackupSettingsSnapshot(settings: settingsStore.load())
        return try BackupFileCollector(locations: locations).files(for: scope, settings: settings, now: date)
    }

    private static func estimate(of files: [BackupSourceFile]) -> BackupEstimate {
        BackupEstimate(fileCount: files.count, totalBytes: files.reduce(Int64(0)) { $0 + $1.size })
    }

    // MARK: Writing

    private func export(
        _ scope: BackupScope,
        cancellation: BackupCancellation,
        reporter: BackupProgressReporter
    ) throws -> BackupExportResult {
        let span = performance.begin(.backupExport)
        let startedAt = now()
        reporter.report(BackupProgress(phase: .preparing))
        try cancellation.check()
        let files = try collect(scope, at: startedAt)
        let total = Self.estimate(of: files).totalBytes
        try Self.checkLimits(files, totalBytes: total)
        try diskSpace.requireSpace(for: total, at: locations.temporaryURL)

        let name = try archiveName(for: scope, at: startedAt)
        let folder = locations.temporaryURL.appending(
            path: BackupLocations.exportFolderPrefix + UUID().uuidString, directoryHint: .isDirectory
        )
        try BackupFileSystem.createDirectory(folder)
        let archiveURL = folder.appending(path: name, directoryHint: .notDirectory)
        do {
            var writing = ArchiveWriting(cancellation: cancellation, reporter: reporter, totalBytes: total)
            let writer = try StoredZipWriter(url: archiveURL)
            let manifest: BackupManifest
            do {
                let entries = try writing.add(files, to: writer)
                manifest = BackupManifest(
                    appVersion: appVersion, createdAt: startedAt, scope: scope.kind, files: entries
                )
                reporter.report(BackupProgress(phase: .finishing, completedBytes: total, totalBytes: total))
                try writer.addData(BackupManifestCodec.encode(manifest), path: BackupFormat.manifestPath)
                try cancellation.check()
                try writer.finish()
            } catch {
                writer.abandon()
                throw error
            }
            reporter.report(
                BackupProgress(phase: .finishing, completedBytes: total, totalBytes: total), isFinal: true
            )
            performance.end(span, count: manifest.files.count)
            return BackupExportResult(archiveURL: archiveURL, summary: summary(of: manifest, files: files))
        } catch {
            try? BackupFileSystem.remove(folder)
            throw BackupFileSystem.backupError(error)
        }
    }

    private static func checkLimits(_ files: [BackupSourceFile], totalBytes: Int64) throws {
        guard files.count < BackupLimits.maxEntryCount else {
            throw BackupError.limitExceeded("There are too many files for one backup.")
        }
        for file in files where file.size >= BackupLimits.maxFileBytes {
            throw BackupError.fileTooLarge(file.path.components.last ?? "A file")
        }
        guard totalBytes <= BackupLimits.maxTotalBytes else {
            throw BackupError.limitExceeded("The files are too large in total for one backup.")
        }
    }

    /// The counts of the manifest, with the number of catalog items when the exported
    /// `catalog.json` can be read.
    private func summary(of manifest: BackupManifest, files: [BackupSourceFile]) -> BackupArchiveSummary {
        var summary = BackupArchiveSummary(manifest: manifest)
        guard let catalog = files.first(where: { $0.path.location == .catalogFile }) else { return summary }
        let data: Data?
        switch catalog.content {
        case .data(let generated):
            data = generated
        case .file(let url):
            data = try? BackupFileSystem.readData(at: url, maxBytes: CatalogLimits.maxCatalogFileBytes)
        }
        summary.catalogItemCount = data.flatMap { try? CatalogCodec.decode($0).count }
        return summary
    }

    // MARK: Names

    private func archiveName(for scope: BackupScope, at date: Date) throws -> String {
        switch scope {
        case .everything:
            return BackupArchiveName.wholeBackup(at: date)
        case .scan(let id, let kind):
            let collector = BackupFileCollector(locations: locations)
            let metaURL = collector.folderURL(of: BackupScanKey(kind: kind, id: id))
                .appending(path: ScanStore.metaFileName, directoryHint: .notDirectory)
            guard let data = try? BackupFileSystem.readData(at: metaURL, maxBytes: BackupContentValidator.maxMetaBytes),
                  let meta = try? ScanMeta.makeDecoder().decode(ScanMeta.self, from: data)
            else {
                throw BackupError.sourceUnreadable("The scan's details can't be read.")
            }
            return BackupArchiveName.singleScan(named: meta.name)
        }
    }

    private func lastChange(inExportFolder folder: URL) -> Date {
        let contents = (try? BackupFileSystem.names(in: folder)) ?? []
        let urls = contents.map { folder.appending(path: $0, directoryHint: .notDirectory) } + [folder]
        return urls.compactMap { BackupFileSystem.item(at: $0)?.modifiedAt }.max() ?? .distantPast
    }
}

/// File names of exported archives.
enum BackupArchiveName {
    static let singleScanSuffix = "-ScanSpace." + BackupFormat.fileExtension
    /// Upper bound of a file name in UTF-8 bytes, well below the file system's 255.
    static let maxBytes = 200
    private static let fallbackBase = "Scan"

    /// `ScanSpace-Backup-2026-01-31-0915.zip`, in the device's time zone.
    static func wholeBackup(at date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return "ScanSpace-Backup-" + formatter.string(from: date) + "." + BackupFormat.fileExtension
    }

    /// `<scan name>-ScanSpace.zip`; characters other systems do not allow become `-`.
    static func singleScan(named name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        let characters = name.unicodeScalars.map { forbidden.contains($0) ? "-" : Character($0) }
        var base = String(characters).trimmingCharacters(in: .whitespaces)
        // A leading dot would hide the file.
        while base.hasPrefix(".") { base.removeFirst() }
        let budget = maxBytes - singleScanSuffix.utf8.count
        while base.utf8.count > budget { base.removeLast() }
        base = base.trimmingCharacters(in: .whitespaces)
        return (base.isEmpty ? fallbackBase : base) + singleScanSuffix
    }
}

/// Streams the files of one export into the archive, hashing them on the way.
private struct ArchiveWriting {
    let cancellation: BackupCancellation
    let reporter: BackupProgressReporter
    let totalBytes: Int64
    private var completedBytes: Int64 = 0

    init(cancellation: BackupCancellation, reporter: BackupProgressReporter, totalBytes: Int64) {
        self.cancellation = cancellation
        self.reporter = reporter
        self.totalBytes = totalBytes
    }

    mutating func add(_ files: [BackupSourceFile], to writer: any ZipArchiveWriting) throws -> [BackupFileEntry] {
        var entries: [BackupFileEntry] = []
        entries.reserveCapacity(files.count)
        for file in files {
            try cancellation.check()
            if let entry = try add(file, to: writer) {
                entries.append(entry)
                completedBytes += entry.size
            }
        }
        return entries
    }

    /// `nil` for a file that disappeared after it was listed (the app stays usable during
    /// an export, so e.g. an autosaved draft can go). A scan that lost its `meta.json` was
    /// deleted, and half of it is not worth keeping.
    private func add(_ file: BackupSourceFile, to writer: any ZipArchiveWriting) throws -> BackupFileEntry? {
        let path = file.path.path
        var hasher = BackupSHA256()
        switch file.content {
        case .data(let data):
            hasher.update(data)
            let info = try writer.addData(data, path: path)
            return BackupFileEntry(
                path: path, size: info.size, sha256: hasher.finalizedHex(), modifiedAt: file.modifiedAt
            )
        case .file(let url):
            // Read again just before the data, so an edit since the listing is dated right.
            guard let item = BackupFileSystem.item(at: url) else {
                if file.path.components.last == ScanStore.metaFileName {
                    throw BackupError.sourceUnreadable("A scan was deleted during the backup. Try again.")
                }
                return nil
            }
            var fileBytes: Int64 = 0
            let info = try writer.addFile(at: url, path: path) { chunk in
                try cancellation.check()
                hasher.update(chunk)
                fileBytes += Int64(chunk.count)
                reporter.report(progress(completedBytes + fileBytes))
            }
            return BackupFileEntry(
                path: path, size: info.size, sha256: hasher.finalizedHex(), modifiedAt: item.modifiedAt
            )
        }
    }

    /// Files can grow after they were listed; the bar never passes its end.
    private func progress(_ bytes: Int64) -> BackupProgress {
        BackupProgress(phase: .copying, completedBytes: Swift.min(bytes, totalBytes), totalBytes: totalBytes)
    }
}

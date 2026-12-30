import Foundation

/// The private folder one import is prepared in (`<work>/import-<UUID>/`):
///
/// ```
/// payload/       the archive's files, laid out like Documents
/// displaced/     what the commit moved out of Documents, until the import is complete
/// prepared.json  what the commit needs (`BackupImportJournal`), written last
/// ```
///
/// It is on the same volume as Documents, so the commit only renames.
struct BackupImportStaging {
    /// Dates from an archive outside these limits are cut to them: the file system cannot
    /// store every date a JSON text can spell.
    static let earliestDate = Date(timeIntervalSince1970: 0)
    /// 2100-01-01T00:00:00Z.
    static let latestDate = Date(timeIntervalSince1970: 4_102_444_800)

    let id: UUID
    let url: URL

    init(id: UUID, locations: BackupLocations) {
        self.id = id
        url = locations.stagingURL(forImport: id)
    }

    var payloadURL: URL { url.appending(path: "payload", directoryHint: .isDirectory) }
    var displacedURL: URL { url.appending(path: "displaced", directoryHint: .isDirectory) }
    var recordURL: URL { url.appending(path: "prepared.json", directoryHint: .notDirectory) }

    var exists: Bool { BackupFileSystem.item(at: url)?.isDirectory == true }

    func create() throws {
        try BackupFileSystem.createDirectory(payloadURL)
        try BackupFileSystem.createDirectory(displacedURL)
    }

    func remove() throws {
        try BackupFileSystem.remove(url)
    }

    /// The staging folders in `workURL`, whatever import they belong to.
    static func leftovers(in locations: BackupLocations) -> [URL] {
        let names = (try? BackupFileSystem.names(in: locations.workURL)) ?? []
        return names
            .filter { $0.hasPrefix(BackupLocations.stagingFolderPrefix) }
            .map { locations.workURL.appending(path: $0, directoryHint: .isDirectory) }
    }

    static func clampedDate(_ date: Date) -> Date {
        Swift.min(Swift.max(date, earliestDate), latestDate)
    }

    // MARK: Extracting

    /// Writes every file of the archive below `payloadURL`, checking size and SHA-256
    /// against the manifest (the reader checks the CRC-32), and restores its date.
    /// - Throws: `BackupError.sizeMismatch`, `.checksumMismatch`, `.readFailed`,
    ///   `.writeFailed`, `.cancelled`.
    func extract(
        _ archive: BackupInspectedArchive,
        cancellation: BackupCancellation,
        reporter: BackupProgressReporter
    ) throws {
        let total = archive.manifest.totalBytes
        var completed: Int64 = 0
        reporter.report(BackupProgress(phase: .copying, completedBytes: 0, totalBytes: total))
        for entry in archive.entries {
            try cancellation.check()
            let before = completed
            completed += try extract(entry, from: archive.reader) { written in
                try cancellation.check()
                reporter.report(
                    BackupProgress(phase: .copying, completedBytes: before + written, totalBytes: total)
                )
            }
        }
    }

    /// - Returns: the bytes written.
    private func extract(
        _ entry: BackupInspectedArchive.Entry,
        from reader: any ZipArchiveReading,
        onProgress: (Int64) throws -> Void
    ) throws -> Int64 {
        let destination = entry.path.fileURL(in: payloadURL)
        let name = destination.lastPathComponent
        try BackupFileSystem.createDirectory(destination.deletingLastPathComponent())

        var hasher = BackupSHA256()
        var written: Int64 = 0
        try reader.extract(entry.info, to: destination) { chunk in
            hasher.update(chunk)
            written += Int64(chunk.count)
            try onProgress(written)
        }
        guard written == entry.file.size else { throw BackupError.sizeMismatch(name) }
        guard hasher.finalizedHex() == entry.file.sha256 else { throw BackupError.checksumMismatch(name) }

        // The date decides "newer" in a later merge, so failing to set it is an error.
        do {
            try FileManager.default.setAttributes(
                [.modificationDate: Self.clampedDate(entry.file.modifiedAt)],
                ofItemAtPath: destination.path(percentEncoded: false)
            )
        } catch {
            throw BackupError.writeFailed(error.localizedDescription)
        }
        return written
    }
}

import Foundation

/// An open archive that passed every structural rule. Valid only inside
/// `BackupArchiveInspector.withArchive`.
struct BackupInspectedArchive {
    /// One entry other than the manifest: as the ZIP directory, as a checked path and as
    /// the manifest describes it. The three agree.
    struct Entry {
        var info: ZipEntryInfo
        var path: BackupArchivePath
        var file: BackupFileEntry
    }

    let reader: any ZipArchiveReading
    let manifest: BackupManifest
    let entries: [Entry]
    let summary: BackupArchiveSummary
}

/// Opens an archive and refuses it as a whole unless container, paths, limits and
/// manifest are all in order (docs/adr/0007, decision 6). No file data is read except
/// `manifest.json` and `catalog.json`.
enum BackupArchiveInspector {
    /// Runs `body` with the checked archive, holding the URL's security scope meanwhile.
    static func withArchive<T>(at url: URL, _ body: (BackupInspectedArchive) throws -> T) throws -> T {
        // `false` for files that need no scope (the app's own folders): not an error.
        let hasScope = url.startAccessingSecurityScopedResource()
        defer { if hasScope { url.stopAccessingSecurityScopedResource() } }

        let reader = try StoredZipReader(url: url)
        defer { reader.close() }
        return try body(inspect(reader))
    }

    static func inspect(_ reader: any ZipArchiveReading) throws -> BackupInspectedArchive {
        guard let manifestInfo = reader.entries.first(where: { $0.path == BackupFormat.manifestPath }) else {
            throw BackupError.notABackup("It has no manifest.")
        }
        guard reader.entries.count <= BackupLimits.maxEntryCount else {
            throw BackupError.limitExceeded("It holds too many files.")
        }
        let paths = try BackupArchivePath.validateSet(reader.entries.map(\.path))
        let manifestData = try reader.readData(of: manifestInfo, maxBytes: BackupLimits.maxManifestBytes)
        let manifest = try BackupManifestCodec.decode(manifestData)
        let entries = try match(zip(reader.entries, paths).map { ($0, $1) }, with: manifest)

        var summary = BackupArchiveSummary(manifest: manifest)
        summary.catalogItemCount = catalogItemCount(in: entries, reader: reader)
        return BackupInspectedArchive(reader: reader, manifest: manifest, entries: entries, summary: summary)
    }

    /// Pairs every entry but the manifest with its line in the manifest.
    /// - Throws: `BackupError.manifestMismatch` unless the two list the same files with
    ///   the same sizes.
    private static func match(
        _ found: [(ZipEntryInfo, BackupArchivePath)],
        with manifest: BackupManifest
    ) throws -> [BackupInspectedArchive.Entry] {
        var listed: [String: BackupFileEntry] = [:]
        for file in manifest.files { listed[file.path] = file }

        var entries: [BackupInspectedArchive.Entry] = []
        entries.reserveCapacity(found.count)
        for (info, path) in found where path.location != .manifest {
            guard let file = listed.removeValue(forKey: info.path) else {
                throw BackupError.manifestMismatch("It holds a file that its list does not name.")
            }
            guard file.size == info.size else {
                throw BackupError.manifestMismatch("A file has another size than its list says.")
            }
            entries.append(BackupInspectedArchive.Entry(info: info, path: path, file: file))
        }
        guard listed.isEmpty else {
            throw BackupError.manifestMismatch("A file that its list names is missing.")
        }
        return entries
    }

    /// Items in the archive's catalog, for the summary only; `nil` when there is none or
    /// it cannot be read (the prepare step then reports what is wrong with it).
    private static func catalogItemCount(
        in entries: [BackupInspectedArchive.Entry],
        reader: any ZipArchiveReading
    ) -> Int? {
        guard let entry = entries.first(where: { $0.path.location == .catalogFile }),
              let data = try? reader.readData(of: entry.info, maxBytes: CatalogLimits.maxCatalogFileBytes),
              let items = try? CatalogCodec.decode(data)
        else { return nil }
        return items.count
    }
}

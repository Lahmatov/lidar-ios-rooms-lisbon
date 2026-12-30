import Foundation

/// Which scans of an archive a merge takes.
struct BackupScanMerge: Equatable, Sendable {
    /// Not on the device yet.
    var added: [BackupScanKey] = []
    /// On the device, but the archive's copy is newer.
    var replaced: [BackupScanKey] = []
    /// On the device and not older than the archive's copy.
    var kept: [BackupScanKey] = []
}

/// The catalog a merge ends up with.
struct BackupCatalogMerge: Sendable {
    /// The device's items (also those this app version cannot read) and then the new ones.
    var contents: CatalogCodec.Contents
    var addedIDs: [UUID]
    var keptCount: Int
}

/// What an import does, worked out from lists and dates alone: no file system here, so
/// the rules of `BackupImportMode` are tested directly.
enum BackupMergePlanner {
    // MARK: Scans

    /// The merge rule: a scan is taken as a whole when the device does not have it or when
    /// the archive's copy changed later; the same second keeps the device's copy.
    /// - Parameters:
    ///   - device: the scans on the device with the date they last changed.
    ///   - archive: the readable scans of the archive with theirs.
    static func mergeScans(device: [BackupScanKey: Date], archive: [BackupScanKey: Date]) -> BackupScanMerge {
        var result = BackupScanMerge()
        for key in sorted(archive.keys) {
            guard let archiveDate = archive[key] else { continue }
            guard let deviceDate = device[key] else {
                result.added.append(key)
                continue
            }
            let isNewer = BackupManifest.wholeSeconds(archiveDate) > BackupManifest.wholeSeconds(deviceDate)
            if isNewer { result.replaced.append(key) } else { result.kept.append(key) }
        }
        return result
    }

    /// A stable order, so the same import always makes the same steps.
    static func sorted(_ keys: some Sequence<BackupScanKey>) -> [BackupScanKey] {
        keys.sorted { $0.relativePath < $1.relativePath }
    }

    // MARK: Catalog

    /// Adds the archive's items the device does not have. An item with an id the device
    /// knows stays as it is there, also when this app version cannot read it.
    /// - Throws: `BackupError.limitExceeded` when the catalog would hold too many items.
    static func mergeCatalog(
        device: CatalogCodec.Contents,
        archive: CatalogCodec.Contents
    ) throws -> BackupCatalogMerge {
        var known = Set(device.items.map(\.id))
        for entry in device.unreadable {
            if let text = entry["id"]?.stringValue, let id = UUID(uuidString: text) { known.insert(id) }
        }
        let added = archive.items.filter { !known.contains($0.id) }
        guard device.items.count + added.count <= CatalogLimits.maxItems else {
            throw BackupError.limitExceeded("The furniture catalog would hold too many items.")
        }
        var contents = device
        contents.items += added
        return BackupCatalogMerge(
            contents: contents, addedIDs: added.map(\.id), keptCount: archive.items.count - added.count
        )
    }

    // MARK: Moves

    /// The steps of a merge: whole scan folders, then the folders of the new catalog
    /// items, then the merged `catalog.json`.
    static func mergeMoves(scans: BackupScanMerge, itemFolders: [UUID], replacesCatalogFile: Bool) -> [BackupImportMove] {
        var paths = (scans.added + scans.replaced).map(\.relativePath)
        paths += itemFolders.map { BackupFormat.catalogDirectoryName + "/" + $0.uuidString }
        if replacesCatalogFile { paths.append(BackupFileCollector.catalogPath) }
        return paths.map { BackupImportMove(path: $0, hasStagedItem: true) }
    }

    /// The steps of a "replace all": the three folders as a whole. A folder the archive
    /// does not have is only moved away.
    /// - Parameters:
    ///   - stagedFolders: the top-level folders in the payload.
    ///   - keepsCatalog: leave the device's catalog alone, because the archive's cannot
    ///     be read.
    static func replaceAllMoves(stagedFolders: Set<String>, keepsCatalog: Bool) -> [BackupImportMove] {
        var folders = ScanKind.allCases.map(\.directoryName)
        if !keepsCatalog { folders.append(BackupFormat.catalogDirectoryName) }
        return folders.map { BackupImportMove(path: $0, hasStagedItem: stagedFolders.contains($0)) }
    }

    // MARK: Plans

    static func mergePlan(
        scans: BackupScanMerge, catalog: BackupCatalogMerge?, content: BackupValidatedContent
    ) -> BackupImportPlan {
        BackupImportPlan(
            mode: .merge,
            scansAdded: scans.added.count,
            scansReplaced: scans.replaced.count,
            scansKept: scans.kept.count,
            scansSkipped: content.scansSkipped,
            catalogItemsAdded: catalog?.addedIDs.count ?? 0,
            catalogItemsKept: catalog?.keptCount ?? 0,
            filesSkipped: content.filesSkipped
        )
    }

    static func replaceAllPlan(device: Set<BackupScanKey>, content: BackupValidatedContent) -> BackupImportPlan {
        let archive = Set(content.scanDates.keys)
        return BackupImportPlan(
            mode: .replaceAll,
            scansAdded: archive.subtracting(device).count,
            scansReplaced: archive.intersection(device).count,
            scansRemoved: device.subtracting(archive).count,
            scansSkipped: content.scansSkipped,
            catalogItemsAdded: content.catalog?.items.count ?? 0,
            filesSkipped: content.filesSkipped,
            replacesSettings: content.settings != nil
        )
    }
}

import Foundation

/// What an extracted archive really offers, after its JSON files went through the app's
/// own codecs.
struct BackupValidatedContent {
    /// The importable scans with the date they last changed, from the manifest.
    var scanDates: [BackupScanKey: Date] = [:]
    /// Scans left out because their metadata or floor plan is not readable.
    var scansSkipped = 0
    /// Files left out because a codec refused them.
    var filesSkipped = 0
    /// The archive's catalog; `nil` when it has none or it is not readable.
    var catalog: CatalogCodec.Contents?
    /// The archive has a `catalog.json` this app version cannot read. Its whole catalog
    /// part was left out, and a "replace all" keeps the catalog of the device.
    var isCatalogUnreadable = false
    /// Catalog items with a model or a thumbnail in the payload.
    var catalogItemsWithFiles = Set<UUID>()
    var settings: BackupSettingsSnapshot?

    /// - Throws: `BackupError.invalidContent` when importing would bring nothing. Also for
    ///   a "replace all" when the archive has scans and none of them is readable: it must
    ///   not delete every scan for an archive that cannot give any back.
    func requireSomethingToImport(mode: BackupImportMode) throws {
        let hasCatalog = catalog != nil || !catalogItemsWithFiles.isEmpty
        let hasOnlyUnreadableScans = scanDates.isEmpty && scansSkipped > 0
        let hasOtherContent = hasCatalog || settings != nil
        if hasOnlyUnreadableScans && (mode == .replaceAll || !hasOtherContent) {
            throw BackupError.invalidContent("Its scans can't be read by this version of ScanSpace.")
        }
        guard !scanDates.isEmpty || hasOtherContent else {
            throw BackupError.invalidContent("It holds no scans, furniture or settings.")
        }
    }
}

/// Checks the extracted files in the staging folder with the app's codecs and deletes
/// there what the app could not open. Documents is never touched.
struct BackupContentValidator {
    /// Largest `meta.json` accepted: it lists the names in one folder.
    static let maxMetaBytes = 4 * 1024 * 1024

    let payloadURL: URL
    let cancellation: BackupCancellation

    /// - Throws: `BackupError.cancelled`, `.readFailed`, `.writeFailed`.
    func validate(_ entries: [BackupInspectedArchive.Entry]) throws -> BackupValidatedContent {
        var content = BackupValidatedContent()
        var scans: [BackupScanKey: [BackupInspectedArchive.Entry]] = [:]
        var catalogFile: BackupInspectedArchive.Entry?
        for entry in entries {
            switch entry.path.location {
            case .manifest:
                break
            case .settings:
                content.settings = try settings(entry)
                if content.settings == nil { content.filesSkipped += 1 }
            case .scanFile(let kind, let id, _):
                scans[BackupScanKey(kind: kind, id: id), default: []].append(entry)
            case .catalogFile:
                catalogFile = entry
            case .catalogItemFile(let id, let name):
                if try acceptsCatalogItemFile(entry, named: name) {
                    content.catalogItemsWithFiles.insert(id)
                } else {
                    content.filesSkipped += 1
                }
            }
        }
        for (key, files) in scans {
            try cancellation.check()
            try validateScan(key, files: files, into: &content)
        }
        if let catalogFile {
            try validateCatalog(catalogFile, into: &content)
        }
        return content
    }

    // MARK: Scans

    private func validateScan(
        _ key: BackupScanKey,
        files: [BackupInspectedArchive.Entry],
        into content: inout BackupValidatedContent
    ) throws {
        guard try isReadable(key, files: files) else {
            try remove(payloadURL.appending(path: key.relativePath, directoryHint: .isDirectory))
            content.scansSkipped += 1
            return
        }
        var latest = Date.distantPast
        for file in files {
            let relative = Self.relativeComponents(of: file)
            // This app never writes such files (a capture's checkpoint, a half-made model).
            let isExportable = BackupContentRules.includesScanFile(components: relative, kind: key.kind)
            guard isExportable else {
                try remove(file.path.fileURL(in: payloadURL))
                content.filesSkipped += 1
                continue
            }
            latest = Swift.max(latest, BackupImportStaging.clampedDate(file.file.modifiedAt))
            guard key.kind == .room, let decode = Self.optionalFileCheck(for: relative) else { continue }
            let isAccepted = try accepts(file, maxBytes: decode.maxBytes, decode.check)
            if !isAccepted {
                try remove(file.path.fileURL(in: payloadURL))
                content.filesSkipped += 1
            }
        }
        content.scanDates[key] = BackupManifest.wholeSeconds(latest)
    }

    /// `meta.json` must belong to this folder; a room's `floorplan.json` must open.
    private func isReadable(_ key: BackupScanKey, files: [BackupInspectedArchive.Entry]) throws -> Bool {
        guard let metaFile = files.first(where: { Self.relativeComponents(of: $0) == [ScanStore.metaFileName] }),
              let data = try read(metaFile, maxBytes: Self.maxMetaBytes),
              let meta = try? ScanMeta.makeDecoder().decode(ScanMeta.self, from: data),
              meta.id == key.id, meta.kind == key.kind
        else { return false }
        if let thumbnail = meta.thumbnailFile, !ScanStore.isSafeRelativeFileName(thumbnail) { return false }

        guard key.kind == .room,
              let planFile = files.first(where: { Self.relativeComponents(of: $0) == [RoomScanLayout.floorPlanFileName] })
        else { return true }
        return try accepts(planFile, maxBytes: FloorPlanCodec.maxFileBytes) { _ = try FloorPlanCodec.decode($0) }
    }

    private struct OptionalFileCheck {
        var maxBytes: Int
        var check: (Data) throws -> Void
    }

    /// The codec of a room file the room opens without; `nil` for every other file.
    private static func optionalFileCheck(for relative: [String]) -> OptionalFileCheck? {
        if relative.count == 2, relative[0] == RoomScanLayout.layoutsDirectoryName,
           relative[1].hasSuffix("." + LayoutFileName.fileExtension) {
            return OptionalFileCheck(maxBytes: LayoutLimits.maxFileBytes) { _ = try LayoutCodec.decode($0) }
        }
        guard relative.count == 1 else { return nil }
        switch relative[0] {
        case RoomScanLayout.layoutDraftFileName:
            return OptionalFileCheck(maxBytes: LayoutLimits.maxFileBytes) { _ = try LayoutDraftCodec.decode($0) }
        case RoomScanLayout.finishesFileName:
            return OptionalFileCheck(maxBytes: FinishesLimits.maxFileBytes) { _ = try FinishesCodec.decode($0) }
        case RoomScanLayout.planEditFileName:
            return OptionalFileCheck(maxBytes: PlanEditCodec.maxFileBytes) { _ = try PlanEditCodec.decode($0) }
        default:
            return nil
        }
    }

    private static func relativeComponents(of entry: BackupInspectedArchive.Entry) -> [String] {
        guard case .scanFile(_, _, let relative) = entry.path.location else { return [] }
        return relative
    }

    // MARK: Catalog and settings

    private func validateCatalog(
        _ entry: BackupInspectedArchive.Entry,
        into content: inout BackupValidatedContent
    ) throws {
        if let data = try read(entry, maxBytes: CatalogLimits.maxCatalogFileBytes),
           let catalog = try? CatalogCodec.decodeFile(data) {
            content.catalog = catalog
            return
        }
        try remove(payloadURL.appending(path: BackupFormat.catalogDirectoryName, directoryHint: .isDirectory))
        content.isCatalogUnreadable = true
        content.catalogItemsWithFiles = []
        content.filesSkipped += 1
    }

    /// The size limits `CatalogFileStore` applies when the app itself installs a model or
    /// a thumbnail hold for an archive too. A larger file is deleted from the staging
    /// folder; its item then comes without it, as if the file had been deleted in Files.
    private func acceptsCatalogItemFile(_ entry: BackupInspectedArchive.Entry, named name: String) throws -> Bool {
        let limit = name == CatalogLayout.modelFileName
            ? CatalogLimits.maxModelFileBytes
            : CatalogLimits.maxThumbnailFileBytes
        guard entry.file.size > Int64(limit) else { return true }
        let url = entry.path.fileURL(in: payloadURL)
        try remove(url)
        // An item folder that is empty now is not installed.
        let folder = url.deletingLastPathComponent()
        let isEmpty = (try? BackupFileSystem.names(in: folder))?.isEmpty ?? false
        if isEmpty { try remove(folder) }
        return false
    }

    private func settings(_ entry: BackupInspectedArchive.Entry) throws -> BackupSettingsSnapshot? {
        guard let data = try read(entry, maxBytes: BackupLimits.maxSettingsBytes) else { return nil }
        return try? BackupSettingsCodec.decode(data)
    }

    // MARK: Files

    private func accepts(
        _ entry: BackupInspectedArchive.Entry,
        maxBytes: Int,
        _ check: (Data) throws -> Void
    ) throws -> Bool {
        guard let data = try read(entry, maxBytes: maxBytes) else { return false }
        do {
            try check(data)
            return true
        } catch {
            return false
        }
    }

    /// The extracted file; `nil` when it is larger than its codec allows.
    private func read(_ entry: BackupInspectedArchive.Entry, maxBytes: Int) throws -> Data? {
        do {
            return try BackupFileSystem.readData(at: entry.path.fileURL(in: payloadURL), maxBytes: maxBytes)
        } catch {
            throw BackupError.readFailed("An extracted file can't be read back.")
        }
    }

    private func remove(_ url: URL) throws {
        do {
            try BackupFileSystem.remove(url)
        } catch {
            throw BackupError.writeFailed(error.localizedDescription)
        }
    }
}

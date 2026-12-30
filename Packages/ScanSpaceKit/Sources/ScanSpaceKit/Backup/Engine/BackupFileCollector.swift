import Foundation

/// The few file-system calls backup and restore need. Attributes come from
/// `FileManager.attributesOfItem`, which describes a symbolic link itself and never
/// follows it.
enum BackupFileSystem {
    struct Item {
        var isRegularFile: Bool
        var isDirectory: Bool
        var size: Int64
        var modifiedAt: Date
    }

    /// `nil` when nothing is there.
    static func item(at url: URL) -> Item? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: linkPath(of: url)) else { return nil }
        let type = attributes[.type] as? FileAttributeType
        return Item(
            isRegularFile: type == .typeRegular,
            isDirectory: type == .typeDirectory,
            size: (attributes[.size] as? NSNumber)?.int64Value ?? 0,
            modifiedAt: (attributes[.modificationDate] as? Date) ?? Date(timeIntervalSince1970: 0)
        )
    }

    static func exists(_ url: URL) -> Bool {
        item(at: url) != nil
    }

    /// The names in `directory`, hidden ones included, sorted.
    static func names(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)).sorted()
    }

    /// - Throws: `BackupError.writeFailed`.
    static func createDirectory(_ url: URL) throws {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw BackupError.writeFailed(error.localizedDescription)
        }
    }

    /// Deletes `url` when it exists; nothing there is no error.
    static func remove(_ url: URL) throws {
        guard exists(url) else { return }
        try FileManager.default.removeItem(at: url)
    }

    /// The whole file at `url`; `nil` when it is not a regular file of at most
    /// `maxBytes` (checked before anything is read).
    static func readData(at url: URL, maxBytes: Int) throws -> Data? {
        guard let item = item(at: url), item.isRegularFile, item.size <= Int64(maxBytes) else { return nil }
        return try Data(contentsOf: url)
    }

    /// `error` as a `BackupError`, for failures of system calls.
    static func backupError(_ error: any Error) -> BackupError {
        (error as? BackupError) ?? .writeFailed(error.localizedDescription)
    }

    /// Without a trailing slash: `a/link/` would name the link's target.
    private static func linkPath(of url: URL) -> String {
        var path = url.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }
}

/// One scan of either kind. The folder below Documents (and in an archive) is
/// `relativePath`.
struct BackupScanKey: Hashable, Sendable {
    var kind: ScanKind
    var id: UUID

    var relativePath: String { kind.directoryName + "/" + id.uuidString }
}

/// One file (or a small generated one) that an export writes.
struct BackupSourceFile: Sendable {
    enum Content: Sendable {
        case file(URL)
        case data(Data)
    }

    var path: BackupArchivePath
    var content: Content
    var size: Int64
    var modifiedAt: Date
}

/// Lists what an export holds. File contents are not read, except the small JSON files a
/// single room's catalog is filtered with.
///
/// Only regular files are listed: symbolic links are neither exported nor followed. A
/// file whose path `BackupArchivePath` refuses (too deep, too long), or that differs from
/// an earlier one only in letter case, is left out, because an archive with it could not
/// be imported again.
struct BackupFileCollector: Sendable {
    let locations: BackupLocations

    /// Components of a scan folder in an archive (`Rooms/<UUID>`).
    private static let scanFolderDepth = 2

    /// Everything `scope` exports except the manifest, sorted by path.
    /// - Parameters:
    ///   - settings: written as `settings.json` in a whole backup, never for one scan.
    ///   - now: the date of generated files.
    /// - Throws: `BackupError.sourceUnreadable`.
    func files(for scope: BackupScope, settings: BackupSettingsSnapshot, now: Date) throws -> [BackupSourceFile] {
        let candidates: [BackupSourceFile]
        switch scope {
        case .everything:
            candidates = try wholeBackup(settings: settings, now: now)
        case .scan(let id, let kind):
            candidates = try singleScan(BackupScanKey(kind: kind, id: id), now: now)
        }
        var accepted = BackupPathSet()
        var result: [BackupSourceFile] = []
        for file in candidates.sorted(by: { $0.path.path < $1.path.path }) {
            let isNew = accepted.insert(file.path)
            if isNew { result.append(file) }
        }
        return result
    }

    // MARK: Scans

    /// The scans of `kind` in Documents: folders with a canonical UUID name and a
    /// `meta.json`.
    func scans(of kind: ScanKind) throws -> [BackupScanKey] {
        let directory = locations.directoryURL(for: kind)
        return try names(in: directory).compactMap { name in
            guard let id = UUID(uuidString: name), id.uuidString == name else { return nil }
            let key = BackupScanKey(kind: kind, id: id)
            return hasMetadata(key) ? key : nil
        }
    }

    func folderURL(of scan: BackupScanKey) -> URL {
        locations.directoryURL(for: scan.kind).appending(path: scan.id.uuidString, directoryHint: .isDirectory)
    }

    /// The files of one scan folder that belong in a backup.
    func scanFiles(_ scan: BackupScanKey) throws -> [BackupSourceFile] {
        var result: [BackupSourceFile] = []
        try walk(folderURL(of: scan), scan: scan, parents: [], into: &result)
        return result
    }

    /// When a scan last changed: the latest modification date of the files a backup would
    /// hold, in whole seconds. `nil` for an empty folder.
    func changeDate(of scan: BackupScanKey) throws -> Date? {
        try scanFiles(scan).map { BackupManifest.wholeSeconds($0.modifiedAt) }.max()
    }

    private func hasMetadata(_ scan: BackupScanKey) -> Bool {
        let url = folderURL(of: scan).appending(path: ScanStore.metaFileName, directoryHint: .notDirectory)
        return BackupFileSystem.item(at: url)?.isRegularFile == true
    }

    private func walk(
        _ directory: URL,
        scan: BackupScanKey,
        parents: [String],
        into result: inout [BackupSourceFile]
    ) throws {
        for name in try names(in: directory) {
            let url = directory.appending(path: name, directoryHint: .notDirectory)
            guard let item = BackupFileSystem.item(at: url) else { continue }
            let components = parents + [name]
            if item.isDirectory {
                let isExcluded = parents.isEmpty && BackupContentRules.excludedScanTopLevelNames.contains(name)
                // Deeper folders cannot hold a file with an allowed path.
                let isTooDeep = components.count + Self.scanFolderDepth >= BackupLimits.maxPathDepth
                if !isExcluded && !isTooDeep && !name.hasPrefix(".") {
                    let folder = directory.appending(path: name, directoryHint: .isDirectory)
                    try walk(folder, scan: scan, parents: components, into: &result)
                }
                continue
            }
            guard item.isRegularFile, BackupContentRules.includesScanFile(components: components, kind: scan.kind) else {
                continue
            }
            let path = scan.relativePath + "/" + components.joined(separator: "/")
            append(path, url: url, item: item, to: &result)
        }
    }

    // MARK: Scopes

    private func wholeBackup(settings: BackupSettingsSnapshot, now: Date) throws -> [BackupSourceFile] {
        var result: [BackupSourceFile] = []
        for kind in ScanKind.allCases {
            for scan in try scans(of: kind) {
                result += try scanFiles(scan)
            }
        }
        let catalogFile = CatalogLayout.catalogFileURL(inCatalog: locations.catalogURL)
        if let item = BackupFileSystem.item(at: catalogFile), item.isRegularFile {
            append(Self.catalogPath, url: catalogFile, item: item, to: &result)
        }
        for name in try names(in: locations.catalogURL) {
            guard let id = UUID(uuidString: name), id.uuidString == name else { continue }
            result += catalogItemFiles(id)
        }
        let data = try BackupSettingsCodec.encode(settings)
        result += try generated(data, path: BackupFormat.settingsPath, modifiedAt: now)
        return result
    }

    private func singleScan(_ scan: BackupScanKey, now: Date) throws -> [BackupSourceFile] {
        guard hasMetadata(scan) else {
            throw BackupError.sourceUnreadable("This scan no longer exists.")
        }
        var result = try scanFiles(scan)
        if scan.kind == .room {
            result += try referencedCatalogFiles(for: folderURL(of: scan), now: now)
        }
        return result
    }

    // MARK: Catalog

    static let catalogPath = CatalogLayout.directoryName + "/" + CatalogLayout.catalogFileName

    private func catalogItemFiles(_ id: UUID) -> [BackupSourceFile] {
        let folder = CatalogLayout.itemDirectory(for: id, inCatalog: locations.catalogURL)
        var result: [BackupSourceFile] = []
        for name in BackupContentRules.catalogItemFileNames.sorted() {
            let url = folder.appending(path: name, directoryHint: .notDirectory)
            guard let item = BackupFileSystem.item(at: url), item.isRegularFile else { continue }
            let path = CatalogLayout.directoryName + "/" + id.uuidString + "/" + name
            append(path, url: url, item: item, to: &result)
        }
        return result
    }

    /// A `catalog.json` with only the user's items the room refers to, and their files.
    /// Nothing when the room uses none of them, or when the catalog cannot be read: the
    /// room is worth exporting without it.
    private func referencedCatalogFiles(for scanFolder: URL, now: Date) throws -> [BackupSourceFile] {
        let used = referencedItemIDs(in: scanFolder)
        let catalogFile = CatalogLayout.catalogFileURL(inCatalog: locations.catalogURL)
        guard !used.isEmpty,
              let data = try? BackupFileSystem.readData(at: catalogFile, maxBytes: CatalogLimits.maxCatalogFileBytes),
              let items = try? CatalogCodec.decode(data)
        else { return [] }
        let kept = items.filter { used.contains($0.id) }
        guard !kept.isEmpty else { return [] }

        let filtered: Data
        do {
            filtered = try CatalogCodec.encode(kept)
        } catch {
            throw BackupError.sourceUnreadable("The furniture catalog can't be read.")
        }
        var result = try generated(filtered, path: Self.catalogPath, modifiedAt: now)
        for item in kept {
            result += catalogItemFiles(item.id)
        }
        return result
    }

    /// The catalog items the room's readable layouts and its draft place.
    private func referencedItemIDs(in scanFolder: URL) -> Set<UUID> {
        var ids = Set<UUID>()
        let layouts = RoomScanLayout.layoutsDirectory(in: scanFolder)
        for name in (try? names(in: layouts)) ?? [] where name.hasSuffix("." + LayoutFileName.fileExtension) {
            let url = layouts.appending(path: name, directoryHint: .notDirectory)
            guard let data = try? BackupFileSystem.readData(at: url, maxBytes: LayoutLimits.maxFileBytes),
                  let layout = try? LayoutCodec.decode(data)
            else { continue }
            ids.formUnion(layout.placements.map(\.itemID))
        }
        let draftURL = RoomScanLayout.layoutDraftURL(in: scanFolder)
        if let data = try? BackupFileSystem.readData(at: draftURL, maxBytes: LayoutLimits.maxFileBytes),
           let draft = try? LayoutDraftCodec.decode(data) {
            ids.formUnion(draft.layout.placements.map(\.itemID))
        }
        return ids
    }

    // MARK: Helpers

    /// The names in `directory`; none when it does not exist.
    private func names(in directory: URL) throws -> [String] {
        guard BackupFileSystem.item(at: directory)?.isDirectory == true else { return [] }
        do {
            return try BackupFileSystem.names(in: directory)
        } catch {
            throw BackupError.sourceUnreadable(error.localizedDescription)
        }
    }

    private func append(_ path: String, url: URL, item: BackupFileSystem.Item, to result: inout [BackupSourceFile]) {
        guard let checked = try? BackupArchivePath(path) else { return }
        result.append(BackupSourceFile(
            path: checked, content: .file(url), size: item.size, modifiedAt: item.modifiedAt
        ))
    }

    private func generated(_ data: Data, path: String, modifiedAt: Date) throws -> [BackupSourceFile] {
        let checked = try BackupArchivePath(path)
        return [BackupSourceFile(
            path: checked, content: .data(data), size: Int64(data.count), modifiedAt: modifiedAt
        )]
    }
}

/// The paths of an export so far, with the set rules of `BackupArchivePath.validateSet`:
/// iOS tells `a.jpg` and `A.jpg` apart, an importer refuses an archive that holds both.
struct BackupPathSet {
    private var fileKeys = Set<String>()
    private var folderKeys = Set<String>()

    /// - Returns: `false` when `path` cannot stand next to the paths inserted before it.
    mutating func insert(_ path: BackupArchivePath) -> Bool {
        let key = path.collisionKey
        guard !fileKeys.contains(key), !folderKeys.contains(key) else { return false }
        var folders: [String] = []
        var prefix = ""
        for component in key.split(separator: "/").map(String.init).dropLast() {
            prefix = prefix.isEmpty ? component : prefix + "/" + component
            guard !fileKeys.contains(prefix) else { return false }
            folders.append(prefix)
        }
        fileKeys.insert(key)
        folderKeys.formUnion(folders)
        return true
    }
}

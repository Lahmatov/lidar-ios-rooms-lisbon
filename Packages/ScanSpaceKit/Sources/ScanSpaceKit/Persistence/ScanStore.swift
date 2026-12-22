import Foundation

/// File-system backed scan store.
///
/// Layout:
/// ```
/// <root>/Objects/<uuid>/meta.json
/// <root>/Rooms/<uuid>/meta.json
/// ```
/// The store is a value type holding only a root URL and injected clocks, so it
/// is trivially `Sendable`. Each operation uses `FileManager.default` directly.
public struct ScanStore: ScanStoring {
    public static let metaFileName = "meta.json"

    public let rootURL: URL
    private let now: @Sendable () -> Date
    private let makeID: @Sendable () -> UUID

    /// - Parameters:
    ///   - rootURL: Usually the app's Documents directory. Tests pass a temp directory.
    ///   - now: Injected clock. Dates are truncated to whole seconds because `meta.json`
    ///     stores ISO-8601 without fractional seconds; truncating keeps the in-memory
    ///     value equal to what is read back.
    ///   - makeID: Injected UUID factory for deterministic tests.
    public init(
        rootURL: URL,
        now: @escaping @Sendable () -> Date = { Date() },
        makeID: @escaping @Sendable () -> UUID = { UUID() }
    ) {
        self.rootURL = rootURL
        self.now = now
        self.makeID = makeID
    }

    // MARK: - Paths

    public func directoryURL(for kind: ScanKind) -> URL {
        rootURL.appending(path: kind.directoryName, directoryHint: .isDirectory)
    }

    public func folderURL(id: UUID, kind: ScanKind) -> URL {
        directoryURL(for: kind).appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    func metaURL(id: UUID, kind: ScanKind) -> URL {
        folderURL(id: id, kind: kind).appending(path: Self.metaFileName, directoryHint: .notDirectory)
    }

    // MARK: - ScanStoring

    public func prepareDirectories() throws {
        for kind in ScanKind.allCases {
            try createDirectory(directoryURL(for: kind))
        }
    }

    public func list(_ kind: ScanKind) throws -> [ScanMeta] {
        let directory = directoryURL(for: kind)
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: directory.path(percentEncoded: false)) else { return [] }

        let entries: [URL]
        do {
            entries = try fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            throw ScanStoreError.fileSystem(error.localizedDescription)
        }

        let metas = entries.compactMap { entry -> ScanMeta? in
            guard let id = UUID(uuidString: entry.lastPathComponent) else { return nil }
            // Skip unreadable or mismatching metadata instead of failing the whole list:
            // one broken folder (e.g. edited in the Files app) must not hide all other scans.
            return try? readMeta(id: id, kind: kind)
        }
        return metas.sorted(by: Self.newestFirst)
    }

    public func meta(id: UUID, kind: ScanKind) throws -> ScanMeta {
        try readMeta(id: id, kind: kind)
    }

    public func create(kind: ScanKind, name: String) throws -> ScanMeta {
        let normalized = try ScanNameValidator.normalize(name)
        let meta = ScanMeta(id: makeID(), kind: kind, name: normalized, createdAt: currentDate())
        let folder = folderURL(id: meta.id, kind: kind)
        try createDirectory(folder)
        do {
            try write(meta)
        } catch {
            // Don't leave an orphan folder without meta.json behind.
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return meta
    }

    public func rename(id: UUID, kind: ScanKind, to newName: String) throws -> ScanMeta {
        let normalized = try ScanNameValidator.normalize(newName)
        return try update(id: id, kind: kind) { meta in
            meta.name = normalized
        }
    }

    public func delete(id: UUID, kind: ScanKind) throws {
        let folder = folderURL(id: id, kind: kind)
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else {
            throw ScanStoreError.scanNotFound(id)
        }
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            throw ScanStoreError.fileSystem(error.localizedDescription)
        }
    }

    public func syncFileList(id: UUID, kind: ScanKind, thumbnailFile: String?) throws -> ScanMeta {
        if let thumbnailFile {
            try Self.validateRelativeFileName(thumbnailFile)
        }
        let files = try fileNames(id: id, kind: kind)
        if let thumbnailFile, !files.contains(thumbnailFile) {
            throw ScanStoreError.missingFile(thumbnailFile)
        }
        return try update(id: id, kind: kind) { meta in
            meta.files = files
            if let thumbnailFile {
                meta.thumbnailFile = thumbnailFile
            } else if let existing = meta.thumbnailFile, !files.contains(existing) {
                meta.thumbnailFile = nil
            }
        }
    }

    // MARK: - Helpers

    /// Newest first; ties broken by name then id so the order is fully deterministic.
    static func newestFirst(_ lhs: ScanMeta, _ rhs: ScanMeta) -> Bool {
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
        switch lhs.name.localizedStandardCompare(rhs.name) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    /// Accepts plain file names only (no path separators, no `..`), so metadata can
    /// never point outside its scan folder.
    static func validateRelativeFileName(_ name: String) throws {
        guard isSafeRelativeFileName(name) else { throw ScanStoreError.invalidFileName(name) }
    }

    public static func isSafeRelativeFileName(_ name: String) -> Bool {
        !(name.isEmpty || name == "." || name == ".." || name.contains("/") || name.contains("\\"))
    }

    private func update(
        id: UUID,
        kind: ScanKind,
        _ mutate: (inout ScanMeta) -> Void
    ) throws -> ScanMeta {
        var meta = try readMeta(id: id, kind: kind)
        mutate(&meta)
        meta.modifiedAt = currentDate()
        try write(meta)
        return meta
    }

    private func readMeta(id: UUID, kind: ScanKind) throws -> ScanMeta {
        let folder = folderURL(id: id, kind: kind)
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else {
            throw ScanStoreError.scanNotFound(id)
        }
        let meta: ScanMeta
        do {
            let data = try Data(contentsOf: metaURL(id: id, kind: kind))
            meta = try ScanMeta.makeDecoder().decode(ScanMeta.self, from: data)
        } catch {
            throw ScanStoreError.corruptedMetadata(id)
        }
        // A folder copied/renamed in the Files app keeps the original's meta.json.
        // Writing it back would overwrite the *other* scan's metadata, so reject it.
        guard meta.id == id, meta.kind == kind else {
            throw ScanStoreError.corruptedMetadata(id)
        }
        return meta
    }

    private func write(_ meta: ScanMeta) throws {
        do {
            let data = try ScanMeta.makeEncoder().encode(meta)
            try data.write(to: metaURL(id: meta.id, kind: meta.kind), options: .atomic)
        } catch {
            throw ScanStoreError.fileSystem(error.localizedDescription)
        }
    }

    private func createDirectory(_ url: URL) throws {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw ScanStoreError.fileSystem(error.localizedDescription)
        }
    }

    private func fileNames(id: UUID, kind: ScanKind) throws -> [String] {
        let folder = folderURL(id: id, kind: kind)
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else {
            throw ScanStoreError.scanNotFound(id)
        }
        do {
            return try FileManager.default
                .contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                .map(\.lastPathComponent)
                // An in-progress model (left behind if the app was killed mid-reconstruction)
                // is not a scan file.
                .filter { $0 != Self.metaFileName && !ModelInstaller.isPartialFileName($0) }
                .sorted()
        } catch {
            throw ScanStoreError.fileSystem(error.localizedDescription)
        }
    }

    private func currentDate() -> Date {
        Date(timeIntervalSince1970: now().timeIntervalSince1970.rounded(.down))
    }
}

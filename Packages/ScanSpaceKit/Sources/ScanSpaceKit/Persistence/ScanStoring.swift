import Foundation

/// Abstraction over scan persistence so view models can be tested with fakes.
public protocol ScanStoring: Sendable {
    /// Creates `Objects/` and `Rooms/` so they are visible in the Files app even before the first scan.
    func prepareDirectories() throws
    /// All valid scans of a kind, newest first. Folders without a readable `meta.json` are skipped.
    func list(_ kind: ScanKind) throws -> [ScanMeta]
    func meta(id: UUID, kind: ScanKind) throws -> ScanMeta
    func create(kind: ScanKind, name: String) throws -> ScanMeta
    func rename(id: UUID, kind: ScanKind, to newName: String) throws -> ScanMeta
    func delete(id: UUID, kind: ScanKind) throws
    /// Re-reads the folder contents into `meta.files` (and optionally sets the thumbnail).
    func syncFileList(id: UUID, kind: ScanKind, thumbnailFile: String?) throws -> ScanMeta
    func folderURL(id: UUID, kind: ScanKind) -> URL
    /// The folder that holds the scan folders of `kind` (`Objects/`, `Rooms/`). Phase 7:
    /// `CachingScanStore` keys its cache on this folder's modification date.
    func directoryURL(for kind: ScanKind) -> URL
    /// Forgets anything the store remembers about its listings, so the next `list` reads
    /// the disk (Phase 7: an explicit refresh, e.g. pull-to-refresh). Stores without a
    /// cache do nothing.
    func invalidateListCache()
}

extension ScanStoring {
    public func invalidateListCache() {}

    /// The parent of a scan folder: every store keeps the scans of a kind side by side.
    public func directoryURL(for kind: ScanKind) -> URL {
        folderURL(id: ScanStoringDefaults.placeholderID, kind: kind).deletingLastPathComponent()
    }
}

enum ScanStoringDefaults {
    /// Any id works: only the parent of the folder URL is used.
    static let placeholderID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
}

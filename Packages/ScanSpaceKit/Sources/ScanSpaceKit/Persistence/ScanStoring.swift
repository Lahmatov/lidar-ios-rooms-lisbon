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
}

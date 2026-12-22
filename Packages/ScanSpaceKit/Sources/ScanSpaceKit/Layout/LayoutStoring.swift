import Foundation

extension RoomScanLayout {
    /// Folder of a room scan's furniture layouts (`<scan>/layouts/`).
    public static let layoutsDirectoryName = "layouts"

    public static func layoutsDirectory(in scanFolder: URL) -> URL {
        scanFolder.appending(path: layoutsDirectoryName, directoryHint: .isDirectory)
    }
}

/// Limits of layout files. The folder is visible in the Files app, so a damaged or
/// hostile file must not exhaust memory.
public enum LayoutLimits {
    public static let maxNameLength = 60
    /// Most layouts one room scan may have.
    public static let maxLayoutsPerScan = 100
    /// Most placements one layout may hold.
    public static let maxPlacements = 2_000
    /// Largest layout file the app reads, in bytes.
    public static let maxFileBytes = 2 * 1024 * 1024
    /// Name of the layout the app creates when a scan has none.
    public static let defaultLayoutName = "Layout 1"
}

public enum LayoutError: Error, Equatable, Sendable, LocalizedError {
    /// Empty after trimming, or nothing usable is left for a file name.
    case invalidName
    case nameTooLong(maxLength: Int)
    /// Another layout of this scan has the same name (compared without case) or the
    /// same file name.
    case nameTaken(String)
    case notFound(String)
    /// The file exists but is not a readable layout (damaged, too large, not JSON).
    case unreadable(String)
    /// The file was written by a newer app version.
    case unsupportedSchemaVersion(Int)
    case writeFailed(String)
    /// The scan already has `LayoutLimits.maxLayoutsPerScan` layouts.
    case tooManyLayouts

    public var errorDescription: String? {
        switch self {
        case .invalidName:
            "The layout name must not be empty."
        case .nameTooLong(let maxLength):
            "The layout name must be at most \(maxLength) characters."
        case .nameTaken(let name):
            "A layout named “\(name)” already exists."
        case .notFound(let name):
            "The layout “\(name)” no longer exists. It may have been deleted in the Files app."
        case .unreadable(let reason):
            "The layout can't be read. \(reason)"
        case .unsupportedSchemaVersion(let version):
            "This layout was saved by a newer version of ScanSpace (format \(version))."
        case .writeFailed(let reason):
            "The layout couldn't be saved. \(reason)"
        case .tooManyLayouts:
            "This room has too many layouts. Delete one first."
        }
    }
}

/// Reads and writes the named furniture layouts of a room scan
/// (`<scan>/layouts/<name>.json`), so view models can be tested without the file system.
///
/// - `folder` is always the scan folder (`ScanStoring.folderURL(id:kind:)`), not the
///   `layouts` folder.
/// - Layouts are addressed by their user-visible name. Names are normalised (trimmed,
///   single line, at most `LayoutLimits.maxNameLength` characters) and compared without
///   case; the file name is a safe form of the name.
/// - Every call is synchronous and may block on file IO; callers on the main actor run
///   them through `BlockingWork.run`. Writes are atomic.
/// - None of the calls updates `meta.json`; call `ScanStoring.syncFileList` after the
///   first layout of a scan was written.
public protocol LayoutStoring: Sendable {
    /// Names of all readable layouts, sorted like the Files app (`Layout 2` before
    /// `Layout 10`). Empty when the scan has no `layouts` folder. Unreadable files are
    /// skipped, so one damaged file never hides the others.
    func layoutNames(inScanFolder folder: URL) throws -> [String]

    /// - Throws: `LayoutError.notFound`, `.unreadable`, `.unsupportedSchemaVersion`.
    func loadLayout(named name: String, inScanFolder folder: URL) throws -> FurnitureLayout

    /// Writes `layout` under `layout.name`, creating the `layouts` folder or replacing
    /// the layout of that name. A file of that name that is not a readable layout (e.g.
    /// damaged, or written by a newer app version) is never overwritten.
    /// - Throws: `LayoutError.invalidName`, `.nameTooLong`, `.tooManyLayouts`, `.writeFailed`,
    ///   `.nameTaken` when an unreadable file already uses the layout's file name.
    func saveLayout(_ layout: FurnitureLayout, inScanFolder folder: URL) throws

    /// Creates and stores an empty layout.
    /// - Throws: `LayoutError.nameTaken` when the name is in use, and the `saveLayout` errors.
    func createLayout(named name: String, inScanFolder folder: URL) throws -> FurnitureLayout

    /// - Returns: the layout under its new name.
    /// - Throws: `LayoutError.notFound`, `.nameTaken`, `.invalidName`, `.nameTooLong`, `.writeFailed`.
    ///   Renaming to the same name with different letter case is allowed.
    func renameLayout(named name: String, to newName: String, inScanFolder folder: URL) throws -> FurnitureLayout

    /// Copies a layout, giving every placement of the copy a new id.
    /// - Returns: the copy.
    /// - Throws: `LayoutError.notFound`, `.nameTaken`, `.tooManyLayouts`, and the `saveLayout` errors.
    func duplicateLayout(named name: String, as newName: String, inScanFolder folder: URL) throws -> FurnitureLayout

    /// - Throws: `LayoutError.notFound`, `.writeFailed`.
    func deleteLayout(named name: String, inScanFolder folder: URL) throws
}

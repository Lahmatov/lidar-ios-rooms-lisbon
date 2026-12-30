import Foundation

/// File layout of the user's furniture catalog (`Documents/Catalog/`):
///
/// ```
/// catalog.json           the user's items (`FurnitureItem`), see `CatalogLimits`
/// <itemId>/model.usdz    optional normalised 3D model of one item
/// <itemId>/thumbnail.jpg optional preview of one item
/// ```
///
/// Built-in items (generic boxes, the bundled IKEA set) are not stored here unless the
/// user edits them or attaches a model.
public enum CatalogLayout {
    public static let directoryName = "Catalog"
    public static let catalogFileName = "catalog.json"
    public static let modelFileName = "model.usdz"
    public static let thumbnailFileName = "thumbnail.jpg"

    /// `Documents/Catalog/`.
    public static func catalogDirectory(inDocuments documents: URL) -> URL {
        documents.appending(path: directoryName, directoryHint: .isDirectory)
    }

    public static func catalogFileURL(inCatalog catalog: URL) -> URL {
        catalog.appending(path: catalogFileName, directoryHint: .notDirectory)
    }

    /// `<catalog>/<itemId>/`.
    public static func itemDirectory(for id: UUID, inCatalog catalog: URL) -> URL {
        catalog.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    /// `<itemId>/model.usdz`, the value stored in `FurnitureItem.modelPath`.
    public static func modelRelativePath(for id: UUID) -> String {
        "\(id.uuidString)/\(modelFileName)"
    }

    /// `<itemId>/thumbnail.jpg`, the value stored in `FurnitureItem.thumbnailPath`.
    public static func thumbnailRelativePath(for id: UUID) -> String {
        "\(id.uuidString)/\(thumbnailFileName)"
    }

    /// The file a stored relative path (`FurnitureItem.modelPath` / `thumbnailPath`)
    /// points to.
    ///
    /// `catalog.json` can be edited in the Files app, so the path is not trusted: `nil`
    /// for an empty or absolute path, a backslash, or any `.` / `..` / empty component,
    /// which keeps the result inside `catalog`. Does not check that the file exists.
    public static func resolve(relativePath: String, inCatalog catalog: URL) -> URL? {
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/"), !relativePath.contains("\\") else {
            return nil
        }
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard components.count <= maxRelativePathComponents else { return nil }
        for component in components {
            guard !component.isEmpty, component != ".", component != ".." else { return nil }
        }
        var url = catalog
        for (index, component) in components.enumerated() {
            let isLast = index == components.count - 1
            url = url.appending(path: component, directoryHint: isLast ? .notDirectory : .isDirectory)
        }
        return url
    }

    /// Deepest relative path `resolve` accepts (`<itemId>/<file>` needs two).
    public static let maxRelativePathComponents = 4
}

/// Size limits of the catalog. They keep a damaged or hostile file (the folder is
/// visible in the Files app) from exhausting memory or storage.
public enum CatalogLimits {
    public static let currentSchemaVersion = 1
    /// Most items `catalog.json` may hold.
    public static let maxItems = 5_000
    /// Largest `catalog.json` the app reads, in bytes.
    public static let maxCatalogFileBytes = 8 * 1024 * 1024
    /// Largest `model.usdz` the app installs for one item, in bytes.
    public static let maxModelFileBytes = 150 * 1024 * 1024
    /// Largest `thumbnail.jpg` the app installs for one item, in bytes.
    public static let maxThumbnailFileBytes = 5 * 1024 * 1024
}

public enum CatalogError: Error, Equatable, Sendable, LocalizedError {
    /// `catalog.json` exists but cannot be used (damaged, too large, not JSON).
    case unreadable(String)
    /// `catalog.json` was written by a newer app version.
    case unsupportedSchemaVersion(Int)
    case writeFailed(String)
    /// The item cannot be stored; the text is a user-facing reason.
    case invalidItem(String)
    case itemNotFound(UUID)
    /// The catalog already holds `CatalogLimits.maxItems` items.
    case tooManyItems
    /// A model or thumbnail above the size limit; the text names the file.
    case fileTooLarge(String)
    /// A file that should be installed does not exist; the text names it.
    case missingFile(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let reason):
            "The furniture catalog can't be read. \(reason)"
        case .unsupportedSchemaVersion(let version):
            "The furniture catalog was saved by a newer version of ScanSpace (format \(version))."
        case .writeFailed(let reason):
            "The furniture catalog couldn't be saved. \(reason)"
        case .invalidItem(let reason):
            reason
        case .itemNotFound:
            "This item is no longer in the catalog."
        case .tooManyItems:
            "The catalog is full. Delete some items first."
        case .fileTooLarge(let name):
            "“\(name)” is too large to add to the catalog."
        case .missingFile(let name):
            "“\(name)” does not exist."
        }
    }
}

/// Persistence of the user's catalog items and their files, so view models and the
/// model pipeline can be tested without the file system.
///
/// Every call is synchronous and may block on file IO; callers on the main actor run
/// them through `BlockingWork.run`. Implementations must be safe to call from several
/// threads at once (a read-modify-write of `catalog.json` must not lose an update) and
/// must write atomically, so a crash never leaves a half-written `catalog.json`.
public protocol CatalogStoring: Sendable {
    /// The catalog folder (`Documents/Catalog/`), for `CatalogLayout.resolve`.
    var catalogDirectory: URL { get }

    /// Creates the catalog folder so it is visible in the Files app.
    func prepareDirectory() throws

    /// The user's items in stored order; empty when there is no `catalog.json` yet.
    /// - Throws: `CatalogError.unreadable` / `.unsupportedSchemaVersion`.
    func loadItems() throws -> [FurnitureItem]

    /// Inserts `item`, or replaces the stored item with the same id (keeping its
    /// position). The item is passed through `FurnitureItem.validated()` first.
    /// - Returns: the item as stored.
    /// - Throws: `CatalogError.invalidItem`, `.tooManyItems`, `.unreadable`, `.writeFailed`.
    @discardableResult
    func save(_ item: FurnitureItem) throws -> FurnitureItem

    /// Removes the item and its folder (model, thumbnail). Deleting an id that is not
    /// stored only removes a leftover folder and does not throw.
    func delete(id: UUID) throws

    /// Copies a finished, normalised USDZ into `<itemId>/model.usdz`, replacing an older
    /// model atomically. Does not touch `catalog.json`: the caller sets
    /// `FurnitureItem.modelPath` to the returned path and calls `save`.
    /// - Returns: the relative path (`CatalogLayout.modelRelativePath(for:)`).
    /// - Throws: `CatalogError.missingFile`, `.fileTooLarge`, `.writeFailed`.
    func installModel(from sourceURL: URL, forItemID id: UUID) throws -> String

    /// Like `installModel`, for `<itemId>/thumbnail.jpg`.
    /// - Returns: the relative path (`CatalogLayout.thumbnailRelativePath(for:)`).
    func installThumbnail(from sourceURL: URL, forItemID id: UUID) throws -> String

    /// Removes `<itemId>/` with the model and thumbnail, if it exists. Does not touch
    /// `catalog.json`.
    func removeFiles(forItemID id: UUID) throws
}

extension CatalogStoring {
    /// The model file of `item`, or `nil` when it has none or its stored path is unsafe.
    public func modelURL(for item: FurnitureItem) -> URL? {
        guard let path = item.modelPath else { return nil }
        return CatalogLayout.resolve(relativePath: path, inCatalog: catalogDirectory)
    }

    /// The thumbnail file of `item`, or `nil` when it has none or its stored path is unsafe.
    public func thumbnailURL(for item: FurnitureItem) -> URL? {
        guard let path = item.thumbnailPath else { return nil }
        return CatalogLayout.resolve(relativePath: path, inCatalog: catalogDirectory)
    }
}

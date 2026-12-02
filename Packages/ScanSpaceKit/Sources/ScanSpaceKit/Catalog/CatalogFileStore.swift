import Foundation

/// `CatalogStoring` on the real file system (`Documents/Catalog/`).
///
/// Every read-modify-write of `catalog.json` runs under one lock, so concurrent saves and
/// deletes never lose an update; writes are atomic. Paths are built only from
/// `UUID.uuidString` and the `CatalogLayout` constants, never from stored text.
public final class CatalogFileStore: CatalogStoring {
    public let catalogDirectory: URL
    private let lock = NSLock()

    public init(catalogDirectory: URL) {
        self.catalogDirectory = catalogDirectory
    }

    // MARK: CatalogStoring

    public func prepareDirectory() throws {
        try createDirectory(catalogDirectory)
    }

    public func loadItems() throws -> [FurnitureItem] {
        try locked { try readItems() }
    }

    @discardableResult
    public func save(_ item: FurnitureItem) throws -> FurnitureItem {
        let stored = try item.validated()
        return try locked {
            var items = try readItems()
            if let index = items.firstIndex(where: { $0.id == stored.id }) {
                items[index] = stored
            } else {
                guard items.count < CatalogLimits.maxItems else { throw CatalogError.tooManyItems }
                items.append(stored)
            }
            try writeItems(items)
            return stored
        }
    }

    public func delete(id: UUID) throws {
        try locked {
            let items = try readItems()
            let remaining = items.filter { $0.id != id }
            if remaining.count != items.count {
                try writeItems(remaining)
            }
            try removeItemFolder(id)
        }
    }

    public func installModel(from sourceURL: URL, forItemID id: UUID) throws -> String {
        try install(
            sourceURL,
            as: CatalogLayout.modelFileName,
            maxBytes: CatalogLimits.maxModelFileBytes,
            forItemID: id
        )
        return CatalogLayout.modelRelativePath(for: id)
    }

    public func installThumbnail(from sourceURL: URL, forItemID id: UUID) throws -> String {
        try install(
            sourceURL,
            as: CatalogLayout.thumbnailFileName,
            maxBytes: CatalogLimits.maxThumbnailFileBytes,
            forItemID: id
        )
        return CatalogLayout.thumbnailRelativePath(for: id)
    }

    public func removeFiles(forItemID id: UUID) throws {
        try locked { try removeItemFolder(id) }
    }

    // MARK: Locking

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    // MARK: catalog.json

    private var catalogFileURL: URL {
        CatalogLayout.catalogFileURL(inCatalog: catalogDirectory)
    }

    private func readItems() throws -> [FurnitureItem] {
        let url = catalogFileURL
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        // Check the size before reading: the file can be replaced in the Files app.
        if let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber,
           size.intValue > CatalogLimits.maxCatalogFileBytes {
            throw CatalogError.unreadable("The file is too large.")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw CatalogError.unreadable(error.localizedDescription)
        }
        return try CatalogCodec.decode(data)
    }

    private func writeItems(_ items: [FurnitureItem]) throws {
        let data = try CatalogCodec.encode(items)
        try createDirectory(catalogDirectory)
        do {
            try data.write(to: catalogFileURL, options: .atomic)
        } catch {
            throw CatalogError.writeFailed(error.localizedDescription)
        }
    }

    // MARK: Files

    private func createDirectory(_ url: URL) throws {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw CatalogError.writeFailed(error.localizedDescription)
        }
    }

    private func removeItemFolder(_ id: UUID) throws {
        let folder = CatalogLayout.itemDirectory(for: id, inCatalog: catalogDirectory)
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: folder.path(percentEncoded: false)) else { return }
        do {
            try fileManager.removeItem(at: folder)
        } catch {
            throw CatalogError.writeFailed(error.localizedDescription)
        }
    }

    /// Copies `source` to `<itemId>/<fileName>` through a hidden temporary file, so an
    /// older file survives a failed copy.
    private func install(_ source: URL, as fileName: String, maxBytes: Int, forItemID id: UUID) throws {
        let fileManager = FileManager.default
        let sourceName = source.lastPathComponent
        let attributes = try? fileManager.attributesOfItem(atPath: source.path(percentEncoded: false))
        guard let attributes, (attributes[.type] as? FileAttributeType) == .typeRegular else {
            throw CatalogError.missingFile(sourceName)
        }
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard size <= maxBytes else { throw CatalogError.fileTooLarge(sourceName) }

        try locked {
            let folder = CatalogLayout.itemDirectory(for: id, inCatalog: catalogDirectory)
            try createDirectory(folder)
            let destination = folder.appending(path: fileName, directoryHint: .notDirectory)
            let temporary = folder.appending(path: ".\(UUID().uuidString).tmp", directoryHint: .notDirectory)
            do {
                try fileManager.copyItem(at: source, to: temporary)
                if fileManager.fileExists(atPath: destination.path(percentEncoded: false)) {
                    _ = try fileManager.replaceItemAt(destination, withItemAt: temporary)
                } else {
                    try fileManager.moveItem(at: temporary, to: destination)
                }
            } catch {
                try? fileManager.removeItem(at: temporary)
                throw CatalogError.writeFailed(error.localizedDescription)
            }
        }
    }
}

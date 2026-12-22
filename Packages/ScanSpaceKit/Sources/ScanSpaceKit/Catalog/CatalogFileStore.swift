import Foundation
import Synchronization

/// `CatalogStoring` on the real file system (`Documents/Catalog/`).
///
/// Every read-modify-write of `catalog.json` runs under one lock, so concurrent saves and
/// deletes never lose an update; writes are atomic. Paths are built only from
/// `UUID.uuidString` and the `CatalogLayout` constants, never from stored text.
///
/// Phase 7: the decoded items are kept with the file's modification date and size, and
/// `catalog.json` is read and decoded again only when one of them changed (an edit in
/// the Files app changes both or at least the date) or after a write through this store,
/// which forgets them. Writes record `.catalogSave`.
///
/// Items the codec can't read are hidden but written back unchanged, so a save never
/// deletes what a newer version of the app or a hand edit left in the file.
public final class CatalogFileStore: CatalogStoring {
    public let catalogDirectory: URL
    private let lock = NSLock()
    private let performance: any PerformanceRecording
    /// The last decoded `catalog.json`; only touched while `lock` is held.
    private let decoded = Mutex<DecodedCatalog?>(nil)

    private struct FileStamp: Equatable, Sendable {
        var modificationDate: Date
        var size: Int
    }

    private struct DecodedCatalog: Sendable {
        var stamp: FileStamp
        var contents: CatalogCodec.Contents
    }

    public init(catalogDirectory: URL, performance: any PerformanceRecording = PerformanceMonitor.shared) {
        self.catalogDirectory = catalogDirectory
        self.performance = performance
    }

    // MARK: CatalogStoring

    public func prepareDirectory() throws {
        try createDirectory(catalogDirectory)
    }

    public func loadItems() throws -> [FurnitureItem] {
        try locked { try readContents().items }
    }

    @discardableResult
    public func save(_ item: FurnitureItem) throws -> FurnitureItem {
        let stored = try item.validated()
        return try locked {
            var contents = try readContents().removingUnreadable(id: stored.id)
            if let index = contents.items.firstIndex(where: { $0.id == stored.id }) {
                contents.items[index] = stored
            } else {
                guard contents.items.count < CatalogLimits.maxItems else { throw CatalogError.tooManyItems }
                contents.items.append(stored)
            }
            try write(contents)
            return stored
        }
    }

    public func delete(id: UUID) throws {
        try locked {
            let contents = try readContents()
            var remaining = contents.removingUnreadable(id: id)
            remaining.items.removeAll { $0.id == id }
            if remaining.items.count != contents.items.count || remaining.unreadable.count != contents.unreadable.count {
                try write(remaining)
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

    /// Call with `lock` held.
    private func readContents() throws -> CatalogCodec.Contents {
        let url = catalogFileURL
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else {
            forgetDecoded()
            return .empty
        }
        // Check the size before reading: the file can be replaced in the Files app.
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attributes?[.size] as? NSNumber)?.intValue
        if let size, size > CatalogLimits.maxCatalogFileBytes {
            throw CatalogError.unreadable("The file is too large.")
        }
        let stamp = Self.stamp(date: attributes?[.modificationDate] as? Date, size: size)
        if let stamp, let cached = decoded.withLock({ $0 }), cached.stamp == stamp {
            return cached.contents
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw CatalogError.unreadable(error.localizedDescription)
        }
        let contents: CatalogCodec.Contents
        do {
            contents = try CatalogCodec.decodeFile(data)
        } catch {
            forgetDecoded()
            throw error
        }
        // The stamp was read before the data: a change in between only causes one more
        // read next time, never a stale result.
        let entry = stamp.map { DecodedCatalog(stamp: $0, contents: contents) }
        decoded.withLock { $0 = entry }
        return contents
    }

    /// Call with `lock` held.
    private func write(_ contents: CatalogCodec.Contents) throws {
        forgetDecoded()
        let token = performance.begin(.catalogSave)
        let data = try CatalogCodec.encode(contents)
        try createDirectory(catalogDirectory)
        do {
            try data.write(to: catalogFileURL, options: .atomic)
        } catch {
            throw CatalogError.writeFailed(error.localizedDescription)
        }
        performance.end(token, count: contents.items.count)
    }

    private func forgetDecoded() {
        decoded.withLock { $0 = nil }
    }

    private static func stamp(date: Date?, size: Int?) -> FileStamp? {
        guard let date, let size else { return nil }
        return FileStamp(modificationDate: date, size: size)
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

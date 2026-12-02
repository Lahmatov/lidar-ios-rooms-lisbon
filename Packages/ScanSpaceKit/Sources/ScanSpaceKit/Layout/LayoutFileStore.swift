import Foundation

/// `LayoutStoring` on the real file system: `<scan>/layouts/<safe name>.json`.
///
/// The name inside the JSON is the display name; the file name is its safe form
/// (`LayoutFileName`). Stateless; no call touches `meta.json`.
public struct LayoutFileStore: LayoutStoring {
    public init() {}

    /// A readable layout file.
    private struct Entry {
        var name: String
        var layout: FurnitureLayout
        var url: URL
    }

    // MARK: LayoutStoring

    public func layoutNames(inScanFolder folder: URL) throws -> [String] {
        entries(inScanFolder: folder)
            .map(\.name)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public func loadLayout(named name: String, inScanFolder folder: URL) throws -> FurnitureLayout {
        guard let normalized = try? LayoutFileName.normalizedName(name) else { throw LayoutError.notFound(name) }
        if let entry = entries(inScanFolder: folder).first(where: { LayoutFileName.isSameLayout($0.name, normalized) }) {
            return entry.layout
        }
        // Not among the readable files: a damaged file of that name reports why.
        if let url = targetURL(for: normalized, inScanFolder: folder), fileExists(url) {
            return try readLayout(at: url)
        }
        throw LayoutError.notFound(normalized)
    }

    public func saveLayout(_ layout: FurnitureLayout, inScanFolder folder: URL) throws {
        let name = try LayoutFileName.normalizedName(layout.name)
        var stored = layout
        stored.name = name
        let data = try LayoutCodec.encode(stored)

        let existing = entries(inScanFolder: folder)
        let url: URL
        if let match = existing.first(where: { LayoutFileName.isSameLayout($0.name, name) }) {
            url = match.url
        } else {
            guard existing.count < LayoutLimits.maxLayoutsPerScan else { throw LayoutError.tooManyLayouts }
            url = try newURL(for: name, inScanFolder: folder)
            // A file that is not among the readable layouts (damaged, too large, written by
            // a newer app version, or holding a layout of another name) must not be replaced.
            guard !fileExists(url) else { throw LayoutError.nameTaken(name) }
        }
        try write(data, to: url, inScanFolder: folder)
    }

    public func createLayout(named name: String, inScanFolder folder: URL) throws -> FurnitureLayout {
        let normalized = try LayoutFileName.normalizedName(name)
        let target = try newURL(for: normalized, inScanFolder: folder)
        guard !isTaken(normalized, target: target, entries: entries(inScanFolder: folder)) else {
            throw LayoutError.nameTaken(normalized)
        }
        let layout = FurnitureLayout(name: normalized)
        try saveLayout(layout, inScanFolder: folder)
        return layout
    }

    public func renameLayout(named name: String, to newName: String, inScanFolder folder: URL) throws -> FurnitureLayout {
        let normalizedNew = try LayoutFileName.normalizedName(newName)
        let newFileName = try LayoutFileName.fileName(for: normalizedNew)
        let existing = entries(inScanFolder: folder)
        guard let old = existing.first(where: { LayoutFileName.isSameLayout($0.name, name) }) else {
            throw LayoutError.notFound(name)
        }
        let others = existing.filter { $0.url != old.url }
        let oldFileName = old.url.lastPathComponent
        let sameFile = oldFileName.compare(newFileName, options: .caseInsensitive) == .orderedSame

        var renamed = old.layout
        renamed.name = normalizedNew
        let data = try LayoutCodec.encode(renamed)

        if sameFile {
            guard !others.contains(where: { LayoutFileName.isSameLayout($0.name, normalizedNew) }) else {
                throw LayoutError.nameTaken(normalizedNew)
            }
            // Same file on disk (e.g. a case-only change): rewrite it in place.
            try write(data, to: old.url, inScanFolder: folder)
            return renamed
        }

        let target = try newURL(for: normalizedNew, inScanFolder: folder)
        guard !isTaken(normalizedNew, target: target, entries: others) else {
            throw LayoutError.nameTaken(normalizedNew)
        }
        // Write the new file first, so a failure never loses the layout.
        try write(data, to: target, inScanFolder: folder)
        do {
            try FileManager.default.removeItem(at: old.url)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw LayoutError.writeFailed(error.localizedDescription)
        }
        return renamed
    }

    public func duplicateLayout(named name: String, as newName: String, inScanFolder folder: URL) throws -> FurnitureLayout {
        let normalizedNew = try LayoutFileName.normalizedName(newName)
        let existing = entries(inScanFolder: folder)
        guard let source = existing.first(where: { LayoutFileName.isSameLayout($0.name, name) }) else {
            throw LayoutError.notFound(name)
        }
        let target = try newURL(for: normalizedNew, inScanFolder: folder)
        guard !isTaken(normalizedNew, target: target, entries: existing) else {
            throw LayoutError.nameTaken(normalizedNew)
        }
        var copy = source.layout
        copy.name = normalizedNew
        copy.placements = copy.placements.map {
            var placement = $0
            placement.id = UUID()
            return placement
        }
        try saveLayout(copy, inScanFolder: folder)
        return copy
    }

    public func deleteLayout(named name: String, inScanFolder folder: URL) throws {
        guard let normalized = try? LayoutFileName.normalizedName(name) else { throw LayoutError.notFound(name) }
        var url: URL?
        if let entry = entries(inScanFolder: folder).first(where: { LayoutFileName.isSameLayout($0.name, normalized) }) {
            url = entry.url
        } else if let candidate = targetURL(for: normalized, inScanFolder: folder), fileExists(candidate) {
            // A damaged file of that name can still be deleted.
            url = candidate
        }
        guard let url else { throw LayoutError.notFound(normalized) }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw LayoutError.writeFailed(error.localizedDescription)
        }
    }

    // MARK: Helpers

    private func targetURL(for name: String, inScanFolder folder: URL) -> URL? {
        guard let fileName = try? LayoutFileName.fileName(for: name) else { return nil }
        return RoomScanLayout.layoutsDirectory(in: folder).appending(path: fileName, directoryHint: .notDirectory)
    }

    private func newURL(for name: String, inScanFolder folder: URL) throws -> URL {
        let fileName = try LayoutFileName.fileName(for: name)
        return RoomScanLayout.layoutsDirectory(in: folder).appending(path: fileName, directoryHint: .notDirectory)
    }

    /// `true` when another layout already has this name, or a file (even a damaged one)
    /// already sits at the file name the new layout would use.
    private func isTaken(_ name: String, target: URL, entries: [Entry]) -> Bool {
        entries.contains { LayoutFileName.isSameLayout($0.name, name) } || fileExists(target)
    }

    private func fileExists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    private func write(_ data: Data, to url: URL, inScanFolder folder: URL) throws {
        do {
            try FileManager.default.createDirectory(
                at: RoomScanLayout.layoutsDirectory(in: folder), withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
        } catch {
            throw LayoutError.writeFailed(error.localizedDescription)
        }
    }

    private func readLayout(at url: URL) throws -> FurnitureLayout {
        let path = url.path(percentEncoded: false)
        // Check the size before reading: the file can be replaced in the Files app.
        if let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber,
           size.intValue > LayoutLimits.maxFileBytes {
            throw LayoutError.unreadable("The file is too large.")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw LayoutError.unreadable(error.localizedDescription)
        }
        return try LayoutCodec.decode(data)
    }

    /// All readable layout files; hidden and unreadable files are skipped.
    private func entries(inScanFolder folder: URL) -> [Entry] {
        let directory = RoomScanLayout.layoutsDirectory(in: folder)
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )) ?? []
        var result: [Entry] = []
        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let fileName = url.lastPathComponent
            guard !fileName.hasPrefix("."),
                  url.pathExtension.lowercased() == LayoutFileName.fileExtension,
                  var layout = try? readLayout(at: url)
            else { continue }
            let stem = url.deletingPathExtension().lastPathComponent
            let name = (try? LayoutFileName.normalizedName(layout.name)) ?? stem
            layout.name = name
            result.append(Entry(name: name, layout: layout, url: url))
        }
        return result
    }
}

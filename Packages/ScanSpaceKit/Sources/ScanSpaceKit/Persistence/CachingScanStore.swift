import Foundation
import Synchronization

/// A `ScanStoring` that remembers `list(kind)` so the Objects and Rooms tabs do not
/// re-read and re-decode every `meta.json` on each appear and each foreground (Phase 7,
/// docs/adr/0003).
///
/// Cache rule (one entry per kind):
/// - An entry holds the listed scans, the modification date of the kind's folder
///   (`Objects/`, `Rooms/`) and the modification date of every listed `meta.json`.
/// - `list` serves the entry only when the folder's date and every `meta.json` date are
///   unchanged. A scan folder added, removed or renamed (also in the Files app) changes
///   the folder's date; an edited `meta.json` changes only its own date, which the
///   entry's per-file dates catch. Checking costs one attribute lookup per scan instead
///   of a read and a JSON decode per scan.
/// - Every write through this store (`create`, `rename`, `delete`, `syncFileList`,
///   `prepareDirectories`) drops the entry of its kind, and `invalidate()` drops all of
///   them (pull-to-refresh calls it through `ScanStoring.invalidateListCache()`). A
///   listing that was running while a write or `invalidate()` happened is returned but
///   not stored, and neither is one during which a listed `meta.json` was written.
/// - A scan folder the listing skipped (UUID-named, but its `meta.json` was unreadable or
///   mismatched) is remembered with its `meta.json` modification date and size (`nil`
///   when the file is missing). Any change of those, e.g. a repair in place in the Files
///   app, is a cache miss. More than `skippedFolderLimit` such folders: the listing is
///   returned but not cached, so the bookkeeping stays bounded.
/// - When the kind's folder has no readable date (missing folder), nothing is cached.
///
/// `meta(id:kind:)` is served from the entry only when that scan's `meta.json` still has
/// the recorded date; otherwise the base store reads it.
///
/// Thread-safe: the entries live in a `Mutex`; the base store is called outside the lock.
public final class CachingScanStore: ScanStoring {
    private struct Entry: Sendable {
        var directoryDate: Date
        var scans: [ScanMeta]
        /// `meta.json` modification date of every listed scan, by id.
        var metaDates: [UUID: Date]
        /// `meta.json` stamp of every UUID-named folder the listing skipped, by id.
        var skipped: [UUID: FileStamp]
    }

    /// Modification date and size of a file; both `nil` when it does not exist.
    private struct FileStamp: Equatable, Sendable {
        var date: Date?
        var size: Int?
    }

    /// Most skipped folders remembered per listing; above it nothing is cached.
    static let skippedFolderLimit = 64

    private struct State: Sendable {
        var entries: [ScanKind: Entry] = [:]
        /// Bumped by every write and `invalidate()`; a listing started before must not be stored.
        var generation = 0
    }

    private let base: any ScanStoring
    private let performance: any PerformanceRecording
    private let state = Mutex(State())

    /// - Parameter performance: records `.scanListLoad` (with the number of scans) for
    ///   every listing that reads the disk; a cache hit records nothing.
    public init(base: any ScanStoring, performance: any PerformanceRecording = PerformanceMonitor.shared) {
        self.base = base
        self.performance = performance
    }

    /// Forgets every cached listing; the next `list` of each kind reads the disk.
    public func invalidate() {
        state.withLock { state in
            state.entries.removeAll()
            state.generation += 1
        }
    }

    /// `ScanStoring`'s name for `invalidate()`: what a forced refresh (pull-to-refresh) calls.
    public func invalidateListCache() {
        invalidate()
    }

    // MARK: ScanStoring (reads)

    public func list(_ kind: ScanKind) throws -> [ScanMeta] {
        guard let directoryDate = Self.modificationDate(of: base.directoryURL(for: kind)) else {
            drop(kind)
            return try base.list(kind)
        }
        let (cached, generation) = state.withLock { ($0.entries[kind], $0.generation) }
        if let cached, cached.directoryDate == directoryDate, metaFilesUnchanged(cached, kind: kind) {
            return cached.scans
        }

        let listStart = Date()
        let token = performance.begin(.scanListLoad)
        let scans = try base.list(kind)
        performance.end(token, count: scans.count)

        // The dates are read after the listing. A `meta.json` written while the listing
        // ran (an edit in the Files app) would pair its new date with the old content, so
        // such a listing is returned but not stored.
        let dates = metaDates(of: scans)
        guard dates.values.allSatisfy({ $0 < listStart }) else { return scans }
        guard let skipped = skippedStamps(kind: kind, listed: scans, listStart: listStart) else { return scans }
        let entry = Entry(directoryDate: directoryDate, scans: scans, metaDates: dates, skipped: skipped)
        state.withLock { state in
            guard state.generation == generation else { return }
            state.entries[kind] = entry
        }
        return scans
    }

    public func meta(id: UUID, kind: ScanKind) throws -> ScanMeta {
        if let cached = validCachedMeta(id: id, kind: kind) { return cached }
        return try base.meta(id: id, kind: kind)
    }

    public func folderURL(id: UUID, kind: ScanKind) -> URL {
        base.folderURL(id: id, kind: kind)
    }

    public func directoryURL(for kind: ScanKind) -> URL {
        base.directoryURL(for: kind)
    }

    // MARK: ScanStoring (writes)

    public func prepareDirectories() throws {
        defer { invalidate() }
        try base.prepareDirectories()
    }

    public func create(kind: ScanKind, name: String) throws -> ScanMeta {
        defer { drop(kind) }
        return try base.create(kind: kind, name: name)
    }

    public func rename(id: UUID, kind: ScanKind, to newName: String) throws -> ScanMeta {
        defer { drop(kind) }
        return try base.rename(id: id, kind: kind, to: newName)
    }

    public func delete(id: UUID, kind: ScanKind) throws {
        defer { drop(kind) }
        try base.delete(id: id, kind: kind)
    }

    public func syncFileList(id: UUID, kind: ScanKind, thumbnailFile: String?) throws -> ScanMeta {
        defer { drop(kind) }
        return try base.syncFileList(id: id, kind: kind, thumbnailFile: thumbnailFile)
    }

    // MARK: Helpers

    /// Drops the entry of `kind`; also failed writes, which may have changed the disk.
    private func drop(_ kind: ScanKind) {
        state.withLock { state in
            state.entries[kind] = nil
            state.generation += 1
        }
    }

    private func validCachedMeta(id: UUID, kind: ScanKind) -> ScanMeta? {
        guard let entry = state.withLock({ $0.entries[kind] }),
              let recorded = entry.metaDates[id],
              let scan = entry.scans.first(where: { $0.id == id }),
              Self.modificationDate(of: metaURL(id: id, kind: kind)) == recorded
        else { return nil }
        return scan
    }

    private func metaFilesUnchanged(_ entry: Entry, kind: ScanKind) -> Bool {
        let listedUnchanged = entry.scans.allSatisfy { scan in
            guard let recorded = entry.metaDates[scan.id] else { return false }
            return Self.modificationDate(of: metaURL(id: scan.id, kind: kind)) == recorded
        }
        guard listedUnchanged else { return false }
        for (id, recorded) in entry.skipped where Self.stamp(of: metaURL(id: id, kind: kind)) != recorded {
            return false
        }
        return true
    }

    /// The `meta.json` stamps of the UUID-named folders `listed` does not contain.
    /// `nil` when there are too many of them, or when one was written after `listStart`
    /// (its repair may have raced the listing); such a listing is not cached.
    private func skippedStamps(kind: ScanKind, listed: [ScanMeta], listStart: Date) -> [UUID: FileStamp]? {
        let directory = base.directoryURL(for: kind)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
        let listedIDs = Set(listed.map(\.id))
        var stamps: [UUID: FileStamp] = [:]
        for name in names {
            guard let id = UUID(uuidString: name), !listedIDs.contains(id) else { continue }
            guard stamps.count < Self.skippedFolderLimit else { return nil }
            let stamp = Self.stamp(of: metaURL(id: id, kind: kind))
            if let date = stamp.date, date >= listStart { return nil }
            stamps[id] = stamp
        }
        return stamps
    }

    /// Scans whose `meta.json` has no readable date are left out, so their entry never
    /// counts as unchanged.
    private func metaDates(of scans: [ScanMeta]) -> [UUID: Date] {
        var dates: [UUID: Date] = [:]
        for scan in scans {
            if let date = Self.modificationDate(of: metaURL(id: scan.id, kind: scan.kind)) {
                dates[scan.id] = date
            }
        }
        return dates
    }

    private func metaURL(id: UUID, kind: ScanKind) -> URL {
        base.folderURL(id: id, kind: kind).appending(path: ScanStore.metaFileName, directoryHint: .notDirectory)
    }

    /// One attribute lookup (`stat`): date and size; `nil`s when the item does not exist.
    private static func stamp(of url: URL) -> FileStamp {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        let size = (attributes?[.size] as? NSNumber)?.intValue
        return FileStamp(date: attributes?[.modificationDate] as? Date, size: size)
    }

    /// One attribute lookup (`stat`); `nil` when the item does not exist.
    private static func modificationDate(of url: URL) -> Date? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        return attributes?[.modificationDate] as? Date
    }
}

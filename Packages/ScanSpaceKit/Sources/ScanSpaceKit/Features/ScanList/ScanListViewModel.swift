import Foundation
import Observation

/// View model for the Objects and Rooms tabs: list, rename and delete scans.
@MainActor
@Observable
public final class ScanListViewModel {
    public let kind: ScanKind
    public private(set) var scans: [ScanMeta] = []
    public private(set) var hasLoaded = false
    /// User-facing error; the view shows it in an alert and calls `dismissError()`.
    public private(set) var errorMessage: String?

    /// Scan currently being renamed (drives the rename alert).
    public var renameTarget: ScanMeta?
    public var renameDraft: String = ""

    @ObservationIgnored private let store: any ScanStoring
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let performance: any PerformanceRecording
    /// Incremented by every `refresh`; a refresh whose number is stale must not touch the list.
    @ObservationIgnored private var refreshGeneration = 0
    /// Incremented by every rename, delete and create made here; a refresh that listed
    /// the folder before one of them lists again instead of applying its result.
    @ObservationIgnored private var localChangeCount = 0

    public init(
        kind: ScanKind,
        store: any ScanStoring,
        now: @escaping () -> Date = { Date() },
        performance: any PerformanceRecording = PerformanceMonitor.shared
    ) {
        self.kind = kind
        self.store = store
        self.now = now
        self.performance = performance
    }

    public var isEmpty: Bool { hasLoaded && scans.isEmpty }

    public func load() {
        do {
            scans = try store.list(kind)
        } catch {
            present(error)
        }
        hasLoaded = true
    }

    /// `load()` off the main actor (Phase 7): the directory listing and the `meta.json`
    /// decoding run on a background queue, the newest call wins, and `scans` is replaced
    /// only when the list changed, so an unchanged list does not redraw its rows.
    /// Screens call this (in `.task`, on foreground and on pull-to-refresh), never `load()`.
    ///
    /// A rename, delete or create made here while a refresh runs wins over that refresh:
    /// its listing may predate the change, so it is dropped and the folder is listed once
    /// more. The listing itself is measured by `CachingScanStore` (`.scanListLoad`, only
    /// when it reads the disk), so it is not recorded twice here.
    ///
    /// - Parameter force: `true` for an explicit refresh (pull-to-refresh): the store
    ///   forgets its cached listing first (`ScanStoring.invalidateListCache()`), so also a
    ///   scan whose `meta.json` was repaired in place shows up.
    public func refresh(force: Bool = false) async {
        refreshGeneration += 1
        let generation = refreshGeneration
        let localChanges = localChangeCount
        let store = self.store
        let kind = self.kind
        do {
            let listed = try await BlockingWork.run { () throws -> [ScanMeta] in
                if force { store.invalidateListCache() }
                return try store.list(kind)
            }
            guard generation == refreshGeneration else { return }
            guard localChanges == localChangeCount else {
                await refresh()
                return
            }
            if listed != scans { scans = listed }
        } catch {
            guard generation == refreshGeneration else { return }
            present(error)
        }
        if !hasLoaded { hasLoaded = true }
    }

    public func folderURL(for scan: ScanMeta) -> URL {
        store.folderURL(id: scan.id, kind: scan.kind)
    }

    /// `nil` when there is no thumbnail or `meta.json` names an unsafe path (it can be edited in the Files app).
    public func thumbnailURL(for scan: ScanMeta) -> URL? {
        guard let file = scan.thumbnailFile, ScanStore.isSafeRelativeFileName(file) else { return nil }
        return folderURL(for: scan).appending(path: file, directoryHint: .notDirectory)
    }

    // MARK: Rename

    public func beginRename(_ scan: ScanMeta) {
        renameTarget = scan
        renameDraft = scan.name
    }

    public var canCommitRename: Bool {
        ScanNameValidator.isValid(renameDraft)
    }

    public func cancelRename() {
        renameTarget = nil
        renameDraft = ""
    }

    public func commitRename() {
        guard let target = renameTarget else { return }
        defer { cancelRename() }
        do {
            let updated = try store.rename(id: target.id, kind: target.kind, to: renameDraft)
            if let index = scans.firstIndex(where: { $0.id == updated.id }) {
                dropRunningRefreshes()
                scans[index] = updated
            }
        } catch {
            present(error)
            // The scan may have been removed in the Files app; resync.
            reloadSilently()
        }
    }

    // MARK: Delete

    public func delete(_ scan: ScanMeta) {
        do {
            try store.delete(id: scan.id, kind: scan.kind)
            removeRow(of: scan)
        } catch ScanStoreError.scanNotFound {
            // Already gone (e.g. deleted in the Files app): treat as success.
            removeRow(of: scan)
        } catch {
            present(error)
        }
    }

    /// `delete(_:)` off the main actor (Phase 7): a scan folder can hold hundreds of
    /// photos. The row disappears once the folder is gone; a scan that is already gone
    /// counts as deleted.
    public func remove(_ scan: ScanMeta) async {
        let store = self.store
        let performance = self.performance
        do {
            try await BlockingWork.run {
                try performance.measure(.scanDelete) { try store.delete(id: scan.id, kind: scan.kind) }
            }
            removeRow(of: scan)
        } catch ScanStoreError.scanNotFound {
            removeRow(of: scan)
        } catch {
            present(error)
        }
    }

    public func delete(atOffsets offsets: IndexSet) {
        let targets = offsets.compactMap { scans.indices.contains($0) ? scans[$0] : nil }
        for scan in targets {
            delete(scan)
        }
    }

    // MARK: Debug helpers

    /// Creates an empty scan folder so list/rename/delete can be exercised in the
    /// Simulator before capture exists. Exposed in DEBUG builds only by the UI.
    public func addSampleScan() {
        let stamp = now().formatted(date: .abbreviated, time: .shortened)
        do {
            let meta = try store.create(kind: kind, name: "Sample \(kind.displayName.lowercased()) \(stamp)")
            dropRunningRefreshes()
            scans.insert(meta, at: 0)
        } catch {
            present(error)
        }
    }

    /// Creates a room scan from the bundled sample apartment, so the Rooms tab can be tried
    /// in the Simulator. Exposed in DEBUG builds only by the UI. Returns `nil` for object
    /// lists and on failure (the error is then in `errorMessage` and no scan is left behind).
    public func addSampleApartment(
        floorPlanStore: any FloorPlanStoring,
        loadSample: @Sendable @escaping () throws -> FloorPlan = { try SampleFloorPlan.apartment() }
    ) async -> ScanMeta? {
        guard kind == .room else { return nil }
        let plan: FloorPlan
        do {
            plan = try await BlockingWork.run { try loadSample() }
        } catch {
            present(error)
            return nil
        }

        var created: ScanMeta?
        do {
            let meta = try store.create(kind: .room, name: SampleFloorPlan.scanName)
            created = meta
            let folder = store.folderURL(id: meta.id, kind: meta.kind)
            try await BlockingWork.run { try floorPlanStore.saveFloorPlan(plan, inScanFolder: folder) }
            let synced = try store.syncFileList(id: meta.id, kind: meta.kind, thumbnailFile: nil)
            dropRunningRefreshes()
            scans.insert(synced, at: 0)
            return synced
        } catch {
            if let created {
                // Best effort: do not leave a half-made scan in the Files app.
                try? store.delete(id: created.id, kind: created.kind)
            }
            present(error)
            return nil
        }
    }

    // MARK: Errors

    public func dismissError() {
        errorMessage = nil
    }

    private func present(_ error: any Error) {
        errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    private func reloadSilently() {
        if let fresh = try? store.list(kind) {
            dropRunningRefreshes()
            if fresh != scans { scans = fresh }
        }
    }

    private func removeRow(of scan: ScanMeta) {
        dropRunningRefreshes()
        scans.removeAll { $0.id == scan.id }
    }

    /// A refresh that is still running listed the folder before this change; its result
    /// must not overwrite it (`refresh` then lists again).
    private func dropRunningRefreshes() {
        localChangeCount += 1
    }
}

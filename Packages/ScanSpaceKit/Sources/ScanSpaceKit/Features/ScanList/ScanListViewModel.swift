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

    public init(kind: ScanKind, store: any ScanStoring, now: @escaping () -> Date = { Date() }) {
        self.kind = kind
        self.store = store
        self.now = now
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
            scans.removeAll { $0.id == scan.id }
        } catch ScanStoreError.scanNotFound {
            // Already gone (e.g. deleted in the Files app): treat as success.
            scans.removeAll { $0.id == scan.id }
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
            scans = fresh
        }
    }
}

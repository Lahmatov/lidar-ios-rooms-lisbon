import Foundation
import Synchronization

// Persistence of a room scan's edited plan (Phase 9, docs/adr/0006).
//
// The edited plan lives in its own file next to `floorplan.json`. The scan's plan file
// and its schema version are not touched, so a room without the file opens exactly as
// before, and an older app version simply shows the scan.

extension RoomScanLayout {
    /// The edited plan of a room scan: `<scan>/plan-edit.json` (see `PlanEditCodec`).
    public static let planEditFileName = "plan-edit.json"
    /// Where a `plan-edit.json` that cannot be read is moved when the user confirms to
    /// set it aside.
    public static let planEditBackupFileName = "plan-edit.unreadable.json"

    public static func planEditURL(in scanFolder: URL) -> URL {
        scanFolder.appending(path: planEditFileName, directoryHint: .notDirectory)
    }

    public static func planEditBackupURL(in scanFolder: URL) -> URL {
        scanFolder.appending(path: planEditBackupFileName, directoryHint: .notDirectory)
    }
}

public enum PlanEditError: Error, Equatable, Sendable, LocalizedError {
    /// The file exists but is not a usable edited plan (damaged, too large, a value out
    /// of range, not JSON).
    case unreadable(String)
    /// The file was written by a newer app version.
    case unsupportedSchemaVersion(Int)
    case writeFailed(String)
    /// A save or removal was refused because the file on disk cannot be read by this app
    /// version (damaged or newer) and the caller did not ask to replace it.
    case existingFileNotReadable

    public var errorDescription: String? {
        switch self {
        case .unreadable(let reason):
            return "The edited plan can't be read. \(reason)"
        case .unsupportedSchemaVersion(let version):
            return "This plan was edited with a newer version of ScanSpace (format \(version))."
        case .writeFailed(let reason):
            return "The edited plan couldn't be saved. \(reason)"
        case .existingFileNotReadable:
            return "The edited plan of this room can't be read, so it was not replaced."
        }
    }
}

/// What a save or removal may do to a `plan-edit.json` this app version cannot read.
public enum PlanEditOverwrite: Sendable {
    /// Refuse (`PlanEditError.existingFileNotReadable`). Every automatic save uses this.
    case onlyReadable
    /// Go ahead, after moving a file that cannot be read to
    /// `RoomScanLayout.planEditBackupFileName`. Only after the user confirmed it. A file
    /// set aside earlier is kept under a numbered name, never deleted.
    case replacingUnreadable
}

/// Reads and writes the edited plan of a room scan, so view models can be tested without
/// the file system.
///
/// - `folder` is always the scan folder (`ScanStoring.folderURL(id:kind:)`).
/// - All calls are synchronous and may block on file IO; callers on the main actor run
///   them through `BlockingWork.run`.
/// - No call touches `floorplan.json` or updates `meta.json`; call
///   `ScanStoring.syncFileList` after the first save and after a removal.
public protocol PlanEditStoring: Sendable {
    /// The stored edit; `nil` when the scan has no `plan-edit.json` (every room that was
    /// never edited).
    /// - Throws: `PlanEditError.unreadable` when the file was read and is not usable,
    ///   `.unsupportedSchemaVersion` when a newer app wrote it, and any other error when
    ///   the file exists but could not be read just now. The file stays as it is.
    func loadPlanEdit(inScanFolder folder: URL) throws -> PlanEditDocument?

    /// Writes `plan-edit.json` atomically. Never creates the scan folder.
    /// - Throws: `PlanEditError.writeFailed` (also for a document that fails
    ///   `PlanEditDocument.validationFailure`), `.existingFileNotReadable` when the file
    ///   on disk cannot be read and `overwrite` is `.onlyReadable`.
    func savePlanEdit(_ document: PlanEditDocument, inScanFolder folder: URL, overwrite: PlanEditOverwrite) throws

    /// Removes `plan-edit.json`, so the room shows its scan again ("Reset to scan").
    /// Does nothing when there is no file. A readable file is deleted; a file that
    /// cannot be read is refused with `.onlyReadable` and moved to the backup name with
    /// `.replacingUnreadable`.
    /// - Throws: `PlanEditError.existingFileNotReadable`, `.writeFailed`.
    func removePlanEdit(inScanFolder folder: URL, overwrite: PlanEditOverwrite) throws
}

extension PlanEditStoring {
    /// A save that never replaces a file this app version cannot read.
    public func savePlanEdit(_ document: PlanEditDocument, inScanFolder folder: URL) throws {
        try savePlanEdit(document, inScanFolder: folder, overwrite: .onlyReadable)
    }
}

/// In-memory `PlanEditStoring` for tests and previews. Counts its calls, so a test can
/// check that edits are debounced and flushed, and can stand in for a file that cannot
/// be read.
public final class InMemoryPlanEditStore: PlanEditStoring {
    private struct State {
        var documents: [String: PlanEditDocument] = [:]
        /// Folders whose "file" cannot be read, with the error `loadPlanEdit` throws.
        var unreadable: [String: PlanEditError] = [:]
        /// Folders whose unreadable "file" was set aside.
        var setAside: Set<String> = []
        var saveError: PlanEditError?
        var saveCount = 0
        var removeCount = 0
        var loadCount = 0
    }

    private struct LoadOutcome: Sendable {
        var error: PlanEditError?
        var document: PlanEditDocument?
    }

    private let state = Mutex(State())

    public init() {}

    /// Number of successful `savePlanEdit` calls so far.
    public var saveCount: Int { state.withLock { $0.saveCount } }
    /// Number of successful `removePlanEdit` calls so far.
    public var removeCount: Int { state.withLock { $0.removeCount } }
    /// Number of `loadPlanEdit` calls so far.
    public var loadCount: Int { state.withLock { $0.loadCount } }

    /// What is stored for the scan folder, without counting as a load.
    public func storedDocument(inScanFolder folder: URL) -> PlanEditDocument? {
        let key = Self.key(for: folder)
        return state.withLock { $0.documents[key] }
    }

    /// Whether an unreadable file of the scan folder was moved to the backup name.
    public func wasSetAside(inScanFolder folder: URL) -> Bool {
        let key = Self.key(for: folder)
        return state.withLock { $0.setAside.contains(key) }
    }

    /// Puts a document in place (or removes it), without counting as a save.
    public func setDocument(_ document: PlanEditDocument?, inScanFolder folder: URL) {
        let key = Self.key(for: folder)
        state.withLock { state in
            state.documents[key] = document
            state.unreadable[key] = nil
        }
    }

    /// Makes the scan's file unreadable: loads throw `error`, saves and removals are
    /// refused unless they replace it. `nil` makes it readable again.
    public func setUnreadable(_ error: PlanEditError?, inScanFolder folder: URL) {
        let key = Self.key(for: folder)
        state.withLock { state in
            state.unreadable[key] = error
        }
    }

    /// Every later save and removal throws `error` (`nil`: they work again).
    public func setSaveError(_ error: PlanEditError?) {
        state.withLock { state in
            state.saveError = error
        }
    }

    public func loadPlanEdit(inScanFolder folder: URL) throws -> PlanEditDocument? {
        let key = Self.key(for: folder)
        let outcome: LoadOutcome = state.withLock { state in
            state.loadCount += 1
            return LoadOutcome(error: state.unreadable[key], document: state.documents[key])
        }
        if let error = outcome.error { throw error }
        return outcome.document
    }

    public func savePlanEdit(
        _ document: PlanEditDocument,
        inScanFolder folder: URL,
        overwrite: PlanEditOverwrite
    ) throws {
        let key = Self.key(for: folder)
        if let reason = document.validationFailure { throw PlanEditError.writeFailed(reason) }
        let failure: PlanEditError? = state.withLock { state in
            if let error = state.saveError { return error }
            if state.unreadable[key] != nil {
                switch overwrite {
                case .onlyReadable:
                    return PlanEditError.existingFileNotReadable
                case .replacingUnreadable:
                    state.unreadable[key] = nil
                    state.setAside.insert(key)
                }
            }
            state.documents[key] = document
            state.saveCount += 1
            return nil
        }
        if let failure { throw failure }
    }

    public func removePlanEdit(inScanFolder folder: URL, overwrite: PlanEditOverwrite) throws {
        let key = Self.key(for: folder)
        let failure: PlanEditError? = state.withLock { state in
            if let error = state.saveError { return error }
            if state.unreadable[key] != nil {
                switch overwrite {
                case .onlyReadable:
                    return PlanEditError.existingFileNotReadable
                case .replacingUnreadable:
                    state.unreadable[key] = nil
                    state.setAside.insert(key)
                }
            }
            state.documents[key] = nil
            state.removeCount += 1
            return nil
        }
        if let failure { throw failure }
    }

    private static func key(for folder: URL) -> String {
        folder.standardizedFileURL.path(percentEncoded: false)
    }
}

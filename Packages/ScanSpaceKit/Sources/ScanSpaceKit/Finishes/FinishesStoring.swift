import Foundation
import Synchronization

// Persistence of a room scan's finishes (Phase 8, docs/adr/0005).
//
// The finishes live in their own file next to `floorplan.json`. The plan file and its
// schema version are not touched, so a room without the file opens exactly as before,
// and an older app version simply ignores the file.

extension RoomScanLayout {
    /// The finishes of a room scan: `<scan>/finishes.json` (see `FinishesCodec`).
    public static let finishesFileName = "finishes.json"
    /// Where the existing `finishes.json` is moved before the user's reset replaces it.
    public static let finishesBackupFileName = "finishes.unreadable.json"

    public static func finishesURL(in scanFolder: URL) -> URL {
        scanFolder.appending(path: finishesFileName, directoryHint: .notDirectory)
    }

    public static func finishesBackupURL(in scanFolder: URL) -> URL {
        scanFolder.appending(path: finishesBackupFileName, directoryHint: .notDirectory)
    }
}

/// Limits of `finishes.json`. The file is visible in the Files app, so a damaged or
/// hostile file must not exhaust memory or time.
public enum FinishesLimits {
    /// Largest file the app reads or writes, in bytes.
    public static let maxFileBytes = 1024 * 1024
    public static let maxRooms = 500
    public static let maxWallOverridesPerRoom = 500
}

public enum FinishesError: Error, Equatable, Sendable, LocalizedError {
    /// The file exists but is not a usable finishes file (damaged, too large, a value
    /// out of range, not JSON).
    case unreadable(String)
    /// The file was written by a newer app version.
    case unsupportedSchemaVersion(Int)
    case writeFailed(String)
    /// A save was refused because the file on disk cannot be read by this app version
    /// (damaged or newer) and the caller did not ask to replace it.
    case existingFileNotReadable

    public var errorDescription: String? {
        switch self {
        case .unreadable(let reason):
            return "The finishes can't be read. \(reason)"
        case .unsupportedSchemaVersion(let version):
            return "These finishes were saved by a newer version of ScanSpace (format \(version))."
        case .writeFailed(let reason):
            return "The finishes couldn't be saved. \(reason)"
        case .existingFileNotReadable:
            return "The finishes file of this room can't be read, so it was not replaced."
        }
    }
}

/// What a save may do to a `finishes.json` that this app version cannot read.
public enum FinishesOverwrite: Sendable {
    /// Refuse (`FinishesError.existingFileNotReadable`). Every automatic save uses this.
    case onlyReadable
    /// Replace it, after moving the existing file (readable or not) to
    /// `RoomScanLayout.finishesBackupFileName`. Only after the user confirmed a reset.
    case replacingUnreadable
}

/// Reads and writes the finishes of a room scan, so view models can be tested without
/// the file system.
///
/// - `folder` is always the scan folder (`ScanStoring.folderURL(id:kind:)`).
/// - Both calls are synchronous and may block on file IO; callers on the main actor run
///   them through `BlockingWork.run`.
/// - Neither call updates `meta.json`; call `ScanStoring.syncFileList` after the first
///   save of a scan.
public protocol FinishesStoring: Sendable {
    /// The stored finishes; `nil` when the scan has no `finishes.json` (every room
    /// scanned before Phase 8).
    /// - Throws: `FinishesError.unreadable` when the file was read and is not usable,
    ///   `FinishesError.unsupportedSchemaVersion` when a newer app wrote it, and any
    ///   other error when the file exists but could not be read just now. In every
    ///   case the file stays as it is.
    func loadFinishes(inScanFolder folder: URL) throws -> FinishesDocument?

    /// Writes `finishes.json` atomically. Never creates the scan folder: a scan that
    /// was deleted meanwhile stays deleted.
    /// - Throws: `FinishesError.writeFailed` (also for a document that fails
    ///   `FinishesDocument.validationFailure`), `.existingFileNotReadable` when the
    ///   file on disk cannot be read and `overwrite` is `.onlyReadable`.
    func saveFinishes(_ document: FinishesDocument, inScanFolder folder: URL, overwrite: FinishesOverwrite) throws
}

extension FinishesStoring {
    /// A save that never replaces a file this app version cannot read.
    public func saveFinishes(_ document: FinishesDocument, inScanFolder folder: URL) throws {
        try saveFinishes(document, inScanFolder: folder, overwrite: .onlyReadable)
    }
}

/// In-memory `FinishesStoring` for tests and previews. Counts its saves, so a test can
/// check that edits are debounced and flushed, and can stand in for a file that cannot
/// be read.
public final class InMemoryFinishesStore: FinishesStoring {
    private struct State {
        var documents: [String: FinishesDocument] = [:]
        /// Folders whose "file" cannot be read, with the error `loadFinishes` throws.
        var unreadable: [String: FinishesError] = [:]
        var saveError: FinishesError?
        var saveCount = 0
        var loadCount = 0
    }

    private let state = Mutex(State())

    public init() {}

    /// Number of successful `saveFinishes` calls so far.
    public var saveCount: Int { state.withLock { $0.saveCount } }
    /// Number of `loadFinishes` calls so far.
    public var loadCount: Int { state.withLock { $0.loadCount } }

    /// What is stored for the scan folder, without counting as a load.
    public func storedDocument(inScanFolder folder: URL) -> FinishesDocument? {
        let key = Self.key(for: folder)
        return state.withLock { $0.documents[key] }
    }

    /// Puts a document in place, without counting as a save.
    public func setDocument(_ document: FinishesDocument?, inScanFolder folder: URL) {
        let key = Self.key(for: folder)
        state.withLock { state in
            state.documents[key] = document
            state.unreadable[key] = nil
        }
    }

    /// Makes the scan's file unreadable: loads throw `error`, saves are refused unless
    /// they replace it. `nil` makes it readable again.
    public func setUnreadable(_ error: FinishesError?, inScanFolder folder: URL) {
        let key = Self.key(for: folder)
        state.withLock { state in
            state.unreadable[key] = error
        }
    }

    /// Every later save throws `error` (`nil`: saves work again).
    public func setSaveError(_ error: FinishesError?) {
        state.withLock { state in
            state.saveError = error
        }
    }

    public func loadFinishes(inScanFolder folder: URL) throws -> FinishesDocument? {
        let key = Self.key(for: folder)
        let outcome: LoadOutcome = state.withLock { state in
            state.loadCount += 1
            return LoadOutcome(error: state.unreadable[key], document: state.documents[key])
        }
        if let error = outcome.error { throw error }
        return outcome.document
    }

    public func saveFinishes(_ document: FinishesDocument, inScanFolder folder: URL, overwrite: FinishesOverwrite) throws {
        let key = Self.key(for: folder)
        if let reason = document.validationFailure { throw FinishesError.writeFailed(reason) }
        let failure: FinishesError? = state.withLock { state in
            if let error = state.saveError { return error }
            if state.unreadable[key] != nil {
                switch overwrite {
                case .onlyReadable: return FinishesError.existingFileNotReadable
                case .replacingUnreadable: state.unreadable[key] = nil
                }
            }
            state.documents[key] = document
            state.saveCount += 1
            return nil
        }
        if let failure { throw failure }
    }

    private struct LoadOutcome: Sendable {
        var error: FinishesError?
        var document: FinishesDocument?
    }

    private static func key(for folder: URL) -> String {
        folder.standardizedFileURL.path(percentEncoded: false)
    }
}

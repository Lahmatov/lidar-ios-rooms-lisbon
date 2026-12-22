import Foundation
import Synchronization

// Autosave of an unsaved layout draft (Phase 7.1).
//
// An AI proposal the user is still tweaking lives only in memory (`LayoutEditorViewModel`
// draft mode). Killing the app used to lose it. The editor now writes the draft, coalesced,
// to one hidden file per room scan and offers it again when the room is reopened.
//
// What the file holds: the placements, the name of the layout the draft began from and a
// date. Nothing else. It never holds the Claude API key, the chat, a request or a response
// body, catalog items or anything from the Keychain.

extension RoomScanLayout {
    /// The autosaved draft of a room scan: `<scan>/.layout-draft.json`, next to the
    /// `layouts` folder. Hidden, so it is not listed in `meta.files`
    /// (`ScanStore` skips hidden files), not shown in the Files app and never taken for a
    /// layout (`LayoutFileStore` only reads `layouts/*.json`). Deleting the scan deletes it.
    public static let layoutDraftFileName = ".layout-draft.json"

    public static func layoutDraftURL(in scanFolder: URL) -> URL {
        scanFolder.appending(path: layoutDraftFileName, directoryHint: .notDirectory)
    }
}

/// An unsaved layout draft as it is stored between launches.
public struct StoredLayoutDraft: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// Name of the stored layout the draft began from; `nil` when the room had no layout
    /// open (saving the draft then creates one).
    public var baseLayoutName: String?
    /// The draft as the editor showed it: its name and placements.
    public var layout: FurnitureLayout
    public var savedAt: Date

    public init(
        baseLayoutName: String?,
        layout: FurnitureLayout,
        savedAt: Date = Date(),
        schemaVersion: Int = StoredLayoutDraft.currentSchemaVersion
    ) {
        self.schemaVersion = schemaVersion
        self.baseLayoutName = baseLayoutName
        self.layout = layout
        self.savedAt = savedAt
    }
}

/// JSON encoding of `StoredLayoutDraft` with the limits of layout files.
public enum LayoutDraftCodec {
    /// - Throws: `LayoutError.writeFailed` (a non-finite number, too many placements).
    public static func encode(_ draft: StoredLayoutDraft) throws -> Data {
        guard draft.layout.placements.count <= LayoutLimits.maxPlacements else {
            throw LayoutError.writeFailed("The draft has too many pieces of furniture.")
        }
        let encoder = JSONEncoder()
        // The default date coding (seconds as a number) round-trips exactly.
        encoder.outputFormatting = [.sortedKeys]
        do {
            return try encoder.encode(draft)
        } catch {
            throw LayoutError.writeFailed(error.localizedDescription)
        }
    }

    /// - Throws: `LayoutError.unreadable` (too large, not a draft, too many placements),
    ///   `.unsupportedSchemaVersion` for a version above the current one (or below 1).
    public static func decode(_ data: Data) throws -> StoredLayoutDraft {
        guard data.count <= LayoutLimits.maxFileBytes else {
            throw LayoutError.unreadable("The file is too large.")
        }
        let decoder = JSONDecoder()
        let draft: StoredLayoutDraft
        do {
            draft = try decoder.decode(StoredLayoutDraft.self, from: data)
        } catch {
            throw LayoutError.unreadable("It is not a ScanSpace layout draft.")
        }
        guard (1...StoredLayoutDraft.currentSchemaVersion).contains(draft.schemaVersion) else {
            throw LayoutError.unsupportedSchemaVersion(draft.schemaVersion)
        }
        guard draft.layout.placements.count <= LayoutLimits.maxPlacements else {
            throw LayoutError.unreadable("It has too many pieces of furniture.")
        }
        return draft
    }
}

/// Reads and writes the autosaved layout draft of a room scan, so the editor can be tested
/// without the file system.
///
/// - `folder` is always the scan folder (`ScanStoring.folderURL(id:kind:)`).
/// - A scan has at most one draft.
/// - Every call is synchronous and may block on file IO; callers on the main actor run
///   them through `BlockingWork.run`. Writes are atomic.
/// - None of the calls updates `meta.json`.
public protocol LayoutDraftStoring: Sendable {
    /// The stored draft; `nil` when the scan has none.
    /// - Throws: `LayoutError.unreadable` when the file was read and is not a draft (damaged,
    ///   too large), `LayoutError.unsupportedSchemaVersion` when another app version wrote
    ///   it, and any other error when the file exists but could not be read just now. Only
    ///   after `.unreadable` is the file known to be useless; after the others it may hold
    ///   a good draft, so callers must not delete it.
    func loadDraft(inScanFolder folder: URL) throws -> StoredLayoutDraft?

    /// Stores `draft`, replacing an earlier one. Never creates the scan folder: a scan
    /// that was deleted meanwhile stays deleted.
    /// - Throws: `LayoutError.writeFailed`.
    func saveDraft(_ draft: StoredLayoutDraft, inScanFolder folder: URL) throws

    /// Removes the stored draft; no error when there is none.
    /// - Throws: `LayoutError.writeFailed`.
    func deleteDraft(inScanFolder folder: URL) throws
}

/// `LayoutDraftStoring` on the real file system: `<scan>/.layout-draft.json`.
public struct LayoutDraftFileStore: LayoutDraftStoring {
    public init() {}

    public func loadDraft(inScanFolder folder: URL) throws -> StoredLayoutDraft? {
        let url = RoomScanLayout.layoutDraftURL(in: folder)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        // The size is checked before the file is read, so a huge file is never loaded.
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        if let size = values?.fileSize, size > LayoutLimits.maxFileBytes {
            throw LayoutError.unreadable("The file is too large.")
        }
        // A read failure is passed on as it is, not as `LayoutError.unreadable`: the file
        // may be intact (see `LayoutDraftStoring.loadDraft`).
        let data = try Data(contentsOf: url)
        return try LayoutDraftCodec.decode(data)
    }

    public func saveDraft(_ draft: StoredLayoutDraft, inScanFolder folder: URL) throws {
        let data = try LayoutDraftCodec.encode(draft)
        var isDirectory: ObjCBool = false
        let folderExists = FileManager.default.fileExists(
            atPath: folder.path(percentEncoded: false),
            isDirectory: &isDirectory
        )
        guard folderExists, isDirectory.boolValue else {
            throw LayoutError.writeFailed("The room scan no longer exists.")
        }
        do {
            try data.write(to: RoomScanLayout.layoutDraftURL(in: folder), options: .atomic)
        } catch {
            throw LayoutError.writeFailed(error.localizedDescription)
        }
    }

    public func deleteDraft(inScanFolder folder: URL) throws {
        let url = RoomScanLayout.layoutDraftURL(in: folder)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw LayoutError.writeFailed(error.localizedDescription)
        }
    }
}

/// A draft store that stores nothing: drafts live only in memory, as before Phase 7.1.
/// The default of `FurnitureServices`, so tests and previews that do not care about the
/// autosave never touch the disk.
public struct DisabledLayoutDraftStore: LayoutDraftStoring {
    public init() {}

    public func loadDraft(inScanFolder folder: URL) throws -> StoredLayoutDraft? { nil }
    public func saveDraft(_ draft: StoredLayoutDraft, inScanFolder folder: URL) throws {}
    public func deleteDraft(inScanFolder folder: URL) throws {}
}

/// In-memory `LayoutDraftStoring` for tests and previews. Counts its writes, so a test can
/// check that autosaves are coalesced and that a finished draft is removed.
public final class InMemoryLayoutDraftStore: LayoutDraftStoring {
    private struct State {
        var drafts: [String: StoredLayoutDraft] = [:]
        var saveCount = 0
        var deleteCount = 0
    }

    private let state = Mutex(State())

    public init() {}

    /// Number of `saveDraft` calls so far.
    public var saveCount: Int { state.withLock { $0.saveCount } }
    /// Number of `deleteDraft` calls so far (also those that found nothing).
    public var deleteCount: Int { state.withLock { $0.deleteCount } }

    public func loadDraft(inScanFolder folder: URL) throws -> StoredLayoutDraft? {
        let key = Self.key(for: folder)
        return state.withLock { $0.drafts[key] }
    }

    public func saveDraft(_ draft: StoredLayoutDraft, inScanFolder folder: URL) throws {
        let key = Self.key(for: folder)
        state.withLock { state in
            state.drafts[key] = draft
            state.saveCount += 1
        }
    }

    public func deleteDraft(inScanFolder folder: URL) throws {
        let key = Self.key(for: folder)
        state.withLock { state in
            state.drafts[key] = nil
            state.deleteCount += 1
        }
    }

    private static func key(for folder: URL) -> String {
        folder.standardizedFileURL.path(percentEncoded: false)
    }
}

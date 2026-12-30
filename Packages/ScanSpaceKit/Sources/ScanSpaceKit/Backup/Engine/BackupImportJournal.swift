import Foundation

extension BackupImportMode: Codable {}

/// One step of a commit: what is at `destination` moves to `displaced/`, then the staged
/// item moves in. All three paths are relative and use `/`.
struct BackupImportMove: Codable, Equatable, Sendable {
    /// Below Documents, e.g. `Rooms/<UUID>`.
    var destination: String
    /// Below the staging folder's `payload/`; `nil` when the destination is only cleared.
    var staged: String?
    /// Below the staging folder's `displaced/`.
    var displaced: String

    /// The staged and the displaced item sit at the same relative path as the destination.
    init(path: String, hasStagedItem: Bool) {
        destination = path
        staged = hasStagedItem ? path : nil
        displaced = path
    }

    /// The file is private to the app, but a damaged one must never move anything outside
    /// the three folders of the user's data.
    var isValid: Bool {
        let paths = [destination, displaced] + (staged.map { [$0] } ?? [])
        return paths.allSatisfy(Self.isValidPath)
    }

    private static func isValidPath(_ path: String) -> Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let top = components.first else { return false }
        let folders: Set<String> = [
            BackupFormat.objectsDirectoryName, BackupFormat.roomsDirectoryName, BackupFormat.catalogDirectoryName,
        ]
        return folders.contains(top) && components.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
}

/// What a commit does and how far it is. The same value is `prepared.json` in the staging
/// folder (state `prepared`) and, from the first move on, the journal.
struct BackupImportJournal: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        /// Extracted and checked; nothing in Documents has changed.
        case prepared
        /// The moves are running.
        case committing
        /// Every move is done; only settings and cleaning up are left. There is no way
        /// back from here, and none is needed.
        case committed
    }

    static let currentVersion = 1
    /// Largest file read back: one move per scan and catalog item.
    static let maxFileBytes = 64 * 1024 * 1024

    var version = BackupImportJournal.currentVersion
    var state: State
    var importID: UUID
    var mode: BackupImportMode
    var moves: [BackupImportMove]
    /// Applied after the moves; `nil` for a merge.
    var settings: BackupSettingsSnapshot?

    func with(state: State) -> BackupImportJournal {
        var copy = self
        copy.state = state
        return copy
    }

    /// Writes atomically and waits until the bytes are on the storage: the moves that
    /// follow must never be on it without the journal that explains them.
    func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        try handle.synchronize()
    }

    /// - Throws: `BackupError.readFailed` for anything this version did not write.
    static func read(from url: URL) throws -> BackupImportJournal {
        guard let data = try? BackupFileSystem.readData(at: url, maxBytes: maxFileBytes),
              let journal = try? JSONDecoder().decode(BackupImportJournal.self, from: data),
              journal.version == currentVersion,
              journal.moves.allSatisfy(\.isValid)
        else {
            throw BackupError.readFailed("The record of the import can't be read.")
        }
        return journal
    }
}

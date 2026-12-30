import Foundation

/// `PlanEditStoring` on the real file system: `<scan>/plan-edit.json`. Never touches
/// `floorplan.json`.
public struct PlanEditFileStore: PlanEditStoring {
    public init() {}

    public func loadPlanEdit(inScanFolder folder: URL) throws -> PlanEditDocument? {
        let url = RoomScanLayout.planEditURL(in: folder)
        guard Self.exists(url) else { return nil }
        // The size is checked before the file is read, so a huge file is never loaded.
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        if let size = values?.fileSize, size > PlanEditCodec.maxFileBytes {
            throw PlanEditError.unreadable("The file is too large.")
        }
        // A read failure is passed on as it is, not as `unreadable`: the file may be intact.
        let data = try Data(contentsOf: url)
        return try PlanEditCodec.decode(data)
    }

    public func savePlanEdit(
        _ document: PlanEditDocument,
        inScanFolder folder: URL,
        overwrite: PlanEditOverwrite
    ) throws {
        let data = try PlanEditCodec.encode(document)
        var isDirectory: ObjCBool = false
        let folderExists = FileManager.default.fileExists(
            atPath: folder.path(percentEncoded: false),
            isDirectory: &isDirectory
        )
        guard folderExists, isDirectory.boolValue else {
            throw PlanEditError.writeFailed("The room scan no longer exists.")
        }
        let url = RoomScanLayout.planEditURL(in: folder)
        if Self.exists(url), !isReadable(inScanFolder: folder) {
            switch overwrite {
            case .onlyReadable:
                throw PlanEditError.existingFileNotReadable
            case .replacingUnreadable:
                try moveToBackup(url, inScanFolder: folder)
            }
        }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw PlanEditError.writeFailed(error.localizedDescription)
        }
    }

    public func removePlanEdit(inScanFolder folder: URL, overwrite: PlanEditOverwrite) throws {
        let url = RoomScanLayout.planEditURL(in: folder)
        guard Self.exists(url) else { return }
        guard isReadable(inScanFolder: folder) else {
            switch overwrite {
            case .onlyReadable:
                throw PlanEditError.existingFileNotReadable
            case .replacingUnreadable:
                try moveToBackup(url, inScanFolder: folder)
            }
            return
        }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw PlanEditError.writeFailed(error.localizedDescription)
        }
    }

    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    /// Whether the file on disk can be read by this app version. A file that cannot be
    /// read right now counts as not readable, so it is never replaced by accident.
    private func isReadable(inScanFolder folder: URL) -> Bool {
        do {
            _ = try loadPlanEdit(inScanFolder: folder)
            return true
        } catch {
            return false
        }
    }

    /// How many older set-aside files are kept next to the newest one. With more than
    /// that, setting a file aside is refused; none is ever deleted to make room.
    static let maxOlderBackups = 20

    /// Where the backup that was set aside before the newest one is kept:
    /// "plan-edit.unreadable-2.json", "-3" and so on.
    static func olderBackupURL(_ number: Int, in folder: URL) -> URL {
        folder.appending(path: "plan-edit.unreadable-\(number).json", directoryHint: .notDirectory)
    }

    /// Moves the file to the backup name. A backup that is already there is never
    /// deleted: it gets the first free numbered name first, so the newest set-aside file
    /// is always the one the app names to the user and nothing set aside is lost.
    private func moveToBackup(_ url: URL, inScanFolder folder: URL) throws {
        let backup = RoomScanLayout.planEditBackupURL(in: folder)
        let fileManager = FileManager.default
        do {
            if Self.exists(backup) {
                let candidates = (2...(Self.maxOlderBackups + 1)).map { Self.olderBackupURL($0, in: folder) }
                guard let free = candidates.first(where: { !Self.exists($0) }) else {
                    throw PlanEditError.writeFailed("The room's folder holds too many set-aside files.")
                }
                try fileManager.moveItem(at: backup, to: free)
            }
            try fileManager.moveItem(at: url, to: backup)
        } catch let error as PlanEditError {
            throw error
        } catch {
            throw PlanEditError.writeFailed("The old file couldn't be kept as a backup.")
        }
    }
}

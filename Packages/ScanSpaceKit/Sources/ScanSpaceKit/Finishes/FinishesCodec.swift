import Foundation

extension FinishesDocument {
    /// `nil` for a document the app can work with, else the reason as a sentence: too
    /// many rooms or wall finishes, a non-finite, non-positive or out-of-range value, a
    /// name that is too long. Checked when a file is read and before one is written.
    ///
    /// Ids are not checked against a plan: entries for rooms or walls that do not exist
    /// are valid and are ignored by their readers.
    public var validationFailure: String? {
        guard FinishBounds.isValid(assumedWallHeight, in: Self.assumedWallHeightRange) else {
            return "The assumed wall height is out of range."
        }
        guard rooms.count <= FinishesLimits.maxRooms else {
            return "It has too many rooms."
        }
        for room in rooms {
            guard room.wallOverrides.count <= FinishesLimits.maxWallOverridesPerRoom else {
                return "A room has too many wall finishes."
            }
            var specs: [FinishSpec] = room.wallOverrides.map { $0.finish }
            for spec in [room.wallDefault, room.floor, room.ceiling, room.skirting] {
                if let spec { specs.append(spec) }
            }
            for spec in specs where !spec.isValid {
                return "A finish has a value that is out of range."
            }
            for override in room.wallOverrides {
                guard case .roomEdge(_, let index) = override.face else { continue }
                guard index >= 0, index < FloorPlanCodec.maxPolygonPoints else {
                    return "A wall finish refers to an edge that cannot exist."
                }
            }
        }
        return nil
    }
}

/// JSON encoding of `FinishesDocument` (`finishes.json`): pretty-printed with sorted
/// keys, like `floorplan.json`, so files are stable, diffable and readable in the Files
/// app.
public enum FinishesCodec {
    /// - Throws: `FinishesError.writeFailed` for a document that is not valid
    ///   (`FinishesDocument.validationFailure`) or does not fit `FinishesLimits.maxFileBytes`.
    public static func encode(_ document: FinishesDocument) throws -> Data {
        if let failure = document.validationFailure {
            throw FinishesError.writeFailed(failure)
        }
        var stored = document
        stored.schemaVersion = FinishesDocument.currentSchemaVersion
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data: Data
        do {
            data = try encoder.encode(stored)
        } catch {
            throw FinishesError.writeFailed(error.localizedDescription)
        }
        guard data.count <= FinishesLimits.maxFileBytes else {
            throw FinishesError.writeFailed("The finishes are too large to store.")
        }
        return data
    }

    /// - Throws: `FinishesError.unreadable` for anything that is not a valid finishes
    ///   file (also a `schemaVersion` below 1), `.unsupportedSchemaVersion` for a
    ///   `schemaVersion` above `FinishesDocument.currentSchemaVersion`.
    public static func decode(_ data: Data) throws -> FinishesDocument {
        guard data.count <= FinishesLimits.maxFileBytes else {
            throw FinishesError.unreadable("The file is too large.")
        }
        let decoder = JSONDecoder()
        // The version first: a newer file may not decode as today's document, and
        // "saved by a newer version" is the more helpful message.
        let header: VersionHeader
        do {
            header = try decoder.decode(VersionHeader.self, from: data)
        } catch {
            throw FinishesError.unreadable("It is not a ScanSpace finishes file.")
        }
        guard header.schemaVersion >= 1 else {
            throw FinishesError.unreadable("Its format version is not valid.")
        }
        guard header.schemaVersion <= FinishesDocument.currentSchemaVersion else {
            throw FinishesError.unsupportedSchemaVersion(header.schemaVersion)
        }
        let document: FinishesDocument
        do {
            document = try decoder.decode(FinishesDocument.self, from: data)
        } catch {
            throw FinishesError.unreadable("Some of its data is missing or invalid.")
        }
        if let failure = document.validationFailure {
            throw FinishesError.unreadable(failure)
        }
        return document
    }

    private struct VersionHeader: Decodable {
        var schemaVersion: Int
    }
}

/// `FinishesStoring` on the real file system: `<scan>/finishes.json`.
public struct FinishesFileStore: FinishesStoring {
    public init() {}

    public func loadFinishes(inScanFolder folder: URL) throws -> FinishesDocument? {
        let url = RoomScanLayout.finishesURL(in: folder)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        // The size is checked before the file is read, so a huge file is never loaded.
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        if let size = values?.fileSize, size > FinishesLimits.maxFileBytes {
            throw FinishesError.unreadable("The file is too large.")
        }
        // A read failure is passed on as it is, not as `unreadable`: the file may be intact.
        let data = try Data(contentsOf: url)
        return try FinishesCodec.decode(data)
    }

    public func saveFinishes(_ document: FinishesDocument, inScanFolder folder: URL, overwrite: FinishesOverwrite) throws {
        let data = try FinishesCodec.encode(document)
        var isDirectory: ObjCBool = false
        let folderExists = FileManager.default.fileExists(
            atPath: folder.path(percentEncoded: false),
            isDirectory: &isDirectory
        )
        guard folderExists, isDirectory.boolValue else {
            throw FinishesError.writeFailed("The room scan no longer exists.")
        }
        let url = RoomScanLayout.finishesURL(in: folder)
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            switch overwrite {
            case .onlyReadable:
                if !isReadable(inScanFolder: folder) { throw FinishesError.existingFileNotReadable }
            case .replacingUnreadable:
                // Also when the file can be read by now (repaired or replaced through the
                // Files app while the reset was offered): the user was told it is kept.
                try moveToBackup(url, inScanFolder: folder)
            }
        }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw FinishesError.writeFailed(error.localizedDescription)
        }
    }

    /// Whether the file on disk can be read by this app version. A file that cannot be
    /// read right now counts as not readable, so it is never replaced by accident.
    private func isReadable(inScanFolder folder: URL) -> Bool {
        do {
            _ = try loadFinishes(inScanFolder: folder)
            return true
        } catch {
            return false
        }
    }

    /// Moves the file aside (replacing an older backup), so nothing the user confirmed
    /// to reset is lost for good.
    private func moveToBackup(_ url: URL, inScanFolder folder: URL) throws {
        let backup = RoomScanLayout.finishesBackupURL(in: folder)
        do {
            if FileManager.default.fileExists(atPath: backup.path(percentEncoded: false)) {
                try FileManager.default.removeItem(at: backup)
            }
            try FileManager.default.moveItem(at: url, to: backup)
        } catch {
            throw FinishesError.writeFailed("The old file couldn't be kept as a backup.")
        }
    }
}

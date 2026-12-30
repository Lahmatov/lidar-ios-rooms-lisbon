import Foundation

/// JSON encoding of `PlanEditDocument` (`plan-edit.json`): pretty-printed with sorted
/// keys, like `floorplan.json`. A file is accepted or rejected as a whole; entries are
/// never skipped, so the next save cannot silently drop them (docs/adr/0006).
public enum PlanEditCodec {
    /// Largest file the app reads or writes, in bytes: a whole plan and its locks.
    public static let maxFileBytes = FloorPlanCodec.maxFileBytes + 1024 * 1024

    /// Always stores `PlanEditDocument.currentSchemaVersion`.
    /// - Throws: `PlanEditError.writeFailed` for a document that fails
    ///   `PlanEditDocument.validationFailure`, holds a non-finite number or does not fit
    ///   `maxFileBytes`.
    public static func encode(_ document: PlanEditDocument) throws -> Data {
        if let reason = document.validationFailure {
            throw PlanEditError.writeFailed(reason)
        }
        var stored = document
        stored.schemaVersion = PlanEditDocument.currentSchemaVersion
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data: Data
        do {
            data = try encoder.encode(stored)
        } catch {
            throw PlanEditError.writeFailed(error.localizedDescription)
        }
        guard data.count <= maxFileBytes else {
            throw PlanEditError.writeFailed("The edited plan is too large to store.")
        }
        return data
    }

    /// - Throws: `PlanEditError.unreadable` for anything that is not a valid edit file
    ///   (also a `schemaVersion` below 1), `.unsupportedSchemaVersion` when the file or
    ///   its embedded plan was written by a newer app.
    public static func decode(_ data: Data) throws -> PlanEditDocument {
        guard data.count <= maxFileBytes else {
            throw PlanEditError.unreadable("The file is too large.")
        }
        let decoder = JSONDecoder()
        try checkVersions(of: data, decoder: decoder)
        let document: PlanEditDocument
        do {
            document = try decoder.decode(PlanEditDocument.self, from: data)
        } catch {
            throw PlanEditError.unreadable("Some of its data is missing or invalid.")
        }
        if let failure = document.validationFailure {
            throw PlanEditError.unreadable(failure)
        }
        return document
    }

    /// The versions first: a newer file may not decode as today's document, and "saved
    /// by a newer version" is the more helpful message.
    private static func checkVersions(of data: Data, decoder: JSONDecoder) throws {
        let header: VersionHeader
        do {
            header = try decoder.decode(VersionHeader.self, from: data)
        } catch {
            throw PlanEditError.unreadable("It is not a ScanSpace edited plan.")
        }
        guard header.schemaVersion >= 1 else {
            throw PlanEditError.unreadable("Its format version is not valid.")
        }
        guard header.schemaVersion <= PlanEditDocument.currentSchemaVersion else {
            throw PlanEditError.unsupportedSchemaVersion(header.schemaVersion)
        }
        // A missing or odd plan header is left to the full decode, which reports it.
        if let embedded = try? decoder.decode(EmbeddedPlanHeader.self, from: data),
           embedded.plan.schemaVersion > FloorPlan.currentSchemaVersion {
            throw PlanEditError.unsupportedSchemaVersion(embedded.plan.schemaVersion)
        }
    }

    private struct VersionHeader: Decodable {
        var schemaVersion: Int
    }

    private struct EmbeddedPlanHeader: Decodable {
        var plan: VersionHeader
    }
}

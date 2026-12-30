import Foundation
import Testing
@testable import ScanSpaceKit

/// Fixtures of the edit-file tests.
enum PlanEditPersistenceFixtures {
    static var scan: FloorPlan { .roomTestStudio() }

    /// The studio with one room renamed: an edit that leaves the geometry valid.
    static var edited: FloorPlan {
        var plan = scan
        plan.rooms[0].name = "Office"
        return plan
    }

    static var document: PlanEditDocument {
        PlanEditDocument(
            plan: edited,
            locks: [WallLengthLock(wallID: RoomTestIDs.northWall, lengthMeters: 4)],
            scanFingerprint: PlanFingerprint.make(of: scan)
        )
    }

    /// The bytes of a document that `PlanEditCodec.encode` would refuse.
    static func unchecked(_ document: PlanEditDocument) throws -> Data {
        try JSONEncoder().encode(document)
    }
}

@Suite("PlanEditCodec")
struct PlanEditPersistenceCodecTests {
    typealias Fixtures = PlanEditPersistenceFixtures

    @Test func roundTripsADocumentWithLocks() throws {
        let document = Fixtures.document
        let data = try PlanEditCodec.encode(document)
        let decoded = try PlanEditCodec.decode(data)
        #expect(decoded == document)
    }

    @Test func writesPrettyJSONWithSortedKeys() throws {
        let data = try PlanEditCodec.encode(Fixtures.document)
        let text = String(decoding: data, as: UTF8.self)
        let locks = try #require(text.range(of: "\n  \"locks\""))
        let plan = try #require(text.range(of: "\n  \"plan\""))
        let fingerprint = try #require(text.range(of: "\n  \"scanFingerprint\""))
        let version = try #require(text.range(of: "\n  \"schemaVersion\""))
        #expect(locks.lowerBound < plan.lowerBound)
        #expect(plan.lowerBound < fingerprint.lowerBound)
        #expect(fingerprint.lowerBound < version.lowerBound)
    }

    @Test func alwaysStoresTheCurrentVersion() throws {
        var document = Fixtures.document
        document.schemaVersion = 0
        let decoded = try PlanEditCodec.decode(try PlanEditCodec.encode(document))
        #expect(decoded.schemaVersion == PlanEditDocument.currentSchemaVersion)
    }

    @Test func aNewerFileIsReportedByItsVersion() {
        let data = Data(#"{"schemaVersion":2}"#.utf8)
        #expect(throws: PlanEditError.unsupportedSchemaVersion(2)) {
            try PlanEditCodec.decode(data)
        }
    }

    @Test func aNewerEmbeddedPlanIsReportedByItsVersion() {
        let data = Data(#"{"schemaVersion":1,"plan":{"schemaVersion":7}}"#.utf8)
        #expect(throws: PlanEditError.unsupportedSchemaVersion(7)) {
            try PlanEditCodec.decode(data)
        }
    }

    @Test func versionZeroIsUnreadable() {
        let data = Data(#"{"schemaVersion":0}"#.utf8)
        #expect(throws: PlanEditError.unreadable("Its format version is not valid.")) {
            try PlanEditCodec.decode(data)
        }
    }

    @Test func textThatIsNotJSONIsUnreadable() {
        #expect(throws: PlanEditError.unreadable("It is not a ScanSpace edited plan.")) {
            try PlanEditCodec.decode(Data("damaged".utf8))
        }
    }

    @Test func aTooLargeFileIsUnreadable() {
        let data = Data(count: PlanEditCodec.maxFileBytes + 1)
        #expect(PlanEditCodec.maxFileBytes == 9 * 1024 * 1024)
        #expect(throws: PlanEditError.unreadable("The file is too large.")) {
            try PlanEditCodec.decode(data)
        }
    }

    @Test func aLockOutOfRangeRejectsTheWholeFile() throws {
        var document = Fixtures.document
        document.locks.append(WallLengthLock(wallID: RoomTestIDs.eastWall, lengthMeters: 500))
        let data = try Fixtures.unchecked(document)
        #expect(throws: PlanEditError.unreadable("A locked length is out of range.")) {
            try PlanEditCodec.decode(data)
        }
        #expect(throws: PlanEditError.writeFailed("A locked length is out of range.")) {
            try PlanEditCodec.encode(document)
        }
    }

    @Test func tooManyLocksRejectTheFile() throws {
        var document = Fixtures.document
        let lock = WallLengthLock(wallID: RoomTestIDs.northWall, lengthMeters: 4)
        document.locks = Array(repeating: lock, count: PlanEditLimits.maxLocks + 1)
        let data = try Fixtures.unchecked(document)
        #expect(throws: PlanEditError.unreadable("It has too many locked lengths.")) {
            try PlanEditCodec.decode(data)
        }
    }

    // MARK: Document

    @Test func validDocumentsHaveNoFailure() {
        #expect(Fixtures.document.validationFailure == nil)
    }

    @Test func anOverlongFingerprintIsAFailure() {
        var document = Fixtures.document
        document.scanFingerprint = String(repeating: "a", count: PlanFingerprint.maximumLength + 1)
        #expect(document.validationFailure == "Its reference to the scan is not valid.")
    }

    @Test func theStateDropsLocksOfMissingWalls() {
        var document = Fixtures.document
        document.locks.append(WallLengthLock(wallID: RoomTestIDs.id(200), lengthMeters: 2))
        let state = document.state
        #expect(state.plan == document.plan)
        #expect(state.locks == [WallLengthLock(wallID: RoomTestIDs.northWall, lengthMeters: 4)])
    }

    // MARK: Fingerprint

    @Test func equalPlansHaveEqualFingerprintsOfSixteenHexDigits() {
        let first = PlanFingerprint.make(of: Fixtures.scan)
        let second = PlanFingerprint.make(of: Fixtures.scan)
        let isHex = first.allSatisfy { $0.isHexDigit }
        #expect(first == second)
        #expect(first.count == 16)
        #expect(isHex)
    }

    @Test func anyChangedNumberIdOrNameChangesTheFingerprint() {
        let base = PlanFingerprint.make(of: Fixtures.scan)
        var number = Fixtures.scan
        number.walls[0].height = 2.6
        var identifier = Fixtures.scan
        identifier.walls[0].id = RoomTestIDs.id(210)
        let fingerprints = [number, identifier, Fixtures.edited].map { PlanFingerprint.make(of: $0) }
        #expect(!fingerprints.contains(base))
        #expect(Set(fingerprints).count == 3)
    }

    @Test func zeroAndNegativeZeroAreTheSame() {
        var negative = Fixtures.scan
        negative.walls[0].start.x = -0.0
        #expect(PlanFingerprint.make(of: negative) == PlanFingerprint.make(of: Fixtures.scan))
    }
}

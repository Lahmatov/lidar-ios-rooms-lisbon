import Foundation

/// The edited plan of a room scan, stored as `plan-edit.json` in the scan folder
/// (`PlanEditStoring`, docs/adr/0006). The scanned `floorplan.json` is never changed;
/// this file holds the whole edited plan next to it, so "Reset to scan" is deleting it.
///
/// **Versioning:** `schemaVersion` is this file's own version, checked by
/// `PlanEditCodec`. The embedded `plan` carries the `FloorPlan` schema version it was
/// written with. Bump `currentSchemaVersion` for changes an older app could not read.
public struct PlanEditDocument: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// The plan as edited: the plan every viewer, the validator, the assistant, the
    /// finishes, the estimate and the exports use while this file exists.
    public var plan: FloorPlan
    /// Locked wall lengths. An entry for a wall that is not in `plan` is ignored.
    public var locks: [WallLengthLock]
    /// `PlanFingerprint.make(of:)` of the scanned plan the edits were made on. When the
    /// scan is processed again it no longer matches, and the user is told
    /// (`PlanEditNotice.scanChangedSinceEdit`); the edited plan stays in use.
    public var scanFingerprint: String

    public init(
        plan: FloorPlan,
        locks: [WallLengthLock] = [],
        scanFingerprint: String,
        schemaVersion: Int = PlanEditDocument.currentSchemaVersion
    ) {
        self.schemaVersion = schemaVersion
        self.plan = plan
        self.locks = locks
        self.scanFingerprint = scanFingerprint
    }

    /// The document made from an editor state.
    public init(state: PlanEditState, scanFingerprint: String) {
        self.init(plan: state.plan, locks: state.locks, scanFingerprint: scanFingerprint)
    }

    /// What the editor continues from. Locks of walls that are gone are dropped.
    public var state: PlanEditState {
        PlanEditState(plan: plan, locks: locks).droppingDanglingLocks()
    }

    /// `nil` for a document the app can work with, else the reason as a sentence.
    /// Checked when a file is read and before one is written.
    public var validationFailure: String? {
        guard (1...FloorPlan.currentSchemaVersion).contains(plan.schemaVersion) else {
            return "Its plan has a format version this app cannot read."
        }
        guard plan.elementCount <= FloorPlanCodec.maxElementCount else {
            return "It has too many elements."
        }
        for room in plan.rooms where room.polygon.count > FloorPlanCodec.maxPolygonPoints {
            return "A room outline has too many corners."
        }
        guard locks.count <= PlanEditLimits.maxLocks else {
            return "It has too many locked lengths."
        }
        for lock in locks {
            let length = lock.lengthMeters
            guard length.isFinite, PlanEditLimits.wallLengthRange.contains(length) else {
                return "A locked length is out of range."
            }
        }
        guard scanFingerprint.utf8.count <= PlanFingerprint.maximumLength else {
            return "Its reference to the scan is not valid."
        }
        return nil
    }
}

/// A short, stable summary of a plan's content: equal plans give equal fingerprints, and
/// a plan that was processed again almost certainly gives another one. Not a security
/// feature; it only answers "is this still the scan the edits were made on?".
public enum PlanFingerprint {
    /// Longest fingerprint a file may carry, in UTF-8 bytes.
    public static let maximumLength = 64

    /// 16 hexadecimal digits (FNV-1a, 64 bit) over every id, number and name of the
    /// plan, in plan order. Independent of how the plan is encoded as JSON.
    public static func make(of plan: FloorPlan) -> String {
        var hash = Hasher64()
        hash.add(plan.rooms.count)
        for room in plan.rooms {
            hash.add(room.id)
            hash.add(room.name)
            hash.add(room.polygon.count)
            for corner in room.polygon { hash.add(corner) }
        }
        hash.add(plan.walls.count)
        for wall in plan.walls {
            hash.add(wall.id)
            hash.add(wall.roomID)
            hash.add(wall.start)
            hash.add(wall.end)
            hash.add(wall.thickness)
            hash.add(wall.height)
        }
        hash.add(plan.doors.count)
        for door in plan.doors {
            hash.add(door.id)
            hash.add(door.swing?.hinge.rawValue ?? "")
            hash.add(door.swing?.side.rawValue ?? "")
        }
        let features = plan.wallFeatures
        hash.add(features.count)
        for feature in features {
            hash.add(feature.kind.rawValue)
            hash.add(feature.id)
            hash.add(feature.wallID)
            hash.add(feature.start)
            hash.add(feature.end)
            hash.add(feature.height)
            hash.add(feature.sillHeight)
        }
        hash.add(plan.objects.count)
        for object in plan.objects {
            hash.add(object.id)
            hash.add(object.category)
            hash.add(object.roomID)
            hash.add(object.center)
            hash.add(object.elevation)
            hash.add(object.width)
            hash.add(object.depth)
            hash.add(object.height)
            hash.add(object.rotationDegrees)
        }
        return hash.hexString
    }

    /// FNV-1a over bytes. Deterministic across launches and devices, unlike `Hasher`.
    private struct Hasher64 {
        private var value: UInt64 = 0xcbf2_9ce4_8422_2325

        mutating func add(_ byte: UInt8) {
            value ^= UInt64(byte)
            value = value &* 0x0000_0100_0000_01b3
        }

        mutating func add(_ bits: UInt64) {
            var rest = bits
            for _ in 0..<8 {
                add(UInt8(truncatingIfNeeded: rest))
                rest >>= 8
            }
        }

        mutating func add(_ count: Int) {
            add(UInt64(truncatingIfNeeded: count))
        }

        mutating func add(_ number: Double) {
            // 0 and −0 are the same length; NaN payloads are not told apart.
            if number == 0 {
                add(UInt64(0))
            } else if number.isNaN {
                add(UInt64.max)
            } else {
                add(number.bitPattern)
            }
        }

        mutating func add(_ point: PlanPoint) {
            add(point.x)
            add(point.z)
        }

        mutating func add(_ text: String) {
            for byte in text.utf8 { add(byte) }
            // Ends the text, so "ab" + "c" and "a" + "bc" differ.
            add(UInt8(0xff))
        }

        mutating func add(_ id: UUID?) {
            add(id?.uuidString ?? "-")
        }

        var hexString: String {
            let digits = String(value, radix: 16)
            return String(repeating: "0", count: Swift.max(0, 16 - digits.count)) + digits
        }
    }
}

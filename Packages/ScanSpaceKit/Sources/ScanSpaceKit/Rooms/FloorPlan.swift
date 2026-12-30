import Foundation

/// A point (or vector) in the top-down plan, in **metres**.
///
/// Plan coordinates are the horizontal part of the app's 3D space (metres, +Y up, as
/// RoomPlan / USD / SceneKit use it): `x` is the 3D x axis and `z` the 3D z axis.
/// In the 2D drawing `x` grows to the right and `z` grows towards the bottom of the
/// screen (the view from above, looking down the −Y axis).
public struct PlanPoint: Codable, Hashable, Sendable {
    public var x: Double
    public var z: Double

    public init(x: Double, z: Double) {
        self.x = x
        self.z = z
    }

    public static let zero = PlanPoint(x: 0, z: 0)
}

/// Something that runs in a straight line through the plan: a wall, or a door, window or
/// opening in a wall. `start` and `end` are in metres; the order defines the direction
/// that `DoorSwing.Side` refers to.
public protocol PlanSpan {
    var start: PlanPoint { get }
    var end: PlanPoint { get }
}

extension PlanSpan {
    /// Distance from `start` to `end` in metres.
    public var length: Double { PlanGeometry.distance(start, end) }

    public var midpoint: PlanPoint {
        PlanPoint(x: (start.x + end.x) / 2, z: (start.z + end.z) / 2)
    }
}

/// How a door leaf opens, when known. RoomPlan does not report it, so scanned plans
/// have `nil`; the sample apartment and later manual edits can set it.
public struct DoorSwing: Codable, Hashable, Sendable {
    /// The end of the door's span that carries the hinges.
    public enum Hinge: String, Codable, CaseIterable, Sendable {
        case start
        case end
    }

    /// The side of the door's span the leaf swings into, seen in the top-down plan
    /// (x to the right, z towards the bottom) while looking from `start` to `end`.
    /// `PlanGeometry.normal(of:side:)` turns it into a vector.
    public enum Side: String, Codable, CaseIterable, Sendable {
        case left
        case right
    }

    public var hinge: Hinge
    public var side: Side

    public init(hinge: Hinge, side: Side) {
        self.hinge = hinge
        self.side = side
    }
}

/// The app's own description of a scanned (or sample) apartment, stored as
/// `floorplan.json` in a room scan folder. It does not depend on RoomPlan, so layout,
/// drawing and the AI assistant work in the Simulator and in unit tests.
///
/// Conventions:
/// - **Units:** metres everywhere. Angles are in degrees (`rotationDegrees`).
/// - **3D axes:** +Y up. Floor level is `y == 0`; heights and elevations are measured
///   from it.
/// - **2D plan:** `PlanPoint(x, z)`, the view from above (see `PlanPoint`).
/// - **Rotation about Y:** right-handed, like SceneKit's `eulerAngles.y` and RoomPlan
///   transforms. An object rotated by `r` has its local +X axis (its width) pointing to
///   `(cos r, −sin r)` in plan `(x, z)` and its local +Z axis (its depth) to
///   `(sin r, cos r)`.
/// - **Identity:** every element has a stable `id`. References (`roomID`, `wallID`) may
///   be `nil` or point to a missing element; readers must cope with both.
/// - **Versioning:** `schemaVersion` is checked by `FloorPlanCodec`. Bump
///   `currentSchemaVersion` for changes an older app could not read.
public struct FloorPlan: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var rooms: [Room]
    public var walls: [Wall]
    public var doors: [Door]
    public var windows: [Window]
    public var openings: [Opening]
    /// Furniture and fixtures that were in the rooms when they were scanned.
    public var objects: [ExistingObject]

    public init(
        rooms: [Room] = [],
        walls: [Wall] = [],
        doors: [Door] = [],
        windows: [Window] = [],
        openings: [Opening] = [],
        objects: [ExistingObject] = [],
        schemaVersion: Int = FloorPlan.currentSchemaVersion
    ) {
        self.schemaVersion = schemaVersion
        self.rooms = rooms
        self.walls = walls
        self.doors = doors
        self.windows = windows
        self.openings = openings
        self.objects = objects
    }

    /// A plan without any content (e.g. a scan that found nothing).
    public static let empty = FloorPlan()

    public var isEmpty: Bool {
        rooms.isEmpty && walls.isEmpty && doors.isEmpty && windows.isEmpty && openings.isEmpty && objects.isEmpty
    }

    /// Number of elements of all kinds. `FloorPlanCodec` refuses files above
    /// `FloorPlanCodec.maxElementCount`.
    public var elementCount: Int {
        rooms.count + walls.count + doors.count + windows.count + openings.count + objects.count
    }
}

// MARK: - Elements

extension FloorPlan {
    public struct Room: Codable, Identifiable, Hashable, Sendable {
        public var id: UUID
        public var name: String
        /// Outline of the usable floor in metres: at least three corners for a valid
        /// room, in either winding order, without repeating the first corner at the end.
        public var polygon: [PlanPoint]

        public init(id: UUID = UUID(), name: String, polygon: [PlanPoint]) {
            self.id = id
            self.name = name
            self.polygon = polygon
        }

        /// Floor area in square metres (0 for a degenerate outline).
        public var area: Double { PlanGeometry.area(of: polygon) }
    }

    public struct Wall: Codable, Identifiable, Hashable, Sendable, PlanSpan {
        public var id: UUID
        /// The room this wall belongs to; `nil` for a wall shared by rooms or not assigned.
        public var roomID: UUID?
        /// The wall's reference line. For scanned plans this is the surface RoomPlan
        /// measured (the side facing the room); `thickness` is drawn centred on it.
        public var start: PlanPoint
        public var end: PlanPoint
        /// Nominal thickness in metres. RoomPlan does not measure it, so scanned walls
        /// get a default; use `Room.polygon` for the usable floor.
        public var thickness: Double
        /// Height above the floor in metres.
        public var height: Double

        public init(
            id: UUID = UUID(),
            roomID: UUID? = nil,
            start: PlanPoint,
            end: PlanPoint,
            thickness: Double,
            height: Double
        ) {
            self.id = id
            self.roomID = roomID
            self.start = start
            self.end = end
            self.thickness = thickness
            self.height = height
        }
    }

    public struct Door: Codable, Identifiable, Hashable, Sendable, PlanSpan {
        public var id: UUID
        /// The wall this door is in, if one was found.
        public var wallID: UUID?
        /// The door opening along its wall; `length` is the door's width.
        public var start: PlanPoint
        public var end: PlanPoint
        /// Height of the door opening in metres; its bottom is at floor level.
        public var height: Double
        /// `nil` when unknown (always for scanned plans).
        public var swing: DoorSwing?
        /// Whether the door stood open while scanning, when RoomPlan reported it.
        public var isOpen: Bool?

        public init(
            id: UUID = UUID(),
            wallID: UUID? = nil,
            start: PlanPoint,
            end: PlanPoint,
            height: Double,
            swing: DoorSwing? = nil,
            isOpen: Bool? = nil
        ) {
            self.id = id
            self.wallID = wallID
            self.start = start
            self.end = end
            self.height = height
            self.swing = swing
            self.isOpen = isOpen
        }

        public var width: Double { length }
    }

    public struct Window: Codable, Identifiable, Hashable, Sendable, PlanSpan {
        public var id: UUID
        public var wallID: UUID?
        /// The window along its wall; `length` is the window's width.
        public var start: PlanPoint
        public var end: PlanPoint
        /// Height of the window itself in metres.
        public var height: Double
        /// Height of the window's bottom edge above the floor in metres.
        public var sillHeight: Double

        public init(
            id: UUID = UUID(),
            wallID: UUID? = nil,
            start: PlanPoint,
            end: PlanPoint,
            height: Double,
            sillHeight: Double
        ) {
            self.id = id
            self.wallID = wallID
            self.start = start
            self.end = end
            self.height = height
            self.sillHeight = sillHeight
        }

        public var width: Double { length }
    }

    /// A hole in a wall without a door leaf or glass: a passage, an arch, a hatch.
    public struct Opening: Codable, Identifiable, Hashable, Sendable, PlanSpan {
        public var id: UUID
        public var wallID: UUID?
        public var start: PlanPoint
        public var end: PlanPoint
        public var height: Double
        /// Height of the opening's bottom edge above the floor; 0 for a passage.
        public var sillHeight: Double

        public init(
            id: UUID = UUID(),
            wallID: UUID? = nil,
            start: PlanPoint,
            end: PlanPoint,
            height: Double,
            sillHeight: Double = 0
        ) {
            self.id = id
            self.wallID = wallID
            self.start = start
            self.end = end
            self.height = height
            self.sillHeight = sillHeight
        }

        public var width: Double { length }
    }

    /// A piece of furniture or a fixture found by the scan, as an upright box.
    public struct ExistingObject: Codable, Identifiable, Hashable, Sendable {
        public var id: UUID
        /// Free-form category. Scans use the names in `PlanObjectCategory`
        /// (`sofa`, `bed`, `table`, `storage`, …); unknown values must be tolerated.
        public var category: String
        public var roomID: UUID?
        /// Centre of the box in the plan.
        public var center: PlanPoint
        /// Height of the box's bottom above the floor in metres (0 when it stands on the floor).
        public var elevation: Double
        /// Size along the object's local X axis in metres.
        public var width: Double
        /// Size along the object's local Z axis in metres.
        public var depth: Double
        /// Size along Y in metres.
        public var height: Double
        /// Rotation about +Y in degrees (see the conventions on `FloorPlan`).
        public var rotationDegrees: Double

        public init(
            id: UUID = UUID(),
            category: String,
            roomID: UUID? = nil,
            center: PlanPoint,
            elevation: Double = 0,
            width: Double,
            depth: Double,
            height: Double,
            rotationDegrees: Double = 0
        ) {
            self.id = id
            self.category = category
            self.roomID = roomID
            self.center = center
            self.elevation = elevation
            self.width = width
            self.depth = depth
            self.height = height
            self.rotationDegrees = rotationDegrees
        }

        public var rotationRadians: Double { rotationDegrees * .pi / 180 }

        /// The four corners of the box in the plan, in the order
        /// (−w, −d), (+w, −d), (+w, +d), (−w, +d) of the object's local half extents.
        public var footprint: [PlanPoint] {
            let widthAxis = PlanGeometry.widthAxis(rotationRadians: rotationRadians)
            let depthAxis = PlanGeometry.depthAxis(rotationRadians: rotationRadians)
            let halfWidth = widthAxis * (width / 2)
            let halfDepth = depthAxis * (depth / 2)
            return [
                center - halfWidth - halfDepth,
                center + halfWidth - halfDepth,
                center + halfWidth + halfDepth,
                center - halfWidth + halfDepth,
            ]
        }
    }
}

// MARK: - Wall features

extension FloorPlan {
    /// A door, window or opening reduced to what drawing code needs to cut it out of a
    /// wall, so all three can be handled in one loop.
    public struct WallFeature: Identifiable, Hashable, Sendable, PlanSpan {
        public enum Kind: String, CaseIterable, Sendable {
            case door
            case window
            case opening
        }

        public var kind: Kind
        public var id: UUID
        public var wallID: UUID?
        public var start: PlanPoint
        public var end: PlanPoint
        public var height: Double
        /// 0 for doors.
        public var sillHeight: Double

        public init(
            kind: Kind,
            id: UUID,
            wallID: UUID?,
            start: PlanPoint,
            end: PlanPoint,
            height: Double,
            sillHeight: Double
        ) {
            self.kind = kind
            self.id = id
            self.wallID = wallID
            self.start = start
            self.end = end
            self.height = height
            self.sillHeight = sillHeight
        }
    }

    /// All doors, then windows, then openings, each in its stored order.
    public var wallFeatures: [WallFeature] {
        let doorFeatures = doors.map {
            WallFeature(kind: .door, id: $0.id, wallID: $0.wallID, start: $0.start, end: $0.end, height: $0.height, sillHeight: 0)
        }
        let windowFeatures = windows.map {
            WallFeature(
                kind: .window, id: $0.id, wallID: $0.wallID, start: $0.start, end: $0.end,
                height: $0.height, sillHeight: $0.sillHeight
            )
        }
        let openingFeatures = openings.map {
            WallFeature(
                kind: .opening, id: $0.id, wallID: $0.wallID, start: $0.start, end: $0.end,
                height: $0.height, sillHeight: $0.sillHeight
            )
        }
        return doorFeatures + windowFeatures + openingFeatures
    }

    public func wall(id: UUID) -> Wall? {
        walls.first { $0.id == id }
    }

    public func room(id: UUID) -> Room? {
        rooms.first { $0.id == id }
    }

    /// Smallest axis-aligned rectangle around every wall, room outline, wall feature and
    /// object footprint; `nil` for an empty plan.
    public var bounds: PlanBounds? {
        var points: [PlanPoint] = []
        for room in rooms { points.append(contentsOf: room.polygon) }
        for wall in walls { points.append(contentsOf: [wall.start, wall.end]) }
        for feature in wallFeatures { points.append(contentsOf: [feature.start, feature.end]) }
        for object in objects { points.append(contentsOf: object.footprint) }
        return PlanBounds(points: points)
    }
}

// MARK: - Object categories

/// The object categories a scan can produce (the names of RoomPlan's
/// `CapturedRoom.Object.Category` cases). `FloorPlan.ExistingObject.category` is a plain
/// string so later phases can add their own (e.g. catalogue furniture).
public enum PlanObjectCategory {
    public static let storage = "storage"
    public static let refrigerator = "refrigerator"
    public static let stove = "stove"
    public static let bed = "bed"
    public static let sink = "sink"
    public static let washerDryer = "washerDryer"
    public static let toilet = "toilet"
    public static let bathtub = "bathtub"
    public static let oven = "oven"
    public static let dishwasher = "dishwasher"
    public static let table = "table"
    public static let sofa = "sofa"
    public static let chair = "chair"
    public static let fireplace = "fireplace"
    public static let television = "television"
    public static let stairs = "stairs"
    /// Used when the scan reports a category this app version does not know.
    public static let unknown = "unknown"

    public static let all: [String] = [
        storage, refrigerator, stove, bed, sink, washerDryer, toilet, bathtub, oven,
        dishwasher, table, sofa, chair, fireplace, television, stairs,
    ]

    /// Name for labels and VoiceOver, e.g. `washerDryer` → "Washer / dryer". Unknown
    /// categories are shown as they are stored.
    public static func displayName(for category: String) -> String {
        switch category {
        case storage: "Storage"
        case refrigerator: "Refrigerator"
        case stove: "Stove"
        case bed: "Bed"
        case sink: "Sink"
        case washerDryer: "Washer / dryer"
        case toilet: "Toilet"
        case bathtub: "Bathtub"
        case oven: "Oven"
        case dishwasher: "Dishwasher"
        case table: "Table"
        case sofa: "Sofa"
        case chair: "Chair"
        case fireplace: "Fireplace"
        case television: "Television"
        case stairs: "Stairs"
        case unknown: "Object"
        default: category
        }
    }
}

import Foundation

// What `SurfaceAreaEngine` measures in a `FloorPlan` (Phase 8): per room the floor and
// ceiling area, the perimeter and every finishable wall face with its openings. Plain
// values in metres and square metres; the calculators and the 3D view only read them.

/// A stretch along one axis, in metres.
public struct SurfaceSpan: Hashable, Sendable {
    public var lower: Double
    public var upper: Double

    public init(lower: Double, upper: Double) {
        self.lower = lower
        self.upper = upper
    }

    /// Total length covered by `spans`; overlapping parts count once. Spans that are
    /// empty, reversed or not finite are ignored.
    public static func unionLength(_ spans: [SurfaceSpan]) -> Double {
        let valid = spans.filter { $0.lower.isFinite && $0.upper.isFinite && $0.upper > $0.lower }
        let sorted = valid.sorted { $0.lower < $1.lower }
        guard var current = sorted.first else { return 0 }
        var total = 0.0
        for span in sorted.dropFirst() {
            if span.lower <= current.upper {
                current.upper = Swift.max(current.upper, span.upper)
            } else {
                total += current.upper - current.lower
                current = span
            }
        }
        return total + (current.upper - current.lower)
    }
}

/// An axis-aligned rectangle on a wall face: `x` runs along the face from its start,
/// `y` up from the floor, both in metres.
public struct SurfaceRect: Hashable, Sendable {
    public var minX: Double
    public var maxX: Double
    public var minY: Double
    public var maxY: Double

    public init(minX: Double, maxX: Double, minY: Double, maxY: Double) {
        self.minX = minX
        self.maxX = maxX
        self.minY = minY
        self.maxY = maxY
    }

    public var width: Double { Swift.max(0, maxX - minX) }
    public var height: Double { Swift.max(0, maxY - minY) }
    public var area: Double { width * height }

    /// `true` when every edge is finite and the rectangle has an area.
    public var isUsable: Bool {
        minX.isFinite && maxX.isFinite && minY.isFinite && maxY.isFinite && maxX > minX && maxY > minY
    }

    /// The part inside `0...width` by `0...height`; `nil` when nothing is left (or the
    /// rectangle is not usable).
    public func clipped(toWidth width: Double, height: Double) -> SurfaceRect? {
        guard isUsable, width.isFinite, height.isFinite else { return nil }
        let clipped = SurfaceRect(
            minX: Swift.max(minX, 0),
            maxX: Swift.min(maxX, width),
            minY: Swift.max(minY, 0),
            maxY: Swift.min(maxY, height)
        )
        return clipped.isUsable ? clipped : nil
    }

    /// Area covered by `rects` in square metres; overlapping parts count once, so the
    /// result is never larger than the sum and never negative. Unusable rectangles are
    /// ignored.
    public static func unionArea(_ rects: [SurfaceRect]) -> Double {
        let valid = rects.filter { $0.isUsable }
        guard !valid.isEmpty else { return 0 }
        var edges: [Double] = []
        for rect in valid {
            edges.append(rect.minX)
            edges.append(rect.maxX)
        }
        let sortedEdges = Array(Set(edges)).sorted()
        var total = 0.0
        for (lower, upper) in zip(sortedEdges, sortedEdges.dropFirst()) where upper > lower {
            let middle = (lower + upper) / 2
            let covering = valid.filter { $0.minX <= middle && middle <= $0.maxX }
            let spans = covering.map { SurfaceSpan(lower: $0.minY, upper: $0.maxY) }
            total += (upper - lower) * SurfaceSpan.unionLength(spans)
        }
        return total
    }
}

/// A door, window or opening as it cuts one wall face.
public struct FaceOpening: Identifiable, Hashable, Sendable {
    /// Openings whose bottom edge is at most this far (metres) above the floor reach the
    /// floor: no skirting runs under them.
    public static let floorTolerance: Double = 0.01

    /// The id of the door, window or opening in the plan. One feature can appear on
    /// several faces (both sides of a partition).
    public var id: UUID
    public var kind: FloorPlan.WallFeature.Kind
    /// The cut, already clipped to the face (`0...length` by `0...height`).
    public var rect: SurfaceRect

    public init(id: UUID, kind: FloorPlan.WallFeature.Kind, rect: SurfaceRect) {
        self.id = id
        self.kind = kind
        self.rect = rect
    }

    public var area: Double { rect.area }
    public var reachesFloor: Bool { rect.minY <= Self.floorTolerance }
}

/// One finishable wall face with its size and the openings in it.
public struct WallFaceMeasurement: Identifiable, Hashable, Sendable {
    public var face: WallFaceRef
    /// The room the face looks into; `nil` for a wall that belongs to no room.
    public var roomID: UUID?
    /// The face's line in the plan. `x` of the openings is measured from `start`.
    public var start: PlanPoint
    public var end: PlanPoint
    /// Metres along the face.
    public var length: Double
    public var height: Double
    /// `true` when `height` is the assumed wall height (a room without walls).
    public var isHeightAssumed: Bool
    /// Clipped to the face; they may overlap each other.
    public var openings: [FaceOpening]

    public init(
        face: WallFaceRef,
        roomID: UUID?,
        start: PlanPoint,
        end: PlanPoint,
        length: Double,
        height: Double,
        isHeightAssumed: Bool = false,
        openings: [FaceOpening] = []
    ) {
        self.face = face
        self.roomID = roomID
        self.start = start
        self.end = end
        self.length = length
        self.height = height
        self.isHeightAssumed = isHeightAssumed
        self.openings = openings
    }

    public var id: WallFaceRef { face }

    /// Length times height, openings included.
    public var grossArea: Double { Swift.max(0, length) * Swift.max(0, height) }

    /// The area `policy` takes off for openings: the union of the openings it deducts
    /// (so an overlap is never deducted twice), at most `grossArea`.
    public func openingsArea(policy: OpeningsPolicy) -> Double {
        let deducted = openings.filter { policy.deducts(openingArea: $0.area) }
        return Swift.min(SurfaceRect.unionArea(deducted.map { $0.rect }), grossArea)
    }

    /// `grossArea` minus `openingsArea(policy:)`; never negative.
    public func netArea(policy: OpeningsPolicy) -> Double {
        Swift.max(0, grossArea - openingsArea(policy: policy))
    }

    /// Area of all openings (their union).
    public var allOpeningsArea: Double { openingsArea(policy: .deductAll) }
    /// Area with every opening deducted.
    public var fullyDeductedArea: Double { netArea(policy: .deductAll) }

    /// Metres of the face's foot taken by doors and other openings that reach the
    /// floor (their union): no skirting there.
    public var floorLevelOpeningsWidth: Double {
        let spans = openings.filter { $0.reachesFloor }.map { SurfaceSpan(lower: $0.rect.minX, upper: $0.rect.maxX) }
        return Swift.min(SurfaceSpan.unionLength(spans), Swift.max(0, length))
    }
}

/// The measured surfaces of one room (or of the walls that belong to no room).
public struct RoomSurfaceMeasurement: Identifiable, Equatable, Sendable {
    /// `nil` for the group of wall faces that belong to no room.
    public var roomID: UUID?
    /// The room's name, never blank ("Room 2" for an unnamed room, "Other walls" for
    /// the group without a room).
    public var name: String
    /// Square metres; 0 for the group without a room.
    public var floorArea: Double
    /// Length of the room's outline in metres; for the group without a room the sum of
    /// its face lengths.
    public var perimeter: Double
    /// In plan order of the walls (or of the outline's edges).
    public var faces: [WallFaceMeasurement]
    /// `true` when the room has no walls: its faces are the outline's edges with the
    /// assumed height. Must be shown wherever the room's wall quantities are shown.
    public var usesAssumedHeight: Bool

    public init(
        roomID: UUID?,
        name: String,
        floorArea: Double,
        perimeter: Double,
        faces: [WallFaceMeasurement],
        usesAssumedHeight: Bool = false
    ) {
        self.roomID = roomID
        self.name = name
        self.floorArea = floorArea
        self.perimeter = perimeter
        self.faces = faces
        self.usesAssumedHeight = usesAssumedHeight
    }

    public var id: String { roomID?.uuidString ?? "no-room" }

    /// The ceiling is taken as flat: the same area as the floor.
    public var ceilingArea: Double { floorArea }

    /// The highest wall face in metres; `nil` without faces.
    public var ceilingHeight: Double? { faces.map { $0.height }.max() }

    /// Sum of the faces' gross areas.
    public var wallGrossArea: Double { faces.reduce(0) { $0 + $1.grossArea } }

    /// Sum of the faces' net areas under `policy`.
    public func wallNetArea(policy: OpeningsPolicy) -> Double {
        faces.reduce(0) { $0 + $1.netArea(policy: policy) }
    }

    /// Metres of skirting before waste: the perimeter minus doors and other openings
    /// that reach the floor; never negative.
    public var skirtingRun: Double {
        let openings = faces.reduce(0) { $0 + $1.floorLevelOpeningsWidth }
        return Swift.max(0, perimeter - openings)
    }
}

/// Everything `SurfaceAreaEngine` measured in a plan.
public struct PlanSurfaceReport: Equatable, Sendable {
    /// One entry per room in plan order, then (only when it has faces) the group of
    /// walls without a room.
    public var rooms: [RoomSurfaceMeasurement]

    public init(rooms: [RoomSurfaceMeasurement] = []) {
        self.rooms = rooms
    }

    public static let empty = PlanSurfaceReport()

    public func room(id: UUID) -> RoomSurfaceMeasurement? {
        rooms.first { $0.roomID == id }
    }

    /// The measurement of `face`, in whichever room it is.
    public func face(_ face: WallFaceRef) -> WallFaceMeasurement? {
        for room in rooms {
            if let match = room.faces.first(where: { $0.face == face }) { return match }
        }
        return nil
    }
}

/// Settings of a measurement.
public struct SurfaceMeasureOptions: Equatable, Sendable {
    /// Wall height in metres for rooms without walls (`FinishesDocument.assumedWallHeight`).
    public var assumedWallHeight: Double

    public init(assumedWallHeight: Double = FinishesDocument.defaultAssumedWallHeight) {
        self.assumedWallHeight = assumedWallHeight
    }
}

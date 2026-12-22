import Foundation

/// A usable room (at least three finite corners, some area), prepared once per run.
struct ValidatorRoom {
    let room: FloorPlan.Room
    let bounds: PlanBounds
    /// Model-facing name, e.g. `room r1 "Living room"`.
    let label: String
    /// User-facing name: the sanitised room name.
    let userName: String

    var id: UUID { room.id }
    var polygon: [PlanPoint] { room.polygon }
}

/// A placement whose geometry can be checked (finite position and rotation, positive size).
struct ValidatorPlacement {
    let entry: LayoutValidationPlacement
    let footprint: [PlanPoint]
    /// `footprint` moved inwards by the tolerance on every side.
    let insetFootprint: [PlanPoint]
    /// `placement.roomID` when that room exists, else the first room containing the centre.
    let room: ValidatorRoom?
    /// The sanitised item name.
    let userName: String

    var id: UUID { entry.id }
    var item: FurnitureItem { entry.item }
    var modelLabel: String { entry.modelLabel }
    var position: PlanPoint { entry.placement.position }
    var rotationDegrees: Double { entry.placement.rotationDegrees }
    var blocksWalking: Bool { LayoutValidationRules.blocksWalking(entry.item) }
}

/// A fixed object of the scan (sink, stove, …) with a usable footprint.
struct ValidatorFixedObject {
    let object: FloorPlan.ExistingObject
    let footprint: [PlanPoint]
    let label: String
    let userName: String

    var id: UUID { object.id }
}

/// A wall that is not part of any room outline: an obstacle.
struct ValidatorWall {
    let wall: FloorPlan.Wall
    /// A thin rectangle around the wall's reference line.
    let band: [PlanPoint]
    let label: String

    var id: UUID { wall.id }
}

/// A door or a passable opening (sill at most `LayoutValidatorContext.passableSillHeight`).
struct ValidatorEntrance {
    enum Kind {
        case door
        case opening
    }

    let kind: Kind
    let id: UUID
    let start: PlanPoint
    let end: PlanPoint
    /// The door, for its leaf; `nil` for openings.
    let door: FloorPlan.Door?
    let label: String

    var width: Double { PlanGeometry.distance(start, end) }
    var midpoint: PlanPoint { PlanGeometry.point(atFraction: 0.5, from: start, to: end) }
    var hasKnownSwing: Bool { door?.swing != nil }
    /// Wider than any normal doorway: an open-plan boundary that need not stay free over
    /// its whole width.
    var isWide: Bool { width > LayoutValidatorContext.wideEntranceWidth }
}

struct ValidatorWindow {
    let window: FloorPlan.Window
    let label: String

    var id: UUID { window.id }
}

/// Everything one validation run needs, prepared once from `LayoutValidationInput`:
/// normalised settings, usable rooms, checkable placements, obstacles and wall features
/// with their labels. Unusable elements (non-finite, degenerate) are left out here, so
/// the checks never see them.
struct LayoutValidatorContext {
    /// A stretch of wall is part of a room outline when a parallel outline edge is this
    /// close (metres). Scanned outlines and walls disagree by a few centimetres: corners
    /// are joined across gaps, and outlines can come from the floor instead of the walls.
    static let boundaryWallTolerance: Double = 0.1
    /// Share of a wall's length that must run along room outlines for it to be a boundary.
    static let boundaryWallShare: Double = 0.8
    /// Points along a wall at which `isBoundaryWall` looks for an outline.
    static let boundaryWallSampleCount = 20
    /// A door, window or opening belongs to a room when both its ends are this close to
    /// the room outline (scanned features sit inside the wall, not exactly on the outline).
    static let featureOutlineTolerance: Double = 0.15
    /// Openings with a sill at most this high are passages (doorways).
    static let passableSillHeight: Double = 0.1
    /// Doors and openings wider than this (metres) are open-plan boundaries.
    static let wideEntranceWidth: Double = 1.2
    /// Doors, windows, openings and walls shorter than this are ignored.
    static let minimumSpanLength: Double = 0.05
    /// Half thickness of a wall's band when the tolerance is 0, so the band keeps an area.
    static let minimumWallBandHalfThickness: Double = 0.005
    /// How far from a span's midpoint the inward-normal probe looks.
    static let normalProbeDistance: Double = 0.05
    static let maxLabelLength = 120

    let settings: LayoutValidatorSettings
    let rooms: [ValidatorRoom]
    let placements: [ValidatorPlacement]
    let fixedObjects: [ValidatorFixedObject]
    let interiorWalls: [ValidatorWall]
    let entrances: [ValidatorEntrance]
    let windows: [ValidatorWindow]

    init(input: LayoutValidationInput) {
        let settings = input.settings.normalized()
        let labels = input.featureLabels
        let rooms = LayoutValidatorContext.makeRooms(input.plan, labels: labels)
        self.settings = settings
        self.rooms = rooms
        self.placements = LayoutValidatorContext.makePlacements(input.placements, rooms: rooms, settings: settings)
        self.fixedObjects = LayoutValidatorContext.makeFixedObjects(input.plan, labels: labels)
        self.interiorWalls = LayoutValidatorContext.makeInteriorWalls(input.plan, rooms: rooms, settings: settings)
        self.entrances = LayoutValidatorContext.makeEntrances(input.plan, labels: labels)
        self.windows = LayoutValidatorContext.makeWindows(input.plan, labels: labels)
    }

    var agentRadius: Double { settings.agentRadiusMeters }
    var tolerance: Double { settings.toleranceMeters }

    // MARK: Queries

    /// The rooms whose outline the span `start`–`end` runs along.
    func roomsAlongSpan(from start: PlanPoint, to end: PlanPoint) -> [ValidatorRoom] {
        rooms.filter { room in
            let startDistance = ValidatorGeometry.distance(from: start, toBoundaryOf: room.polygon)
            let endDistance = ValidatorGeometry.distance(from: end, toBoundaryOf: room.polygon)
            return startDistance <= Self.featureOutlineTolerance && endDistance <= Self.featureOutlineTolerance
        }
    }

    /// The unit normal of the span pointing into `room`: towards the room's centroid,
    /// flipped when a probe just off the span's midpoint shows the other side is the
    /// room (a concave room whose centroid lies behind the span). `nil` for a
    /// degenerate span.
    func inwardNormal(ofSpanFrom start: PlanPoint, to end: PlanPoint, into room: ValidatorRoom) -> PlanPoint? {
        guard let direction = PlanGeometry.direction(from: start, to: end) else { return nil }
        let fallback = PlanGeometry.normal(of: direction, side: .left)
        let centroid = PlanGeometry.centroid(of: room.polygon)
        let towardCentroid = centroid.flatMap {
            ValidatorGeometry.inwardNormal(ofSegmentFrom: start, to: end, toward: $0)
        }
        let candidate = towardCentroid ?? fallback
        let flipped = candidate * -1
        let midpoint = PlanGeometry.point(atFraction: 0.5, from: start, to: end)
        let probe = midpoint + candidate * Self.normalProbeDistance
        if PlanGeometry.contains(probe, in: room.polygon) { return candidate }
        let flippedProbe = midpoint + flipped * Self.normalProbeDistance
        if PlanGeometry.contains(flippedProbe, in: room.polygon) { return flipped }
        return candidate
    }

    // MARK: Building

    static func makeRooms(_ plan: FloorPlan, labels: [UUID: String]) -> [ValidatorRoom] {
        var result: [ValidatorRoom] = []
        for room in plan.rooms {
            guard ValidatorGeometry.isUsable(room.polygon),
                  let bounds = ValidatorGeometry.bounds(of: room.polygon)
            else { continue }
            let name = roomName(room.name)
            let fallback = "room \"\(name)\""
            let label = featureLabel(labels[room.id], fallback: fallback)
            result.append(ValidatorRoom(room: room, bounds: bounds, label: label, userName: name))
        }
        return result
    }

    static func makePlacements(
        _ entries: [LayoutValidationPlacement],
        rooms: [ValidatorRoom],
        settings: LayoutValidatorSettings
    ) -> [ValidatorPlacement] {
        var result: [ValidatorPlacement] = []
        for entry in entries where isCheckable(entry) {
            let footprint = entry.footprint
            guard footprint.count == 4, footprint.allSatisfy({ ValidatorGeometry.isFinite($0) }) else { continue }
            let inset = ValidatorGeometry.insetRectangle(footprint, by: settings.toleranceMeters)
            guard inset.count == 4 else { continue }
            let room = resolvedRoom(for: entry.placement, rooms: rooms)
            let name = LayoutValidationRules.sanitizedName(entry.item.name)
            result.append(
                ValidatorPlacement(entry: entry, footprint: footprint, insetFootprint: inset, room: room, userName: name)
            )
        }
        return result
    }

    static func makeFixedObjects(_ plan: FloorPlan, labels: [UUID: String]) -> [ValidatorFixedObject] {
        var result: [ValidatorFixedObject] = []
        for (index, object) in LayoutValidationRules.fixedObjects(in: plan).enumerated() {
            let footprint = object.footprint
            guard ValidatorGeometry.isUsable(footprint) else { continue }
            let category = LayoutValidationRules.sanitizedName(object.category)
            let number = index + 1
            let fallback = "fixed object \(number) (\(category))"
            let display = PlanObjectCategory.displayName(for: object.category).lowercased()
            let userName = LayoutValidationRules.sanitizedName(display)
            let label = featureLabel(labels[object.id], fallback: fallback)
            result.append(ValidatorFixedObject(object: object, footprint: footprint, label: label, userName: userName))
        }
        return result
    }

    static func makeInteriorWalls(
        _ plan: FloorPlan,
        rooms: [ValidatorRoom],
        settings: LayoutValidatorSettings
    ) -> [ValidatorWall] {
        let halfThickness = Swift.max(settings.toleranceMeters, minimumWallBandHalfThickness)
        var result: [ValidatorWall] = []
        for wall in plan.walls where isUsableSpan(from: wall.start, to: wall.end) {
            guard !isBoundaryWall(wall, rooms: rooms) else { continue }
            let band = ValidatorGeometry.band(from: wall.start, to: wall.end, halfThickness: halfThickness)
            guard ValidatorGeometry.isUsable(band) else { continue }
            let from = ValidatorMessages.point(wall.start)
            let to = ValidatorMessages.point(wall.end)
            let label = "wall from \(from) to \(to)"
            result.append(ValidatorWall(wall: wall, band: band, label: label))
        }
        return result
    }

    static func makeEntrances(_ plan: FloorPlan, labels: [UUID: String]) -> [ValidatorEntrance] {
        var result: [ValidatorEntrance] = []
        for (index, door) in plan.doors.enumerated() where isUsableSpan(from: door.start, to: door.end) {
            let label = featureLabel(labels[door.id], fallback: "door \(index + 1)")
            result.append(
                ValidatorEntrance(kind: .door, id: door.id, start: door.start, end: door.end, door: door, label: label)
            )
        }
        for (index, opening) in plan.openings.enumerated() where isUsableSpan(from: opening.start, to: opening.end) {
            guard opening.sillHeight.isFinite, opening.sillHeight <= passableSillHeight else { continue }
            let label = featureLabel(labels[opening.id], fallback: "opening \(index + 1)")
            result.append(
                ValidatorEntrance(
                    kind: .opening, id: opening.id, start: opening.start, end: opening.end, door: nil, label: label
                )
            )
        }
        return result
    }

    static func makeWindows(_ plan: FloorPlan, labels: [UUID: String]) -> [ValidatorWindow] {
        var result: [ValidatorWindow] = []
        for (index, window) in plan.windows.enumerated() where isUsableSpan(from: window.start, to: window.end) {
            let label = featureLabel(labels[window.id], fallback: "window \(index + 1)")
            result.append(ValidatorWindow(window: window, label: label))
        }
        return result
    }

    // MARK: Helpers

    /// Finite position and rotation, finite positive width and depth.
    static func isCheckable(_ entry: LayoutValidationPlacement) -> Bool {
        let placement = entry.placement
        let width = entry.item.widthMeters
        let depth = entry.item.depthMeters
        let values: [Double] = [placement.position.x, placement.position.z, placement.rotationDegrees, width, depth]
        return values.allSatisfy { $0.isFinite } && width > 0 && depth > 0
    }

    static func resolvedRoom(for placement: FurniturePlacement, rooms: [ValidatorRoom]) -> ValidatorRoom? {
        if let id = placement.roomID, let room = rooms.first(where: { $0.id == id }) {
            return room
        }
        let center = placement.position
        guard ValidatorGeometry.isFinite(center) else { return nil }
        return rooms.first { PlanGeometry.contains(center, in: $0.polygon) }
    }

    static func isUsableSpan(from start: PlanPoint, to end: PlanPoint) -> Bool {
        guard ValidatorGeometry.isFinite(start), ValidatorGeometry.isFinite(end) else { return false }
        let length = PlanGeometry.distance(start, end)
        return length.isFinite && length >= minimumSpanLength
    }

    /// `true` when most of the wall (`boundaryWallShare`) runs along parallel room outline
    /// edges, so the wall is covered by the room-bounds check. An end that overshoots a
    /// corner does not matter. Looking at every room (not only one) keeps a wall that runs
    /// along two neighbouring rooms out of the obstacles.
    static func isBoundaryWall(_ wall: FloorPlan.Wall, rooms: [ValidatorRoom]) -> Bool {
        guard let direction = PlanGeometry.direction(from: wall.start, to: wall.end) else { return false }
        let edges = rooms.flatMap { parallelEdges(of: $0.polygon, to: direction) }
        guard !edges.isEmpty else { return false }
        var alongOutline = 0
        for index in 0..<boundaryWallSampleCount {
            let fraction: Double = (Double(index) + 0.5) / Double(boundaryWallSampleCount)
            let point = PlanGeometry.point(atFraction: fraction, from: wall.start, to: wall.end)
            let isAlong = edges.contains { edge in
                ValidatorGeometry.distance(from: point, toSegmentFrom: edge.start, to: edge.end) <= boundaryWallTolerance
            }
            if isAlong { alongOutline += 1 }
        }
        let share: Double = Double(alongOutline) / Double(boundaryWallSampleCount)
        return share >= boundaryWallShare
    }

    /// The outline's edges roughly parallel to the unit vector `direction`.
    private static func parallelEdges(
        of polygon: [PlanPoint],
        to direction: PlanPoint
    ) -> [(start: PlanPoint, end: PlanPoint)] {
        polygon.indices.compactMap { index in
            let start = polygon[index]
            let end = polygon[(index + 1) % polygon.count]
            guard let edge = PlanGeometry.direction(from: start, to: end),
                  abs(PlanGeometry.dot(edge, direction)) > FloorPlanMapper.parallelDotThreshold
            else { return nil }
            return (start: start, end: end)
        }
    }

    static func roomName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Room" : LayoutValidationRules.sanitizedName(raw)
    }

    /// `provided` as a single line (control characters and line breaks become spaces,
    /// at most `maxLabelLength` characters), or `fallback` when it is missing or empty.
    static func featureLabel(_ provided: String?, fallback: String) -> String {
        guard let provided else { return fallback }
        let space: Unicode.Scalar = " "
        var scalars = String.UnicodeScalarView()
        for scalar in provided.unicodeScalars {
            let isBreak = CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar)
            scalars.append(isBreak ? space : scalar)
        }
        let collapsed = String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let capped = String(collapsed.prefix(maxLabelLength))
        return capped.isEmpty ? fallback : capped
    }
}

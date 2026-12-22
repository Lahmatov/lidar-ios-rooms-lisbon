import Foundation

// Dimension labels, room labels and the VoiceOver description of a plan.

extension PlanLayout {
    /// Shown for a room whose name is empty.
    public static let unnamedRoomName = "Room"
    /// How far (metres) to each side of a wall `make` looks to find which side is inside
    /// its room.
    static let sideProbeDistance = 0.05
    /// Angles this close (radians) to straight down count as straight down, so labels of
    /// vertical walls get the same angle in both directions.
    static let angleEpsilon = 1e-9
    /// Where to try horizontal scanlines (fractions of the room's depth) when its centroid
    /// lies outside it.
    static let scanlineFractions: [Double] = [0.5, 0.25, 0.75, 0.125, 0.375, 0.625, 0.875]

    /// `radians` turned by half a turn when needed so text drawn at that angle is never
    /// upside down. Result in −π/2…π/2; straight up or down gives −π/2 (reads bottom to top).
    static func uprightAngle(_ radians: Double) -> Double {
        let halfTurn = Double.pi
        let quarterTurn = halfTurn / 2
        let wrapped = radians.remainder(dividingBy: 2 * halfTurn)
        let upright: Double
        if wrapped >= quarterTurn - angleEpsilon {
            upright = wrapped - halfTurn
        } else if wrapped < -quarterTurn - angleEpsilon {
            upright = wrapped + halfTurn
        } else {
            upright = wrapped
        }
        return Swift.min(Swift.max(upright, -quarterTurn), quarterTurn)
    }

    static func displayName(of room: FloorPlan.Room) -> String {
        let trimmed = room.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? unnamedRoomName : trimmed
    }

    // MARK: Room label anchor

    /// The centroid when it lies inside `polygon`, otherwise a point inside it (the middle
    /// of the widest stretch of a horizontal line through the room); `nil` for an empty outline.
    static func labelAnchor(of polygon: [PlanPoint]) -> PlanPoint? {
        guard let centroid = PlanGeometry.centroid(of: polygon) else { return nil }
        if PlanGeometry.contains(centroid, in: polygon) { return centroid }
        return interiorPoint(of: polygon, preferredZ: centroid.z) ?? centroid
    }

    static func interiorPoint(of polygon: [PlanPoint], preferredZ: Double) -> PlanPoint? {
        guard let bounds = PlanBounds(points: polygon) else { return nil }
        let candidates = [preferredZ] + scanlineFractions.map { bounds.minZ + bounds.depth * $0 }
        for z in candidates {
            if let point = scanlineMidpoint(of: polygon, atZ: z), PlanGeometry.contains(point, in: polygon) {
                return point
            }
        }
        return nil
    }

    /// The middle of the widest inside stretch of the horizontal line at `z`.
    static func scanlineMidpoint(of polygon: [PlanPoint], atZ z: Double) -> PlanPoint? {
        let edges = zip(polygon, polygon.dropFirst() + polygon.prefix(1))
        let crossings = edges.compactMap { edge -> Double? in
            let (a, b) = edge
            guard (a.z > z) != (b.z > z) else { return nil }
            return a.x + (z - a.z) * (b.x - a.x) / (b.z - a.z)
        }.sorted()
        let stretches = stride(from: 0, to: crossings.count - 1, by: 2).map { (crossings[$0], crossings[$0 + 1]) }
        guard let widest = stretches.max(by: { ($0.1 - $0.0) < ($1.1 - $1.0) }) else { return nil }
        return PlanPoint(x: (widest.0 + widest.1) / 2, z: z)
    }
}

// MARK: - Labels

extension PlanLayout.Context {
    func roomLabel(_ room: FloorPlan.Room) -> PlanLayout.RoomLabel? {
        guard let bounds = PlanBounds(points: room.polygon),
              transform.length(bounds.width) >= PlanLayout.minimumRoomLabelExtent,
              transform.length(bounds.depth) >= PlanLayout.minimumRoomLabelExtent,
              let anchor = PlanLayout.labelAnchor(of: room.polygon)
        else { return nil }
        return PlanLayout.RoomLabel(
            name: PlanLayout.displayName(of: room),
            areaText: PlanAreaFormat.string(squareMeters: room.area, locale: locale),
            anchor: transform.viewPoint(anchor)
        )
    }

    /// Wall labels, then door labels, then window labels.
    func dimensionLabels() -> [PlanLayout.DimensionLabel] {
        let wallLabels = plan.walls.compactMap { wall -> PlanLayout.DimensionLabel? in
            guard let outward = outwardNormal(of: wall) else { return nil }
            return dimensionLabel(
                kind: .wall, id: wall.id, span: wall, side: outward,
                thickness: PlanLayout.usableThickness(wall.thickness)
            )
        }
        let doorLabels = plan.doors.compactMap {
            featureLabel(kind: .door, span: $0, wallID: $0.wallID, id: $0.id)
        }
        let windowLabels = plan.windows.compactMap {
            featureLabel(kind: .window, span: $0, wallID: $0.wallID, id: $0.id)
        }
        return wallLabels + doorLabels + windowLabels
    }

    /// Unit vector pointing away from the wall's room: towards the side of the wall that is
    /// outside the room's outline, or away from the room's centroid when that is unclear.
    /// Walls without a (known) room use their left side. `nil` for an unusable wall.
    func outwardNormal(of wall: FloorPlan.Wall) -> PlanPoint? {
        guard PlanLayout.isUsable(wall.start), PlanLayout.isUsable(wall.end),
              let direction = PlanGeometry.direction(from: wall.start, to: wall.end)
        else { return nil }
        let left = PlanGeometry.normal(of: direction, side: .left)
        guard let roomID = wall.roomID, let polygon = plan.room(id: roomID)?.polygon, polygon.count >= 3 else {
            return left
        }
        let probe = left * PlanLayout.sideProbeDistance
        let leftInside = PlanGeometry.contains(wall.midpoint + probe, in: polygon)
        let rightInside = PlanGeometry.contains(wall.midpoint - probe, in: polygon)
        if leftInside != rightInside { return leftInside ? left * -1 : left }
        guard let centroid = PlanGeometry.centroid(of: polygon) else { return left }
        return PlanGeometry.dot(centroid - wall.midpoint, left) > 0 ? left * -1 : left
    }

    /// Door and window labels go on the other side of the wall from the wall's own label.
    /// Without a wall they use the right side (walls default to the left).
    func featureLabel(
        kind: PlanLayout.DimensionLabel.Kind,
        span: some PlanSpan,
        wallID: UUID?,
        id: UUID
    ) -> PlanLayout.DimensionLabel? {
        let wallSide = wallID.flatMap(plan.wall(id:)).flatMap(outwardNormal(of:))
        let ownSide = PlanGeometry.direction(from: span.start, to: span.end).map {
            PlanGeometry.normal(of: $0, side: .right)
        }
        guard let side = wallSide.map({ $0 * -1 }) ?? ownSide else { return nil }
        return dimensionLabel(kind: kind, id: id, span: span, side: side, thickness: wallThickness(for: wallID))
    }

    /// A label at the middle of `span`, pushed to `side` (unit vector) by half the wall
    /// `thickness` plus the label gap. `nil` when the span is too short on screen.
    func dimensionLabel(
        kind: PlanLayout.DimensionLabel.Kind,
        id: UUID,
        span: some PlanSpan,
        side: PlanPoint,
        thickness: Double
    ) -> PlanLayout.DimensionLabel? {
        guard PlanLayout.isUsable(span.start), PlanLayout.isUsable(span.end),
              let direction = PlanGeometry.direction(from: span.start, to: span.end)
        else { return nil }
        let screenLength = transform.length(span.length)
        guard screenLength >= minimumLabelLength else { return nil }
        let offset = thickness / 2 + labelGap / transform.scale
        return PlanLayout.DimensionLabel(
            kind: kind,
            elementID: id,
            text: unit.format(meters: span.length, locale: locale),
            anchor: transform.viewPoint(span.midpoint + side * offset),
            angle: PlanLayout.uprightAngle(atan2(direction.z, direction.x)),
            elementLength: screenLength
        )
    }
}

// MARK: - Accessibility

extension PlanLayout {
    /// The VoiceOver summary and per-element lines for a plan.
    struct AccessibilityText {
        let summary: String
        let items: [String]

        init(plan: FloorPlan, unit: LengthUnit, locale: Locale, showsObjects: Bool) {
            guard !plan.isEmpty else {
                summary = "Empty floor plan."
                items = []
                return
            }
            let describer = Describer(plan: plan, unit: unit, locale: locale, showsObjects: showsObjects)
            summary = describer.summary()
            items = describer.items()
        }
    }

    private struct Describer {
        let plan: FloorPlan
        let unit: LengthUnit
        let locale: Locale
        let showsObjects: Bool

        func length(_ metres: Double) -> String {
            unit.format(meters: metres, locale: locale)
        }

        func area(of room: FloorPlan.Room) -> String {
            PlanAreaFormat.string(squareMeters: room.area, locale: locale)
        }

        func count(_ number: Int, _ singular: String, _ plural: String) -> String {
            "\(number) \(number == 1 ? singular : plural)"
        }

        func summary() -> String {
            let rooms = plan.rooms.map { "\(PlanLayout.displayName(of: $0)) \(area(of: $0))" }
            let roomPart = rooms.isEmpty
                ? "Floor plan without rooms."
                : "Floor plan with \(count(rooms.count, "room", "rooms")): \(rooms.joined(separator: ", "))."
            let openings = plan.openings.isEmpty ? [] : [count(plan.openings.count, "opening", "openings")]
            let objects = showsObjects ? [count(plan.objects.count, "object", "objects")] : []
            let counts = [count(plan.doors.count, "door", "doors"), count(plan.windows.count, "window", "windows")]
                + openings + objects
            return "\(roomPart) \(counts.joined(separator: ", "))."
        }

        func items() -> [String] {
            let rooms = plan.rooms.map { "\(PlanLayout.displayName(of: $0)), \(area(of: $0))" }
            let walls = plan.walls.filter { $0.length.isFinite }.map(wallItem)
            let doors = plan.doors.filter { $0.width.isFinite }.map { "Door, \(length($0.width)) wide" }
            let windows = plan.windows.filter { $0.width.isFinite }.map {
                "Window, \(length($0.width)) wide, \(length($0.height)) high"
            }
            let openings = plan.openings.filter { $0.width.isFinite }.map { "Opening, \(length($0.width)) wide" }
            let objects = showsObjects ? plan.objects.map(objectItem) : []
            return rooms + walls + doors + windows + openings + objects
        }

        func wallItem(_ wall: FloorPlan.Wall) -> String {
            guard let roomID = wall.roomID, let room = plan.room(id: roomID) else {
                return "Wall, \(length(wall.length))"
            }
            return "\(PlanLayout.displayName(of: room)) wall, \(length(wall.length))"
        }

        func objectItem(_ object: FloorPlan.ExistingObject) -> String {
            let name = PlanObjectCategory.displayName(for: object.category)
            return "\(name), \(length(object.width)) by \(length(object.depth))"
        }
    }
}

import Foundation

/// Builds what the plan editor shows about a committed state: the VoiceOver elements, the
/// wall lengths and the property panel. Pure; `PlanEditorViewModel` calls it after every
/// commit and when the selection or the length unit changes.
enum PlanEditRows {
    /// A distance shorter than this (metres) gets no dimension: it would read "0.0 cm".
    static let minimumDimensionMeters: Double = 0.0005

    /// How lengths are written.
    struct Style: Equatable, Sendable {
        var unit: LengthUnit
        var locale: Locale

        /// e.g. "342.0 cm".
        func length(_ meters: Double) -> String {
            unit.format(meters: meters, locale: locale)
        }
    }

    // MARK: Lookups

    static func findFeature(_ ref: PlanFeatureRef, in plan: FloorPlan) -> FloorPlan.WallFeature? {
        plan.wallFeatures.first { $0.id == ref.id && $0.kind == ref.kind }
    }

    /// The feature with the wall it is in; `nil` when one of them is missing.
    static func placedFeature(
        _ ref: PlanFeatureRef,
        in plan: FloorPlan
    ) -> (feature: FloorPlan.WallFeature, wall: FloorPlan.Wall)? {
        guard let feature = findFeature(ref, in: plan),
              let wallID = feature.wallID,
              let wall = plan.wall(id: wallID)
        else { return nil }
        return (feature, wall)
    }

    static func contains(_ selection: PlanEditSelection, in plan: FloorPlan) -> Bool {
        switch selection {
        case .wall(let wallID), .corner(let wallID, _): plan.wall(id: wallID) != nil
        case .feature(let ref): findFeature(ref, in: plan) != nil
        }
    }

    // MARK: Names

    /// "Wall 2 of Living room", "Corner of Wall 2 of Living room" or
    /// "Door in Wall 2 of Living room".
    static func title(of selection: PlanEditSelection, in plan: FloorPlan) -> String {
        switch selection {
        case .wall(let wallID):
            return PlanElementNaming.wallName(wallID, in: plan)
        case .corner(let wallID, _):
            return "Corner of \(PlanElementNaming.wallName(wallID, in: plan))"
        case .feature(let ref):
            let name = PlanElementNaming.featureName(ref.kind).capitalized
            guard let placed = placedFeature(ref, in: plan) else { return name }
            return "\(name) in \(PlanElementNaming.wallName(placed.wall.id, in: plan))"
        }
    }

    // MARK: Elements and dimensions

    /// The name of every wall, as `PlanElementNaming.wallName` gives it, from one pass over
    /// the plan. `wallName` counts the walls of the room on every call; asking it for each
    /// wall of a large plan would freeze the screen when the room opens.
    static func wallNames(in plan: FloorPlan) -> [UUID: String] {
        var roomNames: [UUID: String] = [:]
        for (index, room) in plan.rooms.enumerated() where roomNames[room.id] == nil {
            let trimmed = room.name.trimmingCharacters(in: .whitespacesAndNewlines)
            roomNames[room.id] = trimmed.isEmpty ? "Room \(index + 1)" : trimmed
        }
        // Walls are numbered per room; the walls without a room are one more group.
        var counts: [UUID?: Int] = [:]
        var names: [UUID: String] = [:]
        names.reserveCapacity(plan.walls.count)
        for wall in plan.walls {
            let number = (counts[wall.roomID] ?? 0) + 1
            counts[wall.roomID] = number
            guard names[wall.id] == nil else { continue }
            if let roomID = wall.roomID, let roomName = roomNames[roomID] {
                names[wall.id] = "Wall \(number) of \(roomName)"
            } else {
                names[wall.id] = "Shared wall \(number)"
            }
        }
        return names
    }

    private static func lockedWallIDs(in state: PlanEditState) -> Set<UUID> {
        Set(state.locks.map(\.wallID))
    }

    static func elements(of state: PlanEditState, style: Style) -> [PlanEditElement] {
        let plan = state.plan
        let names = wallNames(in: plan)
        let locked = lockedWallIDs(in: state)
        let walls = plan.walls.map { wall in
            let isLocked = locked.contains(wall.id)
            let name = names[wall.id] ?? "Wall"
            let lockText = isLocked ? ", length locked" : ""
            return PlanEditElement(
                selection: .wall(wall.id),
                start: wall.start,
                end: wall.end,
                accessibilityLabel: "\(name), \(style.length(wall.length))\(lockText)",
                isLocked: isLocked
            )
        }
        let features = plan.wallFeatures.map { feature in
            let kindName = PlanElementNaming.featureName(feature.kind).capitalized
            // The same words as `title(of:in:)`.
            let name = feature.wallID.flatMap { names[$0] }.map { "\(kindName) in \($0)" } ?? kindName
            return PlanEditElement(
                selection: .feature(PlanFeatureRef(kind: feature.kind, id: feature.id)),
                start: feature.start,
                end: feature.end,
                accessibilityLabel: "\(name), \(style.length(feature.length)) wide"
            )
        }
        return walls + features
    }

    static func dimensions(of state: PlanEditState, style: Style) -> [PlanEditDimension] {
        let locked = lockedWallIDs(in: state)
        return state.plan.walls.map { dimension(of: $0, isLocked: locked.contains($0.id), style: style) }
    }

    /// The lengths of the listed walls only (the live preview).
    static func dimensions(
        ofWalls wallIDs: Set<UUID>,
        in state: PlanEditState,
        style: Style
    ) -> [PlanEditDimension] {
        state.plan.walls
            .filter { wallIDs.contains($0.id) }
            .map { dimension(of: $0, isLocked: state.isLocked(wallID: $0.id), style: style) }
    }

    /// The free wall on both sides of a feature: from the wall's start to the feature and
    /// from the feature to the wall's end.
    static func dimensions(
        around feature: FloorPlan.WallFeature,
        on wall: FloorPlan.Wall,
        style: Style
    ) -> [PlanEditDimension] {
        let extent = PlanEditGeometry.extent(of: feature, on: wall)
        let near = PlanEditGeometry.point(atOffset: extent.lower, along: wall)
        let far = PlanEditGeometry.point(atOffset: extent.upper, along: wall)
        return [
            dimension(from: wall.start, to: near, style: style),
            dimension(from: far, to: wall.end, style: style),
        ].compactMap { $0 }
    }

    /// `nil` for a distance too short to show.
    static func dimension(from start: PlanPoint, to end: PlanPoint, style: Style) -> PlanEditDimension? {
        let length = PlanGeometry.distance(start, end)
        guard length >= minimumDimensionMeters else { return nil }
        return PlanEditDimension(start: start, end: end, text: style.length(length))
    }

    private static func dimension(
        of wall: FloorPlan.Wall,
        isLocked: Bool,
        style: Style
    ) -> PlanEditDimension {
        PlanEditDimension(start: wall.start, end: wall.end, text: style.length(wall.length), isLocked: isLocked)
    }

    // MARK: Property panel

    /// `nil` when the selected element is not in the plan.
    static func properties(
        of selection: PlanEditSelection,
        in state: PlanEditState,
        movingEnd: PlanWallEnd,
        style: Style
    ) -> PlanEditProperties? {
        let plan = state.plan
        guard contains(selection, in: plan) else { return nil }
        let heading = title(of: selection, in: plan)
        switch selection {
        case .wall(let wallID):
            guard let wall = plan.wall(id: wallID) else { return nil }
            let isLocked = state.isLocked(wallID: wallID)
            return PlanEditProperties(
                title: heading,
                rows: wallRows(wall, isLocked: isLocked, style: style),
                canLock: true,
                isLocked: isLocked,
                movingEnd: movingEnd,
                canAddFeatures: true
            )
        case .corner:
            // A corner is moved, not measured, and it goes with its walls.
            return PlanEditProperties(title: heading, canDelete: false)
        case .feature(let ref):
            guard let feature = findFeature(ref, in: plan) else { return nil }
            return PlanEditProperties(
                title: heading,
                rows: featureRows(feature, in: plan, style: style),
                canFlipSwing: ref.kind == .door
            )
        }
    }

    private static func wallRows(_ wall: FloorPlan.Wall, isLocked: Bool, style: Style) -> [PlanEditPropertyRow] {
        [
            row(.wallLength, meters: wall.length, isLocked: isLocked, style: style),
            row(.wallHeight, meters: wall.height, style: style),
            row(.wallThickness, meters: wall.thickness, style: style),
        ]
    }

    private static func featureRows(
        _ feature: FloorPlan.WallFeature,
        in plan: FloorPlan,
        style: Style
    ) -> [PlanEditPropertyRow] {
        var rows = [
            row(.featureWidth, meters: feature.length, style: style),
            row(.featureHeight, meters: feature.height, style: style),
        ]
        // The bottom of a door is the floor.
        if feature.kind != .door {
            rows.append(row(.featureSillHeight, meters: feature.sillHeight, style: style))
        }
        if let wallID = feature.wallID, let wall = plan.wall(id: wallID) {
            let extent = PlanEditGeometry.extent(of: feature, on: wall)
            rows.append(row(.featureOffset, meters: extent.lower, style: style))
        }
        return rows
    }

    private static func row(
        _ field: PlanEditField,
        meters: Double,
        isLocked: Bool = false,
        style: Style
    ) -> PlanEditPropertyRow {
        let text = PlanEditFieldFormat.text(meters: meters, unit: style.unit, locale: style.locale)
        let lockText = isLocked ? ", locked" : ""
        return PlanEditPropertyRow(
            field: field,
            text: text,
            unitSymbol: style.unit.symbol,
            accessibilityLabel: "\(field.title), \(text) \(PlanEditFieldFormat.unitName(style.unit))\(lockText)"
        )
    }
}

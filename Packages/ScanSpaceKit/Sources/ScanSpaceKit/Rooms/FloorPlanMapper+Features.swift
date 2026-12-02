import Foundation
import simd

// Walls, and the doors, windows and openings cut into them.
extension FloorPlanMapper {
    // MARK: Walls

    static func makeWalls(from surfaces: [CapturedSurfaceDTO], roomIDs: Set<UUID>) -> [FloorPlan.Wall] {
        surfaces.compactMap { surface in
            guard surface.category == .wall, let span = span(of: surface) else { return nil }
            let depth = Double(surface.dimensions.z)
            return FloorPlan.Wall(
                id: surface.id,
                roomID: knownRoomID(surface.roomID, in: roomIDs),
                start: span.start,
                end: span.end,
                thickness: depth > minimumMeasuredThickness ? depth : defaultWallThickness,
                height: Double(surface.dimensions.y)
            )
        }
    }

    // MARK: Features

    static func makeDoors(from surfaces: [CapturedSurfaceDTO], walls: [FloorPlan.Wall]) -> [FloorPlan.Door] {
        surfaces.compactMap { surface in
            guard case .door(let isOpen) = surface.category,
                  let placed = placeFeature(surface, walls: walls)
            else { return nil }
            return FloorPlan.Door(
                id: surface.id,
                wallID: placed.wallID,
                start: placed.start,
                end: placed.end,
                height: Double(surface.dimensions.y),
                swing: nil,
                isOpen: isOpen
            )
        }
    }

    static func makeWindows(
        from surfaces: [CapturedSurfaceDTO],
        walls: [FloorPlan.Wall],
        floorY: Double
    ) -> [FloorPlan.Window] {
        surfaces.compactMap { surface in
            guard surface.category == .window, let placed = placeFeature(surface, walls: walls) else { return nil }
            return FloorPlan.Window(
                id: surface.id,
                wallID: placed.wallID,
                start: placed.start,
                end: placed.end,
                height: Double(surface.dimensions.y),
                sillHeight: sillHeight(of: surface, floorY: floorY)
            )
        }
    }

    static func makeOpenings(
        from surfaces: [CapturedSurfaceDTO],
        walls: [FloorPlan.Wall],
        floorY: Double
    ) -> [FloorPlan.Opening] {
        surfaces.compactMap { surface in
            guard surface.category == .opening, let placed = placeFeature(surface, walls: walls) else { return nil }
            let sill = sillHeight(of: surface, floorY: floorY)
            let height = Double(surface.dimensions.y)
            // A floor-to-wall-end opening (an open-plan boundary) snaps to the wall's ends
            // and the floor, keeping its top, so the 3D shell gets no sliver of wall.
            if let whole = wholeWallSpan(of: placed, sillHeight: sill, walls: walls) {
                return FloorPlan.Opening(
                    id: surface.id, wallID: placed.wallID, start: whole.start, end: whole.end,
                    height: height + sill, sillHeight: 0
                )
            }
            return FloorPlan.Opening(
                id: surface.id,
                wallID: placed.wallID,
                start: placed.start,
                end: placed.end,
                height: height,
                sillHeight: sill
            )
        }
    }

    /// The wall's own ends (in the feature's order) when the opening starts at the floor
    /// (`openingFloorSnapHeight`) and both its ends are within `openingWallEndSnapDistance`
    /// of the wall's ends; `nil` otherwise.
    static func wholeWallSpan(
        of placed: PlacedFeature,
        sillHeight: Double,
        walls: [FloorPlan.Wall]
    ) -> (start: PlanPoint, end: PlanPoint)? {
        guard sillHeight <= openingFloorSnapHeight,
              let wallID = placed.wallID,
              let wall = walls.first(where: { $0.id == wallID })
        else { return nil }
        let reach = openingWallEndSnapDistance
        func isNear(_ a: PlanPoint, _ b: PlanPoint) -> Bool {
            PlanGeometry.distance(a, b) <= reach
        }
        if isNear(placed.start, wall.start), isNear(placed.end, wall.end) { return (wall.start, wall.end) }
        if isNear(placed.start, wall.end), isNear(placed.end, wall.start) { return (wall.end, wall.start) }
        return nil
    }

    /// Bottom edge of the surface above the floor.
    static func sillHeight(of surface: CapturedSurfaceDTO, floorY: Double) -> Double {
        heightAboveFloor(centerY(of: surface.transform) - Double(surface.dimensions.y) / 2, floorY: floorY)
    }

    // MARK: Attaching to walls

    /// Where a feature ends up in the plan and the wall it belongs to.
    struct PlacedFeature {
        var wallID: UUID?
        var start: PlanPoint
        var end: PlanPoint
    }

    /// The feature's span, snapped onto its wall's line and clamped to the wall's span when
    /// a wall is found; unsnapped with `wallID == nil` otherwise. A feature that lies
    /// entirely beyond its wall's ends (so clamping leaves at most `minimumWidth`) goes to
    /// the nearest other parallel wall it fits on. `nil` when the surface has no plan
    /// direction or no wall can take it.
    static func placeFeature(_ surface: CapturedSurfaceDTO, walls: [FloorPlan.Wall]) -> PlacedFeature? {
        guard let span = span(of: surface) else { return nil }
        guard let wall = attachedWall(for: span, parentID: surface.parentID, walls: walls) else {
            return PlacedFeature(wallID: nil, start: span.start, end: span.end)
        }
        if let placed = clampedPlacement(of: span, on: wall) { return placed }
        let others = walls.filter { $0.id != wall.id }
        guard let neighbour = nearestParallelWall(to: span, walls: others) else { return nil }
        return clampedPlacement(of: span, on: neighbour)
    }

    /// The span projected onto the wall's line and clamped to its ends; `nil` when that
    /// leaves `minimumWidth` or less.
    static func clampedPlacement(of span: SurfaceSpan, on wall: FloorPlan.Wall) -> PlacedFeature? {
        let start = projected(span.start, onto: wall)
        let end = projected(span.end, onto: wall)
        guard PlanGeometry.distance(start, end) > minimumWidth else { return nil }
        return PlacedFeature(wallID: wall.id, start: start, end: end)
    }

    /// The parent wall when `parentID` names a mapped wall, else the nearest parallel wall
    /// within `featureAttachDistance`.
    static func attachedWall(for span: SurfaceSpan, parentID: UUID?, walls: [FloorPlan.Wall]) -> FloorPlan.Wall? {
        if let parentID, let parent = walls.first(where: { $0.id == parentID }) {
            return parent
        }
        return nearestParallelWall(to: span, walls: walls)
    }

    /// The first wall (in input order) at the smallest distance from the span's midpoint
    /// that is roughly parallel to it and within `featureAttachDistance`.
    static func nearestParallelWall(to span: SurfaceSpan, walls: [FloorPlan.Wall]) -> FloorPlan.Wall? {
        var best: (wall: FloorPlan.Wall, distance: Double)?
        for wall in walls {
            guard let wallDirection = PlanGeometry.direction(from: wall.start, to: wall.end),
                  abs(PlanGeometry.dot(wallDirection, span.direction)) > parallelDotThreshold
            else { continue }
            let distance = PlanGeometry.closestPoint(to: span.midpoint, onSegmentFrom: wall.start, to: wall.end).distance
            guard distance <= featureAttachDistance else { continue }
            if let current = best, current.distance <= distance { continue }
            best = (wall, distance)
        }
        return best?.wall
    }

    /// `point` projected onto the wall's line, clamped to the wall's extent.
    static func projected(_ point: PlanPoint, onto wall: FloorPlan.Wall) -> PlanPoint {
        let fraction = PlanGeometry.closestPoint(to: point, onSegmentFrom: wall.start, to: wall.end).fraction
        return PlanGeometry.point(atFraction: fraction, from: wall.start, to: wall.end)
    }
}

// MARK: - Duplicates

extension FloorPlanMapper {
    /// `features` without the ones a multi-room structure reported twice: a later feature
    /// is dropped when an earlier kept one (of the same kind, since each list holds one
    /// kind) is on the same wall (or both on none) or on a parallel wall at most
    /// `duplicateFeatureLineDistance` away, and their spans are parallel, at most that far
    /// apart and overlap by more than `duplicateFeatureOverlapShare` of the longer one.
    /// The first occurrence wins, so the output keeps input order.
    static func withoutDuplicates<Feature: PlanSpan>(
        _ features: [Feature],
        wallID: KeyPath<Feature, UUID?>,
        walls: [FloorPlan.Wall]
    ) -> [Feature] {
        var kept: [Feature] = []
        for feature in features {
            let featureWallID = feature[keyPath: wallID]
            let isDuplicate = kept.contains { other in
                areOnMatchingWalls(other[keyPath: wallID], featureWallID, walls: walls) && isSameSpan(other, feature)
            }
            if !isDuplicate { kept.append(feature) }
        }
        return kept
    }

    /// The same wall (or both unattached), or two parallel walls whose lines are at most
    /// `duplicateFeatureLineDistance` apart (the two sides of one partition).
    static func areOnMatchingWalls(_ first: UUID?, _ second: UUID?, walls: [FloorPlan.Wall]) -> Bool {
        if first == second { return true }
        guard let first, let second,
              let wallA = walls.first(where: { $0.id == first }),
              let wallB = walls.first(where: { $0.id == second }),
              let directionA = PlanGeometry.direction(from: wallA.start, to: wallA.end),
              let directionB = PlanGeometry.direction(from: wallB.start, to: wallB.end),
              abs(PlanGeometry.dot(directionA, directionB)) > parallelDotThreshold
        else { return false }
        let offset = abs(cross(directionA, wallB.midpoint - wallA.start))
        return offset <= duplicateFeatureLineDistance
    }

    /// Parallel spans at most `duplicateFeatureLineDistance` apart that overlap by more
    /// than `duplicateFeatureOverlapShare` of the longer one.
    static func isSameSpan(_ first: some PlanSpan, _ second: some PlanSpan) -> Bool {
        guard let direction = PlanGeometry.direction(from: first.start, to: first.end),
              let otherDirection = PlanGeometry.direction(from: second.start, to: second.end),
              abs(PlanGeometry.dot(direction, otherDirection)) > parallelDotThreshold
        else { return false }
        let lateral = abs(cross(direction, second.midpoint - first.start))
        guard lateral <= duplicateFeatureLineDistance else { return false }
        let alongStart = PlanGeometry.dot(second.start - first.start, direction)
        let alongEnd = PlanGeometry.dot(second.end - first.start, direction)
        let overlap = Swift.min(first.length, Swift.max(alongStart, alongEnd)) - Swift.max(0, Swift.min(alongStart, alongEnd))
        let longer = Swift.max(first.length, second.length)
        let required: Double = duplicateFeatureOverlapShare * longer
        return longer > 0 && overlap > required
    }
}

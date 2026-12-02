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
            return FloorPlan.Opening(
                id: surface.id,
                wallID: placed.wallID,
                start: placed.start,
                end: placed.end,
                height: Double(surface.dimensions.y),
                sillHeight: sillHeight(of: surface, floorY: floorY)
            )
        }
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

    /// The feature's span, snapped onto its wall when one is found; unsnapped with
    /// `wallID == nil` otherwise. `nil` only when the surface has no plan direction.
    static func placeFeature(_ surface: CapturedSurfaceDTO, walls: [FloorPlan.Wall]) -> PlacedFeature? {
        guard let span = span(of: surface) else { return nil }
        guard let wall = attachedWall(for: span, parentID: surface.parentID, walls: walls) else {
            return PlacedFeature(wallID: nil, start: span.start, end: span.end)
        }
        let start = projected(span.start, onto: wall)
        let end = projected(span.end, onto: wall)
        // A feature lying entirely beyond its parent's end would collapse to a point:
        // keep its measured span (still attached) instead.
        guard PlanGeometry.distance(start, end) > minimumWidth else {
            return PlacedFeature(wallID: wall.id, start: span.start, end: span.end)
        }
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

import Foundation

/// Check group (c), second part: every door, opening and item can be reached on a path
/// as wide as the clearance.
///
/// Per room, an occupancy grid is flood-filled for a walking "agent" of radius
/// `agentRadiusMeters`: cells outside the room or closer than the radius to its outline
/// (except in front of doors and openings), to a walking-blocking footprint, a fixed
/// object or an interior wall (except in its doors and openings) are blocked. The main
/// free area is the one most entrances lead into. Entrances that cannot be reached even
/// without any furniture (a door in a tight corner, a closet narrower than the walking
/// width, fixed objects in the way) are left out: the layout cannot fix them, so they are
/// not reported.
enum ValidatorReachabilityCheck {
    /// Where along a side's edge the check looks for a free cell, in this order.
    static let sampleFractions: [Double] = [0.5, 0.25, 0.75, 0.1, 0.9]
    /// A wall point within this distance (plus the entrance's offset from the outline)
    /// of a door or opening counts as part of its span.
    static let spanMatchTolerance: Double = 0.02

    /// Stands for the main area of a grid without any free cell; no component has it.
    static let noLabel = -1

    /// A door or passable opening seen from one room.
    struct RoomEntrance {
        let entrance: ValidatorEntrance
        /// The outline point nearest to the entrance's midpoint.
        let anchor: PlanPoint
        /// Unit normal pointing into the room.
        let inward: PlanPoint
        let spanTolerance: Double
    }

    static func reachability(_ context: LayoutValidatorContext) -> [LayoutViolation] {
        var violations: [LayoutViolation] = []
        for room in context.rooms {
            violations += roomViolations(in: room, context: context)
        }
        return violations
    }

    static func roomViolations(in room: ValidatorRoom, context: LayoutValidatorContext) -> [LayoutViolation] {
        let radius = context.agentRadius
        let resolution = context.settings.gridResolutionMeters
        guard var grid = ValidatorOccupancyGrid(bounds: room.bounds, resolution: resolution) else { return [] }
        let entrances = roomEntrances(of: room, context: context)
        blockOutside(&grid, room: room, entrances: entrances, radius: radius)
        blockFixedObstacles(&grid, context: context, radius: radius)
        let baseline = grid
        blockPlacements(&grid, context: context, radius: radius)

        let checkable = entrancesReachable(entrances, on: baseline, radius: radius)
        let components = grid.components()
        let seedLabels = checkable.map { seedLabel(for: $0, on: grid, components: components, radius: radius) }
        // Without any free cell the furniture blocks every entrance and item.
        guard let main = mainLabel(seedLabels: seedLabels, components: components) ?? (checkable.isEmpty ? nil : noLabel)
        else { return [] }

        var violations: [LayoutViolation] = []
        for (index, roomEntrance) in checkable.enumerated() where seedLabels[index] != main {
            let entrance = roomEntrance.entrance
            let region = ValidatorGeometry.rectangle(
                from: entrance.start, to: entrance.end, toward: roomEntrance.inward, depth: radius
            )
            violations.append(
                ValidatorMessages.doorUnreachable(
                    entrance, room: room, isBlockedInFront: seedLabels[index] == nil,
                    settings: context.settings, region: region
                )
            )
        }
        let area = ReachableArea(grid: grid, components: components, main: main, radius: radius)
        violations += itemViolations(in: room, context: context, area: area)
        return violations
    }

    // MARK: Items

    /// The main free area of one room's grid.
    struct ReachableArea {
        let grid: ValidatorOccupancyGrid
        let components: ValidatorGridComponents
        let main: Int
        let radius: Double
    }

    static func itemViolations(
        in room: ValidatorRoom,
        context: LayoutValidatorContext,
        area: ReachableArea
    ) -> [LayoutViolation] {
        var violations: [LayoutViolation] = []
        for placement in context.placements where placement.room?.id == room.id {
            let requirement = LayoutValidationRules.accessRequirement(for: placement.item, settings: context.settings)
            let sides = requirement.sides
            guard !sides.isEmpty else { continue }
            let unreachable = sides.filter { !isSideReachable($0, of: placement, area: area) }
            let requiresAll: Bool
            if case .allOf = requirement {
                requiresAll = true
            } else {
                requiresAll = false
            }
            let isSatisfied = requiresAll ? unreachable.isEmpty : unreachable.count < sides.count
            guard !isSatisfied else { continue }
            violations.append(
                ValidatorMessages.itemUnreachable(
                    placement, room: room, unreachableSides: unreachable,
                    requiresAll: requiresAll, settings: context.settings
                )
            )
        }
        return violations
    }

    /// `true` when a point just outside the side's edge (one agent radius plus one cell)
    /// snaps to a free cell of the main area.
    static func isSideReachable(_ side: FurnitureFront, of placement: ValidatorPlacement, area: ReachableArea) -> Bool {
        guard let edge = ValidatorZones.sideEdge(of: placement, side: side) else { return false }
        let push: Double = area.radius + area.grid.resolution
        let reach: Double = 2 * area.grid.resolution
        let offset = edge.outward * push
        for fraction in sampleFractions {
            let onEdge = PlanGeometry.point(atFraction: fraction, from: edge.start, to: edge.end)
            let sample = onEdge + offset
            guard let cell = area.grid.nearestFreeCell(to: sample, maxDistance: reach),
                  let label = area.components.label(column: cell.column, row: cell.row)
            else { continue }
            if label == area.main {
                return true
            }
        }
        return false
    }

    // MARK: Entrances

    /// The doors and passable openings on the room's outline.
    static func roomEntrances(of room: ValidatorRoom, context: LayoutValidatorContext) -> [RoomEntrance] {
        var result: [RoomEntrance] = []
        for entrance in context.entrances {
            let startDistance = ValidatorGeometry.distance(from: entrance.start, toBoundaryOf: room.polygon)
            let endDistance = ValidatorGeometry.distance(from: entrance.end, toBoundaryOf: room.polygon)
            let offset = Swift.max(startDistance, endDistance)
            guard offset <= LayoutValidatorContext.featureOutlineTolerance,
                  let anchor = ValidatorZones.nearestPoint(to: entrance.midpoint, onBoundaryOf: room.polygon),
                  let inward = context.inwardNormal(ofSpanFrom: entrance.start, to: entrance.end, into: room)
            else { continue }
            let tolerance: Double = offset + spanMatchTolerance
            result.append(RoomEntrance(entrance: entrance, anchor: anchor, inward: inward, spanTolerance: tolerance))
        }
        return result
    }

    /// The entrances whose seed lies in the main area of the grid without furniture.
    static func entrancesReachable(
        _ entrances: [RoomEntrance],
        on baseline: ValidatorOccupancyGrid,
        radius: Double
    ) -> [RoomEntrance] {
        guard !entrances.isEmpty else { return [] }
        let components = baseline.components()
        let labels = entrances.map { seedLabel(for: $0, on: baseline, components: components, radius: radius) }
        guard labels.contains(where: { $0 != nil }),
              let main = mainLabel(seedLabels: labels, components: components)
        else { return [] }
        return entrances.indices.filter { labels[$0] == main }.map { entrances[$0] }
    }

    /// The component just inside the entrance: one agent radius plus one cell in from the
    /// outline, snapped to the nearest free cell within two cells. `nil` when nothing is
    /// free there. A wide entrance is tried at several places (furniture may stand in front
    /// of a part of it) and leads into the largest component found.
    static func seedLabel(
        for entrance: RoomEntrance,
        on grid: ValidatorOccupancyGrid,
        components: ValidatorGridComponents,
        radius: Double
    ) -> Int? {
        let push: Double = radius + grid.resolution
        let reach: Double = 2 * grid.resolution
        let span = entrance.entrance.end - entrance.entrance.start
        let fractions = entrance.entrance.isWide ? sampleFractions : [0.5]
        var best: Int?
        for fraction in fractions {
            let onOutline = entrance.anchor + span * (fraction - 0.5)
            let seed = onOutline + entrance.inward * push
            guard let cell = grid.nearestFreeCell(to: seed, maxDistance: reach),
                  let label = components.label(column: cell.column, row: cell.row)
            else { continue }
            if let current = best, size(of: current, in: components) >= size(of: label, in: components) { continue }
            best = label
        }
        return best
    }

    /// The component most seeds lie in (ties: the larger, then the lower label); the
    /// largest component when no seed has one; `nil` when nothing is free.
    static func mainLabel(seedLabels: [Int?], components: ValidatorGridComponents) -> Int? {
        var counts: [Int: Int] = [:]
        for label in seedLabels.compactMap({ $0 }) {
            counts[label, default: 0] += 1
        }
        guard !counts.isEmpty else { return largestLabel(components) }
        return counts.keys.max { lhs, rhs in
            let left: (Int, Int, Int) = (counts[lhs] ?? 0, size(of: lhs, in: components), -lhs)
            let right: (Int, Int, Int) = (counts[rhs] ?? 0, size(of: rhs, in: components), -rhs)
            return left < right
        }
    }

    static func largestLabel(_ components: ValidatorGridComponents) -> Int? {
        var best: Int?
        var bestSize = 0
        for (label, cellCount) in components.sizes.enumerated() where cellCount > bestSize {
            best = label
            bestSize = cellCount
        }
        return best
    }

    static func size(of label: Int, in components: ValidatorGridComponents) -> Int {
        components.sizes.indices.contains(label) ? components.sizes[label] : 0
    }

    // MARK: Blocking

    /// Blocks cells outside the room and cells closer than `radius` to its outline,
    /// except where the nearest outline point lies in a door or opening.
    static func blockOutside(
        _ grid: inout ValidatorOccupancyGrid,
        room: ValidatorRoom,
        entrances: [RoomEntrance],
        radius: Double
    ) {
        let polygon = room.polygon
        grid.block { point in
            guard PlanGeometry.contains(point, in: polygon),
                  let nearest = ValidatorZones.nearestPoint(to: point, onBoundaryOf: polygon)
            else { return true }
            guard PlanGeometry.distance(point, nearest) < radius else { return false }
            return !entrances.contains { entrance in
                let distance = ValidatorGeometry.distance(
                    from: nearest, toSegmentFrom: entrance.entrance.start, to: entrance.entrance.end
                )
                return distance <= entrance.spanTolerance
            }
        }
    }

    /// Fixed objects and interior walls (but not their doorways): obstacles the layout
    /// cannot move.
    static func blockFixedObstacles(_ grid: inout ValidatorOccupancyGrid, context: LayoutValidatorContext, radius: Double) {
        for object in context.fixedObjects {
            blockPolygon(&grid, object.footprint, radius: radius)
        }
        for wall in context.interiorWalls {
            blockWall(&grid, wall.wall, passages: passages(through: wall.wall, context: context), radius: radius)
        }
    }

    /// Every walking-blocking placement, whatever room it belongs to.
    static func blockPlacements(_ grid: inout ValidatorOccupancyGrid, context: LayoutValidatorContext, radius: Double) {
        for placement in context.placements where placement.blocksWalking {
            blockPolygon(&grid, placement.footprint, radius: radius)
        }
    }

    static func blockPolygon(_ grid: inout ValidatorOccupancyGrid, _ polygon: [PlanPoint], radius: Double) {
        guard let bounds = ValidatorGeometry.bounds(of: polygon) else { return }
        grid.block(within: grown(bounds, by: radius)) { point in
            if ValidatorGeometry.contains(point, inConvex: polygon) { return true }
            return ValidatorGeometry.distance(from: point, toBoundaryOf: polygon) < radius
        }
    }

    /// Blocks cells closer than `radius` to the wall, except where the nearest point of the
    /// wall lies in one of the `passages` (fractions along the wall).
    static func blockWall(
        _ grid: inout ValidatorOccupancyGrid,
        _ wall: FloorPlan.Wall,
        passages: [ClosedRange<Double>],
        radius: Double
    ) {
        guard let bounds = ValidatorGeometry.bounds(of: [wall.start, wall.end]) else { return }
        grid.block(within: grown(bounds, by: radius)) { point in
            let nearest = PlanGeometry.closestPoint(to: point, onSegmentFrom: wall.start, to: wall.end)
            guard nearest.distance < radius else { return false }
            return !passages.contains { $0.contains(nearest.fraction) }
        }
    }

    /// The parts of the wall (as fractions of its length) that are doors or passable
    /// openings: entrances parallel to it and at most
    /// `FloorPlanMapper.duplicateFeatureLineDistance` away, so a door kept on one side of a
    /// partition scanned twice also opens the other side.
    static func passages(through wall: FloorPlan.Wall, context: LayoutValidatorContext) -> [ClosedRange<Double>] {
        let length = wall.length
        guard length > ValidatorGeometry.epsilon,
              let direction = PlanGeometry.direction(from: wall.start, to: wall.end)
        else { return [] }
        let margin: Double = spanMatchTolerance / length
        return context.entrances.compactMap { entrance in
            guard let along = PlanGeometry.direction(from: entrance.start, to: entrance.end),
                  abs(PlanGeometry.dot(along, direction)) > FloorPlanMapper.parallelDotThreshold
            else { return nil }
            let start = PlanGeometry.closestPoint(to: entrance.start, onSegmentFrom: wall.start, to: wall.end)
            let end = PlanGeometry.closestPoint(to: entrance.end, onSegmentFrom: wall.start, to: wall.end)
            let limit = FloorPlanMapper.duplicateFeatureLineDistance
            guard start.distance <= limit, end.distance <= limit else { return nil }
            let lower = Swift.min(start.fraction, end.fraction)
            let upper = Swift.max(start.fraction, end.fraction)
            guard upper > lower else { return nil }
            return (lower - margin)...(upper + margin)
        }
    }

    static func grown(_ bounds: PlanBounds, by margin: Double) -> PlanBounds {
        PlanBounds(
            minX: bounds.minX - margin,
            minZ: bounds.minZ - margin,
            maxX: bounds.maxX + margin,
            maxZ: bounds.maxZ + margin
        )
    }
}

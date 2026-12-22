import Foundation

/// Turns a `FloorPlan` into boxes for the 3D view: walls cut around their doors, windows
/// and openings, door and window panels, object boxes and room floors. Pure geometry,
/// never traps: invalid elements are skipped.
public enum PlanSolidBuilder {
    /// Thickness of door leaves and window glass panels in metres.
    static let panelThickness = 0.04
    /// Pieces smaller than this (1 mm) are dropped.
    static let minimumPieceSize = 0.001

    public static func makeShell(for plan: FloorPlan) -> PlanShell {
        var solids: [PlanSolid] = []
        let features = plan.wallFeatures
        // A feature cuts its own wall and the other side of a partition scanned twice.
        var featuresByWall: [UUID: [FloorPlan.WallFeature]] = [:]
        for feature in features {
            for wallID in Set(plan.wallsCut(by: feature, wallID: feature.wallID).map(\.id)) {
                featuresByWall[wallID, default: []].append(feature)
            }
        }
        for wall in plan.walls {
            solids.append(contentsOf: wallSolids(for: wall, features: featuresByWall[wall.id] ?? []))
        }
        let wallsByID = Dictionary(plan.walls.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for feature in features {
            if let panel = panelSolid(for: feature, wall: feature.wallID.flatMap { wallsByID[$0] }) {
                solids.append(panel)
            }
        }
        for object in plan.objects {
            if let solid = objectSolid(for: object) { solids.append(solid) }
        }
        let floors: [PlanFloor] = plan.rooms.compactMap { room in
            guard room.polygon.count >= 3, room.polygon.allSatisfy(isFinite) else { return nil }
            return PlanFloor(roomID: room.id, polygon: room.polygon)
        }
        return PlanShell(
            solids: solids,
            floors: floors,
            bounds: bounds(solids: solids, floors: floors),
            maxHeight: solids.map { $0.center.y + $0.size.y / 2 }.max() ?? 0
        )
    }

    // MARK: Walls

    private struct Hole {
        var lower: Double
        var upper: Double
        var bottom: Double
        var top: Double
    }

    private struct Span: Equatable {
        var lower: Double
        var upper: Double
        /// `nil` for a full-height piece, otherwise the vertical extent of the hole.
        var hole: ClosedRange<Double>?
    }

    private static func wallSolids(for wall: FloorPlan.Wall, features: [FloorPlan.WallFeature]) -> [PlanSolid] {
        guard isFinite(wall.start), isFinite(wall.end), wall.thickness.isFinite, wall.height.isFinite,
              wall.thickness > 0, wall.height > 0,
              let direction = PlanGeometry.direction(from: wall.start, to: wall.end)
        else { return [] }
        let length = wall.length
        guard length > minimumPieceSize else { return [] }
        let holes = features.compactMap { hole(for: $0, in: wall, length: length) }
        let rotation = PlanGeometry.rotationRadians(forWidthAxis: direction)
        var solids: [PlanSolid] = []
        for span in spans(length: length, holes: holes) {
            // Extend the two outer ends by half the thickness so corners close.
            let lower = span.lower <= 0 ? -wall.thickness / 2 : span.lower
            let upper = span.upper >= length ? length + wall.thickness / 2 : span.upper
            let pieces: [(Double, Double)]
            if let hole = span.hole {
                pieces = [(0, hole.lowerBound), (hole.upperBound, wall.height)]
            } else {
                pieces = [(0, wall.height)]
            }
            for (bottom, top) in pieces where top - bottom >= minimumPieceSize && upper - lower >= minimumPieceSize {
                let mid = PlanGeometry.point(atFraction: ((lower + upper) / 2) / length, from: wall.start, to: wall.end)
                solids.append(PlanSolid(
                    kind: .wall,
                    elementID: wall.id,
                    center: SIMD3(mid.x, (bottom + top) / 2, mid.z),
                    size: SIMD3(upper - lower, top - bottom, wall.thickness),
                    rotationRadians: rotation
                ))
            }
        }
        return solids
    }

    private static func hole(for feature: FloorPlan.WallFeature, in wall: FloorPlan.Wall, length: Double) -> Hole? {
        guard isFinite(feature.start), isFinite(feature.end), feature.height.isFinite, feature.sillHeight.isFinite
        else { return nil }
        let first = PlanGeometry.closestPoint(to: feature.start, onSegmentFrom: wall.start, to: wall.end).fraction * length
        let second = PlanGeometry.closestPoint(to: feature.end, onSegmentFrom: wall.start, to: wall.end).fraction * length
        let lower = min(first, second)
        let upper = max(first, second)
        let bottom = min(max(feature.sillHeight, 0), wall.height)
        let top = min(max(feature.sillHeight + feature.height, 0), wall.height)
        guard upper - lower >= minimumPieceSize, top - bottom >= minimumPieceSize else { return nil }
        return Hole(lower: lower, upper: upper, bottom: bottom, top: top)
    }

    /// Splits `0...length` at every hole edge; each part is full height or carries the
    /// envelope of the holes covering it. Neighbouring parts with the same cut are merged.
    private static func spans(length: Double, holes: [Hole]) -> [Span] {
        let breakpoints = Set([0, length] + holes.flatMap { [$0.lower, $0.upper] }).sorted()
        var result: [Span] = []
        for (lower, upper) in zip(breakpoints, breakpoints.dropFirst()) where upper - lower > 1e-9 {
            let mid = (lower + upper) / 2
            let covering = holes.filter { $0.lower <= mid && mid <= $0.upper }
            let cut = covering.isEmpty
                ? nil
                : (covering.map(\.bottom).min() ?? 0)...(covering.map(\.top).max() ?? 0)
            if let last = result.last, last.hole == cut {
                result[result.count - 1].upper = upper
            } else {
                result.append(Span(lower: lower, upper: upper, hole: cut))
            }
        }
        return result
    }

    // MARK: Panels

    private static func panelSolid(for feature: FloorPlan.WallFeature, wall: FloorPlan.Wall?) -> PlanSolid? {
        let kind: PlanSolid.Kind
        switch feature.kind {
        case .door: kind = .door
        case .window: kind = .window
        case .opening: return nil
        }
        guard isFinite(feature.start), isFinite(feature.end), feature.height.isFinite, feature.height > 0,
              feature.sillHeight.isFinite, feature.sillHeight >= 0
        else { return nil }
        var start = feature.start
        var end = feature.end
        var height = feature.height
        var directionSource = (feature.start, feature.end)
        if let wall, isFinite(wall.start), isFinite(wall.end), wall.height.isFinite, wall.height > 0,
           wall.length > minimumPieceSize {
            let a = PlanGeometry.closestPoint(to: start, onSegmentFrom: wall.start, to: wall.end).fraction
            let b = PlanGeometry.closestPoint(to: end, onSegmentFrom: wall.start, to: wall.end).fraction
            start = PlanGeometry.point(atFraction: min(a, b), from: wall.start, to: wall.end)
            end = PlanGeometry.point(atFraction: max(a, b), from: wall.start, to: wall.end)
            directionSource = (wall.start, wall.end)
            height = min(height, wall.height - feature.sillHeight)
        }
        let width = PlanGeometry.distance(start, end)
        guard width >= minimumPieceSize, height >= minimumPieceSize,
              let direction = PlanGeometry.direction(from: directionSource.0, to: directionSource.1)
        else { return nil }
        let mid = PlanPoint(x: (start.x + end.x) / 2, z: (start.z + end.z) / 2)
        return PlanSolid(
            kind: kind,
            elementID: feature.id,
            center: SIMD3(mid.x, feature.sillHeight + height / 2, mid.z),
            size: SIMD3(width, height, panelThickness),
            rotationRadians: PlanGeometry.rotationRadians(forWidthAxis: direction)
        )
    }

    // MARK: Objects

    private static func objectSolid(for object: FloorPlan.ExistingObject) -> PlanSolid? {
        let values = [object.center.x, object.center.z, object.elevation, object.width, object.depth,
                      object.height, object.rotationDegrees]
        guard values.allSatisfy(\.isFinite), object.width > 0, object.depth > 0, object.height > 0 else { return nil }
        return PlanSolid(
            kind: .object,
            elementID: object.id,
            center: SIMD3(object.center.x, object.elevation + object.height / 2, object.center.z),
            size: SIMD3(object.width, object.height, object.depth),
            rotationRadians: object.rotationRadians,
            category: object.category
        )
    }

    // MARK: Helpers

    private static func isFinite(_ point: PlanPoint) -> Bool {
        point.x.isFinite && point.z.isFinite
    }

    private static func bounds(solids: [PlanSolid], floors: [PlanFloor]) -> PlanBounds? {
        var points = floors.flatMap(\.polygon)
        for solid in solids {
            let widthAxis = PlanGeometry.widthAxis(rotationRadians: solid.rotationRadians)
            let depthAxis = PlanGeometry.depthAxis(rotationRadians: solid.rotationRadians)
            let halfWidth = widthAxis * (solid.size.x / 2)
            let halfDepth = depthAxis * (solid.size.z / 2)
            let center = PlanPoint(x: solid.center.x, z: solid.center.z)
            points.append(contentsOf: [
                center - halfWidth - halfDepth, center + halfWidth - halfDepth,
                center + halfWidth + halfDepth, center - halfWidth + halfDepth,
            ])
        }
        return PlanBounds(points: points)
    }
}

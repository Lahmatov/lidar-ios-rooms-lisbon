import Foundation

// Which openings cut which face, and the faces of rooms without walls.
extension SurfaceAreaEngine {
    /// Most openings kept for one face, in plan order. A real face has a handful; every
    /// area query walks all pairs of them, so a hostile plan must not bring thousands.
    static let maximumOpeningsPerFace = 200
    /// When a face ends inside an opening, a remainder narrower than this (metres) is
    /// measuring noise and is left out.
    static let minimumOpeningPart: Double = 0.01

    /// A straight, finite, non-empty line in the plan: the foot of a face, or a feature.
    struct FaceLine {
        var start: PlanPoint
        var end: PlanPoint
        /// Unit vector from `start` to `end`.
        var direction: PlanPoint
        /// Metres.
        var length: Double

        init?(from start: PlanPoint, to end: PlanPoint) {
            guard SurfaceAreaEngine.isFinite(start), SurfaceAreaEngine.isFinite(end),
                  let direction = PlanGeometry.direction(from: start, to: end)
            else { return nil }
            self.start = start
            self.end = end
            self.direction = direction
            self.length = PlanGeometry.distance(start, end)
        }

        var midpoint: PlanPoint { PlanGeometry.point(atFraction: 0.5, from: start, to: end) }

        /// Metres from `start` to the foot of `point` on this line; not limited to the line.
        func position(of point: PlanPoint) -> Double {
            PlanGeometry.dot(point - start, direction)
        }

        /// How far `point` lies off this line, positive on the `.right` side.
        func offset(of point: PlanPoint) -> Double {
            PlanGeometry.dot(point - start, PlanGeometry.normal(of: direction, side: .right))
        }

        /// The stretch of this line that `other` runs along; empty or reversed when there
        /// is none.
        func overlap(with other: FaceLine) -> SurfaceSpan {
            let first = position(of: other.start)
            let second = position(of: other.end)
            return SurfaceSpan(
                lower: Swift.max(0, Swift.min(first, second)),
                upper: Swift.min(length, Swift.max(first, second))
            )
        }

        /// Whether `other` is parallel to this line, at most
        /// `FloorPlanMapper.duplicateFeatureLineDistance` beside it and runs along it for
        /// at least `FloorPlan.minimumWallCut`: the thresholds of `FloorPlan.wallsCut`.
        func isAccompanied(by other: FaceLine) -> Bool {
            guard abs(PlanGeometry.dot(direction, other.direction)) > FloorPlanMapper.parallelDotThreshold,
                  abs(offset(of: other.midpoint)) <= FloorPlanMapper.duplicateFeatureLineDistance
            else { return false }
            let shared = overlap(with: other)
            return shared.upper - shared.lower >= FloorPlan.minimumWallCut
        }
    }

    // MARK: Walls

    /// The openings of each wall, by wall id. They are measured from the wall's start, so
    /// they hold for both of its sides.
    static func openingsByWall(walls: [MeasuredWall], features: [MeasuredFeature]) -> [UUID: [FaceOpening]] {
        let wallsByID = Dictionary(walls.map { ($0.wall.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Only usable walls: a feature on an unusable one is matched by its position.
        let usablePlan = FloorPlan(walls: walls.map { $0.wall })
        let comparesPositions = walls.count * features.count <= maximumPairChecks

        var openings: [UUID: [FaceOpening]] = [:]
        for feature in features {
            let cutWalls: [MeasuredWall]
            if comparesPositions {
                let attached = usablePlan.wallsCut(by: feature.feature, wallID: feature.feature.wallID)
                cutWalls = attached.isEmpty
                    ? walls.filter { $0.line.isAccompanied(by: feature.line) }
                    : attached.compactMap { wallsByID[$0.id] }
            } else {
                let own = feature.feature.wallID.flatMap { wallsByID[$0] }
                cutWalls = own.map { [$0] } ?? []
            }
            for wall in cutWalls where openings[wall.wall.id, default: []].count < maximumOpeningsPerFace {
                guard let cut = opening(of: feature, on: wall.line, height: wall.wall.height) else { continue }
                openings[wall.wall.id, default: []].append(cut)
            }
        }
        return openings
    }

    /// The part of `feature` on a face along `line`; `nil` when nothing of it is there.
    static func opening(of feature: MeasuredFeature, on line: FaceLine, height: Double) -> FaceOpening? {
        let first = line.position(of: feature.line.start)
        let second = line.position(of: feature.line.end)
        let sill = feature.feature.sillHeight
        let rect = SurfaceRect(
            minX: Swift.min(first, second),
            maxX: Swift.max(first, second),
            minY: sill,
            maxY: sill + feature.feature.height
        )
        guard let clipped = rect.clipped(toWidth: line.length, height: height) else { return nil }
        return FaceOpening(id: feature.feature.id, kind: feature.feature.kind, rect: clipped)
    }

    /// The part of `opening` on the stretch `span` of its wall side, measured from the
    /// start of the stretch; `nil` when nothing of it is there.
    static func part(of opening: FaceOpening, on span: SurfaceSpan) -> FaceOpening? {
        let rect = opening.rect
        let lower = Swift.max(rect.minX, span.lower)
        let upper = Swift.min(rect.maxX, span.upper)
        let isWhole = lower <= rect.minX && upper >= rect.maxX
        guard upper > lower, isWhole || upper - lower >= minimumOpeningPart else { return nil }
        var part = opening
        part.rect.minX = lower - span.lower
        part.rect.maxX = Swift.min(upper - span.lower, span.length)
        return part
    }

    // MARK: Rooms without walls

    /// The outline edges of `rooms` as faces of the assumed `height`, by room id. Edge
    /// `index` runs from corner `index` to the next one; edges without a length are left
    /// out but keep their index. Features are attached by position, whatever wall they
    /// name.
    static func roomEdgeFaces(
        rooms: [MeasuredRoom],
        height: Double,
        features: [MeasuredFeature]
    ) -> [UUID: [WallFaceMeasurement]] {
        let edgeCount = rooms.reduce(0) { $0 + $1.corners.count }
        let attached = edgeCount * features.count <= maximumPairChecks ? features : []
        var faces: [UUID: [WallFaceMeasurement]] = [:]
        for room in rooms {
            faces[room.id] = room.corners.indices.compactMap { index in
                edgeFace(of: room, index: index, height: height, features: attached)
            }
        }
        return faces
    }

    private static func edgeFace(
        of room: MeasuredRoom,
        index: Int,
        height: Double,
        features: [MeasuredFeature]
    ) -> WallFaceMeasurement? {
        let next = (index + 1) % room.corners.count
        guard let line = FaceLine(from: room.corners[index], to: room.corners[next]) else { return nil }
        let openings = features
            .filter { line.isAccompanied(by: $0.line) }
            .compactMap { opening(of: $0, on: line, height: height) }
        return WallFaceMeasurement(
            face: .roomEdge(roomID: room.id, index: index),
            roomID: room.id,
            start: line.start,
            end: line.end,
            length: line.length,
            height: height,
            isHeightAssumed: true,
            openings: Array(openings.prefix(maximumOpeningsPerFace))
        )
    }
}

import Foundation

/// A stretch along which two room outlines run beside each other, seen along an edge of
/// the first outline: `low` is where that edge comes to it, `high` where it leaves it.
struct PlanSharedBorder: Equatable, Sendable {
    /// The edge of the first outline, by the index of its first corner.
    var edge: Int
    /// The edge of the second outline, which runs the other way.
    var otherEdge: Int
    var low: PlanPoint
    var high: PlanPoint
    /// The same two places on the second outline: the same points when the rooms touch, a
    /// wall's thickness away when each room has its own copy of the partition.
    var otherLow: PlanPoint
    var otherHigh: PlanPoint

    var length: Double { PlanGeometry.distance(low, high) }
}

// Joining two room outlines along their shared border.
extension PlanTopology {
    /// Largest distance (metres) between the ends of two shared stretches that are one border
    /// going round a corner: the diagonal of the largest gap between two wall copies.
    static let borderCornerGap: Double = FloorPlanMapper.duplicateFeatureLineDistance * 1.5
    /// A wall has to run along at least this much (metres) of a border to separate the rooms.
    static let minimumSeparation: Double = PlanEditLimits.wallLengthRange.lowerBound

    // MARK: Shared border

    /// Every stretch along which the two outlines face each other at most
    /// `FloorPlanMapper.duplicateFeatureLineDistance` apart, in the order of the first
    /// outline. Both outlines must run the same way round.
    static func sharedBorders(of polygon: [PlanPoint], and other: [PlanPoint]) -> [PlanSharedBorder] {
        let otherEdges = edges(of: other)
        return edges(of: polygon).enumerated().flatMap { index, edge -> [PlanSharedBorder] in
            guard let direction = PlanGeometry.direction(from: edge.start, to: edge.end) else { return [] }
            return otherEdges.enumerated()
                .compactMap { otherIndex, otherEdge in
                    sharedBorder(edge, index, direction: direction, otherEdge, otherIndex)
                }
                .sorted { PlanGeometry.dot($0.low - $1.low, direction) < 0 }
        }
    }

    private static func sharedBorder(
        _ edge: PlanOutlineEdge,
        _ index: Int,
        direction: PlanPoint,
        _ other: PlanOutlineEdge,
        _ otherIndex: Int
    ) -> PlanSharedBorder? {
        guard let otherDirection = PlanGeometry.direction(from: other.start, to: other.end),
              PlanGeometry.dot(direction, otherDirection) < -FloorPlanMapper.parallelDotThreshold
        else { return nil }
        // Along `edge`, the other edge comes from its end and goes to its start.
        let otherFrom = PlanGeometry.dot(other.end - edge.start, direction)
        let otherTo = PlanGeometry.dot(other.start - edge.start, direction)
        let low = Swift.max(0, otherFrom)
        let high = Swift.min(edge.length, otherTo)
        guard high - low > PlanEditLimits.joinTolerance else { return nil }
        func onOther(_ offset: Double) -> PlanPoint {
            PlanGeometry.point(atFraction: (offset - otherFrom) / (otherTo - otherFrom), from: other.end, to: other.start)
        }
        let border = PlanSharedBorder(
            edge: index, otherEdge: otherIndex,
            low: edge.start + direction * low, high: edge.start + direction * high,
            otherLow: onOther(low), otherHigh: onOther(high)
        )
        let gap = Swift.max(
            PlanGeometry.distance(border.low, border.otherLow), PlanGeometry.distance(border.high, border.otherHigh)
        )
        return gap <= FloorPlanMapper.duplicateFeatureLineDistance + motionNoise ? border : nil
    }

    /// Whether a wall of the plan runs along the border of the two outlines.
    func hasWall(between polygon: [PlanPoint], and other: [PlanPoint]) -> Bool {
        let borders = PlanTopology.sharedBorders(of: polygon, and: PlanTopology.turned(other, like: polygon))
        return borders.contains { border in
            let line = PlanOutlineEdge(start: border.low, end: border.high)
            return plan.walls.contains { wall in
                guard let overlap = PlanTopology.overlap(of: wall, with: line) else { return false }
                return overlap.lineDistance <= FloorPlanMapper.duplicateFeatureLineDistance
                    && overlap.length > PlanTopology.minimumSeparation
            }
        }
    }

    // MARK: Joining

    /// The outline with its corners in the order that runs the same way round as `model`.
    private static func turned(_ polygon: [PlanPoint], like model: [PlanPoint]) -> [PlanPoint] {
        let turnsAlike = PlanGeometry.signedArea(of: polygon) * PlanGeometry.signedArea(of: model) >= 0
        return turnsAlike ? polygon : Array(polygon.reversed())
    }

    /// The outline around both rooms, or `nil` when they share no border or do not form one
    /// simple outline (one lies around the other). Whether a wall still separates the rooms
    /// is not checked here (`hasWall(between:and:)`).
    ///
    /// A gap between the outlines is bridged with short edges at both ends of the border.
    /// `self` is the plan without the deleted walls: corners at the ends of the border stay
    /// only where one of its walls ends.
    func mergedOutline(of polygon: [PlanPoint], with other: [PlanPoint]) -> [PlanPoint]? {
        guard polygon.count >= 3, other.count >= 3 else { return nil }
        let second = PlanTopology.turned(other, like: polygon)
        let borders = PlanTopology.sharedBorders(of: polygon, and: second)
        guard !borders.isEmpty,
              let border = PlanTopology.longestRun(of: borders),
              let first = border.first, let last = border.last
        else { return nil }

        // Round the first outline from the end of the border to its beginning, across to the
        // second one, round that, and back.
        let outline = PlanTopology.joining(
            PlanTopology.corners(of: polygon, afterEdge: last.edge, untilEdge: first.edge),
            PlanTopology.corners(of: second, afterEdge: first.otherEdge, untilEdge: last.otherEdge),
            crossing: [first.low, first.otherLow],
            returning: [last.otherHigh, last.high]
        )
        let merged = withoutIdleCorners(outline, near: [first.low, first.otherLow, last.high, last.otherHigh])
        let separateArea = PlanGeometry.area(of: polygon) + PlanGeometry.area(of: second)
        // The parts may only lose the sliver between corners that were joined.
        let allowedLoss = PlanEditLimits.joinTolerance * border.reduce(0) { $0 + $1.length }
        guard PlanGeometry.area(of: merged) >= separateArea - allowedLoss, PlanEditGeometry.isSimple(merged) else {
            return nil
        }
        return merged
    }

    /// The borders that follow each other around corners, as one run; the longest run when
    /// there are several. `nil` when they go all the way round.
    private static func longestRun(of borders: [PlanSharedBorder]) -> [PlanSharedBorder]? {
        guard borders.count > 1 else { return borders }
        func isBreak(after index: Int) -> Bool {
            let current = borders[index]
            let next = borders[(index + 1) % borders.count]
            return PlanGeometry.distance(current.high, next.low) > borderCornerGap
                || PlanGeometry.distance(current.otherHigh, next.otherLow) > borderCornerGap
        }
        guard let lastBreak = borders.indices.last(where: { isBreak(after: $0) }) else { return nil }
        var runs: [[PlanSharedBorder]] = []
        var run: [PlanSharedBorder] = []
        for step in 1...borders.count {
            let index = (lastBreak + step) % borders.count
            run.append(borders[index])
            if isBreak(after: index) {
                runs.append(run)
                run = []
            }
        }
        func length(_ run: [PlanSharedBorder]) -> Double { run.reduce(0) { $0 + $1.length } }
        return runs.max { length($0) < length($1) }
    }

    /// The corners from the end of one edge round to the start of another; all corners when
    /// both are the same edge.
    private static func corners(of polygon: [PlanPoint], afterEdge first: Int, untilEdge last: Int) -> [PlanPoint] {
        let count = polygon.count
        let steps = (last - first - 1 + 2 * count) % count
        return (0...steps).map { polygon[(first + 1 + $0) % count] }
    }

    /// A corner of the outline being joined. Where two lie on each other, the higher rank stays.
    private struct RankedCorner {
        var point: PlanPoint
        /// 2: corner of the kept room, 1: of the other room, 0: end of a border.
        var rank: Int
    }

    private static func joining(
        _ kept: [PlanPoint],
        _ other: [PlanPoint],
        crossing: [PlanPoint],
        returning: [PlanPoint]
    ) -> [PlanPoint] {
        var outline: [RankedCorner] = kept.map { RankedCorner(point: $0, rank: 2) }
        outline += crossing.map { RankedCorner(point: $0, rank: 0) }
        outline += other.map { RankedCorner(point: $0, rank: 1) }
        outline += returning.map { RankedCorner(point: $0, rank: 0) }

        /// The first corner that lies on the one after it and does not outrank it, or the other
        /// way round. Corners of one room are never joined.
        func surplusCorner() -> Int? {
            for index in outline.indices {
                let next = (index + 1) % outline.count
                let current = outline[index]
                let following = outline[next]
                if current.rank == following.rank, current.rank > 0 { continue }
                guard isJoined(current.point, following.point) else { continue }
                return current.rank < following.rank ? index : next
            }
            return nil
        }
        while outline.count > 3, let index = surplusCorner() {
            outline.remove(at: index)
        }
        return outline.map(\.point)
    }

    /// The outline without the corners near `places` that lie on a straight line between their
    /// neighbours. A corner where a wall ends stays, because it has to follow that wall.
    private func withoutIdleCorners(_ outline: [PlanPoint], near places: [PlanPoint]) -> [PlanPoint] {
        var result = outline
        var index = 0
        while index < result.count, result.count > 3 {
            let corner = result[index]
            let previous = result[(index + result.count - 1) % result.count]
            let next = result[(index + 1) % result.count]
            let isAtBorder = places.contains { PlanTopology.isJoined($0, corner) }
            let isStraight = PlanGeometry.closestPoint(to: corner, onSegmentFrom: previous, to: next).distance
                <= PlanTopology.straightTolerance
            if isAtBorder, isStraight, joint(at: corner).ends.isEmpty {
                result.remove(at: index)
            } else {
                index += 1
            }
        }
        return result
    }

    /// A corner at most this far (metres) from the line between its neighbours is none.
    private static let straightTolerance: Double = 1e-6
}

import Foundation

// How much of a room's outline has no wall in the scan.
extension SurfaceAreaEngine {
    /// A face stands on an outline edge when it is at most this far (metres) beside it:
    /// half of a thick wall plus scan drift.
    static let outlineFaceDistance: Double = 0.5
    /// Smallest dot product of the directions of an edge and a face standing on it (about
    /// 37 degrees), so a curved outline still matches the straight walls along it.
    static let outlineParallelDot: Double = 0.8
    /// Shorter stretches (metres) without a wall are ignored: at a corner two walls may
    /// each end `uncoveredTolerance` early.
    static let minimumMissingWallLength: Double = 2 * uncoveredTolerance
    /// The missing length is reported only above this share of the perimeter.
    static let minimumMissingWallShare: Double = 0.1

    /// Metres of the outline of `room` along which none of its wall `faces` stands; 0 when
    /// that is not significant.
    static func missingWallLength(of room: MeasuredRoom, faces: [WallFaceMeasurement]) -> Double {
        guard room.perimeter > 0, !faces.isEmpty,
              faces.count * room.corners.count <= maximumPairChecks
        else { return 0 }
        let lines = faces.map { FaceLine(from: $0.start, to: $0.end) }
        var isStanding = [Bool](repeating: false, count: faces.count)
        // Positions along the whole outline, starting at its first corner.
        var covered: [SurfaceSpan] = []
        var walked = 0.0
        for index in room.corners.indices {
            let next = room.corners[(index + 1) % room.corners.count]
            guard let edge = FaceLine(from: room.corners[index], to: next) else { continue }
            for (faceIndex, faceLine) in lines.enumerated() {
                guard let line = faceLine, let part = standingPart(of: edge, along: line) else { continue }
                isStanding[faceIndex] = true
                covered.append(SurfaceSpan(lower: walked + part.lower, upper: walked + part.upper))
            }
            walked += edge.length
        }

        // A wall that names the room but was scanned far outside its outline is counted for
        // the room, so it is not missing.
        var distantLength = 0.0
        for (faceIndex, faceLine) in lines.enumerated() where !isStanding[faceIndex] {
            guard let line = faceLine, !PlanGeometry.contains(line.midpoint, in: room.corners) else { continue }
            distantLength += line.length
        }

        let missing = uncoveredLength(of: walked, covered: covered) - distantLength
        guard missing.isFinite, missing > minimumMissingWallLength,
              missing > room.perimeter * minimumMissingWallShare
        else { return 0 }
        return missing
    }

    /// The part of `edge`, in metres from its start, that the face on `line` stands on.
    private static func standingPart(of edge: FaceLine, along line: FaceLine) -> SurfaceSpan? {
        guard abs(PlanGeometry.dot(edge.direction, line.direction)) >= outlineParallelDot,
              let beside = shares(
                  from: line.position(of: edge.start), to: line.position(of: edge.end),
                  within: 0...line.length
              ),
              let near = shares(
                  from: line.offset(of: edge.start), to: line.offset(of: edge.end),
                  within: -outlineFaceDistance...outlineFaceDistance
              )
        else { return nil }
        let lower = Swift.max(beside.lower, near.lower) * edge.length
        let upper = Swift.min(beside.upper, near.upper) * edge.length
        return upper > lower ? SurfaceSpan(lower: lower, upper: upper) : nil
    }

    /// Where (0 to 1) a value going evenly from `first` to `last` is inside `range`; may be
    /// empty or reversed.
    private static func shares(
        from first: Double,
        to last: Double,
        within range: ClosedRange<Double>
    ) -> SurfaceSpan? {
        let change = last - first
        guard abs(change) > 1e-12 else {
            return range.contains(first) ? SurfaceSpan(lower: 0, upper: 1) : nil
        }
        let atLower = (range.lowerBound - first) / change
        let atUpper = (range.upperBound - first) / change
        return SurfaceSpan(
            lower: Swift.max(0, Swift.min(atLower, atUpper)),
            upper: Swift.min(1, Swift.max(atLower, atUpper))
        )
    }

    /// Sum of the long gaps between the `covered` parts of a closed outline.
    private static func uncoveredLength(of outline: Double, covered: [SurfaceSpan]) -> Double {
        let sorted = covered.sorted { $0.lower < $1.lower }
        guard let first = sorted.first else { return outline }
        var gaps: [Double] = []
        var reached = first.upper
        for span in sorted.dropFirst() {
            if span.lower > reached { gaps.append(span.lower - reached) }
            reached = Swift.max(reached, span.upper)
        }
        // The outline is closed: what is left at its end continues at its start.
        gaps.append(Swift.max(0, outline - reached) + first.lower)
        return gaps.filter { $0 > minimumMissingWallLength }.reduce(0, +)
    }
}

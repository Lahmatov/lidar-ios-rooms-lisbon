import Foundation

// Which part of a wall side lies beside which room.
extension SurfaceAreaEngine {
    /// How far (metres) beyond the wall's surface a side is probed for a room.
    static let probeClearance: Double = 0.05
    /// Added to both probe distances (metres), so an outline drawn exactly on the probe line
    /// counts as beside the wall whatever the rounding.
    static let probeMargin: Double = 1e-6
    /// A second probe line this far (metres) beyond the surface. It bridges places where
    /// the outline drifted away from the wall, and rejects outlines that only stick out
    /// through the wall.
    static let deepProbeClearance: Double = 0.25
    /// Share of a stretch that the deep probe line must confirm.
    static let minimumDeepShare: Double = 0.5
    /// Longest piece of a side (metres) without a room that still goes to its neighbours:
    /// the thickness of the wall that ends there, or scan drift.
    static let uncoveredTolerance: Double = 0.3
    /// Stretches shorter than this (metres) are slivers of a neighbouring outline, no
    /// wall of that room. On a very short wall half of its length counts instead.
    static let minimumStretchLength: Double = 0.2
    /// Most outline spans looked at for one side (the longest ones). A real side has a
    /// few; every probe interval is compared with all of them.
    static let maximumSpansPerSide = 32

    /// A part of a wall side, measured from the wall's start, and the index of the
    /// measured room beside it.
    struct RoomStretch {
        var room: Int
        var span: SurfaceSpan
    }

    /// The stretches of `side` that lie beside a room, in order along the wall and without
    /// overlap; empty when the side sees no room.
    ///
    /// The line just beyond the wall's surface is cut where room outlines cross it, and each
    /// piece belongs to the room around it: the wall's own room when several outlines
    /// overlap there, else the first in plan order. Short pieces without a room go to the
    /// neighbouring stretch (split at the middle between two rooms); longer ones are
    /// beside no room and are left out.
    static func roomStretches(
        beside measured: MeasuredWall,
        side: WallSide,
        ownRoom: Int?,
        rooms: [MeasuredRoom]
    ) -> [RoomStretch] {
        let length = measured.line.length
        let seen = outlineSpans(beside: measured, side: side, rooms: rooms)
        let stretches = joiningSameRoom(assigned(seen, ownRoom: ownRoom))
        let minimum = Swift.min(minimumStretchLength, length / 2)
        let kept = stretches.filter { $0.span.length >= minimum }
        return closingGaps(joiningSameRoom(kept), length: length)
    }

    // MARK: Probing

    /// The parts of the side where each room's outline is just beyond the surface. Spans
    /// of one room may overlap.
    private static func outlineSpans(
        beside measured: MeasuredWall,
        side: WallSide,
        rooms: [MeasuredRoom]
    ) -> [RoomStretch] {
        let thickness = measured.wall.thickness.isFinite ? Swift.max(0, measured.wall.thickness) : 0
        let direction: Double = side == .right ? 1 : -1
        let nearOffset: Double = direction * (thickness / 2 + probeClearance + probeMargin)
        let deepOffset: Double = direction * (thickness / 2 + deepProbeClearance + probeMargin)
        var seen: [RoomStretch] = []
        for (index, room) in rooms.enumerated() {
            let near = insideSpans(of: room.corners, along: measured.line, atOffset: nearOffset)
            guard !near.isEmpty else { continue }
            let deep = insideSpans(of: room.corners, along: measured.line, atOffset: deepOffset)
            let confirmed = confirmedSpans(near, by: deep)
            guard !confirmed.isEmpty else { continue }
            seen += (confirmed + deep).map { RoomStretch(room: index, span: $0) }
        }
        guard seen.count > maximumSpansPerSide else { return seen }
        let longestFirst = seen.sorted { first, second in
            if first.span.length != second.span.length { return first.span.length > second.span.length }
            if first.room != second.room { return first.room < second.room }
            return first.span.lower < second.span.lower
        }
        return Array(longestFirst.prefix(maximumSpansPerSide))
    }

    /// The spans of `near` that `deep` covers to at least `minimumDeepShare`. Each list must
    /// be in order and without overlap; both are walked once, so an outline with
    /// thousands of corners stays cheap.
    static func confirmedSpans(_ near: [SurfaceSpan], by deep: [SurfaceSpan]) -> [SurfaceSpan] {
        var confirmed: [SurfaceSpan] = []
        var firstDeep = 0
        for span in near {
            while firstDeep < deep.count, deep[firstDeep].upper <= span.lower { firstDeep += 1 }
            var shared = 0.0
            var index = firstDeep
            while index < deep.count, deep[index].lower < span.upper {
                shared += deep[index].clipped(to: span).length
                index += 1
            }
            // Only the last one can reach into the next span.
            firstDeep = Swift.max(firstDeep, index - 1)
            if shared >= span.length * minimumDeepShare { confirmed.append(span) }
        }
        return confirmed
    }

    /// The parts of the line parallel to `line`, `offset` metres beside it (positive to the
    /// right), that lie inside the outline `corners` (even-odd rule), in order and without overlap.
    private static func insideSpans(
        of corners: [PlanPoint],
        along line: FaceLine,
        atOffset offset: Double
    ) -> [SurfaceSpan] {
        guard corners.count >= 3, var previous = corners.last else { return [] }
        var previousDistance: Double = line.offset(of: previous) - offset
        var crossings: [Double] = []
        for current in corners {
            let distance: Double = line.offset(of: current) - offset
            if (distance > 0) != (previousDistance > 0) {
                let share: Double = previousDistance / (previousDistance - distance)
                let from = line.position(of: previous)
                let to = line.position(of: current)
                crossings.append(from + (to - from) * share)
            }
            previous = current
            previousDistance = distance
        }
        crossings.sort()
        let whole = SurfaceSpan(lower: 0, upper: line.length)
        // An outline is closed, so it is entered and left in pairs.
        return stride(from: 1, to: crossings.count, by: 2)
            .map { SurfaceSpan(lower: crossings[$0 - 1], upper: crossings[$0]).clipped(to: whole) }
            .filter { $0.length > 0 }
    }

    /// Cuts the side at every end of a span and gives each piece to one room.
    private static func assigned(_ seen: [RoomStretch], ownRoom: Int?) -> [RoomStretch] {
        var ends = Set<Double>()
        for stretch in seen {
            ends.insert(stretch.span.lower)
            ends.insert(stretch.span.upper)
        }
        let cuts = ends.sorted()
        var pieces: [RoomStretch] = []
        for (lower, upper) in zip(cuts, cuts.dropFirst()) {
            let middle = (lower + upper) / 2
            let beside = seen.filter { $0.span.lower <= middle && middle <= $0.span.upper }.map { $0.room }
            guard var room = beside.min() else { continue }
            if let ownRoom, beside.contains(ownRoom) { room = ownRoom }
            pieces.append(RoomStretch(room: room, span: SurfaceSpan(lower: lower, upper: upper)))
        }
        return pieces
    }

    // MARK: Gaps

    /// Neighbouring stretches of the same room become one when the gap is small.
    private static func joiningSameRoom(_ stretches: [RoomStretch]) -> [RoomStretch] {
        var joined: [RoomStretch] = []
        for stretch in stretches {
            if let last = joined.last, last.room == stretch.room,
               stretch.span.lower - last.span.upper <= uncoveredTolerance {
                joined[joined.count - 1].span.upper = stretch.span.upper
            } else {
                joined.append(stretch)
            }
        }
        return joined
    }

    /// Extends the stretches over the small gaps between two rooms and at the wall's ends.
    private static func closingGaps(_ stretches: [RoomStretch], length: Double) -> [RoomStretch] {
        guard let first = stretches.first, let last = stretches.last else { return [] }
        var closed = stretches
        if first.span.lower <= uncoveredTolerance {
            closed[0].span.lower = 0
        }
        if length - last.span.upper <= uncoveredTolerance {
            closed[closed.count - 1].span.upper = length
        }
        for index in closed.indices.dropFirst() {
            let lower = closed[index - 1].span.upper
            let upper = closed[index].span.lower
            guard upper > lower, upper - lower <= uncoveredTolerance else { continue }
            let middle = (lower + upper) / 2
            closed[index - 1].span.upper = middle
            closed[index].span.lower = middle
        }
        return closed
    }
}

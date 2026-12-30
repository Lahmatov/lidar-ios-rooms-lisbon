import Foundation

// Which sides of which walls are finishable faces, and of which room.
extension SurfaceAreaEngine {
    /// Twin walls hide a whole side that sees no room when together they run along more
    /// than this share of it. A side beside rooms loses exactly the parts they cover.
    static let twinOverlapShare: Double = 0.5
    /// Two walls whose lines are at most this far apart (metres) lie on each other, so
    /// their position does not say which one is on which side of the partition.
    static let coincidentLineDistance: Double = 0.01

    /// The rooms the two sides of a wall look into (`roomStretches`).
    struct WallView {
        /// The room `wall.roomID` names, when it exists.
        var ownRoom: Int?
        var left: [RoomStretch] = []
        var right: [RoomStretch] = []

        func stretches(on side: WallSide) -> [RoomStretch] {
            switch side {
            case .left: left
            case .right: right
            }
        }

        var seesNoRoom: Bool { left.isEmpty && right.isEmpty }
        var seesOwnRoom: Bool { isOwnRoom(on: .left) || isOwnRoom(on: .right) }

        /// The side that looks into the wall's own room; `nil` when none or both do.
        var ownedSide: WallSide? {
            let isOnLeft = isOwnRoom(on: .left)
            guard isOnLeft != isOwnRoom(on: .right) else { return nil }
            return isOnLeft ? .left : .right
        }

        private func isOwnRoom(on side: WallSide) -> Bool {
            guard let ownRoom else { return false }
            return stretches(on: side).contains { $0.room == ownRoom }
        }
    }

    /// One face to report: a stretch of a side and the room it belongs to.
    private struct FaceSide {
        var side: WallSide
        var room: Int?
        /// Measured from the wall's start.
        var span: SurfaceSpan
    }

    /// The faces of all walls: walls in plan order, left before right, then along the wall.
    /// A side that runs past several rooms has one face in each of them.
    static func wallFaces(
        walls: [MeasuredWall],
        rooms: [MeasuredRoom],
        openings: [UUID: [FaceOpening]]
    ) -> [WallFaceMeasurement] {
        let views = wallViews(walls: walls, rooms: rooms)
        let findsTwins = walls.count * walls.count <= maximumPairChecks
        var faces: [WallFaceMeasurement] = []
        for (index, measured) in walls.enumerated() {
            let hidden = findsTwins ? twinSpans(ofWallAt: index, walls: walls, views: views) : [:]
            for faceSide in faceSides(of: measured, view: views[index], hidden: hidden, rooms: rooms) {
                faces.append(wallFace(
                    faceSide, of: measured,
                    roomID: faceSide.room.map { rooms[$0].id },
                    openings: openings[measured.wall.id] ?? []
                ))
            }
        }
        return faces
    }

    /// The face of a stretch: its own line and length, and the openings measured from its
    /// start and clipped to it.
    private static func wallFace(
        _ faceSide: FaceSide,
        of measured: MeasuredWall,
        roomID: UUID?,
        openings: [FaceOpening]
    ) -> WallFaceMeasurement {
        let line = measured.line
        let span = faceSide.span
        let isWhole = span.lower <= 0 && span.upper >= line.length
        let start: PlanPoint = span.lower <= 0 ? line.start : line.start + line.direction * span.lower
        let end: PlanPoint = span.upper >= line.length ? line.end : line.start + line.direction * span.upper
        return WallFaceMeasurement(
            face: .wall(id: measured.wall.id, side: faceSide.side),
            roomID: roomID,
            start: start,
            end: end,
            length: isWhole ? line.length : span.length,
            height: measured.wall.height,
            openings: isWhole ? openings : openings.compactMap { part(of: $0, on: span) }
        )
    }

    /// The stretches that look into a room and are not inside a partition. A wall that sees
    /// no room at all still gets one face: towards the room it names, else in no room.
    private static func faceSides(
        of measured: MeasuredWall,
        view: WallView,
        hidden: [WallSide: [SurfaceSpan]],
        rooms: [MeasuredRoom]
    ) -> [FaceSide] {
        let whole = SurfaceSpan(lower: 0, upper: measured.line.length)
        var visible: [FaceSide] = []
        for side in WallSide.allCases {
            for stretch in view.stretches(on: side) {
                for part in visibleParts(of: stretch.span, twins: hidden[side] ?? []) {
                    visible.append(FaceSide(side: side, room: stretch.room, span: part))
                }
            }
        }
        guard visible.isEmpty else { return visible }
        guard let ownRoom = view.ownRoom else {
            return view.seesNoRoom ? [FaceSide(side: .right, room: nil, span: whole)] : []
        }
        // Both sides are inside a partition, or this wall repeats another one.
        guard !view.seesOwnRoom else { return [] }
        guard let center = rooms[ownRoom].center else {
            return view.seesNoRoom ? [FaceSide(side: .right, room: ownRoom, span: whole)] : []
        }
        let side: WallSide = measured.line.offset(of: center) >= 0 ? .right : .left
        guard view.stretches(on: side).isEmpty, !isHidden(whole, by: hidden[side]) else { return [] }
        return [FaceSide(side: side, room: ownRoom, span: whole)]
    }

    /// What is left of a stretch without the parts its twins run along: those are faces of
    /// the twins. The rules for small pieces are the ones of `roomStretches`: gaps between
    /// twins and ends up to `uncoveredTolerance` are drift and count as covered, and a
    /// covered sliver is ignored.
    private static func visibleParts(of span: SurfaceSpan, twins: [SurfaceSpan]) -> [SurfaceSpan] {
        let clipped = twins.map { $0.clipped(to: span) }.filter { $0.length > 0 }
        var joined: [SurfaceSpan] = []
        for twin in clipped.sorted(by: { $0.lower < $1.lower }) {
            if let last = joined.last, twin.lower - last.upper <= uncoveredTolerance {
                joined[joined.count - 1].upper = Swift.max(last.upper, twin.upper)
            } else {
                joined.append(twin)
            }
        }
        let minimum = Swift.min(minimumStretchLength, span.length / 2)
        let covered = joined.filter { $0.length >= minimum }
        guard !covered.isEmpty else { return [span] }

        var parts: [SurfaceSpan] = []
        var reached = span.lower
        for twin in covered {
            parts.append(SurfaceSpan(lower: reached, upper: twin.lower))
            reached = twin.upper
        }
        parts.append(SurfaceSpan(lower: reached, upper: span.upper))
        return parts.filter { $0.length > uncoveredTolerance }
    }

    private static func isHidden(_ span: SurfaceSpan, by twins: [SurfaceSpan]?) -> Bool {
        guard let twins else { return false }
        return SurfaceSpan.unionLength(twins.map { $0.clipped(to: span) }) > span.length * twinOverlapShare
    }

    // MARK: Rooms beside a wall

    private static func wallViews(walls: [MeasuredWall], rooms: [MeasuredRoom]) -> [WallView] {
        let indexByID = Dictionary(
            rooms.enumerated().map { ($0.element.id, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        let cornerCount = rooms.reduce(0) { $0 + $1.corners.count }
        let canProbe = walls.count * cornerCount <= maximumPairChecks
        return walls.map { measured in
            let ownRoom = measured.wall.roomID.flatMap { indexByID[$0] }
            guard canProbe else { return WallView(ownRoom: ownRoom) }
            return WallView(
                ownRoom: ownRoom,
                left: roomStretches(beside: measured, side: .left, ownRoom: ownRoom, rooms: rooms),
                right: roomStretches(beside: measured, side: .right, ownRoom: ownRoom, rooms: rooms)
            )
        }
    }

    // MARK: Partitions stored as two walls

    /// Where each side of a wall lies inside a partition, or repeats a side of another
    /// copy of the same wall: the stretches its twins run along, one per twin.
    private static func twinSpans(
        ofWallAt index: Int,
        walls: [MeasuredWall],
        views: [WallView]
    ) -> [WallSide: [SurfaceSpan]] {
        let line = walls[index].line
        var covered: [WallSide: [SurfaceSpan]] = [:]
        for other in walls.indices where other != index && line.isAccompanied(by: walls[other].line) {
            let span = line.overlap(with: walls[other].line)
            for side in WallSide.allCases
            where hidesSide(side, ofWallAt: index, twinAt: other, walls: walls, views: views) {
                covered[side, default: []].append(span)
            }
        }
        return covered
    }

    /// Whether the twin wall makes `side` of a wall no face of its own.
    private static func hidesSide(
        _ side: WallSide,
        ofWallAt index: Int,
        twinAt other: Int,
        walls: [MeasuredWall],
        views: [WallView]
    ) -> Bool {
        let line = walls[index].line
        let twin = walls[other].line
        // The same side of the partition, as the twin names it.
        let runsSameWay = PlanGeometry.dot(line.direction, twin.direction) > 0
        let twinSide = runsSameWay ? side : side.opposite
        let ownedSide = views[index].ownedSide
        let twinOwnedSide = views[other].ownedSide

        // Each copy names the room it was scanned from. That decides even when the scans
        // drifted and the copies lie on each other or have swapped places.
        if ownedSide == side, twinOwnedSide == twinSide.opposite { return false }
        if ownedSide == side.opposite, twinOwnedSide == twinSide, views[index].ownRoom != views[other].ownRoom {
            return true
        }

        let offset = line.offset(of: twin.midpoint)
        guard abs(offset) <= coincidentLineDistance else {
            // The twin lies beside this wall: the side facing it is inside the partition.
            return (offset > 0) == (side == .right)
        }
        // Copies on the same line: the side goes to the copy whose room is there, else to
        // the first one.
        let isOwned = ownedSide == side
        let isOwnedByTwin = twinOwnedSide == twinSide
        if isOwned != isOwnedByTwin { return isOwnedByTwin }
        return other < index
    }
}

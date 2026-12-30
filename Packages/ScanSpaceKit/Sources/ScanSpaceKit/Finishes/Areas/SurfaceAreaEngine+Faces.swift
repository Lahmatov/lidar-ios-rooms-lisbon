import Foundation

// Which sides of which walls are finishable faces, and of which room.
extension SurfaceAreaEngine {
    /// How far (metres) beyond the wall's surface a side is probed for a room.
    static let probeClearance: Double = 0.05
    /// Where along the wall a side is probed; the first place inside a room decides.
    static let probeFractions: [Double] = [0.5, 0.25, 0.75]
    /// Twin walls hide a side when together they run along more than this share of it.
    static let twinOverlapShare: Double = 0.5
    /// Two walls whose lines are at most this far apart (metres) lie on each other, so
    /// their position does not say which one is on which side of the partition.
    static let coincidentLineDistance: Double = 0.01

    /// The rooms the two sides of a wall look into, as indices of the measured rooms.
    struct WallView {
        /// The room `wall.roomID` names, when it exists.
        var ownRoom: Int?
        var left: Int?
        var right: Int?

        func room(on side: WallSide) -> Int? {
            switch side {
            case .left: left
            case .right: right
            }
        }

        var seesNoRoom: Bool { left == nil && right == nil }
        var seesOwnRoom: Bool { ownRoom != nil && (left == ownRoom || right == ownRoom) }

        /// The side that looks into the wall's own room; `nil` when none or both do.
        var ownedSide: WallSide? {
            guard let ownRoom, (left == ownRoom) != (right == ownRoom) else { return nil }
            return left == ownRoom ? .left : .right
        }
    }

    /// One face to report: a side and the room it belongs to.
    private struct FaceSide {
        var side: WallSide
        var room: Int?
    }

    /// The faces of all walls: walls in plan order, left before right.
    static func wallFaces(
        walls: [MeasuredWall],
        rooms: [MeasuredRoom],
        openings: [UUID: [FaceOpening]]
    ) -> [WallFaceMeasurement] {
        let views = wallViews(walls: walls, rooms: rooms)
        let findsTwins = walls.count * walls.count <= maximumPairChecks
        var faces: [WallFaceMeasurement] = []
        for (index, measured) in walls.enumerated() {
            let hidden: Set<WallSide> = findsTwins ? hiddenSides(ofWallAt: index, walls: walls, views: views) : []
            for faceSide in faceSides(of: measured, view: views[index], hidden: hidden, rooms: rooms) {
                faces.append(WallFaceMeasurement(
                    face: .wall(id: measured.wall.id, side: faceSide.side),
                    roomID: faceSide.room.map { rooms[$0].id },
                    start: measured.wall.start,
                    end: measured.wall.end,
                    length: measured.line.length,
                    height: measured.wall.height,
                    openings: openings[measured.wall.id] ?? []
                ))
            }
        }
        return faces
    }

    /// The sides that look into a room and are not inside a partition. A wall that sees
    /// no room at all still gets one face: towards the room it names, else in no room.
    private static func faceSides(
        of measured: MeasuredWall,
        view: WallView,
        hidden: Set<WallSide>,
        rooms: [MeasuredRoom]
    ) -> [FaceSide] {
        let visible: [FaceSide] = WallSide.allCases.compactMap { side in
            guard !hidden.contains(side), let room = view.room(on: side) else { return nil }
            return FaceSide(side: side, room: room)
        }
        guard visible.isEmpty else { return visible }
        guard let ownRoom = view.ownRoom else {
            return view.seesNoRoom ? [FaceSide(side: .right, room: nil)] : []
        }
        // Both sides are inside a partition, or this wall repeats another one.
        guard !view.seesOwnRoom else { return [] }
        guard let center = rooms[ownRoom].center else {
            return view.seesNoRoom ? [FaceSide(side: .right, room: ownRoom)] : []
        }
        let side: WallSide = measured.line.offset(of: center) >= 0 ? .right : .left
        guard view.room(on: side) == nil, !hidden.contains(side) else { return [] }
        return [FaceSide(side: side, room: ownRoom)]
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
            guard canProbe else { return WallView(ownRoom: ownRoom, left: nil, right: nil) }
            return WallView(
                ownRoom: ownRoom,
                left: roomIndex(beside: measured, side: .left, ownRoom: ownRoom, rooms: rooms),
                right: roomIndex(beside: measured, side: .right, ownRoom: ownRoom, rooms: rooms)
            )
        }
    }

    /// The room just beyond the wall's surface on `side`; the wall's own room when several
    /// outlines overlap there, else the first in plan order.
    private static func roomIndex(
        beside measured: MeasuredWall,
        side: WallSide,
        ownRoom: Int?,
        rooms: [MeasuredRoom]
    ) -> Int? {
        let thickness = measured.wall.thickness.isFinite ? Swift.max(0, measured.wall.thickness) : 0
        let normal = PlanGeometry.normal(of: measured.line.direction, side: side.swingSide)
        let shift = normal * (thickness / 2 + probeClearance)
        for fraction in probeFractions {
            let onWall = PlanGeometry.point(atFraction: fraction, from: measured.line.start, to: measured.line.end)
            let probe = onWall + shift
            if let ownRoom, PlanGeometry.contains(probe, in: rooms[ownRoom].corners) { return ownRoom }
            if let index = rooms.firstIndex(where: { PlanGeometry.contains(probe, in: $0.corners) }) {
                return index
            }
        }
        return nil
    }

    // MARK: Partitions stored as two walls

    /// The sides of a wall that lie inside a partition, or repeat a side of another copy
    /// of the same wall. The twins' stretches are added up, so a long wall with two rooms
    /// behind it is recognized as well.
    private static func hiddenSides(ofWallAt index: Int, walls: [MeasuredWall], views: [WallView]) -> Set<WallSide> {
        let line = walls[index].line
        var covered: [WallSide: [SurfaceSpan]] = [:]
        for other in walls.indices where other != index && line.isAccompanied(by: walls[other].line) {
            let span = line.overlap(with: walls[other].line)
            for side in WallSide.allCases
            where hidesSide(side, ofWallAt: index, twinAt: other, walls: walls, views: views) {
                covered[side, default: []].append(span)
            }
        }
        let limit: Double = line.length * twinOverlapShare
        return Set(covered.filter { SurfaceSpan.unionLength($0.value) > limit }.keys)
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

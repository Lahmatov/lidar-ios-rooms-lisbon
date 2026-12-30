import Foundation

/// Magnetic snapping of the item being dragged, in plan metres. Pure and deterministic.
///
/// Usage: build a `Context` once when a drag begins (walls, room outlines and the other
/// items' footprints), then call `snap(position:rotationDegrees:itemSize:context:settings:)`
/// on every drag tick.
///
/// Rules:
/// - An item edge within the threshold of a parallel (within `parallelToleranceDegrees`)
///   room outline edge or interior wall face snaps flush to it (`.wall` guide along the
///   wall). The item must lie alongside the wall (their extents along it overlap).
/// - An item edge or centre within the threshold of the edge or centre line of a parallel
///   item nearby (`itemReachMeters`) snaps in line with it (`.itemEdge` / `.itemCenter`
///   guide spanning both items).
/// - At most one snap per item axis (width and depth); the smallest move wins, a wall
///   beats an item on a tie. No snap ever moves the item further than the threshold.
/// - Non-finite input, a non-positive size or switched-off snapping return the input
///   unchanged without guides. Rotation is never changed (that is `RotationSnap`).
public enum LayoutSnapEngine {
    /// How far (degrees) an item edge may be turned from a wall or another item and
    /// still snap to it.
    public static let parallelToleranceDegrees: Double = 5
    /// Items snap in line only with items at most this far away (metres, measured across
    /// the snapping line), so an item in the far corner of the flat does not pull.
    public static let itemReachMeters: Double = 1.5
    /// Interior wall faces lie at most this far (metres) from the wall's reference line.
    public static let maximumWallHalfThickness: Double = 0.25
    /// Moves differing by less than this (metres) count as a tie.
    static let tieTolerance: Double = 1e-9
    static let epsilon: Double = 1e-9

    // MARK: Context

    /// A straight line an item edge can lie flush against: a room outline edge, or one
    /// face of an interior wall.
    public struct WallFace: Hashable, Sendable {
        public var start: PlanPoint
        public var end: PlanPoint
        /// Unit normal of the side items stand on (into the room for an outline edge);
        /// `nil` when items may stand on either side.
        public var standingSide: PlanPoint?

        public init(start: PlanPoint, end: PlanPoint, standingSide: PlanPoint? = nil) {
            self.start = start
            self.end = end
            self.standingSide = standingSide
        }
    }

    /// The footprint of another item, as snapping sees it.
    public struct ItemFootprint: Hashable, Sendable {
        public var id: UUID
        public var center: PlanPoint
        /// Unit vector of the item's width axis in the plan.
        public var widthAxis: PlanPoint
        /// Unit vector of the item's depth axis in the plan.
        public var depthAxis: PlanPoint
        public var halfWidth: Double
        public var halfDepth: Double

        /// `nil` for non-finite values or a non-positive size.
        public init?(id: UUID, center: PlanPoint, widthMeters: Double, depthMeters: Double, rotationDegrees: Double) {
            let values = [center.x, center.z, widthMeters, depthMeters, rotationDegrees]
            guard values.allSatisfy(\.isFinite), widthMeters > 0, depthMeters > 0 else { return nil }
            let radians = rotationDegrees * .pi / 180
            self.id = id
            self.center = center
            self.widthAxis = PlanGeometry.widthAxis(rotationRadians: radians)
            self.depthAxis = PlanGeometry.depthAxis(rotationRadians: radians)
            self.halfWidth = widthMeters / 2
            self.halfDepth = depthMeters / 2
        }

        public init?(_ resolved: ResolvedPlacement) {
            self.init(
                id: resolved.id,
                center: resolved.placement.position,
                widthMeters: resolved.item.widthMeters,
                depthMeters: resolved.item.depthMeters,
                rotationDegrees: resolved.placement.rotationDegrees
            )
        }

        /// Half the item's extent along the unit vector `direction`.
        func halfExtent(along direction: PlanPoint) -> Double {
            let alongWidth: Double = halfWidth * abs(PlanGeometry.dot(widthAxis, direction))
            let alongDepth: Double = halfDepth * abs(PlanGeometry.dot(depthAxis, direction))
            return alongWidth + alongDepth
        }
    }

    /// Everything snapping looks at during one gesture; build it once at `beginDrag`.
    public struct Context: Hashable, Sendable {
        public var wallFaces: [WallFace]
        /// The other items (never the one being dragged).
        public var items: [ItemFootprint]

        public init(wallFaces: [WallFace] = [], items: [ItemFootprint] = []) {
            self.wallFaces = wallFaces
            self.items = items
        }

        /// The plan's room outline edges and interior wall faces, and the footprints of
        /// `others` (unusable ones are left out).
        public init(plan: FloorPlan, others: [ResolvedPlacement]) {
            let items = others.compactMap { LayoutSnapEngine.ItemFootprint($0) }
            self.init(wallFaces: LayoutSnapEngine.wallFaces(in: plan), items: items)
        }

        public static let empty = Context()
    }

    /// The lines walls offer for snapping and wall distances: every edge of every usable
    /// room outline (the usable floor; only items inside the room stand at it, so an item
    /// does not snap to the far side of a partition), plus both faces of each wall that is
    /// not part of an outline (offset by half its thickness, at most
    /// `maximumWallHalfThickness`).
    public static func wallFaces(in plan: FloorPlan) -> [WallFace] {
        var faces: [WallFace] = []
        for room in plan.rooms where ValidatorGeometry.isUsable(room.polygon) {
            let polygon = room.polygon
            // The inside is to the left of every edge (`(-dz, dx)`) for a positive area.
            let inward: Double = PlanGeometry.signedArea(of: polygon) > 0 ? 1 : -1
            for index in polygon.indices {
                let start = polygon[index]
                let end = polygon[(index + 1) % polygon.count]
                guard LayoutValidatorContext.isUsableSpan(from: start, to: end),
                      let direction = PlanGeometry.direction(from: start, to: end)
                else { continue }
                let side = PlanPoint(x: -direction.z, z: direction.x) * inward
                faces.append(WallFace(start: start, end: end, standingSide: side))
            }
        }
        let rooms = LayoutValidatorContext.makeRooms(plan, labels: [:])
        for wall in plan.walls where LayoutValidatorContext.isUsableSpan(from: wall.start, to: wall.end) {
            guard !LayoutValidatorContext.isBoundaryWall(wall, rooms: rooms),
                  let direction = PlanGeometry.direction(from: wall.start, to: wall.end)
            else { continue }
            let normal = PlanPoint(x: -direction.z, z: direction.x)
            let thickness: Double = wall.thickness.isFinite ? wall.thickness : 0
            let halfThickness: Double = Swift.min(Swift.max(thickness / 2, 0), maximumWallHalfThickness)
            for side in [normal, normal * -1] {
                let offset = side * halfThickness
                faces.append(WallFace(start: wall.start + offset, end: wall.end + offset, standingSide: side))
            }
        }
        return faces
    }

    // MARK: Snapping

    /// `position` moved by at most `settings.thresholdMeters` per item axis so an edge
    /// lies flush with a wall or in line with another item, and the guides to draw.
    public static func snap(
        position: PlanPoint,
        rotationDegrees: Double,
        itemSize: SIMD2<Double>,
        context: Context,
        settings: LayoutSnapSettings
    ) -> (position: PlanPoint, guides: [SnapGuide]) {
        let unchanged: (position: PlanPoint, guides: [SnapGuide]) = (position, [])
        let normalized = settings.normalized()
        guard normalized.isSnappingEnabled,
              let frame = Frame(center: position, rotationDegrees: rotationDegrees, size: itemSize)
        else { return unchanged }
        let threshold = normalized.thresholdMeters

        var best: [Axis: Candidate] = [:]
        func consider(_ candidate: Candidate) {
            if candidate.isBetter(than: best[candidate.axis]) { best[candidate.axis] = candidate }
        }
        for axis in Axis.allCases {
            if normalized.snapsToWalls {
                for face in context.wallFaces {
                    if let candidate = wallCandidate(face, frame: frame, axis: axis, threshold: threshold) {
                        consider(candidate)
                    }
                }
            }
            if normalized.snapsToItems {
                for other in context.items {
                    itemCandidates(other, frame: frame, axis: axis, threshold: threshold).forEach(consider)
                }
            }
        }
        guard !best.isEmpty else { return unchanged }

        let widthShift = best[.width]?.shift ?? 0
        let depthShift = best[.depth]?.shift ?? 0
        let snappedCenter = position + frame.widthAxis * widthShift + frame.depthAxis * depthShift
        guard ValidatorGeometry.isFinite(snappedCenter) else { return unchanged }
        let snappedFrame = frame.moved(to: snappedCenter)
        let guides = Axis.allCases.compactMap { axis in best[axis].map { guide(for: $0, frame: snappedFrame) } }
        return (snappedCenter, guides)
    }

    // MARK: Internals

    enum Axis: CaseIterable {
        /// Moving along the item's width axis (its left and right edges snap).
        case width
        /// Moving along the item's depth axis (its front and back edges snap).
        case depth

        var other: Axis { self == .width ? .depth : .width }
    }

    /// The dragged item at one position.
    struct Frame {
        let center: PlanPoint
        let widthAxis: PlanPoint
        let depthAxis: PlanPoint
        let halfWidth: Double
        let halfDepth: Double

        init?(center: PlanPoint, rotationDegrees: Double, size: SIMD2<Double>) {
            let values = [center.x, center.z, rotationDegrees, size.x, size.y]
            guard values.allSatisfy(\.isFinite), size.x > 0, size.y > 0 else { return nil }
            let radians = rotationDegrees * .pi / 180
            self.init(
                center: center,
                widthAxis: PlanGeometry.widthAxis(rotationRadians: radians),
                depthAxis: PlanGeometry.depthAxis(rotationRadians: radians),
                halfWidth: size.x / 2,
                halfDepth: size.y / 2
            )
        }

        init(center: PlanPoint, widthAxis: PlanPoint, depthAxis: PlanPoint, halfWidth: Double, halfDepth: Double) {
            self.center = center
            self.widthAxis = widthAxis
            self.depthAxis = depthAxis
            self.halfWidth = halfWidth
            self.halfDepth = halfDepth
        }

        func moved(to center: PlanPoint) -> Frame {
            Frame(center: center, widthAxis: widthAxis, depthAxis: depthAxis, halfWidth: halfWidth, halfDepth: halfDepth)
        }

        func vector(_ axis: Axis) -> PlanPoint { axis == .width ? widthAxis : depthAxis }

        func halfSize(_ axis: Axis) -> Double { axis == .width ? halfWidth : halfDepth }

        /// Half the item's extent along the unit vector `direction`.
        func halfExtent(along direction: PlanPoint) -> Double {
            let alongWidth: Double = halfWidth * abs(PlanGeometry.dot(widthAxis, direction))
            let alongDepth: Double = halfDepth * abs(PlanGeometry.dot(depthAxis, direction))
            return alongWidth + alongDepth
        }

        /// The item's extent along the unit vector `direction`, as `(min, max)`.
        func range(along direction: PlanPoint) -> (min: Double, max: Double) {
            let middle = PlanGeometry.dot(center, direction)
            let half = halfExtent(along: direction)
            return (middle - half, middle + half)
        }
    }

    struct Candidate {
        enum Target {
            case wall(WallFace)
            /// `line` is the position (along the snapping axis) the item lines up with.
            case item(ItemFootprint, kind: SnapGuide.Kind, line: Double)
        }

        let axis: Axis
        /// Metres along the axis.
        let shift: Double
        let target: Target

        var rank: Int {
            switch target {
            case .wall: 0
            case .item: 1
            }
        }

        /// Smaller move first; on a tie a wall beats an item; otherwise the first one stays.
        func isBetter(than other: Candidate?) -> Bool {
            guard let other else { return true }
            let difference: Double = abs(shift) - abs(other.shift)
            if abs(difference) > LayoutSnapEngine.tieTolerance { return difference < 0 }
            return rank < other.rank
        }
    }

    static var parallelCosine: Double { cos(parallelToleranceDegrees * .pi / 180) }

    static func wallCandidate(_ face: WallFace, frame: Frame, axis: Axis, threshold: Double) -> Candidate? {
        guard let direction = PlanGeometry.direction(from: face.start, to: face.end) else { return nil }
        let axisVector = frame.vector(axis)
        var normal = PlanPoint(x: -direction.z, z: direction.x)
        guard abs(PlanGeometry.dot(normal, axisVector)) >= parallelCosine else { return nil }
        let fromFace = frame.center - face.start
        if let side = face.standingSide, PlanGeometry.dot(fromFace, side) <= 0 { return nil }
        let centerOffset = PlanGeometry.dot(fromFace, normal)
        // Point the normal at the item's centre: the edge to snap is the one facing the wall.
        if centerOffset < 0 { normal = normal * -1 }
        let gap: Double = abs(centerOffset) - frame.halfExtent(along: normal)
        // Moving one metre along the axis changes the gap by `rate` metres.
        let rate = PlanGeometry.dot(axisVector, normal)
        guard abs(rate) > epsilon else { return nil }
        let shift: Double = -gap / rate
        guard shift.isFinite, abs(shift) <= threshold else { return nil }
        guard liesAlongside(frame, face: face, direction: direction) else { return nil }
        return Candidate(axis: axis, shift: shift, target: .wall(face))
    }

    /// `true` when the item's extent along the face overlaps the face itself.
    static func liesAlongside(_ frame: Frame, face: WallFace, direction: PlanPoint) -> Bool {
        let item = frame.range(along: direction)
        let faceStart = PlanGeometry.dot(face.start, direction)
        let faceEnd = PlanGeometry.dot(face.end, direction)
        let overlap: Double = Swift.min(item.max, faceEnd) - Swift.max(item.min, faceStart)
        return overlap > epsilon
    }

    static func itemCandidates(_ other: ItemFootprint, frame: Frame, axis: Axis, threshold: Double) -> [Candidate] {
        let axisVector = frame.vector(axis)
        let widthAlignment = abs(PlanGeometry.dot(other.widthAxis, axisVector))
        let depthAlignment = abs(PlanGeometry.dot(other.depthAxis, axisVector))
        guard Swift.max(widthAlignment, depthAlignment) >= parallelCosine else { return [] }
        guard isWithinReach(other, frame: frame, across: frame.vector(axis.other)) else { return [] }

        let movingCenter = PlanGeometry.dot(frame.center, axisVector)
        let movingHalf = frame.halfSize(axis)
        let otherCenter = PlanGeometry.dot(other.center, axisVector)
        let otherHalf = other.halfExtent(along: axisVector)
        var result: [Candidate] = []
        for movingEdge in [movingCenter - movingHalf, movingCenter + movingHalf] {
            for otherEdge in [otherCenter - otherHalf, otherCenter + otherHalf] {
                let shift: Double = otherEdge - movingEdge
                guard shift.isFinite, abs(shift) <= threshold else { continue }
                result.append(Candidate(axis: axis, shift: shift, target: .item(other, kind: .itemEdge, line: otherEdge)))
            }
        }
        let centerShift: Double = otherCenter - movingCenter
        if centerShift.isFinite, abs(centerShift) <= threshold {
            let target = Candidate.Target.item(other, kind: .itemCenter, line: otherCenter)
            result.append(Candidate(axis: axis, shift: centerShift, target: target))
        }
        return result
    }

    /// `true` when the gap between both items, measured along `direction`, is at most
    /// `itemReachMeters`.
    static func isWithinReach(_ other: ItemFootprint, frame: Frame, across direction: PlanPoint) -> Bool {
        let moving = frame.range(along: direction)
        let otherCenter = PlanGeometry.dot(other.center, direction)
        let otherHalf = other.halfExtent(along: direction)
        let otherMin: Double = otherCenter - otherHalf
        let otherMax: Double = otherCenter + otherHalf
        let gap: Double = Swift.max(otherMin - moving.max, moving.min - otherMax)
        return gap <= itemReachMeters
    }

    /// The line to draw for `candidate` with the item at its snapped position.
    static func guide(for candidate: Candidate, frame: Frame) -> SnapGuide {
        switch candidate.target {
        case .wall(let face):
            return SnapGuide(kind: .wall, start: face.start, end: face.end)
        case .item(let other, let kind, let line):
            let axisVector = frame.vector(candidate.axis)
            let across = frame.vector(candidate.axis.other)
            let moving = frame.range(along: across)
            let otherCenter = PlanGeometry.dot(other.center, across)
            let otherHalf = other.halfExtent(along: across)
            let lower: Double = Swift.min(moving.min, otherCenter - otherHalf)
            let upper: Double = Swift.max(moving.max, otherCenter + otherHalf)
            let base = axisVector * line
            return SnapGuide(kind: kind, start: base + across * lower, end: base + across * upper)
        }
    }
}

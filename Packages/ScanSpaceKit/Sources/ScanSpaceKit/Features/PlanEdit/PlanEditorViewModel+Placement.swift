import Foundation

/// Where new walls and features go. Pure geometry on top of `PlanEditGeometry`.
enum PlanEditPlacement {
    /// Snapping starts at half the touch tolerance, so a snap never feels like a jump...
    static let snapToleranceFraction: Double = 0.5
    /// ... but within these bounds (metres), however far the plan is zoomed.
    static let snapThresholdRange: ClosedRange<Double> = 0.03...0.3
    /// How far (metres) inside a room is probed to find the wall's room side, and how far
    /// from the wall's line the room's outline may be to start a partition on it.
    static let roomSideProbeMeters: Double = 0.1
    static let wallDraftTooShortMessage = "The wall is too short. Place its end farther from its start."

    /// A straight line in the plan.
    struct Line: Equatable, Sendable, PlanSpan {
        var start: PlanPoint
        var end: PlanPoint
    }

    static func snapSettings(tolerance: Double) -> PlanEditSnapSettings {
        let threshold = tolerance * snapToleranceFraction
        return PlanEditSnapSettings(
            thresholdMeters: Swift.min(Swift.max(threshold, snapThresholdRange.lowerBound), snapThresholdRange.upperBound)
        )
    }

    // MARK: Features along a wall

    /// `center` moved so that a feature of this width lies inside the wall; the middle of
    /// a wall that is too short for it (the engine then says that it does not fit).
    static func clampedCenter(_ center: Double, width: Double, wallLength: Double) -> Double {
        guard width <= wallLength else { return wallLength / 2 }
        return Swift.min(Swift.max(center, width / 2), wallLength - width / 2)
    }

    /// The free place nearest to the middle of the wall, as the offset of the feature's
    /// centre; `nil` when there is none. Features of the other copy of a partition count.
    static func freeCenter(forWidth width: Double, on wall: FloorPlan.Wall, in plan: FloorPlan) -> Double? {
        guard width <= wall.length else { return nil }
        let taken = plan.wallFeatures
            .filter { feature in
                plan.wallsCut(by: feature, wallID: feature.wallID).contains { $0.id == wall.id }
            }
            .map { PlanEditGeometry.extent(of: $0, on: wall) }
        let middle = wall.length / 2
        // The nearest free place is the middle itself or touches one of the features.
        var candidates = [middle]
        for extent in taken {
            candidates.append(extent.lower - width / 2)
            candidates.append(extent.upper + width / 2)
        }
        let free = candidates.filter { center in
            let extent = PlanWallExtent(lower: center - width / 2, upper: center + width / 2)
            guard extent.lower >= 0, extent.upper <= wall.length else { return false }
            return !taken.contains { $0.overlaps(extent) }
        }
        return free.min { lhs, rhs in
            let left = abs(lhs - middle)
            let right = abs(rhs - middle)
            return left == right ? lhs < rhs : left < right
        }
    }

    // MARK: Walls

    static func isLongEnough(from start: PlanPoint, to end: PlanPoint) -> Bool {
        PlanGeometry.distance(start, end) >= PlanEditLimits.wallLengthRange.lowerBound
    }

    static func addWallOperation(
        id: UUID, newRoomID: UUID, from start: PlanPoint, to end: PlanPoint, height: Double
    ) -> PlanEditOperation {
        .wall(.addWall(
            id: id,
            start: start,
            end: end,
            thickness: PlanFeatureDefaults.partitionThickness,
            height: height,
            newRoomID: newRoomID
        ))
    }

    static func wallAddedStatus(_ outcome: PlanEditOutcome) -> String {
        for case .roomSplit(let roomID, _) in outcome.finishChanges {
            return "Wall added. \(PlanElementNaming.roomName(roomID, in: outcome.state.plan)) is now two rooms."
        }
        return "Wall added."
    }

    /// The line from the wall's middle straight across the room to the first part of its
    /// outline; `nil` when neither side of the wall is inside the room.
    static func partitionLine(from wall: FloorPlan.Wall, across room: FloorPlan.Room) -> Line? {
        guard let direction = PlanGeometry.direction(from: wall.start, to: wall.end) else { return nil }
        let middle = wall.midpoint
        let normals = [
            PlanGeometry.normal(of: direction, side: .right),
            PlanGeometry.normal(of: direction, side: .left),
        ]
        for normal in normals where PlanGeometry.contains(middle + normal * roomSideProbeMeters, in: room.polygon) {
            let distances = crossings(of: room.polygon, from: middle, along: normal)
            guard let farthest = distances.filter({ $0 > roomSideProbeMeters }).min() else { continue }
            // The wall's line can lie a little off the outline; the partition must start on it.
            let nearest = distances.filter { abs($0) <= roomSideProbeMeters }.max() ?? 0
            return Line(start: middle + normal * nearest, end: middle + normal * farthest)
        }
        return nil
    }

    /// Where the line through `origin` crosses the outline, in metres along `direction`
    /// (a unit vector), unordered. Edges parallel to the line do not count.
    private static func crossings(
        of polygon: [PlanPoint], from origin: PlanPoint, along direction: PlanPoint
    ) -> [Double] {
        guard var previous = polygon.last else { return [] }
        let normal = PlanGeometry.normal(of: direction, side: .right)
        var result: [Double] = []
        for current in polygon {
            let before = PlanGeometry.dot(previous - origin, normal)
            let after = PlanGeometry.dot(current - origin, normal)
            if (before > 0) != (after > 0) {
                let crossing = PlanGeometry.point(
                    atFraction: before / (before - after), from: previous, to: current
                )
                result.append(PlanGeometry.dot(crossing - origin, direction))
            }
            previous = current
        }
        return result
    }
}

// Adding doors, windows, openings and partitions with buttons, without tapping the plan.
extension PlanEditorViewModel {
    /// Adds a door, window or opening of the default size to the selected wall, at the
    /// first free place from its middle. The way to add features without tapping the plan.
    public func addFeatureToSelectedWall(_ kind: FloorPlan.WallFeature.Kind) {
        guard acceptsEdits else { return }
        guard let wall = selectedWall else {
            errorMessage = Self.selectWallMessage
            return
        }
        let width = PlanFeatureDefaults.width(of: kind)
        guard let center = PlanEditPlacement.freeCenter(forWidth: width, on: wall, in: state.plan) else {
            let name = PlanElementNaming.featureName(kind)
            let wallName = PlanElementNaming.wallName(wall.id, in: state.plan)
            let article = kind == .opening ? "an" : "a"
            errorMessage = "\(wallName) has no free place for \(article) \(name) \(style.length(width)) wide."
            return
        }
        addDefaultFeature(kind, to: wall, centerOffset: center)
    }

    /// Adds a partition from the middle of the selected wall straight across its room.
    /// The way to add a wall without tapping the plan.
    public func addPartitionFromSelectedWall() {
        guard acceptsEdits else { return }
        guard let wall = selectedWall else {
            errorMessage = Self.selectWallMessage
            return
        }
        let name = PlanElementNaming.wallName(wall.id, in: state.plan)
        guard let roomID = wall.roomID, let room = state.plan.room(id: roomID) else {
            errorMessage = "\(name) belongs to no single room, so a partition can't start from it. Select another wall, or draw the partition with the Wall tool."
            return
        }
        guard let line = PlanEditPlacement.partitionLine(from: wall, across: room) else {
            errorMessage = "There is no room for a partition in front of \(name). Draw it with the Wall tool instead."
            return
        }
        let wallID = makeID()
        let operation = PlanEditPlacement.addWallOperation(
            id: wallID, newRoomID: makeID(), from: line.start, to: line.end, height: wall.height
        )
        perform(operation, selecting: .wall(wallID), status: PlanEditPlacement.wallAddedStatus)
    }

    /// Adds a feature of the default size and selects it.
    @discardableResult
    func addDefaultFeature(
        _ kind: FloorPlan.WallFeature.Kind, to wall: FloorPlan.Wall, centerOffset: Double
    ) -> Bool {
        let featureID = makeID()
        let operation = PlanFeatureOperation.add(
            kind: kind,
            id: featureID,
            wallID: wall.id,
            centerOffset: centerOffset,
            width: PlanFeatureDefaults.width(of: kind),
            height: PlanFeatureDefaults.height(of: kind),
            sillHeight: PlanFeatureDefaults.sillHeight(of: kind)
        )
        let name = PlanElementNaming.featureName(kind).capitalized
        let wallName = PlanElementNaming.wallName(wall.id, in: state.plan)
        let selection = PlanEditSelection.feature(PlanFeatureRef(kind: kind, id: featureID))
        return perform(.feature(operation), selecting: selection) { _ in "\(name) added to \(wallName)." }
    }

    /// The height of the wall nearest to `point`, so a new wall is as high as its neighbours.
    func newWallHeight(near point: PlanPoint) -> Double {
        var nearest: (distance: Double, height: Double)?
        for wall in state.plan.walls {
            let distance = PlanGeometry.closestPoint(to: point, onSegmentFrom: wall.start, to: wall.end).distance
            if let known = nearest, known.distance <= distance { continue }
            nearest = (distance, wall.height)
        }
        return nearest?.height ?? PlanFeatureDefaults.wallHeight
    }
}

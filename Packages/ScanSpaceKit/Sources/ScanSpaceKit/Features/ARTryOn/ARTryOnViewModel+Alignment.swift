import Foundation
import simd

/// "Whole layout": choosing two corners on the small plan, marking them on the real
/// floor, and adjusting the result.
extension ARTryOnViewModel {
    // MARK: Choosing

    /// Starts marking. The first time, the ends of the longest wall are suggested.
    public func beginAlignment() {
        guard mode == .wholeLayout, phase == .ready else { return }
        clearNotice()
        if firstCorner == nil || secondCorner == nil { suggestCorners() }
        guard firstCorner != nil, secondCorner != nil else {
            show(ARTryOnTexts.noUsableCorners)
            return
        }
        restartMarking()
    }

    /// Marks both corners again. Items the user moved keep their place in the plan.
    public func markAgain() {
        beginAlignment()
    }

    /// Offers only the corners of one room (`nil`: of every room) and suggests that
    /// room's longest wall. A small plan of one room has corners far enough apart to tap.
    public func selectAlignmentRoom(_ roomID: UUID?) {
        guard roomID != alignmentRoomID, isChoosingCorners else { return }
        clearNotice()
        alignmentRoomID = roomID
        corners = PlanAlignmentCorners.corners(in: plan, roomID: roomID)
        suggestCorners()
        if firstCorner == nil || secondCorner == nil {
            alignmentStep = .notStarted
            show(ARTryOnTexts.noUsableCorners)
            syncInteraction()
        } else if alignmentStep != .notStarted {
            restartMarking()
        }
    }

    /// Uses the corner `id` as corner 1 or 2. A pair that is too close together is
    /// refused. Changing corner 1 after it was marked starts the marking again.
    public func selectCorner(_ id: PlanAlignmentCorner.ID, slot: CornerSlot) {
        guard isChoosingCorners, let corner = corners.first(where: { $0.id == id }) else { return }
        clearNotice()
        let first = slot == .first ? corner : firstCorner
        let second = slot == .second ? corner : secondCorner
        guard isUsable(first: first, second: second, alongWall: usesWallDirection) else {
            show(PlanAlignmentFailure.planPointsTooClose.message)
            return
        }
        let changesFirst = first?.id != firstCorner?.id
        firstCorner = first
        secondCorner = second
        if changesFirst, alignmentStep == .markSecond { restartMarking() }
    }

    /// The second mark is a point along the wall that leaves corner 1, instead of a
    /// second corner (for a corner hidden behind furniture).
    public func useWallDirection(_ isOn: Bool) {
        guard isOn != usesWallDirection else { return }
        clearNotice()
        if isOn {
            guard isUsable(first: firstCorner, second: nil, alongWall: true) else {
                show(PlanAlignmentFailure.planPointsTooClose.message)
                return
            }
        } else if !isUsable(first: firstCorner, second: secondCorner, alongWall: false) {
            // Corner 1 was moved next to corner 2 while corner 2 did not count.
            secondCorner = farthestCorner(from: firstCorner) ?? secondCorner
        }
        usesWallDirection = isOn
    }

    /// Corners can be chosen until the plan is aligned.
    public var isChoosingCorners: Bool {
        switch alignmentStep {
        case .notStarted, .markFirst, .markSecond: true
        case .aligned, .failed: false
        }
    }

    /// The wall for the second mark; `nil` when a second corner is used.
    public var highlightedWall: WallSegment? {
        guard usesWallDirection, let corner = firstCorner, let end = wallEnd(of: corner) else { return nil }
        return WallSegment(start: corner.point, end: end)
    }

    private func wallEnd(of corner: PlanAlignmentCorner) -> PlanPoint? {
        guard let polygon = plan.room(id: corner.id.roomID)?.polygon, !polygon.isEmpty else { return nil }
        return polygon[(corner.id.index + 1) % polygon.count]
    }

    private func suggestCorners() {
        let pair = PlanAlignmentCorners.suggestedPair(in: plan, roomID: alignmentRoomID)
        firstCorner = pair?.first
        secondCorner = pair?.second
    }

    /// Whether the choice can be solved. A corner that is not chosen yet is no obstacle.
    private func isUsable(
        first: PlanAlignmentCorner?, second: PlanAlignmentCorner?, alongWall: Bool
    ) -> Bool {
        guard let first else { return true }
        if alongWall {
            guard let end = wallEnd(of: first) else { return false }
            return PlanGeometry.distance(first.point, end) >= PlanAlignmentSolver.minimumBaselineMeters
        }
        guard let second else { return true }
        return PlanAlignmentCorners.isUsablePair(first, second)
    }

    private func farthestCorner(from corner: PlanAlignmentCorner?) -> PlanAlignmentCorner? {
        guard let corner else { return nil }
        return corners
            .filter { PlanAlignmentCorners.isUsablePair(corner, $0) }
            .max { lhs, rhs in
                PlanGeometry.distance(corner.point, lhs.point) < PlanGeometry.distance(corner.point, rhs.point)
            }
    }

    // MARK: Marking

    /// Marks the current corner under the reticle: the button for a tap on the floor.
    public func markAtScreenCenter() {
        guard mode == .wholeLayout, interaction == .markFloor else { return }
        guard let hit = session?.floorHitAtScreenCenter() else {
            show(ARTryOnTexts.noFloorAtCenter)
            return
        }
        recordMark(hit)
        syncInteraction()
    }

    /// The floor marks of the current mode.
    var shownMarkers: [ARTryOnMarker] { mode == .wholeLayout ? layoutMarkers : [] }

    func recordMark(_ hit: ARFloorHit) {
        guard let corner = firstCorner else { return }
        clearNotice()
        switch alignmentStep {
        case .markFirst:
            firstMark = PlanAlignmentMark(plan: corner.point, world: hit.position)
            layoutMarkers = [ARTryOnMarker(id: CornerSlot.first.rawValue, position: hit.position)]
            alignmentStep = .markSecond
            session?.setMarkers(layoutMarkers)
        case .markSecond:
            guard let firstMark else { return }
            layoutMarkers.append(ARTryOnMarker(id: CornerSlot.second.rawValue, position: hit.position))
            session?.setMarkers(layoutMarkers)
            solve(corner: corner, firstMark: firstMark, secondPosition: hit.position)
        case .notStarted, .aligned, .failed:
            break
        }
    }

    private func restartMarking() {
        firstMark = nil
        alignment = nil
        layoutMarkers = []
        layoutItems = []
        selectedItemID = nil
        alignmentStep = .markFirst
        showContent()
    }

    private func solve(
        corner: PlanAlignmentCorner, firstMark: PlanAlignmentMark, secondPosition: SIMD3<Double>
    ) {
        let span = performance.begin(.arAlignment)
        let result: Result<PlanAlignmentSolution, PlanAlignmentFailure>
        if usesWallDirection {
            result = PlanAlignmentSolver.solve(
                corner: firstMark, planWallDirection: corner.nextDirection, pointAlongWall: secondPosition
            )
        } else if let secondCorner {
            result = PlanAlignmentSolver.solve(
                first: firstMark, second: PlanAlignmentMark(plan: secondCorner.point, world: secondPosition)
            )
        } else {
            result = .failure(.planPointsTooClose)
        }
        switch result {
        case .success(let solution):
            alignment = solution.alignment
            alignmentStep = .aligned(solution)
            rebuildLayoutItems()
            session?.setItems(layoutItems)
            performance.end(span, count: layoutItems.count)
        case .failure(let failure):
            alignmentStep = .failed(failure)
        }
    }

    /// The layout's items at their plan poses, carried into the room.
    private func rebuildLayoutItems() {
        guard let alignment else {
            layoutItems = []
            return
        }
        layoutItems = solids.map { solid in
            var item = ARTryOnItem(
                solid: solid,
                alignment: alignment,
                isMovable: !lockedPlacementIDs.contains(solid.id),
                name: placementNames[solid.id] ?? ARTryOnTexts.unnamedItem
            )
            if let pose = planPoses[solid.id] { item.pose = pose.inWorld(alignment) }
            return item
        }
    }

    // MARK: Fine adjustment

    /// Shifts the whole plan as seen from the phone, in metres
    /// (`alignmentNudgeStepMeters` per press).
    public func nudgeAlignment(right: Double, forward: Double) {
        let yaw = session?.cameraPose()?.yawRadians ?? 0
        adjustAlignment { $0.nudged(right: right, forward: forward, cameraYawRadians: yaw) }
    }

    /// Turns the whole plan about the phone's place on the floor (about the first mark
    /// while tracking has no pose). Positive is counter-clockwise seen from above.
    public func turnAlignment(byDegrees degrees: Double) {
        guard let pivot = session?.cameraPose()?.position ?? firstMark?.world else { return }
        let floorPoint = SIMD2<Double>(pivot.x, pivot.z)
        adjustAlignment { $0.turned(byRadians: degrees * .pi / 180, aroundWorld: floorPoint) }
    }

    public func raiseAlignment(by meters: Double) {
        adjustAlignment { $0.raised(by: meters) }
    }

    private func adjustAlignment(_ change: (PlanAlignment) -> PlanAlignment) {
        guard mode == .wholeLayout, phase == .ready, let current = alignment else { return }
        let adjusted = change(current)
        guard adjusted.isFinite, adjusted != current else { return }
        alignment = adjusted
        rebuildLayoutItems()
        session?.setItems(layoutItems)
    }
}

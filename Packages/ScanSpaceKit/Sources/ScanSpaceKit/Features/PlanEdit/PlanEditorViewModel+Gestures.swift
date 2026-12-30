import Foundation

/// One running drag: what is dragged and where it was when the drag began. Every tick is
/// worked out from the start, so there is no drift and a drag can be cancelled.
struct PlanEditGestureSession {
    enum Target {
        /// Moves along `normal`, the wall's `.right` side.
        case wall(id: UUID, normal: PlanPoint)
        /// `anchors` are the other ends of the walls joined at the corner.
        case corner(wallID: UUID, end: PlanWallEnd, position: PlanPoint, anchors: [PlanPoint], joinedWallIDs: Set<UUID>)
        case feature(PlanFeatureRef, wall: FloorPlan.Wall, center: Double, width: Double)
        case newWall(id: UUID, newRoomID: UUID, start: PlanPoint, height: Double)
    }

    /// What would happen if the drag ended now.
    enum TickResult {
        /// Nothing was dragged yet.
        case untouched
        case accepted(PlanEditOutcome)
        case refused(String)
    }

    let target: Target
    let startPoint: PlanPoint
    let settings: PlanEditSnapSettings
    /// Covers the whole drag; there is no span per tick.
    let span: PerformanceSpanToken
    var tickCount = 0
    var result = TickResult.untouched
}

// Dragging walls, corners and features, and drawing a wall.
//
// `beginDrag` and `drag` only write `interaction` (and the selection, once, at the start).
// Every tick applies one operation to the committed state; `endDrag` commits the result of
// the last tick, when it was accepted, as one edit.
extension PlanEditorViewModel {
    /// Starts a drag at `point` with the select tool: a corner handle of the selected
    /// wall, a wall (moves along its normal) or a feature (moves along its wall). With
    /// the add-wall tool it starts drawing a wall.
    /// - Returns: `false` when nothing can be dragged there (the gesture is ignored).
    @discardableResult
    public func beginDrag(atPlanPoint point: PlanPoint, tolerance: Double) -> Bool {
        guard acceptsTouches, Self.isUsable(point, tolerance: tolerance) else { return false }
        let settings = PlanEditPlacement.snapSettings(tolerance: tolerance)
        switch tool {
        case .select:
            let hit = PlanEditHitTester.selection(
                at: point, in: state.plan, tolerance: tolerance, current: selection
            )
            guard let grabbed = hit, let target = dragTarget(for: grabbed) else { return false }
            setSelection(grabbed)
            startGesture(target, at: point, settings: settings, preview: PlanEditPreview(plan: state.plan))
        case .addWall:
            let start = PlanEditSnapEngine.snap(
                point, anchors: [], in: state.plan, ignoredWallIDs: [], settings: settings
            )
            let target = PlanEditGestureSession.Target.newWall(
                id: makeID(), newRoomID: makeID(), start: start.point, height: newWallHeight(near: start.point)
            )
            let preview = wallDraftPreview(from: start.point, to: start.point, guides: start.guides)
            startGesture(target, at: point, settings: settings, preview: preview)
        case .addDoor, .addWindow, .addOpening, .delete:
            return false
        }
        return true
    }

    /// The finger is at `point` now: snaps, applies the edit to the committed state and
    /// writes the result to `interaction.preview`. Never changes `state`.
    public func drag(toPlanPoint point: PlanPoint) {
        guard var session = gesture, !showsScannedPlan, point.x.isFinite, point.z.isFinite else { return }
        session.tickCount += 1
        let tick = evaluate(session, at: point)
        session.result = tick.result
        gesture = session
        interaction.update(tick.preview)
    }

    /// Commits the preview (one undo step) or, when it was refused, drops it and says why.
    public func endDrag() {
        guard let session = gesture else { return }
        closeGesture(session)
        guard !showsScannedPlan else { return }
        switch session.result {
        case .untouched:
            return
        case .refused(let message):
            errorMessage = message
        case .accepted(let outcome):
            // Dragged back to where it was.
            guard outcome.state != state else { return }
            commit(
                outcome.state,
                finishChanges: outcome.finishChanges,
                selecting: newSelection(after: session.target),
                status: status(for: session.target, outcome: outcome),
                span: performance.begin(.planEditCommit)
            )
        }
    }

    /// Drops the preview without committing.
    public func cancelDrag() {
        guard let session = gesture else { return }
        closeGesture(session)
    }

    // MARK: Start and end

    private func startGesture(
        _ target: PlanEditGestureSession.Target,
        at point: PlanPoint,
        settings: PlanEditSnapSettings,
        preview: PlanEditPreview
    ) {
        clearWallDraft()
        if errorMessage != nil { errorMessage = nil }
        gesture = PlanEditGestureSession(
            target: target, startPoint: point, settings: settings, span: performance.begin(.planEditDrag)
        )
        interaction.begin(preview)
    }

    private func closeGesture(_ session: PlanEditGestureSession) {
        gesture = nil
        interaction.end()
        performance.end(session.span, count: session.tickCount)
    }

    /// `nil` for something that cannot be moved: a feature without a wall, or a wall
    /// without a direction.
    private func dragTarget(for selection: PlanEditSelection) -> PlanEditGestureSession.Target? {
        switch selection {
        case .wall(let wallID):
            guard let wall = state.plan.wall(id: wallID),
                  let direction = PlanGeometry.direction(from: wall.start, to: wall.end)
            else { return nil }
            return .wall(id: wallID, normal: PlanGeometry.normal(of: direction, side: .right))
        case .corner(let wallID, let end):
            guard let wall = state.plan.wall(id: wallID) else { return nil }
            return cornerTarget(of: wall, end: end)
        case .feature(let ref):
            guard let placed = PlanEditRows.placedFeature(ref, in: state.plan) else { return nil }
            let extent = PlanEditGeometry.extent(of: placed.feature, on: placed.wall)
            return .feature(ref, wall: placed.wall, center: extent.center, width: extent.width)
        }
    }

    private func cornerTarget(of wall: FloorPlan.Wall, end: PlanWallEnd) -> PlanEditGestureSession.Target {
        let position = end == .start ? wall.start : wall.end
        var anchors: [PlanPoint] = []
        var joined = Set<UUID>()
        for other in state.plan.walls {
            if PlanGeometry.distance(other.start, position) <= PlanEditLimits.joinTolerance {
                anchors.append(other.end)
                joined.insert(other.id)
            } else if PlanGeometry.distance(other.end, position) <= PlanEditLimits.joinTolerance {
                anchors.append(other.start)
                joined.insert(other.id)
            }
        }
        return .corner(wallID: wall.id, end: end, position: position, anchors: anchors, joinedWallIDs: joined)
    }

    // MARK: One tick

    private typealias Tick = (result: PlanEditGestureSession.TickResult, preview: PlanEditPreview)

    private func evaluate(_ session: PlanEditGestureSession, at point: PlanPoint) -> Tick {
        let moved = point - session.startPoint
        switch session.target {
        case .wall(let wallID, let normal):
            let snapped = PlanEditSnapEngine.snapNormalOffset(
                PlanGeometry.dot(moved, normal), ofWall: wallID, in: state.plan, settings: session.settings
            )
            let operation = PlanWallOperation.moveAlongNormal(wallID: wallID, meters: snapped.meters)
            return tick(.wall(operation), guides: snapped.guides)
        case .corner(let wallID, let end, let position, let anchors, let joinedWallIDs):
            let snapped = PlanEditSnapEngine.snap(
                position + moved,
                anchors: anchors,
                in: state.plan,
                ignoredWallIDs: joinedWallIDs,
                settings: session.settings
            )
            let operation = PlanWallOperation.moveCorner(wallID: wallID, end: end, to: snapped.point)
            return tick(.wall(operation), guides: snapped.guides)
        case .feature(let ref, let wall, let center, let width):
            let along = PlanGeometry.direction(from: wall.start, to: wall.end).map { PlanGeometry.dot(moved, $0) } ?? 0
            // The feature stops at the ends of its wall.
            let target = PlanEditPlacement.clampedCenter(center + along, width: width, wallLength: wall.length)
            return tick(.feature(.move(ref, centerOffset: target)), movingFeature: ref)
        case .newWall(let id, let newRoomID, let start, let height):
            let snapped = PlanEditSnapEngine.snap(
                point, anchors: [start], in: state.plan, ignoredWallIDs: [], settings: session.settings
            )
            return newWallTick(id: id, newRoomID: newRoomID, from: start, height: height, to: snapped)
        }
    }

    private func tick(
        _ operation: PlanEditOperation,
        guides: [PlanEditGuide] = [],
        movingFeature ref: PlanFeatureRef? = nil
    ) -> Tick {
        switch engine.apply(operation, to: state) {
        case .failure(let failure):
            let preview = PlanEditPreview(plan: state.plan, guides: guides, refusal: failure.message)
            return (.refused(failure.message), preview)
        case .success(let outcome):
            var dimensions = PlanEditRows.dimensions(ofWalls: outcome.changedWallIDs, in: outcome.state, style: style)
            if let ref, let placed = PlanEditRows.placedFeature(ref, in: outcome.state.plan) {
                dimensions += PlanEditRows.dimensions(around: placed.feature, on: placed.wall, style: style)
            }
            let preview = PlanEditPreview(
                plan: outcome.state.plan,
                changedWallIDs: outcome.changedWallIDs,
                changedRoomIDs: outcome.changedRoomIDs,
                changedFeatureIDs: outcome.changedFeatureIDs,
                dimensions: dimensions,
                guides: guides
            )
            return (.accepted(outcome), preview)
        }
    }

    private func newWallTick(
        id: UUID, newRoomID: UUID, from start: PlanPoint, height: Double, to snapped: PlanEditPointSnap
    ) -> Tick {
        let draft = wallDraftPreview(from: start, to: snapped.point, guides: snapped.guides)
        guard PlanEditPlacement.isLongEnough(from: start, to: snapped.point) else {
            // Every wall starts short, so this is said only when the drag ends here.
            return (.refused(PlanEditPlacement.wallDraftTooShortMessage), draft)
        }
        let operation = PlanEditPlacement.addWallOperation(
            id: id, newRoomID: newRoomID, from: start, to: snapped.point, height: height
        )
        let applied = tick(operation, guides: snapped.guides)
        var preview = applied.preview
        preview.draftWall = draft.draftWall
        // A refused wall is not in the plan, so its length comes from the draft.
        if preview.dimensions.isEmpty { preview.dimensions = draft.dimensions }
        return (applied.result, preview)
    }

    /// The committed plan with the line of a wall being drawn.
    func wallDraftPreview(from start: PlanPoint, to end: PlanPoint, guides: [PlanEditGuide]) -> PlanEditPreview {
        PlanEditPreview(
            plan: state.plan,
            dimensions: [PlanEditRows.dimension(from: start, to: end, style: style)].compactMap { $0 },
            guides: guides,
            draftWall: PlanEditGuide(kind: .wall, start: start, end: end)
        )
    }

    // MARK: After the drag

    /// A drawn wall is selected and the tool goes back to Select.
    private func newSelection(after target: PlanEditGestureSession.Target) -> PlanEditSelection? {
        guard case .newWall(let id, _, _, _) = target else { return nil }
        return .wall(id)
    }

    private func status(for target: PlanEditGestureSession.Target, outcome: PlanEditOutcome) -> String {
        switch target {
        case .wall(let wallID, _):
            return "\(PlanEditRows.title(of: .wall(wallID), in: state.plan)) moved."
        case .corner(let wallID, let end, _, _, _):
            return "\(PlanEditRows.title(of: .corner(wallID: wallID, end: end), in: state.plan)) moved."
        case .feature(let ref, _, _, _):
            return "\(PlanEditRows.title(of: .feature(ref), in: state.plan)) moved."
        case .newWall:
            return PlanEditPlacement.wallAddedStatus(outcome)
        }
    }
}

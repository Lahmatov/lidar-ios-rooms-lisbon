import Foundation

/// One running drag or rotation: where the placement was when it began (the gesture
/// works from its start, so there is no drift, and can be cancelled) and everything the
/// per-tick work needs, prepared once.
struct LayoutGestureSession {
    enum Kind {
        case drag
        case rotation
    }

    let kind: Kind
    let placementID: UUID
    let startPosition: PlanPoint
    let startRotationDegrees: Double
    /// `nil` for a placement whose item was deleted: it still moves, without feedback.
    let item: FurnitureItem?
    let snapContext: LayoutSnapEngine.Context
    let dimensionContext: LayoutDimensionProbe.Context
    let collisionChecker: LayoutLiveCollisionChecker?
}

// Dragging, rotating and nudging (ADR 0002, decision 3).
//
// A gesture never touches `layout`: `beginDrag` / `drag` / `beginRotation` /
// `rotation(byDegrees:)` compute the moving item's pose (clamped to the plan plus
// `dragMarginMeters`, snapped) and its feedback (snap guides, wall distances, overlaps)
// and write only `interaction`. `endDrag` / `endRotation` commit the pose once: one save,
// one undo step, then `interaction` is cleared. `cancelGesture` only clears it.
// Locked placements cannot be moved or turned.
extension LayoutEditorViewModel {
    // MARK: Dragging

    /// Starts dragging the topmost item under `point`; does nothing (returns `false`)
    /// when the drag starts on empty floor, so the gesture can be ignored. A locked item
    /// is selected, but not dragged (`false`).
    @discardableResult
    public func beginDrag(atPlanPoint point: PlanPoint, tolerance: Double = 0) -> Bool {
        guard canEdit,
              let id = LayoutMath.hitTest(point, in: resolution.placements, tolerance: tolerance),
              let placement = layout?.placement(id: id)
        else { return false }
        if selectedPlacementID != id { selectedPlacementID = id }
        guard !placement.isLocked else { return false }
        startGesture(.drag, on: placement)
        return true
    }

    /// `beginDrag(atPlanPoint:)` for a touch in the 2D plan.
    @discardableResult
    public func beginDrag(atViewPoint point: CGPoint, transform: PlanLayout.ViewTransform) -> Bool {
        beginDrag(atPlanPoint: transform.planPoint(point), tolerance: Self.toleranceMeters(for: transform))
    }

    public var isDragging: Bool { gesture?.kind == .drag }

    /// Moves the dragged item's live pose to its start position plus the drag's total
    /// translation, kept within the plan plus `dragMarginMeters` and snapped with
    /// `snapSettings`. Writes only `interaction`; nothing is saved until `endDrag()`.
    public func drag(byViewTranslation translation: CGSize, transform: PlanLayout.ViewTransform) {
        guard let session = gesture, session.kind == .drag else { return }
        let moved = LayoutMath.moved(session.startPosition, byViewTranslation: translation, transform: transform)
        let target = clampedToPlan(moved)
        let snapped = snappedPosition(target, session: session)
        publishLivePose(
            session, position: snapped.position, rotationDegrees: session.startRotationDegrees, guides: snapped.guides
        )
    }

    /// Finishes the drag: commits the live pose (one save, one undo step) when the item
    /// moved, and clears `interaction`.
    public func endDrag() {
        guard let session = gesture, session.kind == .drag else { return }
        finishGesture(session)
    }

    /// Ends the running drag or rotation without changing the layout: the item stays
    /// where the gesture started.
    public func cancelGesture() {
        guard gesture != nil else { return }
        endGestureWithoutCommit()
    }

    // MARK: Rotating

    /// Starts a rotation gesture on the selected item; `false` when nothing is selected
    /// or the item is locked.
    @discardableResult
    public func beginRotation() -> Bool {
        guard canEdit, let placement = selectedPlacement, !placement.isLocked else { return false }
        startGesture(.rotation, on: placement)
        return true
    }

    /// Turns the item's live pose to its start rotation plus `degrees` (plan convention:
    /// positive is counter-clockwise seen from above), snapped with `snap`. Writes only
    /// `interaction`; nothing is saved until `endRotation()`.
    public func rotation(byDegrees degrees: Double) {
        guard let session = gesture, session.kind == .rotation else { return }
        let target = session.startRotationDegrees + degrees
        let snapped = LayoutMath.snappedDegrees(target, snap: snap, base: planRotationDegrees)
        publishLivePose(session, position: session.startPosition, rotationDegrees: snapped, guides: [])
    }

    /// Finishes the rotation gesture: commits the live pose when the item turned.
    public func endRotation() {
        guard let session = gesture, session.kind == .rotation else { return }
        finishGesture(session)
    }

    // MARK: Buttons

    /// Turns the selected item by `degrees` (positive is counter-clockwise seen from
    /// above), snapped with the current `snap`, and saves.
    public func rotateSelected(byDegrees degrees: Double) {
        guard let placement = selectedPlacement else { return }
        let target = placement.rotationDegrees + degrees
        setRotation(degrees: target)
    }

    /// Sets the selected item's rotation, snapped with the current `snap`, and saves.
    /// Does nothing for a locked item.
    public func setRotation(degrees: Double) {
        guard canEdit, var placement = selectedPlacement, !placement.isLocked else { return }
        let snapped = LayoutMath.snappedDegrees(degrees, snap: snap, base: planRotationDegrees)
        guard snapped != placement.rotationDegrees else { return }
        placement.rotationDegrees = snapped
        commit(placement, coalescingSave: true)
    }

    /// Moves the selected item by `dx` / `dz` metres (the non-gesture alternative to
    /// dragging), within the plan plus `dragMarginMeters`, and saves. Never snaps; does
    /// nothing for a locked item.
    public func nudgeSelected(dx: Double, dz: Double) {
        guard canEdit, dx.isFinite, dz.isFinite, var placement = selectedPlacement, !placement.isLocked else { return }
        let offset = PlanPoint(x: dx, z: dz)
        let target = placement.position + offset
        let clamped = clampedToPlan(target)
        guard clamped != placement.position else { return }
        placement.position = clamped
        commit(placement, coalescingSave: true)
    }

    // MARK: Gesture internals

    /// Clears the gesture and `interaction` without touching the layout.
    func endGestureWithoutCommit() {
        gesture = nil
        interaction.clear()
    }

    private func startGesture(_ kind: LayoutGestureSession.Kind, on placement: FurniturePlacement) {
        let item = resolution.placements.first { $0.id == placement.id }?.item
        let others = resolution.placements.filter { $0.id != placement.id }
        let checker = item.map { item in
            LayoutLiveCollisionChecker(
                plan: plan, others: others, movingID: placement.id, movingItem: item, settings: validatorSettings
            )
        }
        let session = LayoutGestureSession(
            kind: kind,
            placementID: placement.id,
            startPosition: placement.position,
            startRotationDegrees: placement.rotationDegrees,
            item: item,
            snapContext: LayoutSnapEngine.Context(plan: plan, others: others),
            dimensionContext: LayoutDimensionProbe.Context(plan: plan),
            collisionChecker: checker
        )
        gesture = session
        publishLivePose(session, position: placement.position, rotationDegrees: placement.rotationDegrees, guides: [])
    }

    /// `position` snapped to walls and items; unchanged without an item or with snapping
    /// off. A snap the plan clamp would undo is dropped.
    private func snappedPosition(
        _ position: PlanPoint,
        session: LayoutGestureSession
    ) -> (position: PlanPoint, guides: [SnapGuide]) {
        guard let item = session.item, snapSettings.isSnappingEnabled else { return (position, []) }
        let result = LayoutSnapEngine.snap(
            position: position,
            rotationDegrees: session.startRotationDegrees,
            itemSize: SIMD2<Double>(item.widthMeters, item.depthMeters),
            context: session.snapContext,
            settings: snapSettings
        )
        guard clampedToPlan(result.position) == result.position else { return (position, []) }
        return result
    }

    /// Writes the live pose and its feedback (guides, wall distances, overlaps).
    private func publishLivePose(
        _ session: LayoutGestureSession,
        position: PlanPoint,
        rotationDegrees: Double,
        guides: [SnapGuide]
    ) {
        let pose = LivePlacementPose(placementID: session.placementID, position: position, rotationDegrees: rotationDegrees)
        var feedback = LayoutDragFeedback(guides: guides)
        if let item = session.item {
            if snapSettings.showsDimensions {
                let footprint = LayoutMath.footprint(
                    center: position,
                    widthMeters: item.widthMeters,
                    depthMeters: item.depthMeters,
                    rotationDegrees: rotationDegrees
                )
                feedback.dimensions = LayoutDimensionProbe.dimensions(
                    forFootprint: footprint, context: session.dimensionContext
                )
            }
            if let checker = session.collisionChecker {
                feedback.collidingPlacementIDs = checker.collidingPlacementIDs(
                    position: position, rotationDegrees: rotationDegrees
                )
            }
        }
        interaction.update(pose: pose, feedback: feedback)
    }

    /// Commits the live pose once (when it differs from the committed placement) and
    /// clears `interaction`.
    private func finishGesture(_ session: LayoutGestureSession) {
        let pose = interaction.livePose
        endGestureWithoutCommit()
        guard let pose, pose.placementID == session.placementID,
              let placement = layout?.placement(id: session.placementID)
        else { return }
        let moved = pose.applied(to: placement)
        guard moved.position != placement.position || moved.rotationDegrees != placement.rotationDegrees else { return }
        commit(moved)
    }
}

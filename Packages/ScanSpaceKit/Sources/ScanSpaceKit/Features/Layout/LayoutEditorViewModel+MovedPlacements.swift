import Foundation

/// Phase 10: taking over positions that were changed outside the 2D editor (the AR
/// try-on's "Apply to layout").
extension LayoutEditorViewModel {
    /// Moves and turns several placements of the open layout in ONE finished edit: one
    /// undo step, one save (in draft mode the result stays in memory), one validation.
    ///
    /// Only called after the user chose "Apply to layout"; nothing calls it on its own.
    ///
    /// Each pose is treated like the end of a drag: the position is kept within the plan
    /// plus `dragMarginMeters`, the rotation is wrapped into `0..<360` (not snapped: the
    /// user turned the item against the real room) and the placement's room is worked
    /// out again. Left out: unknown ids, locked placements, non-finite poses and poses
    /// that change nothing. A later pose for the same placement wins.
    ///
    /// - Returns: how many placements changed; 0 when editing is not possible right now
    ///   (not loaded, a layout operation or a gesture is running, no layout is open) or
    ///   nothing changed. Then no undo step is recorded and nothing is saved.
    @discardableResult
    public func applyMovedPlacements(_ poses: [LivePlacementPose]) -> Int {
        guard canEdit, gesture == nil, let current = layout else { return 0 }
        var updated = current
        var changedIDs = Set<UUID>()
        for pose in poses {
            let isFinite = pose.position.x.isFinite && pose.position.z.isFinite && pose.rotationDegrees.isFinite
            guard isFinite, let placement = current.placement(id: pose.placementID), !placement.isLocked else {
                continue
            }
            let position = clampedToPlan(pose.position)
            let rotation = LayoutMath.normalizedDegrees(pose.rotationDegrees)
            // Compared with the stored placement, so a later pose can restore it and the
            // rounding of a plan-to-world round trip does not count as a move.
            var moved = placement
            let isUnmoved = Self.isSamePose(pose.position, rotation, as: placement)
                || Self.isSamePose(position, rotation, as: placement)
            if !isUnmoved {
                moved.position = position
                moved.rotationDegrees = rotation
                moved.roomID = LayoutMath.roomID(containing: position, in: plan)
            }
            updated = updated.replacing(moved)
            changedIDs.insert(placement.id)
        }
        // A placement moved away and back again by two poses is not a change.
        let changedCount = changedIDs.filter { updated.placement(id: $0) != current.placement(id: $0) }.count
        guard changedCount > 0 else { return 0 }
        recordUndoStep(before: current)
        setLayout(updated)
        persist(updated)
        return changedCount
    }

    /// Differences up to this (metres, degrees) are rounding, not an edit.
    private static let unchangedTolerance: Double = 1e-9

    private static func isSamePose(
        _ position: PlanPoint,
        _ rotationDegrees: Double,
        as placement: FurniturePlacement
    ) -> Bool {
        let turn = LayoutMath.normalizedDegrees(rotationDegrees - placement.rotationDegrees)
        let turnDifference = Swift.min(turn, 360 - turn)
        return PlanGeometry.distance(position, placement.position) <= unchangedTolerance
            && turnDifference <= unchangedTolerance
    }
}

import Foundation

/// Phase 6 editing commands of the layout editor: undo and redo, duplicating and locking
/// the selected item, and the helpers views use to draw the item under the finger.
///
/// The signatures below are the contract between the editor logic and the 2D and 3D
/// editor views. Keep every name, parameter and return type.
///
/// Rules the full implementation follows:
/// - **Gestures do not touch `layout`.** `beginDrag` / `drag` / `beginRotation` /
///   `rotation(byDegrees:)` write the moving item's pose and its feedback (snap guides,
///   wall distances, overlaps) to `interaction`; `endDrag` / `endRotation` commit the
///   pose to `layout` once, save once and clear `interaction`. `cancelGesture` only
///   clears `interaction`.
/// - **Every finished edit is one undo step** (add, move, rotate, nudge, duplicate,
///   lock, remove, remove missing): the layout before the edit is pushed, at most
///   `undoLimit` steps are kept, and a new edit clears redo. Opening another layout
///   (also applying or saving a draft, which opens the stored result), loading or
///   discarding a draft clears both stacks.
/// - **Undo and redo are edits**: they replace the open layout and save it like any
///   other finished edit (in draft mode they stay in memory).
/// - **A locked item** is not moved, turned, nudged or removed (it can be selected,
///   unlocked and duplicated; the copy is unlocked).
/// - After every finished edit the open layout is validated off the main actor with
///   `validatorSettings`; the newest result lands in `validationReport`.
extension LayoutEditorViewModel {
    /// Undo steps kept per open layout.
    public static let undoLimit = 50
    /// How far (metres, along plan +x and +z) a duplicate is placed from its original.
    public static let duplicateOffsetMeters: Double = 0.3

    /// Restores the layout before the last finished edit. Does nothing when `canUndo`
    /// is `false` or editing is not possible.
    public func undo() {
        applyHistoryStep { history, current in history.undo(current: current) }
    }

    /// Restores the layout an `undo()` replaced. Does nothing when `canRedo` is `false`.
    public func redo() {
        applyHistoryStep { history, current in history.redo(current: current) }
    }

    /// Places an unlocked copy of the selected item `duplicateOffsetMeters` away (kept
    /// within the plan's bounds), selects it and saves.
    /// - Returns: the new placement's id; `nil` when nothing is selected, editing is not
    ///   possible (also during a gesture) or the layout is full.
    @discardableResult
    public func duplicateSelected() -> UUID? {
        guard canEdit, gesture == nil, let current = layout, let original = selectedPlacement else { return nil }
        guard current.placements.count < LayoutLimits.maxPlacements else { return nil }
        let offset = PlanPoint(x: Self.duplicateOffsetMeters, z: Self.duplicateOffsetMeters)
        let target = original.position + offset
        let position = plan.bounds.map { LayoutMath.clamped(target, to: $0) } ?? target
        let copy = FurniturePlacement(
            itemID: original.itemID,
            position: position,
            rotationDegrees: original.rotationDegrees,
            roomID: LayoutMath.roomID(containing: position, in: plan),
            isLocked: false
        )
        let updated = current.adding(copy)
        recordUndoStep(before: current)
        setLayout(updated)
        selectedPlacementID = copy.id
        persist(updated)
        return copy.id
    }

    /// Locks or unlocks the selected item and saves. Ignored during a gesture.
    public func toggleLockSelected() {
        guard canEdit, gesture == nil, let current = layout, var placement = selectedPlacement else { return }
        placement.isLocked.toggle()
        let updated = current.replacing(placement)
        recordUndoStep(before: current)
        setLayout(updated)
        persist(updated)
    }

    /// `true` when the selected item is locked.
    public var isSelectedLocked: Bool { selectedPlacement?.isLocked ?? false }

    /// `true` when the selected item can be moved, turned or removed right now.
    public var canTransformSelected: Bool {
        guard canEdit, let placement = selectedPlacement else { return false }
        return !placement.isLocked
    }

    /// Placements with a problem in the last full validation (empty before the first one).
    public var violatingPlacementIDs: Set<UUID> { validationReport?.violatingPlacementIDs ?? [] }

    /// The placement as it is shown right now: the committed one, moved to the live pose
    /// while it is being dragged or rotated. `nil` for an unknown id.
    public func displayedPlacement(id: UUID) -> FurniturePlacement? {
        guard let placement = layout?.placement(id: id) else { return nil }
        guard let pose = interaction.livePose else { return placement }
        return pose.applied(to: placement)
    }

    /// The item being dragged or rotated at its live pose, for drawing it on top of the
    /// static plan; `nil` when no gesture is running or its item is missing.
    public var liveResolvedPlacement: ResolvedPlacement? {
        guard let pose = interaction.livePose,
              let resolved = resolution.placements.first(where: { $0.id == pose.placementID })
        else { return nil }
        return ResolvedPlacement(placement: pose.applied(to: resolved.placement), item: resolved.item)
    }
}

import Foundation
import simd

/// The two modes and their items: placing one, selecting, moving, and handing moved
/// items back to the layout.
extension ARTryOnViewModel {
    // MARK: Modes

    /// Shows the other mode's items. Each mode keeps what it had.
    public func setMode(_ newMode: ARTryOnMode) {
        guard newMode != mode else { return }
        clearNotice()
        mode = newMode
        // A single item is the only thing to move, so it is selected at once.
        selectedItemID = newMode == .placeItem ? placedItem?.id : nil
        showContent()
    }

    /// Gives the session everything the current mode shows.
    func showContent() {
        guard isRunning else { return }
        session?.setItems(items)
        session?.setMarkers(shownMarkers)
        session?.setSelectedItem(selectedItemID)
        syncInteraction()
    }

    // MARK: Place an item

    /// The next floor tap, or `placeAtScreenCenter()`, puts `item` down in place of the
    /// one shown now.
    public func choose(item: FurnitureItem) {
        guard mode == .placeItem else { return }
        clearNotice()
        itemToPlace = item
        isPlacing = true
        syncInteraction()
    }

    /// Puts the item chosen last down once more, somewhere else.
    public func placeAgain() {
        guard mode == .placeItem, itemToPlace != nil else { return }
        clearNotice()
        isPlacing = true
        syncInteraction()
    }

    /// Places the chosen item under the reticle: the button for a tap on the floor.
    public func placeAtScreenCenter() {
        guard mode == .placeItem, interaction == .markFloor else { return }
        guard let hit = session?.floorHitAtScreenCenter() else {
            show(ARTryOnTexts.noFloorAtCenter)
            return
        }
        place(at: hit)
        syncInteraction()
    }

    private func place(at hit: ARFloorHit) {
        guard let item = itemToPlace else { return }
        clearNotice()
        let yaw = Self.yawFacingUser(front: item.front, cameraYawRadians: session?.cameraPose()?.yawRadians ?? 0)
        let pose = FurniturePose3D(position: hit.position, yawRadians: yaw)
        guard let placed = ARTryOnItem(item: item, id: UUID(), pose: pose) else {
            show(ARTryOnTexts.itemNotPlaceable)
            return
        }
        placedItem = placed
        selectedItemID = placed.id
        isPlacing = false
        session?.setItems(items)
        session?.setSelectedItem(placed.id)
    }

    /// The yaw that turns an item's front towards the person holding the phone.
    ///
    /// A camera with yaw `c` looks along `(−sin c, −cos c)` in world `(x, z)`, so the user
    /// is in the direction `(sin c, cos c)`. That is where the local +Z axis of an item
    /// with yaw `c` points. An item whose front is another side is turned back by that
    /// side's quarter turns.
    static func yawFacingUser(front: FurnitureFront, cameraYawRadians: Double) -> Double {
        let frontTurn = Double(front.quarterTurnsFromPositiveZ) * .pi / 2
        return PlanAlignment.wrappedRadians(cameraYawRadians - frontTurn)
    }

    // MARK: Touches

    /// A tap on the floor marks or places; while items can be moved it clears the
    /// selection.
    func floorWasTapped(_ hit: ARFloorHit) {
        switch interaction {
        case .none:
            break
        case .markFloor:
            if mode == .placeItem { place(at: hit) } else { recordMark(hit) }
        case .moveItems:
            select(itemID: nil)
        }
    }

    /// Selects an item shown now; `nil` clears the selection. Unknown ids are ignored.
    public func select(itemID: UUID?) {
        guard itemID != selectedItemID else { return }
        if let itemID, !items.contains(where: { $0.id == itemID }) { return }
        selectedItemID = itemID
        session?.setSelectedItem(itemID)
    }

    /// A drag or a turn ended. The session already shows the item there.
    func itemWasMoved(_ id: UUID, to pose: FurniturePose3D) {
        guard pose.isFinite, let item = items.first(where: { $0.id == id }), item.isMovable else { return }
        store(pose, forItemID: id)
    }

    // MARK: Moving without gestures

    public var canMoveSelected: Bool {
        guard phase == .ready, let item = selectedItem else { return false }
        return item.isMovable
    }

    /// Moves the selected item as seen from the phone, in metres
    /// (`itemNudgeStepMeters` per press).
    public func nudgeSelected(right: Double, forward: Double) {
        let yaw = session?.cameraPose()?.yawRadians ?? 0
        changeSelectedPose { $0.moved(right: right, forward: forward, cameraYawRadians: yaw) }
    }

    /// Turns the selected item about its own axis (`itemTurnStepDegrees` per press).
    /// Positive is counter-clockwise seen from above.
    public func turnSelected(byDegrees degrees: Double) {
        changeSelectedPose { $0.turned(byRadians: degrees * .pi / 180) }
    }

    private func changeSelectedPose(_ change: (FurniturePose3D) -> FurniturePose3D) {
        guard canMoveSelected, let item = selectedItem else { return }
        let pose = change(item.pose)
        guard pose.isFinite, pose != item.pose else { return }
        store(pose, forItemID: item.id)
        session?.setPose(pose, forItemID: item.id)
    }

    /// Keeps a new world pose; for a layout item also its place in the plan.
    private func store(_ pose: FurniturePose3D, forItemID id: UUID) {
        switch mode {
        case .placeItem:
            placedItem?.pose = pose
        case .wholeLayout:
            guard let alignment, let index = layoutItems.firstIndex(where: { $0.id == id }) else { return }
            layoutItems[index].pose = pose
            planPoses[id] = pose.inPlan(alignment)
            movedItemIDs.insert(id)
        }
    }

    // MARK: Handing back to the layout

    public var movedItemCount: Int { movedItemIDs.count }
    public var hasMovedItems: Bool { !movedItemIDs.isEmpty }

    /// "Apply to layout" is available: the plan is aligned and something was moved.
    public var canApplyToLayout: Bool {
        mode == .wholeLayout && phase == .ready && alignment != nil && hasMovedItems
    }

    /// The moved items as the layout editor takes them
    /// (`LayoutEditorViewModel.applyMovedPlacements`), in layout order. Locked items are
    /// never among them.
    public func movedPlacementPoses() -> [LivePlacementPose] {
        solids.compactMap { solid in
            guard movedItemIDs.contains(solid.id), !lockedPlacementIDs.contains(solid.id) else { return nil }
            return planPoses[solid.id]?.livePose(placementID: solid.id)
        }
    }

    /// The layout took the moved items over: nothing counts as moved any more, and the
    /// items stay where they are.
    public func didApplyToLayout() {
        movedItemIDs = []
    }
}

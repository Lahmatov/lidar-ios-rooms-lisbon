import Foundation

// Selecting, and what a tap does with each tool.
extension PlanEditorViewModel {
    /// Selects (or with `nil` deselects) without touching the plan: VoiceOver, lists.
    public func select(_ selection: PlanEditSelection?) {
        guard acceptsEdits else { return }
        if let selection, !PlanEditRows.contains(selection, in: state.plan) { return }
        errorMessage = nil
        setSelection(selection)
    }

    /// Changes the selection and its property panel. Another wall starts with its end as
    /// the moving end again.
    func setSelection(_ newSelection: PlanEditSelection?) {
        guard newSelection != selection else { return }
        selection = newSelection
        if movingEnd != .end { movingEnd = .end }
        refreshProperties()
    }

    /// A tap on the plan, in plan metres, with the touch tolerance in metres. What it
    /// does depends on the tool: select, add a feature to the wall under the point, set
    /// the start or the end of a new wall, or delete.
    /// - Returns: whether the tap hit something or did something.
    @discardableResult
    public func tap(atPlanPoint point: PlanPoint, tolerance: Double) -> Bool {
        guard acceptsTouches, Self.isUsable(point, tolerance: tolerance) else { return false }
        switch tool {
        case .select:
            return selectElement(at: point, tolerance: tolerance)
        case .addDoor, .addWindow, .addOpening:
            guard let kind = tool.featureKind else { return false }
            return addFeature(kind, at: point, tolerance: tolerance)
        case .addWall:
            return placeWallEnd(at: point, tolerance: tolerance)
        case .delete:
            // Corners belong to their walls, so none is offered here.
            let hit = PlanEditHitTester.selection(at: point, in: state.plan, tolerance: tolerance, current: nil)
            guard let target = hit else {
                statusMessage = tool.hint
                return false
            }
            delete(target)
            return true
        }
    }

    static func isUsable(_ point: PlanPoint, tolerance: Double) -> Bool {
        point.x.isFinite && point.z.isFinite && tolerance.isFinite && tolerance >= 0
    }

    private func selectElement(at point: PlanPoint, tolerance: Double) -> Bool {
        let hit = PlanEditHitTester.selection(
            at: point, in: state.plan, tolerance: tolerance, current: selection
        )
        let hadSelection = selection != nil
        select(hit)
        return hit != nil || hadSelection
    }

    // MARK: Adding by tap

    private func addFeature(_ kind: FloorPlan.WallFeature.Kind, at point: PlanPoint, tolerance: Double) -> Bool {
        guard let hit = PlanEditHitTester.wall(at: point, in: state.plan, tolerance: tolerance),
              let wall = state.plan.wall(id: hit.wallID)
        else {
            statusMessage = tool.hint
            return false
        }
        let offset = PlanEditPlacement.clampedCenter(
            hit.offset, width: PlanFeatureDefaults.width(of: kind), wallLength: wall.length
        )
        return addDefaultFeature(kind, to: wall, centerOffset: offset)
    }

    /// The first tap keeps the start of the wall, the second adds the wall. When the wall
    /// is refused, the start stays, so another end can be tapped.
    private func placeWallEnd(at point: PlanPoint, tolerance: Double) -> Bool {
        let settings = PlanEditPlacement.snapSettings(tolerance: tolerance)
        guard let start = wallDraftStart else {
            let snapped = PlanEditSnapEngine.snap(
                point, anchors: [], in: state.plan, ignoredWallIDs: [], settings: settings
            )
            wallDraftStart = snapped.point
            errorMessage = nil
            statusMessage = "Wall start set. Now tap where the wall ends."
            // Shows the start without a gesture running.
            interaction.update(wallDraftPreview(from: snapped.point, to: snapped.point, guides: snapped.guides))
            return true
        }
        let end = PlanEditSnapEngine.snap(
            point, anchors: [start], in: state.plan, ignoredWallIDs: [], settings: settings
        ).point
        guard PlanEditPlacement.isLongEnough(from: start, to: end) else {
            errorMessage = PlanEditPlacement.wallDraftTooShortMessage
            return false
        }
        let wallID = makeID()
        let operation = PlanEditPlacement.addWallOperation(
            id: wallID, newRoomID: makeID(), from: start, to: end, height: newWallHeight(near: start)
        )
        return perform(operation, selecting: .wall(wallID), status: PlanEditPlacement.wallAddedStatus)
    }

    /// Forgets the tapped start of a wall and its mark.
    func clearWallDraft() {
        guard wallDraftStart != nil else { return }
        wallDraftStart = nil
        interaction.end()
    }

    // MARK: Deleting

    /// Deletes the selection. An outer wall asks first (`pendingConfirmation`).
    public func deleteSelection() {
        guard let selection else { return }
        delete(selection)
    }

    private func delete(_ target: PlanEditSelection) {
        switch target {
        case .wall(let wallID):
            deleteWall(wallID, confirmsOuterWall: false)
        case .feature(let ref):
            let name = PlanEditRows.title(of: target, in: state.plan)
            perform(.feature(.delete(ref))) { _ in "\(name) deleted." }
        case .corner:
            errorMessage = "A corner can't be deleted. Select one of its walls instead."
        }
    }

    func deleteWall(_ wallID: UUID, confirmsOuterWall: Bool) {
        let name = PlanElementNaming.wallName(wallID, in: state.plan)
        perform(.wall(.deleteWall(wallID: wallID, confirmsOuterWall: confirmsOuterWall))) { outcome in
            for case .roomsMerged(let roomID, _) in outcome.finishChanges {
                let room = PlanElementNaming.roomName(roomID, in: outcome.state.plan)
                return "\(name) deleted. The rooms on both sides are now one room, \(room)."
            }
            return "\(name) deleted."
        }
    }
}

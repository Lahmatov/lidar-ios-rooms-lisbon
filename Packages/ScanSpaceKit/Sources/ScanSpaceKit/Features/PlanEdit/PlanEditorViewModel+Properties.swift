import Foundation

// The property panel's number fields and buttons. Every one of them works without
// touching the drawing.
extension PlanEditorViewModel {
    static let selectWallMessage = "Select a wall first."
    static let selectFeatureMessage = "Select a door, a window or an opening first."
    /// A step shorter than this (metres) along the only possible direction moves nothing.
    static let minimumNudgeMeters: Double = 1e-6

    var selectedWall: FloorPlan.Wall? {
        guard case .wall(let wallID)? = selection else { return nil }
        return state.plan.wall(id: wallID)
    }

    var selectedFeatureRef: PlanFeatureRef? {
        guard case .feature(let ref)? = selection else { return nil }
        return ref
    }

    // MARK: Typed values

    /// Parses `text` (locale-aware, in the Settings unit) and applies it to the selection.
    /// - Returns: `false` when the text is not a number or the edit was refused
    ///   (`errorMessage` says why).
    @discardableResult
    public func setValue(_ text: String, for field: PlanEditField) -> Bool {
        guard acceptsEdits else { return false }
        let input = PlanEditFieldFormat.parse(text, unit: lengthUnit)
        guard case .meters(let meters) = input else {
            errorMessage = PlanEditFieldFormat.message(for: input, field: field, unit: lengthUnit, locale: locale)
            return false
        }
        if isShown(meters, in: field) {
            // The field was left without a change. Applying the rounded text would move
            // the wall by a fraction of a millimetre.
            errorMessage = nil
            return true
        }
        switch field {
        case .wallLength, .wallHeight, .wallThickness:
            return setWallValue(meters, for: field)
        case .featureWidth, .featureHeight, .featureSillHeight, .featureOffset:
            return setFeatureValue(meters, for: field)
        }
    }

    /// Whether the field already shows this value. Never for a value that goes to every
    /// wall of the room: the other walls may differ.
    private func isShown(_ meters: Double, in field: PlanEditField) -> Bool {
        if appliesWallSizeToRoom, field == .wallHeight || field == .wallThickness { return false }
        guard let row = properties?.rows.first(where: { $0.field == field }) else { return false }
        return PlanEditFieldFormat.parse(row.text, unit: lengthUnit) == .meters(meters)
    }

    private func setWallValue(_ meters: Double, for field: PlanEditField) -> Bool {
        guard let wall = selectedWall else {
            errorMessage = Self.selectWallMessage
            return false
        }
        let length = style.length(meters)
        if field == .wallLength {
            let name = PlanElementNaming.wallName(wall.id, in: state.plan)
            let operation = PlanWallOperation.setLength(
                wallID: wall.id, meters: meters, movingEnd: movingEnd, lock: state.isLocked(wallID: wall.id)
            )
            return perform(.wall(operation)) { _ in "\(name) is now \(length) long." }
        }
        let target = wallSizeTarget(for: wall)
        let isHeight = field == .wallHeight
        let operation: PlanWallOperation = isHeight
            ? .setHeight(wallIDs: target.wallIDs, meters: meters)
            : .setThickness(wallIDs: target.wallIDs, meters: meters)
        let adjective = isHeight ? "high" : "thick"
        return perform(.wall(operation)) { _ in "\(target.name) now \(length) \(adjective)." }
    }

    /// The walls a typed height or thickness goes to, and how a sentence about them starts.
    private func wallSizeTarget(for wall: FloorPlan.Wall) -> (wallIDs: [UUID], name: String) {
        guard appliesWallSizeToRoom, let roomID = wall.roomID else {
            return ([wall.id], "\(PlanElementNaming.wallName(wall.id, in: state.plan)) is")
        }
        let wallIDs = state.plan.walls.filter { $0.roomID == roomID }.map(\.id)
        return (wallIDs, "All walls of \(PlanElementNaming.roomName(roomID, in: state.plan)) are")
    }

    private func setFeatureValue(_ meters: Double, for field: PlanEditField) -> Bool {
        guard let ref = selectedFeatureRef else {
            errorMessage = Self.selectFeatureMessage
            return false
        }
        let name = PlanEditRows.title(of: .feature(ref), in: state.plan)
        let length = style.length(meters)
        switch field {
        case .featureWidth:
            return perform(.feature(.resize(ref, width: meters, anchor: .center))) { _ in
                "\(name) is now \(length) wide."
            }
        case .featureHeight:
            return perform(.feature(.setHeight(ref, meters: meters))) { _ in "\(name) is now \(length) high." }
        case .featureSillHeight:
            return perform(.feature(.setSillHeight(ref, meters: meters))) { _ in
                "\(name) now has a sill height of \(length)."
            }
        case .featureOffset:
            // The field is the distance to the nearer end, the operation wants the centre.
            let width = PlanEditRows.findFeature(ref, in: state.plan)?.length ?? 0
            return perform(.feature(.move(ref, centerOffset: meters + width / 2))) { _ in
                "\(name) is now \(length) from the wall's start."
            }
        case .wallLength, .wallHeight, .wallThickness:
            return false
        }
    }

    // MARK: Buttons

    /// Chooses which end of the selected wall a typed length moves.
    public func setMovingEnd(_ end: PlanWallEnd) {
        guard acceptsEdits, movingEnd != end else { return }
        movingEnd = end
        refreshProperties()
    }

    /// Locks the selected wall's current length, or unlocks it.
    public func setLock(_ isLocked: Bool) {
        guard acceptsEdits else { return }
        guard let wall = selectedWall else {
            errorMessage = Self.selectWallMessage
            return
        }
        let name = PlanElementNaming.wallName(wall.id, in: state.plan)
        let length = style.length(wall.length)
        perform(.wall(.setLock(wallID: wall.id, isLocked: isLocked))) { _ in
            isLocked ? "\(name) is locked at \(length)." : "\(name) is unlocked."
        }
    }

    public func flipDoorSwing(_ flip: DoorSwingFlip) {
        guard acceptsEdits else { return }
        guard let ref = selectedFeatureRef, ref.kind == .door else {
            errorMessage = "Select a door first."
            return
        }
        let name = PlanEditRows.title(of: .feature(ref), in: state.plan)
        perform(.feature(.flipDoorSwing(doorID: ref.id, flip: flip))) { _ in
            switch flip {
            case .side: "\(name) now opens to the other side."
            case .hinge: "\(name) now has its hinges at the other end."
            }
        }
    }

    // MARK: Nudging

    /// Moves the selection by whole nudge steps without dragging. `dx` and `dz` are steps
    /// along the plan's axes (x to the right, z down on screen): a wall moves along its
    /// normal, a feature along its wall, a corner freely.
    public func nudgeSelection(dx: Int, dz: Int) {
        guard acceptsEdits, let selection, dx != 0 || dz != 0 else { return }
        let step = PlanPoint(x: Double(dx) * Self.nudgeStepMeters, z: Double(dz) * Self.nudgeStepMeters)
        let name = PlanEditRows.title(of: selection, in: state.plan)
        guard let operation = nudgeOperation(for: selection, step: step) else {
            errorMessage = "\(name) can't move in this direction."
            return
        }
        perform(operation) { _ in "\(name) moved." }
    }

    /// `nil` when the selection cannot move in the direction of `step`.
    private func nudgeOperation(for selection: PlanEditSelection, step: PlanPoint) -> PlanEditOperation? {
        switch selection {
        case .wall(let wallID):
            guard let wall = state.plan.wall(id: wallID),
                  let direction = PlanGeometry.direction(from: wall.start, to: wall.end)
            else { return nil }
            let meters = PlanGeometry.dot(step, PlanGeometry.normal(of: direction, side: .right))
            guard abs(meters) >= Self.minimumNudgeMeters else { return nil }
            return .wall(.moveAlongNormal(wallID: wallID, meters: meters))
        case .corner(let wallID, let end):
            guard let wall = state.plan.wall(id: wallID) else { return nil }
            let position = end == .start ? wall.start : wall.end
            return .wall(.moveCorner(wallID: wallID, end: end, to: position + step))
        case .feature(let ref):
            guard let placed = PlanEditRows.placedFeature(ref, in: state.plan),
                  let direction = PlanGeometry.direction(from: placed.wall.start, to: placed.wall.end)
            else { return nil }
            let meters = PlanGeometry.dot(step, direction)
            guard abs(meters) >= Self.minimumNudgeMeters else { return nil }
            let center = PlanEditGeometry.extent(of: placed.feature, on: placed.wall).center
            return .feature(.move(ref, centerOffset: center + meters))
        }
    }
}

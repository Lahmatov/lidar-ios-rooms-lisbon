import Foundation

// Editing commands. Every command makes a new document and passes it to `commit`, which
// ignores no-ops and blocked states, records the undo step and schedules the save. Every
// stored finish is `clamped()`.
extension FinishesEditorViewModel {
    // MARK: Selection

    /// The rooms finishes can be chosen for (walls without a room have none).
    public var rooms: [RoomSurfaceMeasurement] { report.rooms.filter { $0.roomID != nil } }

    public var selectedRoom: RoomSurfaceMeasurement? {
        guard let selectedRoomID else { return nil }
        return report.room(id: selectedRoomID)
    }

    /// The surface list of the selected room.
    public var surfaceRows: [FinishSurfaceRow] {
        guard let room = selectedRoom, let roomID = selectedRoomID else { return [] }
        return FinishSurfaceRows.rows(room: room, finishes: document.finishes(forRoom: roomID), locale: locale)
    }

    /// Shown when part of the selected room's outline has no wall in the scan, else `nil`.
    public var missingWallsNote: String? {
        guard let room = selectedRoom else { return nil }
        return FinishEstimateText.missingWallsNote(metres: room.missingWallLength, unit: lengthUnit, locale: locale)
    }

    public func selectRoom(_ roomID: UUID?) {
        guard let roomID, roomID != selectedRoomID, report.room(id: roomID) != nil else { return }
        coalescingKey = nil
        selectedRoomID = roomID
        selectedSurface = .wallDefault
    }

    public func select(_ surface: RoomSurface) {
        guard surface != selectedSurface else { return }
        coalescingKey = nil
        selectedSurface = surface
    }

    /// What is stored for the surface of the selected room (for a wall face: its own
    /// finish only).
    public func finish(for surface: RoomSurface) -> FinishSpec? {
        guard let selectedRoomID else { return nil }
        return document.finishes(forRoom: selectedRoomID).finish(for: surface)
    }

    /// The currency a new price starts with, as in the catalog.
    public var defaultCurrencyCode: String { locale.currency?.identifier ?? "EUR" }

    // MARK: Finishes

    /// Sets (or with `nil` removes) the finish of a surface of the selected room. A kind
    /// the surface does not allow is ignored.
    public func setFinish(_ spec: FinishSpec?, for surface: RoomSurface) {
        setFinish(spec, for: surface, coalescing: nil)
    }

    private func setFinish(_ spec: FinishSpec?, for surface: RoomSurface, coalescing field: String?) {
        guard let selectedRoomID else { return }
        if let spec, !surface.surfaceKind.allowedKinds.contains(spec.kind) { return }
        let edited = document.setting(spec?.clamped(), for: surface, inRoom: selectedRoomID)
        commit(edited, coalescing: field.map { "\(selectedRoomID)|\(surface)|\($0)" })
    }

    /// Changes the kind; `nil` is "not chosen".
    public func setKind(_ kind: FinishKind?, for surface: RoomSurface) {
        guard let kind else {
            setFinish(nil, for: surface)
            return
        }
        guard let current = finish(for: surface) else {
            setFinish(FinishSpec(kind: kind), for: surface)
            return
        }
        var changed = current.settingKind(kind)
        if current.color == FinishSpec.defaultColor(for: current.kind) {
            changed.color = FinishSpec.defaultColor(for: kind)
        }
        setFinish(changed, for: surface)
    }

    /// Gives a wall face its own finish, starting as a copy of the room's wall default.
    public func overrideWall(_ face: WallFaceRef) {
        guard finish(for: .wallFace(face)) == nil else { return }
        setFinish(finish(for: .wallDefault) ?? FinishSpec(kind: .noFinish), for: .wallFace(face))
    }

    /// The face follows the room's wall default again.
    public func clearOverride(_ face: WallFaceRef) {
        setFinish(nil, for: .wallFace(face))
    }

    private func update(_ surface: RoomSurface, coalescing field: String?, _ change: (inout FinishSpec) -> Void) {
        guard var spec = finish(for: surface) else { return }
        change(&spec)
        setFinish(spec, for: surface, coalescing: field)
    }

    public func setName(_ name: String, for surface: RoomSurface) {
        update(surface, coalescing: "name") { $0.name = name }
    }

    /// - Parameter isContinuous: `true` for a colour picker being dragged (one undo step,
    ///   until the picker pauses for the save delay or another edit is made).
    public func setColor(_ color: FurnitureColor, for surface: RoomSurface, isContinuous: Bool = false) {
        update(surface, coalescing: isContinuous ? Self.continuousColorField : nil) { $0.color = color }
    }

    public func setPrice(_ price: FurniturePrice?, for surface: RoomSurface) {
        update(surface, coalescing: "price") { $0.unitPrice = price }
    }

    /// Stores changed parameters. `field` names what is edited, so typing is one undo
    /// step. A product of another kind than the finish is ignored.
    public func setProduct(_ product: FinishProduct, for surface: RoomSurface, field: String? = nil) {
        guard finish(for: surface)?.kind == product.kind else { return }
        update(surface, coalescing: field) { $0 = $0.settingProduct(product) }
    }

    /// The next edit of the same field is a new undo step (the field lost the focus).
    public func endEditingStep() {
        coalescingKey = nil
    }

    // MARK: Whole rooms

    /// Room-wide surfaces only, and only when a finish is chosen and there is another room.
    public func canApplyToAllRooms(_ surface: RoomSurface) -> Bool {
        if case .wallFace = surface { return false }
        return rooms.count > 1 && finish(for: surface) != nil
    }

    /// Copies the selected room's finish of `surface` to every room. Wall overrides stay.
    public func applyToAllRooms(_ surface: RoomSurface) {
        guard canApplyToAllRooms(surface), let spec = finish(for: surface) else { return }
        let roomIDs = rooms.compactMap { $0.roomID }
        commit(document.setting(spec, for: surface, inRooms: roomIDs))
    }

    public func resetRoom() {
        guard let selectedRoomID else { return }
        commit(document.replacing(RoomFinishes(roomID: selectedRoomID)))
    }

    /// Removes every choice, also of rooms that are no longer in the plan.
    public func resetAll() {
        var edited = document
        edited.rooms = []
        commit(edited)
    }

    /// Wall height of rooms without walls; a value outside the allowed range is ignored.
    public func setAssumedWallHeight(_ metres: Double) {
        guard FinishBounds.isValid(metres, in: FinishesDocument.assumedWallHeightRange) else { return }
        var edited = document
        edited.assumedWallHeight = metres
        commit(edited, coalescing: "assumedWallHeight")
    }

    // MARK: History

    public func undo() {
        guard canEdit, let previous = history.undo(current: document) else { return }
        coalescingKey = nil
        apply(previous)
    }

    public func redo() {
        guard canEdit, let next = history.redo(current: document) else { return }
        coalescingKey = nil
        apply(next)
    }

    private func commit(_ edited: FinishesDocument, coalescing key: String? = nil) {
        guard canEdit, edited != document else { return }
        if key == nil || key != coalescingKey { history.record(document) }
        coalescingKey = key
        apply(edited)
    }
}

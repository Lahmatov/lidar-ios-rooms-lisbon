import Foundation

// Furniture found by the room scan is drawn with the same procedural models as catalog
// items: a detected sofa looks like a sofa in 3D and in the 2D plan, not like a box.

extension ParametricModelRequest {
    /// The main colour of scanned furniture: the neutral grey that sets what is already in
    /// the room apart from the items the user places.
    public static var scannedObjectColor: FurnitureColor { Scene3DAppearance.standard.objectDefault.color }

    /// The model of a scanned object: its category's furniture in its measured size, front
    /// on +Z (as in "Add to my furniture", `FurnitureItemMapper`).
    ///
    /// `nil` when there is nothing better than a box: the category has no furniture model
    /// (fireplace, stairs, unknown) or the size is unusable.
    public init?(
        scannedObject object: FloorPlan.ExistingObject,
        color: FurnitureColor = ParametricModelRequest.scannedObjectColor
    ) {
        guard let item = FurnitureItemMapper.item(from: object), item.category != .other else { return nil }
        self.init(item: item)
        self.color = color
    }

    /// The same for the 3D shell's box of the object; `nil` for walls, doors and windows.
    public init?(
        scannedSolid solid: PlanSolid,
        color: FurnitureColor = ParametricModelRequest.scannedObjectColor
    ) {
        guard solid.kind == .object, let category = solid.category else { return nil }
        let object = FloorPlan.ExistingObject(
            id: solid.elementID,
            category: category,
            center: PlanPoint(x: solid.center.x, z: solid.center.z),
            width: solid.size.x,
            depth: solid.size.z,
            height: solid.size.y
        )
        self.init(scannedObject: object, color: color)
    }
}

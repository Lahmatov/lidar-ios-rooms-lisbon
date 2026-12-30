import Foundation

/// Turns what a room scan found into catalog items ("Add to my furniture").
public enum FurnitureItemMapper {
    /// - Returns: `nil` when the size is not finite, not positive or outside
    ///   `FurnitureItem.sizeRangeCm` once rounded to 0.1 cm.
    public static func item(
        from object: FloorPlan.ExistingObject,
        name: String? = nil,
        id: UUID = UUID()
    ) -> FurnitureItem? {
        guard let width = roundedCentimetres(object.width),
              let depth = roundedCentimetres(object.depth),
              let height = roundedCentimetres(object.height)
        else { return nil }
        let furnitureCategory = category(forPlanCategory: object.category)
        return FurnitureItem(
            id: id,
            name: name ?? PlanObjectCategory.displayName(for: object.category),
            category: furnitureCategory,
            widthCm: width,
            depthCm: depth,
            heightCm: height,
            front: .positiveZ,
            color: GenericFurnitureCatalog.defaultColor(for: furnitureCategory),
            source: .roomplan,
            isVerified: true
        )
    }

    public static func category(forPlanCategory category: String) -> FurnitureCategory {
        switch category {
        case PlanObjectCategory.sofa: .sofa
        case PlanObjectCategory.chair: .chair
        case PlanObjectCategory.bed: .bed
        case PlanObjectCategory.table: .table
        case PlanObjectCategory.storage: .storage
        case PlanObjectCategory.television: .television
        case PlanObjectCategory.refrigerator, PlanObjectCategory.stove, PlanObjectCategory.oven,
             PlanObjectCategory.dishwasher, PlanObjectCategory.washerDryer:
            .appliance
        case PlanObjectCategory.sink, PlanObjectCategory.toilet, PlanObjectCategory.bathtub:
            .bathroom
        default: .other
        }
    }

    private static func roundedCentimetres(_ meters: Double) -> Double? {
        guard meters.isFinite, meters > 0 else { return nil }
        let tenthsOfCentimetre = (meters * FurnitureItem.centimetresPerMetre * 10).rounded()
        let centimetres = tenthsOfCentimetre / 10
        guard FurnitureItem.sizeRangeCm.contains(centimetres) else { return nil }
        return centimetres
    }
}

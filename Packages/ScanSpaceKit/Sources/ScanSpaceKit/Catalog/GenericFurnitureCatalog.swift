import Foundation

/// The built-in generic furniture: plain boxes with typical sizes. The ids are stable and
/// the numbers below are never reused or renumbered, because layouts refer to them.
public enum GenericFurnitureCatalog {
    public static let items: [FurnitureItem] = [
        make(1, "Sofa", .sofa, 220, 95, 85),
        make(2, "Armchair", .armchair, 85, 85, 90),
        make(3, "Double bed 160 × 200", .bed, 160, 200, 45),
        make(4, "Single bed 90 × 200", .bed, 90, 200, 45),
        make(5, "Wardrobe", .wardrobe, 100, 60, 200),
        make(6, "Dining table", .table, 160, 90, 75),
        make(7, "Dining chair", .chair, 45, 50, 90),
        make(8, "Desk", .desk, 120, 60, 75),
        make(9, "TV unit", .tvUnit, 160, 40, 50),
        make(10, "Bookshelf", .bookshelf, 80, 30, 200),
        make(11, "Crib", .crib, 66, 126, 90),
    ]

    /// A new generic item with a fresh id and the category's colour. The caller validates
    /// and saves it.
    public static func customItem(name: String, category: FurnitureCategory, size: FurnitureSize) -> FurnitureItem {
        FurnitureItem(
            name: name,
            category: category,
            widthCm: size.widthCm,
            depthCm: size.depthCm,
            heightCm: size.heightCm,
            color: defaultColor(for: category),
            source: .generic
        )
    }

    /// The colour of the box that stands in for an item of `category`.
    public static func defaultColor(for category: FurnitureCategory) -> FurnitureColor {
        switch category {
        case .sofa: FurnitureColor(red: 0.45, green: 0.52, blue: 0.62)
        case .armchair: FurnitureColor(red: 0.58, green: 0.50, blue: 0.42)
        case .chair: FurnitureColor(red: 0.68, green: 0.55, blue: 0.38)
        case .bed: FurnitureColor(red: 0.78, green: 0.74, blue: 0.82)
        case .crib: FurnitureColor(red: 0.90, green: 0.82, blue: 0.70)
        case .table: FurnitureColor(red: 0.72, green: 0.56, blue: 0.38)
        case .desk: FurnitureColor(red: 0.66, green: 0.52, blue: 0.36)
        case .wardrobe: FurnitureColor(red: 0.80, green: 0.76, blue: 0.68)
        case .storage: FurnitureColor(red: 0.74, green: 0.70, blue: 0.62)
        case .bookshelf: FurnitureColor(red: 0.62, green: 0.46, blue: 0.32)
        case .tvUnit: FurnitureColor(red: 0.30, green: 0.30, blue: 0.33)
        case .television: FurnitureColor(red: 0.12, green: 0.12, blue: 0.14)
        case .appliance: FurnitureColor(red: 0.82, green: 0.84, blue: 0.86)
        case .bathroom: FurnitureColor(red: 0.88, green: 0.92, blue: 0.94)
        case .lighting: FurnitureColor(red: 0.95, green: 0.88, blue: 0.60)
        case .other: .neutral
        }
    }

    private static func make(
        _ index: UInt16,
        _ name: String,
        _ category: FurnitureCategory,
        _ width: Double,
        _ depth: Double,
        _ height: Double
    ) -> FurnitureItem {
        FurnitureItem(
            id: FurnitureItem.stableID(namespace: FurnitureItem.genericNamespace, index: index),
            name: name,
            category: category,
            widthCm: width,
            depthCm: depth,
            heightCm: height,
            color: defaultColor(for: category),
            source: .generic,
            isVerified: false
        )
    }
}

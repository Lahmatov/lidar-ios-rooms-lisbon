import Foundation

/// The items that ship with the app: the generic boxes plus the bundled IKEA set.
public struct BuiltInFurnitureCatalog: BuiltInFurnitureProviding {
    public init() {}

    /// Generic items first, then the IKEA starter set. When the IKEA resource cannot be
    /// loaded, only the generic items are returned (the rest of the app keeps working).
    public func builtInItems() -> [FurnitureItem] {
        Self.items
    }

    /// Made once per process: the bundled IKEA file is decoded once (`IKEAStarterCatalog.load`).
    private static let items: [FurnitureItem] = GenericFurnitureCatalog.items + ((try? IKEAStarterCatalog.load()) ?? [])
}

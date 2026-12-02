import Foundation

/// The items that ship with the app: the generic boxes plus the bundled IKEA set.
public struct BuiltInFurnitureCatalog: BuiltInFurnitureProviding {
    public init() {}

    /// Generic items first, then the IKEA starter set. When the IKEA resource cannot be
    /// loaded, only the generic items are returned (the rest of the app keeps working).
    public func builtInItems() -> [FurnitureItem] {
        let ikea = (try? IKEAStarterCatalog.load()) ?? []
        return GenericFurnitureCatalog.items + ikea
    }
}

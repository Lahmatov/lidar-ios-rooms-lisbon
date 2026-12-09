import Foundation

/// The furniture-related dependencies (Phase 4), bundled so screens and view models
/// take one value instead of five. The app's composition root builds the live set;
/// tests and previews pass fakes.
public struct FurnitureServices: Sendable {
    public let catalogStore: any CatalogStoring
    public let builtInCatalog: any BuiltInFurnitureProviding
    public let layoutStore: any LayoutStoring
    public let productImporter: any IKEAProductImporting
    public let modelBuilder: any FurnitureModelBuilding
    /// Records `.catalogLoad` for every `loadCatalog()` (Phase 7).
    public let performance: any PerformanceRecording

    public init(
        catalogStore: any CatalogStoring,
        builtInCatalog: any BuiltInFurnitureProviding,
        layoutStore: any LayoutStoring,
        productImporter: any IKEAProductImporting,
        modelBuilder: any FurnitureModelBuilding,
        performance: any PerformanceRecording = PerformanceMonitor.shared
    ) {
        self.catalogStore = catalogStore
        self.builtInCatalog = builtInCatalog
        self.layoutStore = layoutStore
        self.productImporter = productImporter
        self.modelBuilder = modelBuilder
        self.performance = performance
    }

    /// The merged catalog: the user's items plus the built-in ones they do not override.
    ///
    /// Synchronous and blocking (reads `catalog.json` and a bundle resource): call it
    /// through `BlockingWork.run` from the main actor.
    /// - Throws: the `CatalogStoring.loadItems` errors.
    public func loadCatalog() throws -> FurnitureCatalog {
        let token = performance.begin(.catalogLoad)
        let userItems = try catalogStore.loadItems()
        let catalog = FurnitureCatalog(userItems: userItems, builtInItems: builtInCatalog.builtInItems())
        performance.end(token, count: catalog.items.count)
        return catalog
    }
}

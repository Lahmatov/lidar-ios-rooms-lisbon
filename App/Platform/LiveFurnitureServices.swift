import Foundation
import ScanSpaceKit

/// Composition of the Phase 4 furniture services. This is the one place that names the
/// concrete types, so every type below must keep exactly the initialiser used here:
///
/// - `CatalogFileStore(catalogDirectory:)`: ScanSpaceKit, `CatalogStoring`
/// - `BuiltInFurnitureCatalog()`: ScanSpaceKit, `BuiltInFurnitureProviding`
/// - `LayoutFileStore()`: ScanSpaceKit, `LayoutStoring`
/// - `LayoutDraftFileStore()`: ScanSpaceKit, `LayoutDraftStoring`
/// - `ClaudeIKEAProductImporter(secrets:settingsStore:)`: ScanSpaceKit, `IKEAProductImporting`
/// - `FurnitureModelBuilder(importer:thumbnailRenderer:catalogStore:)`: ScanSpaceKit, `FurnitureModelBuilding`
/// - `SceneKitFurnitureModelImporter()`: App/Platform, `FurnitureModelImporting`
/// - `SceneKitFurnitureThumbnailRenderer()`: App/Platform, `FurnitureThumbnailRendering`
extension FurnitureServices {
    /// Builds the services without touching the disk (Phase 7: nothing blocks launch).
    /// `Catalog/` is created by `prepareCatalogDirectory(documentsURL:)`, which the app
    /// runs on a GCD thread after launch.
    /// - Parameter documentsURL: the folder that holds `Catalog/` (the app's Documents
    ///   directory; previews pass a temporary folder).
    @MainActor
    static func live(
        documentsURL: URL,
        secretStore: any SecretStore,
        settingsStore: any SettingsStore
    ) -> FurnitureServices {
        let catalogStore = CatalogFileStore(
            catalogDirectory: CatalogLayout.catalogDirectory(inDocuments: documentsURL)
        )
        return FurnitureServices(
            catalogStore: catalogStore,
            builtInCatalog: BuiltInFurnitureCatalog(),
            layoutStore: LayoutFileStore(),
            // The API key is read from the Keychain for each request and never stored elsewhere.
            productImporter: ClaudeIKEAProductImporter(secrets: secretStore, settingsStore: settingsStore),
            modelBuilder: FurnitureModelBuilder(
                importer: SceneKitFurnitureModelImporter(),
                thumbnailRenderer: SceneKitFurnitureThumbnailRenderer(),
                catalogStore: catalogStore
            ),
            // Phase 7.1: an unsaved AI proposal survives a relaunch (placements only).
            draftStore: LayoutDraftFileStore()
        )
    }

    /// Creates `Catalog/` so it shows up in the Files app. Blocking: call it through
    /// `BlockingWork.run`. Failure is not fatal: each later operation reports its own error.
    static func prepareCatalogDirectory(documentsURL: URL) {
        let store = CatalogFileStore(catalogDirectory: CatalogLayout.catalogDirectory(inDocuments: documentsURL))
        try? store.prepareDirectory()
    }
}

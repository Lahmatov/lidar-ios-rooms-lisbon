import Foundation
import ScanSpaceKit

/// Composition root: the only place where concrete implementations are chosen.
/// Views and view models receive protocols, so tests and previews can swap in fakes.
@MainActor
final class AppDependencies {
    let scanStore: any ScanStoring
    let secretStore: any SecretStore
    let settingsStore: any SettingsStore
    let floorPlanStore: any FloorPlanStoring
    /// The finishes of a room scan, `finishes.json` in its folder (Phase 8).
    let finishesStore: any FinishesStoring
    /// The edited floor plan of a room scan, `plan-edit.json` in its folder (Phase 9).
    let planEditStore: any PlanEditStoring
    /// Catalog, layouts, IKEA import and the 3D model pipeline (Phase 4).
    let furniture: FurnitureServices
    /// The AI layout assistant (Phase 5).
    let layoutAssistant: any LayoutAssistantServing
    let captureCapabilities: any CaptureCapabilityProviding

    init(
        scanStore: any ScanStoring,
        secretStore: any SecretStore,
        settingsStore: any SettingsStore,
        floorPlanStore: any FloorPlanStoring = FloorPlanFileStore(),
        finishesStore: any FinishesStoring = FinishesFileStore(),
        planEditStore: any PlanEditStoring = PlanEditFileStore(),
        furniture: FurnitureServices,
        layoutAssistant: any LayoutAssistantServing,
        captureCapabilities: any CaptureCapabilityProviding
    ) {
        self.scanStore = scanStore
        self.secretStore = secretStore
        self.settingsStore = settingsStore
        self.floorPlanStore = floorPlanStore
        self.finishesStore = finishesStore
        self.planEditStore = planEditStore
        self.furniture = furniture
        self.layoutAssistant = layoutAssistant
        self.captureCapabilities = captureCapabilities
    }

    /// The app's wiring. Phase 7: no file IO, Keychain access or JSON decoding happens
    /// here, so the first frame does not wait for the disk. Folders are created and stale
    /// staged imports removed by one background task (`prepareStorageInBackground`); the
    /// scan list is cached in memory (`CachingScanStore`); the Keychain is read when the
    /// Settings screen appears (`SettingsViewModel.loadKeyState()`).
    static func live() -> AppDependencies {
        let documentsURL = URL.documentsDirectory
        let store = ScanStore(rootURL: documentsURL)
        prepareStorageInBackground(scanStore: store, documentsURL: documentsURL)
        let secretStore = KeychainSecretStore()
        let settingsStore = UserDefaultsSettingsStore()
        return AppDependencies(
            scanStore: CachingScanStore(base: store),
            secretStore: secretStore,
            settingsStore: settingsStore,
            floorPlanStore: FloorPlanFileStore(),
            furniture: .live(
                documentsURL: documentsURL,
                secretStore: secretStore,
                settingsStore: settingsStore
            ),
            layoutAssistant: ClaudeLayoutAssistant.live(secretStore: secretStore, settingsStore: settingsStore),
            captureCapabilities: DeviceCaptureCapabilities()
        )
    }

    /// Creates Objects/, Rooms/ and Catalog/ (so they show up in the Files app) and
    /// deletes staged 3D files (up to 300 MB each) and estimate exports that a killed or
    /// crashed process left in tmp, on a GCD thread after launch. Failures are not fatal:
    /// listing a missing folder gives an empty list, and every later operation creates
    /// what it needs or reports its own error.
    private static func prepareStorageInBackground(scanStore: ScanStore, documentsURL: URL) {
        Task {
            _ = try? await BlockingWork.run(qos: .utility) {
                try? scanStore.prepareDirectories()
                FurnitureServices.prepareCatalogDirectory(documentsURL: documentsURL)
                ImportedFileStaging.removeStaleFiles()
                EstimateExportFiles.removeStaleFiles()
            }
        }
    }

    /// In-memory dependencies for SwiftUI previews.
    static func preview(scans: [ScanKind: [String]] = [:]) -> AppDependencies {
        let root = URL.temporaryDirectory.appending(path: "ScanSpacePreview-\(UUID().uuidString)")
        let store = ScanStore(rootURL: root)
        for (kind, names) in scans {
            for name in names {
                _ = try? store.create(kind: kind, name: name)
            }
        }
        let secretStore = InMemorySecretStore()
        let settingsStore = InMemorySettingsStore()
        FurnitureServices.prepareCatalogDirectory(documentsURL: root)
        return AppDependencies(
            scanStore: store,
            secretStore: secretStore,
            settingsStore: settingsStore,
            floorPlanStore: FloorPlanFileStore(),
            planEditStore: InMemoryPlanEditStore(),
            // The same wiring as the app, in the preview's temporary folder and without an API key.
            furniture: .live(documentsURL: root, secretStore: secretStore, settingsStore: settingsStore),
            layoutAssistant: ClaudeLayoutAssistant.live(secretStore: secretStore, settingsStore: settingsStore),
            captureCapabilities: StaticCaptureCapabilities.unsupported
        )
    }
}

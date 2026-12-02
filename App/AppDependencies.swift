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
        furniture: FurnitureServices,
        layoutAssistant: any LayoutAssistantServing,
        captureCapabilities: any CaptureCapabilityProviding
    ) {
        self.scanStore = scanStore
        self.secretStore = secretStore
        self.settingsStore = settingsStore
        self.floorPlanStore = floorPlanStore
        self.furniture = furniture
        self.layoutAssistant = layoutAssistant
        self.captureCapabilities = captureCapabilities
    }

    static func live() -> AppDependencies {
        let store = ScanStore(rootURL: URL.documentsDirectory)
        // Create Objects/ and Rooms/ up front so they show up in the Files app.
        // Failure here is not fatal: each later operation reports its own error.
        try? store.prepareDirectories()
        // Staged 3D files (up to 300 MB each) that a killed or crashed import left in tmp.
        Task {
            try? await BlockingWork.run(qos: .utility) { ImportedFileStaging.removeStaleFiles() }
        }
        let secretStore = KeychainSecretStore()
        let settingsStore = UserDefaultsSettingsStore()
        return AppDependencies(
            scanStore: store,
            secretStore: secretStore,
            settingsStore: settingsStore,
            floorPlanStore: FloorPlanFileStore(),
            furniture: .live(
                documentsURL: URL.documentsDirectory,
                secretStore: secretStore,
                settingsStore: settingsStore
            ),
            layoutAssistant: ClaudeLayoutAssistant.live(secretStore: secretStore, settingsStore: settingsStore),
            captureCapabilities: DeviceCaptureCapabilities()
        )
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
        return AppDependencies(
            scanStore: store,
            secretStore: secretStore,
            settingsStore: settingsStore,
            floorPlanStore: FloorPlanFileStore(),
            // The same wiring as the app, in the preview's temporary folder and without an API key.
            furniture: .live(documentsURL: root, secretStore: secretStore, settingsStore: settingsStore),
            layoutAssistant: ClaudeLayoutAssistant.live(secretStore: secretStore, settingsStore: settingsStore),
            captureCapabilities: StaticCaptureCapabilities.unsupported
        )
    }
}

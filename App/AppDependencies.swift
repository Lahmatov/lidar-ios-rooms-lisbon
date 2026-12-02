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
    let captureCapabilities: any CaptureCapabilityProviding

    init(
        scanStore: any ScanStoring,
        secretStore: any SecretStore,
        settingsStore: any SettingsStore,
        floorPlanStore: any FloorPlanStoring = FloorPlanFileStore(),
        captureCapabilities: any CaptureCapabilityProviding
    ) {
        self.scanStore = scanStore
        self.secretStore = secretStore
        self.settingsStore = settingsStore
        self.floorPlanStore = floorPlanStore
        self.captureCapabilities = captureCapabilities
    }

    static func live() -> AppDependencies {
        let store = ScanStore(rootURL: URL.documentsDirectory)
        // Create Objects/ and Rooms/ up front so they show up in the Files app.
        // Failure here is not fatal: each later operation reports its own error.
        try? store.prepareDirectories()
        return AppDependencies(
            scanStore: store,
            secretStore: KeychainSecretStore(),
            settingsStore: UserDefaultsSettingsStore(),
            floorPlanStore: FloorPlanFileStore(),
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
        return AppDependencies(
            scanStore: store,
            secretStore: InMemorySecretStore(),
            settingsStore: InMemorySettingsStore(),
            floorPlanStore: FloorPlanFileStore(),
            captureCapabilities: StaticCaptureCapabilities.unsupported
        )
    }
}

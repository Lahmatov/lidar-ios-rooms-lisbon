import Foundation
import os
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
    /// Backup and restore (Phase 10, docs/adr/0007).
    let backupExporter: any BackupExporting
    let backupImporter: any BackupImporting

    init(
        scanStore: any ScanStoring,
        secretStore: any SecretStore,
        settingsStore: any SettingsStore,
        floorPlanStore: any FloorPlanStoring = FloorPlanFileStore(),
        finishesStore: any FinishesStoring = FinishesFileStore(),
        planEditStore: any PlanEditStoring = PlanEditFileStore(),
        furniture: FurnitureServices,
        layoutAssistant: any LayoutAssistantServing,
        captureCapabilities: any CaptureCapabilityProviding,
        backupExporter: any BackupExporting,
        backupImporter: any BackupImporting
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
        self.backupExporter = backupExporter
        self.backupImporter = backupImporter
    }

    /// The app's wiring. Phase 7: no Keychain access or JSON decoding happens here, and no
    /// file IO beyond the check for an interrupted import (`recoverImport`), so the first frame does not wait for the disk. Folders are created and stale
    /// staged imports removed by one background task (`prepareStorageInBackground`); the
    /// scan list is cached in memory (`CachingScanStore`); the Keychain is read when the
    /// Settings screen appears (`SettingsViewModel.loadKeyState()`).
    static func live() -> AppDependencies {
        let documentsURL = URL.documentsDirectory
        let settingsStore = UserDefaultsSettingsStore()
        let locations = BackupLocations(
            documentsURL: documentsURL,
            workURL: URL.applicationSupportDirectory.appending(path: "Backup", directoryHint: .isDirectory),
            temporaryURL: FileManager.default.temporaryDirectory
        )
        let exporter = BackupExporter(locations: locations, settingsStore: settingsStore, appVersion: appVersion)
        let importer = BackupImporter(locations: locations, settingsStore: settingsStore)
        // Before anything reads Documents.
        recoverImport(importer)
        let store = ScanStore(rootURL: documentsURL)
        prepareStorageInBackground(scanStore: store, documentsURL: documentsURL, backupExporter: exporter)
        let secretStore = KeychainSecretStore()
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
            captureCapabilities: DeviceCaptureCapabilities(),
            backupExporter: exporter,
            backupImporter: importer
        )
    }

    /// Marketing version and build, as a backup's manifest records them: `0.1.0 (1)`.
    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    /// Finishes or undoes an import that the app was killed in. Synchronous on purpose: it
    /// must be done before any store reads Documents, and on a normal launch it is one or
    /// two file checks. Only the outcome is logged, never a path.
    private static func recoverImport(_ importer: any BackupImporting) {
        guard importer.hasInterruptedImport else { return }
        let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "ScanSpace", category: "Backup")
        switch importer.recoverInterruptedImport() {
        case .nothingToDo: logger.info("Import recovery: nothing to do")
        case .removedStagedFiles: logger.info("Import recovery: removed staged files")
        case .completedImport: logger.notice("Import recovery: completed the import")
        case .rolledBack: logger.notice("Import recovery: rolled the import back")
        case .failed: logger.error("Import recovery failed; it is tried again at the next launch")
        }
    }

    /// Creates Objects/, Rooms/ and Catalog/ (so they show up in the Files app) and
    /// deletes staged 3D files (up to 300 MB each), estimate exports and backup archives
    /// that a killed or crashed process left in tmp, on a GCD thread after launch. Failures are not fatal:
    /// listing a missing folder gives an empty list, and every later operation creates
    /// what it needs or reports its own error.
    private static func prepareStorageInBackground(
        scanStore: ScanStore,
        documentsURL: URL,
        backupExporter: any BackupExporting
    ) {
        Task {
            _ = try? await BlockingWork.run(qos: .utility) {
                try? scanStore.prepareDirectories()
                FurnitureServices.prepareCatalogDirectory(documentsURL: documentsURL)
                ImportedFileStaging.removeStaleFiles()
                EstimateExportFiles.removeStaleFiles()
                backupExporter.removeStaleExports()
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
        // Outside the preview's Documents, as in the app.
        let backupRoot = URL.temporaryDirectory.appending(path: "ScanSpacePreviewBackup-\(UUID().uuidString)")
        let locations = BackupLocations(
            documentsURL: root,
            workURL: backupRoot.appending(path: "Work", directoryHint: .isDirectory),
            temporaryURL: backupRoot.appending(path: "Temporary", directoryHint: .isDirectory)
        )
        return AppDependencies(
            scanStore: store,
            secretStore: secretStore,
            settingsStore: settingsStore,
            floorPlanStore: FloorPlanFileStore(),
            planEditStore: InMemoryPlanEditStore(),
            // The same wiring as the app, in the preview's temporary folder and without an API key.
            furniture: .live(documentsURL: root, secretStore: secretStore, settingsStore: settingsStore),
            layoutAssistant: ClaudeLayoutAssistant.live(secretStore: secretStore, settingsStore: settingsStore),
            captureCapabilities: StaticCaptureCapabilities.unsupported,
            backupExporter: BackupExporter(locations: locations, settingsStore: settingsStore, appVersion: appVersion),
            backupImporter: BackupImporter(locations: locations, settingsStore: settingsStore)
        )
    }
}

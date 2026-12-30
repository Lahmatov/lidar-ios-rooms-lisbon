import Foundation
import Observation
import ScanSpaceKit

/// Long-lived view models, created exactly once per app launch (not on every
/// SwiftUI view re-initialisation).
@MainActor
@Observable
final class AppModel {
    let dependencies: AppDependencies
    let objects: ScanListViewModel
    let rooms: ScanListViewModel
    /// Replaced after an import that changed the stored settings.
    private(set) var settings: SettingsViewModel
    /// Backup and restore, shared by the Settings page and the scan lists (Phase 10).
    let backup: BackupViewModel
    /// Bumped by every import: the data sections are rebuilt from disk.
    private(set) var dataEpoch = 0

    /// Scan counts of the lists already in memory, for the performance report; `nil` for a
    /// list that was never loaded. Never lists a directory.
    var loadedScanCounts: (objects: Int?, rooms: Int?) {
        (
            objects: objects.hasLoaded ? objects.scans.count : nil,
            rooms: rooms.hasLoaded ? rooms.scans.count : nil
        )
    }

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        objects = ScanListViewModel(kind: .object, store: dependencies.scanStore)
        rooms = ScanListViewModel(kind: .room, store: dependencies.scanStore)
        // The Keychain is read when the Settings screen appears (`loadKeyState()`), not at
        // launch (Phase 7).
        settings = Self.makeSettings(dependencies)
        let relay = DataReplacedRelay()
        backup = BackupViewModel(
            exporter: dependencies.backupExporter,
            importer: dependencies.backupImporter,
            onDataReplaced: { relay.action?() }
        )
        relay.action = { [weak self] in self?.reloadAfterImport() }
    }

    private static func makeSettings(_ dependencies: AppDependencies) -> SettingsViewModel {
        SettingsViewModel(
            secrets: dependencies.secretStore, settingsStore: dependencies.settingsStore, loadsKeyState: false
        )
    }

    private func reloadAfterImport() {
        dependencies.scanStore.invalidateListCache()
        let objects = self.objects
        let rooms = self.rooms
        Task {
            await objects.refresh(force: true)
            await rooms.refresh(force: true)
        }
        // The settings screen edits its own copy; an older one must not be saved back.
        if dependencies.settingsStore.load() != settings.settings {
            settings = Self.makeSettings(dependencies)
        }
        dataEpoch += 1
    }
}

/// Lets `AppModel.init` hand the backup view model a callback before `self` exists.
@MainActor
private final class DataReplacedRelay {
    var action: (@MainActor () -> Void)?
}

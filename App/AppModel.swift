import Foundation
import ScanSpaceKit

/// Long-lived view models, created exactly once per app launch (not on every
/// SwiftUI view re-initialisation).
@MainActor
final class AppModel {
    let dependencies: AppDependencies
    let objects: ScanListViewModel
    let rooms: ScanListViewModel
    let settings: SettingsViewModel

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
        settings = SettingsViewModel(
            secrets: dependencies.secretStore, settingsStore: dependencies.settingsStore, loadsKeyState: false
        )
    }
}

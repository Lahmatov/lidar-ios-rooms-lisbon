import SwiftUI
import ScanSpaceKit

/// Shown in place of the Objects, Rooms and Catalog sections while an import is prepared
/// and committed, so no open editor writes into a folder that is being swapped. It stays
/// after an import that stopped halfway, until the next launch has repaired the folders.
struct RestoreInProgressScreen: View {
    let title: String
    /// The import could be neither finished nor undone; only reopening the app repairs it.
    var needsRestart = false

    private static let runningTitle = "Import in progress"
    private static let runningMessage =
        "Your scans and furniture come back when the import is done. Finish or cancel it in Settings."

    var body: some View {
        NavigationStack {
            RetroEmptyState(
                needsRestart ? BackupTexts.restartTitle : Self.runningTitle,
                message: needsRestart ? BackupTexts.restartMessage : Self.runningMessage,
                kind: needsRestart ? .warning : .info
            )
            .retroScreen(.desktop)
            .navigationTitle(title)
        }
        .retroNavigationContainer()
    }
}

#Preview("Restore in progress") {
    RestoreInProgressScreen(title: "Rooms")
}

#Preview("Needs a restart") {
    RestoreInProgressScreen(title: "Rooms", needsRestart: true)
}

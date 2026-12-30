import Foundation
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle; only symbols the
// app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// Phase 10: the app's backup wiring, in the preview's temporary folders.
@MainActor
@Suite("BackupWiring")
struct BackupWiringTests {
    @Test("Settings has a Backup page after General")
    func settingsTab() {
        #expect(SettingsTab.backup.title == "Backup")
        #expect(SettingsTab.allCases.firstIndex(of: .backup) == 1)
    }

    @Test("the never-included note mentions the API key")
    func neverIncluded() {
        #expect(BackupTexts.neverIncludedNote.contains("API key"))
    }

    @Test("an empty library is exported to a zip in the temporary folder and removed again")
    func exportEmptyLibrary() async throws {
        let dependencies = AppDependencies.preview()
        #expect(!dependencies.backupImporter.hasInterruptedImport)
        let model = BackupViewModel(exporter: dependencies.backupExporter, importer: dependencies.backupImporter)

        model.startExport(.everything)
        for _ in 0..<3_000 where model.isBusy {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard case .exportReady(let result) = model.state else {
            Issue.record("The export did not finish: \(model.state)")
            return
        }
        let path = result.archiveURL.path(percentEncoded: false)
        #expect(result.archiveURL.pathExtension == "zip")
        #expect(FileManager.default.fileExists(atPath: path))

        model.exportWasDismissed()
        for _ in 0..<3_000 where FileManager.default.fileExists(atPath: path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    /// Waits until the backup model has finished what it is doing, at most about 30 s.
    private func waitUntilIdle(_ backup: BackupViewModel) async throws {
        for _ in 0..<3_000 where backup.isBusy {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("after an import the app re-reads its data and drops the settings model that holds old values")
    func importReloadsTheApp() async throws {
        let dependencies = AppDependencies.preview(scans: [.object: ["Mug"]])
        let model = AppModel(dependencies: dependencies)
        let backup = model.backup

        // A backup of the device as it is: lengths in centimetres.
        backup.startExport(.everything)
        try await waitUntilIdle(backup)
        guard case .exportReady(let result) = backup.state else {
            Issue.record("The export did not finish: \(backup.state)")
            return
        }
        let archive = FileManager.default.temporaryDirectory
            .appending(path: "ScanSpaceTests-\(UUID().uuidString).zip", directoryHint: .notDirectory)
        try FileManager.default.copyItem(at: result.archiveURL, to: archive)
        defer { try? FileManager.default.removeItem(at: archive) }
        backup.exportWasDismissed()

        // Then a setting changes; the Settings screen's model holds the new value.
        let old = model.settings
        old.lengthUnit = .mm
        #expect(dependencies.settingsStore.load().lengthUnit == .mm)

        backup.inspect(archiveAt: archive)
        try await waitUntilIdle(backup)
        backup.confirmReplaceAll()
        backup.chooseMode(.replaceAll)
        try await waitUntilIdle(backup)
        backup.confirmImport()
        try await waitUntilIdle(backup)
        guard case .finished = backup.state else {
            Issue.record("The import did not finish: \(backup.state)")
            return
        }

        // The data sections are rebuilt, and the old model cannot save millimetres back.
        #expect(model.dataEpoch == 1)
        #expect(model.settings !== old)
        #expect(dependencies.settingsStore.load().lengthUnit == .cm)
        #expect(model.settings.lengthUnit == .cm)
    }
}

import SwiftUI
import ScanSpaceKit

/// Settings, Backup page: back up everything, or import a backup.
struct BackupSettingsPage: View {
    let model: BackupViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
            BackupExportGroup(model: model)
            BackupRestoreGroup(model: model)
            if let status = model.statusMessage {
                BackupBodyText(status)
            }
        }
    }
}

private struct BackupExportGroup: View {
    let model: BackupViewModel

    var body: some View {
        RetroGroupBox("Back up") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                BackupBodyText(BackupTexts.includedNote)
                BackupNoteText(BackupTexts.neverIncludedNote)
                Button("Back up…") { model.startExport(.everything) }
                    .buttonStyle(.retro(.defaultAction, fillsWidth: true))
                    .disabled(!model.canStart)
                    .accessibilityLabel("Back up everything")
                BackupNoteText(estimateText)
            }
        }
        // Also runs again after an import changed what there is to back up.
        .task(id: model.importCount) { await model.refreshEstimate() }
        .backupExportPresenter(model) { $0 == .everything }
    }

    private var estimateText: String {
        if let estimate = model.estimate { return BackupTexts.estimateText(estimate) }
        return model.isEstimateUnavailable ? BackupTexts.estimateUnavailable : BackupTexts.estimating
    }
}

private struct BackupRestoreGroup: View {
    let model: BackupViewModel

    @State private var isPickingFile = false

    var body: some View {
        RetroGroupBox("Restore") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                BackupBodyText(BackupTexts.restoreNote)
                Button("Import a backup…") { isPickingFile = true }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                    .disabled(!model.canStart)
                    .accessibilityLabel("Import a backup")
            }
        }
        .backupImportPresenter(model, isPickingFile: $isPickingFile)
    }
}

#Preview("Backup page") {
    let dependencies = AppDependencies.preview()
    return ScrollView {
        BackupSettingsPage(model: BackupViewModel(
            exporter: dependencies.backupExporter,
            importer: dependencies.backupImporter
        ))
        .padding(RetroMetrics.screenMargin)
    }
    .background(RetroColor.face)
}

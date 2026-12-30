import Accessibility
import SwiftUI
import UniformTypeIdentifiers
import ScanSpaceKit

/// The export window (progress, then save or share), one implementation for the Settings
/// page and the scan lists. Each presents only the exports it started (`handles`).
private struct BackupExportPresenter: ViewModifier {
    let model: BackupViewModel
    let handles: @MainActor (BackupScope) -> Bool

    func body(content: Content) -> some View {
        content.retroDialog(isPresented: isPresented) {
            BackupExportDialog(model: model)
        }
    }

    /// The setter is a no-op: the view model's state alone closes the window.
    private var isPresented: Binding<Bool> {
        let model = self.model
        let handles = self.handles
        return Binding(
            get: {
                guard let scope = model.exportScope, handles(scope) else { return false }
                switch model.state {
                case .exporting, .exportReady, .failed: return true
                default: return false
                }
            },
            set: { _ in }
        )
    }
}

/// The file picker of an import and the sheet that follows it.
private struct BackupImportPresenter: ViewModifier {
    let model: BackupViewModel
    @Binding var isPickingFile: Bool

    func body(content: Content) -> some View {
        content
            // NOTE: verify on a device that the sheet appears right after the picker closed.
            .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.zip]) { result in
                switch result {
                case .success(let url): model.inspect(archiveAt: url)
                case .failure(let error): model.importPickerFailed(error)
                }
            }
            .sheet(isPresented: isShowingSheet) {
                BackupImportSheet(model: model)
            }
    }

    private var isShowingSheet: Binding<Bool> {
        let model = self.model
        return Binding(
            get: { model.showsImport },
            set: { if !$0 { model.closeImport() } }
        )
    }
}

extension View {
    func backupExportPresenter(
        _ model: BackupViewModel,
        handles: @escaping @MainActor (BackupScope) -> Bool
    ) -> some View {
        modifier(BackupExportPresenter(model: model, handles: handles))
    }

    func backupImportPresenter(_ model: BackupViewModel, isPickingFile: Binding<Bool>) -> some View {
        modifier(BackupImportPresenter(model: model, isPickingFile: isPickingFile))
    }
}

/// The content of the export window.
private struct BackupExportDialog: View {
    let model: BackupViewModel

    var body: some View {
        ScrollView {
            window
                .frame(maxWidth: RetroMetrics.dialogMaxWidth)
                .padding(RetroMetrics.screenMargin)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center)
        .accessibilityAddTraits(.isModal)
        .keepsScreenAwake(while: { model.isBusy })
    }

    @ViewBuilder
    private var window: some View {
        switch model.state {
        case .exporting(let progress):
            BackupProgressWindow(
                title: title,
                progress: progress,
                isCancelling: model.isCancelling,
                onCancel: { model.cancel() }
            )
        case .exportReady(let result):
            BackupExportReadyWindow(model: model, result: result)
        case .failed(let message):
            RetroMessageBox(
                title: "Export failed",
                message: message,
                kind: .error,
                actions: [RetroMessageBoxAction("OK", role: .defaultAction)],
                onDismiss: { model.dismissResult() }
            )
        default:
            EmptyView()
        }
    }

    private var title: String {
        model.exportScope == .everything ? "Backing up" : "Exporting scan"
    }
}

/// The finished archive: Save to Files, Share, Done.
private struct BackupExportReadyWindow: View {
    let model: BackupViewModel
    let result: BackupExportResult

    @State private var isMoving = false
    @State private var saveError: String?

    var body: some View {
        RetroWindow("File ready", onClose: { model.exportWasDismissed() }) {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                Text(BackupTexts.summaryLine(result.summary))
                    .font(.retroBody)
                    .fixedSize(horizontal: false, vertical: true)
                buttons
                Text(BackupTexts.shareNote)
                    .font(.retroSmall)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(RetroColor.text)
        }
        .onAppear { AccessibilityNotification.Announcement("The file is ready to save or share.").post() }
        // Moves the file; it is never loaded into memory.
        // NOTE: verify on a device that a move to iCloud Drive or another provider works
        // for files of several GB.
        .fileMover(isPresented: $isMoving, file: result.archiveURL) { outcome in
            switch outcome {
            case .success:
                model.exportWasSaved()
                AccessibilityNotification.Announcement(BackupTexts.exportSaved).post()
            case .failure(let error):
                // NOTE: closing the picker may not call back at all; if it does, stay quiet.
                if (error as? CocoaError)?.code != .userCancelled {
                    saveError = error.localizedDescription
                }
            }
        }
        .retroMessageBox(
            "The file couldn’t be saved",
            isPresented: isShowingSaveError,
            kind: .error,
            message: saveError,
            actions: [RetroMessageBoxAction("OK", role: .defaultAction)]
        )
    }

    private var buttons: some View {
        VStack(spacing: RetroMetrics.spacing) {
            Button("Save to Files…") { isMoving = true }
                .buttonStyle(.retro(.defaultAction, fillsWidth: true))
                .accessibilityLabel("Save to Files")
            // NOTE: `ShareLink` reports no completion, so the file is removed on Done.
            ShareLink(item: result.archiveURL) {
                Text("Share…")
            }
            .buttonStyle(.retro(.normal, fillsWidth: true))
            .accessibilityLabel("Share the file")
            Button("Done") { model.exportWasDismissed() }
                .buttonStyle(.retro(.normal, fillsWidth: true))
                .accessibilityLabel("Done, delete the temporary copy")
        }
    }

    private var isShowingSaveError: Binding<Bool> {
        Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )
    }
}

import Accessibility
import SwiftUI
import ScanSpaceKit

/// The import of a backup: what is inside, Merge or Replace all, the plan, the result.
struct BackupImportSheet: View {
    let model: BackupViewModel

    var body: some View {
        ScrollView {
            window
                .frame(maxWidth: RetroMetrics.dialogMaxWidth)
                .padding(RetroMetrics.screenMargin)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .retroSheet()
        // Leaving is a button's job: a swipe must not discard several GB of prepared files.
        .interactiveDismissDisabled()
        .keepsScreenAwake(while: { model.isBusy })
        .retroMessageBox(
            BackupTexts.replaceAllTitle,
            isPresented: isConfirmingReplaceAll,
            kind: .warning,
            message: replaceAllMessage,
            actions: [
                RetroMessageBoxAction("Replace all", role: .destructive) {
                    model.confirmReplaceAll()
                    model.chooseMode(.replaceAll)
                },
                RetroMessageBoxAction("Cancel", role: .cancel),
            ]
        )
    }

    @ViewBuilder
    private var window: some View {
        switch model.state {
        case .inspecting:
            BackupBusyWindow(title: "Import a backup", caption: "Reading the file…")
        case .readyToImport(let summary):
            BackupChoiceWindow(model: model, summary: summary)
        case .preparing(let progress, _):
            BackupProgressWindow(
                title: "Preparing import",
                progress: progress,
                isCancelling: model.isCancelling,
                onCancel: { model.cancel() }
            )
        case .confirming(let prepared):
            BackupPlanWindow(model: model, plan: prepared.plan)
        case .discarding:
            BackupBusyWindow(title: "Import a backup", caption: "Removing the prepared files…")
        case .committing:
            BackupBusyWindow(title: "Importing", caption: "Keep ScanSpace open…")
        case .finished(let plan):
            BackupFinishedWindow(model: model, plan: plan)
        case .failed(let message):
            RetroMessageBox(
                title: "Import failed",
                message: message,
                kind: .error,
                actions: [RetroMessageBoxAction("OK", role: .defaultAction)],
                onDismiss: { model.dismissResult() }
            )
        case .idle, .exporting, .exportReady:
            EmptyView()
        }
    }

    private var isConfirmingReplaceAll: Binding<Bool> {
        let model = self.model
        return Binding(
            get: { model.isConfirmingReplaceAll },
            set: { if !$0 { model.cancelReplaceAll() } }
        )
    }

    private var replaceAllMessage: String? {
        guard case .readyToImport(let summary) = model.state else { return nil }
        return BackupTexts.replaceAllMessage(summary)
    }
}

/// What the file holds and the ways to bring it in.
private struct BackupChoiceWindow: View {
    let model: BackupViewModel
    let summary: BackupArchiveSummary

    var body: some View {
        RetroWindow("Import a backup", onClose: { model.closeImport() }) {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                BackupBodyText(BackupTexts.summaryLine(summary))
                Button("Merge") { model.chooseMode(.merge) }
                    .buttonStyle(.retro(.defaultAction, fillsWidth: true))
                // The rule is the next element; a hint would read it a second time.
                BackupNoteText(BackupTexts.mergeRule)
                if model.canReplaceAll {
                    Button("Replace all…") { model.chooseMode(.replaceAll) }
                        .buttonStyle(.retro(.normal, fillsWidth: true))
                        .accessibilityLabel("Replace all")
                    BackupNoteText(BackupTexts.replaceAllRule)
                }
                Button("Cancel") { model.closeImport() }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                    .accessibilityLabel("Cancel import")
            }
        }
    }
}

/// The plan, before the final Import button.
private struct BackupPlanWindow: View {
    let model: BackupViewModel
    let plan: BackupImportPlan

    var body: some View {
        RetroWindow("Ready to import", onClose: { model.closeImport() }) {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                BackupPlanList(lines: BackupTexts.planLines(plan, isDone: false))
                if !plan.isEmpty {
                    Button("Import") { model.confirmImport() }
                        .buttonStyle(.retro(.defaultAction, fillsWidth: true))
                }
                Button(plan.isEmpty ? "Close" : "Cancel") { model.closeImport() }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
            }
        }
    }
}

private struct BackupFinishedWindow: View {
    let model: BackupViewModel
    let plan: BackupImportPlan

    var body: some View {
        RetroWindow("Import finished", onClose: { model.dismissResult() }) {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                BackupPlanList(lines: BackupTexts.planLines(plan, isDone: true))
                Button("Done") { model.dismissResult() }
                    .buttonStyle(.retro(.defaultAction, fillsWidth: true))
            }
        }
        .onAppear { AccessibilityNotification.Announcement("Import finished.").post() }
    }
}

private struct BackupPlanList: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            ForEach(lines, id: \.self) { line in
                BackupBodyText(line)
            }
        }
    }
}

/// Wrapping body text of the backup screens.
struct BackupBodyText: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.retroBody)
            .foregroundStyle(RetroColor.text)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Wrapping small text of the backup screens.
struct BackupNoteText: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.retroSmall)
            .foregroundStyle(RetroColor.text)
            .fixedSize(horizontal: false, vertical: true)
    }
}
